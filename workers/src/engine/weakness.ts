export type Verdict = 'AC' | 'WA' | 'TLE' | 'MLE' | 'RE' | 'CE' | 'OTHER';

export interface RatedProblem {
  problemKey: string;
  canonicalKey: string;
  rating: number | null;
  tags: string[];
  solvedCount: number;
  isSpecial: boolean;
  contestId: number | null;
  contestName: string | null;
  contestPhase: string | null;
  name: string;
  idx: string | null;
}

export interface EngineSubmission {
  problemKey: string;
  verdict: Verdict;
  submittedAt: number;
}

export interface SolvedProblemRating {
  problemKey: string;
  rating: number | null;
  firstAcAt: number | null;
}

export interface EffectiveRating {
  rating: number;
  snappedRating: number;
  bandLo: number;
  bandHi: number;
}

export interface TagScore {
  tag: string;
  bandLo: number;
  bandHi: number;
  attempts: number;
  solved: number;
  acRate: number | null;
  wrongNorm: number | null;
  recencyU: number | null;
  weakness: number | null;
  status: 'scored' | 'unexplored';
  wa: number;
  tle: number;
  mle: number;
  re: number;
  friction14: number;
}

export interface WeaknessResult {
  bandAcRate: number;
  tags: TagScore[];
  strongTags: string[];
}

const DAY_MS = 24 * 60 * 60 * 1000;
const IGNORED_VERDICTS = new Set<Verdict>(['CE', 'OTHER']);
const WRONG_VERDICTS = new Set<Verdict>(['WA', 'TLE', 'MLE', 'RE']);

export function effectiveRating(
  currentRating: number | null,
  solvedProblems: SolvedProblemRating[],
  now: number,
): EffectiveRating {
  let rating = currentRating;
  if (rating == null) {
    const distinct = new Map<string, SolvedProblemRating>();
    for (const problem of solvedProblems) {
      if (problem.firstAcAt == null || problem.rating == null) continue;
      const current = distinct.get(problem.problemKey);
      if (current == null || problem.firstAcAt > current.firstAcAt!) {
        distinct.set(problem.problemKey, problem);
      }
    }

    const allRatings = [...distinct.values()].map(({ rating: value, firstAcAt }) => ({
      rating: value!,
      firstAcAt: firstAcAt!,
    }));
    const recent = allRatings.filter(({ firstAcAt }) => firstAcAt >= now - 365 * DAY_MS);
    const source = recent.length >= 10 ? recent : allRatings;
    if (source.length < 10) {
      rating = 800;
    } else {
      const sorted = source.map(({ rating: value }) => value).sort((a, b) => a - b);
      rating = sorted[Math.ceil(0.75 * sorted.length) - 1]!;
    }
  }

  const clamped = Math.max(800, Math.min(3500, rating));
  const snappedRating = 100 * Math.round(clamped / 100);
  return {
    rating: clamped,
    snappedRating,
    bandLo: snappedRating - 200,
    bandHi: snappedRating + 200,
  };
}

export function scoreWeakness(
  submissions: EngineSubmission[],
  problems: Map<string, RatedProblem>,
  bandLo: number,
  bandHi: number,
  now: number,
): WeaknessResult {
  const cutoff = now - 365 * DAY_MS;
  const byProblem = new Map<string, EngineSubmission[]>();

  for (const submission of submissions) {
    const problem = problems.get(submission.problemKey);
    if (
      submission.submittedAt < cutoff ||
      !problem ||
      problem.rating == null ||
      problem.rating < bandLo ||
      problem.rating > bandHi ||
      IGNORED_VERDICTS.has(submission.verdict)
    ) {
      continue;
    }
    const attempts = byProblem.get(submission.problemKey) ?? [];
    attempts.push(submission);
    byProblem.set(submission.problemKey, attempts);
  }

  const perProblem = [...byProblem.entries()]
    .map(([problemKey, attempts]) => ({
      problem: problems.get(problemKey)!,
      attempts: attempts.sort((a, b) => a.submittedAt - b.submittedAt || a.verdict.localeCompare(b.verdict)),
    }))
    .sort((a, b) => a.problem.problemKey.localeCompare(b.problem.problemKey));
  const bandAcRate = perProblem.length === 0
    ? 0.5
    : perProblem.filter(({ attempts }) => attempts.some(({ verdict }) => verdict === 'AC')).length /
      perProblem.length;
  interface TagAccumulator extends TagScore {
    wrongTotal: number;
    recencyTotal: number;
    unsolvedRecencyTotal: number;
  }
  const tags = new Map<string, TagAccumulator>();

  for (const { problem, attempts } of perProblem) {
    const tagNames = [...new Set(problem.tags.filter((tag) => !tag.startsWith('*')))].sort();
    if (tagNames.length === 0) continue;
    const firstAcIndex = attempts.findIndex(({ verdict }) => verdict === 'AC');
    const solved = firstAcIndex >= 0;
    const wrongBeforeAc = Math.min(5, attempts
      .slice(0, solved ? firstAcIndex : attempts.length)
      .filter(({ verdict }) => WRONG_VERDICTS.has(verdict)).length);
    const lastAttempt = attempts[attempts.length - 1]!;
    const daysSinceLastAttempt = Math.max(0, (now - lastAttempt.submittedAt) / DAY_MS);
    const recencyWeight = 0.5 ** (daysSinceLastAttempt / 30);
    const verdictCounts = {
      wa: attempts.filter(({ verdict }) => verdict === 'WA').length,
      tle: attempts.filter(({ verdict }) => verdict === 'TLE').length,
      mle: attempts.filter(({ verdict }) => verdict === 'MLE').length,
      re: attempts.filter(({ verdict }) => verdict === 'RE').length,
    };
    const recentCutoff = now - 14 * DAY_MS;
    const friction14 = attempts
      .filter(({ submittedAt, verdict }) =>
        submittedAt >= recentCutoff && (verdict === 'WA' || verdict === 'TLE'))
      .length;

    for (const tag of tagNames) {
      const existing = tags.get(tag) ?? {
        tag,
        bandLo,
        bandHi,
        attempts: 0,
        solved: 0,
        acRate: null,
        wrongNorm: null,
        recencyU: null,
        weakness: null,
        status: 'unexplored' as const,
        wa: 0,
        tle: 0,
        mle: 0,
        re: 0,
        friction14: 0,
        wrongTotal: 0,
        recencyTotal: 0,
        unsolvedRecencyTotal: 0,
      };
      existing.attempts++;
      existing.solved += Number(solved);
      existing.wa += verdictCounts.wa;
      existing.tle += verdictCounts.tle;
      existing.mle += verdictCounts.mle;
      existing.re += verdictCounts.re;
      existing.friction14 += friction14;
      existing.wrongTotal += wrongBeforeAc;
      existing.recencyTotal += recencyWeight;
      existing.unsolvedRecencyTotal += solved ? 0 : recencyWeight;
      tags.set(tag, existing);
    }
  }

  const scored: TagScore[] = [...tags.values()].map((tag) => {
    const { wrongTotal, recencyTotal, unsolvedRecencyTotal, ...score } = tag;
    if (tag.attempts < 3) return score;
    const acRate = (tag.solved + 2 * bandAcRate) / (tag.attempts + 2);
    const wrongNorm = wrongTotal / tag.attempts / 5;
    const totalRecency = recencyTotal;
    const unsolvedRecency = unsolvedRecencyTotal;
    const recencyU = totalRecency === 0 ? 0 : unsolvedRecency / totalRecency;
    const weakness =
      100 * (0.5 * (1 - acRate) + 0.3 * wrongNorm + 0.2 * recencyU);
    return {
      ...score,
      acRate,
      wrongNorm,
      recencyU,
      weakness,
      status: 'scored' as const,
    };
  });

  scored.sort((a, b) => {
    if (a.status !== b.status) return a.status === 'scored' ? -1 : 1;
    if (a.weakness != null && b.weakness != null && a.weakness !== b.weakness) {
      return b.weakness - a.weakness;
    }
    return b.attempts - a.attempts || a.tag.localeCompare(b.tag);
  });

  const scoredTags = scored.filter((tag) => tag.status === 'scored');
  const strongTags = scoredTags
    .filter((tag) => 100 - tag.weakness! >= 65 && tag.attempts >= 5)
    .sort((a, b) =>
      a.weakness! - b.weakness! || b.attempts - a.attempts || a.tag.localeCompare(b.tag))
    .map(({ tag }) => tag);
  if (strongTags.length === 0 && scoredTags.length > 0) {
    const highestMastery = [...scoredTags].sort((a, b) =>
      a.weakness! - b.weakness! || b.attempts - a.attempts || a.tag.localeCompare(b.tag),
    )[0]!;
    strongTags.push(highestMastery.tag);
  }

  return { bandAcRate, tags: scored, strongTags };
}
