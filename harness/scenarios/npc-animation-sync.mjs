// SPDX-License-Identifier: GPL-3.0-or-later

// npc-animation-sync: a service NPC's animation plays in the partner's game too. A talks to the
// Pokémon Center nurse over the counter; B stands in the same room with the nurse on screen.
// (1) A's heal starts (Task_PokecenterHeal exists in A);
// (2) the same effect task exists in B's game (the replay), while B has a direction held down: B does not move (the controls are held);
// (3) when the effect ends B is free again within a second: the held direction walks B a step (and the stub's hold counter is 0);
// (4) B's party (every byte), money and the stub's own state are what they were: the replay is cosmetic.
// Invented setup: both players are put in the Pokémon Center with the test teleport (warpVia); B's first Pokémon is hurt (HP 1) so
// that a heal in B would show; the nurse's own script heals A only.
import { Duo, NET_SLACK } from '../lib/duo.mjs';
import { A, pos, posStr, warpVia, setVar, givePokemon, PLAYER_PARTY } from '../lib/game.mjs';
import { KEY } from '../lib/emu.mjs';
import { PLACE, K, REC } from '../lib/addr.mjs';

export const title = 'Services: the nurse\'s heal effect plays in the partner\'s game, which is held while it lasts and untouched otherwise';
export function skip() {
  if (!PLACE.nurse) return `${REC.id} has no nurse place yet (the plain FireRed, LeafGreen and Emerald dumps only; hacks keep GAME_SERVICES 0, see docs/protocol.md)`;
  // a build without the service replay (GAME_SERVICES 0: the hacks) has no heal task to look for: its data write Task_PokecenterHeal false
  if (A.Task_PokecenterHeal === undefined) return `${REC.id} keeps GAME_SERVICES 0: no partner heal replay (Task_PokecenterHeal is withheld in its symbols.lua, see docs/protocol.md)`;
  return undefined;
}

const WAIT = 60 + NET_SLACK;
const REPEL_VAR = K.VAR_REPEL_STEP_COUNT - 0x4000;

const healTask = async (e) => {
  const b = await e.rr(A.gTasks, 16 * 0x28), want = (A.Task_PokecenterHeal | 1) >>> 0;
  for (let i = 0; i < 16; i++) if (b[i * 0x28 + 4] && b.readUInt32LE(i * 0x28) === want) return true;
  return false;
};
const scriptOn = async (e) => (await e.r8(A.sGlobalScriptContextStatus)) !== 2 || (await e.r8(A.sLockFieldControls)) !== 0;
const money = async (e) => Number(await e.lua('return tostring(coop.client.save:money())'));
const hold = async (e) => Number(await e.lua('return tostring(coop.client.box:u8("SVC_HOLD"))'));
const NURSE = PLACE.nurse;

async function walkTo(d, e, tx, ty) {
  for (let i = 0; i < 12; i++) {
    const p = await pos(e);
    if (p.x === tx && p.y === ty) return;
    const dirs = [];
    if (p.x !== tx) dirs.push(p.x < tx ? 'RIGHT' : 'LEFT');
    if (p.y !== ty) dirs.push(p.y < ty ? 'DOWN' : 'UP');
    const q = await d.walk(e, dirs[i % dirs.length], 1);
    if (q.x === p.x && q.y === p.y && dirs.length > 1) await d.walk(e, dirs[(i + 1) % dirs.length], 1);
  }
}

export default async function (t, states) {
  t.note(`invented setup: both players teleported into ${NURSE.name}'s room (warpVia); B's first Pokémon is hurt`);
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await d.step(60);
    await warpVia(d.B, NURSE.group, NURSE.map, NURSE.b[0], NURSE.b[1], { adv: (n) => d.step(n) });
    await warpVia(d.A, NURSE.group, NURSE.map, NURSE.a[0], NURSE.a[1], { adv: (n) => d.step(n) });
    for (const e of [d.A, d.B]) await setVar(e, REPEL_VAR, 250);
    await d.until(async () => { const [a, b] = [await pos(d.A), await pos(d.B)]; return a.x === b.x && a.y === b.y; }, { max: 2 * WAIT });
    await walkTo(d, d.B, NURSE.b[0], NURSE.b[1]);
    await walkTo(d, d.A, NURSE.a[0], NURSE.a[1]);
    await d.A.keys(KEY.UP); await d.step(4); await d.A.keys(0);
    await d.step(WAIT);
    const [pa, pb] = [await pos(d.A), await pos(d.B)];
    t.check('setup: A at the counter, B beside A, both in the Center',
      pa.group === NURSE.group && pa.map === NURSE.map && pb.group === NURSE.group && pb.map === NURSE.map && pa.x === NURSE.a[0] && pb.x === NURSE.b[0] && pa.y === pb.y,
      `A ${posStr(pa)} B ${posStr(pb)}`);

    // B's first Pokémon is hurt: a heal in B's game would show
    for (const e of [d.A, d.B]) await givePokemon(e); // the saved start is before the starter: nobody has a party yet
    await d.B.w16(PLAYER_PARTY + 86, 1);
    await d.step(10);
    const party0 = (await d.B.rr(PLAYER_PARTY, 6 * 100)).toString('hex'), money0 = await money(d.B);
    const sbm = await d.B.r16(A.gPlayerPartyCount);

    // A talks: A over the counter, A presses on until the effect task exists (or the talk ends)
    let seenA = false, seenB = false, frozen = true, framesB = 0, heldMax = 0;
    let start = await pos(d.B);
    for (let i = 0; i < 800 && !(seenA && !(await healTask(d.A)) && (await healTask(d.B)) === false && i > 20 && seenB); i++) {
      if (!seenA) { // press A on every text box
        if (i % 12 === 0) await d.A.keys(KEY.A); else if (i % 12 === 3) await d.A.keys(0);
      } else await d.A.keys(0);
      await d.step(2);
      if (!seenA && (await healTask(d.A))) seenA = true;
      if (await healTask(d.B)) {
        if (!seenB) { start = await pos(d.B); await d.B.keys(KEY.DOWN); } // once the effect shows in B, B holds a direction for the rest
        seenB = true; framesB += 2;
        heldMax = Math.max(heldMax, await hold(d.B));
        const q = await pos(d.B);
        if (q.x !== start.x || q.y !== start.y) frozen = false;
      }
      if (seenA && !(await healTask(d.A)) && !(await healTask(d.B)) && seenB) break;
    }
    const st = async (e) => e.lua('local s = coop.client.npcs.stats; return s.sv_out .. "/" .. s.sv_in .. "/" .. s.sv_run');
    t.note(`sv sent/received/replayed: A ${await st(d.A)}, B ${await st(d.B)}`);
    t.check('(1) A\'s heal effect starts (Task_PokecenterHeal exists in A)', seenA);
    t.check('(2) the same effect task exists in B\'s game', seenB, `${framesB} frames seen`);
    t.check('(2) B is held while it lasts: its held DOWN does not move it', seenB && frozen, `B ${posStr(await pos(d.B))} from ${posStr(start)}; hold counter peaked at ${heldMax}`);
    // finish A's talk
    for (let i = 0; i < 40 && (await scriptOn(d.A)); i++) { await d.A.keys(KEY.B); await d.step(4); await d.A.keys(0); await d.step(14); }
    await d.step(30);
    t.note(`after talk: sv ${await st(d.A)}, B ${await st(d.B)}; taskB ${await healTask(d.B)}`);
    // (3) released
    const before = await pos(d.B);
    await d.step(40);
    const after = await pos(d.B);
    await d.B.keys(0);
    t.check('(3) B is free after the effect: the held DOWN walks it', (after.y > start.y || after.x !== start.x) && (await hold(d.B)) === 0 && !(await healTask(d.B)),
      `B ${posStr(before)} -> ${posStr(after)}; start ${posStr(start)}; hold ${await hold(d.B)}; task ${await healTask(d.B)}`);
    // (4) cosmetic only
    const party1 = (await d.B.rr(PLAYER_PARTY, 6 * 100)).toString('hex');
    t.check('(4) B\'s party, money and party size are unchanged (still hurt)', party1 === party0 && (await money(d.B)) === money0 && (await d.B.r16(A.gPlayerPartyCount)) === sbm,
      `party ${party1 === party0 ? 'same' : 'DIFFERENT'}; money ${money0} -> ${await money(d.B)}`);
  } finally { await d.close(); }
}
