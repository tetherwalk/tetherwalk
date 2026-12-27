// SPDX-License-Identifier: GPL-3.0-or-later

// Where the time of one whole trainer battle goes, together and alone (text speed fast, battle scene off).
//   node harness/pair-pace.mjs                  the route pair's first trainer, both players against them (COOP_NET=80/30 with a network)
//   PACE_MODE=solo node harness/pair-pace.mjs   the same trainer, A alone (the rule that every story is one's own)
//   PACE_MODE=two node harness/pair-pace.mjs    the route pair as the game starts it (two trainers at once)
//   PACE_POKE='<Lua>'                           run in both games before the battle: a probe that changes one thing
//   PACE_KEYS=none                              nobody presses a key outside the menus (default: A, 4 frames of every 18, as an impatient player)
//   PACE_DETAIL=1                               one line per text: its string id, frames typed, frames waited, frames held after it
// A counter in Lua looks at every frame of both games. It measures; it does not fail.
import { Duo } from './lib/duo.mjs';
import { KEY } from './lib/emu.mjs';
import { A, giveOwn, inOverworld, setRule } from './lib/game.mjs';
import { sym, PLACE, REC, SPECIES } from './lib/addr.mjs';
import { ensureStates } from './lib/boot.mjs';
import { ACTION_CURSOR, MOVE_CURSOR, pairState } from './scenarios/pair-battle-switches.mjs';

const MODE = process.env.PACE_MODE ?? 'pair', KEYS = process.env.PACE_KEYS ?? 'A';
const PROBE = `
PACE = { on = true, c = {}, n = 0, texts = {}, phase = "start", first = nil, last = nil, menus = 0 }
local P = PACE
local FL, PR, BUF, INS, MAIN = ${A.gBattleControllerExecFlags}, ${sym('sTextPrinters')}, ${sym('gBattleBufferA')}, ${sym('gBattlescriptCurrInstr')}, ${sym('gBattleMainFunc')}
local SEL, GM, BCB, OUT = ${sym('HandleTurnActionSelectionState')}, ${A.gMain}, ${A.BattleMainCB2}, ${A.gBattleOutcome}
local CMD = {}
local t
local function inc(k) k = P.phase .. "/" .. k; P.c[k] = (P.c[k] or 0) + 1 end
P.cb = callbacks:add("frame", function()
  if not P.on then return end
  P.n = P.n + 1
  local f, cb2 = emu:read32(FL), emu:read32(GM + 4) & ~1
  local sel = (emu:read32(MAIN) & ~1) == SEL and cb2 == BCB
  if cb2 ~= BCB then inc(P.phase == "start" and "into the battle" or "another screen (fade, field, party)") ; if P.seen and P.phase ~= "end" then P.phase = "end" end return end
  P.seen = true
  if P.phase ~= "end" then
    if emu:read8(OUT) ~= 0 then P.phase = "end"
    elseif sel then if P.phase ~= "choose" then P.menus = P.menus + 1 end P.phase = "choose"
    elseif P.phase == "choose" then P.phase = "turn" end
  end
  for b = 0, 3 do -- the command a controller is running: read when its bit comes on (the link leaves 0x38 over it when done)
    local c = emu:read8(BUF + b * 0x200)
    if c < 0x38 then CMD[b] = { c, emu:read16(BUF + b * 0x200 + 2) } end
  end
  local active, st, wait = emu:read8(PR + 0x1B), emu:read8(PR + 0x1C), emu:read8(PR + 0x16)
  local op = emu:read8(emu:read32(INS))
  if op == 0x23 and P.phase == "turn" then P.phase = "exp" elseif P.phase == "exp" and (op == 0x19 or op == 0x24 or op == 0x4c or op == 0x50 or sel) then P.phase = sel and "choose" or "turn" end
  if active == 1 then
    if not t then
      local id = -1
      for b = 0, 3 do if CMD[b] and (CMD[b][1] == 16 or CMD[b][1] == 17) and f & (0x10000011 << b) ~= 0 then id = CMD[b][2] end end
      t = { P.n, id, 0, 0, 0, P.phase }; P.texts[#P.texts + 1] = t
    end
    if st == 1 or st == 2 or st == 3 then t[4] = t[4] + 1; inc("text: wait at the end of a page") -- WAIT, CLEAR, SCROLL_START
    else t[3] = t[3] + 1; inc("text: typing") end
    return
  end
  t = nil
  if P.phase == "choose" then return inc("menus") end
  local own, any = nil, f & 0x0FFFFFFF ~= 0
  for b = 0, 3 do if f & (0x11 << b) ~= 0 and CMD[b] then own = CMD[b][1] end end
  if f & 0xF0000000 ~= 0 then return inc("link: own command on the cable") end
  if own then return inc("command " .. own) end
  if any then return inc("command ?") end
  if op == 0x12 or op == 0x39 then local l = P.texts[#P.texts]; if l and op == 0x12 then l[5] = l[5] + 1 end return inc(op == 0x12 and "text: held after it (waitmessage)" or "script pause") end
  inc(string.format("script op %02x", op))
end)
return "ok"`;
const DUMP = `local P = PACE; P.on = false; local o, x = {}, {}
for k, v in pairs(P.c) do o[#o + 1] = k .. "=" .. v end
for _, t in ipairs(P.texts) do x[#x + 1] = table.concat(t, ":") end
return P.n .. "|" .. P.menus .. "|" .. table.concat(o, ";") .. "|" .. table.concat(x, ",")`;
// pret's controller commands (include/battle_controllers.h), in plain words
const NAMES = { 4: 'load sprite', 5: 'switch-in animation', 6: 'return to ball', 7: 'trainer picture', 8: 'trainer slide', 9: 'trainer slide back', 10: 'faint animation',
  15: 'move animation', 16: 'print string (outside the printer)', 17: 'print string', 24: 'HP bar', 25: 'EXP bar and level-up', 26: 'status icon', 27: 'status animation', 41: 'hit animation',
  43: 'sound', 44: 'fanfare', 45: 'fainting cry', 46: 'intro slide', 47: 'ball throw (intro)', 48: 'party summary', 49: 'hide party summary', 52: 'battle animation', 53: 'link standby', 55: 'end of the link battle' };
const secs = (f) => (f / 59.73).toFixed(1);

const states = await ensureStates();
const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
try {
  await d.connect();
  await d.step(60);
  for (const e of [d.A, d.B]) { // options: text speed fast (2), battle scene off (bit 2 of +0x15)
    const sb2 = await e.r32(A.gSaveBlock2Ptr);
    await e.w8(sb2 + 0x14, ((await e.r8(sb2 + 0x14)) & ~7) | 2);
    await e.w8(sb2 + 0x15, (await e.r8(sb2 + 0x15)) | 4);
  }
  // An early team: one Pokemon each, two hits per opponent, the first about to level up (medium slow)
  const early = REC.id === 'bpee' ? { level: 8, exp: 310, hp: 60, stat: 24 } : { level: 14, exp: 1900, hp: 90, stat: 36 };
  const moves = [[33, 35], [33, 35], [33, 35], [33, 35]]; // Tackle in every slot
  await giveOwn(d.A, { ...early, species: SPECIES.TREECKO, moves });
  await giveOwn(d.B, { ...early, species: SPECIES.MUDKIP, moves });
  if (process.env.PACE_POKE) for (const e of [d.A, d.B]) console.log(`poke ${e.name}: ${await e.lua(process.env.PACE_POKE)}`);
  if (MODE === 'solo') for (const [k, v] of [['free_mode', true], ['together_tiles', 1]]) await setRule(d, k, v);
  await d.step(30);
  for (const e of [d.A, d.B]) await e.lua(PROBE);
  const f0 = d.A.frame;
  if (MODE === 'pair') console.log('asked:', await d.A.lua(`return tostring(coop.client:_ask_pair({ a = ${PLACE.pair.a}, b = 0, lone = true, keep_b = false, role = 0, tries = 0 }))`));
  else { for (const [dir, n] of PLACE.trainer.sight) await d.walk(d.A, dir, n); }
  const both = MODE === 'solo' ? [d.A] : [d.A, d.B];
  let away = false, done = {};
  for (let i = 0; i < 2500; i++) {
    let field = 0;
    for (const e of both) {
      const ow = await inOverworld(e);
      if (!ow) { away = true; for (const b of [0, 2]) { await e.w8(ACTION_CURSOR + b, 0); await e.w8(MOVE_CURSOR + b, 0); } }
      if (away && ow) { field++; done[e.name] ??= d.A.frame - f0; }
      const menu = KEYS !== 'none' || !away || /CHOOSE/.test(await e.lua(`local f = emu:read32(${sym('gBattleMainFunc')}) & ~1; return f == ${sym('HandleTurnActionSelectionState')} and "CHOOSE" or "no"`)) || (e === d.B);
      await e.keys(menu && !(away && ow && MODE !== 'solo') ? KEY.A : 0);
    }
    if (away && field === both.length && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') break;
    await d.step(4); for (const e of both) await e.keys(0);
    await d.step(14);
  }
  console.log(`== ${REC.id} ${MODE} net ${process.env.COOP_NET ?? '0'} keys ${KEYS}: ${Object.entries(done).map(([k, v]) => `${k} back in the field after ${v} frames = ${secs(v)} s`).join(', ')}; outcome ${await d.A.r8(A.gBattleOutcome)}`);
  for (const e of both) {
    if (e === d.B && !process.env.PACE_DETAIL) continue; // B draws what A runs, a few frames behind
    const [n, menus, cats, texts] = (await e.lua(DUMP)).split('|');
    const rows = cats.split(';').map((s) => s.split('=')).map(([k, v]) => [k.split('/')[0], k.slice(k.indexOf('/') + 1).replace(/^command (\d+)$/, (_, c) => `command ${c} ${NAMES[c] ?? ''}`), Number(v)]);
    const sum = (key) => Object.entries(rows.reduce((o, r) => ((o[key(r)] = (o[key(r)] ?? 0) + r[2]), o), {})).sort((x, y) => y[1] - x[1]);
    console.log(`-- ${e.name}: ${n} frames, ${menus} turns. By part: ${sum((r) => r[0]).map(([k, v]) => `${k} ${v} (${secs(v)} s)`).join(', ')}`);
    for (const [k, v] of sum((r) => r[1])) if (v >= 30) console.log(`   ${String(v).padStart(6)} f ${secs(v).padStart(6)} s  ${k}   [${rows.filter((r) => r[1] === k).map((r) => `${r[0]} ${r[2]}`).join(', ')}]`);
    const list = texts ? texts.split(',').map((s) => s.split(':')) : [];
    console.log(`   ${list.length} texts; pages with a wait: ${list.filter((x) => Number(x[3]) > 0).length}`);
    if (process.env.PACE_DETAIL) for (const [at, id, ty, wa, held, ph] of list) console.log(`      ${at} ${ph} string ${id}: typed ${ty}, waited ${wa}, held ${held}`);
  }
} finally { await d.close(); }
