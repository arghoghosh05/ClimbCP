import { describe, expect, it } from 'vitest';
import { mapCodeforcesCatalogRows } from '../src/sync/catalog.js';

describe('Codeforces catalog persistence rows', () => {
  it('stores contest phase/name and problem eligibility fields together', () => {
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
        startTime: 1_700_000_000,
        durationS: 7200,
        phase: 'FINISHED',
        type: 'CF',
      }],
      '2026-12-07T00:00:00.000Z',
    );

    expect(mapped.problems[0]).toMatchObject({
      problem_key: '1A',
      contest_id: 1,
      contest_name: 'Codeforces Round #1',
      rating: 1100,
      solved_count: 500,
      is_special: false,
    });
    expect(mapped.contests[0]).toMatchObject({
      contest_id: 1,
      name: 'Codeforces Round #1',
      phase: 'FINISHED',
      duration_s: 7200,
    });
  });
});
