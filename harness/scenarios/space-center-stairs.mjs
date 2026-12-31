// SPDX-License-Identifier: GPL-3.0-or-later

// space-center-stairs: the guard of the stairs on Mossdeep's Space Center 1F turns to whoever talks to him, and then
// steps aside. That turn is not the partner's to replay ("tw" is for a trainer that walked): a partner reading the same
// words at the same time got the old tile after its own script had moved him, and he stayed on the stairs in both games
// until the map was left.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, flag, giveOwn, givePokemon, pos, posStr, setFlag, clearFlag, setVar } from '../lib/game.mjs';
import { REC, K } from '../lib/addr.mjs';
import { STRONG, teleport } from '../lib/story-case.mjs';
import { Bot, look, tap } from '../lib/bot.mjs';

export const title = 'Space Center stairs: the guard steps aside in both games, whether one player talks to him or both do';
export const skip = () => (REC.id === 'bpee' ? undefined : `Emerald only: the active ROM is ${REC.id}`);

const ROOM = [14, 9];
const GUARD = 9; // the guard's local id
const STAIRS = '13,2'; // where he stands until he steps aside

async function guard(e) {
  const b = await e.rr(A.gObjectEvents, 16 * 0x24);
  for (let i = 0; i < 16; i++) {
    const o = i * 0x24;
    if ((b[o] & 1) && b[o + 8] === GUARD) return `${b.readInt16LE(o + 0x10) - 7},${b.readInt16LE(o + 0x12) - 7}`;
  }
  return 'none';
}
const state = async (e) => `${posStr(await pos(e))} guard (${await guard(e)}) beaten ${await flag(e, 0xBF)}`;

// Both past the two grunts of the pair battle before him (116 is his own trainer, 587 the other) and the two on the floor.
async function setup(d) {
  for (const e of [d.A, d.B]) {
    await setVar(e, 0x5D, 2); await setVar(e, 0x9F, 2); await setVar(e, 0x9E, 0);
    for (const f of [0x2F4, 0xBF]) await clearFlag(e, f);
    for (const n of [116, 587, 22, 586]) await setFlag(e, K.TRAINER_FLAGS_START + n);
    for (let i = 0; i < 3; i++) await givePokemon(e, { ...STRONG, slot: i, count: 3 });
    await giveOwn(e, { ...STRONG, count: 3 });
  }
  await d.step(90);
}

// Presses A on whoever reads until both are free for a while.
async function read(d) {
  const bots = [d.A, d.B].map((e) => new Bot(e, { screens: true }));
  let still = 0;
  for (let i = 0; i < 1500 && still < 20; i++) {
    const s = [await look(d.A), await look(d.B)];
    still = s[0].free && s[1].free ? still + 1 : 0;
    await tap(d, [[d.A, s[0].free ? 0 : bots[0].next(s[0])], [d.B, s[1].free ? 0 : bots[1].next(s[1])]]);
  }
  return still >= 20;
}

async function room(t, states, name, run) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await setup(d);
    await run(d);
    const free = await read(d);
    await d.step(600);
    const [a, b] = [await guard(d.A), await guard(d.B)];
    t.check(`${name}: both are free and the guard is off the stairs in both games`,
      free && a !== STAIRS && b !== STAIRS && a !== 'none' && b !== 'none', `A ${await state(d.A)}; B ${await state(d.B)}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  await room(t, states, 'one talks to him', async (d) => {
    await teleport(d, d.A, ...ROOM, 12, 4);
    await teleport(d, d.B, ...ROOM, 13, 3);
    await d.B.press(KEY.UP, 4, 4); await d.step(20);
    await d.B.press(KEY.A, 4, 4); await d.step(30);
  });
  // both from his left at the same moment: he turns to each, and each game's words then move him
  await room(t, states, 'both talk to him at once', async (d) => {
    await teleport(d, d.A, ...ROOM, 12, 2);
    await teleport(d, d.B, ...ROOM, 12, 2);
    for (const e of [d.A, d.B]) await e.press(KEY.RIGHT, 4, 4);
    await d.step(20);
    await Promise.all([d.A.press(KEY.A, 4, 4), d.B.press(KEY.A, 4, 4)]); await d.step(30);
  });
}
