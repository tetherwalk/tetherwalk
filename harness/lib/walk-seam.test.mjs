import test from 'node:test';
import assert from 'node:assert/strict';
import { askSeam, atSeam } from './walk-seam.mjs';

// Route 9's west end: the tile (0,8) of 3.27 is the only way in from (47,18) of 3.3
const A = { map: '3.3', x: 47, y: 18 }, B = { map: '3.27', x: 0, y: 8 };
const ctx = () => ({ tick: 100, me: [{ pos: { ...A } }, { pos: { ...B } }] });

test('only a partner on the next tile of another map is a seam', () => {
  const c = ctx();
  assert.equal(askSeam(c, 0, A, { map: '3.3', x: 46, y: 18 }, c.me[1].pos), false);
  assert.equal(askSeam(c, 0, A, { map: '3.27', x: 0, y: 9 }, c.me[1].pos), false);
  assert.equal(atSeam(c, 0, A), null);
  assert.equal(askSeam(c, 0, A, B, c.me[1].pos), true);
  assert.equal(c.seam.who, 0);
});

test('the one outside steps back, the one inside comes out and waits, the first goes in', () => {
  const c = ctx();
  askSeam(c, 0, A, B, c.me[1].pos);
  assert.ok(atSeam(c, 0, A).goal({ map: '3.3', x: 44, y: 18 }));
  assert.ok(atSeam(c, 1, B).goal({ map: '3.3', x: 46, y: 16 }));
  assert.equal(atSeam(c, 1, B).goal({ map: '3.27', x: 1, y: 8 }), false);
  const back = { map: '3.3', x: 44, y: 18 }, outside = { map: '3.3', x: 45, y: 17 };
  c.me[0].pos = back;
  assert.deepEqual(atSeam(c, 0, back), { wait: true });
  c.me[1].pos = outside;
  assert.equal(atSeam(c, 0, back), null);
  assert.deepEqual(atSeam(c, 1, outside), { wait: true });
  assert.equal(atSeam(c, 0, B), null); // inside: it is over for both
  assert.equal(atSeam(c, 1, outside), null);
});

test('it is given up after a while', () => {
  const c = ctx();
  askSeam(c, 0, A, B, c.me[1].pos);
  c.tick += 401;
  assert.equal(atSeam(c, 1, B), null);
});
