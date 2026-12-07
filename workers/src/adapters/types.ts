export type PlatformId = 'codeforces' | 'atcoder' | 'cses' | 'leetcode' | 'vjudge';

export interface Capabilities {
  rating: boolean;
  tags: boolean;
  problemRatings: boolean;
  submissions: boolean;
  contests: boolean;
  verification: ('profile_field' | 'compile_error')[];
}

export interface NormalizedSubmission {
  externalId: number;
  problemKey: string;
  verdict: 'AC' | 'WA' | 'TLE' | 'MLE' | 'RE' | 'CE' | 'OTHER';
  submittedAt: number;
  contestId?: number;
  participantType?: string;
}

export interface NormalizedProblem {
  problemKey: string;
  name: string;
  rating?: number;
  tags: string[];
  solvedCount: number;
  isSpecial: boolean;
  canonicalKey: string;
  contestId?: number;
  idx?: string;
  contestName?: string;
}

export interface NormalizedContest {
  contestId: number;
  name: string;
  startTime?: number;
  durationS: number;
  phase: string;
  type: string;
}

export interface Challenge {
  handle: string;
  code: string;
  method: 'profile_field' | 'compile_error';
  problemKey?: string;
  expiresAt: number;
}

export type RateLimitSlot = Date | null;
export type AcquireSlot = (host: 'codeforces', maxWaitMs: number) => Promise<RateLimitSlot>;

export interface PlatformAdapter {
  readonly id: PlatformId;
  readonly capabilities: Capabilities;
  readonly minIntervalMs: number;
  normalizeHandle(raw: string): { handle: string; key: string };
  fetchProfile(handle: string): Promise<{ rating?: number; maxRating?: number; rank?: string; solvedCount: number }>;
  fetchRatingHistory(handle: string): Promise<{ t: number; rating: number }[]>;
  fetchSubmissions(handle: string, cursor?: string): Promise<{
    items: NormalizedSubmission[];
    nextCursor?: string;
    done: boolean;
  }>;
  fetchProblemCatalog(): Promise<NormalizedProblem[]>;
  fetchContests(): Promise<NormalizedContest[]>;
  startChallenge?(handle: string): Promise<Challenge>;
  checkChallenge?(handle: string, challenge: Challenge): Promise<'ok' | 'mismatch' | 'error'>;
}
