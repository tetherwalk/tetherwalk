// SPDX-License-Identifier: GPL-3.0-or-later

export const unlocked = true;
import { Emu, KEY, LUA_MAIN } from '../lib/emu.mjs';
import { Duo, NET_SLACK, checkpointsOn } from '../lib/duo.mjs';
import { A, pos, posStr, warpVia, setVar, walk, goTo } from '../lib/game.mjs';
import { PLACE, K, REC } from '../lib/addr.mjs';

export const title = 'RR-trio: each game draws both partners\' followers behind their ghosts (0xF3 and 0xF0), as scenery, and drops one when it is put away';
export const skip = () => (REC.id === 'rr41' ? undefined : 'only Radical Red has the CFRU follower');

const { lid: LID, x: NX, y: NY, group: GROUP, map: MAP } = PLACE.talk;
const WAIT = 120 + NET_SLACK;
const REPEL_VAR = K.VAR_REPEL_STEP_COUNT - 0x4000;
const GFX_B = 201, GFX_C = 238;
const F1 = 0xF3, F2 = 0xF0, G1 = 0xF1, G2 = 0xF2;
const AHEAD = { 1: [0, 1], 2: [0, -1], 3: [-1, 0], 4: [1, 0] };
const lua = (e, x) => e.lua(`return tostring(${x})`);
const synced = async (es) => { for (const e of es) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };
const follow = (e, on, slot) => e.lua(`local s = require("data.cfru").follower_state; local m = coop.client.env.mem
  m.write8(s, ${on ? 1 : 0}); m.write8(s + 1, ${slot}); return "ok"`);
async function objects(e) {
  const b = await e.rr(A.gObjectEvents, 16 * 0x24), out = [];
  for (let i = 0; i < 16; i++) {
    const o = b.subarray(i * 0x24, (i + 1) * 0x24);
    out.push({ i, on: !!(o[0] & 1), gfx: o[5], lid: o[8], x: o.readInt16LE(0x10), y: o.readInt16LE(0x12), dir: o[0x18] & 0xF });
  }
  return out;
}
const find = (os, lid) => os.filter((o) => o.on && o.lid === lid);
const one = (os, lid) => { const f = find(os, lid); return f.length === 1 ? f[0] : null; };
async function npcSlot(e) {
  const p = await pos(e);
  const b = await e.rr(A.gObjectEvents, 16 * 0x24);
  for (let i = 0; i < 16; i++) {
    const o = b.subarray(i * 0x24, (i + 1) * 0x24);
    if ((o[0] & 1) && o[8] === LID && o[9] === p.map && o[10] === p.group) return i;
  }
  return -1;
}
const facing = async (e) => one(await objects(e), 0xFF)?.dir ?? 1;
const brief = (os) => os.filter((o) => o.on && o.lid >= 0xF0 && o.lid <= 0xF3).map((o) => `${o.lid.toString(16)}:${o.gfx}@${o.x},${o.y}`).join(' ');
async function behind(e, flid, glid, owner, gfx) {
  const os = await objects(e), f = one(os, flid), g = one(os, glid), a = AHEAD[await facing(owner)] ?? AHEAD[1];
  return { ok: !!f && !!g && f.gfx === gfx && f.x === g.x - a[0] && f.y === g.y - a[1], why: `${e.name}: ${brief(os)}` };
}
// the ghost `glid` in `e` stands on `seat`'s real tile (MAP_OFFSET 7: object coordinates are map coordinates + 7)
async function onSeat(e, glid, seat) {
  const g = one(await objects(e), glid), p = await pos(seat);
  return !!g && g.x === p.x + 7 && g.y === p.y + 7;
}

async function start(states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  d.C = await Emu.start({ name: 'C', scripts: [LUA_MAIN] });
  d.ports.set(d.C, await d.net.portFor(d.C));
  await d.C.load(states.littleroot);
  await checkpointsOn(d.C);
  await d.C.lua('coop.client:set_rule("dialogue", "either")');
  await d.C.lua('require("lib.partner").APART = false; return "ok"');
  await d.C.lua('require("lib.coop").FOURTH_CARD = false; return "ok"'); // a bench state with no starter: not about the starter
  await d.step(30);
  await d.A.lua(`coop.host("127.0.0.1", ${d.ports.get(d.A)}, 3)`);
  if ((await d.until(async () => (await lua(d.A, 'coop.client.room')) !== 'nil', { max: 300 })) < 0) throw new Error('A gets no trio room code');
  const code = await lua(d.A, 'coop.client.room');
  await d.B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(d.B)})`);
  await d.step(60);
  await d.C.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(d.C)})`);
  if ((await d.until(() => synced(d.all), { max: 1200 })) < 0) throw new Error('the three are not together in the trio room');
  return d;
}

export default async function (t, states) {
  const d = await start(states);
  try {
    const { A: a, B: b, C: c } = d;
    const adv = (n) => d.step(n);
    await warpVia(b, GROUP, MAP, NX + 1, NY - 1, { adv });
    await warpVia(c, GROUP, MAP, NX + 1, NY + 2, { adv });
    await warpVia(a, GROUP, MAP, NX, NY + 2, { adv }); // beside the tile C's follower takes (C faces down: it stands above C)
    for (const e of d.all) await setVar(e, REPEL_VAR, 250);
    await d.step(WAIT);
    const sb = await npcSlot(b), sc = await npcSlot(c);
    t.check('setup: B\'s and C\'s copies of the NPC are there', sb >= 0 && sc >= 0, `slots ${sb}, ${sc}; ${posStr(await pos(a))} ${posStr(await pos(b))} ${posStr(await pos(c))}`);
    if (sb < 0 || sc < 0) return;
    t.check('no follower yet: no game holds a 0xF3 or 0xF0', (await Promise.all(d.all.map(objects))).every((os) => !find(os, F1).length && !find(os, F2).length));
    for (const [e, s, gfx] of [[b, sb, GFX_B], [c, sc, GFX_C]]) {
      const base = A.gObjectEvents + s * 0x24;
      await e.w8(base + 5, gfx); await e.w8(base + 0x23, 0);
      await follow(e, true, s);
    }
    await d.step(WAIT);
    t.check('(0) nobody has stepped on this map: no follower is drawn yet', (await Promise.all(d.all.map(objects))).every((os) => !find(os, F1).length && !find(os, F2).length));
    for (const e of [b, c]) await walk(e, 'DOWN', 1);
    const shown = await d.until(async () => (await behind(a, F1, G1, b, GFX_B)).ok && (await behind(a, F2, G2, c, GFX_C)).ok
      && (await behind(b, F2, G2, c, GFX_C)).ok && (await behind(c, F2, G2, b, GFX_B)).ok, { max: 600 });
    const r1 = [await behind(a, F1, G1, b, GFX_B), await behind(a, F2, G2, c, GFX_C)];
    t.check('(1) A holds B\'s follower (0xF3, its graphics id) behind B\'s ghost and C\'s (0xF0) behind C\'s ghost', shown >= 0 && r1.every((r) => r.ok),
      `${shown} frames; ${r1[0].why}`);
    const r2 = [await behind(b, F2, G2, c, GFX_C), await behind(c, F2, G2, b, GFX_B)];
    const noF1 = [b, c].map(async (e) => find(await objects(e), F1).length === 0);
    t.check('(2) B holds C\'s follower and C holds B\'s (0xF0, behind the second ghost); A has none, so neither holds a 0xF3',
      r2.every((r) => r.ok) && (await Promise.all(noF1)).every(Boolean), `${r2[0].why} | ${r2[1].why}`);

    await walk(b, 'RIGHT', 2); await d.step(WAIT);
    const w1 = [await behind(a, F1, G1, b, GFX_B), await behind(c, F2, G2, b, GFX_B)];
    const s1 = [await onSeat(a, G1, b), await onSeat(a, G2, c), await onSeat(c, G2, b), await onSeat(c, G1, a)];
    t.check('(3) B walked right: in A and in C its follower keeps one tile behind its ghost, and every ghost stands on its seat\'s tile',
      w1.every((r) => r.ok) && s1.every(Boolean), `${w1[0].why} | ${w1[1].why}; on seats ${s1}; B ${posStr(await pos(b))}`);
    await walk(b, 'DOWN', 2); await d.step(WAIT);
    const w2 = [await behind(a, F1, G1, b, GFX_B), await behind(c, F2, G2, b, GFX_B)];
    const s2 = [await onSeat(a, G1, b), await onSeat(c, G2, b)];
    t.check('(3) B turned and walked down: its follower keeps behind, its ghosts on its tile', w2.every((r) => r.ok) && s2.every(Boolean),
      `${w2[0].why} | ${w2[1].why}; on seats ${s2}; B ${posStr(await pos(b))}`);

    const used = await Promise.all(d.all.map(async (e) => (await objects(e)).filter((o) => o.on).length));
    t.check('(4) slots in use <= 16 in each game', used.every((n) => n <= 16), `${used.join(', ')} in use`);

    // (5) A walks next to C's follower and talks to it
    const cf = one(await objects(a), F2);
    if (cf) {
      const tx = cf.x - 7 - 1, ty = cf.y - 7, at = await goTo(a, tx, ty, { maxSteps: 8 });
      await d.step(20);
      await a.keys(KEY.RIGHT); await d.step(3); await a.keys(0); await d.step(20);
      const before = Number(await lua(a, 'coop.client.box:u8("TR_ACTIVE")'));
      await a.press(KEY.A, 4, 10);
      let active = 0;
      for (let i = 0; i < 6; i++) { await d.step(10); active = Math.max(active, Number(await lua(a, 'coop.client.box:u8("TR_ACTIVE")'))); }
      const facingIt = (await facing(a)) === 4 && at.x === tx && at.y === ty;
      t.check('(5) A talks to C\'s follower (0xF0): no trade starts, it is scenery', facingIt && before === 0 && active === 0,
        `A ${posStr(at)} faces ${await facing(a)} toward ${cf.x - 7},${cf.y - 7}; TR_ACTIVE ${before} -> ${active}; trade ${await lua(a, 'coop.client.trade.s and coop.client.trade.s.kind')}`);
      for (let i = 0; i < 6; i++) { await a.press(KEY.B, 4, 10); await d.step(10); }
    } else t.check('(5) A holds C\'s follower to talk to', false, brief(await objects(a)));

    await follow(b, false, sb);
    await d.step(WAIT);
    const osA = await objects(a), osC = await objects(c);
    t.check('(6) B put its follower away: A\'s 0xF3 and C\'s 0xF0 are gone; A keeps C\'s follower (0xF0) and both ghosts',
      !find(osA, F1).length && !find(osC, F2).length && !!one(osA, F2) && !!one(osA, G1) && !!one(osA, G2), `A: ${brief(osA)} | C: ${brief(osC)}`);
  } finally { await d.close(); }
}
