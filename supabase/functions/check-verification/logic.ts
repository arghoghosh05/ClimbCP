export function constantTimeContains(value: string, code: string): boolean {
  const left = new TextEncoder().encode(value.toLowerCase());
  const right = new TextEncoder().encode(code.toLowerCase());
  if (left.length === 0 || right.length === 0) return false;
  let found = 0;
  for (let start = 0; start <= left.length - right.length; start++) {
    let mismatch = 0;
    for (let i = 0; i < right.length; i++) mismatch |= left[start + i]! ^ right[i]!;
    found |= mismatch === 0 ? 1 : 0;
  }
  return found === 1;
}
