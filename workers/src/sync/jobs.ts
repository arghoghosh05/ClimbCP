import type { SupabaseClient } from '@supabase/supabase-js';
import { mapVerdict } from './verdict.js';
import { deriveSolves, type SubmissionFixture } from './deriveSolves.js';
import { computeStreak } from './streak.js';
import type { AcquireSlot, CfSubmission } from './types.js';
import {
  effectiveRating,
  scoreWeakness,
  type EngineSubmission,
  type RatedProblem,
  type SolvedProblemRating,
} from '../engine/weakness.js';
import {
  generateLadder,
  localDateInTimeZone,
  unexploredCatalogTags,
  type LadderCandidate,
  type ServedProblem,
} from '../engine/ladder.js';
import {
  deriveLadderCompletions,
  type LadderCompletionSlot,
  type LadderCompletionSubmission,
} from '../engine/ladderCompletion.js';
import { effectiveRatingOffset } from '../engine/recalibration.js';

const QUERY_PAGE_SIZE = 1000;

interface ProblemDbRow {
  platform: string;
  problem_key: string;
  contest_id: number | null;
  idx: string | null;
  name: string;
  contest_name: string | null;
  rating: number | null;
  tags: string[];
  solved_count: number;
  is_special: boolean;
  canonical_key: string;
}

interface ContestDbRow {
  contest_id: number;
  name: string | null;
  phase: string | null;
}

interface UserSolveDbRow {
  handle_id: string;
  problem_key: string;
  first_ac_at: string | null;
}

interface SubmissionDbRow {
  problem_key: string;
  verdict: EngineSubmission['verdict'];
  submitted_at: string;
}

interface LadderDbRow {
  day: string;
  slot: number;
  status: string;
  problem_key: string | null;
}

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
    .select('id,user_id,status,handle,platform')
    .eq('id', handleId)
    .maybeSingle();
  if (error) throw error;
  return data?.status === 'verified' ? data : null;
}

async function fetchAllPages<T>(
  readPage: (start: number, end: number) => PromiseLike<{
    data: T[] | null;
    error: { message: string } | null;
  }>,
): Promise<T[]> {
  const rows: T[] = [];
  for (let start = 0; ; start += QUERY_PAGE_SIZE) {
    const { data, error } = await readPage(start, start + QUERY_PAGE_SIZE - 1);
    if (error) throw error;
    const page = data ?? [];
    rows.push(...page);
    if (page.length < QUERY_PAGE_SIZE) return rows;
  }
}

async function loadProblems(context: SyncContext, platform: string): Promise<ProblemDbRow[]> {
  return fetchAllPages<ProblemDbRow>((start, end) =>
    context.supabase
      .from('problems')
      .select('platform,problem_key,contest_id,idx,name,contest_name,rating,tags,solved_count,is_special,canonical_key')
      .eq('platform', platform)
      .order('problem_key')
      .range(start, end),
  );
}

async function loadContests(context: SyncContext): Promise<ContestDbRow[]> {
  return fetchAllPages<ContestDbRow>((start, end) =>
    context.supabase
      .from('contests')
      .select('contest_id,name,phase')
      .eq('platform', 'codeforces')
      .order('contest_id')
      .range(start, end),
  );
}

async function loadUserSolves(context: SyncContext, handleIds: string[]): Promise<UserSolveDbRow[]> {
  if (handleIds.length === 0) return [];
  return fetchAllPages<UserSolveDbRow>((start, end) =>
    context.supabase
      .from('solves')
      .select('handle_id,problem_key,first_ac_at')
      .in('handle_id', handleIds)
      .order('handle_id')
      .order('problem_key')
      .range(start, end),
  );
}

export function toRatedProblem(
  row: ProblemDbRow,
  contest: Pick<ContestDbRow, 'name' | 'phase'> | null,
): RatedProblem {
  return {
    problemKey: row.problem_key,
    canonicalKey: row.canonical_key,
    rating: row.rating,
    tags: row.tags ?? [],
    solvedCount: row.solved_count ?? 0,
    isSpecial: row.is_special ?? false,
    contestId: row.contest_id,
    contestName: contest?.name ?? row.contest_name,
    contestPhase: contest?.phase ?? null,
    name: row.name,
    idx: row.idx,
  };
}

async function applyLadderCompletions(
  context: SyncContext,
  handleId: string,
  submissions?: SubmissionDbRow[],
  problems?: Map<string, RatedProblem>,
): Promise<void> {
  const handle = await verifiedHandle(context, handleId);
  if (!handle) return;
  const [
    { data: profile, error: profileError },
    { data: ladderRows, error: ladderError },
  ] = await Promise.all([
    context.supabase
      .from('profiles')
      .select('tz')
      .eq('id', handle.user_id)
      .maybeSingle(),
    context.supabase
      .from('daily_ladders')
      .select('day,slot,status,problem_key')
      .eq('handle_id', handleId)
      .eq('status', 'pending'),
  ]);
  if (profileError) throw profileError;
  if (ladderError) throw ladderError;
  if (!profile?.tz) throw new Error('profile_timezone_missing');
  const rows = (ladderRows ?? []) as LadderDbRow[];
  if (rows.length === 0) return;

  const [acRows, catalogRows] = await Promise.all([
    submissions == null
      ? fetchAllPages<SubmissionDbRow>((start, end) =>
          context.supabase
            .from('submissions')
            .select('problem_key,verdict,submitted_at')
            .eq('handle_id', handleId)
            .eq('verdict', 'AC')
            .order('id')
            .range(start, end),
        )
      : Promise.resolve(submissions),
    problems == null
      ? loadProblems(context, handle.platform)
      : Promise.resolve(null),
  ]);
  const problemMap = problems ?? new Map(
    (catalogRows ?? []).map((row) => [
      row.problem_key,
      toRatedProblem(row, null),
    ]),
  );
  const canonicalByProblem = new Map(
    [...problemMap].map(([problemKey, problem]) => [
      problemKey,
      problem.canonicalKey,
    ]),
  );
  const completionSlots: LadderCompletionSlot[] = rows.map((row) => ({
    day: row.day,
    slot: row.slot,
    status: row.status,
    problemKey: row.problem_key,
    canonicalKey: row.problem_key == null
      ? null
      : canonicalByProblem.get(row.problem_key) ?? null,
  }));
  const completionSubmissions: LadderCompletionSubmission[] = acRows.map((row) => ({
    problemKey: row.problem_key,
    verdict: row.verdict,
    submittedAt: row.submitted_at,
  }));
  const completions = deriveLadderCompletions(
    completionSlots,
    completionSubmissions,
    canonicalByProblem,
    profile.tz,
  );
  if (completions.length === 0) return;

  const { error } = await context.supabase.rpc('mark_ladder_completions', {
    p_handle_id: handleId,
    p_completions: completions.map(({ day, slot, solvedAt }) => ({
      day,
      slot,
      solved_at: solvedAt,
    })),
  });
  if (error) throw error;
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

export async function runEngine(context: SyncContext, handleId: string): Promise<boolean> {
  const handle = await verifiedHandle(context, handleId);
  if (!handle || handle.platform !== 'codeforces') return false;
  const data = await fetchAllPages<SubmissionDbRow>((start, end) =>
    context.supabase
      .from('submissions')
      .select('problem_key,verdict,submitted_at')
      .eq('handle_id', handleId)
      .order('id')
      .range(start, end),
  );
  const fixtures: SubmissionFixture[] = data.map((row) => ({
    problemKey: row.problem_key,
    verdict: row.verdict,
    submittedAt: new Date(row.submitted_at).getTime() / 1000,
  }));
  const solves = deriveSolves(fixtures);
  const [problemRows, statsResult] = await Promise.all([
    loadProblems(context, 'codeforces'),
    context.supabase
      .from('public_handle_stats')
      .select('rating')
      .eq('platform', handle.platform)
      .eq('handle_key', handle.handle.toLowerCase())
      .maybeSingle(),
  ]);
  if (statsResult.error) throw statsResult.error;
  const contestRows = await loadContests(context);
  const contestsById = new Map(contestRows.map((contest) => [contest.contest_id, contest]));
  const problems = new Map<string, RatedProblem>(
    problemRows.map((row) => [
      row.problem_key,
      toRatedProblem(row, row.contest_id == null ? null : contestsById.get(row.contest_id) ?? null),
    ]),
  );
  const engineSubmissions: EngineSubmission[] = data.map((row) => ({
    problemKey: row.problem_key,
    verdict: row.verdict,
    submittedAt: new Date(row.submitted_at).getTime(),
  }));
  const now = Date.now();
  const solvedRatings: SolvedProblemRating[] = solves
    .filter((solve) => solve.firstAcAt != null)
    .map((solve) => ({
      problemKey: solve.problemKey,
      rating: problems.get(solve.problemKey)?.rating ?? null,
      firstAcAt: solve.firstAcAt == null ? null : Date.parse(solve.firstAcAt),
    }));
  const effective = effectiveRating(statsResult.data?.rating ?? null, solvedRatings, now);
  const tagScores = scoreWeakness(
    engineSubmissions,
    problems,
    effective.bandLo,
    effective.bandHi,
    now,
  );
  const { data: writeSucceeded, error: writeError } = await context.supabase.rpc(
    'replace_engine_results',
    {
      p_handle_id: handleId,
      p_solves: solves.map((solve) => ({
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
      })),
      p_tag_scores: tagScores.tags.map((tag) => ({
        tag: tag.tag,
        band_lo: tag.bandLo,
        band_hi: tag.bandHi,
        attempts: tag.attempts,
        solved: tag.solved,
        ac_rate: tag.acRate,
        wrong_norm: tag.wrongNorm,
        recency_u: tag.recencyU,
        weakness: tag.weakness,
        status: tag.status,
        wa: tag.wa,
        tle: tag.tle,
        mle: tag.mle,
        re: tag.re,
        friction14: tag.friction14,
      })),
    },
  );
  if (writeError) throw writeError;
  if (writeSucceeded === true) {
    await applyLadderCompletions(context, handleId, data, problems);
  }
  return writeSucceeded === true;
}

export async function runLadder(context: SyncContext, handleId: string): Promise<void> {
  const handle = await verifiedHandle(context, handleId);
  if (!handle || handle.platform !== 'codeforces') return;
  const [{ data: profile, error: profileError }, { data: state, error: stateError }] = await Promise.all([
    context.supabase
      .from('profiles')
      .select('tz')
      .eq('id', handle.user_id)
      .maybeSingle(),
    context.supabase
      .from('ladder_state')
      .select('mode,rating_offset,eased_until')
      .eq('handle_id', handleId)
      .maybeSingle(),
  ]);
  if (profileError) throw profileError;
  if (stateError) throw stateError;
  if (!profile?.tz) throw new Error('profile_timezone_missing');
  const timeZone = profile.tz;
  const localDate = localDateInTimeZone(Date.now(), timeZone);
  const { data: existing, error: existingError } = await context.supabase
    .from('daily_ladders')
    .select('slot')
    .eq('handle_id', handleId)
    .eq('day', localDate)
    .limit(1);
  if (existingError) throw existingError;
  if (existing && existing.length > 0) {
    await applyLadderCompletions(context, handleId);
    return;
  }

  const [{ data: verifiedHandles, error: handlesError }, { data: scoreRows, error: scoresError }] =
    await Promise.all([
      context.supabase
        .from('handles')
        .select('id,platform')
        .eq('user_id', handle.user_id)
        .eq('status', 'verified'),
      context.supabase
        .from('tag_scores')
        .select('tag,band_lo,band_hi,attempts,solved,ac_rate,wrong_norm,recency_u,weakness,status,wa,tle,mle,re,friction14')
        .eq('handle_id', handleId),
    ]);
  if (handlesError) throw handlesError;
  if (scoresError) throw scoresError;
  const ownerHandles = verifiedHandles ?? [];
  const ownerHandleIds = ownerHandles.map(({ id }) => id);
  const platformByHandle = new Map(ownerHandles.map(({ id, platform }) => [id, platform]));
  const allUserSolves = await loadUserSolves(context, ownerHandleIds);
  const platforms = [...new Set(ownerHandles.map(({ platform }) => platform))];
  const problemRowsByPlatform = new Map<string, ProblemDbRow[]>();
  const allContests = await loadContests(context);
  const contestsById = new Map(allContests.map((contest) => [contest.contest_id, contest]));
  for (const platform of platforms) {
    problemRowsByPlatform.set(platform, await loadProblems(context, platform));
  }
  const canonicalByPlatformProblem = new Map<string, string>();
  for (const [platform, rows] of problemRowsByPlatform) {
    for (const row of rows) {
      canonicalByPlatformProblem.set(`${platform}|${row.problem_key}`, row.canonical_key);
    }
  }
  const solvedProblemKeys = allUserSolves
    .filter((solve) => platformByHandle.has(solve.handle_id))
    .filter((solve) => solve.first_ac_at != null)
    .filter((solve) => platformByHandle.get(solve.handle_id) === handle.platform)
    .map(({ problem_key }) => problem_key);
  const solvedCanonicalKeys = allUserSolves
    .filter((solve) => solve.first_ac_at != null)
    .map((solve) => canonicalByPlatformProblem.get(
      `${platformByHandle.get(solve.handle_id)}|${solve.problem_key}`,
    ))
    .filter((key): key is string => key != null);

  const problemRows = problemRowsByPlatform.get(handle.platform) ?? [];
  const candidates: LadderCandidate[] = problemRows.map((row) =>
    toRatedProblem(row, row.contest_id == null ? null : contestsById.get(row.contest_id) ?? null),
  );
  const solvesForHandle = allUserSolves.filter((solve) => solve.handle_id === handleId);
  const [submissionRows, statsResult] = await Promise.all([
    fetchAllPages<SubmissionDbRow>((start, end) =>
      context.supabase
        .from('submissions')
        .select('problem_key,verdict,submitted_at')
        .eq('handle_id', handleId)
        .order('id')
        .range(start, end),
    ),
    context.supabase
    .from('public_handle_stats')
    .select('rating')
    .eq('platform', handle.platform)
    .eq('handle_key', handle.handle.toLowerCase())
    .maybeSingle(),
  ]);
  if (statsResult.error) throw statsResult.error;
  const problemMap = new Map<string, RatedProblem>(
    problemRows.map((row) => [
      row.problem_key,
      toRatedProblem(row, row.contest_id == null ? null : contestsById.get(row.contest_id) ?? null),
    ]),
  );
  const solvedRatings: SolvedProblemRating[] = solvesForHandle
    .filter(({ first_ac_at }) => first_ac_at != null)
    .map(({ problem_key, first_ac_at }) => ({
      problemKey: problem_key,
      rating: problemMap.get(problem_key)?.rating ?? null,
      firstAcAt: first_ac_at == null ? null : Date.parse(first_ac_at),
    }));
  const effective = effectiveRating(statsResult.data?.rating ?? null, solvedRatings, Date.now());
  const weakness = scoreWeakness(
    submissionRows.map((row) => ({
      problemKey: row.problem_key,
      verdict: row.verdict,
      submittedAt: Date.parse(row.submitted_at),
    })),
    problemMap,
    effective.bandLo,
    effective.bandHi,
    Date.now(),
  );
  const recentFrom = shiftLocalDate(localDate, -13);
  const { data: previousRows, error: previousError } = await context.supabase
    .from('daily_ladders')
    .select('handle_id,day,problem_key')
    .in('handle_id', ownerHandleIds)
    .gte('day', recentFrom)
    .lte('day', localDate);
  if (previousError) throw previousError;
  const recentlyServed: ServedProblem[] = (previousRows ?? []).map((row) => {
    const platform = platformByHandle.get(row.handle_id);
    return {
      problemKey: row.problem_key,
      canonicalKey: row.problem_key == null || platform == null
        ? null
        : canonicalByPlatformProblem.get(`${platform}|${row.problem_key}`) ?? null,
      day: row.day,
    };
  });
  const ladder = generateLadder({
    userId: handle.user_id,
    localDate,
    rating: effective.snappedRating,
    ratingOffset: effectiveRatingOffset({
      mode: state?.mode === 'eased' ? 'eased' : 'normal',
      ratingOffset: state?.rating_offset ?? 0,
      easedUntil: state?.eased_until ?? null,
    }, Date.now()),
    weakness,
    unexploredTags: unexploredCatalogTags(candidates, scoreRows ?? []),
    candidates,
    solvedProblemKeys: solvesForHandle
      .filter(({ first_ac_at }) => first_ac_at != null)
      .map(({ problem_key }) => problem_key),
    solvedCanonicalKeys,
    recentlyServed,
  });
  const { data: inserted, error: insertError } = await context.supabase.rpc('insert_daily_ladder', {
    p_handle_id: handleId,
    p_day: localDate,
    p_rows: ladder.map((slot) => ({
      slot: slot.slot,
      problem_key: slot.problemKey,
      target_tag: slot.targetTag,
      tag2: slot.tag2,
      rating_lo: slot.ratingLo,
      rating_hi: slot.ratingHi,
      justification: slot.justification,
      status: slot.status,
    })),
  });
  if (insertError) throw insertError;
  if (inserted !== true) return;
  await applyLadderCompletions(context, handleId, submissionRows, problemMap);
}

function shiftLocalDate(date: string, days: number): string {
  const shifted = new Date(`${date}T00:00:00.000Z`);
  shifted.setUTCDate(shifted.getUTCDate() + days);
  return shifted.toISOString().slice(0, 10);
}

export async function runStreak(context: SyncContext, handleId: string): Promise<void> {
  const handle = await verifiedHandle(context, handleId);
  if (!handle) return;
  const [{ data: profile, error: profileError }, { data: verifiedHandles, error: handlesError }] =
    await Promise.all([
      context.supabase
        .from('profiles')
        .select('tz')
        .eq('id', handle.user_id)
        .maybeSingle(),
      context.supabase
        .from('handles')
        .select('id')
        .eq('user_id', handle.user_id)
        .eq('status', 'verified'),
    ]);
  if (profileError) throw profileError;
  if (handlesError) throw handlesError;
  if (!profile?.tz) throw new Error('profile_timezone_missing');
  const verifiedHandleIds = (verifiedHandles ?? []).map(({ id }) => id);
  const acRows = await fetchAllPages<{ submitted_at: string }>((start, end) =>
    context.supabase
      .from('submissions')
      .select('submitted_at')
      .in('handle_id', verifiedHandleIds)
      .eq('verdict', 'AC')
      .order('submitted_at')
      .range(start, end),
  );
  const tz = profile.tz;
  const acTimestamps = acRows.map((row) => new Date(row.submitted_at).getTime() / 1000);
  const streak = computeStreak(acTimestamps, Date.now() / 1000, tz);
  const { error } = await context.supabase.from('streaks').upsert({
    user_id: handle.user_id,
    current: streak.current,
    longest: streak.longest,
    last_active_day: streak.lastActiveDay || null,
  }, { onConflict: 'user_id' });
  if (error) throw error;
}
