// SPDX-License-Identifier: GPL-3.0-or-later

// npc-sync-talk: talking to an NPC both players stand next to (PLACE.talk: Route 101's look-around man
// on Emerald, Pewter City's lass on FireRed). A below him, B to his right.
// (1) both games show him on the same tile;
// (2) A talks to him: in B's game he stays on his tile, faces A's ghost (down) and is held (busy) while A's talk lasts;
// (3) B's A on him meanwhile is refused (no script starts in B) and B is told "<partner> is talking to them.";
// (4) A's talk ends: he is released in B within a network delay;
// (5) B talks to him now: the talk starts, and in A's game he faces B's ghost (right) and is held; after B's talk he has his own
// movement type back in A's game;
// (6) both press A on him on the same frame (crossed talks): both talks run, nobody hangs, both are free again and nothing is held;
// (7) B has the start menu open when A's talk starts: once B closes it he is held facing A's ghost and B's A is refused.
// Invented setup: both players are put next to him with the test teleport (warpVia); nothing else.
import { Duo, NET_SLACK } from '../lib/duo.mjs';
import { A, pos, posStr, warpVia, npcBeside, setVar } from '../lib/game.mjs';
import { KEY } from '../lib/emu.mjs';
import { PLACE, K } from '../lib/addr.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'NPC sync: a talk holds the NPC in the partner\'s game, facing the talker; the partner\'s talk is refused with a notice, then allowed';

const { lid: LID, x: NX, y: NY, group: GROUP, map: MAP, name: NAME } = PLACE.talk;
const WAIT = 60 + NET_SLACK;

async function npc(e) {
  const p = await pos(e);
  const b = await e.rr(A.gObjectEvents, 16 * 0x24);
  for (let i = 0; i < 16; i++) {
    const o = b.subarray(i * 0x24, (i + 1) * 0x24);
    if ((o[0] & 1) && o[8] === LID && o[9] === p.map && o[10] === p.group) {
      return { x: o.readInt16LE(0x10) - 7, y: o.readInt16LE(0x12) - 7, d: o[0x18] & 0xF, type: o[6] };
    }
  }
  return null;
}
const ns = (o) => (o ? `(${o.x},${o.y}) d=${o.d} type=0x${o.type.toString(16)}` : 'none');
const scriptOn = async (e) => (await e.r8(A.sGlobalScriptContextStatus)) !== 2 || (await e.r8(A.sLockFieldControls)) !== 0;
const busy = async (e) => (await e.lua(`return tostring(coop.client.npcs.busy[${LID}] ~= nil)`)) === 'true';
const stat = async (e, k) => Number(await e.lua(`return tostring(coop.client.npcs.stats.${k})`));

const REPEL_VAR = K.VAR_REPEL_STEP_COUNT - 0x4000;

// Walks `e` tile by tile to (tx, ty) while both games run (at most 12 steps; a blocked step tries the other axis)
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

async function press(d, e, k = KEY.A) { await e.keys(k); await d.step(4); await e.keys(0); await d.step(4); }

// Ends the talk running in `e`: B on every text box until the script is over. Returns the frames used or -1.
async function finish(d, e, max = 600) {
  for (let used = 0; used < max; used += 18) {
    if (!(await scriptOn(e))) return used;
    await e.keys(KEY.B); await d.step(4); await e.keys(0); await d.step(14);
  }
  return -1;
}

export default async function (t, states) {
  t.note(`invented setup: both players teleported next to ${NAME} (warpVia)`);
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await d.step(60);
    // the second one through the door follows the first one's arrival (together): both land on one tile, then walk apart
    await warpVia(d.B, GROUP, MAP, NX + 1, NY, { adv: (n) => d.step(n) });
    await warpVia(d.A, GROUP, MAP, NX, NY + 1, { adv: (n) => d.step(n) });
    for (const e of [d.A, d.B]) await setVar(e, REPEL_VAR, 250); // no wild encounter on the way
    await d.until(async () => { const [a, b] = [await pos(d.A), await pos(d.B)]; return a.x === b.x && a.y === b.y; }, { max: 2 * WAIT });
    await walkTo(d, d.B, NX + 1, NY);
    await walkTo(d, d.A, NX, NY + 1);
    await d.A.keys(KEY.UP); await d.step(4); await d.A.keys(0);
    await d.B.keys(KEY.LEFT); await d.step(4); await d.B.keys(0);
    await d.step(WAIT);
    const [nA, nB] = [await npcBeside(d.A), await npcBeside(d.B)];
    t.check('setup: A below him facing up, B to his right facing left', nA?.lid === LID && nA.dir === 'UP' && nB?.lid === LID && nB.dir === 'LEFT',
      `A ${posStr(await pos(d.A))} beside ${JSON.stringify(nA)}; B ${posStr(await pos(d.B))} beside ${JSON.stringify(nB)}`);

    // (1)
    const [a0, b0] = [await npc(d.A), await npc(d.B)];
    t.check('(1) the same tile in both games', a0 && b0 && a0.x === NX && a0.y === NY && b0.x === NX && b0.y === NY, `A ${ns(a0)} B ${ns(b0)}`);

    // (2) A talks
    await press(d, d.A);
    const startedA = await d.until(() => scriptOn(d.A), { max: 30 });
    const heldIn = await d.until(() => busy(d.B), { max: WAIT });
    await d.step(10);
    const FACE_DOWN = Number(await d.A.lua('return tostring(require("data.symbols").const.MT_FACE_DOWN)'));
    const FACE_RIGHT = Number(await d.A.lua('return tostring(require("data.symbols").const.MT_FACE_RIGHT)'));
    const b1 = await npc(d.B);
    t.check('(2) A\'s talk holds him in B\'s game: on his tile, facing A\'s ghost (down), held',
      startedA >= 0 && heldIn >= 0 && b1 && b1.x === NX && b1.y === NY && b1.d === 1 && b1.type === FACE_DOWN,
      `A's talk started ${startedA >= 0}; busy in B after ${heldIn} frames; B ${ns(b1)}`);

    // (3) B's A on him is refused, with the notice
    const from = d.B.logs.length, refused0 = await stat(d.B, 'refused');
    let startedB = false;
    for (let i = 0; i < 2; i++) {
      await press(d, d.B);
      for (let k = 0; k < 4; k++) { if (await scriptOn(d.B)) startedB = true; await d.step(4); }
    }
    const told = d.B.logs.slice(from).find((l) => msgRe('npc.busy').test(l));
    const refused = (await stat(d.B, 'refused')) - refused0;
    t.check('(3) B\'s talk to him is refused while A talks (no script), and B is told why', !startedB && refused >= 1 && !!told,
      `script in B ${startedB}; refusals ${refused}; notice: ${told ?? 'none'}`);
    const stillA = await scriptOn(d.A);

    // (4) A's talk ends: released in B
    const endA = await finish(d, d.A);
    const freedIn = await d.until(async () => !(await busy(d.B)), { max: WAIT });
    t.check('(4) A\'s talk ends: he is released in B\'s game within a network delay', stillA && endA >= 0 && freedIn >= 0,
      `A's talk was still on during (3): ${stillA}; it ended after ${endA} frames; released in B after ${freedIn}`);

    // (5) B talks now
    await d.step(10);
    await press(d, d.B);
    const startedB2 = await d.until(() => scriptOn(d.B), { max: 30 });
    const heldInA = await d.until(() => busy(d.A), { max: WAIT });
    await d.step(10);
    const a2 = await npc(d.A);
    const endB = await finish(d, d.B);
    const freedA = await d.until(async () => !(await busy(d.A)), { max: WAIT });
    await d.step(20);
    const a3 = await npc(d.A);
    t.check('(5) B may talk now; in A\'s game he faces B\'s ghost (right) and is held, then gets his own movement back',
      startedB2 >= 0 && heldInA >= 0 && a2 && a2.d === 4 && a2.type === FACE_RIGHT && endB >= 0 && freedA >= 0 && a3 && a3.type === a0.type,
      `B's talk started after ${startedB2}; held in A after ${heldInA}: ${ns(a2)}; B's talk ended ${endB}; released ${freedA}: ${ns(a3)} (own type 0x${a0?.type.toString(16)})`);

    // (6) crossed talks
    await d.step(30);
    await d.A.keys(KEY.A); await d.B.keys(KEY.A); await d.step(4); await d.A.keys(0); await d.B.keys(0);
    const both = await d.until(async () => (await scriptOn(d.A)) && (await scriptOn(d.B)), { max: 30 });
    let free = -1;
    for (let used = 0; used < 1200; used += 18) {
      const [onA, onB] = [await scriptOn(d.A), await scriptOn(d.B)];
      if (!onA && !onB) { free = used; break; }
      if (onA) await d.A.keys(KEY.B);
      if (onB) await d.B.keys(KEY.B);
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    await d.step(WAIT);
    const [bA, bB, a6] = [await busy(d.A), await busy(d.B), await npc(d.A)];
    t.check('(6) crossed talks: both run, both games are free again, nothing stays held', both >= 0 && free >= 0 && !bA && !bB && a6?.type === a0.type,
      `both talking after ${both}; free after ${free}; held A ${bA} B ${bB}; A ${ns(a6)}`);

    // (7) B in the start menu when A's talk starts
    await d.B.keys(KEY.START); await d.step(4); await d.B.keys(0); await d.step(60);
    await press(d, d.A);
    const started7 = await d.until(() => scriptOn(d.A), { max: 30 });
    await d.step(WAIT);
    for (let k = 0; k < 6 && (k === 0 || (await d.B.r8(A.sLockFieldControls)) !== 0); k++) { await d.B.keys(KEY.B); await d.step(8); await d.B.keys(0); await d.step(30); } // the start menu closes with B (one press on Emerald; a game's may need more)
    const b7 = await npc(d.B), held7 = await busy(d.B);
    const from7 = d.B.logs.length;
    await press(d, d.B);
    let started7B = false;
    for (let k = 0; k < 4; k++) { if (await scriptOn(d.B)) started7B = true; await d.step(4); }
    const told7 = d.B.logs.slice(from7).find((l) => msgRe('npc.busy').test(l));
    const end7 = await finish(d, d.A);
    t.check("(7) B had the menu open when A's talk started: after closing it he is held facing A's ghost and B's talk is refused",
      started7 >= 0 && held7 && b7?.d === 1 && b7?.type === FACE_DOWN && !started7B && !!told7 && end7 >= 0,
      `A talking ${started7 >= 0}; B ${ns(b7)} held ${held7}; B's script ${started7B}; notice ${told7 ?? 'none'}; A's talk ended ${end7}`);
  } finally { await d.close(); }
}
