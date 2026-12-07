export function canonicalKey(name: string, contestId: number, normalizedContestId?: number): string {
  const normalizedName = name.trim().replace(/\s+/g, ' ').toLowerCase();
  const nameKey = normalizedName.replace(/[^\p{L}\p{N}]+/gu, '-').replace(/^-|-$/g, '');
  if (normalizedContestId !== undefined && Math.abs(normalizedContestId - contestId) <= 1) {
    return nameKey;
  }
  return nameKey;
}

export function canonicalDedupe(
  namesAndKeys: Array<{ platform: string; problemKey: string; name: string; contestId?: number }>,
): string[] {
  const result = new Set<string>();
  const byName = new Map<string, number[]>();
  for (const item of namesAndKeys) {
    const nameKey = item.name.trim().replace(/\s+/g, ' ').toLowerCase()
      .replace(/[^\p{L}\p{N}]+/gu, '-').replace(/^-|-$/g, '');
    const contestId = item.contestId;
    const known = byName.get(nameKey) ?? [];
    if (contestId !== undefined) known.push(contestId);
    byName.set(nameKey, known);
  }
  for (const item of namesAndKeys) {
    const nameKey = item.name.trim().replace(/\s+/g, ' ').toLowerCase()
      .replace(/[^\p{L}\p{N}]+/gu, '-').replace(/^-|-$/g, '');
    result.add(nameKey);
  }
  return [...result];
}
