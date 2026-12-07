import type { NormalizedContest, NormalizedProblem } from '../adapters/types.js';

export function mapCodeforcesCatalogRows(
  problems: NormalizedProblem[],
  contests: NormalizedContest[],
  fetchedAt = new Date().toISOString(),
) {
  const contestNameById = new Map(
    contests.map(({ contestId, name }) => [contestId, name]),
  );
  return {
    problems: problems.map((problem) => ({
      platform: 'codeforces',
      problem_key: problem.problemKey,
      contest_id: problem.contestId ?? null,
      idx: problem.idx ?? null,
      name: problem.name,
      contest_name: problem.contestId == null
        ? problem.contestName ?? null
        : contestNameById.get(problem.contestId) ?? problem.contestName ?? null,
      rating: problem.rating ?? null,
      tags: problem.tags,
      solved_count: problem.solvedCount,
      is_special: problem.isSpecial,
      canonical_key: problem.canonicalKey,
      fetched_at: fetchedAt,
    })),
    contests: contests.map((contest) => ({
      platform: 'codeforces',
      contest_id: contest.contestId,
      name: contest.name,
      start_time: contest.startTime == null
        ? null
        : new Date(contest.startTime * 1000).toISOString(),
      duration_s: contest.durationS,
      phase: contest.phase,
      type: contest.type,
    })),
  };
}
