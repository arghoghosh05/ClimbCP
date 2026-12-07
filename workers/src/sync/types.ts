export interface CfSubmission {
  id: number;
  problem: { contestId?: number; index?: string };
  verdict: string;
  creationTimeSeconds: number;
  contestId?: number;
  participantType?: string;
}

export type AcquireSlot = (host: 'codeforces', maxWaitMs: number) => Promise<Date | null>;
export type HttpGet = (path: string) => Promise<unknown>;
