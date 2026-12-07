import { describe, expect, it, vi } from 'vitest';
import { createCodeforcesAdapter, normalizeHandle } from '../src/adapters/codeforces.js';

describe('normalizeHandle', () => {
  it('trims, validates, and lowercases', () => {
    expect(normalizeHandle('  Tourist  ')).toEqual({ handle: 'Tourist', key: 'tourist' });
  });

  it('rejects invalid handles', () => {
    expect(() => normalizeHandle('ab')).toThrow('INVALID_HANDLE');
  });
});

describe('Codeforces adapter', () => {
  it('records profile, rating, status, catalog, and contest fixtures offline', async () => {
    const { readFile } = await import('node:fs/promises');
    const fixtures = await Promise.all([
      readFile(new URL('../../shared/fixtures/codeforces/user-info.json', import.meta.url), 'utf8'),
      readFile(new URL('../../shared/fixtures/codeforces/user-rating.json', import.meta.url), 'utf8'),
      readFile(new URL('../../shared/fixtures/codeforces/user-status.json', import.meta.url), 'utf8'),
      readFile(new URL('../../shared/fixtures/codeforces/problemset.json', import.meta.url), 'utf8'),
      readFile(new URL('../../shared/fixtures/codeforces/contests.json', import.meta.url), 'utf8'),
    ]);
    const bodies = fixtures.map((text) => JSON.parse(text));
    const [info, rating, status, problemset, contests] = bodies;
    const fetchMock = vi.fn(async (input: string) => {
      let body: unknown = {};
      if (input.includes('user.info')) body = info;
      else if (input.includes('user.rating')) body = rating;
      else if (input.includes('user.status')) body = status;
      else if (input.includes('problemset.problems')) body = problemset;
      else if (input.includes('contest.list')) body = contests;
      return { ok: true, status: 200, json: async () => body };
    });
    vi.spyOn(globalThis, 'setTimeout').mockImplementation(((callback: () => void) => {
      callback();
      return 0 as unknown as ReturnType<typeof setTimeout>;
    }) as typeof setTimeout);
    const acquireSlot = vi.fn(async () => new Date(Date.now()));
    const adapter = createCodeforcesAdapter(acquireSlot, fetchMock);

    await expect(adapter.fetchProfile('Tourist')).resolves.toMatchObject({
      rating: 2400,
      maxRating: 2500,
      solvedCount: 2,
    });
    await expect(adapter.fetchRatingHistory('Tourist')).resolves.toHaveLength(1);
    await expect(adapter.fetchSubmissions('Tourist')).resolves.toMatchObject({ done: true });
    await expect(adapter.fetchProblemCatalog()).resolves.toEqual(expect.any(Array));
    await expect(adapter.fetchContests()).resolves.toEqual(expect.any(Array));
  });
});
