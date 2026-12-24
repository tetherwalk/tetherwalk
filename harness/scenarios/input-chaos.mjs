// SPDX-License-Identifier: GPL-3.0-or-later

// input-chaos: input chaos. Both players get seeded random input (single presses, mashes, held directions,
// direction + button combos, START at odd moments, idle gaps; different streams for A and B) for COOP_CHAOS_FRAMES frames in each of
// four situations, in this order (a warp to a route needs the home town's door): a town with NPCs (the home town), the START menu (START-heavy
// input, same town), the overworld (Route 101 / Route 1 grass: wild battles start on their own) and a battle (one is started whenever none runs).
// Asserts per phase: no emulator crash, no Lua error in either log, no softlock (the pair's screen signature, below, unchanged for
// FREEZE_FRAMES frames while input kept arriving) and, after the input stops and both settle, no shared flag or var that differs.
// Run: COOP_CHAOS_SEED=1 COOP_CHAOS_FRAMES=90000 [COOP_NET=80/30] node harness/run.mjs input-chaos   (about 4 x 2.5 min + 2 min; phases: COOP_CHAOS_PHASES=town,menu,overworld,battle)
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, inOverworld, givePokemon, walkIntoBattle, runFromBattle, setVar, setFlag } from '../lib/game.mjs';
import { look } from '../lib/bot.mjs';
import { story, sharedDiff, luaErrors } from '../lib/invariants.mjs';
import { route101Done } from './wild-pair-battle.mjs';
import { teleport } from '../lib/story-case.mjs';
import { PLACE, REC, sym } from '../lib/addr.mjs';
import { loadGame } from '../../tools/story-lib.mjs';
import { mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

export const title = 'input chaos: seeded random presses, mashes and holds on both players in the overworld, a town, a battle and the start menu: no crash, Lua error, softlock or desync';
export const unlocked = true;

// a phase ends after FRAMES frames (so a seed repeats the same input) or, as a safety, after SECS wall seconds
const SEED = Number(process.env.COOP_CHAOS_SEED ?? 1), FRAMES = Number(process.env.COOP_CHAOS_FRAMES ?? 90000), SECS = Number(process.env.COOP_CHAOS_SECS ?? 300);
const FREEZE_FRAMES = Number(process.env.COOP_CHAOS_FREEZE ?? 1800); // 30 s of game time with input arriving and nothing moving
const STEP = 2, SAMPLE = 60;
const PHASES = (process.env.COOP_CHAOS_PHASES ?? 'town,menu,overworld,battle').split(',');
const PALLET_OAK_VAR = 0x50; // VAR_MAP_SCENE_PALLET_TOWN_OAK - 0x4000 (FireRed-based games only)
const DIRS = [KEY.UP, KEY.DOWN, KEY.LEFT, KEY.RIGHT], BTNS = [KEY.A, KEY.B];

const rng = (seed) => { let s = seed >>> 0; return () => { s = (s + 0x6D2B79F5) >>> 0; let t = s; t = Math.imul(t ^ (t >>> 15), t | 1); t ^= t + Math.imul(t ^ (t >>> 7), t | 61); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; }; };

// One player's input: a queue of [mask, frames] segments refilled with a random action; `startW` = the weight of START among the actions
class Chaos {
  constructor(seed, startW) { this.r = rng(seed); this.startW = startW; this.q = []; this.mask = -1; this.n = 0; this.log = []; }
  pick(a) { return a[Math.floor(this.r() * a.length)]; }
  between(lo, hi) { return lo + Math.floor(this.r() * (hi - lo + 1)); }
  refill() {
    const r = this.r() * (100 + this.startW);
    if (r < 30) this.q.push([this.pick([...DIRS, ...BTNS]), this.between(2, 8)], [0, this.between(1, 10)]);             // a press
    else if (r < 50) { const a = this.pick(BTNS), b = this.pick([KEY.B, KEY.A, ...DIRS]); for (let i = 0, n = this.between(8, 30); i < n; i++) this.q.push([i & 1 ? b : a, 2]); } // a mash
    else if (r < 75) this.q.push([this.pick(DIRS), this.between(8, 90)]);                                                // a hold
    else if (r < 88) this.q.push([this.pick(DIRS) | this.pick(BTNS), this.between(4, 40)]);                              // a combo
    else if (r < 94) this.q.push([this.pick([KEY.L, KEY.R, KEY.SELECT]), this.between(2, 6)]);                           // rare keys (never SELECT with START)
    else if (r < 100) this.q.push([0, this.between(10, 120)]);                                                           // idle
    else this.q.push([KEY.START, this.between(2, 6)], [0, this.between(2, 20)], ...(this.r() < 0.6 ? [[this.pick([...DIRS, KEY.A, KEY.B]), this.between(2, 10)]] : [])); // START at an odd moment
  }
  // the mask to hold for the next STEP frames
  next() {
    while (this.q.length === 0 || this.q[0][1] <= 0) { if (this.q.length && this.q[0][1] <= 0) this.q.shift(); if (this.q.length === 0) this.refill(); }
    this.q[0][1] -= STEP; this.n++;
    return this.q[0][0];
  }
}

// both to the ROM's grass spot (the bench's own teleport: from any map, once each game is free)
const toGrass = async (d) => { if (!(await freeBoth(d))) { await dump(d, 'not free to teleport'); throw new Error(`NOT_FREE: the pair is not free to teleport: ${await where(d)}`); } const G = PLACE.grass; await teleport(d, d.B, G.group, G.map, G.x - 1, G.y); await teleport(d, d.A, G.group, G.map, G.x, G.y); await d.step(60); };

// The key that leaves the screen in `l`, round `i`. The order matters more than the keys: with a short fixed cycle (B, B, A) the A
// that follows a closed screen reopens it, for ever (START menu with the cursor on the Trainer Card: A opens it, B, B close it; a
// battle with the cursor on POKeMON: the same with the party), and the pair looks locked when only the bench is going round.
//   battle, action menu: the cursor to FIGHT (LEFT, UP), then A; battle, other: A
//   battle, move list: as other, but each time the list is found the cursor moves first: the game refuses a move with no PP (or disabled)
//     and reopens the list on the same slot, so A alone goes round for ever (2x2 grid; a key towards an empty slot does nothing)
//   party menu: B (a menu opened by choice), then, for a switch the battle forces, the next slot and its first option (SEND OUT)
//   anything else: B, with one A every 11 rounds for the screens only A leaves (time enough for B to close what that A opens)
const PARTY_WAY = [KEY.B, KEY.B, KEY.B, KEY.DOWN, KEY.A, KEY.A];
const MOVE_WAY = [[], [KEY.UP], [KEY.LEFT], [KEY.RIGHT], [KEY.DOWN]];
function wayOut(l, i, lists) {
  if (l.bmenu?.kind === 'move') return [...MOVE_WAY[lists % MOVE_WAY.length], KEY.A];
  if (l.bat) return l.bmenu?.kind === 'action' ? [KEY.LEFT, KEY.UP, KEY.A] : [KEY.A];
  if (l.party) return [PARTY_WAY[i % PARTY_WAY.length]];
  return [i % 11 === 10 ? KEY.A : KEY.B];
}

// In FireRed and LeafGreen L or R opens the game's help screen, which stops every other callback: memory still says "free on the map",
// but no code of the game or of ours runs, so a command stays unread. Our heartbeat is what tells; B closes the screen, a level at a time.
const beat = (e) => e.lua('return coop.client.box:u32("HEARTBEAT")');

// Both games to the overworld with the script stopped and the controls free (wayOut's keys; now and then RUN, which a trainer battle refuses)
export async function freeBoth(d, rounds = 400) {
  const lists = new Map(); // how many times each game was found on its move list
  for (let i = 0; i < rounds; i++) {
    if ((await look(d.A)).free && (await look(d.B)).free) {
      const was = [await beat(d.A), await beat(d.B)];
      await d.step(30);
      if ((await look(d.A)).free && (await look(d.B)).free) {
        const held = [];
        for (const [k, e] of [d.A, d.B].entries()) if (await beat(e) === was[k]) held.push(e);
        if (!held.length) return true;
        for (const e of held) {
          if (process.env.COOP_CHAOS_SHOTS) await e.shot(`${process.env.COOP_CHAOS_SHOTS}/input-chaos-held-${e.name}.png`).catch(() => {});
          await e.press(KEY.B, 4, 8);
        }
      }
    }
    for (const e of [d.A, d.B]) {
      const l = await look(e);
      if (l.free) continue; // a free player's A would talk to whoever is in front, its B do nothing
      if (l.bmenu?.kind === 'action' && i % 4 === 0) { await runFromBattle(e, { maxRounds: 1 }).catch(() => {}); continue; }
      const n = lists.get(e) ?? 0; if (l.bmenu?.kind === 'move') lists.set(e, n + 1);
      for (const k of wayOut(l, i, n)) await e.press(k, 4, 8);
    }
    await d.step(20);
  }
  return false;
}

const where = async (d) => {
  if (process.env.COOP_CHAOS_SHOTS) for (const e of [d.A, d.B]) await e.shot(`${process.env.COOP_CHAOS_SHOTS}/input-chaos-${e.name}.png`).catch(() => {});
  const f = async (e) => { const l = await look(e); return `${posStr(await pos(e))} party ${JSON.stringify(l.party)} bag ${l.bag} cb2 ${l.cb2.toString(16)} status ${l.status} lock ${l.lock} bat ${l.bat} bmenu ${JSON.stringify(l.bmenu)} menu ${JSON.stringify(l.menu)}`; }; return `A ${await f(d.A)} | B ${await f(d.B)}`;
};

// On a failure: what the mod holds in each game (the controls it holds and why, the lock-step requests, the waits, the pair battle,
// the leash), the field's lock and script, and the last mod log lines. Printed, and the whole logs written beside the job's files.
const HELD = `local c = coop.client
local function s(v) if type(v) ~= 'table' then return tostring(v) end local t = {} for k, x in pairs(v) do if type(x) ~= 'table' and type(x) ~= 'function' then t[#t + 1] = tostring(k) .. '=' .. tostring(x) end end return '{' .. table.concat(t, ',') .. '}' end
local function q(f) local ok, r = pcall(f) return ok and s(r) or ('err:' .. tostring(r)) end
local out = {}
for _, k in ipairs({ 'holding', 'ls_out', 'ls_in', 'ls_pend', 'ls_again', 'wait', 'scene', 'follow', 'follow_in', 'lead', 'free', 'pending', 'bp', 'lend', 'leash_said', 'rbf', 'cont', 'real_gate', 'in_room', 'pb_request', 'pb_release', 'pb_continue' }) do out[#out + 1] = k .. '=' .. s(c[k]) end
out[#out + 1] = 'lend_holds=' .. q(function() return c:_lend_holds() end)
out[#out + 1] = 'rc_holds=' .. q(function() return c:_rc_holds() end)
out[#out + 1] = 'pair=' .. q(function() return c.pair and c.pair.state end)
out[#out + 1] = 'box_idle=' .. q(function() return c.box:idle() end)
return (table.concat(out, ' '):gsub('[\\r\\n]', ' '))`;
async function dump(d, why) {
  const dir = process.env.COOP_CHAOS_DUMP;
  console.log(`  DUMP (${why}): ${await where(d)}`);
  for (const e of [d.A, d.B]) {
    const l = await look(e);
    console.log(`  DUMP ${e.name}: cb2 ${l.cb2.toString(16)} status ${l.status} lock ${l.lock} pc ${l.pc?.toString(16)} txt ${l.txt} | ${await e.lua(HELD).catch((x) => `lua failed: ${x.message}`)}`);
    // the cut of a pair battle (PB_ABORT, battle-lock attempt 2): the mailbox flags and gMain's first words now and 30 frames later
    const mb = () => e.lua(`local b = coop.client.box local p = coop.client.pair return string.format("PB_ABORT=%s VL_ACTIVE=%s state=%s aborting=%s locked=%s", tostring(b:u8("PB_ABORT")), tostring(b:u8("VL_ACTIVE")), tostring(p.state), tostring(p.aborting), tostring(p.locked))`).catch((x) => `lua failed: ${x.message}`);
    const gm = async () => { const w = []; for (let o = 0; o < 0x30; o += 4) w.push((await e.r32(A.gMain + o)).toString(16)); return w.join(' '); };
    const ex = async () => `outcome ${(await e.r8(A.gBattleOutcome)).toString(16)} fieldCb ${(await e.r32(A.gFieldCallback)).toString(16)} mainState ${(await e.r8(A.gMain + 0x438)).toString(16)}`;
    const cbs = async () => { const w = []; for (let i = 0; i < 8; i++) { w.push((await e.r32(A.gMain + 4)).toString(16)); await d.step(1); } return w.join(' '); };
    console.log(`    [${e.name}] extra: ${await ex()} | cb2 per frame ${await cbs()}`);
    const m0 = `${await mb()} | gMain ${await gm()}`;
    await d.step(30);
    const regs = async () => { const r = []; for (let i = 0; i < 6; i++) { r.push(await e.lua('local r = {} for _, n in ipairs({"pc","lr","sp"}) do r[#r + 1] = n .. "=" .. string.format("%08x", emu:readRegister(n)) end return table.concat(r, " ")').catch(() => 'regs unavailable')); await d.step(3); } return r.join(' ; '); };
    console.log(`    [${e.name}] regs: ${await regs()}`);
    // does the cb2 still run? pair_abort's first statement clears VL_ACTIVE: set it, run 2 frames, read it back (only when a cut was made)
    if (await e.lua('return tostring(coop.client.box:u8("PB_ABORT") == 2)').catch(() => 'false') === 'true') {
      const probe = async () => { await e.lua('coop.client.box:set_u8("VL_ACTIVE", 1)'); await d.step(2); return e.lua('return tostring(coop.client.box:u8("VL_ACTIVE"))'); };
      const v1 = await probe(), v2 = await probe();
      await e.lua('coop.client.box:set_u8("VL_ACTIVE", 0)');
      console.log(`    [${e.name}] probe: VL_ACTIVE set to 1 reads back ${v1} / ${v2} after 2 frames (0 = the cb2 ran and cleared it)`);
    }
    // the stack of the main context (the interrupt handler runs on it): the return addresses above sp name the call chain the game is stuck in
    if (await e.lua('return tostring(coop.client.box:u8("PB_ABORT") == 2)').catch(() => 'false') === 'true') {
      const st = await e.lua('local sp = emu:readRegister("sp") local t = {} for i = 0, 95 do local v = emu:read32(sp + i * 4) if v >> 25 == 4 then t[#t + 1] = string.format("%d:%08x", i, v) end end return table.concat(t, " ")').catch((x) => `failed ${x.message}`);
      console.log(`    [${e.name}] stack: ${st}`);
    }
    // does pair_abort run every frame? clear gBattleOutcome (its 4 is what it writes), run 2 frames, read it back; then hand the game back to the field by hand
    if (await e.lua('return tostring(coop.client.box:u8("PB_ABORT") == 2)').catch(() => 'false') === 'true') {
      await e.lua(`emu:write8(${A.gBattleOutcome}, 0)`); await d.step(2);
      console.log(`    [${e.name}] sentinel: gBattleOutcome cleared reads back ${(await e.r8(A.gBattleOutcome)).toString(16)} after 2 frames (4 = pair_abort ran again)`);
      await e.lua(`emu:write32(${A.gMain + 4}, ${A.CB2_ReturnToField})`); await d.step(120);
      console.log(`    [${e.name}] forced ReturnToField: cb2 ${(await e.r32(A.gMain + 4)).toString(16)} ${await e.lua('return tostring(coop.client.pair.state)')}`);
    }
    console.log(`    [${e.name}] cut: ${m0} || +30 frames: ${await mb()} | gMain ${await gm()}`);
    const mod = e.logs.filter((x) => !x.startsWith('__EVAL__'));
    for (const x of mod.slice(-30)) console.log(`    [${e.name}] ${x.slice(0, 220)}`);
    if (dir) { mkdirSync(dir, { recursive: true }); writeFileSync(join(dir, `input-chaos-${e.name}.log`), mod.join('\n')); }
  }
}

// COOP_CHAOS_TRACE=1: every lock-step message ("z*") sent and received, and every scene start, with the frame and the requests held
const TRACE = `local c = coop.client
local function rq(o) return o and (tostring(o.s) .. '/' .. tostring(o.state)) or '-' end
local function held(self) return ' f=' .. tostring(self.frame) .. ' out=' .. rq(self.ls_out) .. ' in=' .. rq(self.ls_in) end
local send = c.send
c.send = function(self, msg, ...) if type(msg) == 'table' and type(msg.t) == 'string' and msg.t:sub(1, 1) == 'z' then self.env.log('TRACE send ' .. msg.t .. ' s=' .. tostring(msg.s) .. held(self)) end return send(self, msg, ...) end
local on = c._on_ls
c._on_ls = function(self, t, msg, from) self.env.log('TRACE recv ' .. t .. ' s=' .. tostring(msg.s) .. held(self)) return on(self, t, msg, from) end
local req = c._on_ls_request
c._on_ls_request = function(self, msg, from) self.env.log('TRACE recv zq s=' .. tostring(msg.s) .. held(self)) return req(self, msg, from) end
local st = c._ls_started
c._ls_started = function(self, p) self.env.log('TRACE started ' .. tostring(p.side) .. ' s=' .. tostring(p.ls and p.ls.s) .. ' result=' .. tostring(self.box:u8('CMD_RESULT')) .. held(self)) return st(self, p) end
-- battle-lock attempt 3: every Lua write of the virtual cable's switch and of the cut, with the frame, the pair state and the Lua caller
local B = getmetatable(c.box).__index
local set8 = B.set_u8
B.set_u8 = function(self, k, v) if k == 'VL_ACTIVE' or k == 'PB_ABORT' then c.env.log('TRACE set ' .. k .. '=' .. tostring(v) .. ' frame=' .. tostring(emu:currentFrame()) .. ' cb2=' .. string.format('%x', self.mem.read32(${A.gMain} + 4)) .. ' pair=' .. tostring(c.pair and c.pair.state) .. ' at ' .. (function() local w = {} for l = 2, 6 do local i = debug.getinfo(l, 'Sl') if not i then break end w[#w + 1] = i.short_src:match('[^/]*$') .. ':' .. tostring(i.currentline) end return table.concat(w, ' < ') end)()) end return set8(self, k, v) end
return 'ok'`;

let TASKS = null;
// everything one game shows that moves when the player gets anywhere: screen, script pointer, tasks (menus), battle HP and link counters, text printer
async function sig(e) {
  const l = await look(e), p = await pos(e);
  TASKS ??= sym('gTasks');
  const t = await e.rr(TASKS, 16 * 0x28);
  let h = 0;
  for (let i = 0; i < 16; i++) if (t[i * 0x28 + 4]) for (const b of [...t.subarray(i * 0x28, i * 0x28 + 4), t[i * 0x28 + 8], t[i * 0x28 + 9]]) h = (Math.imul(h, 31) + b) | 0;
  return JSON.stringify([l.cb2, l.status, l.lock, l.pc, l.txt, l.menu, l.bat, l.bmenu, l.party, l.bag, h, p && [p.group, p.map, p.x, p.y]]);
}

export default async function (t, states) {
  const g = loadGame(REC.id);
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  d.quiet = true;
  const fromA = d.A.logs.length, fromB = d.B.logs.length;
  try {
    // no more max HP than a level 41 Pokémon has: at a level up the engine adds the difference to the HP, and from 120 to 83 a
    // Pokémon with few HP left goes below 0 (65,514), which no attack ends
    for (const e of [d.A, d.B]) { await givePokemon(e, { level: 40, exp: 64000, hp: 80, stat: 80 }); await route101Done(e); }
    // FireRed-based games: the opening story is settled before the chaos, as route101Done settles Emerald's. Left open, random
    // input walks into Oak's north-exit trigger in Pallet Town (PalletTown_EventScript_OakTrigger*), both follow Oak to his lab and
    // one picks a starter: that player parks at the shared pick ("Waiting for Player 2's choice...", a designed wait with no
    // timeout) while random input never makes the other pick, and the phase ends NOT_FREE.
    // VAR_MAP_SCENE_PALLET_TOWN_OAK (0x4050) 1 is the value Oak's walk leaves (pret pokefirered PalletTown/scripts.inc); the lab
    // as frlg-story-after-starters leaves it (the rival beaten).
    if (PLACE.lab) for (const e of [d.A, d.B]) { await setVar(e, PALLET_OAK_VAR, 1); await setVar(e, PLACE.lab.scene, PLACE.lab.beaten); await setFlag(e, PLACE.lab.beatenFlag); }
    // Emerald: Birch's bag on Route 101 (Route101_EventScript_BirchsBag) stays interactive with the grass var set; random A presses open
    // the whole rescue (starter pick, scripted battle) and the town phase ends NOT_FREE in it. Hidden like the
    // game hides it once the starter is taken: FLAG_HIDE_ROUTE_101_BIRCH_STARTERS_BAG (storyscan 0x2bc).
    if (!PLACE.lab && PLACE.grass.done) for (const e of [d.A, d.B]) await setFlag(e, 0x2bc);
    await d.connect(); await d.step(120);
    if (process.env.COOP_CHAOS_TRACE) for (const e of [d.A, d.B]) await e.lua(TRACE);
    t.note(`seed ${SEED}, ${FRAMES} frames (at most ${SECS} s) per phase, phases ${PHASES}, freeze limit ${FREEZE_FRAMES} frames, net ${process.env.COOP_NET ?? '0'}`);
    const totals = { frames: 0, A: 0, B: 0 };
    let phaseNo = 0;
    for (const phase of PHASES) {
      phaseNo++;
      const seed = SEED * 1000 + ['town', 'menu', 'overworld', 'battle'].indexOf(phase) + 1;
      const startW = phase === 'menu' ? 120 : 6;
      const P = [new Chaos(seed * 2, startW), new Chaos(seed * 2 + 1, startW)]; // a stream of its own per player
      // where the phase happens
      if (phase === 'overworld' || phase === 'battle') await toGrass(d);
      // COOP_CHAOS_AT=group:map:x:y (a repro aid): the phase starts there instead (A on the tile, B one to the right)
      else if (process.env.COOP_CHAOS_AT) { const [g, m, x, y] = process.env.COOP_CHAOS_AT.split(':').map(Number); if (!(await freeBoth(d))) throw new Error('NOT_FREE before COOP_CHAOS_AT'); await teleport(d, d.B, g, m, x + 1, y); await teleport(d, d.A, g, m, x, y); await d.step(60); }
      const t0 = Date.now(), f0 = totals.frames;
      let offOw = 0, samples = 0, lastSig = null, since = 0, maxFrozen = 0, frozenAt = -1, fails = [], battles = 0, lastPos = '';
      const seen = new Set();
      while (totals.frames - f0 < FRAMES && (Date.now() - t0) / 1000 < SECS) {
        const masks = P.map((c) => c.next());
        await Promise.all([d.A.keys(masks[0]), d.B.keys(masks[1])]);
        await d.step(STEP);
        totals.frames += STEP;
        if (d.A.crashed || d.B.crashed) { fails.push(`GAME_CRASH:${d.A.crashed ? 'A' : 'B'} at frame ${totals.frames}`); break; }
        if (totals.frames % SAMPLE !== 0) continue;
        samples++; if (!(await inOverworld(d.A)) || !(await inOverworld(d.B))) offOw++;
        const s = (await sig(d.A)) + (await sig(d.B));
        if (s === lastSig) { since += SAMPLE; if (since > maxFrozen) maxFrozen = since; if (since >= FREEZE_FRAMES && frozenAt < 0) { frozenAt = totals.frames; fails.push(`SOFTLOCK at frame ${totals.frames}: the pair's screens unchanged for ${since} frames: A ${posStr(await pos(d.A))} B ${posStr(await pos(d.B))} sig ${s.slice(0, 200)} | ${await where(d)}`); await dump(d, `${phase} softlock`); break; } }
        else { lastSig = s; since = 0; }
        const errs = [...luaErrors(d.A, fromA), ...luaErrors(d.B, fromB)];
        if (errs.length) { fails.push(`LUA_ERROR at frame ${totals.frames}: ${errs[0].slice(0, 200)}`); break; }
        // the battle phase: a wild battle is started (by scripted walking, A only) whenever the pair is back in the overworld and free
        if (phase === 'battle' && totals.frames % 600 === 0 && (await inOverworld(d.A)) && (await inOverworld(d.B))) {
          await Promise.all([d.A.keys(0), d.B.keys(0)]);
          const G = PLACE.grass;
          if ((await pos(d.A)).map !== G.map) await toGrass(d);
          if (await walkIntoBattle(d.A, { maxLegs: 30 })) battles++;
          totals.frames += 400;
        }
        const here = `${(await pos(d.A))?.map}`; if (here !== lastPos) { seen.add(here); lastPos = here; }
      }
      // input stops: B (and now and then A) is pressed until both games are free, then the shared flags and vars must agree
      await Promise.all([d.A.keys(0), d.B.keys(0)]);
      if (!fails.length) {
        if (!(await freeBoth(d))) { fails.push(`NOT_FREE: the pair did not get control back after the input stopped: ${await where(d)}`); await dump(d, `${phase} not free`); }
        await d.step(600);
        const diff = sharedDiff(g, await story(d.A), await story(d.B));
        if (diff.length) fails.push(`${diff.slice(0, 8).join(' ')}${diff.length > 8 ? ` (+${diff.length - 8})` : ''} after the settle`);
        const errs = [...luaErrors(d.A, fromA), ...luaErrors(d.B, fromB)];
        if (errs.length) fails.push(`LUA_ERROR: ${errs[0].slice(0, 200)}`);
        if (d.A.crashed || d.B.crashed) fails.push('GAME_CRASH after the phase');
      }
      if (process.env.COOP_CHAOS_TRACE && process.env.COOP_CHAOS_DUMP && !fails.length) for (const e of [d.A, d.B]) { mkdirSync(process.env.COOP_CHAOS_DUMP, { recursive: true }); writeFileSync(join(process.env.COOP_CHAOS_DUMP, `input-chaos-${e.name}.log`), e.logs.filter((x) => !x.startsWith('__EVAL__')).join('\n')); }
      const frames = totals.frames - f0;
      t.check(`${phase}: ${frames} frames (${((Date.now() - t0) / 1000).toFixed(0)} s), ${P[0].n + P[1].n} input steps, longest frozen stretch ${maxFrozen} frames, ${battles} battles started, ${Math.round(100 * offOw / Math.max(1, samples))}% of samples with a player off the overworld (battle or full-screen menu), ${seen.size} maps seen: no crash, Lua error, softlock or flag diff`,
        fails.length === 0, `${fails.join(' | ')} | repro: COOP_CHAOS_SEED=${SEED} COOP_CHAOS_FRAMES=${FRAMES} COOP_CHAOS_PHASES=${PHASES.slice(0, phaseNo)} COOP_NET=${process.env.COOP_NET ?? ''} node harness/run.mjs input-chaos`);
      if (fails.some((f) => /^(GAME_CRASH|SOFTLOCK|LUA_ERROR)/.test(f))) break; // the pair is not worth more input
      if (phase === 'battle') await runFromBattle(d.A).catch(() => {});
    }
    t.note(`total ${totals.frames} frames (${(totals.frames / 3600).toFixed(1)} min of game time)`);
  } finally { await d.close(); }
}
