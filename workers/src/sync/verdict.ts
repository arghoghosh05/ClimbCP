export type NormalizedVerdict = 'AC' | 'WA' | 'TLE' | 'MLE' | 'RE' | 'CE' | 'OTHER';

export function mapVerdict(verdict: string): NormalizedVerdict {
  switch (verdict) {
    case 'OK': return 'AC';
    case 'WRONG_ANSWER': return 'WA';
    case 'TIME_LIMIT_EXCEEDED': return 'TLE';
    case 'MEMORY_LIMIT_EXCEEDED': return 'MLE';
    case 'RUNTIME_ERROR': return 'RE';
    case 'COMPILATION_ERROR': return 'CE';
    default: return 'OTHER';
  }
}
