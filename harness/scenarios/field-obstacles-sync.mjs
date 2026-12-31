// SPDX-License-Identifier: GPL-3.0-or-later

// field-obstacles-sync: field obstacles. A cut tree, a smashed rock and a pushed boulder in
// A do the same in B's copy ("fq", the ring STEP with the cut, smash or slow-walk action, CMD_REMOVE_OBJ after the cut or smash).
// The bench has no tree, rock or boulder within reach of a fresh start, so the game's own held movement is staged: A's object is put on
// the obstacle action (what the field effect or the push task gives it); the mod reads the action, not the object's graphics.
//   - cut / smash: B's copy of the object is gone, stays gone, and no script is left stuck in B;
//   - push: B's copy walks to the tile A's boulder ended on, and the other objects stay;
//   - on a game's own Strength boulder, B reading it (its script) while A pushes it twice: B's copy stays until B is done, then
//     goes to the last tile; pushed onto the tile B stands on, it waits until B has left it;
//   - cut with B in a menu that leaves the overworld (START, the save slot screen excluded) and A then gone to another map: B's copy
//     is removed once B closes the menu.
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { A, pos, posStr, inOverworld, warpVia } from '../lib/game.mjs';
import { REC } from '../lib/addr.mjs';
import { objects } from './npc-sync-walkers.mjs';
import { KEY } from '../lib/emu.mjs';

export const title = 'field obstacles: a cut tree, a smashed rock and a pushed boulder of A happen in B too';

const luaNum = (e, s) => e.lua(`return tostring(${s})`).then(Number);
const free = async (e) => (await inOverworld(e)) && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
const objAddr = async (e, lid) => {
  const b = await e.rr(A.gObjectEvents, 16 * 0x24);
  for (let i = 0; i < 16; i++) if ((b[i * 0x24] & 1) && b[i * 0x24 + 8] === lid) return A.gObjectEvents + i * 0x24;
  return 0;
};
// puts A's object on the held action for a few frames (the game would clear it on its own after the action)
async function stage(d, lid, act, dx = 0, dy = 0) {
  for (let i = 0; i < 6; i++) {
    const a = await objAddr(d.A, lid);
    if (a) {
      if (i === 0 && (dx || dy)) { await d.A.w16(a + 0x10, (await d.A.r16(a + 0x10)) + dx); await d.A.w16(a + 0x12, (await d.A.r16(a + 0x12)) + dy); }
      await d.A.w8(a + 0x1C, act);
    }
    await d.step(1);
  }
}

// A Strength boulder of the game: Victory Road 1F (FireRed), the Fiery Path (Emerald)
const BOULDERS = { bpre: { group: 1, map: 39, lid: 5, x: 7, y: 18 }, bpee: { group: 24, map: 14, lid: 4, x: 8, y: 11 } };

// B reads the boulder while A pushes it (staged on A's object, as above), for longer than the mod waits for a cut or a smash
async function busyPush(t, st, push) {
  const at = BOULDERS[REC.id];
  if (!at) { t.note(`busy push: no boulder written down for ${REC.id}`); return; }
  const d = await Duo.start({ stateA: st, stateB: st });
  try {
    await d.connect(); await d.step(120);
    const rom = async (e) => (await objects(e))[at.lid];
    const where = async (e) => { const o = await rom(e); return o ? `${o.x},${o.y}` : 'none'; };
    const { x, y } = at;
    await warpVia(d.A, at.group, at.map, x, y + 3, { adv: (k) => d.step(k) });
    await warpVia(d.B, at.group, at.map, x, y + 1, { adv: (k) => d.step(k) });
    await d.step(180);
    await d.B.keys(KEY.UP); await d.step(4); await d.B.keys(0); await d.step(16);
    await d.B.press(KEY.A, 4, 4); await d.step(60);
    const home = await rom(d.A);
    if (!home || home.x !== x || home.y !== y) { t.check('busy push: the boulder is there', false, `object ${at.lid} at ${JSON.stringify(home)}; A at ${posStr(await pos(d.A))}`); return; }
    const reading = !(await free(d.B));
    const move = async (tx, ty) => { // a push ending on (tx, ty)
      const now = await rom(d.A), a = await objAddr(d.A, at.lid);
      await d.A.w8(a + 0x1C, 0xff); await d.step(4);
      await stage(d, at.lid, push, tx - now.x, ty - now.y);
      await d.step(30);
    };
    await move(x + 1, y); await move(x + 2, y);
    await d.step(400);
    t.check('busy push: B\'s copy stays while B reads it', reading && !(await free(d.B)) && (await where(d.B)) === `${x},${y}`, `reading ${reading}, B's at ${await where(d.B)}`);
    for (let i = 0; i < 6 && !(await free(d.B)); i++) await d.B.press(KEY.B, 4, 30);
    const n = await d.until(async () => (await where(d.B)) === `${x + 2},${y}`, { max: 300 });
    t.check('busy push: once B is done its copy is on the last tile pushed', n >= 0, `B's at ${await where(d.B)}, wanted ${x + 2},${y}`);
    await move(x, y + 1); // onto the tile B stands on
    await d.step(400);
    t.check('busy push: never onto the tile a player stands on', (await where(d.B)) === `${x + 2},${y}`, `B at ${posStr(await pos(d.B))}, its copy at ${await where(d.B)}`);
    for (const dir of ['UP', 'DOWN', 'LEFT', 'RIGHT']) {
      await d.walk(d.B, dir, 1); await d.step(30);
      const p = await pos(d.B);
      if (p.x !== x || p.y !== y + 1) break;
    }
    const m = await d.until(async () => (await where(d.B)) === `${x},${y + 1}`, { max: 600 });
    t.check('busy push: it gets there once B has left', m >= 0, `B at ${posStr(await pos(d.B))}, its copy at ${await where(d.B)}`);
  } finally { await d.close(); }
}

// B stays on a screen outside the overworld (the START menu's first entries open one) while A cuts and walks off the map
async function menuCut(t, st, cut) {
  const d = await Duo.start({ stateA: st, stateB: st });
  try {
    await d.connect(); await d.step(240);
    const liveB = await objects(d.B), lid = Object.keys(await objects(d.A)).map(Number).find((l) => liveB[l]);
    if (lid === undefined) { t.note('menu cut: no object on the map'); return; }
    await d.B.press(KEY.START, 4, 30);
    for (let i = 0; i < 4 && (await inOverworld(d.B)); i++) { await d.B.press(KEY.A, 4, 90); if (await inOverworld(d.B)) await d.B.press(KEY.DOWN, 4, 8); }
    const out = !(await inOverworld(d.B));
    await stage(d, lid, cut);
    await d.step(60);
    await warpVia(d.A, BOULDERS[REC.id].group, BOULDERS[REC.id].map, BOULDERS[REC.id].x, BOULDERS[REC.id].y + 3, { adv: (k) => d.step(k) });
    await d.step(600);
    for (let i = 0; i < 12 && !(await free(d.B)); i++) await d.B.press(KEY.B, 4, 60);
    const n = await d.until(async () => !(await objects(d.B))[lid], { max: 600 });
    t.check('menu cut: removed in B once B is back, though A has left the map', out && n >= 0, `B was out of the overworld: ${out}; ${n >= 0 ? `${n} frames` : 'B\'s copy stays'}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  const st = ['littleroot', 'route102', 'viridian'].find((s) => states[s]);
  const acts = JSON.parse(await (async () => { const d0 = await Duo.start({ stateA: states[st], stateB: states[st] }); try { return await d0.A.lua('local a = require("data.npc").actions; if not a then return "null" end return string.format(\'{"cut":%d,"smash":%d,"push":%d}\', a.cut_tree, a.smash_rock, a.push_down)'); } finally { await d0.close(); } })());
  if (!acts) { t.check('the game\'s data carries the obstacle actions', false, 'data.npc.actions is missing'); return; }
  await busyPush(t, states[st], acts.push);
  if (BOULDERS[REC.id]) await menuCut(t, states[st], acts.cut);
  for (const kind of ['cut', 'smash', 'push']) {
    const d = await Duo.start({ stateA: states[st], stateB: states[st] });
    try {
      await d.connect(); await d.step(240);
      const liveA = await objects(d.A), liveB = await objects(d.B);
      const lids = Object.keys(liveA).map(Number).filter((l) => liveB[l]);
      if (!lids.length) { t.note(`${kind}: no object on the map (${st})`); continue; }
      const lid = lids[0], others = lids.slice(1);
      if (kind === 'push') {
        // a push is staged on the object's free tile below it only if nothing is there: B must be able to walk the same way
        const before = liveB[lid];
        await stage(d, lid, acts.push, 0, 1);
        const n = await d.until(async () => { const o = (await objects(d.B))[lid]; return o && o.y === before.y + 1 && o.x === before.x; }, { max: 240 });
        t.check('push: B\'s copy ends on the tile A\'s boulder ended on', n >= 0, n >= 0 ? `${n} frames` : `B at ${JSON.stringify((await objects(d.B))[lid])}, wanted (${before.x},${before.y + 1})`);
      } else {
        await stage(d, lid, kind === 'cut' ? acts.cut : acts.smash);
        const n = await d.until(async () => !(await objects(d.B))[lid], { max: 400 });
        t.check(`${kind}: B's copy is removed`, n >= 0, n >= 0 ? `${n} frames` : 'B\'s copy stays');
        await d.step(120);
        t.check(`${kind}: it stays gone`, !(await objects(d.B))[lid]);
      }
      await d.step(60);
      const fo = (e, k) => luaNum(e, `coop.client.npcs.stats.${k} or 0`);
      t.check(`${kind}: A reported it ("fq") and B replayed it`, (await fo(d.A, 'fo_out')) >= 1 && (await fo(d.B, 'fo_in')) >= 1 && (await fo(d.B, 'fo_run')) >= 1,
        `A fo_out ${await fo(d.A, 'fo_out')}, B fo_in ${await fo(d.B, 'fo_in')}, fo_run ${await fo(d.B, 'fo_run')}`);
      t.check(`${kind}: no script is left stuck in B and its controls are free`, await free(d.B));
      const after = await objects(d.B);
      t.check(`${kind}: B's other objects stay`, others.every((l) => after[l]), `${others.length} others`);
    } finally { await d.close(); }
  }
}
