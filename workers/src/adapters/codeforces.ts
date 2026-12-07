import type {
  AcquireSlot,
  NormalizedContest,
  NormalizedProblem,
  NormalizedSubmission,
  PlatformAdapter,
} from './types.js';

export type HttpFetch = (input: string) => Promise<{ ok: boolean; status: number; json(): Promise<unknown> }>;

export function normalizeHandle(raw: string): { handle: string; key: string } {
  const handle = raw.trim();
  if (!/^[A-Za-z0-9_.-]{3,24}$/.test(handle)) {
    throw new Error('INVALID_HANDLE');
  }
  return { handle, key: handle.toLowerCase() };
}

function canonicalKey(problem: { contestId: number; name: string }): string {
  const normalized = problem.name.trim().replace(/\s+/g, ' ').toLowerCase();
  return normalized.replace(/[^\p{L}\p{N}]+/gu, '-').replace(/^-|-$/g, '');
}

export function createCodeforcesAdapter(
  acquireSlot: AcquireSlot,
  httpFetch: HttpFetch = async (input) => fetch(input) as unknown as Promise<{ ok: boolean; status: number; json(): Promise<unknown> }>,
): PlatformAdapter {
  const baseUrl = 'https://codeforces.com/api';

  async function get<T>(path: string, maxWaitMs = 8000): Promise<T> {
    for (let retry = 0; retry <= 3; retry++) {
      const slot = await acquireSlot('codeforces', maxWaitMs);
      if (!slot) throw new Error('CF_BUSY');
      const waitMs = Math.max(0, slot.getTime() - Date.now());
      if (waitMs) await new Promise((resolve) => setTimeout(resolve, waitMs));

      const response = await httpFetch(`${baseUrl}/${path}`);
      if (response.ok) {
        const body = await response.json() as { status: 'OK' | 'FAILED'; result?: T; comment?: string };
        if (body.status === 'OK' && body.result !== undefined) return body.result;
        if (body.status === 'FAILED') {
          if (body.comment === 'Call limit exceeded') {
            await new Promise((resolve) => setTimeout(resolve, [2000, 4000, 8000][retry]));
            continue;
          }
          if (body.comment?.toLowerCase().includes('not found')) throw new Error('CF_NOT_FOUND');
          throw new Error(`CF_FAILED:${body.comment ?? 'unknown'}`);
        }
      }
      if (response.status === 503 || response.status === 429 || retry < 3) {
        if (retry >= 3) throw new Error(`CF_HTTP_${response.status}`);
        await new Promise((resolve) => setTimeout(resolve, [2000, 4000, 8000][retry]));
        continue;
      }
      throw new Error(`CF_HTTP_${response.status}`);
    }
    throw new Error('CF_RETRY_EXHAUSTED');
  }

  return {
    id: 'codeforces',
    capabilities: {
      rating: true,
      tags: true,
      problemRatings: true,
      submissions: true,
      contests: true,
      verification: ['profile_field', 'compile_error'],
    },
    minIntervalMs: 2100,
    normalizeHandle,
    async fetchProfile(rawHandle) {
      const { handle } = normalizeHandle(rawHandle);
      const users = await get<Array<{
        handle: string;
        rating?: number;
        maxRating?: number;
        rank?: string;
      }>>(`user.info?handles=${encodeURIComponent(handle)}`);
      const user = users[0];
      if (!user) throw new Error('CF_NOT_FOUND');
      const status = await get<Array<unknown>>(
        `user.status?handle=${encodeURIComponent(handle)}&from=1&count=10000`,
      );
      const solved = new Set<string>();
      for (const item of status) {
        const submission = item as { verdict?: string; problem?: { contestId?: number; index?: string } };
        if (submission.verdict === 'OK' && submission.problem?.contestId !== undefined && submission.problem.index) {
          solved.add(`${submission.problem.contestId}${submission.problem.index}`);
        }
      }
      return {
        ...(user.rating !== undefined ? { rating: user.rating } : {}),
        ...(user.maxRating !== undefined ? { maxRating: user.maxRating } : {}),
        ...(user.rank !== undefined ? { rank: user.rank } : {}),
        solvedCount: solved.size,
      };
    },
    async fetchRatingHistory(rawHandle) {
      const { handle } = normalizeHandle(rawHandle);
      const ratings = await get<Array<{ ratingUpdateTimeSeconds: number; newRating: number }>>(
        `user.rating?handle=${encodeURIComponent(handle)}`,
      );
      return ratings.slice(-60).map((item) => ({ t: item.ratingUpdateTimeSeconds, rating: item.newRating }));
    },
    async fetchSubmissions(rawHandle, cursor) {
      const { handle } = normalizeHandle(rawHandle);
      if (cursor) return { items: [], done: true };
      const status = await get<Array<{
        id: number;
        problem: { contestId: number; index: string };
        verdict: string;
        creationTimeSeconds: number;
        contestId?: number;
        participantType?: string;
      }>>(`user.status?handle=${encodeURIComponent(handle)}&from=1&count=10000`);
      const verdictMap: Record<string, NormalizedSubmission['verdict']> = {
        OK: 'AC', WRONG_ANSWER: 'WA', TIME_LIMIT_EXCEEDED: 'TLE',
        MEMORY_LIMIT_EXCEEDED: 'MLE', RUNTIME_ERROR: 'RE',
        COMPILATION_ERROR: 'CE',
      };
      return {
        items: status.map((item) => ({
          externalId: item.id,
          problemKey: `${item.problem.contestId}${item.problem.index}`,
          verdict: verdictMap[item.verdict] ?? 'OTHER',
          submittedAt: item.creationTimeSeconds,
          ...(item.contestId !== undefined ? { contestId: item.contestId } : {}),
          ...(item.participantType !== undefined ? { participantType: item.participantType } : {}),
        })),
        done: true,
      };
    },
    async fetchProblemCatalog() {
      const data = await get<{ problems: Array<{
        contestId: number;
        index: string;
        name: string;
        rating?: number;
        tags: string[];
      }>; problemStatistics?: Array<{ contestId: number; index: string; solvedCount: number }> }>(
        'problemset.problems',
      );
      const solved = new Map(
        (data.problemStatistics ?? []).map((item) => [`${item.contestId}${item.index}`, item.solvedCount]),
      );
      return data.problems.map((problem): NormalizedProblem => {
        const isSpecial = problem.tags.includes('*special')
          || problem.name.toLowerCase().includes('april fools');
        const key = `${problem.contestId}${problem.index}`;
        return {
          problemKey: key,
          name: problem.name,
          ...(problem.rating !== undefined ? { rating: problem.rating } : {}),
          tags: problem.tags,
          solvedCount: solved.get(key) ?? 0,
          isSpecial,
          canonicalKey: canonicalKey(problem),
          contestId: problem.contestId,
          idx: problem.index,
        };
      });
    },
    async fetchContests() {
      const contests = await get<Array<{
        id: number;
        name: string;
        startTimeSeconds?: number;
        durationSeconds: number;
        phase: string;
        type: string;
      }>>('contest.list');
      return contests.map((contest): NormalizedContest => ({
        contestId: contest.id,
        name: contest.name,
        ...(contest.startTimeSeconds !== undefined ? { startTime: contest.startTimeSeconds } : {}),
        durationS: contest.durationSeconds,
        phase: contest.phase,
        type: contest.type,
      }));
    },
  };
}
