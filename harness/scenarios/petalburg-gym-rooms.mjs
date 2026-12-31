// SPDX-License-Identifier: GPL-3.0-or-later

// petalburg-gym-rooms: story mode "together" through Petalburg's gym, whose rooms are one map joined by doors (warps within the map).
// Whoever goes through a door first is far from the partner, but the partner can always follow through the same door, and the trainer
// behind it, who waits for both, fights once both are in. The left way is played from the entrance to Norman: door, trainer (a real pair
// battle) and the next door, all on foot. Then every other door of the gym is taken by both, with its room's trainer beaten beforehand,
// and one player alone comes back out of a room.
// Invented setup: the gym's story state and its four badges, both players' Pokémon, the first teleport and those in front of the other doors. Emerald only.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, inOverworld, giveOwn, setFlag, setVar, flag, pos, posStr } from '../lib/game.mjs';
import { teleport } from '../lib/story-case.mjs';
import { K, REC } from '../lib/addr.mjs';

export const title = 'together: both players get through the rooms of Petalburg\'s gym to Norman, one door after the other';
export const skip = () => (REC.id === 'bpee' ? undefined : `the gym's map, vars and trainers are Emerald (USA)'s; the active ROM is ${REC.id}`);

const GYM = [8, 1], STATE = 0x85;
const T = { Randall: 71, Parker: 72, George: 73, Berke: 74, Mary: 89, Alexia: 90, Jody: 91 };
// the way that is played: the door's tile, where it leads, and the trainer of that room with their tile
const WAY = [
  { door: [1, 105], to: [7, 85], who: 'Randall', at: [4, 81] },
  { door: [1, 79], to: [7, 46], who: 'Parker', at: [4, 42] },
  { door: [7, 40], to: [1, 20], who: 'Jody', at: [4, 16] },
  { door: [7, 14], to: [1, 7] },
];
const OTHERS = [
  { door: [7, 105], to: [1, 98] },
  { door: [1, 92], to: [7, 59], after: 'Mary' }, { door: [7, 92], to: [1, 72], after: 'Mary' },
  { door: [7, 79], to: [1, 59], after: 'Randall' }, { door: [1, 53], to: [7, 20], after: 'Alexia' },
  { door: [7, 53], to: [1, 33], after: 'Alexia' }, { door: [1, 66], to: [7, 33], after: 'George' },
  { door: [1, 27], to: [7, 7], after: 'Berke' },
];

const lock = (e) => e.r8(A.sLockFieldControls);
const free = async (e) => (await inOverworld(e)) && (await lock(e)) === 0 && (await e.r8(A.sGlobalScriptContextStatus)) === 2;
const beaten = (e, who) => flag(e, K.TRAINER_FLAGS_START + T[who]);
async function tap(d, e, key, after = 20) { await e.keys(key); await d.step(4); await e.keys(0); await d.step(after); }

// to (x, y) on foot, round whatever stands there (the search the client uses)
async function goTo(d, e, x, y) {
  for (let i = 0; i < 60; i++) {
    const p = await pos(e);
    if (p.x === x && p.y === y) return true;
    const dir = await e.lua(`local c, b = coop.client, {}
      for _, o in ipairs(c:_objects()) do b[o.x .. "," .. o.y] = true end
      local r = require("lib.follow").path(c.env.mem, ${p.x}, ${p.y}, ${x}, ${y}, b, 60)
      return tostring(r and r[1])`);
    if (dir === 'nil') { await d.step(16); continue; }
    await d.walk(e, [, 'DOWN', 'UP', 'LEFT', 'RIGHT'][Number(dir)]);
  }
  return false;
}

// e opens the door it stands under and answers yes
async function through(d, e, { door, to }) {
  await tap(d, e, KEY.UP);
  for (let i = 0; i < 30 && (await pos(e)).y === door[1] + 1; i++) await tap(d, e, KEY.A, 30);
  await d.until(() => free(e), { max: 300 });
  await d.step(30);
  const p = await pos(e);
  return Math.abs(p.x - to[0]) <= 1 && Math.abs(p.y - to[1]) <= 1;
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const { A: a, B: b } = d;
  const at = async () => `A ${posStr(await pos(a))}, B ${posStr(await pos(b))}`;
  try {
    await d.connect();
    for (const e of d.all) {
      await giveOwn(e, { level: 80, exp: 583539, hp: 400, stat: 400, moves: [[57, 15]] }); // Surf
      for (let i = 0; i < 4; i++) await setFlag(e, K.BADGE1_FLAG + i); // 6 = four badges: with fewer the client takes the state back
      await setVar(e, STATE, 6);
    }
    await teleport(d, a, ...GYM, 3, 108);
    await teleport(d, b, ...GYM, 4, 108);
    await d.step(100);
    for (const w of WAY) {
      const [x, y] = w.door, name = `door (${w.door}) -> (${w.to})`;
      // the players take turns at being the first through
      const [one, two] = WAY.indexOf(w) % 2 ? [b, a] : [a, b];
      const there = await goTo(d, one, x, y + 1) && await through(d, one, w);
      const apart = await one.lua('return tostring(coop.client.last_gate)');
      const where = await at();
      const follows = await goTo(d, two, x, y + 1) && await through(d, two, w);
      t.check(`${name}: the first goes through, and the partner after them`, there && follows && apart === '1', `${where}; then ${await at()}; apart ${apart}`);
      if (!there || !follows) return;
      if (!w.who) break;
      const [tx, ty] = w.at;
      const before = [await beaten(one, w.who), await beaten(two, w.who)];
      await goTo(d, two, tx + (x === 1 ? 2 : -2), ty + 2);
      await goTo(d, one, tx, ty + 1);
      await tap(d, one, KEY.UP);
      const from = one.logs.length;
      let fought = false;
      const won = await d.until(async () => {
        if (!(await inOverworld(a)) && !(await inOverworld(b))) fought = true;
        const done = (await beaten(a, w.who)) === 1 && (await beaten(b, w.who)) === 1 && (await free(a)) && (await free(b));
        if (!done) { await tap(d, one, KEY.A, 6); if (!(await free(two))) await tap(d, two, KEY.A, 6); }
        return done;
      }, { max: 6000 });
      t.check(`${w.who} fights both once both are in the room, and is beaten for both`, won >= 0 && fought && before.join() === '0,0',
        `${await at()}; fought ${fought}; ${one.logs.slice(from).filter((l) => /trainer battle|refus|pair/.test(l)).slice(0, 4).join(' | ')}`);
      if (won < 0) return;
      await d.step(120);
    }
    const n = await at();
    t.check('both stand in Norman\'s room', [await pos(a), await pos(b)].every((p) => p.y >= 1 && p.y <= 8), n);

    for (const e of d.all) for (const who of Object.keys(T)) await setFlag(e, K.TRAINER_FLAGS_START + T[who]);
    const bad = [];
    let back = false;
    for (const w of OTHERS) {
      const [x, y] = w.door, side = x === 1 ? 1 : -1;
      await teleport(d, a, ...GYM, x + side, y + 1);
      await teleport(d, b, ...GYM, x + 2 * side, y + 1);
      await d.step(100);
      let one = await goTo(d, a, x, y + 1) && await through(d, a, w);
      if (one && w === OTHERS[1]) { // changed their mind (hurt, say): back by the room's mat, with the partner still behind, and in again
        const in0 = await pos(a);
        await d.walk(a, 'DOWN');
        await d.until(() => free(a), { max: 300 });
        await d.step(60);
        const out = await pos(a);
        back = Math.abs(out.x - x) <= 1 && Math.abs(out.y - y - 1) <= 3 && `${posStr(in0)} -> ${posStr(out)}`;
        one = await goTo(d, a, x, y + 1) && await through(d, a, w);
      }
      const two = await goTo(d, b, x, y + 1) && await through(d, b, w);
      if (!one || !two) bad.push(`(${w.door}): ${await at()}`);
    }
    t.check('the gym\'s other doors let both through too, one after the other', bad.length === 0, bad.join('; ') || `${OTHERS.length} doors`);
    t.check('whoever went in alone can also come back out by the mat, without the partner', back !== false, String(back));
  } finally {
    await d.close();
  }
}
