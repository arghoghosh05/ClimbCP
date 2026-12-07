import { describe, expect, it } from 'vitest';
import { effectiveRatingOffset } from '../src/engine/recalibration.js';

describe('effectiveRatingOffset', () => {
  const now = Date.parse('2026-12-07T12:00:00.000Z');

  it('uses the stored offset only while an eased period is active', () => {
    expect(effectiveRatingOffset({
      mode: 'eased',
      ratingOffset: -100,
      easedUntil: '2026-12-09T12:00:00.000Z',
    }, now)).toBe(-100);
    expect(effectiveRatingOffset({
      mode: 'normal',
      ratingOffset: -100,
      easedUntil: '2026-12-09T12:00:00.000Z',
    }, now)).toBe(0);
  });

  it('expires the offset at the exact eased_until instant', () => {
    expect(effectiveRatingOffset({
      mode: 'eased',
      ratingOffset: -100,
      easedUntil: '2026-12-07T12:00:00.000Z',
    }, now)).toBe(0);
  });
});
