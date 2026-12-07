import type { SupabaseClient } from '@supabase/supabase-js';
import { mapVerdict } from './verdict.js';
import { deriveSolves, type SubmissionFixture } from './deriveSolves.js';
import { computeStreak } from './streak.js';
import type { AcquireSlot, CfSubmission } from './types.js';

export interface SyncContext {
  supabase: SupabaseClient;
  acquireSlot: AcquireSlot;
  httpGet: (path: string) => Promise<unknown>;
}

async function cfGet(context: SyncContext, path: string): Promise<CfSubmission[] | null> {
  for (let retry = 0; retry < 4; retry++) {
    const slot = await context.acquireSlot('codeforces', 8000);
    if (!slot) return null;
    const delay = slot.getTime() - Date.now();
    if (delay > 0) await new Promise((resolve) => setTimeout(resolve, delay));

    const body = await context.httpGet(path) as {
      status: 'OK' | 'FAILED';
      result?: CfSubmission[];
      comment?: string;
    };
    if (body.status === 'OK') return body.result ?? [];
    if (body.comment === 'Call limit exceeded' || body.comment?.includes('503') || body.comment?.includes('429')) {
      await new Promise((resolve) => setTimeout(resolve, [2000, 4000, 8000][retry]));
      continue;
    }
    if (body.comment?.toLowerCase().includes('not found')) throw new Error('handle_not_found');
    throw new Error(body.comment ?? 'Codeforces failed');
  }
  return null;
}

async function verifiedHandle(context: SyncContext, handleId: string) {
  const { data, error } = await context.supabase
    .from('handles')
    .select('id,user_id,status,handle')
    .eq('id', handleId)
    .maybeSingle();
  if (error) throw error;
  return data?.status === 'verified' ? data : null;
}

async function insertSubmissions(context: SyncContext, handleId: string, items: CfSubmission[]) {
  const rows = items
    .filter((item) => (item.problem.contestId ?? item.contestId ?? 0) < 100000)
    .filter((item) => item.problem.contestId !== undefined && item.problem.index)
    .map((item) => ({
      handle_id: handleId,
      external_id: item.id,
      problem_key: `${item.problem.contestId}${item.problem.index}`,
      verdict: mapVerdict(item.verdict),
      submitted_at: new Date(item.creationTimeSeconds * 1000).toISOString(),
      contest_id: item.problem.contestId ?? item.contestId ?? null,
      participant_type: item.participantType ?? null,
    }));
  if (rows.length === 0) return 0;
  const { error, count } = await context.supabase
    .from('submissions')
    .upsert(rows, { onConflict: 'handle_id,external_id', count: 'exact', ignoreDuplicates: true });
  if (error) throw error;
  return count ?? rows.length;
}

export async function runFullSync(context: SyncContext, handleId: string): Promise<{ added: number; pages: number }> {
  const handle = await verifiedHandle(context, handleId);
  if (!handle) return { added: 0, pages: 0 };
  let from = 1;
  let added = 0;
  let pages = 0;
  let newestId = 0;

  while (true) {
    const items = await cfGet(context, `user.status?handle=${encodeURIComponent(handle.handle)}&from=${from}&count=10000`);
    if (items === null) throw new Error('cf_busy');
    pages++;
    added += await insertSubmissions(context, handleId, items);
    newestId = Math.max(newestId, ...items.map((item) => item.id), 0);
    if (items.length < 10000) break;
    from += 10000;
  }

  if (await verifiedHandle(context, handleId)) {
    await context.supabase.from('sync_state').upsert({
      handle_id: handleId,
      last_external_id: newestId,
      last_synced_at: new Date().toISOString(),
      backoff_until: null,
      last_error: null,
    }, { onConflict: 'handle_id' });
  }
  if (added > 0) await enqueueEngine(context, handleId);
  return { added, pages };
}

export async function runIncrementalSync(context: SyncContext, handleId: string): Promise<{ added: number; pages: number }> {
  const handle = await verifiedHandle(context, handleId);
  if (!handle) return { added: 0, pages: 0 };
  const { data: sync } = await context.supabase
    .from('sync_state')
    .select('last_external_id')
    .eq('handle_id', handleId)
    .maybeSingle();
  const lastExternalId = sync?.last_external_id ?? 0;
  let from = 1;
  let added = 0;
  let newestId = lastExternalId;
  let pages = 0;

  while (true) {
    const items = await cfGet(context, `user.status?handle=${encodeURIComponent(handle.handle)}&from=${from}&count=200`);
    if (items === null) throw new Error('cf_busy');
    pages++;
    const unseen = items.filter((item) => item.id > lastExternalId);
    added += await insertSubmissions(context, handleId, unseen);
    newestId = Math.max(newestId, ...unseen.map((item) => item.id), 0);
    if (items.length < 200 || !items.some((item) => item.id > lastExternalId)) break;
    from += 200;
  }

  if (await verifiedHandle(context, handleId)) {
    await context.supabase.from('sync_state').upsert({
      handle_id: handleId,
      last_external_id: newestId,
      last_synced_at: new Date().toISOString(),
      backoff_until: null,
      last_error: null,
    }, { onConflict: 'handle_id' });
  }
  if (added > 0) await enqueueEngine(context, handleId);
  return { added, pages };
}

async function enqueueEngine(context: SyncContext, handleId: string) {
  await context.supabase.rpc('enqueue_job', {
    type: 'engine',
    payload: { handle_id: handleId },
    priority: 5,
    run_after: new Date().toISOString(),
  });
}

export async function runEngine(context: SyncContext, handleId: string): Promise<void> {
  const handle = await verifiedHandle(context, handleId);
  if (!handle) return;
  const { data, error } = await context.supabase
    .from('submissions')
    .select('problem_key,verdict,submitted_at')
    .eq('handle_id', handleId);
  if (error) throw error;
  const fixtures: SubmissionFixture[] = (data ?? []).map((row) => ({
    problemKey: row.problem_key,
    verdict: row.verdict,
    submittedAt: new Date(row.submitted_at).getTime() / 1000,
  }));
  const solves = deriveSolves(fixtures);

  await context.supabase.from('solves').delete().eq('handle_id', handleId);
  if (solves.length > 0) {
    const rows = solves.map((solve) => ({
      handle_id: handleId,
      problem_key: solve.problemKey,
      first_attempt_at: solve.firstAttemptAt,
      last_attempt_at: solve.lastAttemptAt,
      first_ac_at: solve.firstAcAt,
      wrong_before_ac: solve.wrongBeforeAc,
      wa: solve.wa,
      tle: solve.tle,
      mle: solve.mle,
      re: solve.re,
      time_to_ac_s: solve.timeToAcS,
    }));
    const { error: insertError } = await context.supabase.from('solves').insert(rows);
    if (insertError) throw insertError;
  }
}

export async function runStreak(context: SyncContext, handleId: string): Promise<void> {
  const handle = await verifiedHandle(context, handleId);
  if (!handle) return;
  const { data: profile } = await context.supabase
    .from('profiles')
    .select('tz')
    .eq('id', handle.user_id)
    .maybeSingle();
  const tz = profile?.tz ?? 'UTC';
  const { data: acRows } = await context.supabase
    .from('submissions')
    .select('submitted_at')
    .eq('handle_id', handleId)
    .eq('verdict', 'AC');
  const acTimestamps = (acRows ?? []).map((row) => new Date(row.submitted_at).getTime() / 1000);
  const streak = computeStreak(acTimestamps, Date.now() / 1000, tz);
  await context.supabase.from('streaks').upsert({
    user_id: handle.user_id,
    current: streak.current,
    longest: streak.longest,
    last_active_day: streak.lastActiveDay || null,
  }, { onConflict: 'user_id' });
}
