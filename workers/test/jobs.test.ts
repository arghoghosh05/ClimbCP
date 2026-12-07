import { describe, expect, it } from 'vitest';
import { generateLadder } from '../src/engine/ladder.js';
import { mapCodeforcesCatalogRows } from '../src/sync/catalog.js';
import { toRatedProblem } from '../src/sync/jobs.js';

describe('ladder catalog metadata', () => {
  it('joins contest metadata and keeps missing phases ineligible', () => {
    const mapped = mapCodeforcesCatalogRows(
      [{
        problemKey: '1A',
        name: 'Theatre Square',
        rating: 1100,
        tags: ['math'],
        solvedCount: 500,
        isSpecial: false,
        canonicalKey: 'theatre-square',
        contestId: 1,
        idx: 'A',
      }],
      [{
        contestId: 1,
        name: 'Codeforces Round #1',
        durationS: 7200,
        phase: 'FINISHED',
        type: 'CF',
      }],
    );
    const [catalogRow] = mapped.problems;
    const [contestRow] = mapped.contests;
    const finished = toRatedProblem(catalogRow!, contestRow!);
    const unjoined = toRatedProblem(catalogRow!, null);
    expect(finished).toMatchObject({
      contestName: 'Codeforces Round #1',
      contestPhase: 'FINISHED',
      rating: 1100,
      solvedCount: 500,
      isSpecial: false,
    });

    const input = {
      userId: '00000000-0000-4000-8000-000000000001',
      localDate: '2026-12-07',
      rating: 1100,
      weakness: { bandAcRate: 0.5, tags: [], strongTags: [] },
      unexploredTags: ['math'],
      candidates: [finished],
      solvedProblemKeys: [],
      solvedCanonicalKeys: [],
      recentlyServed: [],
    };
    expect(generateLadder(input)[1]).toMatchObject({
      status: 'pending',
      problemKey: '1A',
    });
    expect(generateLadder({ ...input, candidates: [unjoined] })[1]).toMatchObject({
      status: 'unavailable',
      problemKey: null,
    });
  });
});
