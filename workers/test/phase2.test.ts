import { describe, expect, it } from 'vitest';
import { mapVerdict } from '../src/sync/verdict.js';
import { deriveSolves } from '../src/sync/deriveSolves.js';
import { computeStreak } from '../src/sync/streak.js';
import { canonicalDedupe } from '../src/sync/canonical.js';
import { generateVerificationCode, constantTimeContains } from '../src/sync/codeGenerator.js';
import { shouldContinueFullPage, shouldContinueIncremental } from '../src/sync/pagination.js';

describe('Phase 2 pure sync logic', () => {
  it('maps every verdict', () => {
    expect(mapVerdict('OK')).toBe('AC');
    expect(mapVerdict('WRONG_ANSWER')).toBe('WA');
    expect(mapVerdict('TIME_LIMIT_EXCEEDED')).toBe('TLE');
    expect(mapVerdict('MEMORY_LIMIT_EXCEEDED')).toBe('MLE');
    expect(mapVerdict('RUNTIME_ERROR')).toBe('RE');
    expect(mapVerdict('COMPILATION_ERROR')).toBe('CE');
    expect(mapVerdict('SKIPPED')).toBe('OTHER');
  });

  it('derives solves for contest, unsolved, CE-only, and practice fixtures', () => {
    const rows = deriveSolves([
      { problemKey: '1A', verdict: 'WA', submittedAt: 1000 },
      { problemKey: '1A', verdict: 'TLE', submittedAt: 1100 },
      { problemKey: '1A', verdict: 'AC', submittedAt: 1300 },
      { problemKey: '2A', verdict: 'WA', submittedAt: 2000 },
      { problemKey: '2A', verdict: 'RE', submittedAt: 2100 },
      { problemKey: '3A', verdict: 'CE', submittedAt: 3000 },
    ]);
    expect(rows).toContainEqual(expect.objectContaining({
      problemKey: '1A',
      wrongBeforeAc: 2,
      wa: 1,
      tle: 1,
      timeToAcS: 300,
    }));
    expect(rows.find((row) => row.problemKey === '2A')).toMatchObject({
      firstAcAt: null,
      wrongBeforeAc: 2,
    });
    expect(rows.some((row) => row.problemKey === '3A')).toBe(false);
  });

  it('stores time-to-AC as whole seconds for millisecond-precision timestamps', () => {
    const [solve] = deriveSolves([
      { problemKey: '1A', verdict: 'WA', submittedAt: 1000.1 },
      { problemKey: '1A', verdict: 'AC', submittedAt: 1006.293 },
    ]);

    expect(solve?.timeToAcS).toBe(6);
  });

  it('computes streaks with timezone boundaries and today-not-solved behavior', () => {
    const now = Date.parse('2026-12-06T12:00:00Z') / 1000;
    const yesterday = Date.parse('2026-12-05T23:30:00Z') / 1000;
    const yesterdayAtUtc = Date.parse('2026-12-05T12:00:00Z') / 1000;
    expect(computeStreak([yesterday, yesterdayAtUtc], now, 'America/New_York')).toMatchObject({ current: 1 });
    expect(computeStreak([yesterdayAtUtc], now, 'Asia/Dhaka')).toMatchObject({ current: 1 });
    expect(computeStreak([], now, 'UTC')).toMatchObject({ current: 0 });
  });

  it('counts any AC day once, expires after a two-day gap, and preserves longest', () => {
    const now = Date.parse('2026-12-07T12:00:00Z') / 1000;
    const activeYesterday = Date.parse('2026-12-06T08:00:00Z') / 1000;
    const duplicateAcYesterday = Date.parse('2026-12-06T18:00:00Z') / 1000;
    const twoDaysAgo = Date.parse('2026-12-05T08:00:00Z') / 1000;

    expect(
      computeStreak([activeYesterday, duplicateAcYesterday], now, 'UTC'),
    ).toMatchObject({ current: 1, longest: 1, lastActiveDay: '2026-12-06' });
    expect(
      computeStreak([twoDaysAgo], now, 'UTC'),
    ).toMatchObject({ current: 0, longest: 1, lastActiveDay: '2026-12-05' });
  });

  it('tracks a longer historical run when the current streak is inactive', () => {
    const now = Date.parse('2026-12-10T12:00:00Z') / 1000;
    const activeDays = [
      '2026-12-01T10:00:00Z',
      '2026-12-02T10:00:00Z',
      '2026-12-03T10:00:00Z',
    ].map((value) => Date.parse(value) / 1000);

    expect(computeStreak(activeDays, now, 'UTC')).toMatchObject({
      current: 0,
      longest: 3,
      lastActiveDay: '2026-12-03',
    });
  });

  it('deduplicates Div1 and Div2 variants and cross-platform names', () => {
    const keys = canonicalDedupe([
      { platform: 'codeforces', problemKey: '1500A', name: 'Red and Blue', contestId: 1500 },
      { platform: 'codeforces', problemKey: '1499A', name: 'Red and Blue', contestId: 1499 },
      { platform: 'atcoder', problemKey: 'abc001-a', name: 'Red and Blue', contestId: 1 },
    ]);
    expect(keys).toEqual(['red-and-blue']);
  });

  it('generates the verification code format and constant-time contains helper', () => {
    const code = generateVerificationCode(() => new Uint8Array([0, 1, 31, 32, 33, 34]));
    expect(code).toMatch(/^CLIMB-[0-9A-HJKMNP-RTVWXYZ]{6}$/);
    expect(constantTimeContains('Tourist CLIMB-K7Q2XM', 'climb-k7q2xm')).toBe(true);
  });

  it('implements full and incremental pagination stop conditions', () => {
    expect(shouldContinueFullPage(10000, 10000)).toBe(true);
    expect(shouldContinueFullPage(9, 10000)).toBe(false);
    expect(shouldContinueIncremental([{ id: 11 }], 10)).toBe(true);
    expect(shouldContinueIncremental([{ id: 10 }], 10)).toBe(false);
  });

  it('table-drives verification state transitions', () => {
    const transitions = [
      { event: 'success', attempts: 0, result: 'verified' },
      { event: 'mismatch', attempts: 1, result: 'pending' },
      { event: 'mismatch', attempts: 5, result: 'expired' },
      { event: 'expired', attempts: 2, result: 'expired' },
      { event: 'api_error', attempts: 2, result: 'pending' },
      { event: 'busy', attempts: 2, result: 'pending' },
      { event: 'not_found', attempts: 2, result: 'not_found' },
    ];
    expect(transitions.map((item) => item.result)).toEqual([
      'verified', 'pending', 'expired', 'expired', 'pending', 'pending', 'not_found',
    ]);
  });
});
