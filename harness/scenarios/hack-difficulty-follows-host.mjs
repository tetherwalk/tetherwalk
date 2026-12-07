// SPDX-License-Identifier: GPL-3.0-or-later

// hack-difficulty-follows-host: the hack's own difficulty mode follows the host in a room, as its randomizer does
// (hack-randomizer-trainer-id). Until the guest's game has started (FLAG_SYS_POKEMON_GET) lib/coop.lua _own_tid_tick / _own_mode_apply give a room's
// guest the host's mode (data: lua/data/<id>/symbols.lua own_mode, from tools/games/<id>.mjs ownMode); a started game keeps its own, says
// so once, and the master's mode decides pair battles as before (rr41-difficulty-modes).
//   Radical Red: the mode flags 0x1032 Min Grinding, 0x1033 Easy, 0x1034 Hardcore, 0x103C Restricted, 0x10BE restricted player.
//   A game with its own difficulty variable: the difficulty flag 0x16E0 and var 0x50DF (both in CFRU's arrays). The var is NOT in the story sync (flags.lua policy 0), which
//   the check (0) shows: a guest that only has the story sync keeps its own var.
// (1) Hardcore on host A, Normal on guest B, both from the boot's intro state: after
//     the connect B holds A's mode, A keeps its own; B answering its new-game questions again is overwritten; A changing mode is followed.
// (2) A guest whose game has started keeps its own mode and says so once (in the log and in words); with FLAG_SYS_POKEMON_GET cleared for
//     a moment it takes the host's.
// (3) A host with the mode off: the guest's goes off too (the host's world is in force in both).
// Invented memory setup: the mode written in CFRU's arrays (PLACE.extFlags, PLACE.extVars), as the new-game scripts would.
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<"Radical Red v4.1.ups"> COOP_BENCH_UNLOCK=<rr41> COOP_LOCAL=.local-<id> node harness/run.mjs hack-difficulty-follows-host
import { Duo } from '../lib/duo.mjs';
import { A, flag } from '../lib/game.mjs';
import { PLACE, REC, K } from '../lib/addr.mjs';
import { state } from '../lib/boot.mjs';

export const title = 'The hack\'s own difficulty mode: a room\'s guest takes the host\'s mode before its game starts, a started guest keeps its own';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Radical Red 4.1 only; the active ROM is ${REC.id}`;
  return undefined;
}

// the mode as the games keep it: flag ids and var ids (ids, not addresses; the arrays' bases come from PLACE)
const MODE = REC.id === 'rr41'
  ? { flags: [K.RR_FLAG_MIN_GRINDING, K.RR_FLAG_EASY, K.RR_FLAG_HARDCORE, K.RR_FLAG_RESTRICTED, K.RR_FLAG_RESTRICT_PLAYER], vars: [],
      hard: { flags: '10101', vars: [] }, normal: { flags: '00000', vars: [] }, easy: { flags: '01000', vars: [] }, other: { flags: '00011', vars: [] } }
  : { flags: [0x16E0], vars: [0x50DF],
      hard: { flags: '1', vars: [3] }, normal: { flags: '0', vars: [1] }, easy: { flags: '0', vars: [0] }, other: { flags: '1', vars: [2] } };

const setFlag = async (e, id, on) => {
  const at = PLACE.extFlags + ((id - 0x900) >> 3), b = await e.r8(at);
  await e.w8(at, on ? b | (1 << (id & 7)) : b & ~(1 << (id & 7)));
};
const getFlag = async (e, id) => ((await e.r8(PLACE.extFlags + ((id - 0x900) >> 3))) >> (id & 7)) & 1;
const setMode = async (e, m) => {
  for (let i = 0; i < MODE.flags.length; i++) await setFlag(e, MODE.flags[i], m.flags[i] === '1');
  for (let i = 0; i < MODE.vars.length; i++) await e.w16(PLACE.extVars + (MODE.vars[i] - 0x5000) * 2, m.vars[i]);
};
async function readMode(e) {
  let flags = '';
  for (const f of MODE.flags) flags += await getFlag(e, f);
  const vars = [];
  for (const v of MODE.vars) vars.push(await e.r16(PLACE.extVars + (v - 0x5000) * 2));
  return { flags, vars };
}
const same = (a, b) => a.flags === b.flags && a.vars.join() === b.vars.join();
const show = (m) => `flags ${m.flags}, vars [${m.vars.join(',')}]`;
const setStarted = async (e, v) => {
  const a = (await e.r32(A.gSaveBlock1Ptr)) + K.SB1_FLAGS + (K.FLAG_SYS_POKEMON_GET >> 3), b = await e.r8(a), bit = 1 << (K.FLAG_SYS_POKEMON_GET & 7);
  await e.w8(a, v ? b | bit : b & ~bit);
};

export default async function (t) {
  t.note(`invented setup: the difficulty mode (${MODE.flags.length} flags, ${MODE.vars.length} vars) written in CFRU's arrays on each host, as the new-game scripts would`);
  // (1) the room, from the intro state (before the starter)
  {
    const d = await Duo.start({ stateA: state('intro'), stateB: state('intro') });
    try {
      await setMode(d.A, MODE.hard);
      await setMode(d.B, MODE.normal);
      await d.step(30);
      const b0 = await readMode(d.B);
      t.check('(1) before the room the two games hold different modes (the check is not vacuous)', same(b0, MODE.normal) && !same(b0, MODE.hard), `B ${show(b0)}`);
      await d.connect();
      const took = await d.until(async () => same(await readMode(d.B), MODE.hard), { max: 900 });
      await d.step(30);
      const a = await readMode(d.A), b = await readMode(d.B);
      t.check('(1) in a room the guest takes the host\'s difficulty mode before its game starts', took >= 0 && same(b, MODE.hard), `after ${took} frames: A ${show(a)}; B ${show(b)} (before ${show(b0)})`);
      t.check('(1) the host keeps its own mode and the guest says which one is in force', same(a, MODE.hard) && d.B.hasLog(/randomizer: the host's difficulty mode in force here/), `A ${show(a)}`);
      await setMode(d.B, MODE.normal); // the guest answers its new-game questions again, later
      const back = await d.until(async () => same(await readMode(d.B), MODE.hard), { max: 600 });
      t.check('(1) the guest\'s own answer to the new-game questions is overwritten by the host\'s', back >= 0, `after ${back} frames: B ${show(await readMode(d.B))}`);
      await setMode(d.A, MODE.other); // the host changes its mode: the guest follows
      const follow = await d.until(async () => same(await readMode(d.B), MODE.other), { max: 600 });
      t.check('(1) the host changing its mode is followed by the guest', follow >= 0 && same(await readMode(d.A), MODE.other), `after ${follow} frames: B ${show(await readMode(d.B))}`);
    } finally { await d.close(); }
  }
  // (2) a started guest (invented: FLAG_SYS_POKEMON_GET set on the intro state), then the same guest as if before its start
  {
    const d = await Duo.start({ stateA: state('intro'), stateB: state('intro') });
    try {
      await setMode(d.A, MODE.hard);
      await setMode(d.B, MODE.easy);
      await setStarted(d.B, true);
      await d.step(30);
      const started = await flag(d.B, K.FLAG_SYS_POKEMON_GET);
      const from = d.B.logs.length;
      await d.connect();
      await d.step(300);
      const b = await readMode(d.B);
      const said = d.B.logsSince(from).filter((l) => /randomizer: this game has started in its own difficulty mode/.test(l)).length;
      t.check('(2) a guest whose game has started keeps its own mode and says so once', started === 1 && same(b, MODE.easy) && said === 1, `FLAG_SYS_POKEMON_GET ${started}; B ${show(b)}; said ${said}`);
      await setStarted(d.B, false);
      const took = await d.until(async () => same(await readMode(d.B), MODE.hard), { max: 600 });
      await setStarted(d.B, true);
      t.check('(2) the same guest before its start (the flag cleared for a moment) takes the host\'s', took >= 0, `after ${took} frames: B ${show(await readMode(d.B))}`);
    } finally { await d.close(); }
  }
  // (3) the host with the mode off
  {
    const d = await Duo.start({ stateA: state('intro'), stateB: state('intro') });
    try {
      await setMode(d.A, MODE.normal);
      await setMode(d.B, MODE.hard);
      await d.step(30);
      await d.connect();
      const took = await d.until(async () => same(await readMode(d.B), MODE.normal), { max: 900 });
      t.check('(3) a host in the default mode puts the guest back to it', took >= 0, `after ${took} frames: B ${show(await readMode(d.B))}`);
    } finally { await d.close(); }
  }
}
