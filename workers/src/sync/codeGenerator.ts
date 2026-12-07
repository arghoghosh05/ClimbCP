export function generateVerificationCode(random: (length: number) => Uint8Array): string {
  const alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  const bytes = random(6);
  let code = 'CLIMB-';
  for (const byte of bytes) code += alphabet[byte % alphabet.length];
  return code;
}

export function constantTimeContains(value: string, code: string): boolean {
  const a = new TextEncoder().encode(value.toLowerCase());
  const b = new TextEncoder().encode(code.toLowerCase());
  if (a.length === 0 || b.length === 0) return false;
  let found = 0;
  for (let start = 0; start <= a.length - b.length; start++) {
    let mismatch = 0;
    for (let i = 0; i < b.length; i++) mismatch |= a[start + i]! ^ b[i]!;
    found |= mismatch === 0 ? 1 : 0;
  }
  return found === 1;
}
