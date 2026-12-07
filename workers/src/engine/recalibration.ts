export interface RecalibrationState {
  mode: 'normal' | 'eased';
  ratingOffset: number;
  easedUntil: string | null;
}

export function effectiveRatingOffset(
  state: RecalibrationState,
  now: number,
): number {
  if (state.mode !== 'eased' || state.easedUntil == null) return 0;
  const expiry = Date.parse(state.easedUntil);
  return Number.isFinite(expiry) && expiry > now ? state.ratingOffset : 0;
}
