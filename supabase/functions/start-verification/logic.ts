export function generateCode(randomBytes: (length: number) => Uint8Array): string {
  const alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  const bytes = randomBytes(6);
  let code = '';
  for (const byte of bytes) code += alphabet[byte % alphabet.length];
  return `CLIMB-${code}`;
}

export function pickCompileProblem(randomIndex: number): string {
  const pool = ['4A', '1A', '50A', '71A', '231A'];
  return pool[((randomIndex % pool.length) + pool.length) % pool.length];
}

export function constantTimeContains(value: string, code: string): boolean {
  const left = new TextEncoder().encode(value.toLowerCase());
  const right = new TextEncoder().encode(code.toLowerCase());
  if (right.length === 0) return false;
  let found = 0;
  for (let start = 0; start <= left.length - right.length; start++) {
    let mismatch = 0;
    for (let i = 0; i < right.length; i++) mismatch |= left[start + i]! ^ right[i]!;
    found |= mismatch === 0 ? 1 : 0;
  }
  return found === 1;
}
