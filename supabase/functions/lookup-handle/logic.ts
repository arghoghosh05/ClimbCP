export interface PublicLookupInput {
  platform: string;
  handle: string;
}

export function normalizeLookupInput(input: unknown): PublicLookupInput {
  if (!input || typeof input !== 'object') throw new Error('INVALID_INPUT');
  const value = input as Record<string, unknown>;
  if (value.platform !== 'codeforces') throw new Error('UNSUPPORTED_PLATFORM');
  if (typeof value.handle !== 'string') throw new Error('INVALID_INPUT');
  const handle = value.handle.trim();
  if (!/^[A-Za-z0-9_.-]{3,24}$/.test(handle)) throw new Error('INVALID_INPUT');
  return { platform: 'codeforces', handle };
}

export function cacheAgeSeconds(fetchedAt: string, now = Date.now()): number {
  return Math.max(0, Math.floor((now - new Date(fetchedAt).getTime()) / 1000));
}

export function isCacheFresh(fetchedAt: string, now = Date.now()): boolean {
  return cacheAgeSeconds(fetchedAt, now) < 30 * 60;
}

export function distinctSolvedCount(status: Array<{
  verdict?: string;
  problem?: { contestId?: number; index?: string };
}>): number {
  const keys = new Set<string>();
  for (const submission of status) {
    if (submission.verdict !== 'OK') continue;
    const contestId = submission.problem?.contestId;
    const index = submission.problem?.index;
    if (contestId !== undefined && index) keys.add(`${contestId}${index}`);
  }
  return keys.size;
}

export function topTagDistribution(
  status: Array<{ verdict?: string; problem?: { contestId?: number; index?: string } }>,
  problemCatalog: Array<{ problem_key: string; tags: string[] | null }>,
): Array<{ tag: string; solved: number }> {
  const tagsByProblem = new Map(
    problemCatalog.map((problem) => [problem.problem_key, problem.tags ?? []]),
  );
  const solvedProblems = new Set<string>();
  for (const submission of status) {
    if (submission.verdict !== 'OK') continue;
    const contestId = submission.problem?.contestId;
    const index = submission.problem?.index;
    if (contestId !== undefined && index) solvedProblems.add(`${contestId}${index}`);
  }
  const counts = new Map<string, number>();
  for (const problemKey of solvedProblems) {
    for (const tag of tagsByProblem.get(problemKey) ?? []) {
      if (tag.startsWith('*')) continue;
      counts.set(tag, (counts.get(tag) ?? 0) + 1);
    }
  }
  return [...counts.entries()]
    .map(([tag, solved]) => ({ tag, solved }))
    .sort((a, b) => b.solved - a.solved || a.tag.localeCompare(b.tag))
    .slice(0, 12);
}
