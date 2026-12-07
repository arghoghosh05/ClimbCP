import { randomUUID } from 'node:crypto';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { runEngine, runLadder, type SyncContext } from '../src/sync/jobs.js';

const supabaseUrl = process.env.SUPABASE_URL;
const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
const integrationEnabled = Boolean(supabaseUrl && serviceRoleKey);

describe.skipIf(!integrationEnabled)('local Supabase engine and ladder integration', () => {
  let supabase: SupabaseClient;
  let context: SyncContext;
  let userId: string;
  let handleId: string;
  let handle: string;
  let contestIds: number[];
  let problemKeys: string[];
  let slotOneProblemKey: string;

  beforeAll(async () => {
    if (!supabaseUrl || !serviceRoleKey) throw new Error('Supabase integration environment is missing');
    supabase = createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false },
    });
    const userEmail = `engine-${randomUUID()}@integration.test`;
    const { data: userResult, error: userError } = await supabase.auth.admin.createUser({
      email: userEmail,
      email_confirm: true,
    });
    if (userError) throw userError;
    userId = userResult.user.id;
    handleId = randomUUID();
    handle = `Engine${randomUUID().replaceAll('-', '').slice(0, 12)}`;
    const contestBase = 2_000_000_000 + (Date.now() % 100_000_000);
    contestIds = [
      contestBase + 1,
      contestBase + 2,
      contestBase + 3,
      contestBase + 10,
      contestBase + 11,
      contestBase + 12,
    ];
    problemKeys = [
      `${contestIds[0]}A`,
      `${contestIds[1]}A`,
      `${contestIds[2]}A`,
      `${contestIds[3]}A`,
      `${contestIds[4]}A`,
      `${contestIds[5]}A`,
    ];
    const { error: profileError } = await supabase.from('profiles').upsert({
      id: userId,
      tz: 'UTC',
    });
    if (profileError) throw profileError;
    const { error: handleError } = await supabase.from('handles').insert({
      id: handleId,
      user_id: userId,
      platform: 'codeforces',
      handle,
      status: 'verified',
      verified_at: new Date().toISOString(),
    });
    if (handleError) throw handleError;
    const { error: statsError } = await supabase.from('public_handle_stats').upsert({
      platform: 'codeforces',
      handle_key: handle.toLowerCase(),
      handle,
      rating: 1400,
      max_rating: 1400,
      solved_count: 2,
      tag_distribution: [],
      rating_history: [],
      fetched_at: new Date().toISOString(),
    });
    if (statsError) throw statsError;

    const contestRows = contestIds.map((contest_id) => ({
      platform: 'codeforces',
      contest_id,
      name: 'Phase 3 integration round',
      phase: 'FINISHED',
    }));
    const { error: contestsError } = await supabase.from('contests').insert(contestRows);
    if (contestsError) throw contestsError;
    const problemRows = [
      ...contestIds.slice(0, 3).map((contest_id, index) => ({
        platform: 'codeforces',
        problem_key: problemKeys[index]!,
        contest_id,
        idx: 'A',
        name: `Solved fixture ${index}`,
        contest_name: 'Phase 3 integration round',
        rating: 1400,
        tags: ['dp', 'math'],
        solved_count: 1000,
        is_special: false,
        canonical_key: `fixture-solved-${index}`,
      })),
      {
        platform: 'codeforces',
        problem_key: problemKeys[3]!,
        contest_id: contestIds[3]!,
        idx: 'A',
        name: 'Warm-up fixture',
        contest_name: 'Phase 3 integration round',
        rating: 1300,
        tags: ['math'],
        solved_count: 1000,
        is_special: false,
        canonical_key: 'fixture-warm-up',
      },
      {
        platform: 'codeforces',
        problem_key: problemKeys[4]!,
        contest_id: contestIds[4]!,
        idx: 'A',
        name: 'Core fixture',
        contest_name: 'Phase 3 integration round',
        rating: 1400,
        tags: ['dp'],
        solved_count: 1000,
        is_special: false,
        canonical_key: 'fixture-core',
      },
      {
        platform: 'codeforces',
        problem_key: problemKeys[5]!,
        contest_id: contestIds[5]!,
        idx: 'A',
        name: 'Stretch fixture',
        contest_name: 'Phase 3 integration round',
        rating: 1600,
        tags: ['dp', 'math'],
        solved_count: 1000,
        is_special: false,
        canonical_key: 'fixture-stretch',
      },
    ];
    const { error: problemsError } = await supabase.from('problems').insert(problemRows);
    if (problemsError) throw problemsError;

    const now = Date.now();
    const submissionRows = [
      { problem_key: problemKeys[0]!, verdict: 'WA', submitted_at: new Date(now - 3 * 86400000).toISOString() },
      { problem_key: problemKeys[0]!, verdict: 'AC', submitted_at: new Date(now - 2 * 86400000).toISOString() },
      { problem_key: problemKeys[1]!, verdict: 'WA', submitted_at: new Date(now - 86400000).toISOString() },
      { problem_key: problemKeys[1]!, verdict: 'AC', submitted_at: new Date(now - 86400000 + 1000).toISOString() },
      { problem_key: problemKeys[2]!, verdict: 'WA', submitted_at: new Date(now - 5000).toISOString() },
    ].map((row, index) => ({
      ...row,
      handle_id: handleId,
      external_id: now + index,
      contest_id: contestIds[index < 2 ? 0 : index < 4 ? 1 : 2],
    }));
    const { error: submissionsError } = await supabase.from('submissions').insert(submissionRows);
    if (submissionsError) throw submissionsError;

    context = {
      supabase,
      acquireSlot: async () => {
        throw new Error('engine integration must not call Codeforces');
      },
      httpGet: async () => {
        throw new Error('engine integration must not call Codeforces');
      },
    };
  }, 30_000);

  afterAll(async () => {
    if (!supabase) return;
    if (userId) {
      const { error } = await supabase.auth.admin.deleteUser(userId);
      if (error) throw error;
    }
    if (problemKeys?.length) {
      const { error } = await supabase
        .from('problems')
        .delete()
        .eq('platform', 'codeforces')
        .in('problem_key', problemKeys);
      if (error) throw error;
    }
    if (contestIds?.length) {
      const { error } = await supabase
        .from('contests')
        .delete()
        .eq('platform', 'codeforces')
        .in('contest_id', contestIds);
      if (error) throw error;
    }
  });

  it('rebuilds solves, creates three ladder slots idempotently, and marks a later AC solved', async () => {
    await runEngine(context, handleId);
    const { data: solves, error: solvesError } = await supabase
      .from('solves')
      .select('problem_key,first_ac_at')
      .eq('handle_id', handleId);
    if (solvesError) throw solvesError;
    expect(solves).toHaveLength(3);

    const { data: scores, error: scoresError } = await supabase
      .from('tag_scores')
      .select('tag,status')
      .eq('handle_id', handleId);
    if (scoresError) throw scoresError;
    expect(scores?.map(({ tag, status }) => [tag, status])).toEqual([
      ['dp', 'scored'],
      ['math', 'scored'],
    ]);

    await runLadder(context, handleId);
    const { data: firstLadder, error: firstError } = await supabase
      .from('daily_ladders')
      .select('slot,problem_key,status,target_tag,tag2,justification_src')
      .eq('handle_id', handleId)
      .order('slot');
    if (firstError) throw firstError;
    expect(firstLadder).toHaveLength(3);
    expect(firstLadder?.map(({ status }) => status)).toEqual(['pending', 'pending', 'pending']);
    expect(firstLadder?.map(({ problem_key }) => problem_key)).toEqual([
      problemKeys[3],
      problemKeys[4],
      problemKeys[5],
    ]);
    expect(firstLadder?.every(({ justification_src }) => justification_src === 'template')).toBe(true);
    slotOneProblemKey = firstLadder![0]!.problem_key!;

    await runLadder(context, handleId);
    const { data: secondLadder, error: secondError } = await supabase
      .from('daily_ladders')
      .select('slot,problem_key,status,target_tag,tag2,justification_src')
      .eq('handle_id', handleId)
      .order('slot');
    if (secondError) throw secondError;
    expect(secondLadder).toEqual(firstLadder);

    const { error: laterAcError } = await supabase.from('submissions').insert({
      handle_id: handleId,
      external_id: Date.now() + 100,
      problem_key: slotOneProblemKey,
      verdict: 'AC',
      submitted_at: new Date(Date.now() + 1000).toISOString(),
    });
    if (laterAcError) throw laterAcError;
    await runEngine(context, handleId);
    const { data: solvedLadder, error: solvedLadderError } = await supabase
      .from('daily_ladders')
      .select('status,solved_at')
      .eq('handle_id', handleId)
      .eq('problem_key', slotOneProblemKey)
      .single();
    if (solvedLadderError) throw solvedLadderError;
    expect(solvedLadder?.status).toBe('solved');
    expect(solvedLadder?.solved_at).not.toBeNull();
  });
});
