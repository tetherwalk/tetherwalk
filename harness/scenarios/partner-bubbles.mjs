// SPDX-License-Identifier: GPL-3.0-or-later

// partner-bubbles: what the partner is busy with, shown over their avatar, and the reply to a press of A.
// A (the host) and B (the guest) together. The icons are the game's own emote effects kept by the stub (patches/coop.c CMD_ICON: arg 1 the question
// mark for a menu or a script, arg 2 the exclamation mark for a battle); the kind travels as `bz` (lib/bubble.lua).
//   (1) both free: no icon in either game
//   (2) the guest opens the Start menu: a question mark over its ghost in A (kind "busy"); the host's menu shows one in B too (every seat sends it)
//   (3) A presses A on the busy partner: the reply "Player 2 is in a menu." (the string table), no menu and no request
//   (4) a sign: the kind is "talk", the icon the same question mark
//   (5) both in the same shared dialogue: no icon (invented setup: the scene state of both games is set by hand, see below)
//   (6) a solo battle of B (a wild one on the route): the exclamation mark, a different icon, and it goes when the battle ends
// Invented setup (it does not exist in the game): (5) sets `coop.client.scene = { state = "shared" }` in both games, the state a story scene holds,
// and stops `_scene_watch` (it would end the scene at once: no script runs behind it) until the check is done.
// A ROM whose data name no FldEff_QuestionMarkIcon has no icon: the scenario then only notes it.
import { Duo, NET_SLACK } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { inOverworld, pos, goTo, walkIntoBattle, runFromBattle, warpVia, givePokemon } from '../lib/game.mjs';
import { route101Done } from './wild-pair-battle.mjs';
import { PLACE } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = 'Partner bubbles: a question mark over a busy partner, an exclamation mark for a battle, none in a shared dialogue, and the reply to A';

// every icon of ours in this game: object it follows, its kind (data[1]: 1 question mark, 2 exclamation mark), and whether it sits 16 above the ghost
const ICONS = `local A = require("data.symbols").addr; local m = coop.client.env.mem
  local out = {}
  for i = 1, 63 do
    local at = A.gSprites + i * 0x44
    if m.read8(at + 0x3E) & 1 == 1 and m.read16(at + 0x3C) == 0x4B5A then
      local obj = m.read16(at + 0x2E)
      local g = A.gObjectEvents + obj * 0x24
      local gs = A.gSprites + m.read8(g + 4) * 0x44
      local s16 = function(a) local v = m.read16(a); return v >= 0x8000 and v - 0x10000 or v end
      out[#out + 1] = string.format("%d:%d:%d:%d:%d", obj, m.read16(at + 0x30), s16(at + 0x20) == s16(gs + 0x20) and s16(at + 0x22) == s16(gs + 0x22) - 16 and 1 or 0, m.read8(at + 0x2A), m.read16(at + 4) & 0x3FF)
    end
  end
  return table.concat(out, ",")`;
const icons = async (e) => String((await e.lua(ICONS)) || '').split(',').filter(Boolean).map((r) => {
  const [obj, kind, over, anim, tile] = r.split(':').map(Number);
  return { obj, kind, over: over === 1, anim, tile };
});
const fmt = (l) => (l.length ? l.map((i) => `obj ${i.obj} kind ${i.kind}${i.over ? '' : ' OFF'} anim ${i.anim} tile ${i.tile}`).join('; ') : 'none');
const supported = (e) => e.lua('return tostring(require("data.symbols").addr.FldEff_QuestionMarkIcon ~= nil)').then((s) => s === 'true');
const tap = async (d, e, key, hold = 4, after = 16) => { await e.keys(KEY[key]); await d.step(hold); await e.keys(0); await d.step(after); };
const within = (d, e, want, max = 240 + NET_SLACK * 4) => d.until(async () => want(await icons(e)), { max });
const bz = (e) => e.lua('local t = {}; for s, k in pairs(coop.client.bz_peer or {}) do t[#t + 1] = s .. "=" .. k end; return table.concat(t, ",")');
// the text of our last script step (TR_TEXT), in plain letters
const said = (e) => e.lua(`local mb = require("lib.mailbox"); local m = coop.client.env.mem
  return require("lib.trade").untext(m.readRange(mb.ADDR + mb.OFF.TR_TEXT, mb.TR_TEXT_BYTES)):gsub("\\n", " ")`);
async function closeMenu(d, e) {
  for (let i = 0; i < 6 && !(await inOverworld(e) && (await e.lua('return tostring(coop.client.bz and coop.client.bz.cur)')) === 'nil'); i++) await tap(d, e, 'B', 4, 40);
}

export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await d.step(60 + NET_SLACK);
    if (!(await supported(d.A))) { t.note('FldEff_QuestionMarkIcon is not in this ROM\'s data: no bubble here by design'); return; }
    t.check('(1) both free: no icon in either game', (await icons(d.A)).length === 0 && (await icons(d.B)).length === 0, `A ${fmt(await icons(d.A))}; B ${fmt(await icons(d.B))}`);

    // (2) the Start menu, both ways
    await tap(d, d.B, 'START', 4, 4);
    let r = await within(d, d.A, (l) => l.length === 1 && l[0].over && l[0].kind === 1);
    t.check('(2) B opens the Start menu: one question mark over B\'s ghost in A, none in B', r >= 0 && (await icons(d.B)).length === 0, `${r} frames; A ${fmt(await icons(d.A))}; B ${fmt(await icons(d.B))}; A hears ${await bz(d.A)}`);

    // (3) the reply to A on the busy partner: A walks next to B's ghost, faces it and presses A
    const pb = await pos(d.B);
    let replied = '';
    for (const [dx, dy, face] of [[0, 1, 'UP'], [0, -1, 'DOWN'], [1, 0, 'LEFT'], [-1, 0, 'RIGHT']]) {
      await goTo(d.A, pb.x + dx, pb.y + dy, { maxSteps: 30 });
      const pa = await pos(d.A);
      if (pa.x !== pb.x + dx || pa.y !== pb.y + dy) continue;
      // Emerald turns the player in place only when the key is held about 8 frames or more (a 4-frame tap leaves it facing the old way, so
      // the press of A below hits nothing); the turn is checked in the game, not assumed
      await tap(d, d.A, face, 10, 20);
      replied = '';
      for (let k = 0; k < 3 && !/menu|talking|battle/.test(replied); k++) {
        await tap(d, d.A, 'A', 4, 4);
        for (let i = 0; i < 10 && !/menu|talking|battle/.test(replied); i++) { await d.step(6); replied = String(await said(d.A)); }
      }
      if (/menu|talking|battle/.test(replied)) break;
    }
    t.check('(3) A presses A on the busy partner: "Player 2 is in a menu."', /Player 2 is in a menu\./.test(replied), `text "${replied}"`);
    for (let i = 0; i < 12 && (await d.A.lua('return tostring(coop.client.trade.s ~= nil)')) === 'true'; i++) await tap(d, d.A, 'A', 4, 14);
    t.check('(3) it is a reply only: the trade script is over and B heard no request', (await d.A.lua('return tostring(coop.client.trade.s == nil)')) === 'true' && (await d.B.lua('return tostring(coop.client.trade.s == nil)')) === 'true');
    await closeMenu(d, d.B);
    r = await within(d, d.A, (l) => l.length === 0);
    t.check('(2) the menu closed: the icon is gone', r >= 0, `${r} frames; A ${fmt(await icons(d.A))}`);

    // (2) the other way round: the host busy shows a bubble in B
    await tap(d, d.A, 'START', 4, 4);
    r = await within(d, d.B, (l) => l.length === 1 && l[0].kind === 1);
    t.check('(2) A opens the Start menu: a question mark over A\'s ghost in B', r >= 0, `${r} frames; B ${fmt(await icons(d.B))}`);
    await closeMenu(d, d.A);
    await within(d, d.B, (l) => l.length === 0);

    // (4) a sign: the kind is talk
    if (PLACE.sign.at) await teleport(d, d.B, ...PLACE.sign.at);
    else if (PLACE.sign.goto) await goTo(d.B, ...PLACE.sign.goto, { maxSteps: 30 }); // by position: a one-tile hold only turns the player on Emerald
    else for (const [dir, n] of PLACE.sign.walk) await d.walk(d.B, dir, n);
    await d.step(60 + NET_SLACK);
    t.note(`(4) B stands at ${JSON.stringify(await pos(d.B))}, the sign is read facing ${PLACE.sign.face}`);
    // a 4-frame tap turns the player on FireRed; Emerald needs about 8, which would walk a FireRed player a tile: so the short tap first, then the long one
    for (let k = 0, hit = -1; k < 3 && hit < 0; k++) {
      await tap(d, d.B, PLACE.sign.face, k === 0 ? 4 : 10, 16);
      await tap(d, d.B, 'A', 4, 4);
      hit = await d.until(async () => /=talk/.test(await bz(d.A)), { max: 90 + NET_SLACK * 4 });
      if (hit < 0) for (let i = 0; i < 20 && !(await inOverworld(d.B) && (await d.B.lua('return tostring(coop.client.bz and coop.client.bz.cur)')) === 'nil'); i++) await tap(d, d.B, 'B', 4, 14);
    }
    // "talk" can be heard a few frames before A's game draws the icon (the 10-frame hold, the next frame's icon pass): at 80/30 seed 1
    // the bubble message was in hand on the very frame the loop above ended and the icon was not yet drawn. Wait for the icon itself.
    r = await d.until(async () => /=talk/.test(await bz(d.A)), { max: 240 + NET_SLACK * 4 });
    if (r >= 0) await within(d, d.A, (l) => l.length >= 1 && l.every((i) => i.kind === 1));
    t.check('(4) B reads a sign: A hears kind "talk" and shows the question mark', r >= 0 && (await icons(d.A)).length >= 1 && (await icons(d.A)).every((i) => i.kind === 1), `${r} frames; A hears ${await bz(d.A)}; A ${fmt(await icons(d.A))}`);
    for (let i = 0; i < 40 && !(await inOverworld(d.B) && (await d.B.lua('return tostring(coop.client.bz and coop.client.bz.cur)')) === 'nil'); i++) await tap(d, d.B, 'A', 4, 14);
    await within(d, d.A, (l) => l.length === 0);

    // (5) both in the same shared dialogue: no icon, then the icon again once it is over
    await tap(d, d.B, 'START', 4, 4);
    r = await within(d, d.A, (l) => l.length === 1);
    for (const e of [d.A, d.B]) await e.lua('coop.client.scene = { state = "shared" }; coop.client._scene_watch = function() end; return "ok"');
    r = await within(d, d.A, (l) => l.length === 0);
    await d.step(60 + NET_SLACK);
    t.check('(5) both in the same shared dialogue: no icon over the partner', r >= 0 && (await icons(d.A)).length === 0 && (await icons(d.B)).length === 0, `${r} frames; A ${fmt(await icons(d.A))}; A hears ${await bz(d.A)}`);
    for (const e of [d.A, d.B]) await e.lua('coop.client.scene = nil; coop.client._scene_watch = nil; return "ok"');
    r = await within(d, d.A, (l) => l.length === 1, 400 + NET_SLACK * 4);
    t.check('(5) the dialogue is over and B is still busy: the icon is back', r >= 0, `${r} frames; A ${fmt(await icons(d.A))}`);
    await closeMenu(d, d.B);
    await within(d, d.A, (l) => l.length === 0);
  } finally { await d.close(); }

  // (6) a solo battle: its own icon
  // invented setup: both warped to the wild-grass spot (PLACE.grass) with the story gate open (route101Done) and a strong lead for B
  const q = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await q.connect();
    await q.step(60 + NET_SLACK);
    await givePokemon(q.B, { level: 20, exp: 8000, hp: 60, stat: 40 });
    for (const e of [q.A, q.B]) {
      await route101Done(e);
      await warpVia(e, PLACE.grass.group, PLACE.grass.map, PLACE.grass.x, PLACE.grass.y, { adv: (n) => q.step(n) });
    }
    await q.step(60 + NET_SLACK);
    t.check('(6) free on the route: no icon', (await icons(q.A)).length === 0, fmt(await icons(q.A)));
    t.note('(6) B walks back and forth in the grass until a wild battle starts');
    const met = await walkIntoBattle(q.B, { maxLegs: 80 });
    await q.step(10);
    const r = await within(q, q.A, (l) => l.length === 1 && l[0].kind === 2, 400 + NET_SLACK * 4);
    const ic = await icons(q.A);
    t.check('(6) B is in a wild battle: the exclamation mark over its ghost in A (a different icon)', met && r >= 0, `${r} frames; A ${fmt(ic)}; A hears ${await bz(q.A)}`);
    const tileBattle = ic[0]?.tile, animBattle = ic[0]?.anim;
    t.note(`(6) the battle icon draws animation ${animBattle}, tile ${tileBattle}`);
    const out = await runFromBattle(q.B);
    const g = await within(q, q.A, (l) => l.length === 0, 400 + NET_SLACK * 4);
    t.check('(6) the battle is over: the icon is gone', out && g >= 0, `${g} frames; A ${fmt(await icons(q.A))}`);
  } finally { await q.close(); }
}
