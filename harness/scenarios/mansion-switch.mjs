// SPDX-License-Identifier: GPL-3.0-or-later

// mansion-switch: Pokemon Mansion's statues hold a switch that moves the walls of every floor, as often as a player likes. It is
// no scene of the two: whoever stands at a statue presses it, wherever the partner is and whatever "Together" is set to, and the
// switch is one for both games.
//   (1) A alone at the 3F statue, B on another map: pressed and pressed back. Together, Together set to ask, and Individual.
//   (2) Both on 3F: one press moves the walls once in both games, and then B presses it back.
//   (3) Both press at the same moment, on two floors: the two games end with the same switch and the walls that go with it.
//   (4) B is in the room of 3F the press shuts: nothing shuts around B, who walks out, and then the walls are drawn.
//   (5) B stands on the very tile that becomes a wall: the wall waits until B is off it.
//   (6) B is in the room of 2F where a hole of 3F lands, and A presses the switch back: its only warp takes nobody anywhere, so
//   the walls wait for B there too.
// Invented memory setup: both warped into the mansion, with a level 100 lead and Repel (its floors have wild Pokemon, and a turn
// in place can meet one: a battle in the middle of a press reads as a switch that does not answer).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, setFlag, clearFlag, inOverworld, flag, pos, posStr, givePokemon, setVar } from '../lib/game.mjs';
import { K, REC } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = 'Pokemon Mansion: one player alone presses the statue\'s switch, and both games agree on it';
export const unlocked = true;
export const skip = () => (/^(bp[rg]|rr41)/.test(REC.id) ? undefined : `Kanto only: the active ROM is ${REC.id}`);

const F1 = [1, 59], F2 = [1, 60], F3 = [1, 61], SWITCH = 0x26C;
const STATUE1 = [5, 6], STATUE3 = [12, 6]; // the tile below each statue
// 3F: a tile that is a wall while the switch is pressed, and one that is a wall while it is not
const SHUTS = [21, 7], OPENS = [18, 11];
const SHUTS2 = [25, 15]; // 2F: a wall while the switch is not pressed, the way out of the room round (25, 18)
const solidAt = async (e, [x, y]) => (await e.lua(`local f = require("lib.follow"); local m = coop.client.env.mem
  local w, p = m.read32(f.BACKUP_LAYOUT), m.read32(f.BACKUP_LAYOUT + 8)
  return (m.read16(p + ((${y} + 7) * w + ${x} + 7) * 2) & 0x0C00) ~= 0 and "#" or "."`));
const walls3 = async (e) => (await solidAt(e, SHUTS)) + (await solidAt(e, OPENS)); // ".#" not pressed, "#." pressed
const quiet = async (e) => (await inOverworld(e)) && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
const flags = async (d) => `${await flag(d.A, SWITCH)}${await flag(d.B, SWITCH)}`;
const told = (e, n) => e.logs.slice(n).filter((l) => !l.startsWith('@@') && /lock-step|invit|together|way on this map|walls|rror/i.test(l)).slice(-5).join(' | ');

/** The players of `list` talk to the statue in front of them and say yes; true when each one's own switch moved and they are free. */
async function pressSwitch(d, list, max = 60) {
  const was = [], done = list.map(() => false);
  for (const e of list) was.push(await flag(e, SWITCH));
  for (let i = 0; i < max; i++) {
    const keys = [];
    for (let k = 0; k < list.length; k++) {
      done[k] ||= (await flag(list[k], SWITCH)) !== was[k];
      keys.push(done[k] ? KEY.B : KEY.A); // B closes what is left and talks to nothing
    }
    let free = done.every(Boolean);
    for (const e of list) free &&= await quiet(e);
    if (free) break;
    for (let k = 0; k < list.length; k++) await list[k].keys(keys[k]);
    await d.step(4);
    for (const e of list) await e.keys(0);
    await d.step(12);
  }
  let ok = done.every(Boolean);
  for (const e of list) ok &&= await quiet(e);
  return ok;
}
const face = async (d, e) => { await e.press(KEY.UP, 4, 4); await d.step(20); };
const LEAD = { species: 143, level: 100, exp: 1250000, hp: 999, stat: 999, moves: [[34, 15]] };
const repel = async (d) => { for (const e of [d.A, d.B]) await setVar(e, K.VAR_REPEL_STEP_COUNT - 0x4000, 250); };
const ready = async (d) => { for (const e of [d.A, d.B]) await givePokemon(e, LEAD); await repel(d); };
const both = async (d, v) => { await repel(d); for (const e of [d.A, d.B]) await (v ? setFlag : clearFlag)(e, SWITCH); await d.step(60); };

async function alone(t, states, mode, rule) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await ready(d);
    if (rule) { await d.A.lua(`coop.client:set_rule(${rule})`); await d.step(60); }
    await teleport(d, d.A, ...F3, ...STATUE3);
    await face(d, d.A);
    const n = d.A.logs.length, was = await pos(d.B);
    const theirs = mode === 'Individual' ? '0' : '1'; // Individual: each game has its own story, the switch included
    const one = await pressSwitch(d, [d.A]);
    await d.step(120);
    t.check(`${mode}, B on another map: A presses the statue and ${theirs === '1' ? 'both games have it pressed' : 'only A\'s game has it pressed'}`, one && (await flags(d)) === `1${theirs}` && (await walls3(d.A)) === '#.',
      `flags ${await flags(d)}, walls ${await walls3(d.A)}; ${told(d.A, n)}`);
    const two = await pressSwitch(d, [d.A]);
    await d.step(120);
    t.check(`${mode}, B on another map: A presses it back`, one && two && (await flags(d)) === '00' && (await walls3(d.A)) === '.#',
      `flags ${await flags(d)}, walls ${await walls3(d.A)}; ${told(d.A, n)}`);
    const now = await pos(d.B);
    t.check(`${mode}: B is not taken anywhere`, posStr(now) === posStr(was) && (await quiet(d.B)), `${posStr(was)} -> ${posStr(now)}`);
  } finally { await d.close(); }
}

async function together(t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await ready(d);
    await teleport(d, d.A, ...F3, ...STATUE3);
    await teleport(d, d.B, ...F3, STATUE3[0] + 1, STATUE3[1] + 1);
    await face(d, d.A);
    let n = d.B.logs.length;
    let ok = await pressSwitch(d, [d.A]);
    await d.step(180);
    t.check('both on 3F, A presses: pressed once, and the walls move in both games', ok && (await flags(d)) === '11' && (await walls3(d.A)) === '#.' && (await walls3(d.B)) === '#.',
      `flags ${await flags(d)}, walls ${await walls3(d.A)} ${await walls3(d.B)}; ${told(d.B, n)}`);
    await teleport(d, d.A, ...F3, STATUE3[0] - 1, STATUE3[1] + 1);
    await teleport(d, d.B, ...F3, ...STATUE3);
    await face(d, d.B);
    n = d.B.logs.length;
    ok = await pressSwitch(d, [d.B]);
    await d.step(180);
    t.check('both on 3F, B presses it back: the walls move back in both games', ok && (await flags(d)) === '00' && (await walls3(d.A)) === '.#' && (await walls3(d.B)) === '.#',
      `flags ${await flags(d)}, walls ${await walls3(d.A)} ${await walls3(d.B)}; ${told(d.B, n)}`);

    await both(d, 0);
    await teleport(d, d.A, ...F3, ...STATUE3);
    await teleport(d, d.B, ...F1, ...STATUE1);
    for (const e of [d.A, d.B]) await face(d, e);
    ok = await pressSwitch(d, [d.A, d.B]);
    await d.step(240);
    const f = await flags(d), w = await walls3(d.A);
    t.check('two presses at the same moment on two floors: one switch, and the walls of it', ok && (f === '11' ? w === '#.' : f === '00' && w === '.#'), `flags ${f}, walls ${w}`);

    // (4) and (5): B in the room that shuts, then on the tile itself; A presses on 1F
    for (const [what, x, y, out] of [['in the room the press shuts', 23, 7, 5], ['on the tile that becomes a wall', SHUTS[0], SHUTS[1], 3]]) {
      await both(d, 0);
      await teleport(d, d.B, ...F1, ...STATUE1);
      await teleport(d, d.B, ...F3, x, y);
      await teleport(d, d.A, ...F1, ...STATUE1);
      await face(d, d.A);
      n = d.B.logs.length;
      ok = await pressSwitch(d, [d.A]);
      await d.step(240);
      t.check(`B ${what}: A's press reaches B and nothing shuts around B`, ok && (await flags(d)) === '11' && (await solidAt(d.B, SHUTS)) === '.',
        `flags ${await flags(d)}, walls ${await walls3(d.B)}, B ${posStr(await pos(d.B))}; ${told(d.B, n)}`);
      const p = await d.walk(d.B, 'LEFT', out);
      await d.step(180);
      t.check(`B ${what}: B walks out, and then the walls are drawn`, p.x < SHUTS[0] && (await walls3(d.B)) === '#.' && (await quiet(d.B)),
        `B ${posStr(p)}, walls ${await walls3(d.B)}; ${told(d.B, n)}`);
    }

    await both(d, 1);
    await teleport(d, d.B, ...F2, SHUTS2[0], SHUTS2[1] + 3);
    await teleport(d, d.A, ...F3, ...STATUE3);
    await face(d, d.A);
    n = d.B.logs.length;
    ok = await pressSwitch(d, [d.A]);
    await d.step(240);
    t.check('B in the room of 2F where a hole lands: A presses it back and B is not shut in', ok && (await flags(d)) === '00' && (await solidAt(d.B, SHUTS2)) === '.',
      `flags ${await flags(d)}, way ${await solidAt(d.B, SHUTS2)}, B ${posStr(await pos(d.B))}; ${told(d.B, n)}`);
    const p = await d.walk(d.B, 'UP', 6);
    await d.step(180);
    t.check('B walks out of that room, and then the walls are drawn', p.y < SHUTS2[1] - 2 && (await solidAt(d.B, SHUTS2)) === '#' && (await quiet(d.B)),
      `B ${posStr(p)}, way ${await solidAt(d.B, SHUTS2)}; ${told(d.B, n)}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  await alone(t, states, 'Together', null);
  await alone(t, states, 'Together set to ask', '"story_follow", "ask"');
  await alone(t, states, 'Individual', '"free_mode", true');
  await together(t, states);
}
