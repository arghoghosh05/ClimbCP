import { describe, expect, it } from 'vitest';
import {
  generateLadder,
  localDateInTimeZone,
  type GenerateLadderInput,
  type LadderCandidate,
} from '../src/engine/ladder.js';
import type { TagScore, WeaknessResult } from '../src/engine/weakness.js';

function candidate(
  problemKey: string,
  rating: number | null,
  tags: string[],
  overrides: Partial<LadderCandidate> = {},
): LadderCandidate {
  return {
    problemKey,
    canonicalKey: problemKey,
    rating,
    tags,
    solvedCount: 1000,
    isSpecial: false,
    contestId: Number(problemKey.replace(/\D/g, '')) || 1,
    contestName: 'Round',
    contestPhase: 'FINISHED',
    name: problemKey,
    idx: 'A',
    ...overrides,
  };
}

function tag(
  name: string,
  weakness: number,
  overrides: Partial<TagScore> = {},
): TagScore {
  return {
    tag: name,
    bandLo: 1200,
    bandHi: 1600,
    attempts: 5,
    solved: 2,
    acRate: 0.6,
    wrongNorm: 0.2,
    recencyU: 0.4,
    weakness,
    status: 'scored',
    wa: 0,
    tle: 0,
    mle: 0,
    re: 0,
    friction14: 0,
    ...overrides,
  };
}

const noWeakness: WeaknessResult = { bandAcRate: 0.5, tags: [], strongTags: [] };

function input(overrides: Partial<GenerateLadderInput> = {}): GenerateLadderInput {
  return {
    userId: '00000000-0000-4000-8000-000000000001',
    localDate: '2026-12-07',
    rating: 1400,
    weakness: noWeakness,
    unexploredTags: [],
    candidates: [],
    solvedProblemKeys: [],
    solvedCanonicalKeys: [],
    recentlyServed: [],
    ...overrides,
  };
}

describe('daily ladder generation', () => {
  it('is byte-identical for the same user, local date, and inputs', () => {
    const request = input({
      weakness: noWeakness,
      unexploredTags: ['math', 'implementation'],
      candidates: [
        candidate('p1', 1400, ['implementation']),
        candidate('p2', 1500, ['math', 'implementation']),
      ],
    });
    expect(JSON.stringify(generateLadder(request))).toBe(JSON.stringify(generateLadder(request)));
  });

  it('uses the ordered cold-start tag and creates a two-unexplored-tag stretch', () => {
    const result = generateLadder(input({
      unexploredTags: ['graphs', 'math', 'implementation'],
      candidates: [
        candidate('p1', 1400, ['implementation']),
        candidate('p2', 1600, ['graphs', 'math'], { solvedCount: 500 }),
      ],
    }));
    expect(result).toHaveLength(3);
    expect(result[0]?.status).toBe('unavailable');
    expect(result[1]).toMatchObject({
      status: 'pending',
      problemKey: 'p1',
      targetTag: 'implementation',
    });
    expect(result[2]).toMatchObject({
      status: 'pending',
      problemKey: 'p2',
      targetTag: 'graphs',
      tag2: 'math',
    });
  });

  it('pairs a strong tag with the highest-ranked weak tag and never relaxes slot 3 popularity', () => {
    const weakness: WeaknessResult = {
      bandAcRate: 0.5,
      tags: [tag('weak-a', 80), tag('weak-b', 70), tag('weak-c', 60)],
      strongTags: ['strong'],
    };
    const result = generateLadder(input({
      weakness,
      candidates: [candidate('p3', 1600, ['strong', 'weak-a'], { solvedCount: 500 })],
    }));
    expect(result[2]).toMatchObject({
      status: 'pending',
      problemKey: 'p3',
      targetTag: 'strong',
      tag2: 'weak-a',
    });

    const tooRare = generateLadder(input({
      weakness,
      candidates: [candidate('p3', 1600, ['strong', 'weak-a'], { solvedCount: 499 })],
    }));
    expect(tooRare[2]?.status).toBe('unavailable');
  });

  it('applies fallbacks in order: widen, next weakest tag, then popularity relaxation', () => {
    const weakness: WeaknessResult = {
      bandAcRate: 0.5,
      tags: [
        tag('math', 80),
        tag('other-1', 75),
        tag('other-2', 70),
        tag('other-3', 65),
        tag('other-4', 60),
        tag('other-5', 55),
        tag('dp', 50),
      ],
      strongTags: [],
    };
    const widened = generateLadder(input({
      weakness,
      candidates: [
        candidate('p1', 1300, ['math']),
        candidate('p2', 1400, ['dp']),
      ],
    }));
    expect(widened[1]).toMatchObject({ problemKey: 'p1', ratingLo: 1300, ratingHi: 1500 });

    const nextTag = generateLadder(input({
      weakness,
      candidates: [candidate('p2', 1300, ['dp'])],
    }));
    expect(nextTag[1]).toMatchObject({ problemKey: 'p2', targetTag: 'dp' });

    const relaxed = generateLadder(input({
      weakness,
      candidates: [candidate('p1', 1400, ['math'], { solvedCount: 50 })],
    }));
    expect(relaxed[1]).toMatchObject({ problemKey: 'p1', targetTag: 'math' });
  });

  it('enforces every hard candidate filter and the 14-day no-repeat window', () => {
    const invalid = [
      candidate('p1', null, ['math']),
      candidate('p2', 1400, ['math'], { contestPhase: 'CODING' }),
      candidate('p3', 1400, ['math'], { contestId: null }),
      candidate('p4', 1400, ['math'], { isSpecial: true }),
      candidate('p5', 1400, ['math', '*special']),
      candidate('p6', 1400, ['math'], { contestName: 'April Fools Round' }),
      candidate('p7', 1400, ['math'], { solvedCount: 49 }),
    ];
    for (const item of invalid) {
      const request = input({ unexploredTags: ['math'], candidates: [item] });
      expect(generateLadder(request)[1]?.status, item.problemKey).toBe('unavailable');
    }

    const solvedByKey = generateLadder(input({
      unexploredTags: ['math'],
      candidates: [candidate('p8', 1400, ['math'])],
      solvedProblemKeys: ['p8'],
    }));
    expect(solvedByKey[1]?.status).toBe('unavailable');

    const solvedByCanonical = generateLadder(input({
      unexploredTags: ['math'],
      candidates: [candidate('p9', 1400, ['math'], { canonicalKey: 'same-problem' })],
      solvedCanonicalKeys: ['same-problem'],
    }));
    expect(solvedByCanonical[1]?.status).toBe('unavailable');

    const servedRecently = generateLadder(input({
      unexploredTags: ['math'],
      candidates: [candidate('p10', 1400, ['math'])],
      recentlyServed: [{ problemKey: 'p10', canonicalKey: 'p10', day: '2026-11-24' }],
    }));
    expect(servedRecently[1]?.status).toBe('unavailable');

    const servedOutsideWindow = generateLadder(input({
      unexploredTags: ['math'],
      candidates: [candidate('p11', 1400, ['math'])],
      recentlyServed: [{ problemKey: 'p11', canonicalKey: 'p11', day: '2026-11-23' }],
    }));
    expect(servedOutsideWindow[1]?.problemKey).toBe('p11');
  });

  it('limits each ladder to one problem per contest and the candidate pool to the top eight', () => {
    const weakness: WeaknessResult = {
      bandAcRate: 0.5,
      tags: [tag('math', 80), tag('dp', 60, { friction14: 1 })],
      strongTags: [],
    };
    const oneContest = generateLadder(input({
      weakness,
      candidates: [
        candidate('p1', 1300, ['dp'], { contestId: 7 }),
        candidate('p2', 1400, ['math'], { contestId: 7 }),
        candidate('p3', 1400, ['math'], { contestId: 8 }),
      ],
    }));
    expect(oneContest[0]?.problemKey).toBe('p1');
    expect(oneContest[1]?.problemKey).toBe('p3');

    const topEight = generateLadder(input({
      unexploredTags: ['math'],
      candidates: Array.from({ length: 9 }, (_, index) =>
        candidate(`p${index + 1}`, 1400, ['math'], {
          contestId: index + 1,
          solvedCount: 1000 - index * 50,
        }),
      ),
    }));
    expect(topEight[1]?.problemKey).not.toBe('p9');
  });

  it('prefers a different core tag when the weakest-tag fallback overlaps the warm-up', () => {
    const weakness: WeaknessResult = {
      bandAcRate: 0.5,
      tags: [
        tag('math', 90),
        tag('dp', 80, { friction14: 1 }),
        tag('greedy', 70),
      ],
      strongTags: [],
    };
    const result = generateLadder(input({
      weakness,
      candidates: [
        candidate('p1', 1300, ['dp'], { contestId: 1 }),
        candidate('p2', 1300, ['dp'], { contestId: 2 }),
        candidate('p3', 1300, ['greedy'], { contestId: 3 }),
      ],
    }));
    expect(result[0]?.targetTag).toBe('dp');
    expect(result[1]?.targetTag).toBe('greedy');
  });

  it('computes different local dates at UTC boundaries in two time zones', () => {
    const instant = Date.parse('2026-12-07T01:00:00.000Z');
    expect(localDateInTimeZone(instant, 'America/Los_Angeles')).toBe('2026-12-06');
    expect(localDateInTimeZone(instant, 'Asia/Dhaka')).toBe('2026-12-07');
  });
});
