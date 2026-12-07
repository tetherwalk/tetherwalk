// SPDX-License-Identifier: GPL-3.0-or-later

// rejoin-after-crossing: the device case. Together
// in the house of a new game (story-lockstep-house's sequence), both go down the stairs together; B's app is killed and opens again at the title
// screen; B joins again and both games load the newest joint checkpoint (upstairs). Then A takes the stairs down, a story
// crossing: B's game must follow (or B must be able to walk down to A), and the story goes on together.
import { Emu, KEY, LUA_MAIN } from '../lib/emu.mjs';
import { pos, posStr, inOverworld } from '../lib/game.mjs';
import { checkpointsOn } from '../lib/duo.mjs';
import { run, houseScenes } from './story-lockstep-house.mjs';
import { view, held } from './story-follow.mjs';
import { sym } from '../lib/addr.mjs';

export const title = 'the rejoin deadlock: a drop and rejoin right after a crossing together, then a story crossing by Player 1';

const lua = (e, x) => e.lua(`return tostring(${x})`);
const newest = (e) => e.lua('local c = coop.client; local d = c.cp and c.cp_pair and c.cp.idx.pairs[c.cp_pair]; return d and d.auto[1] and d.auto[1].id or ""');
const free = async (e) => (await e.lua(`return emu:read8(${sym('sLockFieldControls')}) .. "," .. emu:read8(${sym('sGlobalScriptContextStatus')})`)) === '0,2';
const state = (e) => e.lua(`local c = coop.client
  return table.concat({ "follow " .. tostring(c.follow and (c.follow.g .. ":" .. c.follow.m)), "lead " .. tostring(c.lead ~= nil),
    "wait " .. tostring(c.wait ~= nil), "fin " .. tostring(c.follow_in ~= nil), "ls " .. tostring(c.ls_out ~= nil) .. "/" .. tostring(c.ls_in ~= nil),
    "gate " .. tostring(c.real_gate), "free " .. tostring(c.free), "synced " .. tostring(c.synced), "x " .. tostring(c.cp_expect ~= nil),
    "holding " .. tostring(c.holding), "trade " .. tostring(c.trade.s and c.trade.s.role) }, " ")`);
const up1 = (p) => p?.group === 1 && p.map === 1, down1 = (p) => p?.group === 1 && p.map === 0;
const tail = (e) => e.logs.filter((l) => !l.startsWith('@@')).slice(-14).join(' / ');

// After both went down together: B's app dies and comes back; both load the checkpoint; A takes the stairs down again
async function rejoin(t, L, d, code, { lost = false, away = Number(process.env.REJOIN_AFTER_CROSSING_AWAY ?? 900) } = {}) {
  await d.step(60);
  const old = d.B;
  d.net.cut(old); await old.close(); // killed: its connection goes with it
  for (let f = 0; f < away; f += 6) { await d.A.frames(6); await d.between(); } // B's app is gone this long
  const nb = await Emu.start({ name: 'B', scripts: [LUA_MAIN], sav: old.sav });
  await nb.lua('require("lib.partner").APART = false; return "ok"'); // as Duo.start does
  d.B = nb;
  d.ports.set(nb, await d.net.portFor(nb));
  await d.step(120);
  await checkpointsOn(nb, { keep: true });
  await nb.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(nb)})`);
  const back = await d.until(async () => (await inOverworld(nb)) && (await newest(nb)) !== '' && (await newest(nb)) === (await newest(d.A))
    && (await lua(d.A, 'coop.client.cp_expect')) === 'nil' && (await lua(nb, 'coop.client.cp_expect')) === 'nil'
    && (await free(d.A)) && (await free(nb)), { max: 2400 });
  const pa = await pos(d.A), pb = await pos(nb);
  t.check(`${L} B joins again: both games load the checkpoint, both upstairs`, back >= 0 && up1(pa) && up1(pb),
    `${back} frames; A ${posStr(pa)}, B ${posStr(pb)}; A [${await state(d.A)}] B [${await state(nb)}]; A: ${tail(d.A)}; B: ${tail(nb)}`);
  for (const e of [d.A, nb]) await e.lua('coop.client.held_start = nil'); // the TV's start is looked for below
  await d.step(60);
  if (lost) await nb.lua('coop.client._on_follow = function() end'); // every "sf" is lost on the way to B's game
  const fromB = nb.logs.length;
  await toStairs(d, d.A);
  await d.A.keys(KEY.UP); await d.step(40); await d.A.keys(0); await d.step(20);
  if (L.includes('ask') && up1(await pos(d.A))) { // ask: B's Go, then A again
    await nb.lua('coop.client:invite_answer(true)'); await d.step(20);
    await d.A.keys(KEY.UP); await d.step(40); await d.A.keys(0);
  }
  if (lost) {
    const aDown = await d.until(async () => down1(await pos(d.A)), { max: 600 });
    await d.step(300);
    const pb = await pos(nb);
    t.check(`${L} A goes down; the "sf" never reaches B's game: B is left upstairs, A waits downstairs`,
      aDown >= 0 && up1(pb) && !nb.hasLog(/story follow: following the partner/, fromB),
      `A ${posStr(await pos(d.A))} after ${aDown}; B ${posStr(pb)}; A [${await state(d.A)}] B [${await state(nb)}]`);
    // B walks to the stairs and takes them: walking toward the partner is never held
    const fromB2 = nb.logs.length;
    await toStairs(d, nb);
    await nb.keys(KEY.UP); await d.step(40); await nb.keys(0); await d.step(20);
    const down = await d.until(async () => down1(await pos(d.A)) && down1(await pos(nb)), { max: 900 });
    t.check(`${L} B walks down the stairs by itself, nothing holds it: both downstairs`, down >= 0
      && !nb.hasLog(/only go on together/, fromB2),
      `A ${posStr(await pos(d.A))}, B ${posStr(await pos(nb))}; B view ${await view(nb)}; A [${await state(d.A)}] B [${await state(nb)}]; A: ${tail(d.A)}; B: ${tail(nb)}`);
  } else {
    const down = await d.until(async () => down1(await pos(d.A)) && down1(await pos(nb)), { max: 1200 });
    t.check(`${L} A takes the stairs down: B's game follows, both downstairs`, down >= 0
      && nb.hasLog(/story follow: following the partner to 1:0/, fromB),
      `A ${posStr(await pos(d.A))}, B ${posStr(await pos(nb))}; A view ${await view(d.A)}, B view ${await view(nb)}; A [${await state(d.A)}] B [${await state(nb)}]; A: ${tail(d.A)}; B: ${tail(nb)}`);
  }
  // the story goes on together: the TV scene starts in both games (1F, intro state 6: story-lockstep-house's house scenes)
  const TV = houseScenes().tv;
  let tv = -1;
  for (let f = 0; f <= 1500 && tv < 0; f += 44) {
    for (const e of [d.A, nb]) if ((await view(e)).startsWith('in:')) await e.lua('coop.client:invite_answer(true)');
    if ((await held(d.A))?.p === TV && (await held(nb))?.p === TV) tv = f; else await d.step(44);
  }
  t.check(`${L} the story goes on together: the TV scene starts in both games`, tv >= 0,
    `A ${JSON.stringify(await held(d.A))}, B ${JSON.stringify(await held(nb))}; A: ${tail(d.A)}; B: ${tail(nb)}`);
}

// e walks to the 2F stairs' front tile (7,2), one step at a time around the objects
async function toStairs(d, e) {
  const DIR = ['', 'DOWN', 'UP', 'LEFT', 'RIGHT'];
  for (let i = 0; i < 12; i++) {
    const p = await pos(e);
    if (p.x === 7 && p.y === 2) return;
    const dirs = await e.lua(`local f = require("lib.follow"); local c = coop.client; local p = c.save:position()
      local b = { ["7,1"] = true }
      for i = 0, 15 do local o = c.save:object(i); if o.active and i ~= c.save:player_object_id() then b[o.x .. "," .. o.y] = true end end
      local d = f.path(c.env.mem, p.x, p.y, 7, 2, b, 60); return d and table.concat(d, ",") or "-"`);
    if (dirs === '-' || dirs === '') return;
    await e.keys(KEY[DIR[Number(dirs.split(',')[0])]]); await d.step(6); await e.keys(0); await d.step(18);
  }
}

// modes: "auto" and "ask" (B's game follows), "lost" (auto, and the crossing's "sf" never reaches B's game)
export default async function (t) {
  for (const mode of (process.env.REJOIN_AFTER_CROSSING_MODES ?? 'auto,ask,lost').split(',')) {
    await run(t, mode === 'lost' ? 'auto' : mode, (d, code) => rejoin(t, `[${mode}]`, d, code, { lost: mode === 'lost' }));
  }
}
