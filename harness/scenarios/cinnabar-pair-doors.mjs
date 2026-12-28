// SPDX-License-Identifier: GPL-3.0-or-later

// cinnabar-pair-doors: Cinnabar gym, Together. The room 3 trainer is beaten, then the room 4 one is talked to: his own script opens
// the fourth door (flag 0x269) once he is beaten, so he must not have been taken along as the second trainer of room 3's pair.
// Then the quiz machine of room 4 is tried, from every tile and facing that can reach it (Radical Red's one cannot be read).
// Last, the save an earlier version left shut in (the trainer beaten, the door shut): talking to him must battle again.
// Invented memory setup: both warped inside with the first two doors open and their trainers beaten, one strong Pokemon each.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, giveOwn, setFlag, clearFlag, inOverworld, flag, pos, posStr } from '../lib/game.mjs';
import { K, REC } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = 'Cinnabar gym: the trainer after a pair battle still opens his door';
export const unlocked = true;
export const skip = () => (/^(bp[rg]|rr41)/.test(REC.id) ? undefined : `Kanto only: the active ROM is ${REC.id}`);

const GYM = [12, 0], QUIZ_FLAG = 0x265, DOOR3 = 0x268, DOOR4 = 0x269;
const RAMON = 214, DEREK = 179, EARLIER = [213, 177, 178]; // room 3, room 4, and the trainers before them
const BADGES = [0, 1, 2, 3, 4, 5, 6, 7].map((i) => 0x820 + i); // FireRed's badge flags
const DOOR4_TILES = [[11, 22], [11, 23]];
const RR = /^rr41/.test(REC.id);
const MACHINE = RR ? [[12, 16], [12, 17]] : [[13, 17], [14, 17]]; // room 4's quiz machine, by each game's own sign events

const wall = async (e, x, y) => (await e.lua(`local f = require("lib.follow"); local m = coop.client.env.mem
  local w, p = m.read32(f.BACKUP_LAYOUT), m.read32(f.BACKUP_LAYOUT + 8)
  return (m.read16(p + ((${y} + 7) * w + ${x} + 7) * 2) & 0x0C00) ~= 0 and "#" or "."`));
const door4 = async (e) => (await Promise.all(DOOR4_TILES.map(([x, y]) => wall(e, x, y)))).join('');
const scripted = async (e) => (await e.r8(A.sGlobalScriptContextStatus)) !== 2;
const quiet = async (e) => (await inOverworld(e)) && (await e.lua('return tostring(coop.client.pair.state)')) === 'nil'
  && !(await scripted(e)) && (await e.r8(A.sLockFieldControls)) === 0;
const told = (e, n) => e.logs.slice(n).filter((l) => /lock-step|trainer|pair|rror/i.test(l) && !l.startsWith('@@')).slice(-10).join(' | ');

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const press = async (list, key = KEY.A) => { for (const e of list) await e.keys(key); await d.step(4); for (const e of list) await e.keys(0); };
  // presses a button in the games that show something until both are free
  const play = async (max, key) => {
    for (let i = 0, calm = 0; i < max && calm < 8; i++) {
      const busy = [];
      for (const e of [d.A, d.B]) if (!(await quiet(e))) busy.push(e);
      calm = busy.length ? 0 : calm + 1;
      await press(busy, key); await d.step(6);
    }
    return (await quiet(d.A)) && (await quiet(d.B));
  };
  // A talks to the trainer above; says whether a pair battle ran, and plays on until both are free
  const talk = async () => {
    await d.A.press(KEY.UP, 4, 4);
    await d.step(30);
    await press([d.A]);
    let fought = false;
    for (let i = 0, calm = 0; i < 6000 && calm < 8; i++) {
      const busy = [];
      for (const e of [d.A, d.B]) if (!(await quiet(e))) busy.push(e);
      fought ||= (await d.A.lua('return tostring(coop.client.pair.state)')) === 'battle';
      calm = busy.length ? 0 : calm + 1;
      await press(busy); await d.step(6);
    }
    return { fought, over: (await quiet(d.A)) && (await quiet(d.B)) };
  };
  const beaten = async (e, id) => flag(e, K.TRAINER_FLAGS_START + id);
  const both = async (fn) => `${await fn(d.A)} ${await fn(d.B)}`;
  try {
    await d.connect();
    // The player's own OT and every badge (no disobedience), and given again before each battle: a battle gives the Pokémon back its
    // species' real stats, and these invented ones are what makes its result certain
    const strong = { level: 100, exp: 1250000, hp: 999, stat: 999, moves: [[57, 15], [58, 10], [89, 10]], slot: 0, count: 1 };
    const give = async () => { await giveOwn(d.A, { ...strong, species: 9 }); await giveOwn(d.B, { ...strong, species: 131 }); };
    await give();
    for (const e of [d.A, d.B]) {
      for (const f of [...BADGES, QUIZ_FLAG, QUIZ_FLAG + 2, ...EARLIER.map((id) => K.TRAINER_FLAGS_START + id)]) await setFlag(e, f);
    }
    await d.step(120);

    // room 3: the trainer stands at (16,11)
    await teleport(d, d.B, ...GYM, 15, 12);
    await teleport(d, d.A, ...GYM, 16, 12);
    let n = d.A.logs.length;
    const first = await talk();
    t.check('room 3: the battle runs and both finish', first.fought && first.over, `${JSON.stringify(first)}; ${told(d.A, n)}`);
    t.check('room 3: the third door is open in both games', (await both((e) => flag(e, DOOR3))) === '1 1', `0x268 ${await both((e) => flag(e, DOOR3))}`);
    t.check('room 3: the room 4 trainer was not beaten along with this one', (await both((e) => beaten(e, DEREK))) === '0 0', `beaten ${await both((e) => beaten(e, DEREK))}`);
    t.note(`after room 3: trainer ${RAMON} beaten ${await both((e) => beaten(e, RAMON))}, trainer ${DEREK} beaten ${await both((e) => beaten(e, DEREK))}`);

    // room 4: the trainer stands at (16,18)
    await teleport(d, d.B, ...GYM, 15, 19);
    await teleport(d, d.A, ...GYM, 16, 19);
    const shut = await both(door4);
    t.check('room 4: the fourth door is shut on arrival', shut === '## ##' && (await both((e) => flag(e, DOOR4))) === '0 0', `${shut}, 0x269 ${await both((e) => flag(e, DOOR4))}`);
    await give();
    const below = async () => `machine tiles ${await both(async (e) => (await Promise.all(MACHINE.map(([x, y]) => wall(e, x, y)))).join(''))}`;
    t.note(`before the talk: ${await below()}`);
    n = d.A.logs.length;
    const second = await talk();
    t.note(`after the talk: ${await below()}`);
    await d.step(120);
    const where = await both(async (e) => posStr(await pos(e)));
    t.check('room 4: both players are still in the gym after the battle', /^12:0 .* 12:0 /.test(where), where);
    t.check('room 4: talking to the trainer opens the fourth door in both games', second.over && (await both((e) => flag(e, DOOR4))) === '1 1' && (await both(door4)) === '.. ..',
      `${JSON.stringify(second)}, 0x269 ${await both((e) => flag(e, DOOR4))}, door ${await both(door4)}; ${told(d.A, n)}`);

    // the quiz machine of room 4: every tile next to it, facing it
    const sides = [];
    for (const [mx, my] of MACHINE) for (const [dir, dx, dy] of [['UP', 0, 1], ['DOWN', 0, -1], ['LEFT', 1, 0], ['RIGHT', -1, 0]]) sides.push({ dir, x: mx + dx, y: my + dy, at: `(${mx},${my})` });
    const tried = [];
    for (const s of sides) {
      if ((await wall(d.A, s.x, s.y)) === '#') { tried.push(`${s.at} from (${s.x},${s.y}) facing ${s.dir}: a wall`); continue; }
      await teleport(d, d.A, ...GYM, s.x, s.y);
      await d.A.press(KEY[s.dir], 4, 4);
      await d.step(30);
      n = d.A.logs.length;
      await press([d.A]);
      const says = (await d.until(async () => !(await quiet(d.A)), { max: 200 })) >= 0;
      tried.push(`${s.at} from (${s.x},${s.y}) facing ${s.dir} at ${posStr(await pos(d.A))}: ${says ? `the quiz starts; ${told(d.A, n)}` : 'nothing'}`);
      if (says) {
        // B advances the text and answers NO, which is right for this question
        await play(400, KEY.B);
        t.note(`after answering: 0x269 ${await both((e) => flag(e, DOOR4))}, door ${await both(door4)}`);
        break;
      }
    }
    for (const l of tried) t.note(`quiz machine ${l}`);
    t.note(`quiz machine readable: ${tried.some((l) => l.includes('the quiz starts')) ? 'yes' : 'no'}`);

    // a save already shut in by an earlier version: the room 4 trainer beaten, his door's flag unset, Blaine's badge not held
    for (const e of [d.A, d.B]) {
      await clearFlag(e, DOOR4);
      await clearFlag(e, BADGES[6]);
      await setFlag(e, K.TRAINER_FLAGS_START + DEREK);
    }
    await teleport(d, d.B, ...GYM, 15, 19);
    await teleport(d, d.A, ...GYM, 16, 19);
    await d.step(120);
    const back = await both((e) => beaten(e, DEREK));
    t.check('shut-in save: the room 4 trainer counts as not beaten again', back === '0 0' && (await both(door4)) === '## ##', `beaten ${back}, door ${await both(door4)}`);
    await give();
    n = d.A.logs.length;
    const third = await talk();
    t.check('shut-in save: talking to him battles and opens the fourth door in both games', third.fought && third.over && (await both((e) => flag(e, DOOR4))) === '1 1'
      && (await both(door4)) === '.. ..' && (await both((e) => beaten(e, DEREK))) === '1 1',
    `${JSON.stringify(third)}, 0x269 ${await both((e) => flag(e, DOOR4))}, beaten ${await both((e) => beaten(e, DEREK))}, door ${await both(door4)}; ${told(d.A, n)}`);
  } finally { await d.close(); }
}
