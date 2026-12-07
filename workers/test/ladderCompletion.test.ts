import { describe, expect, it } from 'vitest';
import { deriveLadderCompletions } from '../src/engine/ladderCompletion.js';

const canonicalByProblem = new Map([
  ['1420C', 'army'],
  ['1421C', 'army'],
  ['1A', 'theatre-square'],
]);

function slot(overrides: Partial<Parameters<typeof deriveLadderCompletions>[0][number]> = {}) {
  return {
    day: '2026-12-07',
    slot: 2,
    status: 'pending',
    problemKey: '1420C',
    canonicalKey: 'army',
    ...overrides,
  };
}

function submission(
  problemKey: string,
  submittedAt: string,
  verdict = 'AC',
) {
  return { problemKey, submittedAt, verdict };
}

describe('ladder completion selection', () => {
  it('uses the Dhaka local-day half-open window at fixed UTC boundaries', () => {
    const result = deriveLadderCompletions(
      [slot()],
      [
        submission('1420C', '2026-12-06T17:59:59.000Z'),
        submission('1420C', '2026-12-06T18:00:00.000Z'),
        submission('1420C', '2026-12-07T17:59:59.000Z'),
        submission('1420C', '2026-12-07T18:00:00.000Z'),
      ],
      canonicalByProblem,
      'Asia/Dhaka',
    );

    expect(result).toEqual([
      { day: '2026-12-07', slot: 2, solvedAt: '2026-12-06T18:00:00.000Z' },
    ]);
  });

  it('uses the local day across the Los Angeles spring DST transition', () => {
    const result = deriveLadderCompletions(
      [slot({ day: '2024-03-10' })],
      [
        submission('1420C', '2024-03-10T07:59:59.000Z'),
        submission('1420C', '2024-03-10T08:00:00.000Z'),
        submission('1420C', '2024-03-11T06:59:59.000Z'),
        submission('1420C', '2024-03-11T07:00:00.000Z'),
      ],
      canonicalByProblem,
      'America/Los_Angeles',
    );

    expect(result).toEqual([
      { day: '2024-03-10', slot: 2, solvedAt: '2024-03-10T08:00:00.000Z' },
    ]);
  });

  it('matches canonical twins and ignores non-AC submissions', () => {
    const result = deriveLadderCompletions(
      [slot()],
      [
        submission('1421C', '2026-12-07T02:00:00.000Z', 'WA'),
        submission('1421C', '2026-12-07T03:00:00.000Z'),
      ],
      canonicalByProblem,
      'Asia/Dhaka',
    );

    expect(result).toEqual([
      { day: '2026-12-07', slot: 2, solvedAt: '2026-12-07T03:00:00.000Z' },
    ]);
  });

  it('uses the earliest duplicate AC and ignores completed or unavailable slots', () => {
    const result = deriveLadderCompletions(
      [
        slot(),
        slot({ slot: 1, status: 'solved', problemKey: '1A', canonicalKey: 'theatre-square' }),
        slot({ slot: 3, status: 'unavailable', problemKey: null, canonicalKey: null }),
      ],
      [
        submission('1420C', '2026-12-07T04:00:00.000Z'),
        submission('1420C', '2026-12-07T05:00:00.000Z'),
      ],
      canonicalByProblem,
      'Asia/Dhaka',
    );

    expect(result).toEqual([
      { day: '2026-12-07', slot: 2, solvedAt: '2026-12-07T04:00:00.000Z' },
    ]);
  });

  it('does not complete from an AC before or after the ladder local day', () => {
    const result = deriveLadderCompletions(
      [slot()],
      [
        submission('1420C', '2026-12-06T17:59:59.000Z'),
        submission('1420C', '2026-12-07T18:00:00.000Z'),
      ],
      canonicalByProblem,
      'Asia/Dhaka',
    );

    expect(result).toEqual([]);
  });
});
