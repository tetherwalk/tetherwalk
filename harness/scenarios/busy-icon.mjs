// SPDX-License-Identifier: GPL-3.0-or-later

import { Duo, NET_SLACK } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { inOverworld, pos, posStr } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { trioStart, install } from './leash-radius-stop.mjs';

export const title = 'OV3b: a busy icon over the ghost of a partner in a menu or reading a sign; follows the ghost, goes with it; a trio';

// every icon of ours in this game: the mark in data[7], the object it follows in data[0]; the ghost's sprite beside it
const ICONS = `local A = require("data.symbols").addr; local m = coop.client.env.mem
  local out = {}
  for i = 1, 63 do
    local at = A.gSprites + i * 0x44
    if m.read8(at + 0x3E) & 1 == 1 and m.read16(at + 0x3C) == 0x4B5A then
      local obj = m.read16(at + 0x2E)
      local g = A.gObjectEvents + obj * 0x24
      local gs = A.gSprites + m.read8(g + 4) * 0x44
      local s16 = function(a) local v = m.read16(a); return v >= 0x8000 and v - 0x10000 or v end
      out[#out + 1] = string.format("%d:%d:%d:%d:%d:%d:%d", obj, s16(at + 0x20), s16(at + 0x22), s16(gs + 0x20), s16(gs + 0x22),
        s16(at + 0x24) - s16(gs + 0x24), s16(at + 0x26) - s16(gs + 0x26))
    end
  end
  return table.concat(out, ",")`;
// the `invisible` bit (4) of our first icon
const HIDDEN = `local A = require("data.symbols").addr; local m = coop.client.env.mem
  for i = 1, 63 do
    local at = A.gSprites + i * 0x44
    if m.read8(at + 0x3E) & 1 == 1 and m.read16(at + 0x3C) == 0x4B5A then return m.read8(at + 0x3E) & 4 end
  end
  return -1`;
const icons = async (e) => {
  const s = await e.lua(ICONS);
  return String(s || '').split(',').filter(Boolean).map((r) => {
    const [obj, x, y, gx, gy, dx2, dy2] = r.split(':').map(Number);
    return { obj, x, y, gx, gy, over: x === gx && y === gy - 16 && dx2 === 0 && dy2 === 0 };
  });
};
const fmt = (l) => (l.length ? l.map((i) => `obj ${i.obj} at (${i.x},${i.y}) ghost (${i.gx},${i.gy})${i.over ? '' : ' OFF'}`).join('; ') : 'none');
const supported = (e) => e.lua('return tostring(require("data.symbols").addr.FldEff_QuestionMarkIcon ~= nil)').then((s) => s === 'true');
const ghostCount = (e) => e.lua(`local n = 0; local m = coop.client.env.mem; local A = require("data.symbols").addr
  for i = 0, 15 do local a = A.gObjectEvents + i * 0x24; if m.read8(a) & 1 == 1 and (m.read8(a + 8) == 0xF1 or m.read8(a + 8) == 0xF2) then n = n + 1 end end
  return tostring(n)`).then(Number);
const tap = async (d, e, key, hold = 4, after = 16) => { await e.keys(KEY[key]); await d.step(hold); await e.keys(0); await d.step(after); };

// frames until `want(await icons(e))` holds, at most max; -1 when never
const within = (d, e, want, max = 240 + NET_SLACK * 4) => d.until(async () => want(await icons(e)), { max });
async function closeMenu(d, e) {
  for (let i = 0; i < 6 && !(await inOverworld(e) && (await e.lua('return tostring(coop.client.ov and coop.client.ov.cur)')) === 'nil'); i++) await tap(d, e, 'B', 4, 40);
}

export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await d.step(60 + NET_SLACK);
    if (!(await supported(d.A))) {
      // no symbol: the fallback. Nothing is drawn and nothing breaks.
      await tap(d, d.B, 'START', 4, 4); await d.step(120);
      t.check('(fallback) this ROM names no question-mark effect: no icon, and the game still runs', (await icons(d.A)).length === 0 && await inOverworld(d.A), fmt(await icons(d.A)));
      t.note('FldEff_QuestionMarkIcon is not in this ROM\'s data: the busy icon is off here by design');
      return;
    }
    t.check('(1) both free: no icon in either game', (await icons(d.A)).length === 0 && (await icons(d.B)).length === 0, `A ${fmt(await icons(d.A))}; B ${fmt(await icons(d.B))}`);

    // (2) the Start menu
    await d.B.keys(KEY.START); await d.step(4); await d.B.keys(0);
    let r = await within(d, d.A, (l) => l.length === 1 && l[0].over);
    t.check('(2) B opens the Start menu: one icon in A over B\'s ghost, none in B', r >= 0 && (await icons(d.B)).length === 0, `${r} frames; A ${fmt(await icons(d.A))}; B ${fmt(await icons(d.B))}`);
    t.note(`icon up ${r} frames after the key (the sender's hysteresis included)`);
    await d.step(60);
    t.check('(2) it stays one icon while B is busy', (await icons(d.A)).length === 1, fmt(await icons(d.A)));
    const seen = new Set();
    for (let i = 0; i < 8; i++) { await d.step(12); seen.add(String(await d.A.lua(HIDDEN))); }
    t.check('(2) a menu\'s icon blinks: hidden on some frames, shown on others', seen.has('0') && seen.has('4'), [...seen].join('/'));
    await closeMenu(d, d.B);
    r = await within(d, d.A, (l) => l.length === 0);
    t.check('(2) the menu closed: the icon is gone', r >= 0, `${r} frames; A ${fmt(await icons(d.A))}`);

    // (3) the camera moves under a busy partner
    await d.B.keys(KEY.START); await d.step(4); await d.B.keys(0);
    r = await within(d, d.A, (l) => l.length === 1 && l[0].over);
    let bad = 0, samples = 0;
    const p0 = await pos(d.A); // sprite x, y are not screen coordinates (the game adds gSpriteCoordOffsetX/Y), so A's own walk is the proof the view scrolled
    for (const dir of ['RIGHT', 'LEFT', 'DOWN', 'UP']) { // the first way A can walk
      await d.A.keys(KEY[dir]);
      for (let i = 0; i < 40; i++) {
        await d.step(1);
        const l = await icons(d.A);
        if (l.length === 1) { samples++; if (!l[0].over) bad++; } else bad++;
      }
      await d.A.keys(0); await d.step(20);
      const p1 = await pos(d.A); if (p1.x !== p0.x || p1.y !== p0.y) break;
    }
    const l3 = await icons(d.A), p3 = await pos(d.A);
    t.check('(3) A walks and the screen scrolls: the icon stays over the ghost', r >= 0 && (p3.x !== p0.x || p3.y !== p0.y) && samples > 0 && bad === 0 && l3.length === 1 && l3[0].over, `up ${r}; A ${posStr(p0)} -> ${posStr(p3)}; ${bad} of ${samples} frames off; A ${fmt(l3)}`);
    t.note(`(3) ${bad} of the sampled frames had no icon over the ghost's exact spot`);
    await closeMenu(d, d.B);
    await within(d, d.A, (l) => l.length === 0);

    // (4) a sign
    if (PLACE.sign.at) await teleport(d, d.B, ...PLACE.sign.at);
    else for (const [dir, n] of PLACE.sign.walk) await d.walk(d.B, dir, n);
    await d.step(60 + NET_SLACK);
    t.check('(4) before the sign: no icon', (await icons(d.A)).length === 0, fmt(await icons(d.A)));
    await tap(d, d.B, PLACE.sign.face);
    await tap(d, d.B, 'A', 4, 4);
    r = await within(d, d.A, (l) => l.length === 1);
    const onSign = await icons(d.A);
    t.check('(4) B reads a sign: the icon is on in A', r >= 0, `${r} frames; A ${fmt(onSign)}`);
    for (let i = 0; i < 40 && !(await inOverworld(d.B) && (await d.B.lua('return tostring(coop.client.ov and coop.client.ov.cur)')) === 'nil'); i++) await tap(d, d.B, 'A', 4, 14);
    r = await within(d, d.A, (l) => l.length === 0);
    t.check('(4) the sign is read: the icon is gone', r >= 0, `${r} frames; A ${fmt(await icons(d.A))}`);

    // (5) hidden and shown again
    await d.B.keys(KEY.START); await d.step(4); await d.B.keys(0);
    r = await within(d, d.A, (l) => l.length === 1);
    await d.A.lua('coop.shown(false); return "ok"');
    r = await d.until(async () => (await ghostCount(d.A)) === 0 && (await icons(d.A)).length === 0, { max: 120 });
    t.check('(5) A\'s game hidden: no ghost and no icon', r >= 0, `ghosts ${await ghostCount(d.A)}; A ${fmt(await icons(d.A))}`);
    await d.step(60);
    t.check('(5) and it stays so', (await ghostCount(d.A)) === 0 && (await icons(d.A)).length === 0, `ghosts ${await ghostCount(d.A)}; A ${fmt(await icons(d.A))}`);
    await d.A.lua('coop.shown(true); return "ok"');
    r = await within(d, d.A, (l) => l.length === 1 && l[0].over, 400 + NET_SLACK * 4);
    t.check('(5) shown again: the ghost is back with its icon', r >= 0 && (await ghostCount(d.A)) === 1, `${r} frames; ghosts ${await ghostCount(d.A)}; A ${fmt(await icons(d.A))}`);
    await closeMenu(d, d.B);
  } finally { await d.close(); }

  // (6) a trio
  const q = await trioStart(states.littleroot);
  try {
    await q.connectRoom();
    await install(...q.all);
    await q.step(60 + NET_SLACK);
    t.check('(6) trio, all free: no icon in A', (await icons(q.A)).length === 0, fmt(await icons(q.A)));
    await q.B.keys(KEY.START); await q.step(4); await q.B.keys(0);
    let r = await within(q, q.A, (l) => l.length === 1 && l[0].over, 400 + NET_SLACK * 4);
    const first = await icons(q.A);
    t.check('(6) B opens the Start menu: one icon in A, over a ghost', r >= 0, `${r} frames; A ${fmt(first)}`);
    await q.C.keys(KEY.START); await q.step(4); await q.C.keys(0);
    r = await within(q, q.A, (l) => l.length === 2 && l.every((i) => i.over) && l[0].obj !== l[1].obj, 400 + NET_SLACK * 4);
    t.check('(6) C opens it too: two icons in A, each over its own ghost', r >= 0, `${r} frames; A ${fmt(await icons(q.A))}`);
    await closeMenu(q, q.B);
    r = await within(q, q.A, (l) => l.length === 1 && l[0].obj !== first[0]?.obj, 400 + NET_SLACK * 4);
    t.check('(6) B closes it: C\'s icon stays, B\'s goes', r >= 0, `${r} frames; A ${fmt(await icons(q.A))}`);
    await closeMenu(q, q.C);
    r = await within(q, q.A, (l) => l.length === 0, 400 + NET_SLACK * 4);
    t.check('(6) C closes it: none left', r >= 0, `${r} frames; A ${fmt(await icons(q.A))}`);
  } finally { await q.close(); }
}
