import { randomUUID } from 'node:crypto';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { runEngine, runLadder, runStreak, type SyncContext } from '../src/sync/jobs.js';

const supabaseUrl = process.env.SUPABASE_URL;
const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
const integrationEnabled = Boolean(supabaseUrl && serviceRoleKey);

describe.skipIf(!integrationEnabled)('local Supabase engine and ladder integration', () => {
  let supabase: SupabaseClient;
  let context: SyncContext;
  let userId: string;
  let handleId: string;
  let siblingHandleId: string;
  let handle: string;
  let contestIds: number[];
  let problemKeys: string[];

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
    siblingHandleId = randomUUID();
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
    const { error: siblingHandleError } = await supabase.from('handles').insert({
      id: siblingHandleId,
      user_id: userId,
      platform: 'codeforces',
      handle: `${handle}Sib`,
      status: 'verified',
      verified_at: new Date().toISOString(),
    });
    if (siblingHandleError) throw siblingHandleError;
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
        contest_name: null,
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
        contest_name: null,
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
        contest_name: null,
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
        contest_name: null,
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
    expect(
      solves?.filter(({ first_ac_at }) => first_ac_at != null).map(({ problem_key }) => problem_key).sort(),
    ).toEqual([problemKeys[0], problemKeys[1]].sort());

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
      .select('slot,problem_key,status,target_tag,tag2,justification_src,day')
      .eq('handle_id', handleId)
      .order('slot');
    if (firstError) throw firstError;
    expect(firstLadder).toHaveLength(3);
    expect(firstLadder?.map(({ status }) => status)).toEqual(['pending', 'pending', 'pending']);
    const selectedProblemKeys = firstLadder?.map(({ problem_key }) => problem_key);
    expect(selectedProblemKeys?.every((problemKey) => !solves?.some(
      (solve) => solve.problem_key === problemKey && solve.first_ac_at != null,
    ))).toBe(true);
    expect(new Set(selectedProblemKeys ?? []).size).toBe(3);
    expect(selectedProblemKeys?.every((problemKey) => problemKeys.slice(2).includes(problemKey!))).toBe(true);
    expect(firstLadder?.every(({ justification_src }) => justification_src === 'template')).toBe(true);
    const slotTwoProblemKey = firstLadder![1]!.problem_key!;

    await runLadder(context, handleId);
    const { data: secondLadder, error: secondError } = await supabase
      .from('daily_ladders')
      .select('slot,problem_key,status,target_tag,tag2,justification_src,day')
      .eq('handle_id', handleId)
      .order('slot');
    if (secondError) throw secondError;
    expect(secondLadder).toEqual(firstLadder);

    const earliestAc = new Date(Date.now() + 1000).toISOString();
    const laterAc = new Date(Date.parse(earliestAc) + 1000).toISOString();
    const externalId = Date.now() + 100;
    const { error: laterAcError } = await supabase.from('submissions').insert([
      {
        handle_id: handleId,
        external_id: externalId,
        problem_key: slotTwoProblemKey,
        verdict: 'AC',
        submitted_at: laterAc,
      },
      {
        handle_id: handleId,
        external_id: externalId + 1,
        problem_key: slotTwoProblemKey,
        verdict: 'AC',
        submitted_at: earliestAc,
      },
    ]);
    if (laterAcError) throw laterAcError;
    await runEngine(context, handleId);
    const { data: solvedLadder, error: solvedLadderError } = await supabase
      .from('daily_ladders')
      .select('status,solved_at')
      .eq('handle_id', handleId)
      .eq('problem_key', slotTwoProblemKey)
      .single();
    if (solvedLadderError) throw solvedLadderError;
    expect(solvedLadder?.status).toBe('solved');
    expect(Date.parse(solvedLadder!.solved_at)).toBe(Date.parse(earliestAc));

    const slotThreeKey = firstLadder![2]!.problem_key!;
    const concurrentEarliestAc = new Date(Date.parse(laterAc) + 1000).toISOString();
    const concurrentLaterAc = new Date(Date.parse(concurrentEarliestAc) + 1000).toISOString();
    const { error: slotThreeAcError } = await supabase.from('submissions').insert([
      {
        handle_id: handleId,
        external_id: externalId + 2,
        problem_key: slotThreeKey,
        verdict: 'AC',
        submitted_at: concurrentLaterAc,
      },
      {
        handle_id: handleId,
        external_id: externalId + 3,
        problem_key: slotThreeKey,
        verdict: 'AC',
        submitted_at: concurrentEarliestAc,
      },
    ]);
    if (slotThreeAcError) throw slotThreeAcError;
    const completion = [{
      day: firstLadder![2]!.day,
      slot: 3,
      solved_at: concurrentEarliestAc,
    }];
    const concurrentUpdates = await Promise.all([
      supabase.rpc('mark_ladder_completions', {
        p_handle_id: handleId,
        p_completions: completion,
      }),
      supabase.rpc('mark_ladder_completions', {
        p_handle_id: handleId,
        p_completions: completion,
      }),
    ]);
    for (const result of concurrentUpdates) {
      if (result.error) throw result.error;
    }

    await runEngine(context, handleId);
    const { data: solvedSlotThree, error: solvedSlotThreeError } = await supabase
      .from('daily_ladders')
      .select('status,solved_at')
      .eq('handle_id', handleId)
      .eq('problem_key', slotThreeKey)
      .single();
    if (solvedSlotThreeError) throw solvedSlotThreeError;
    expect(solvedSlotThree?.status).toBe('solved');
    expect(Date.parse(solvedSlotThree!.solved_at)).toBe(Date.parse(concurrentEarliestAc));

    await runLadder(context, handleId);
    const { data: rerunLadder, error: rerunError } = await supabase
      .from('daily_ladders')
      .select('status,solved_at')
      .eq('handle_id', handleId)
      .eq('problem_key', slotTwoProblemKey)
      .single();
    if (rerunError) throw rerunError;
    expect(rerunLadder).toEqual(solvedLadder);
  });

  it('marks a late-night AC only in the matching Dhaka ladder day', async () => {
    const { error: timezoneError } = await supabase
      .from('profiles')
      .update({ tz: 'Asia/Dhaka' })
      .eq('id', userId);
    if (timezoneError) throw timezoneError;

    const problemKey = problemKeys[0]!;
    const lateNight = '2024-03-10T17:59:59.000Z';
    const nextDay = '2024-03-10T18:00:00.000Z';
    const { error: ladderError } = await supabase
      .from('daily_ladders')
      .insert([
        {
          handle_id: handleId,
          day: '2024-03-10',
          slot: 1,
          problem_key: problemKey,
          status: 'pending',
        },
        {
          handle_id: handleId,
          day: '2024-03-11',
          slot: 1,
          problem_key: problemKey,
          status: 'pending',
        },
      ]);
    if (ladderError) throw ladderError;
    const externalId = Date.now() + 200;
    const { error: submissionsError } = await supabase.from('submissions').insert([
      {
        handle_id: handleId,
        external_id: externalId,
        problem_key: problemKey,
        verdict: 'AC',
        submitted_at: lateNight,
      },
      {
        handle_id: handleId,
        external_id: externalId + 1,
        problem_key: problemKey,
        verdict: 'AC',
        submitted_at: nextDay,
      },
    ]);
    if (submissionsError) throw submissionsError;

    await runEngine(context, handleId);
    const { data: boundaryRows, error: boundaryError } = await supabase
      .from('daily_ladders')
      .select('day,status,solved_at')
      .eq('handle_id', handleId)
      .eq('problem_key', problemKey)
      .in('day', ['2024-03-10', '2024-03-11'])
      .order('day');
    if (boundaryError) throw boundaryError;
    expect(
      boundaryRows?.map((row) => ({
        ...row,
        solved_at: new Date(row.solved_at).toISOString(),
      })),
    ).toEqual([
      { day: '2024-03-10', status: 'solved', solved_at: lateNight },
      { day: '2024-03-11', status: 'solved', solved_at: nextDay },
    ]);
  });

  it('computes streak activity across verified handles including an old-problem re-AC', async () => {
    const { error: timezoneError } = await supabase
      .from('profiles')
      .update({ tz: 'UTC' })
      .eq('id', userId);
    if (timezoneError) throw timezoneError;
    const now = new Date();
    const today = now.toISOString().slice(0, 10);
    const todayStart = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate());
    const yesterdayAc = new Date(todayStart - 12 * 60 * 60 * 1000).toISOString();
    const { error: activityError } = await supabase.from('submissions').insert([
      {
        handle_id: handleId,
        external_id: Date.now() + 300,
        problem_key: problemKeys[0]!,
        verdict: 'AC',
        submitted_at: yesterdayAc,
      },
      {
        handle_id: siblingHandleId,
        external_id: Date.now() + 301,
        problem_key: problemKeys[0]!,
        verdict: 'AC',
        submitted_at: now.toISOString(),
      },
    ]);
    if (activityError) throw activityError;

    await runStreak(context, handleId);
    const { data: streak, error: streakError } = await supabase
      .from('streaks')
      .select('current,last_active_day')
      .eq('user_id', userId)
      .single();
    if (streakError) throw streakError;
    expect(streak?.last_active_day).toBe(today);
    expect(streak?.current).toBeGreaterThanOrEqual(2);
  });
});
