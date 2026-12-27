// SPDX-License-Identifier: GPL-3.0-or-later

// trio-scene-full-bag: one of three has a full bag in a shared scene and takes the other branch of its script, so it waits at a box the
// other two never show (lua/lib/screen.lua, `_parted` per seat). Nobody may wait for ever: each presses once and all three scripts end,
// unlocked, and the three walk.
// Invented setup (it does not exist in the game): the scene is a script written into free RAM and started in the three games at the same
// frame, as a one-time story scene would start; the third player's ITEMS pocket is filled by writing its slots. The script's bytes are
// standard opcodes and its branch is the game's own "is there room in the bag". CFRU's bag (Radical Red, 450 items slots) answers that
// there is room with every slot written, so there the branch is "does this one hold a Potion": the other two are given one.
import { KEY } from '../lib/emu.mjs';
import { A as SYM, pos, bagAt, bagSlots, giveItem } from '../lib/game.mjs';
import { K } from '../lib/addr.mjs';
import { writeScene, startScene, where, SCENE_AT, TEXT_AT } from './screen-sync-shared-scene.mjs';
import { start } from './trio-wild-double-battle.mjs';

export const unlocked = true;
export const title = 'trio: one with a full bag takes another branch of a shared scene: nobody waits for ever and the three end free';

const POTION = 13;
const p32 = (v) => [v & 255, (v >> 8) & 255, (v >> 16) & 255, (v >>> 24) & 255];
const p16 = (v) => [v & 255, (v >> 8) & 255];
// game text: capitals and space
const text = (s) => [...[...s].map((c) => (c === ' ' ? 0 : 0xbb + c.charCodeAt(0) - 65)), 0xff];
const T_ROOM = TEXT_AT, T_FULL = TEXT_AT + 0x40;
// lockall; checkitemspace POTION 1 (0x46; CFRU: checkitem, 0x47); compare VAR_RESULT 0; goto_if EQ full; message; waitmessage; waitbuttonpress; closemessage;
// releaseall; end; full: the same with the other text
const box = (at) => [0x67, ...p32(at), 0x66, 0x6d, 0x68, 0x6b, 0x02];
const HEAD = (full) => [0x69, K.BAG_PTR ? 0x47 : 0x46, ...p16(POTION), ...p16(1), 0x21, ...p16(0x800d), ...p16(0), 0x06, 1, ...p32(full)];
const FULL_AT = SCENE_AT + HEAD(0).length + box(0).length;
const SCRIPT = [...HEAD(FULL_AT), ...box(T_ROOM), ...box(T_FULL)];

const tap = async (d, e, k, after = 20) => { await e.keys(KEY[k]); await d.step(4); await e.keys(0); await d.step(after); };

async function write(e) {
  await writeScene(e); // the addresses are the scene's own; its bytes are replaced
  const put = async (a, bytes) => { for (let i = 0; i < bytes.length; i++) await e.w8(a + i, bytes[i]); };
  await put(T_ROOM, text('THERE IS ROOM')); await put(T_FULL, text('THE BAG IS FULL')); await put(SCENE_AT, SCRIPT);
}
// every slot of the ITEMS pocket holds something else than a Potion
async function fill(e) {
  const base = await bagAt(e, 'items');
  for (let i = 0; i < bagSlots('items'); i++) { await e.w16(base + i * 4, POTION + 1 + (i % 12)); await e.w16(base + i * 4 + 2, 1); }
}
async function walks(d, e) {
  const p0 = await pos(e);
  for (const dir of ['DOWN', 'LEFT', 'RIGHT', 'UP']) {
    const p = await d.walk(e, dir, 1);
    if (p.x !== p0.x || p.y !== p0.y) return true;
  }
  return false;
}

export default async function (t, states) {
  const d = await start(states.littleroot);
  const places = async () => (await Promise.all(d.all.map(where))).join('/');
  try {
    await d.A.lua('coop.client:set_rule("dialogue", "both")'); await d.step(60);
    for (const e of d.all) await write(e);
    if (K.BAG_PTR) for (const e of [d.A, d.B]) await giveItem(e, POTION);
    else await fill(d.C);
    await Promise.all(d.all.map((e) => startScene(e)));
    await d.step(30);
    const waiting = await d.until(async () => (await places()) === 'button/button/button', { max: 600 });
    const texts = await Promise.all(d.all.map(async (e) => (await e.r32(SYM.sGlobalScriptContext + 8)) >= FULL_AT));
    t.check('the three wait at a box and only the third is in the branch of a full bag (precondition)', waiting >= 0 && texts.join() === 'false,false,true',
      `${await places()}, full branch ${texts}`);
    for (const e of d.all) await tap(d, e, 'A');
    const end = await d.until(async () => (await places()) === 'end/end/end', { max: 900 });
    await d.step(30);
    const locks = await Promise.all(d.all.map((e) => e.r8(SYM.sLockFieldControls)));
    t.check('each presses once and the three scripts end with the controls free', end >= 0 && locks.every((x) => !x), `${await places()} after ${end} frames, locks ${locks}`);
    const w = [];
    if (end >= 0) for (const e of d.all) w.push(await walks(d, e));
    t.check('the three walk after it', w.length === 3 && w.every(Boolean), w.join('/') || 'not tried');
  } finally { await d.close(); }
}
