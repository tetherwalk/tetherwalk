// SPDX-License-Identifier: GPL-3.0-or-later

// The cache keys of the difficulty ladder bench (harness/scenarios/difficulty-ladder.mjs): the singles keys are the cached arms' names.
import test from 'node:test';
import assert from 'node:assert/strict';
import { ladderKey, h2hKey, minPartyOf, parseSeat, seatText, parseTune, tuneKey, mirrorKey, seatArena, stepShare, mirrorShare, logit } from '../harness/scenarios/difficulty-ladder-keys.mjs';

test('singles keys are the ones already cached', () => {
  assert.equal(h2hKey('hard', 'original', 'singles'), 'HD-hard-over-original');
  assert.equal(h2hKey('original', 'very_easy', 'singles', 2), 'HD-original-over-very_easy-m2');
  assert.equal(ladderKey('original', 'singles'), 'L-original');
  assert.equal(ladderKey('original', 'singles', 1), 'L-original-m1');
});

test('doubles keys are apart from the singles ones', () => {
  assert.equal(h2hKey('hard', 'original', 'doubles'), 'HD2-hard-over-original');
  assert.equal(h2hKey('extreme', 'hard', 'doubles', 0), 'HD2-extreme-over-hard-m0');
  assert.equal(ladderKey('hard', 'doubles'), 'L2-hard');
  assert.notEqual(h2hKey('easy', 'very_easy', 'doubles'), h2hKey('easy', 'very_easy', 'singles'));
});

test('a doubles battle needs a trainer with two mons', () => {
  assert.equal(minPartyOf('doubles'), 2);
  assert.equal(minPartyOf('singles'), 1);
});

// ---- the tuned steps of the retune
test('a seat parses to its level and knob and prints back canonically', () => {
  assert.deepEqual(parseSeat('easy+s0.38'), { level: 'easy', s: 0.38, h: 0, q: 0, d: 0, m: 0 });
  assert.equal(seatText(parseSeat('very_easy+d1')), 'very_easy+d1');
  assert.equal(seatText(parseSeat('very_easy+m0.5')), 'very_easy+m0.5');
  assert.throws(() => parseSeat('very_easy+d1.5'), /goes up to 1/);
  assert.equal(seatText(parseSeat('hard+h0.7')), 'hard+h0.7');
  assert.equal(seatText(parseSeat('hard+h0')), 'hard');
  assert.equal(seatText(parseSeat('extreme+q1')), 'extreme+q1');
  assert.equal(seatText(parseSeat('original')), 'original');
});

test('a seat the knobs refuse', () => {
  assert.throws(() => parseSeat('easy+s2.5'), /goes up to 2/);
  assert.throws(() => parseSeat('hard+h1.5'), /goes up to 1/);
  assert.throws(() => parseSeat('easy+s0.123'), /two decimals/);
  assert.throws(() => parseSeat('nightmare'), /expected/);
  assert.throws(() => parseSeat('easy@s1'), /expected/);
});

test('a step parses and keys apart from the HD arms', () => {
  const { lo, hi } = parseTune('lo=hard+h0.7,hi=extreme+q0.5');
  assert.equal(tuneKey(hi, lo, 'singles'), 'HT-extreme+q0.5-over-hard+h0.7');
  assert.equal(tuneKey(hi, lo, 'doubles'), 'HT2-extreme+q0.5-over-hard+h0.7');
  assert.equal(mirrorKey(lo, 'singles'), 'HTM-hard+h0.7');
  assert.equal(mirrorKey(lo, 'doubles', 'hard'), 'HTM2-hard+h0.7-vs-hard');
  assert.ok(!tuneKey(hi, lo, 'singles').includes('@'));
  assert.throws(() => parseTune('lo=easy'), /expected/);
  assert.throws(() => parseTune('lo=easy,lo=easy,hi=original'), /expected/);
});

test('a seat plays the flags and the hook its knob asks for', () => {
  const L = { very_easy: () => 0, easy: () => 1, original: () => 2, hard: () => 3, extreme: () => 4 };
  assert.deepEqual(seatArena(parseSeat('easy'), L), { flags: L.easy, tune: null, q: null, base: 'easy' });
  assert.deepEqual(seatArena(parseSeat('very_easy+s1.2'), L), { flags: L.original, tune: { s: 1.2, h: 0 }, q: null, base: 'original' });
  assert.deepEqual(seatArena(parseSeat('very_easy+d0.8'), L), { flags: L.original, tune: { s: 0.8, h: 0, policy: 'damage' }, q: null, base: 'original' });
  assert.deepEqual(seatArena(parseSeat('very_easy+m1'), L), { flags: L.original, tune: { s: 1, h: 0, policy: 'mix' }, q: null, base: 'original' });
  assert.deepEqual(seatArena(parseSeat('hard+h0.6'), L), { flags: L.original, tune: { s: 0, h: 0.6 }, q: null, base: 'original' });
  assert.deepEqual(seatArena(parseSeat('hard+h1'), L), { flags: L.hard, tune: null, q: null, base: 'hard' });
  assert.deepEqual(seatArena(parseSeat('extreme+q0.4'), L), { flags: L.hard, tune: null, q: 0.4, base: 'hard' });
});

test('the mirror arm takes the side bias out of the enemy-side rate', () => {
  // no strength difference, a 60 % enemy-side bias: the share is one half
  const n = mirrorShare({ k: 600, d: 1000 }, { k: 600, d: 1000 });
  assert.ok(Math.abs(n.share - 0.5) < 1e-3);
  // the higher seat adds a logit of 1 on top of the same bias
  const bias = logit(0.6), up = 1 / (1 + Math.exp(-(bias + 1)));
  const s = mirrorShare({ k: Math.round(up * 1e5), d: 1e5 }, { k: 60000, d: 1e5 });
  assert.ok(Math.abs(logit(s.share) - 1) < 0.01);
  assert.ok(s.ci[0] < s.share && s.share < s.ci[1]);
  // an arm that wins every battle does not read as infinity
  assert.ok(Number.isFinite(logit(mirrorShare({ k: 100, d: 100 }, { k: 50, d: 100 }).share)));
});

test('the pooled two-orientation share and the mirror share agree on a head to head with the same bias', () => {
  // arm a: the higher seat on the enemy side; arm b: on the player side; the bias 55 % for the enemy side, the higher seat 70 % neutral
  const x = logit(0.7), beta = logit(0.55);
  const pa = 1 / (1 + Math.exp(-(x + beta))), pb = 1 / (1 + Math.exp(-(-x + beta)));
  const arm = (p, enemyIsHi, d = 1000) => (enemyIsHi ? { losses: Math.round(p * d), wins: d - Math.round(p * d) } : { wins: Math.round((1 - p) * d), losses: d - Math.round((1 - p) * d) });
  const a = arm(pa, true), b = arm(pb, false), m = arm(0.55, true);
  const both = stepShare({ a: [a], b: [b] }), mir = stepShare({ a: [a], m: [m] });
  assert.ok(Math.abs(both.share - 0.7) < 0.02, `both ${both.share}`);
  assert.ok(Math.abs(mir.share - 0.7) < 0.01, `mirror ${mir.share}`);
});
