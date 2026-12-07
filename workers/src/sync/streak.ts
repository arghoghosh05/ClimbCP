export interface StreakRow {
  current: number;
  longest: number;
  lastActiveDay: string;
}

function partsInTz(timestampSeconds: number, tz: string): { date: string; day: number } {
  const date = new Date(timestampSeconds * 1000);
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: tz,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).formatToParts(date);
  const get = (type: string) => parts.find((part) => part.type === type)?.value ?? '';
  const dateKey = `${get('year')}-${get('month')}-${get('day')}`;
  return { date: dateKey, day: Date.parse(`${dateKey}T00:00:00Z`) / 86400000 };
}

export function computeStreak(acTimestamps: number[], nowSeconds: number, tz: string): StreakRow {
  const activeSet = new Set(acTimestamps.map((timestamp) => partsInTz(timestamp, tz).date));
  const now = partsInTz(nowSeconds, tz);
  const yesterdayDate = new Date(Date.parse(`${now.date}T00:00:00Z`) - 86400000);
  const yesterday = yesterdayDate.toISOString().slice(0, 10);
  const today = now.date;

  const requiredStart = activeSet.has(today) ? today : yesterday;
  if (!activeSet.has(requiredStart)) {
    return { current: 0, longest: longestStreak(activeSet), lastActiveDay: [...activeSet].sort().at(-1) ?? '' };
  }

  let current = 0;
  let cursorDay = Date.parse(`${requiredStart}T00:00:00Z`);
  while (activeSet.has(new Date(cursorDay).toISOString().slice(0, 10))) {
    current++;
    cursorDay -= 86400000;
  }
  return {
    current,
    longest: Math.max(current, longestStreak(activeSet)),
    lastActiveDay: [...activeSet].sort().at(-1) ?? '',
  };
}

function longestStreak(active: Set<string>): number {
  const days = [...active].sort();
  let longest = 0;
  let run = 0;
  let previous: number | null = null;
  for (const date of days) {
    const day = Date.parse(`${date}T00:00:00Z`) / 86400000;
    run = previous !== null && day === previous + 1 ? run + 1 : 1;
    longest = Math.max(longest, run);
    previous = day;
  }
  return longest;
}
