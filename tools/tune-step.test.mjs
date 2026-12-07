// SPDX-License-Identifier: GPL-3.0-or-later

// The calibration driver's pure parts (tools/tune-step.mjs): the fit, the guesses, the stopping rule, the rows it writes. No emulator:
// a step is read from a model of the share (logit linear in the knob, as the driver assumes) with a bias of its own.
import test from 'node:test';
import assert from 'node:assert/strict';
import { logit, fit, solve, prior, stepSeats, seatOf, calibrate, measureFixed, apply, inBand, setTarget, halfLogitShare, STEPS, TARGET, BAND, PROBE_SEED, CONFIRM_SEED } from './tune-step.mjs';

const unlogit = (y) => 1 / (1 + Math.exp(-y));
// a reader whose share is unlogit(a + b x), 600 decided battles per three seeds and 200 per one
const model = (a, b, log = []) => async (x, seeds) => { log.push({ x, seeds }); return { share: unlogit(a + b * x), ci: [0.6, 0.8], d: seeds.length * 200 }; };

test('the fit recovers a line from two probes and x* hits the target', () => {
  const pts = [{ x: 0.5, share: unlogit(-1 + 3 * 0.5), d: 200 }, { x: 1.5, share: unlogit(-1 + 3 * 1.5), d: 200 }];
  const f = fit(pts);
  assert.ok(Math.abs(f.a + 1) < 1e-9 && Math.abs(f.b - 3) < 1e-9);
  assert.ok(Math.abs(solve(f, [0, 2]) - (logit(TARGET) + 1) / 3) < 1e-9);
});

test('no fit before two values, and a wrong slope or an x* outside the bracket falls back to bisection', () => {
  assert.equal(fit([{ x: 1, share: 0.6, d: 200 }]), null);
  assert.equal(fit([{ x: 1, share: 0.6, d: 200 }, { x: 1, share: 0.7, d: 200 }]), null);
  assert.equal(solve({ a: 0, b: -2 }, [0, 2]), null);
  assert.equal(solve({ a: 0, b: 0.1 }, [0, 2]), null); // x* = 8.5
  assert.equal(solve(null, [0, 2]), null);
});

test('the fit weights a probe by its decided battles', () => {
  const heavy = fit([{ x: 0, share: 0.5, d: 10 }, { x: 1, share: 0.6, d: 10 }, { x: 2, share: unlogit(2), d: 1000 }]);
  const light = fit([{ x: 0, share: 0.5, d: 10 }, { x: 1, share: 0.6, d: 10 }, { x: 2, share: unlogit(2), d: 10 }]);
  assert.ok(Math.abs(heavy.a + 2 * heavy.b - 2) < Math.abs(light.a + 2 * light.b - 2));
});

test('the seats of a step', () => {
  assert.deepEqual(stepSeats('easy', 0.5), { lo: 'easy+s0.5', hi: 'original' });
  assert.deepEqual(stepSeats('easy', 0), { lo: 'easy', hi: 'original' });
  assert.deepEqual(stepSeats('very_easy', 1.2, { easy: { s: 0.5 } }), { lo: 'very_easy+s1.2', hi: 'easy+s0.5' });
  assert.deepEqual(stepSeats('very_easy', 1.2, {}), { lo: 'very_easy+s1.2', hi: 'easy' });
  assert.deepEqual(stepSeats('hard', 0.6), { lo: 'original', hi: 'hard+h0.6' });
  assert.deepEqual(stepSeats('hard', 1), { lo: 'original', hi: 'hard' });
  assert.deepEqual(stepSeats('extreme', 0.4, { hard: { h: 0.6 } }), { lo: 'hard+h0.6', hi: 'extreme+q0.4' });
  assert.deepEqual(stepSeats('extreme', 1, { hard: { h: 1 } }), { lo: 'hard', hi: 'extreme+q1' });
  assert.equal(seatOf('hard', { h: 0 }), 'hard');
  assert.throws(() => stepSeats('nightmare', 1), /unknown step/);
});

test('the prior: the s curve of P-T0-1 at the target, 1 for the mix and the search', () => {
  const x = prior('bpee', 'easy');
  assert.ok(x > 0.4 && x < 0.6, `bpee easy ${x}`);
  assert.ok(prior('bpre', 'easy') > x, 'bpre needs more blunder than bpee');
  assert.ok(prior('bpee', 'very_easy', { easy: { s: 0.5 } }) > x);
  assert.equal(prior('bpee', 'hard'), 1);
  assert.equal(prior('bpee', 'extreme'), 1);
  assert.equal(prior('rr41', 'easy'), 1);
});

test('a step with its answer in the bracket converges, confirms and ships a value in the band', async () => {
  const log = [];
  const r = await calibrate({ id: 'bpee', step: 'easy', read: model(-0.9, 2.5, log) });
  assert.equal(r.pass, true);
  assert.equal(r.short, false);
  const want = (logit(TARGET) + 0.9) / 2.5;
  assert.ok(Math.abs(r.value - want) <= 0.1, `value ${r.value} want ${want}`);
  assert.ok(inBand(r.closest.share));
  assert.equal(r.confirmations.length, 1);
  assert.equal(r.confirmations[0].seeds.length, 3);
  assert.ok(r.confirmations[0].seeds.every((s) => s >= CONFIRM_SEED));
  assert.ok(r.probes.every((p) => p.seeds.length === 1 && p.seeds[0] >= PROBE_SEED && p.seeds[0] < CONFIRM_SEED));
  assert.equal(new Set(log.flatMap((l) => l.seeds)).size, log.flatMap((l) => l.seeds).length, 'no seed is read twice');
  assert.ok(r.probes.length <= 5, `${r.probes.length} probes`);
});

test('a far prior is walked into the band by the fit', async () => {
  const r = await calibrate({ id: 'bpee', step: 'easy', read: model(-3, 3) }); // answer at x = 1.28, prior 0.5
  assert.equal(r.pass, true);
  assert.ok(Math.abs(r.value - (logit(TARGET) + 3) / 3) <= 0.1, `value ${r.value}`);
});

test('a step the knob cannot bring into the band ships its end, marked short', async () => {
  const r = await calibrate({ id: 'bpee', step: 'extreme', read: model(-1, 1) }); // share at q = 1: 50 %
  assert.equal(r.short, true);
  assert.equal(r.pass, false);
  assert.equal(r.value, STEPS.extreme.range[1]);
  assert.equal(r.probes.length, 1);
  assert.equal(r.confirmations.length, 0);
});

test('a missed confirmation adds a probe and a new confirmation on new seeds, at most three, then the closest ships', async () => {
  // the probes read in band but every confirmation reads 65 % (a probe is one seed, a confirmation three)
  let calls = 0;
  const read = async (x, seeds) => { calls++; return { share: seeds.length === 3 ? 0.65 : 0.70, ci: [0.6, 0.8], d: seeds.length * 200 }; };
  const r = await calibrate({ id: 'bpee', step: 'easy', read });
  assert.equal(r.pass, false);
  assert.equal(r.confirmations.length, 3);
  assert.equal(r.limit, 'confirmations');
  const seeds = r.confirmations.flatMap((c) => c.seeds);
  assert.equal(new Set(seeds).size, 9);
  assert.ok(r.probes.length >= 3);
  assert.ok(Math.abs(r.value - 0.7) <= 2, 'a value from the readings ships');
  assert.equal(calls, r.probes.length + 3);
});

test('the rows file gets the value and the evidence, not the placeholder', () => {
  const spec = { id: 'bpee', version: 1, rows: { singles: { easy: { s: 0 }, hard: { h: 0 } }, doubles: { easy: { s: 0 } } }, evidence: {} };
  const result = { value: 0.4567, short: false, pass: true, probes: [{ x: 0.5, seeds: [3401], share: 0.71234, ci: [0.6, 0.8], d: 200 }], confirmations: [{ x: 0.46, seeds: [3501, 3502, 3503], share: 0.7, ci: [0.66, 0.74], d: 600 }] };
  const out = apply(spec, 'singles', 'easy', result, '2026-11-04T00:00:00.000Z');
  assert.deepEqual(out.rows.singles.easy, { s: 0.46 });
  assert.deepEqual(out.rows.singles.hard, { h: 0 });
  assert.deepEqual(out.rows.doubles.easy, { s: 0 });
  assert.equal(out.evidence.singles.easy.probes[0].share, 0.7123);
  assert.equal(out.evidence.singles.easy.pass, true);
  assert.deepEqual(spec.rows.singles.easy, { s: 0 }, 'the input is not changed');
  const short = apply(spec, 'doubles', 'extreme', { value: 1, short: true, pass: false, probes: [], confirmations: [] });
  assert.deepEqual(short.rows.doubles.extreme, { q: 1, short: true });
});

test('a fixed reading is one confirmation at the value: in the band it passes, outside it ships short, and an earlier bisection is kept', async () => {
  const log = [];
  const hit = await measureFixed({ x: 1, read: model(logit(0.7), 0, log) });
  assert.deepEqual(log, [{ x: 1, seeds: [CONFIRM_SEED, CONFIRM_SEED + 1, CONFIRM_SEED + 2] }]);
  assert.ok(hit.pass && !hit.short && hit.value === 1 && hit.probes.length === 0 && hit.confirmations.length === 1);
  const miss = await measureFixed({ x: 1, read: model(logit(0.45), 0) });
  assert.ok(!miss.pass && miss.short && miss.value === 1);
  const spec = { id: 'bpee', version: 1, rows: {}, evidence: { doubles: { extreme: { pass: true, probes: [{ x: 0.5, seeds: [3401], share: 0.6, ci: [0.5, 0.7], d: 200 }], confirmations: [] } } } };
  const out = apply(spec, 'doubles', 'extreme', miss);
  assert.deepEqual(out.rows.doubles.extreme, { q: 1, short: true });
  assert.equal(out.evidence.doubles.extreme.fixed, true);
  assert.equal(out.evidence.doubles.extreme.earlier.probes.length, 1);
  assert.equal(apply(out, 'doubles', 'extreme', miss).evidence.doubles.extreme.earlier.probes.length, 1, 'a second fixed reading does not bury the bisection');
});

test('the target moves with setTarget and half the logit of the Very Easy end is the Easy target', async () => {
  const was = [TARGET, BAND[0], BAND[1]];
  try {
    assert.ok(Math.abs(halfLogitShare(0.855) - unlogit(logit(0.855) / 2)) < 1e-12);
    assert.ok(Math.abs(halfLogitShare(0.855) - 0.708) < 0.001);
    setTarget(0.77);
    assert.equal(TARGET, 0.77);
    assert.ok(inBand(0.75) && inBand(0.79) && !inBand(0.73) && !inBand(0.81));
    const log = [];
    const r = await calibrate({ id: 'bpee', step: 'easy', read: model(logit(0.77), 0, log) });
    assert.ok(r.pass, 'a flat model at the target passes');
    assert.throws(() => setTarget(0.5));
    assert.throws(() => setTarget(1));
    const out = apply({ rows: {}, evidence: { singles: { easy: { probes: [{ x: 1 }], confirmations: [] } } } }, 'singles', 'easy', { value: 1.3, pass: true, probes: [], confirmations: [], target: 0.77 });
    assert.equal(out.evidence.singles.easy.target, 0.77);
    assert.equal(out.evidence.singles.easy.earlier.probes.length, 1, 'a retargeted step keeps the earlier readings');
  } finally { setTarget(was[0], was[0] - was[1]); }
});
