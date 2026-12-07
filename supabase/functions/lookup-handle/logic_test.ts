import { assertEquals, assertThrows } from 'jsr:@std/assert@1.0.14';
import {
  cacheAgeSeconds,
  distinctSolvedCount,
  isCacheFresh,
  normalizeLookupInput,
  topTagDistribution,
} from './logic.ts';

Deno.test('lookup input is trimmed and validated', () => {
  assertEquals(normalizeLookupInput({ platform: 'codeforces', handle: ' Tourist ' }), {
    platform: 'codeforces',
    handle: 'Tourist',
  });
  assertThrows(() => normalizeLookupInput({ platform: 'codeforces', handle: 'ab' }));
});

Deno.test('cache expires after 30 minutes', () => {
  const now = Date.parse('2026-12-06T12:00:00Z');
  assertEquals(isCacheFresh('2026-12-06T11:45:00Z', now), true);
  assertEquals(isCacheFresh('2026-12-06T11:29:59Z', now), false);
  assertEquals(cacheAgeSeconds('2026-12-06T11:45:00Z', now), 900);
});

Deno.test('solved count and tag distribution are deterministic', () => {
  const status = [
    { verdict: 'OK', problem: { contestId: 1420, index: 'C' } },
    { verdict: 'OK', problem: { contestId: 1420, index: 'C' } },
    { verdict: 'WRONG_ANSWER', problem: { contestId: 1421, index: 'A' } },
  ];
  assertEquals(distinctSolvedCount(status), 1);
  assertEquals(topTagDistribution(status, [
    { problem_key: '1420C', tags: ['dp', 'greedy'] },
  ]), [
    { tag: 'dp', solved: 1 },
    { tag: 'greedy', solved: 1 },
  ]);
});
