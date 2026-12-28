// SPDX-License-Identifier: GPL-3.0-or-later

// Where the time goes between the step that meets a wild Pokemon and the first menu, in a pair battle and in the game's own 1v1.
//   node harness/pair-entry.mjs                   both together on the ROM's grass spot (COOP_NET=80/30 for a network)
//   ENTRY_MODE=alone node harness/pair-entry.mjs  A alone, B left on another map: the game's own wild battle
//   ENTRY_MODE=trainer / trainer-alone            the same with the route pair's first trainer walking up to them (alone: the rule that
//                                                 every story is one's own), from the "!" to the first menu
//   PRET_SYM=<file.sym>                           names for the game's functions (default: ~/.cache/pret, Emerald or FireRed)
//   ENTRY_DUMP=1                                  every change seen, frame by frame
// A counter in Lua looks at every frame of both games; frames are the game's own, so the machine's load does not change them. A is
// pressed 4 of every 18 frames until the menu accepts keys, as an impatient player. It measures; it does not fail.
import { readFileSync, existsSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { Duo } from './lib/duo.mjs';
import { KEY } from './lib/emu.mjs';
import { A, givePokemon, setRule, warpVia } from './lib/game.mjs';
import { sym, PLACE, REC, SPECIES, FAMILY } from './lib/addr.mjs';
import { ensureStates } from './lib/boot.mjs';
import { strong, GROWL, TACKLE } from './scenarios/pair-battle-switches.mjs';
import { bothToRoute101, encounter, route101Done } from './scenarios/wild-pair-battle.mjs';

const MODE = process.env.ENTRY_MODE ?? 'pair', TRAINER = MODE.startsWith('trainer'), PAIR = MODE === 'pair' || MODE === 'trainer';
const symFile = process.env.PRET_SYM ?? join(homedir(), '.cache/pret', FAMILY === 'frlg' ? 'pokefirered-sym/pokefirered.sym' : 'symbols/pokeemerald.sym');
const names = new Map();
if (existsSync(symFile)) for (const l of readFileSync(symFile, 'utf8').split('\n')) {
  const m = /^([0-9a-f]{8}) \S \S+ (\S+)/.exec(l);
  if (m) names.set(parseInt(m[1], 16), m[2]);
}
const nameOf = (v) => names.get((v & ~1) >>> 0) ?? `0x${(v >>> 0).toString(16)}`;

const PROBE = `
ENTRY = { n = 0, log = {}, last = {} }
local P = ENTRY
local GM, SB1, PR, MAIN, CTRL, TASKS = ${A.gMain}, ${A.gSaveBlock1Ptr}, ${sym('sTextPrinters')}, ${sym('gBattleMainFunc')}, ${sym('gBattlerControllerFuncs')}, ${sym('gTasks')}
local BCB, COMM = ${A.BattleMainCB2}, ${sym('gBattleCommunication')}
local function see(kind, v)
  if P.last[kind] ~= v then P.last[kind] = v; P.log[#P.log + 1] = P.n .. ":" .. kind .. ":" .. tostring(v) end
end
P.cb = callbacks:add("frame", function()
  P.n = P.n + 1
  local sb = emu:read32(SB1)
  if sb ~= 0 then see("pos", emu:read16(sb) .. "." .. emu:read16(sb + 2)) end
  see("pair", coop.client.pair.state or "none")
  see("cb1", emu:read32(GM))
  local cb2 = emu:read32(GM + 4) & ~1
  see("cb2", cb2)
  local tasks = {}
  for i = 0, 15 do
    local a = TASKS + i * 0x28
    if emu:read8(a + 4) ~= 0 then tasks[#tasks + 1] = emu:read32(a) end
  end
  see("tasks", table.concat(tasks, ","))
  -- the step of the screens before the battle's loop: start_multi's exchanges of blocks (ENTRY_DUMP)
  if cb2 ~= BCB and P.last.pair == "battle" then see("comm", emu:read8(COMM)) end
  if cb2 == BCB then
    see("main", emu:read32(MAIN) & ~1)
    see("ctrl0", emu:read32(CTRL) & ~1)
    see("ctrl2", emu:read32(CTRL + 8) & ~1)
  end
  local st = emu:read8(PR + 0x1C)
  see("text", emu:read8(PR + 0x1B) ~= 1 and "off" or (st >= 1 and st <= 3) and "wait" or "typing")
end)
return "ok"`;

const secs = (f) => (f / 59.73).toFixed(2);
const states = await ensureStates();
const from = TRAINER ? states.route102 : states.littleroot;
const d = await Duo.start({ stateA: from, stateB: from });
try {
  await d.connect();
  const mv = [[GROWL, 40], [TACKLE, 35]];
  await givePokemon(d.A, strong(SPECIES.TREECKO, mv, { slot: 0, count: 1 }));
  await givePokemon(d.B, strong(SPECIES.MUDKIP, mv, { slot: 0, count: 1 }));
  if (TRAINER) {
    if (!PAIR) for (const [k, v] of [['free_mode', true], ['together_tiles', 1]]) await setRule(d, k, v);
    await d.step(60);
  } else if (PAIR) await bothToRoute101(d);
  else {
    const G = PLACE.grass;
    await route101Done(d.A);
    await warpVia(d.A, G.group, G.map, G.x, G.y, { adv: (n) => d.step(n) });
    await d.step(60);
  }
  for (const e of [d.A, d.B]) await e.lua(PROBE);
  const players = PAIR ? [d.A, d.B] : [d.A];
  const CHOOSE = sym('HandleInputChooseAction#1'), CTRL = sym('gBattlerControllerFuncs');
  const onMenu = async (e) => {
    if ((await e.r32(A.gMain + 4) & ~1) !== A.BattleMainCB2) return false;
    for (const b of [0, 2]) if (((await e.r32(CTRL + 4 * b)) & ~1) === CHOOSE) return true;
    return false;
  };
  let legs = 0;
  if (TRAINER) { for (const [dir, n] of PLACE.trainer.sight) await d.walk(d.A, dir, n); } else legs = await encounter(d, d.A);
  const up = new Set();
  for (let i = 0; i < 600 && up.size < players.length; i++) {
    for (const e of players) { if (await onMenu(e)) up.add(e); await e.keys(up.has(e) ? 0 : KEY.A); }
    await d.step(4);
    for (const e of players) await e.keys(0);
    await d.step(14);
  }
  console.log(`== ${REC.id} ${MODE} net ${process.env.COOP_NET ?? '0'}: ${legs < 0 ? 'no encounter' : up.size === players.length ? 'menus up' : 'menu missing'}`);
  for (const e of players) {
    const log = (await e.lua('return table.concat(ENTRY.log, "|")')).split('|').map((s) => { const [n, k, ...v] = s.split(':'); return { n: Number(n), k, v: v.join(':') }; });
    const code = (r) => (r.k === 'tasks' ? r.v.split(',').map((x) => nameOf(Number(x))).join(' ') : ['cb1', 'cb2', 'main', 'ctrl0', 'ctrl2'].includes(r.k) ? nameOf(Number(r.v)) : r.v);
    const menuAt = log.find((r) => (r.k === 'ctrl0' || r.k === 'ctrl2') && Number(r.v) === CHOOSE)?.n;
    // the step: the last change of position before the screen leaves the field or the mod takes the encounter
    const left = log.find((r) => (r.k === 'pair' && r.v !== 'none' && r.n > 1) || (r.k === 'cb2' && r.n > 1))?.n ?? menuAt;
    const t0 = log.filter((r) => r.k === 'pos' && r.n <= left).at(-1)?.n ?? 1;
    console.log(`-- ${e.name}: step -> menu ${menuAt === undefined ? '?' : `${menuAt - t0} frames = ${secs(menuAt - t0)} s`}`);
    for (const r of log) {
      if (r.n < t0 || r.n > menuAt || r.k === 'pos' || r.k === 'text') continue;
      if (process.env.ENTRY_DUMP || r.k === 'pair' || r.k === 'cb2' || r.k === 'main') console.log(`   ${String(r.n - t0).padStart(5)} ${secs(r.n - t0).padStart(6)} s  ${r.k} ${code(r)}`);
    }
    const text = log.filter((r) => r.k === 'text');
    const spans = text.map((r, i) => ({ v: r.v, len: Math.max(0, Math.min(text[i + 1]?.n ?? menuAt, menuAt) - Math.max(r.n, t0)) }));
    const total = (v) => spans.filter((s) => s.v === v).reduce((o, s) => o + s.len, 0);
    console.log(`   text on the way: typing ${total('typing')} f (${secs(total('typing'))} s), waiting at the end of a page ${total('wait')} f (${secs(total('wait'))} s)`);
  }
} finally { await d.close(); }
