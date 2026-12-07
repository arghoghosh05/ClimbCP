import { assertEquals, assertThrows } from 'jsr:@std/assert@1.0.14';
import { generateCode, pickCompileProblem } from './logic.ts';

Deno.test('code format and compile pool', () => {
  assertEquals(generateCode(() => new Uint8Array([0, 1, 31, 32, 33, 34])), 'CLIMB-01234H');
  assertEquals(pickCompileProblem(0), '4A');
  assertThrows(() => {
    if (!/^CLIMB-[0-9A-Z]{6}$/.test('bad')) throw new Error('bad');
  });
});
