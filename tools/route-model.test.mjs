// SPDX-License-Identifier: GPL-3.0-or-later

// node --test tools/route-model.test.mjs  (the ROM part runs when COOP_ROM or the machine's Emerald dump is there)
import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { gain, levelOf, mediumSlow, parsePairs, sectionBattles, SECTIONS, model, romContext } from './route-model.mjs';
import { join } from 'node:path';
import { homedir } from 'node:os';
import { defaultRom } from './local-paths.mjs';

test('Cmd_getexp: calc = yield * level / 7, split among the participants, then trainer x1.5, each step rounded down', () => {
  // a yield of 56 at level 5: 56 * 5 / 7 = 40
  assert.equal(gain(56, 5), 40);
  assert.equal(gain(56, 5, { trainer: true }), 60);
  assert.equal(gain(56, 5, { n: 2, trainer: true }), 30); // a pair, one participant each: exactly half
  assert.equal(gain(56, 5, { n: 3, trainer: true }), 19); // 40 / 3 = 13, x1.5 = 19
  // Exp. Share: half to the participants, half to the holders (a partner's holder takes from both players' half)
  assert.equal(gain(56, 5, { n: 2, share: 1, trainer: true }), 15);
  assert.equal(gain(56, 5, { n: 2, share: 1, holder: true, trainer: true }), 30);
  // per player (the stub's exp_split): a holder of A's halves only A's pool; B's fighter keeps its whole half
  assert.equal(gain(56, 5, { n: 2, trainer: true }), 30, 'B, no holder of its own');
  assert.equal(gain(56, 5, { n: 2, mine: 1, share: 1, trainer: true }), 15, "A's fighter: floor(floor(40 / 2) / 2) x1.5");
  assert.equal(gain(56, 5, { n: 2, mine: 1, share: 1, holder: true, trainer: true }), 15, "A's holder");
  assert.equal(gain(56, 5, { n: 3, mine: 2, share: 1, trainer: true }), 9, 'A with two participants: pool floor(80 / 3) = 26, halved 13, / 2 = 6, x1.5');
  assert.equal(gain(1, 1, { n: 2, mine: 1, share: 1, holder: true }), 1, 'a holder never gets 0');
  assert.equal(gain(1, 1), 1, 'never 0');
  assert.equal(gain(56, 5, { n: 2, trainer: true, pct: 175 }), 52); // the stub's exp_tune: d * pct / 100
});

test('levels from a growth table: the last threshold not above the EXP', () => {
  const t = Array.from({ length: 101 }, (_, l) => mediumSlow(l));
  assert.equal(t[5], 135);
  assert.equal(levelOf(t, 135), 5);
  assert.equal(levelOf(t, 178), 5);
  assert.equal(levelOf(t, 179), 6);
  assert.equal(levelOf(t, 117360), 50);
  assert.equal(levelOf(t, 1e9), 100);
});

const PAIRS = [
  '  [1] = { 2, 2, 80, 1, 0x0 }, -- TRAINER_A + TRAINER_B (RouteX)',
  '  [2] = { 1, 2, 64, 2, 0x0 }, -- TRAINER_B + TRAINER_A (RouteX)',
  '  [3] = { 4, 1, 1500, 3, 0x0 }, -- TRAINER_LEADER + TRAINER_GYM (Gym)',
  '  [4] = { 0, 3, 320, 2, 0x0 }, -- TRAINER_GYM (Gym)',
  '  [5] = { 0, 5, 300, 1, 0x0 }, -- TRAINER_MAY_ROUTE_103_TREECKO (RouteX)',
  '  [6] = { 0, 5, 300, 1, 0x0 }, -- TRAINER_MAY_ROUTE_103_MUDKIP (RouteX)',
].join('\n');

test('the pairing table: a pair is one battle, a gym trainer is met alone and again beside the leader, one rival variant', () => {
  const p = parsePairs(PAIRS);
  assert.equal(p.size, 6);
  assert.deepEqual(p.get(3), { id: 3, partner: 4, kind: 1, prize: 1500, mons: 3, name: 'TRAINER_LEADER', partnerName: 'TRAINER_GYM', map: 'Gym' });
  const saved = SECTIONS.bpee.list;
  try {
    SECTIONS.bpee.list = [{ leader: 'L', boss: /^TRAINER_LEADER$/, maps: ['RouteX', 'Gym'], wild: [] }];
    const b = sectionBattles(p, SECTIONS.bpee.list[0], 'bpee');
    assert.deepEqual(b.solo.map(([id]) => id).sort(), [1, 2, 3, 4, 5]);
    assert.deepEqual(b.pair, [[1, 2], [5], [3, 4], [4]]);
  } finally { SECTIONS.bpee.list = saved; }
});

const ROM = process.env.COOP_ROM || defaultRom(), PRET = process.env.PRET_DIR || join(homedir(), '.cache', 'pret');
// the model has section lists for BPEE and BPRE rev0 only: a translated dump or another revision as COOP_ROM skips it (a green check.sh on any dump)
const REF_GAME = (() => { try { const h = readFileSync(ROM).subarray(0, 0xC0); return h[0xBC] === 0 && ['BPEE', 'BPRE'].includes(h.toString('latin1', 0xAC, 0xB0)); } catch { return false; } })();
const READY = REF_GAME && existsSync(ROM) && existsSync(join(PRET, 'symbols', 'pokeemerald.sym')) && existsSync(join(PRET, 'pokefirered-sym', 'pokefirered.sym'));
test('the real ROM: one pair player gets about half the trainer EXP, and exp_pair 175 keeps the pair within 2 levels', { skip: !READY && 'COOP_ROM is not a BPEE or BPRE rev0 dump, or no pret symbols on this machine (PRET_DIR)' }, () => {
  const ctx = romContext(ROM);
  assert.equal(ctx.table(ctx.info(SECTIONS[ctx.game].starter).growth)[50], mediumSlow(50), 'the starter grows Medium Slow');
  const rows = model(ctx, {});
  assert.equal(rows.length, SECTIONS[ctx.game].list.length);
  for (const r of rows.slice(1)) {
    const ratio = r.exp.pairBase / r.exp.solo;
    assert.ok(ratio > 0.45 && ratio < 0.6, `${r.leader}: pair / solo trainer EXP ${ratio}`);
    assert.ok(Math.abs(r.pair[10][175] - r.solo[10]) <= 2, `${r.leader}: solo ${r.solo[10]}, pair 175 ${r.pair[10][175]}`);
    assert.ok(r.solo[0] <= r.solo[10] && r.solo[10] <= r.solo[25], 'more wild battles, no fewer levels');
  }
});
