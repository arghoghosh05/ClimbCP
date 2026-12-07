export interface SubmissionFixture {
  problemKey: string;
  verdict: 'AC' | 'WA' | 'TLE' | 'MLE' | 'RE' | 'CE' | 'OTHER';
  submittedAt: number;
}

export interface SolveRow {
  problemKey: string;
  firstAttemptAt: string;
  lastAttemptAt: string;
  firstAcAt: string | null;
  wrongBeforeAc: number;
  wa: number;
  tle: number;
  mle: number;
  re: number;
  timeToAcS: number | null;
}

export function deriveSolves(submissions: SubmissionFixture[]): SolveRow[] {
  const relevant = submissions.filter((item) => item.verdict !== 'CE' && item.verdict !== 'OTHER');
  const groups = new Map<string, SubmissionFixture[]>();
  for (const submission of relevant) {
    const group = groups.get(submission.problemKey) ?? [];
    group.push(submission);
    groups.set(submission.problemKey, group);
  }

  return [...groups.entries()].map(([problemKey, items]) => {
    const ordered = [...items].sort((a, b) => a.submittedAt - b.submittedAt);
    const firstAttempt = ordered[0];
    const lastAttempt = ordered[ordered.length - 1];
    if (!firstAttempt || !lastAttempt) throw new Error('empty problem group');
    const ac = ordered.find((item) => item.verdict === 'AC');
    const beforeAc = ac
      ? ordered.filter((item) => item.submittedAt < ac.submittedAt)
      : ordered;
    const wrongBeforeAc = beforeAc.filter((item) =>
      item.verdict === 'WA' || item.verdict === 'TLE' || item.verdict === 'MLE' || item.verdict === 'RE',
    ).length;
    return {
      problemKey,
      firstAttemptAt: new Date(firstAttempt.submittedAt * 1000).toISOString(),
      lastAttemptAt: new Date(lastAttempt.submittedAt * 1000).toISOString(),
      firstAcAt: ac ? new Date(ac.submittedAt * 1000).toISOString() : null,
      wrongBeforeAc,
      wa: ordered.filter((item) => item.verdict === 'WA').length,
      tle: ordered.filter((item) => item.verdict === 'TLE').length,
      mle: ordered.filter((item) => item.verdict === 'MLE').length,
      re: ordered.filter((item) => item.verdict === 'RE').length,
      timeToAcS: ac ? Math.floor(ac.submittedAt - firstAttempt.submittedAt) : null,
    };
  });
}
