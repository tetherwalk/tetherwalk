// The recap after CONTINUE: watched for a minute, then skipped with B in the game that still plays it
import test from 'node:test';
import assert from 'node:assert/strict';
import { passRecap } from './continue-bench.mjs';

const games = (ends, heedsB = true) => {
  const g = { t: 0, pressed: [], over: [false, false] };
  g.run = () => passRecap(async (n) => { g.t += n; }, async (k) => !g.over[k] && g.t < ends[k], async (k) => { g.pressed.push([k, g.t]); if (heedsB) g.over[k] = true; });
  return g;
};
test('a short recap is watched to its end, no key pressed', async () => {
  const g = games([1200, 600]);
  assert.equal(await g.run(), 1200);
  assert.deepEqual(g.pressed, []);
});
test('a long one is skipped with B, only in the game that still plays it', async () => {
  const g = games([600, 26000]);
  assert.equal(await g.run(), 3660);
  assert.deepEqual(g.pressed, [[1, 3600]]);
});
test('one that heeds no key is told as a stop', async () => {
  assert.equal(await games([1e9, 0], false).run(), -1);
});
