// SPDX-License-Identifier: GPL-3.0-or-later

// hack-randomizer-trainer-id: the portal's rule for a hack whose own randomizer follows the trainer ID,
// on Radical Red (the data are lua/data/rr41/symbols.lua own_rnd, from tools/games/rr41.mjs ownRandomizer). The rule:
// with the game's own randomizer on, both players get the same trainer ID and the same options. lib/coop.lua _own_tid_tick gives
// a room's guest the host's flags and, with one on, its trainer ID until the guest's game has started.
// (1) Two hosts in a room from the boot's intro state: A with the four flags (species, scaled, learnsets, abilities) and trainer ID X, B with
// none and ID Y. After the connect, B holds A's flags and ID; A keeps its own; B's SaveBlock2 + 0x8 (the gender, before the ID's unaligned
// u8[4] at +0xA: the rr41-randomizer trap) is untouched.
// (3) A guest whose game has started (the home town state) keeps its own flags and ID and says so once; with FLAG_SYS_POKEMON_GET cleared
// for a moment (as before its start) it takes the host's.
// That the result of the game itself follows the ID and not the timing is rr41-randomizer's measurement.
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<"Radical Red v4.1.ups"> COOP_BENCH_UNLOCK=rr41 COOP_LOCAL=.local-rr41 node harness/run.mjs hack-randomizer-trainer-id
import { Duo } from '../lib/duo.mjs';
import { A, flag } from '../lib/game.mjs';
import { PLACE, REC, K } from '../lib/addr.mjs';
import { state } from '../lib/boot.mjs';

export const title = 'Radical Red: the same trainer ID rule with the game\'s own randomizer on: a room\'s guest takes the host\'s flags and ID before its game starts';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Pokémon Radical Red 4.1 only (COOP_BENCH_UNLOCK=rr41); the active ROM is ${REC.id}`;
  return undefined;
}

const FLAGS = [0x940, 0x93A, 0x941, 0x942]; // species, scaled, learnsets, abilities (tools/games/rr41.mjs ownRandomizer)
const ALL = '1'.repeat(FLAGS.length);
const X = 0x11112222, Y = 0x7654ABCD;
const hex = (v) => (v >>> 0).toString(16).padStart(8, '0');
const setExt = async (e, id, on) => {
  const at = PLACE.extFlags + ((id - 0x900) >> 3), b = await e.r8(at);
  await e.w8(at, on ? b | (1 << (id & 7)) : b & ~(1 << (id & 7)));
};
// the trainer ID is a u8[4] at SaveBlock2 + 0xA, not word-aligned: written byte by byte
const setGame = async (e, tid, on) => {
  const sb2 = await e.r32(A.gSaveBlock2Ptr);
  for (let i = 0; i < 4; i++) await e.w8(sb2 + 0xA + i, (tid >>> (8 * i)) & 0xFF);
  for (const f of FLAGS) await setExt(e, f, on);
};
// the trainer ID, the flags (CFRU's array) and SaveBlock2's +0x8/+0x9
async function readGame(e) {
  const sb2 = await e.r32(A.gSaveBlock2Ptr);
  let tid = 0;
  for (let i = 3; i >= 0; i--) tid = ((tid << 8) | (await e.r8(sb2 + 0xA + i))) >>> 0;
  const flags = [];
  for (const f of FLAGS) flags.push(((await e.r8(PLACE.extFlags + ((f - 0x900) >> 3))) >> (f & 7)) & 1);
  return { tid, flags: flags.join(''), g8: (await e.r8(sb2 + 0x8)) | ((await e.r8(sb2 + 0x9)) << 8) };
}
const setFlagTo = async (e, id, v) => {
  const a = (await e.r32(A.gSaveBlock1Ptr)) + K.SB1_FLAGS + (id >> 3), b = await e.r8(a);
  await e.w8(a, v ? b | (1 << (id & 7)) : b & ~(1 << (id & 7)));
};
const show = (g) => `ID ${hex(g.tid)}, flags ${g.flags}, +0x8 ${g.g8.toString(16)}`;

export default async function (t) {
  t.note(`invented setup: the randomizer flags (0x${FLAGS.map((f) => f.toString(16)).join(', 0x')}) and the trainer ID written on host A only; B with none and another ID`);
  // (1) the room
  {
    const d = await Duo.start({ stateA: state('intro'), stateB: state('intro') });
    try {
      await setGame(d.A, X, true);
      await setGame(d.B, Y, false);
      await d.step(30);
      const b0 = await readGame(d.B);
      await d.connect();
      const took = await d.until(async () => { const b = await readGame(d.B); return b.tid === X && b.flags === ALL; }, { max: 900 });
      await d.step(30);
      const a = await readGame(d.A), b = await readGame(d.B);
      t.check('(1) in a room the guest takes the host\'s four flags and trainer ID before its game starts', took >= 0 && b.tid === X && b.flags === ALL,
        `after ${took} frames: A ${show(a)}; B ${show(b)} (before ${show(b0)})`);
      t.check('(1) the host keeps its own; the guest\'s SaveBlock2 + 0x8 is untouched (the ID is written byte by byte) and its game goes on',
        a.tid === X && a.flags === ALL && b.g8 === b0.g8 && d.B.hasLog(/randomizer: the host's own randomizer in force here/),
        `A ${show(a)}; B ${show(b)}, before ${show(b0)}`);
    } finally { await d.close(); }
  }
  // (3) a started guest (invented: the intro state with FLAG_SYS_POKEMON_GET set, as RR's saved states all lack a first Pokemon), then the same guest as if before its start (FLAG_SYS_POKEMON_GET
  // cleared for a moment: it takes the host's)
  {
    const d = await Duo.start({ stateA: state('intro'), stateB: state('intro') });
    try {
      await setGame(d.A, X, true);
      await setGame(d.B, Y, false);
      await setFlagTo(d.B, K.FLAG_SYS_POKEMON_GET, 1);
      await d.step(30);
      const started = await flag(d.B, K.FLAG_SYS_POKEMON_GET);
      const b0 = await readGame(d.B);
      const from = d.B.logs.length;
      await d.connect();
      await d.step(300);
      const b = await readGame(d.B);
      const said = d.B.logsSince(from).filter((l) => /randomizer: this game has started with its own randomizer/.test(l)).length;
      t.check('(3) a guest whose game has started keeps its own flags and ID and says so once', started === 1 && b.tid === Y && b.flags === b0.flags && said === 1,
        `FLAG_SYS_POKEMON_GET ${started}; B ${show(b)}, before ${show(b0)}; said ${said}`);
      await setFlagTo(d.B, K.FLAG_SYS_POKEMON_GET, 0);
      const took = await d.until(async () => { const g = await readGame(d.B); return g.tid === X && g.flags === ALL; }, { max: 600 });
      await setFlagTo(d.B, K.FLAG_SYS_POKEMON_GET, 1);
      await d.step(30);
      const b2 = await readGame(d.B);
      t.check('(3) the same guest before its start (the flag cleared for a moment) takes the host\'s', took >= 0 && b2.tid === X && b2.flags === ALL, `after ${took} frames: B ${show(b2)}`);
    } finally { await d.close(); }
  }
}
