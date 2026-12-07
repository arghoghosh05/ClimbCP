export interface LadderCompletionSlot {
  day: string;
  slot: number;
  status: string;
  problemKey: string | null;
  canonicalKey: string | null;
}

export interface LadderCompletionSubmission {
  problemKey: string;
  verdict: string;
  submittedAt: string;
}

export interface LadderCompletion {
  day: string;
  slot: number;
  solvedAt: string;
}

export function deriveLadderCompletions(
  slots: LadderCompletionSlot[],
  submissions: LadderCompletionSubmission[],
  canonicalByProblem: ReadonlyMap<string, string>,
  timeZone: string,
): LadderCompletion[] {
  const pending = slots.filter(
    (slot) => slot.status === 'pending' && slot.problemKey !== null,
  );
  const earliestBySlot = new Map<string, LadderCompletion>();

  for (const submission of submissions) {
    if (submission.verdict !== 'AC') continue;
    const submittedAt = Date.parse(submission.submittedAt);
    if (!Number.isFinite(submittedAt)) {
      throw new RangeError(`Invalid submission timestamp: ${submission.submittedAt}`);
    }
    const submittedDay = localDateInTimeZone(submittedAt, timeZone);
    const submissionCanonical = canonicalByProblem.get(submission.problemKey);

    for (const slot of pending) {
      if (slot.day !== submittedDay) continue;
      const slotCanonical =
        slot.canonicalKey ??
        (slot.problemKey === null
          ? undefined
          : canonicalByProblem.get(slot.problemKey));
      if (
        submission.problemKey !== slot.problemKey &&
        (slotCanonical == null || submissionCanonical !== slotCanonical)
      ) {
        continue;
      }

      const key = `${slot.day}|${slot.slot}`;
      const current = earliestBySlot.get(key);
      if (current == null || submittedAt < Date.parse(current.solvedAt)) {
        earliestBySlot.set(key, {
          day: slot.day,
          slot: slot.slot,
          solvedAt: new Date(submittedAt).toISOString(),
        });
      }
    }
  }

  return [...earliestBySlot.values()].sort(
    (a, b) => a.day.localeCompare(b.day) || a.slot - b.slot,
  );
}

function localDateInTimeZone(instant: number, timeZone: string): string {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).formatToParts(instant);
  const values = Object.fromEntries(
    parts.map(({ type, value }) => [type, value]),
  );
  return `${values.year}-${values.month}-${values.day}`;
}
