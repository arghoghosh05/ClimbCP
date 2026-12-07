import { readFile } from 'node:fs/promises';
import { describe, expect, it } from 'vitest';
import {
  effectiveRating,
  scoreWeakness,
  type EngineSubmission,
  type RatedProblem,
} from '../src/engine/weakness.js';

const DAY_MS = 24 * 60 * 60 * 1000;

function problem(
  problemKey: string,
  tags: string[],
  rating = 1200,
): RatedProblem {
  return {
    problemKey,
    canonicalKey: problemKey,
    rating,
    tags,
    solvedCount: 1000,
    isSpecial: false,
    contestId: 1,
    contestName: 'Test contest',
    contestPhase: 'FINISHED',
    name: problemKey,
    idx: 'A',
  };
}

describe('effective rating', () => {
  const now = Date.parse('2026-12-07T12:00:00.000Z');

  it('uses the current rating, clamps, snaps, and creates the active band', () => {
    expect(effectiveRating(1423, [], now)).toEqual({
      rating: 1423,
      snappedRating: 1400,
      bandLo: 1200,
      bandHi: 1600,
    });
    expect(effectiveRating(4200, [], now)).toMatchObject({
      rating: 3500,
      snappedRating: 3500,
      bandLo: 3300,
      bandHi: 3700,
    });
    expect(effectiveRating(-10, [], now)).toMatchObject({
      rating: 800,
      snappedRating: 800,
      bandLo: 600,
      bandHi: 1000,
    });
  });

  it('uses 800 below ten distinct solved problems', () => {
    const solved = Array.from({ length: 9 }, (_, index) => ({
      problemKey: `${index}A`,
      rating: 800 + index * 100,
      firstAcAt: now - index * DAY_MS,
    }));
    expect(effectiveRating(null, solved, now).rating).toBe(800);
  });

  it('uses nearest-rank P75 of the recent distinct solves when ten are available', () => {
    const recent = Array.from({ length: 10 }, (_, index) => ({
      problemKey: `${index}A`,
      rating: 800 + index * 100,
      firstAcAt: now - index * DAY_MS,
    }));
    const solved = [
      ...recent,
      { problemKey: 'oldA', rating: 3500, firstAcAt: now - 400 * DAY_MS },
      { ...recent[0]!, rating: 3500 },
    ];
    expect(effectiveRating(null, solved, now).rating).toBe(1500);
  });
});

describe('weakness scoring', () => {
  it('matches hand-calculated smoothing, recency, unexplored, and friction fixture', async () => {
    const fixture = JSON.parse(
      await readFile(new URL('../../shared/fixtures/engine/weakness.json', import.meta.url), 'utf8'),
    ) as {
      now: string;
      problems: Array<{ problemKey: string; rating: number; tags: string[] }>;
      submissions: Array<{ problemKey: string; verdict: EngineSubmission['verdict']; submittedAt: string }>;
    };
    const now = Date.parse(fixture.now);
    const problems = new Map(
      fixture.problems.map(({ problemKey, ...item }) => [problemKey, problem(problemKey, item.tags, item.rating)]),
    );
    const submissions = fixture.submissions.map(({ submittedAt, ...submission }) => ({
      ...submission,
      submittedAt: Date.parse(submittedAt),
    }));
    const result = scoreWeakness(submissions, problems, 1000, 1400, now);
    const byTag = new Map(result.tags.map((tag) => [tag.tag, tag]));

    expect(result.bandAcRate).toBe(0.75);
    expect(byTag.get('math')).toMatchObject({
      status: 'scored',
      attempts: 3,
      solved: 2,
      acRate: 0.7,
      wrongNorm: expect.closeTo(1 / 3, 10),
      recencyU: expect.closeTo(0.415552070382, 6),
      weakness: expect.closeTo(33.311041407635, 6),
      wa: 4,
      tle: 1,
      friction14: 4,
    });
    expect(byTag.get('dp')).toMatchObject({
      status: 'scored',
      attempts: 3,
      acRate: 0.7,
      wrongNorm: expect.closeTo(4 / 15, 10),
      recencyU: expect.closeTo(0.342718721376, 6),
      weakness: expect.closeTo(29.854374427522, 6),
    });
    expect(byTag.get('greedy')).toMatchObject({ status: 'unexplored', attempts: 2 });
    expect(byTag.has('*special')).toBe(false);
    expect(result.strongTags).toEqual(['dp']);
  });

  it('caps wrong attempts per problem at five', () => {
    const now = Date.parse('2026-12-07T12:00:00.000Z');
    const attempts: EngineSubmission[] = [
      ...Array.from({ length: 8 }, (_, index) => ({
        problemKey: 'p',
        verdict: 'WA' as const,
        submittedAt: now - (8 - index) * 1000,
      })),
      { problemKey: 'p', verdict: 'AC', submittedAt: now },
      { problemKey: 'q', verdict: 'AC', submittedAt: now },
      { problemKey: 'r', verdict: 'AC', submittedAt: now },
    ];
    const problems = new Map([
      ['p', problem('p', ['math'])],
      ['q', problem('q', ['math'])],
      ['r', problem('r', ['math'])],
    ]);
    const math = scoreWeakness(attempts, problems, 1000, 1400, now).tags[0]!;
    expect(math.wrongNorm).toBeCloseTo(1 / 3, 10);
  });

  it('breaks ranking ties by attempts then alphabetically and selects the highest-mastery fallback', () => {
    const now = Date.parse('2026-12-07T12:00:00.000Z');
    const submissions = Array.from({ length: 6 }, (_, index) => ({
      problemKey: `p${index}`,
      verdict: 'AC' as const,
      submittedAt: now - index * 1000,
    }));
    const problems = new Map(
      submissions.map(({ problemKey }, index) => [
        problemKey,
        problem(problemKey, index < 5 ? ['alpha', 'zeta', 'more'] : ['more']),
      ]),
    );
    const result = scoreWeakness(submissions, problems, 1000, 1400, now);
    expect(result.tags.map(({ tag }) => tag)).toEqual(['more', 'alpha', 'zeta']);
    expect(result.strongTags).toEqual(['more', 'alpha', 'zeta']);

    const fallback = scoreWeakness(
      submissions.slice(0, 3),
      new Map(
        submissions.slice(0, 3).map(({ problemKey }) => [
          problemKey,
          problem(problemKey, ['beta', 'alpha']),
        ]),
      ),
      1000,
      1400,
      now,
    );
    expect(fallback.strongTags).toEqual(['alpha']);
  });
});
