import { assertEquals } from 'jsr:@std/assert@1.0.14';
import { constantTimeContains } from './logic.ts';

Deno.test('profile code comparison is case-insensitive and substring-safe', () => {
  assertEquals(constantTimeContains('CLIMB-K7Q2XM', 'climb-k7q2xm'), true);
  assertEquals(constantTimeContains('nothing here', 'CLIMB-K7Q2XM'), false);
});
