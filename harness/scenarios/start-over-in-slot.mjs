// SPDX-License-Identifier: GPL-3.0-or-later

// start-over-in-slot: "start over in slot 1" on the offered hacks. The pair plays, saves
// together (joint save 1 from B's start menu) and has a joint checkpoint. Both apps close and open again at the title screen with
// the same .sav and checkpoint folders, and join the room before picking (the host holds the newest checkpoint: lib/coop.lua
// _cp_on_hello cp_hold). Then:
//   (a) both pick NEW GAME: no old checkpoint loads (cp_fresh), both are in the new game's intro, nobody is sent back.
//   (b) and (c), NEW GAME against CONTINUE on the same frame, moved to new-game-continue-same-frame (NIGHT-avisos): the host's pick now wins in both games.
//   (d) both deleted the game of slot 1 first (the portal's "Delete game": the .sav and the checkpoint folder, rom_library.gd
//       delete_slot_game): the title offers only NEW GAME, nothing is held or loaded, both are in the new game's intro.
// "In a new game" = its intro's speech (FireRed, Radical Red) or NEW GAME picked (a game's new game opens in the overworld). Pass per
// case as above. A new game's intro is not played to the end here (frlg-intro-lockstep covers it).
import { rmSync } from 'node:fs';
import { join } from 'node:path';
import { Emu, KEY, LUA_MAIN } from '../lib/emu.mjs';
import { checkpointsOn } from '../lib/duo.mjs';
import { cb2, inOverworld } from '../lib/game.mjs';
import { titleCb2 } from '../lib/addr.mjs';
import { msgRe } from '../lib/msg.mjs';
import { synced, joint, lua, saveFromMenu, free } from './joint-save.mjs';
import { pairOn, reopen, newest, count } from './old-checkpoint-loads.mjs';

export const title = 'start over in slot 1 on the offered hacks: both NEW GAME, NEW GAME against CONTINUE, and after "Delete game": no old checkpoint loads, nobody stuck, no D21';

export function skip() { return undefined; }

export const press = async (d, es, k, hold = 4, after = 30) => {
  for (const e of es) await e.keys(KEY[k]);
  await d.step(hold);
  for (const e of es) await e.keys(0);
  await d.step(after);
};
const stage = async (e) => Number(await e.lua('return coop.client.screen.stage or 0'));
export const where = (e) => e.lua('return tostring(coop.client.screen.where)');
export const speechish = (w) => w === 'speech' || /^named/.test(w);
const started = (w) => speechish(w) || w === 'game'; // with no save at all, whatever started is a new game (a CFRU game shows no menu then)
// In a new game: its intro's speech (FireRed, Radical Red), or NEW GAME picked on this game's main menu (lib/screen.lua `chose`, kept
// into the game: a game's new game opens in the overworld)
export const fresh = async (e) => speechish(await where(e)) || (await lua(e, 'coop.client.screen.chose')) === 'new';
const LOADS = /checkpoint: both games load|loads checkpoint/;
const BUSY = 'coop.client.cp_out ~= nil or coop.client.cp_load_out ~= nil or coop.client.cp_expect ~= nil or coop.client.cp_load_now ~= nil';

// The old game of the pair: joint save 1 from B's menu and a joint checkpoint both games have
async function oldGame(t, states, tag) {
  const d = await pairOn(states);
  await d.connect();
  await d.until(() => synced(d), { max: 600 });
  const saved = await saveFromMenu(d, d.B);
  const cp = await d.until(async () => (await newest(d.A)) !== '' && (await newest(d.A)) === (await newest(d.B)), { max: 2400 });
  const id = await newest(d.A);
  t.check(`${tag} the old game: joint save 1 in both and a joint checkpoint both have`,
    saved.frames >= 0 && (await joint(d.A)) === 1 && (await joint(d.B)) === 1 && cp >= 0 && id !== '',
    `save ${saved.frames} frames, joint A ${await joint(d.A)} B ${await joint(d.B)}; checkpoint ${id || '-'} after ${cp}`);
  return { d, id };
}

const wiped = (wipe) => (wipe === true ? ['A', 'B'] : wipe || []);

// Both apps close and open again at the title (the same files, or none for a player in `wipe`: "Delete game"), then join the room there
async function bothAtTitle(d, wipe) {
  for (const w of ['A', 'B']) {
    if (!wiped(wipe).includes(w)) { await reopen(d, w); continue; }
    // the portal's "Delete game" while the app is closed: the slot's .sav and its checkpoint folder (rom_library.gd delete_slot_game)
    const old = d[w];
    d.net.cut(old);
    await old.close();
    rmSync(old.sav, { force: true });
    rmSync(join(old.dir, 'cp'), { recursive: true, force: true });
    const e = await Emu.start({ name: old.name, scripts: [LUA_MAIN], sav: old.sav });
    d[w] = e;
    d.ports.set(e, await d.net.portFor(e));
    if (w === 'B') d.port = d.ports.get(e);
    await checkpointsOn(e, { keep: true, saved: false }); // the portal: no save in that slot now
    await e.lua('local ok, p = pcall(require, "lib.partner"); if ok then p.APART = false end; return "ok"');
    await e.lua('if coop.client.set_rule then coop.client:set_rule("dialogue", "either") end; return "ok"');
  }
  const atTitle = await d.until(async () => (await cb2(d.A)) === titleCb2 && (await cb2(d.B)) === titleCb2, { max: 6000 });
  await d.step(120);
  const from = { A: d.A.logs.length, B: d.B.logs.length };
  await d.connect();
  await d.step(60);
  return { atTitle, from };
}

// Each player's choice on the main menu: 'new' or 'continue' (a game with no save has NEW GAME first). Both on the same frame.
// The menu's cursor is read from its input task (lib/screen.lua menu_seen: the menu type and the item); DOWN is pressed until
// the item is NEW GAME, so a press the menu missed (its window still opening) is not taken for a pick.
const item = async (e) => Number(await e.lua('local m = coop.client.screen.menu_seen; return m and m[2] or -1'));
async function pick(d, a, b, saved) { // saved = { A, B }: which games still have their save
  // the title: a first A skips its animation, the next leaves it (the same frame for both while both wait there)
  for (let i = 0; i < 6; i++) {
    const st = [await stage(d.A), await stage(d.B)];
    if (st[0] !== 2 && st[0] !== 3 && st[1] !== 2 && st[1] !== 3) break;
    await press(d, [d.A, d.B].filter((e, j) => st[j] === 2 || st[j] === 3), 'A', 4, 60);
  }
  const ready = async (e) => (await item(e)) === 0 || speechish(await where(e)); // FireRed with no save skips the menu
  await d.until(async () => (await ready(d.A)) && (await ready(d.B)), { max: 900 });
  await d.step(30);
  const want = { A: saved.A && a === 'new' ? 1 : 0, B: saved.B && b === 'new' ? 1 : 0 }; // a game with no save: NEW GAME is item 0
  for (let i = 0; i < 6; i++) {
    const down = [];
    for (const w of ['A', 'B']) if ((await item(d[w])) < want[w]) down.push(d[w]);
    if (!down.length) break;
    await press(d, down, 'DOWN', 6, 30);
  }
  const at = `items A ${await item(d.A)} B ${await item(d.B)}`;
  await press(d, [d.A, d.B].filter((e, i) => (i === 0 ? a : b) !== null), 'A', 4, 30); // a null pick: that player presses nothing (the partner follows)
  await d.step(90);
  return `picked (${at}): A ${await lua(d.A, 'coop.client.screen.picked')} ${await where(d.A)}, B ${await lua(d.B, 'coop.client.screen.picked')} ${await where(d.B)}`;
}

async function settle(d, from, frames = 2400) {
  const differ = msgRe('note.cp_differ'), back = msgRe('note.cp_peer_back');
  for (let f = 0; f < frames; f += 60) {
    for (const e of [d.A, d.B]) { // A on the title and menus, and on a text in the game; never in the new game's speech
      const w = await where(e);
      if (w === 'pre' || (w === 'game' && !(await free(e)))) await e.keys(KEY.A);
    }
    await d.step(4);
    await d.A.keys(0); await d.B.keys(0);
    await d.step(56);
  }
  const wA = await where(d.A), wB = await where(d.B);
  return {
    wA, wB, owA: await inOverworld(d.A), owB: await inOverworld(d.B), newA: await fresh(d.A), newB: await fresh(d.B),
    loads: count(d.A, LOADS, from.A) + count(d.B, LOADS, from.B),
    differ: count(d.A, differ, from.A) + count(d.B, differ, from.B),
    differMax: Math.max(count(d.A, differ, from.A), count(d.B, differ, from.B)),
    back: count(d.A, back, from.A) + count(d.B, back, from.B),
    busy: (await lua(d.A, BUSY)) === 'true' || (await lua(d.B, BUSY)) === 'true',
    fresh: d.A.hasLog(/checkpoint: a new game, the saves of/, from.A),
    crashed: !!d.A.crashed || !!d.B.crashed,
  };
}
export const show = (s) => `A ${s.wA}${s.owA ? ' (overworld)' : ''}${s.newA ? ' new' : ''}, B ${s.wB}${s.owB ? ' (overworld)' : ''}${s.newB ? ' new' : ''}; loads ${s.loads}, D21 ${s.differ}, sent back ${s.back}, waiting ${s.busy}, fresh ${s.fresh}, crashed ${s.crashed}; ${s.picked}`;

export async function both(t, states, tag, a, b, { wipe = false } = {}) {
  const { d, id } = await oldGame(t, states, tag);
  try {
    const { atTitle, from } = await bothAtTitle(d, wipe);
    const held = await lua(d.A, 'coop.client.cp_hold and coop.client.cp_hold.id');
    const picked = await pick(d, a, b, { A: !wiped(wipe).includes('A'), B: !wiped(wipe).includes('B') });
    const s = await settle(d, from);
    s.picked = picked;
    return { d, id, atTitle, held, s };
  } catch (err) { await d.close(); throw err; }
}

export default async function (t, states) {
  // (a) both NEW GAME
  {
    const r = await both(t, states, '(a)', 'new', 'new');
    try {
      t.check('(a) both at the title, joined: the host holds the old checkpoint until they pick', r.atTitle >= 0 && r.held === r.id, `title ${r.atTitle}; held ${r.held} (old ${r.id})`);
      t.check('(a) both pick NEW GAME: no old checkpoint loads, both in the new game\'s intro, nobody sent back, no D21',
        r.s.fresh && r.s.loads === 0 && r.s.newA && r.s.newB && r.s.differ === 0 && r.s.back === 0 && !r.s.busy && !r.s.crashed, show(r.s));
    } finally { await r.d.close(); }
  }
  // (b) and (c): NEW GAME against CONTINUE on the same frame is new-game-continue-same-frame's (the host's pick wins in both games; it was a split before).
  // (d) both deleted the game of slot 1 (Delete game): a clean new game
  {
    const r = await both(t, states, '(d)', 'new', 'new', { wipe: true });
    try {
      t.check('(d) after "Delete game" in both: nothing held, no checkpoint loads, both in the new game\'s intro, no D21',
        r.atTitle >= 0 && r.held === 'nil' && r.s.loads === 0 && started(r.s.wA) && started(r.s.wB) && r.s.differ === 0 && !r.s.busy && !r.s.crashed,
        `title ${r.atTitle}; held ${r.held}; ${show(r.s)}`);
    } finally { await r.d.close(); }
  }
}
