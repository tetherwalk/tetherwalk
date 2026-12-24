// SPDX-License-Identifier: GPL-3.0-or-later

// load-before-starter: a joint checkpoint made before the starter choice, both choose, both load it and choose the balls
// swapped: each takes the one the partner had. A load that kept the claims (or the partner's starter) of the game it replaced
// would refuse both. Emerald (bpee): Birch's bag, the two choose in the shared starter screen. FireRed (bpre): Oak's table,
// the host first and then the guest. Invented memory setups: those of starters-in-parallel (Emerald) and frlg-starters-pick.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { PLACE } from '../lib/addr.mjs';
import { A, pos, posStr, warpVia, setVar, partyMon, inOverworld } from '../lib/game.mjs';
import { LAB, atTheLab, toBall, openBall, refusal, confirming, st, finishPicks } from './frlg-starters-pick.mjs';
import { clearFlag, playThrough, FLAG, VAR, TREECKO, TORCHIC } from './starters-in-parallel.mjs';
import { synced, lua } from './joint-save.mjs';

export const unlocked = true;
export const title = 'a checkpoint from before the starter choice, loaded after it: both choose again with the balls swapped';

const idle = async (e) => (await inOverworld(e)) && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
const quiet = async (d) => (await synced(d)) && (await lua(d.A, 'coop.client.cp_expect')) === 'nil' &&
  (await lua(d.B, 'coop.client.cp_expect')) === 'nil' && (await idle(d.A)) && (await idle(d.B));
const party = (e) => e.r8(A.gPlayerPartyCount);
const species = async (e) => ((await party(e)) ? (await partyMon(e, 0)).species : 0);
const slot = (e) => e.lua('local c = coop.client; local d = c.cp and c.cp_pair and c.cp.idx.pairs[c.cp_pair]\n' +
  'return tostring(d and d.slots["1"] and d.slots["1"].id or "")');

// A's save or load request, asked again while it is refused (the partner's "calm" travels with a message)
async function ask(d, x) {
  let ok = 'false';
  for (let i = 0; i < 20 && ok !== 'true'; i++) {
    await d.until(() => quiet(d), { max: 900 });
    ok = await lua(d.A, x);
    if (ok !== 'true') await d.step(60);
  }
  return ok;
}

// Slot 1 in both games, with no starter yet
async function save(t, d) {
  const ok = await ask(d, 'coop.cp_save(1)');
  const done = await d.until(async () => { const a = await slot(d.A); return a !== '' && a === (await slot(d.B)); }, { max: 900 });
  const id = await slot(d.A);
  const why = d.A.logs.filter((l) => /cp_|save|checkpoint/i.test(l)).slice(-4).join(' | ');
  const good = ok === 'true' && done >= 0 && (await party(d.A)) === 0 && (await party(d.B)) === 0;
  t.check('both games save slot 1 before the choice (no starter in either party)', good,
    `cp_save ${ok}; ${done} frames; id ${id}; quiet ${await quiet(d)}${good ? '' : `; ${why}`}`);
  return id;
}

async function load(t, d, id) {
  const ok = await ask(d, `coop.cp_load("${id}")`);
  const done = await d.until(async () => (await party(d.A)) === 0 && (await party(d.B)) === 0 && (await quiet(d)), { max: 1800 });
  t.check('slot 1 loaded: both games are back before the choice', ok === 'true' && done >= 0,
    `cp_load ${ok}; ${done} frames; party A ${await party(d.A)} B ${await party(d.B)}; A ${posStr(await pos(d.A))} B ${posStr(await pos(d.B))}`);
  await d.step(90);
}

// ---- Emerald --------------------------------------------------------------------------------------------------------
async function choosing(e) {
  const b = await e.rr(A.gTasks, 16 * 0x28);
  for (let i = 0; i < 16; i++) {
    if (b.readUInt32LE(i * 0x28) === (A.Task_HandleStarterChooseInput | 1) && b[i * 0x28 + 4]) return b.readInt16LE(i * 0x28 + 8);
  }
  return -1;
}
async function press(d, e, key, wait = 60) { await e.keys(key); await d.step(4); await e.keys(0); await d.step(wait); }

// A talks to the bag; A takes `ballA`, then B `ballB` (0 Treecko, 1 Torchic; the cursor starts on 1); both play on until free
async function choose(t, d, ballA, ballB, label) {
  await d.A.press(KEY.A, 4, 4);
  const open = await d.until(async () => (await choosing(d.A)) >= 0 && (await choosing(d.B)) >= 0, { max: 900 });
  t.check(`${label}: the starter choice opens in both games`, open >= 0, `${open} frames`);
  await d.step(30);
  let fine = true;
  for (const [k, e, ball] of [['A', d.A, ballA], ['B', d.B, ballB]]) {
    if (ball === 0) await press(d, e, KEY.LEFT, 90);
    await press(d, e, KEY.A, 90);
    const r = Number(await refusal(e)), c = await choosing(e);
    fine = fine && c < 0 && r !== 2;
    t.check(`${label}: ${k}'s ball ${ball} opens its confirm, not refused`, c < 0 && r !== 2, `selection ${c}, refusal ${r}`);
  }
  if (!fine) return false;
  const used = await playThrough(d, d.A, { max: 1500, also: d.B });
  const want = [TREECKO, TORCHIC];
  const a = await species(d.A), b = await species(d.B);
  t.check(`${label}: each has the starter chosen`, used >= 0 && a === want[ballA] && b === want[ballB],
    `${used} presses; A ${a} (want ${want[ballA]}), B ${b} (want ${want[ballB]})`);
  return used >= 0;
}

async function emerald(t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    for (const e of [d.A, d.B]) {
      for (const f of [FLAG.BAG, FLAG.BIRCH_BATTLE, FLAG.ZIGZAGOON]) await clearFlag(e, f);
      await setVar(e, VAR.ROUTE101, 2);
    }
    await warpVia(d.B, 0, 16, 8, 14, { adv: (n) => d.step(n) });
    await warpVia(d.A, 0, 16, 7, 15, { adv: (n) => d.step(n) });
    await d.step(60);
    await d.A.press(KEY.UP, 2, 10); await d.step(30); // facing the bag, saved like that
    const id = await save(t, d);
    if (!(await choose(t, d, 1, 0, 'first choice'))) return;
    await load(t, d, id);
    await choose(t, d, 0, 1, 'after the load, swapped');
  } finally { await d.close(); }
}

// ---- FireRed --------------------------------------------------------------------------------------------------------
// The host takes ball `ia`, then the guest `ib` once it knows the host's (a shared rival: the host picks first)
async function pick(t, d, ia, ib, label) {
  const from = d.B.logs.length;
  await toBall(d, d.A, ia);
  await toBall(d, d.B, ib, 'above');
  for (const [k, e, i] of [['A', d.A, ia], ['B', d.B, ib]]) {
    if (k === 'B') {
      // the host's give script plays on until the guest has heard of its starter
      const want = LAB.species[ia];
      for (let n = 0; n < 80 && (await species(d.A)) !== want; n++) await press(d, d.A, KEY.A, 20);
      await d.step(90);
    }
    let err = '';
    try { await openBall(d, e, i); } catch (x) { err = x.message; }
    const r = Number(await refusal(e));
    t.check(`${label}: ${k}'s ball ${i} opens its yes/no, not refused`, err === '' && r !== 2,
      `refusal ${r}, confirm ${await confirming(e)}; ${err || (await st(e))}; ${d.B.logs.slice(from).filter((l) => /field pick/.test(l)).join(' | ')}`);
    if (err || r === 2) return false;
    await e.press(KEY.A, 4, 10); await d.step(60);
  }
  const used = await finishPicks(d);
  const a = await species(d.A), b = await species(d.B);
  t.check(`${label}: each has the starter chosen`, used >= 0 && a === LAB.species[ia] && b === LAB.species[ib],
    `${used} frames; A ${a} (want ${LAB.species[ia]}), B ${b} (want ${LAB.species[ib]})`);
  return used >= 0;
}

async function firered(t, states) {
  const d = await atTheLab(t, states);
  try {
    const id = await save(t, d);
    if (!(await pick(t, d, 2, 0, 'first choice'))) return;
    await load(t, d, id);
    await pick(t, d, 0, 2, 'after the load, swapped');
  } finally { await d.close(); }
}

export default async function (t, states) {
  if (PLACE.lab) return firered(t, states);
  return emerald(t, states);
}
