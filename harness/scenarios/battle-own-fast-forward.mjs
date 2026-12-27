// SPDX-License-Identifier: GPL-3.0-or-later

// battle-own-fast-forward: a battle one player fights alone runs at the speed they chose, x4 here, while the partner plays on at x1.
// The bench does what the portal does with the client's verdict (portal.gd fast_factor): after every few frames of the pair, A's
// game runs the extra ones its status line allows (x.ff, held down by x.fm), so A really lives through four frames per frame of B.
// (1) a trainer battle with the partner beside A and (2) with the partner on another map: x1 beside them in the field, x4 in the
//     battle, no pair battle, won, a level gained, and in the field again at the speed that belongs there;
// (3) and (4) the same with a wild Pokémon; in (4) it is caught, and the partner is told of A's new party;
// (5) the partner arrives beside A in the middle of the battle; (6) the partner's connection is cut in the middle of it;
// (7) the same trainer battle frame by frame at x1 and at x4: the same rolls, the same HP on every turn;
// (8) a pair battle: never faster than x1.
// Invented memory setup: A's lead one point short of a level, B's lead, the Master Ball.
// Single cases: COOP_FF=1,4
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, giveOwn, inOverworld, partyMon, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { teleport } from '../lib/story-case.mjs';
import { PLACE, SPECIES } from '../lib/addr.mjs';
import { pairState, strong, ACTION_CURSOR, MOVE_CURSOR, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { encounter, enemyPid, route101Done } from './wild-pair-battle.mjs';
import { bagOpen, balls, menuOf } from './wild-pair-catch-one-rule.mjs';

export const unlocked = true;
export const title = 'fast-forward: a battle fought alone runs at the chosen speed, the partner near, far, arriving or cut off';

const CHUNK = 6;
// A's lead and its experience, one point short of the next level (medium slow). Radical Red's Pokemon do not obey above the cap of the
// badges held, none here: a level 20 lead turned away on nearly every turn
const [LEVEL, EXP] = PLACE.obeyCap ? [10, 741] : [20, 6457];
const WON = 1, CAUGHT = 7;
const SPEED = `local v = coop.client:x_view(); if not v then return "0 0 nil" end
  return ("%d %d %s"):format(v.ff and math.min(coop.client.x.o.ff, v.fm or 8) or 1, v.fm or 0, tostring(coop.client.pair.state))`;
const speed = async (e) => { const [f, fm, pair] = (await e.lua(SPEED)).split(' '); return { f: Number(f), fm: Number(fm), pair }; };
const choose = (e, n) => e.lua(`coop.extras({hp=true, ff=${n}}); return "ok"`);
const outcome = (e) => e.r8(A.gBattleOutcome);
const foeHp = (e) => e.r16(A.gBattleMons + BM.bytes + BM.hp);
const ownHp = (e) => e.r16(A.gBattleMons + BM.hp);

// The duo as the portal would run it: `seen` keeps the factors A's game got, in its battles and out of them
function portal(d, seen) {
  const fast = Object.create(d);
  fast.step = async (n) => {
    for (let left = n; left > 0; left -= CHUNK) {
      const k = Math.min(CHUNK, left);
      await d.step(k);
      const { f } = await speed(d.A);
      (await inOverworld(d.A) ? seen.field : seen.battle).push(f);
      if (f > 1) await d.solo(d.A, k * (f - 1));
      seen.won = (await outcome(d.A)) || seen.won; // here, not once per key: at x4 the outcome is gone before the next one
    }
  };
  return fast;
}

async function begin(states, { kind, near, pair = false }) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  await d.connect();
  // The level-up works the high stats out again, so the level itself has to be enough
  await giveOwn(d.A, strong(SPECIES.TREECKO, [[GROWL, 40], [TACKLE, 35]], { level: LEVEL, exp: EXP }));
  await giveOwn(d.B, strong(SPECIES.MUDKIP, [[GROWL, 40], [TACKLE, 35]]));
  for (const e of [d.A, d.B]) await route101Done(e);
  // each fights alone with the partner on the screen: the story "individual", together only within one tile, no wild 2v2
  if (!pair) for (const [k, v] of [['free_mode', true], ['together_tiles', 1], ['wild_pairs', 0]]) await d.A.lua(`return tostring((coop.client:set_rule("${k}", ${v})))`);
  await choose(d.A, 4);
  await choose(d.B, 1);
  await d.step(60);
  const G = PLACE.grass;
  if (kind === 'wild') {
    if (near) await teleport(d, d.B, G.group, G.map, G.x - 1, G.y);
    await teleport(d, d.A, G.group, G.map, G.x, G.y);
  } else if (!near) await teleport(d, d.B, G.group, G.map, G.x, G.y);
  await d.step(90);
  return d;
}

// Into the battle, at x1 (where the walk ends must not depend on the speed)
async function enter(d, kind) {
  if (kind === 'wild') await encounter(d, d.A);
  else {
    for (const [dir, n] of PLACE.trainer.sight) await d.walk(d.A, dir, n);
    for (let i = 0; i < 90 && (await inOverworld(d.A)); i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
  }
  return !(await inOverworld(d.A)) && (await pairState(d.A)) === 'nil';
}

// Tackle under both cursors, and the lead's HP full (what is looked at is the speed, not who is stronger)
const aim = async (e) => {
  await e.w8(ACTION_CURSOR, 0); await e.w8(MOVE_CURSOR, 1);
  if ((await e.r16(A.gBattleMons + BM.hp)) > 0) await e.w16(A.gBattleMons + BM.hp, await e.r16(A.gBattleMons + BM.maxHp));
};

const tap = async (d, key, wait) => { await d.A.keys(key); await d.step(4); await d.A.keys(0); await d.step(wait); };

// A throws the first ball of the bag. The texts of a battle fought alone wait for a key, unlike a pair battle's: B until the menu
async function throwAlone(d) {
  const had = await balls(d.A), pocket = PLACE.bag.ballsUiAt?.();
  for (let i = 0; i < 60 && !(await bagOpen(d.A)); i++) {
    if (await menuOf(d.A, 0)) { await d.A.w8(ACTION_CURSOR, 1); await tap(d, KEY.A, 60); } else await tap(d, KEY.B, 26);
  }
  await d.step(60);
  for (let n = 0; pocket && n < 12 && (await d.A.r8(pocket)) < PLACE.bag.ballsUi; n++) await tap(d, KEY.RIGHT, 40);
  await tap(d, KEY.A, 40); await tap(d, KEY.A, 120);
  return (await balls(d.A)) === had - 1;
}

// Tackle until the field; `mid` runs once, a few rounds in
async function fight(fast, { mid = null, max = 500 } = {}) {
  let won = 0;
  for (let n = 0; n < max; n++) {
    if (await inOverworld(fast.A)) return { won, n };
    if (n === 12 && mid) await mid();
    await aim(fast.A);
    await fast.A.keys(KEY.A); await fast.step(4); await fast.A.keys(0); await fast.step(14);
    won = (await outcome(fast.A)) || won;
  }
  return { won, n: -1 };
}

const share = (list, f) => list.filter((x) => x === f).length;
const told = (list) => [...new Set(list)].sort().map((f) => `x${f}: ${share(list, f)}`).join(', ') || 'none';

async function one(t, states, n, { kind, near, caught = false, mid = null, after = near ? 1 : 4, name }) {
  const d = await begin(states, { kind, near });
  const seen = { battle: [], field: [], won: 0 }, fast = portal(d, seen);
  try {
    const before = await speed(d.A);
    t.check(`(${n}) ${name}: in the field A runs at x${near ? 1 : 4}`, before.f === (near ? 1 : 4), JSON.stringify(before));
    if (caught) await balls(d.A, 5);
    const alone = await enter(d, kind);
    t.check(`(${n}) ${name}: A fights alone`, alone, `pair ${await pairState(d.A)}`);
    if (!alone) return;
    let r;
    if (caught) {
      t.check(`(${n}) ${name}: the ball is thrown`, await throwAlone(fast), `${await balls(d.A)} left`);
      let i = 0;
      for (; i < 400 && !(await inOverworld(d.A)); i++) { await d.A.keys(KEY.B); await fast.step(4); await d.A.keys(0); await fast.step(14); }
      r = { won: seen.won, n: await inOverworld(d.A) ? i : -1 };
    } else r = await fight(fast, { mid: mid && (() => mid(d, fast)) });
    const inBattle = seen.battle.slice();
    seen.field.length = 0;
    await fast.step(120);
    t.check(`(${n}) ${name}: the battle ran at x4`, share(inBattle, 4) > inBattle.length * 0.6, told(inBattle));
    t.check(`(${n}) ${name}: it ends as it should, back in the field`, r.n >= 0 && r.won === (caught ? CAUGHT : WON), `outcome ${r.won}, ${r.n} rounds`);
    if (caught) {
      const count = await d.A.r8(PLAYER_PARTY_COUNT);
      const list = await d.B.lua('local x = coop.client:x_view(); return x and x.peer and x.peer.hp and tostring(#x.peer.hp) or "none"');
      t.check(`(${n}) ${name}: the caught Pokémon is in A's party, and B is told of it`, count === 2 && list === '4', `A has ${count}, B was told of ${list} numbers (HP and most HP of each)`);
    } else t.check(`(${n}) ${name}: A's lead gained a level`, (await partyMon(d.A, 0)).level > LEVEL, `level ${(await partyMon(d.A, 0)).level}`);
    const field = seen.field.slice(-8);
    t.check(`(${n}) ${name}: in the field again A runs at x${after}`, field.length > 0 && field.every((f) => f === after), told(seen.field));
    // held down from the first frame beside the partner: no stretch of the field at x4
    if (after === 1) t.check(`(${n}) ${name}: never faster beside the partner`, share(seen.field, 4) === 0, told(seen.field));
  } finally { await d.close(); }
}

// The trainer battle with the keys tied to A's own frames, at x1 or with B's game getting a quarter of them
async function trace(states, f) {
  const d = await begin(states, { kind: 'trainer', near: false });
  try {
    if (!(await enter(d, 'trainer'))) return null;
    const out = [];
    let low = 1;
    for (let n = 0; n < 900 && !(await inOverworld(d.A)); n++) {
      await aim(d.A);
      for (const [keys, frames] of [[KEY.A, 4], [0, 20]]) {
        await d.A.keys(keys);
        if (f === 1) await d.step(frames);
        else { const own = frames / 4; await d.solo(d.A, frames - own); await d.step(own); }
      }
      low = Math.max(low, (await speed(d.A)).f);
      out.push(`${await enemyPid(d.A, 0)}:${await ownHp(d.A)}/${await foeHp(d.A)}`);
    }
    return { out, allowed: low, done: await inOverworld(d.A) };
  } finally { await d.close(); }
}

export default async function (t, states) {
  const want = (n) => !process.env.COOP_FF || process.env.COOP_FF.split(',').map(Number).includes(n);
  const G = PLACE.grass, T = PLACE.trainer;
  if (want(1)) await one(t, states, 1, { kind: 'trainer', near: true, name: 'a trainer, B beside A' });
  if (want(2)) await one(t, states, 2, { kind: 'trainer', near: false, name: 'a trainer, B on another map' });
  if (want(3)) await one(t, states, 3, { kind: 'wild', near: true, name: 'a wild Pokémon, B beside A' });
  if (want(4)) await one(t, states, 4, { kind: 'wild', near: false, caught: true, name: 'a wild Pokémon caught, B on another map' });
  if (want(5)) await one(t, states, 5, { kind: 'trainer', near: false, after: 1, name: 'a trainer, B arrives in the middle',
    mid: (d, fast) => teleport(fast, d.B, T.group, T.map, T.x, T.y) });
  if (want(6)) await one(t, states, 6, { kind: 'trainer', near: false, name: 'a trainer, B cut off in the middle',
    mid: async (d) => { d.net.cut(d.B); await d.B.lua('coop.client.link = nil'); } });
  if (want(7)) {
    const slow = await trace(states, 1), quick = await trace(states, 4);
    const at = slow && quick ? slow.out.findIndex((x, i) => x !== quick.out[i]) : 0;
    t.check('(7) the same trainer battle at x1 and at x4: the same Pokémon and the same HP on every round', !!slow && !!quick && slow.done && quick.done
      && at < 0 && slow.out.length === quick.out.length && slow.allowed === 4,
    slow && quick ? `${slow.out.length} and ${quick.out.length} rounds; first difference ${at < 0 ? 'none' : `${at}: ${slow.out[at]} and ${quick.out[at]}`}` : 'no battle');
  }
  if (want(8) && !PLACE.wildWhy) {
    const d = await begin(states, { kind: 'wild', near: true, pair: true });
    try {
      await encounter(d, d.A);
      const list = [];
      for (let i = 0; i < 60; i++) { await d.step(10); const s = await speed(d.A); if (s.pair === 'battle') list.push(s.f); }
      t.check(`(8) a pair battle on ${G.name}: always x1`, list.length > 20 && list.every((f) => f === 1), told(list));
    } finally { await d.close(); }
  }
}
