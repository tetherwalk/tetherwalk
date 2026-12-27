// SPDX-License-Identifier: GPL-3.0-or-later

// trio-reserve-replaces-fighter: the reserve replaces a beaten fighter. Three emulator hosts in one trio room
// (seats 0, 1, 2) on the trainer's route (PLACE.trainer), as trio-reserve-trainer-battle: A walks into his sight, the three press X in the order A, B, C,
// A (link id 0, battler 0) and B (battler 2) fight, C is the reserve and lends its two (slots 2 and 5). When a fighter's own two are
// down the reserve takes its place: the beaten fighter's game asks C (`bc`) and plays what C answers (`bk`). Runs:
//   (1) A's two are weak, B's only Growl: A is beaten first, C sends one out, uses its second move, switches to its other one and
//       wins; the requests show the move's PP spent and the switch on the field
//   (2) A's and B's are all weak: both fighters are beaten, the claim stays the first one's, C wins alone
//   (3) as (1), C's connection drops while a choice waits: A and B see "away", the battle waits past the stuck cut (no abort, no
//       time limit), C rejoins, gets the same choice again and wins
//   (4) as (1), C quits while a choice waits: the beaten fighter (A) commands C's Pokémon itself and wins
//   (5) everybody weak: a loss after the replacement, all three to their healing point (FireRed: annotated, trio-reserve-trainer-battle's known issue)
//   (6) B's two are weak, A's only Growl: B (the slave) is beaten first, the master's claim reaches B's game (`rf`), B's game parks
//       battler 2 and asks C, C's move is played and C wins
//   (7) as (1), C has Potions in its own bag; its first action is a Potion on the Pokémon on the field ({ a = "item", i, p }):
//       the engine's native bag path runs it in the beaten fighter's game, the Pokémon's HP goes up and C's bag loses one Potion
//   (8) as (7), but the item is an Antidote on a healthy Pokémon: the native effect refuses it, C's bag keeps it, C is asked
//       again (`bad`) and plays on
//   (9) as (7), one of C's two is fainted (it stays on the bench); C's first action is a Revive on it: the engine's native
//       revive path runs in the beaten fighter's game, the Pokémon's HP becomes half its maximum and C's bag loses one Revive
//   (10) as (9), but the Revive is aimed at the Pokémon on the field, which stands (no fainted target): it is refused, C's bag
//       keeps it, C is asked again (`bad`) and plays on
// On the expansion builds the stub has no reserve_ctrl (lib/coop_reserve.lua RC_CAN): there the beaten fighter commands (not run).
// Self-contained: it builds its hosts from Duo and Emu (as trio-peers-core to trio-reserve-trainer-battle).
export const unlocked = true;
import { Emu, KEY, LUA_MAIN } from '../lib/emu.mjs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { A as SYM, pos, posStr, givePokemon, giveItem, bagCount, flag, inOverworld, PLAYER_PARTY, MON, battleMons } from '../lib/game.mjs';
import { PLACE, FAMILY, fn, sym } from '../lib/addr.mjs';

export const title = 'The reserve takes a beaten fighter\'s place: its moves, switch and Pokémon are played; it may drop, rejoin or quit';

const T = PLACE.trainer;
const ONLY = process.env.TRIO_RESERVE_REPLACES_FIGHTER_ONLY; // a debugging aid: TRIO_RESERVE_REPLACES_FIGHTER_ONLY=3 runs case (3) alone; TRIO_RESERVE_REPLACES_FIGHTER_DEBUG=1 adds the controllers to
// each check's detail and traces case (1) every 30 rounds
const run = (n) => !ONLY || ONLY.split(',').includes(String(n));
const STATUS = SYM.sGlobalScriptContextStatus;
export const lua = (e, x) => e.lua(`return tostring(${x})`);
const running = async (e) => (await e.r8(STATUS)) !== 2;
const synced = async (es) => { for (const e of es) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };
export const pairState = (e) => lua(e, 'coop.client.pair.state');
export const aborting = async (e) => (await lua(e, 'coop.client.pair.aborting')) === 'true';
const hasPick = async (e) => (await lua(e, 'coop.client.bp ~= nil')) === 'true';
const lendState = (e) => lua(e, 'coop.client.lend and coop.client.lend.state');
export const present = (e, s) => lua(e, `coop.client.peers[${s}].present`);
export const box = (e, k) => lua(e, `coop.client.box:u8("${k}")`).then(Number);
export const hold = (e) => lua(e, 'coop.client:trio_view().hold').then(Number);
export const gone = async (e) => (await lua(e, 'coop.client.rc and coop.client.rc.gone')) === 'true';
async function route(d, who, steps) { let p; for (const [dir, n] of steps) p = await d.walk(who, dir, n); return p; }

// the request waiting on C (its command card), reduced: kind, the field one and its moves, the foes standing
export async function request(C) {
  const s = await C.lua(`local r = coop.client.rc_req
    if not r then return "null" end
    local ms = {}
    for _, x in ipairs(r.mons or {}) do
      local pp = {}
      for _, mv in ipairs(x.moves or {}) do pp[#pp + 1] = mv.pp end
      ms[#ms + 1] = { slot = x.slot, hp = x.hp, max = x.max, field = x.field == true, pp = pp }
    end
    local fs = {}
    for _, f in ipairs(r.foes or {}) do if (f.hp or 0) > 0 then fs[#fs + 1] = f.b end end
    return require("lib.json").encode({ kind = r.kind, q = r.q, from = r.from, cant = r.cant == true, bad = r.bad == true, mons = ms, foes = fs })`);
  return s && s !== 'null' ? JSON.parse(s) : null;
}
const choose = (C, c) => lua(C, `coop.reserve_choose(${c})`);

export const TANK = { level: 50, exp: 117360, hp: 250, stat: 300, moves: [[45, 40]], ...(PLACE.pair?.tank ?? {}) }; // Growl only: B stands and deals no damage
export const STRONG = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[1, 35], [33, 35]], ...(PLACE.pair?.strong ?? {}) };
export const WEAK = { level: 2, exp: 8, hp: 1, stat: 1, moves: [[1, 35]] };
// Case 5 needs a loss whatever the dice say: a party that deals no damage (Growl, Tail Whip). With Tackle the reserve could win alone.
const HARMLESS = { ...WEAK, moves: [[45, 40], [39, 30]] };
const MOVE = 1; // the reserve's choice: its second move (Tackle), never the first, so the PP shows which one was played
const PARTY_MENU = sym('gPartyMenu'), CB2_PARTY_MENU = fn('CB2_UpdatePartyMenu'); // bench only: the cursor's slot at +9 (as ko-own-half)

export async function start(states, { a, b, c }) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  d.C = await Emu.start({ name: 'C', scripts: [LUA_MAIN] });
  d.ports.set(d.C, await d.net.portFor(d.C));
  await d.C.load(states.route102);
  await checkpointsOn(d.C);
  await d.C.lua('coop.client:set_rule("dialogue", "either")');
  await d.C.lua('require("lib.partner").APART = false; return "ok"');
  await d.C.lua('require("lib.coop").FOURTH_CARD = false; return "ok"');
  await d.step(30);
  const { A, B, C } = d;
  await A.lua(`coop.host("127.0.0.1", ${d.ports.get(A)}, 3)`);
  if ((await d.until(async () => (await lua(A, 'coop.client.room')) !== 'nil', { max: 300 })) < 0) throw new Error('A gets no trio room code');
  const code = await lua(A, 'coop.client.room');
  await B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(B)})`);
  await d.step(60);
  await C.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(C)})`);
  if ((await d.until(() => synced(d.all), { max: 1200 })) < 0) throw new Error('the three are not together');
  const idle = await d.until(async () => { for (const e of d.all) if ((await running(e)) || (await e.r8(SYM.sLockFieldControls)) !== 0) return false; return true; }, { max: 600 });
  if (idle < 0) throw new Error('the three games do not come free after the join');
  await d.step(30);
  // two of each fighter's own (so C's go into slots 2 and 5); C's two differ in HP
  for (const [e, m] of [[A, a], [B, b]]) { await givePokemon(e, { ...m, slot: 0, count: 2 }); await givePokemon(e, { ...m, slot: 1, count: 2 }); }
  await givePokemon(C, { ...c, slot: 0, count: 2 });
  await givePokemon(C, { ...c, hp: Math.max(1, c.hp - 1), slot: 1, count: 2 });
  await d.step(60);
  return d;
}

// Why a seat has no place on the card: the card as this game holds it and every term of the mod's "free for a pair battle"
// (lib/coop/pair_battle.lua Coop:_free_for_pair), read at the moment the join fails.
export const PICK_WHY = `local c = coop.client
  local m, A, bp, s = c.env.mem, require("data.symbols").addr, c.bp, c.trade.s
  local hold = {}
  for k, v in pairs(bp and bp.hold or {}) do if v then hold[#hold + 1] = k end end
  table.sort(hold)
  local bad = {}
  for k, p in pairs(c.peers or {}) do bad[#bad + 1] = k .. ":" .. tostring(p.present) .. "/" .. tostring(p.bad) end
  table.sort(bad)
  -- the script the game is in: struct ScriptContext { stackDepth u8, mode u8, comparisonResult u8, nativePtr +4, scriptPtr +8 }
  local X = A.sGlobalScriptContext
  local at, text = m.read32(X + 8), {}
  local bytes = {}
  if at >= 0x02000000 and at < 0x0A000000 then for k = -8, 7 do bytes[#bytes + 1] = string.format("%02x", m.read8(at + k)) end end
  for k = 0, 39 do local ch = m.read8(A.gStringVar4 + k); if ch == 0xFF then break end; text[#text + 1] = string.format("%02x", ch) end
  local o = { ctx = string.format("mode %d native %08x at %08x [%s] talked %d", m.read8(X + 1), m.read32(X + 4), at, table.concat(bytes, " "),
      m.read16(require("lib.names")("gSpecialVar_LastTalked"))), text4 = table.concat(text, " "), scene = c.scene and c.scene.sid, seat = c.seat, card = bp ~= nil, ch = bp and bp.ch, hold = table.concat(hold, ","),
    q = bp and table.concat(bp.q, ","), go = bp and bp.go, began = bp and bp.began, ready_sent = bp and bp.ready_sent,
    hold_me = bp and bp.hold_me, overworld = c.save:overworld(), paused = c:_paused(),
    installed = require("lib.loader").installed(c.env), pair_busy = c.pair:busy(), pb_request = not not c.pb_request,
    pb_fallback = not not c.pb_fallback, trade_busy = c.trade:busy(), trade_kind = s and tostring(s.kind or s.role),
    replaying = c.trade:replaying(), PB_REQ = c.box:u8("PB_REQ"), WB_REQ = c.box:u8("WB_REQ"),
    lock = m.read8(A.sLockFieldControls), holding = c.holding, script = m.read8(A.sGlobalScriptContextStatus),
    partner_ok = c:_partner_ok(), synced = c:_synced(), ingame = c.ingame, must_reload = c.must_reload, peers = table.concat(bad, " ") }
  return require("lib.json").encode(o)`;
const whyNoCard = async (t, d) => { for (const e of d.all) t.note(`${e.name} card: ${await e.lua(PICK_WHY)}`); };

// The relay orders the presses as they reach it, and a slow link can bring a later one in first. The next press waits until this
// one's echo is back in the presser's own game, so the order on the card is the order pressed here
export const queued = (d, e) => d.until(async () => (await e.lua(`local c = coop.client
  for _, s in ipairs(c.bp and c.bp.q or {}) do if s == c.seat then return "true" end end
  return tostring(c.bp == nil)`)) === 'true', { max: 600 });

export async function toBattle(t, d, n) {
  const { A, B, C } = d;
  if ((await lua(A, 'coop.client.RC_CAN()')) !== 'true') {
    t.note('the stub has no reserve_ctrl on this build: the beaten fighter commands');
    return -2;
  }
  await route(d, A, T.sight);
  for (let i = 0; i < 80 && !(await hasPick(A)); i++) { await A.press(KEY.A, 4, 4); await d.step(14); }
  const open = await d.until(async () => (await hasPick(A)) && (await hasPick(B)) && (await hasPick(C))
    && (await lua(A, '#coop.client:pick_view().hold')) === '3', { max: 900 });
  t.check(`(${n}) A is challenged: the card is open in the three games`, open >= 0, `${open} frames`);
  if (open < 0) await whyNoCard(t, d);
  for (const e of [A, B, C]) {
    const r = await lua(e, 'coop.client:pick_join()');
    if (r !== 'true') {
      await whyNoCard(t, d);
      throw new Error(`${e.name}'s pick_join gave ${r}`);
    }
    await queued(d, e);
    await d.step(40);
  }
  const began = await d.until(async () => (await pairState(A)) === 'battle' && (await pairState(B)) === 'battle', { max: 1500 });
  t.check(`(${n}) A and B fight, C's two are lent and the reserve bits are on (XF_TRIO, XF_RC)`, began >= 0 && (await lendState(C)) === 'out'
    && ((await box(A, 'XFLAGS')) & 48) === 48 && ((await box(B, 'XFLAGS')) & 48) === 48,
    `${began} frames; C lend ${await lendState(C)}; XFLAGS ${await box(A, 'XFLAGS')}/${await box(B, 'XFLAGS')}`);
  return began;
}

// A fighter's own Pokémon fainted and its party screen asks for the next one: the cursor walks to each slot (as trio-reserve-trainer-battle)
const inBattle = async (e) => (await lua(e, 'coop.client.bb_key or "off"')).startsWith('on');
const tap = async (d, e, key, wait) => { await e.keys(key); await d.step(4); await e.keys(0); await d.step(wait); };
async function sendNext(d, e) {
  const tried = new Set();
  await d.step(120);
  for (let k = 0; k < 24 && (await e.r32(SYM.gMain + 4)) === CB2_PARTY_MENU; k++) {
    const slot = await e.r8(PARTY_MENU + 9);
    if (slot < 6 && !tried.has(slot)) {
      tried.add(slot);
      await tap(d, e, KEY.A, 40);
      await tap(d, e, KEY.A, 120);
      if ((await e.r32(SYM.gMain + 4)) === CB2_PARTY_MENU) { await tap(d, e, KEY.B, 40); }
    } else {
      await tap(d, e, KEY[PLACE.partyNext ?? 'DOWN'], 20);
      // the cursor did not move (seen on Radical Red's screen): B closes what is open, DOWN walks the list on
      if ((await e.r8(PARTY_MENU + 9)) === slot) { await tap(d, e, KEY.B, 40); await tap(d, e, KEY.DOWN, 20); }
    }
  }
}

// the fighters press A until both are back in the world; tick runs every round (the reserve's answers, the case's checks)
// (max: Emerald ends case 1 near round 1050; FireRed, slower per turn, near twice that; French LeafGreen near 3960: its text timing
// draws other foe AI rolls, the foes wear B's TANK down instead of A's WEAK and the reserve only steps in near round 2910.
// TRIO_RESERVE_REPLACES_FIGHTER_MAX overrides it for a debug run)
export async function fight(d, fighters, tick, max = Number(process.env.TRIO_RESERVE_REPLACES_FIGHTER_MAX) || 6000) {
  const back = new Map();
  for (let i = 0; i < max && ![...fighters].every((e) => back.get(e)); i++) {
    if (tick && (await tick()) === 'stop') return false;
    for (const e of fighters) {
      back.set(e, await inOverworld(e));
      if (!back.get(e) && (await e.r32(SYM.gMain + 4)) === CB2_PARTY_MENU && (await inBattle(e))) { await sendNext(d, e); continue; }
      await e.keys(back.get(e) ? 0 : KEY.A);
    }
    await d.step(4);
    for (const e of fighters) await e.keys(0);
    await d.step(14);
  }
  return [...fighters].every((e) => back.get(e));
}

// After the battle the pair stays busy while its own steps run: the post-battle evolution of a Pokémon that levelled up waits for the
// trainer's script to end, then plays the native scene (lib/pair.lua _pump_evolve), and the reserve's mailbox fields are cleared only
// once the pair is idle (lib/coop_reserve.lua _rc_end). A fighter that is busy (a scene, a script, locked controls) gets A pressed;
// one free in the world gets nothing (A there would talk to the trainer again). Returns the rounds used, or -1.
export async function settle(d, fighters, max = 600) {
  for (let i = 0; i < max; i++) {
    let idle = true;
    for (const e of fighters) {
      if ((await pairState(e)) === 'nil') continue;
      idle = false;
      const busy = !(await inOverworld(e)) || (await e.r8(SYM.sGlobalScriptContextStatus)) !== 2 || (await e.r8(SYM.sLockFieldControls)) !== 0;
      await e.keys(busy ? KEY.A : 0);
    }
    if (idle) return i;
    await d.step(4);
    for (const e of fighters) await e.keys(0);
    await d.step(14);
  }
  return -1;
}

// The reserve's player: the first request is the replacement (the Pokémon in slot 2 if it can, else 5), each action is the second
// move at the first foe standing, and once (switch) a switch to its other one. Everything asked and answered goes to the log.
export function reservePlayer(C, { switchOnce = false, item = 0, revive = 0 } = {}) {
  const p = { log: [], switched: false, moved: 0, used: null };
  p.serve = async () => {
    const r = await request(C);
    if (!r) return null;
    const field = r.mons.find((m) => m.field);
    const other = r.mons.find((m) => !m.field && m.hp > 0);
    const k = (field?.pp[MOVE] ?? 0) > 0 ? MOVE : 0; // a Pokémon with one move uses that one
    let c = null;
    if (r.kind === 'mon') c = other && `{ p = ${other.slot} }`;
    else if (r.kind === 'move') c = `{ m = ${k}, tg = ${r.foes[0] ?? 1} }`;
    else if (r.kind === 'action') {
      const down = r.mons.find((m) => !m.field && m.hp === 0);
      if (item && revive && !p.used && field && !r.bad && (revive === 1 ? down : true)) { // revive 1: on the fainted one; 2: on the one that stands
        const tg = revive === 1 ? down : field;
        c = `{ a = "item", i = ${item}, p = ${tg.slot} }`; p.used = { hp: tg.hp, slot: tg.slot, q: r.q, max: tg.max };
      } else if (item && !revive && !p.used && field && !r.bad) { c = `{ a = "item", i = ${item}, p = ${field.slot} }`; p.used = { hp: field.hp, slot: field.slot, q: r.q }; }
      else if (switchOnce && !p.switched && p.moved > 0 && other && !r.cant) { c = `{ a = "switch", p = ${other.slot} }`; p.switched = other.slot; }
      else { c = `{ a = "move", m = ${k}, tg = ${r.foes[0] ?? 1} }`; p.moved++; }
    }
    if (r.bad && p.used) p.sawBad = true;
    if (process.env.TRIO_RESERVE_REPLACES_FIGHTER_DEBUG) console.log('REQ', r.kind, JSON.stringify(r.mons.map((m) => [m.slot, m.hp, m.max, m.field])), c);
    p.log.push({ ...r, field: field?.slot, answer: c });
    if (c) p.ok = await choose(C, c);
    return r;
  };
  return p;
}
// where the battle stands, for a check's detail: each fighter's pair state, callback and battle outcome, and C's request
async function where(d) {
  const out = [];
  for (const e of [d.A, d.B]) out.push(`${e.name} ${await pairState(e)} cb2 ${(await e.r32(SYM.gMain + 4)).toString(16)} out ${await e.r8(SYM.gBattleOutcome)} rf ${await box(e, 'RESERVE_FOR')} rcb ${await box(e, 'RC_B')} kind ${await box(e, 'RC_KIND')}`);
  if (process.env.TRIO_RESERVE_REPLACES_FIGHTER_DEBUG) for (const e of [d.A, d.B]) out.push(`${e.name}: ` + await e.lua(`local A = require("data.symbols").addr
    local st, m = require("data.stub"), coop.client.env.mem
    local o = { string.format("exec %08x bmf %08x", m.read32(A.gBattleControllerExecFlags), m.read32(A.gBattleMainFunc or 0) ) }
    for b = 0, 3 do
      local f = m.read32(A.gBattlerControllerFuncs + b * 4)
      o[#o + 1] = string.format("b%d a%d/%d f%08x%s", b, m.read8(A.gBattleBufferA + b * 0x200), m.read8(A.gBattleBufferA + b * 0x200 + 1), f, (f & ~1) >= st.base and (f & ~1) < st.base + st.size and "(stub)" or "")
    end
    o[#o + 1] = string.format("comm %d %d %d %d ib %02x%02x%02x chosen %02x%02x%02x%02x", m.read8(A.gBattleCommunication), m.read8(A.gBattleCommunication + 1), m.read8(A.gBattleCommunication + 2), m.read8(A.gBattleCommunication + 3), m.read8(A.gBattleBufferB + 0x200 * 0 + 1), m.read8(A.gBattleBufferB + 2), m.read8(A.gBattleBufferB + 3), m.read8(A.gBattleBufferB), m.read8(A.gBattleBufferB + 1), m.read8(A.gBattleBufferB + 2), m.read8(A.gBattleBufferB + 3))
    return table.concat(o, " ")`));
  // TRIO_RESERVE_REPLACES_FIGHTER_DEBUG=link: the cable's state too (the battle's send and receive tasks, the mailbox queues, the blocks still unread)
  if (process.env.TRIO_RESERVE_REPLACES_FIGHTER_DEBUG === 'link') {
    for (const e of [d.A, d.B]) out.push(`${e.name} link: ` + await e.lua(linkState));
    const mv = await d.A.rr(sym('gChosenMoveByBattler'), 8);
    out.push(`mons ${await battleMons(d.A)} chosen ${[0, 1, 2, 3].map((b) => mv[b * 2] | (mv[b * 2 + 1] << 8)).join(',')}`);
  }
  const r = await request(d.C);
  out.push(`C asked ${r ? r.kind + (r.bad ? '!' : '') : 'nothing'}`);
  return out.join('; ');
}
// The battle's link tasks (pret battle_controllers.c: sLinkSendTaskId sits one byte before sLinkReceiveTaskId; data[12] wrap,
// [13] delay, [14] end, [15] start, [11] state of the send task), the mailbox's cable queues and the receive ring's unread blocks
const linkState = `local A = require("data.symbols").addr
    local m, box, p = coop.client.env.mem, coop.client.box, coop.client.pair
    local function s16(a) local v = m.read16(a) return v >= 0x8000 and v - 0x10000 or v end
    local function task(id)
      local t = A.gTasks + id * 0x28
      local o = {}
      for i = 11, 15 do o[#o + 1] = s16(t + 8 + i * 2) end
      return string.format("%08x/%d[%s]", m.read32(t), m.read8(t + 4), table.concat(o, ","))
    end
    local rid = m.read8(A.sLinkReceiveTaskId)
    local rt = A.gTasks + rid * 0x28 + 8
    local ring, st, en, wr = m.read32(A.gLinkBattleRecvBuffer), s16(rt + 30), s16(rt + 28), s16(rt + 24)
    local blk = {}
    local at, n = st, 0
    while at ~= en and n < 8 do
      if at > en and at == wr then at = 0 end
      if at == en then break end
      local size = m.read8(ring + at + 4) | (m.read8(ring + at + 5) << 8)
      blk[#blk + 1] = string.format("%02x:b%d:%d:%02x", m.read8(ring + at), m.read8(ring + at + 1), size, m.read8(ring + at + 8))
      at, n = at + size + 8, n + 1
    end
    return string.format("send %s recv %s vl out %d/%d in %d/%d ovf %d sent %d recv %d brs %02x inbox %d unread [%s]",
      task(m.read8(A.sLinkReceiveTaskId - 1)), task(rid), box:u8("VL_OUT_HEAD"), box:u8("VL_OUT_TAIL"), box:u8("VL_IN_HEAD"),
      box:u8("VL_IN_TAIL"), box:u8("VL_OVERFLOW"), box:u32("VL_SENT"), box:u32("VL_RECV"), m.read8(A.gBlockReceivedStatus),
      p and p.inbox and #p.inbox or -1, table.concat(blk, " "))`;
export const summary = (log) => log.map((r) => `${r.kind}@${r.field ?? '-'}${r.bad ? '!' : ''}`).join(' ');

// The seats' scenes after a trio whiteout end on presses: FireRed's (FieldCB_RushInjuredPokemonToCenter, then the nurse's or
// Mom's script) runs over 1000 frames of text, Emerald's none. 20 frames a try
const FREE_TRIES = 200;
const PRINTERS = 32, PRINTER_SIZE = 0x24, PRINTER_ACTIVE = 0x1b;
async function printing(e) {
  const b = await e.rr(sym('sTextPrinters'), PRINTERS * PRINTER_SIZE);
  for (let i = 0; i < PRINTERS; i++) if (b[i * PRINTER_SIZE + PRINTER_ACTIVE]) return true;
  return false;
}

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  // ---- (1) A beaten first: C's replacement, move, switch; a win
  if (run(1)) {
    const d = await start(states, { a: WEAK, b: TANK, c: STRONG });
    try {
      const { A, B, C } = d;
      if ((await toBattle(t, d, 1)) < 0) return;
      const pl = reservePlayer(C, { switchOnce: true });
      let rf = 0, firstFrom = null, aborted = false, dbgN = 0;
      const back = await fight(d, [A, B], async () => {
        if (!rf) rf = await box(A, 'RESERVE_FOR');
        const r = await pl.serve();
        if (r && firstFrom === null) firstFrom = r.from;
        aborted ||= (await aborting(A)) || (await aborting(B));
        ++dbgN;
        // TRIO_RESERVE_REPLACES_FIGHTER_DEBUG=link: every round from the first action asked, 60 rounds, else every 30th
        const fine = process.env.TRIO_RESERVE_REPLACES_FIGHTER_DEBUG === 'link' && pl.log.some((x) => x.kind === 'action') && (pl.fine = (pl.fine ?? 0) + 1) <= 60;
        if (process.env.TRIO_RESERVE_REPLACES_FIGHTER_DEBUG && (fine || dbgN % 30 === 0)) console.log(`  dbg ${dbgN}: ${await where(d)}`);
      });
      const log = pl.log;
      t.check('(1) A\'s two fall first: the master claims the reserve for battler 0 (RESERVE_FOR 1) and asks C from A\'s game',
        rf === 1 && firstFrom === 0, `RESERVE_FOR ${rf}, first request from seat ${firstFrom}`);
      t.check('(1) the first thing C is asked is the replacement, then actions', log[0]?.kind === 'mon' && log.some((r) => r.kind === 'action'), summary(log));
      const sent = log[0] && /p = (\d)/.exec(log[0].answer ?? '')?.[1];
      const after = log.find((r, i) => i > 0 && r.kind === 'action');
      t.check('(1) the Pokémon C sent out is the one on the field when it is next asked', sent != null && after?.field === Number(sent),
        `sent ${sent}, field ${after?.field}`);
      // the PP of the field one, as the battle has it: the second move spent, the first never used
      const spent = log.find((r, i) => i > 0 && r.kind === 'action' && r.mons.some((m) => m.field && m.pp[MOVE] < 35));
      const fm = spent?.mons.find((m) => m.field);
      t.check('(1) the move C chose is the one played: its second move\'s PP drops, its first stays full', fm != null && fm.pp[0] === 35 && fm.pp[MOVE] < 35,
        fm ? `PP ${fm.pp.join('/')}` : summary(log));
      const sw = pl.switched;
      const swAt = log.findIndex((r) => r.answer?.includes('switch'));
      const onField = swAt >= 0 && log.slice(swAt + 1).find((r) => r.kind === 'action');
      t.check('(1) C\'s switch is played: its other Pokémon is on the field at the next action', sw !== false && onField?.field === sw,
        `switch to ${sw}, next action field ${onField?.field}`);
      t.check('(1) no answer was refused and the battle never aborted', !log.some((r) => r.bad) && !aborted, summary(log));
      t.check('(1) A and B win and return to the world', back && (await flag(A, T.flag)) === 1, `flag ${await flag(A, T.flag)}; ${await where(d)}`);
      await settle(d, [A, B]);
      const done = await d.until(async () => (await lendState(C)) === 'nil' && (await lua(C, 'coop.client.rc_req')) === 'nil', { max: 900 });
      await d.step(60);
      t.check('(1) the mailbox is clean and C is free with its two back', done >= 0 && (await box(A, 'RESERVE_FOR')) === 0 && (await box(A, 'RC_B')) === 0
        && (await C.r8(SYM.sLockFieldControls)) === 0, `${done} frames; RESERVE_FOR ${await box(A, 'RESERVE_FOR')} RC_B ${await box(A, 'RC_B')} lock ${await C.r8(SYM.sLockFieldControls)}`);
    } finally { await d.close(); }
  }

  // ---- (2) both fighters beaten: the claim stays the first one's, C wins alone
  if (run(2)) {
    const d = await start(states, { a: WEAK, b: WEAK, c: STRONG });
    try {
      const { A, B, C } = d;
      if ((await toBattle(t, d, 2)) < 0) return;
      const pl = reservePlayer(C);
      const seen = new Set();
      let dbgN = 0;
      const back = await fight(d, [A, B], async () => {
        const rf = await box(A, 'RESERVE_FOR');
        if (rf) seen.add(rf);
        await pl.serve();
        if (process.env.TRIO_RESERVE_REPLACES_FIGHTER_DEBUG && (++dbgN % 30) === 0) console.log(`  dbg ${dbgN}: ${await where(d)}`);
      });
      t.check('(2) one claim only, never changed by the second fighter\'s fall', seen.size === 1 && [1, 3].includes([...seen][0]), `RESERVE_FOR seen ${[...seen].join(',')}`);
      const from = new Set(pl.log.map((r) => r.from));
      t.check('(2) every request came from the claimed fighter\'s game', from.size === 1 && [...from][0] === ([...seen][0] === 1 ? 0 : 1), `from ${[...from].join(',')}`);
      t.check('(2) C wins alone and A and B return to the world', back && (await flag(A, T.flag)) === 1, `flag ${await flag(A, T.flag)}; ${summary(pl.log)}; ${await where(d)}`);
    } finally { await d.close(); }
  }

  // ---- (3) C drops while a choice waits, the battle waits for it, C rejoins and gets the choice again
  if (run(3)) {
    const d = await start(states, { a: WEAK, b: TANK, c: STRONG });
    try {
      const { A, B, C } = d;
      if ((await toBattle(t, d, 3)) < 0) return;
      const pl = reservePlayer(C);
      let dropped = false;
      const back = await fight(d, [A, B], async () => {
        if (dropped) { await pl.serve(); return; }
        const r = await request(C);
        if (!r || r.kind !== 'action') { if (r) await pl.serve(); return; }
        dropped = true;
        await C.lua('coop.client._may_reconnect = function() return false end; return "ok"');
        d.net.cut(C);
        const away = await d.until(async () => (await hold(A)) === 2 && (await hold(B)) === 2, { max: 600 });
        t.check('(3) C drops mid-choice: A\'s and B\'s room cards show the battle waiting for seat 2 ("away")', away >= 0, `${away} frames; hold ${await hold(A)}/${await hold(B)}`);
        await d.step(1200); // past the stuck cut (pk.x: the parked battler stays busy) and trio-reserve-trainer-battle's silence
        t.check('(3) the battle waits: no abort, no time limit, the request still parked',
          (await pairState(A)) === 'battle' && (await pairState(B)) === 'battle' && !(await aborting(A)) && !(await aborting(B)) && (await box(A, 'RC_B')) === 1,
          `A ${await pairState(A)} B ${await pairState(B)} RC_B ${await box(A, 'RC_B')}`);
        await C.lua('coop.client._may_reconnect = nil; return "ok"');
        const again = await d.until(async () => (await present(A, 2)) === 'true' && (await request(C)) !== null, { max: 2400 });
        t.check('(3) C rejoins and its choice comes back; its controls are held while it chooses', again >= 0 && (await C.r8(SYM.sLockFieldControls)) !== 0,
          `${again} frames; lock ${await C.r8(SYM.sLockFieldControls)}`);
        await pl.serve();
      });
      t.check('(3) C\'s answer after the rejoin is played and the battle is won', dropped && back && (await flag(A, T.flag)) === 1, `flag ${await flag(A, T.flag)}; ${summary(pl.log)}`);
    } finally { await d.close(); }
  }

  // ---- (4) C quits while a choice waits: the beaten fighter commands C's Pokémon itself
  if (run(4)) {
    const d = await start(states, { a: WEAK, b: TANK, c: STRONG });
    try {
      const { A, B, C } = d;
      if ((await toBattle(t, d, 4)) < 0) return;
      const pl = reservePlayer(C);
      let quit = false, dbgN = 0;
      const back = await fight(d, [A, B], async () => {
        if (process.env.TRIO_RESERVE_REPLACES_FIGHTER_DEBUG && ++dbgN % 30 === 0) console.log(`  dbg ${dbgN}: ${await where(d)}`);
        if (quit) return;
        const r = await request(C);
        if (!r || r.kind !== 'action') { if (r) await pl.serve(); return; }
        quit = true;
        await C.lua('coop.leave(); return "ok"');
        const over = await d.until(async () => (await gone(A)) && (await box(A, 'RC_B')) === 0 && ((await box(A, 'XFLAGS')) & 48) === 16, { max: 600 });
        t.check('(4) C quits: A\'s game takes its battler back (RC_B 0, XF_RC off), the hold ends',
          over >= 0 && ((await box(A, 'XFLAGS')) & 48) === 16 && (await hold(B)) === -1, `${over} frames; XFLAGS ${await box(A, 'XFLAGS')} hold ${await hold(B)}`);
      });
      t.check('(4) A commands C\'s Pokémon with its own controls and the battle is won', quit && back && (await flag(A, T.flag)) === 1,
        `flag ${await flag(A, T.flag)}; outcome ${await A.r8(SYM.gBattleOutcome)}; A ${posStr(await pos(A))}; ${summary(pl.log)}`);
    } finally { await d.close(); }
  }

  // ---- (5) a loss after the replacement
  if (run(5)) {
    const d = await start(states, { a: HARMLESS, b: HARMLESS, c: HARMLESS });
    try {
      const { A, B, C } = d;
      if ((await toBattle(t, d, 5)) < 0) return;
      const pl = reservePlayer(C);
      let rf = 0;
      const back = await fight(d, [A, B], async () => { rf ||= await box(A, 'RESERVE_FOR'); await pl.serve(); }, 1500);
      const outcome = await A.r8(SYM.gBattleOutcome);
      t.check('(5) nobody can deal damage: the battle is lost', outcome === 2, `outcome ${outcome}`);
      t.check('(5) the reserve came in before the loss (a claim, C asked)', rf !== 0 && pl.log.length > 0, `RESERVE_FOR ${rf}; ${summary(pl.log)}`);
      t.note(`(5) the fighters ${back ? 'are back in the world' : 'did not return'}: A pair ${await pairState(A)} outcome ${outcome}`);
      const white = await d.until(async () => (await lendState(C)) === 'nil' && (await inOverworld(C)), { max: 1200 });
      await d.step(200);
      const away = (p) => p && (p.group !== T.group || p.map !== T.map);
      const [pa, pb, pc] = [await pos(A), await pos(B), await pos(C)];
      // a game whose data lacks CB2_WhiteOut (Radical Red) heals the reserve where it stands (lib/coop_pick.lua "heal")
      const cWhites = (await lua(C, 'require("lib.names")("CB2_WhiteOut") ~= false')) === 'true';
      t.check('(5) the fighters go back to their last healing point (off the route), the reserve too where the game whites it out, and the trainer stays',
        white >= 0 && away(pa) && away(pb) && (away(pc) || !cWhites)
        && (await flag(A, T.flag)) === 0, `${white} frames; A ${posStr(pa)} B ${posStr(pb)} C ${posStr(pc)}${cWhites ? '' : ' (C healed in place)'}`);
      t.check('(5) the mailbox is clean', (await box(A, 'RESERVE_FOR')) === 0 && (await box(A, 'RC_B')) === 0 && (await box(B, 'RC_B')) === 0,
        `RESERVE_FOR ${await box(A, 'RESERVE_FOR')}`);
      let free = false;
      const loose = new Set(); // the seats seen with their controls free under a message
      for (let i = 0; i < FREE_TRIES && !free; i++) {
        free = true;
        for (const e of d.all) {
          const lock = await e.r8(SYM.sLockFieldControls), msg = await printing(e);
          if (lock === 0 && msg) loose.add(e.name);
          if (lock !== 0 || msg || (await running(e))) { free = false; await e.press(i % 2 ? KEY.B : KEY.A, 4, 4); }
        }
        await d.step(20);
      }
      const locks = `locks ${await A.r8(SYM.sLockFieldControls)}/${await B.r8(SYM.sLockFieldControls)}/${await C.r8(SYM.sLockFieldControls)}`;
      t.check('(5) the three are free', free, locks);
      t.check('(5) no seat has its controls free while a message waits for a press', loose.size === 0, [...loose].join(', ') || 'none');
    } finally { await d.close(); }
  }

  // ---- (6) B beaten first: the slave's game commands battler 2 for C
  if (run(6)) {
    const d = await start(states, { a: TANK, b: WEAK, c: STRONG });
    try {
      const { A, B, C } = d;
      if ((await toBattle(t, d, 6)) < 0) return;
      const pl = reservePlayer(C);
      let rfA = 0, rfB = 0, rcb = 0, firstFrom = null, aborted = false;
      const back = await fight(d, [A, B], async () => {
        rfA ||= await box(A, 'RESERVE_FOR'); rfB ||= await box(B, 'RESERVE_FOR'); rcb ||= await box(B, 'RC_B');
        const r = await pl.serve();
        if (r && firstFrom === null) firstFrom = r.from;
        aborted ||= (await aborting(A)) || (await aborting(B));
      });
      t.check('(6) B\'s two fall first: the master claims for battler 2 (RESERVE_FOR 3), B\'s game gets it and parks battler 2, C is asked from B\'s game',
        rfA === 3 && rfB === 3 && rcb === 3 && firstFrom === 1, `RESERVE_FOR ${rfA}/${rfB}, B's RC_B ${rcb}, first request from seat ${firstFrom}`);
      const spent = pl.log.find((r, i) => i > 0 && r.kind === 'action' && r.mons.some((m) => m.field && m.pp[MOVE] < 35));
      const fm = spent?.mons.find((m) => m.field);
      t.check('(6) the replacement and the move C chose are played in the slave\'s battler: its second move\'s PP drops',
        pl.log[0]?.kind === 'mon' && fm != null && fm.pp[0] === 35 && fm.pp[MOVE] < 35, fm ? `PP ${fm.pp.join('/')}; ${summary(pl.log)}` : summary(pl.log));
      t.check('(6) no answer was refused, no abort, and A and B win', back && !aborted && !pl.log.some((r) => r.bad) && (await flag(A, T.flag)) === 1,
        `flag ${await flag(A, T.flag)}; ${await where(d)}`);
      await settle(d, [A, B]);
      const done = await d.until(async () => (await lendState(C)) === 'nil' && (await lua(C, 'coop.client.rc_req')) === 'nil', { max: 900 });
      t.check('(6) the mailbox is clean in both fighters\' games', done >= 0 && (await box(A, 'RESERVE_FOR')) === 0 && (await box(B, 'RESERVE_FOR')) === 0
        && (await box(B, 'RC_B')) === 0, `${done} frames; RESERVE_FOR ${await box(A, 'RESERVE_FOR')}/${await box(B, 'RESERVE_FOR')} RC_B ${await box(B, 'RC_B')}`);
    } finally { await d.close(); }
  }
  // ---- (7) the reserve uses a Potion on its Pokémon; (8) an item the engine refuses
  for (const [n, item, count] of [[7, 13, 3], [8, 14, 3], [9, 24, 3], [10, 24, 3]]) {
    if (!run(n)) continue;
    const d = await start(states, { a: WEAK, b: TANK, c: STRONG });
    try {
      const { A, B, C } = d;
      if (n === 7) for (const slot of [0, 1]) await C.w16(PLAYER_PARTY + slot * MON.bytes + MON.hp, 100); // hurt: the Potion has something to heal
      if ((await toBattle(t, d, n)) < 0) return;
      await giveItem(C, item, count);
      const before = await bagCount(C, item);
      const pl = reservePlayer(C, { item, revive: n === 9 ? 1 : n === 10 ? 2 : 0 });
      let aborted = false, after = null, hpAfter = null, refused = false, peak = 0, downed = false;
      const back = await fight(d, [A, B], async () => {
        if (n >= 9 && !downed && pl.log.length > 0) { downed = true; for (const g of [A, B]) await g.w16(PLAYER_PARTY + 5 * MON.bytes + MON.hp, 0); } // the lent Pokémon in slot 5 faints (it is on the bench)
        const r = await pl.serve();
        if (n === 7 && pl.used) for (const g of [A, B]) peak = Math.max(peak, await g.r16(PLAYER_PARTY + pl.used.slot * MON.bytes + MON.hp)); // the foes hit before the next request: the peak is the Potion's heal
        if (pl.used && !pl.used.done && r && r.q !== pl.used.q) { // the request after the item: what the bag and the Pokémon show now
          pl.used.done = true;
          after = await bagCount(C, item);
          hpAfter = r.mons.find((m) => m.slot === pl.used.slot)?.hp ?? null;
          refused = r.bad || pl.sawBad;
        }
        aborted ||= (await aborting(A)) || (await aborting(B));
      });
      t.check(`(${n}) C's first action is the item (${['Potion', 'Antidote', 'Revive', 'Revive'][n === 7 ? 0 : n - 7]} on ${n === 9 ? 'its fainted Pokémon' : 'its Pokémon on the field'}) and the card sends it`,
        pl.used != null && pl.ok === 'true', `${summary(pl.log)}; before ${before}`);
      if (n === 7) {
        t.check('(7) the Potion was used: the Pokémon\'s HP goes up and C\'s own bag loses exactly one Potion',
          after === before - 1 && peak > pl.used.hp, `bag ${before} -> ${after}; HP ${pl.used.hp} -> peak ${peak} (${hpAfter} at the next request); ${summary(pl.log)}`);
      } else if (n === 9) {
        t.check('(9) the Revive was used: the fainted Pokémon\'s HP is half its maximum and C\'s own bag loses exactly one Revive',
          after === before - 1 && pl.used && hpAfter === Math.max(1, pl.used.max >> 1), `bag ${before} -> ${after}; HP ${pl.used?.hp} -> ${hpAfter} (max ${pl.used?.max}); ${summary(pl.log)}`);
      } else {
        refused ||= pl.sawBad;
        t.check(`(${n}) the item was refused (${n === 8 ? 'the engine, on a healthy Pokémon' : 'a Revive on one that stands'}): C\'s bag keeps it and C is asked again (bad), then plays on`,
          after === before && refused, `bag ${before} -> ${after}; bad ${refused}; ${summary(pl.log)}`);
      }
      t.check(`(${n}) no abort, and A and B win`, back && !aborted && (await flag(A, T.flag)) === 1, `flag ${await flag(A, T.flag)}; ${await where(d)}`);
    } finally { await d.close(); }
  }
}
