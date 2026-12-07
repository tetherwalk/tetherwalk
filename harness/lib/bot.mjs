// SPDX-License-Identifier: GPL-3.0-or-later

// Generic input bot for the story sweep (rows come from tools/story-classify.mjs): it reads each game's screen state from memory
// and returns the key to press, never a screenshot. One `Bot` per emulator; the driver calls `next()` once per tick.
//
//   A on a box; A on a menu (the first option, YES, unless the row's answers say otherwise: harness/lib/story-answers.mjs); the naming screen: START then A (the default name); the starter / party screens
//   A and, when the same screen stays open, the other arrows then A (a refused pick); B to leave a menu the bot did not mean to
//   open; a battle: A all the way (FIGHT, the first move, the first target) with a strong lead Pokemon.
//
// What it can see is small on purpose: the CB2 (overworld or not), the script context (running / stopped), the field lock and
// the script pointer. When none of them moves for a few ticks the screen is not taking the key it gets, so the bot walks
// through a fixed list of other keys (the "unstick" cycle) instead of repeating A for ever.
import { KEY } from './emu.mjs';
import { A, battleMons, partyMon } from './game.mjs';
import { sym } from './addr.mjs';

export const TICK = 18; // frames per tick: 4 held, 14 released (the same rhythm as runScript)
const HOLD = 4;
const BALLS_POCKET = 2;
const MENU_CHOOSE_HALF = 4; // pret PARTY_MENU_TYPE_CHOOSE_HALF (FireRed and Emerald alike)
const REPRESS_TICKS = 8; // menuKey: ticks (8 x TICK = 144 frames) between presses of an answer whose box is still up
const LEAVE_PARTY = [KEY.B, 0, KEY.A, KEY.B]; // leaveParty's cycle (see next())
const PARTY_STALL = 6; // ticks on one party-menu slot before the bot moves the cursor on
const TRADE_SPECIES_MAX = 2000; // an asked species above this is a stale variable, not a trade (the biggest species table is ~1600)

// what is on the screen of one game, from memory
// `ink` is a hash of the first 16 KB of video memory (tile data and maps: text being printed, a battle menu moving): the one thing
// that tells a battle or a screen that is working from one that is stuck, since the CB2 and the script pointer stay put in both
export async function look(e) {
  const cb2 = await e.r32(A.gMain + 4), status = await e.r8(A.sGlobalScriptContextStatus), lock = await e.r8(A.sLockFieldControls);
  const pc = await e.r32(A.sGlobalScriptContext + 8);
  const overworld = cb2 === (A.CB2_Overworld | 1);
  const free = overworld && status === 2 && lock === 0;
  // the field message box's text printer (sTextPrinters[0].currentChar, +0): a long message printing is progress, though the
  // script pointer stays on its waitmessage and the window's tiles are outside the hashed video memory
  const txt = free ? 0 : await e.r32(textPrinter ??= sym('sTextPrinters'));
  // a script menu waiting for its answer (the yes/no or multiple choice task, as lib/screen.lua finds it): its kind and cursor
  let menu = null;
  if (overworld && status === 1) {
    MENU ??= { tasks: sym('gTasks'), yesno: sym('Task_HandleYesNoInput'), multi: sym('Task_HandleMultichoiceInput'), cursor: sym('sMenu#3') + 2, list: orNull(() => sym('Task_ListMenuHandleInput')) };
    const t = await e.rr(MENU.tasks, 16 * 0x28);
    for (let i = 0; i < 16 && !menu; i++) {
      const f = (t[i * 0x28] | t[i * 0x28 + 1] << 8 | t[i * 0x28 + 2] << 16 | t[i * 0x28 + 3] << 24) >>> 0;
      if (!t[i * 0x28 + 4]) continue;
      if ((f & ~1) === MENU.yesno) menu = 'yesno'; else if ((f & ~1) === MENU.multi) menu = 'multi'; else if (MENU.list && (f & ~1) === MENU.list) menu = 'list';
    }
    if (menu) menu = { kind: menu, cursor: await e.r8(MENU.cursor) };
  }
  // a battle in progress: the HP of the battlers moving is progress though the pictures repeat (the same move animation each turn)
  // a pair battle also waits for the partner's game: the link counters of our mailbox (VL_SENT / VL_RECV) moving are progress too, so a
  // turn that shows the same picture for thousands of frames while the commands cross the relay (under --jobs load) is not stuck
  const bat = cb2 === (A.BattleMainCB2 | 1) ? `${await battleMons(e)}/${await linkCount(e)}` : '';
  const bmenu = bat ? await battleMenu(e) : null;
  // a contest in progress: its tasks moving through their states are progress though the pictures repeat (each appeal turn shows
  // the same stage for a few hundred frames, and the script pointer waits on the contest's waitstate the whole time)
  const scn = contestScreens().has(cb2) ? await taskStates(e) : '';
  // the bag's open pocket (gBagMenuState, byte 6: items 0, key items 1, Poke Balls 2) while the bag is the screen
  const bagState = orNull(() => sym('gBagMenuState')); // FireRed's name; Emerald's bag keeps its state elsewhere, and is left alone
  const bag = bagState && cb2 === known('CB2_BagMenuRun') ? await e.r8(bagState + 6) : -1;
  // the party menu the game opens to pick Pokemon (gPartyMenu byte 9: the cursor's slot; gSelectedOrderFromParty: the slots picked so
  // far, 1-based; the party's size). The picks count only in the choose-half menu (byte 8's low 4 bits, menuType, is
  // PARTY_MENU_TYPE_CHOOSE_HALF): the array keeps the last picks after it closes, and a battle's forced switch read them as a full
  // pick and pressed START for ever (rr41 Puzzle Battle, once the array's real address was in the data)
  let party = null;
  if (cb2 === known('CB2_UpdatePartyMenu')) {
    const pm = await e.rr(sym('gPartyMenu'), 20), half = (pm[8] & 0x0f) === MENU_CHOOSE_HALF;
    const order = half ? await e.rr(sym('gSelectedOrderFromParty'), 3) : [];
    party = { slot: pm[9], picked: [...order].filter(Boolean), n: await e.r8(sym('gPlayerPartyCount')) };
  }
  return { party, bag, cb2, status, lock, pc, overworld, free, txt, menu, bat, bmenu, scn, ink: free ? 0 : fnv(await e.rr(0x06000000, 0x4000)) };
}
// The contest's own screens (pret src/contest.c, contest_util.c, contest_painting.c: the appeals, the results, the painting), as
// gMain.callback2 holds them; empty in a game without contests (FireRed and LeafGreen: no counterpart)
const orNull = (f) => { try { return f(); } catch { return null; } };
let CONTEST = null;
export function contestScreens() {
  CONTEST ??= new Set([orNull(() => sym('CB2_StartContest')), orNull(() => sym('CB2_ContestMain')),
    orNull(() => sym('CB2_StartShowContestResults')), orNull(() => sym('CB2_ShowContestResults')),
    orNull(() => sym('CB2_ContestPainting')), orNull(() => sym('CB2_HoldContestPainting'))].filter(Boolean).map((a) => a | 1));
  return CONTEST;
}
// The active tasks (gTasks: 16 of 0x28 bytes; func +0, isActive +4, data[0] +8, the state most tasks keep there), hashed
async function taskStates(e) {
  const t = await e.rr(MENU?.tasks ?? sym('gTasks'), 16 * 0x28);
  const parts = [];
  for (let i = 0; i < 16; i++) if (t[i * 0x28 + 4]) parts.push(...t.slice(i * 0x28, i * 0x28 + 4), t[i * 0x28 + 8], t[i * 0x28 + 9]);
  return fnv(parts).toString(16);
}
let VL = null; // the mailbox's link counters, from lib/mailbox.lua (resolved once: the mailbox address is the same in every ROM)
async function linkCount(e) {
  VL ??= (await e.lua('local mb = require("lib.mailbox"); return (mb.ADDR + mb.OFF.VL_SENT) .. "," .. (mb.ADDR + mb.OFF.VL_RECV)')).split(",").map(Number);
  return `${await e.r32(VL[0])}.${await e.r32(VL[1])}`;
}
// This game's own battle menu, from its player controller (gBattlerControllerFuncs, pret, bench only): { kind: 'action' } while the
// action menu (FIGHT, BAG...) takes keys, { kind: 'move', cursor } while the move list does (gMoveSelectionCursor of that battler),
// else null. Only the local player's controller runs these functions (the partner's and the opponents' are link or AI ones).
let BMENU;
async function battleMenu(e) {
  BMENU ??= { funcs: orNull(() => sym('gBattlerControllerFuncs')), action: orNull(() => sym('HandleInputChooseAction#1')),
    move: orNull(() => sym('HandleInputChooseMove')), cursor: orNull(() => sym('gMoveSelectionCursor')) };
  if (!BMENU.funcs || !BMENU.action || !BMENU.move || !BMENU.cursor) return null;
  const f = await e.rr(BMENU.funcs, 16);
  for (let b = 0; b < 4; b++) {
    const fn = (f[b * 4] | f[b * 4 + 1] << 8 | f[b * 4 + 2] << 16 | f[b * 4 + 3] << 24) & ~1;
    if (fn === BMENU.action) return { kind: 'action' };
    if (fn === BMENU.move) return { kind: 'move', cursor: await e.r8(BMENU.cursor + b) };
  }
  return null;
}
let textPrinter = null, MENU = null; // resolved on first use: the active ROM is chosen after the imports
function fnv(b) {
  let h = 0x811c9dc5;
  for (let i = 0; i < b.length; i += 2) h = Math.imul(h ^ b[i] ^ (b[i + 1] << 8), 0x01000193);
  return h >>> 0;
}
// a main callback by its pret name (Thumb bit set), null in a game that has no such name
const KNOWN = new Map();
const known = (name) => { if (!KNOWN.has(name)) KNOWN.set(name, orNull(() => sym(name) | 1)); return KNOWN.get(name); };
export const sig = (s) => `${s.cb2}|${s.status}|${s.lock}|${s.pc}|${s.ink}|${s.txt}${s.bat ? '|' + s.bat : ''}${s.scn ? '|' + s.scn : ''}`;

// Keys the bot walks through when the screen does not change under A: a refused pick (arrows), a naming screen (START moves to
// OK), a screen A does not close (B), a menu cursor on a refused row (DOWN)
const UNSTICK = [KEY.A, KEY.A, KEY.RIGHT, KEY.A, KEY.START, KEY.A, KEY.LEFT, KEY.A, KEY.B, KEY.DOWN, KEY.A, KEY.UP, KEY.A];
// the move list's cursor, one step each (an empty slot does not take it): RIGHT 0->1, DOWN 1->3, LEFT 3->2, UP 2->0
const MOVE_ARROWS = [KEY.RIGHT, KEY.DOWN, KEY.LEFT, KEY.UP];

// script.answers: the answer to each script menu this player meets, in order (yes/no: 1 YES, 0 NO; multiple choice: the item, 127 B;
// 'alt': the other one, NO or the second item),
// the default (YES / the first item) once the list is spent; script.idle: frames this player does nothing at its first menu.
export class Bot {
  constructor(e, script = {}) { this.e = e; this.ring = []; this.idx = 0; this.answers = [...(script.answers ?? [])]; this.idle = script.idle ?? 0; this.screens = script.screens === true; this.seen = 0; this.given = []; this.trade = script.trade ?? null; this.leaveShop = script.leaveShop === true; this.leaveParty = script.leaveParty === true; this.holdAnswer = script.holdAnswer === true; this.held = 0; this.want = undefined; this.provided = false; }

  // The key for a script menu (0 = wait this tick), or null to leave it to the generic rule
  menuKey(s) {
    const m = s.menu;
    if (!m) { this.seen = 0; this.held = 0; return null; }
    this.seen++;
    if (this.held > 0 && s.pc !== this.heldPc) this.held = 0; // a later box of the script (the pointer moved), though no tick showed none between
    if (this.holdAnswer && this.held > 0) return ++this.held % REPRESS_TICKS === 0 ? this.lastKey : 0;
    if (this.idle > 0) { this.idle -= TICK; return 0; } // "one answers, the other idles": nothing pressed at all
    if (this.seen < 2) return 0; // the menu takes input a few frames after it opens
    // a script list (FireRed's rules and info lists): the first time it opens A takes its first row; the script then brings the list
    // back until a row ends it or B does, so every later time B leaves it
    if (m.kind === 'list') {
      if (this.seen === 2) this.lists = (this.lists ?? 0) + 1;
      return this.answers[0] === 127 || this.lists > 1 ? KEY.B : KEY.A;
    }
    if (this.answers[0] === 'alt') this.answers[0] = m.kind === 'yesno' ? 0 : 1; // the other answer: NO, the second item
    const want = this.answers.length ? this.answers[0] : (m.kind === 'yesno' ? 1 : 0);
    if (want === 127) { this.answers.shift(); this.given.push(want); this.seen = 0; this.held = 1; this.heldPc = s.pc; this.lastKey = KEY.B; return KEY.B; }
    const cur = m.kind === 'yesno' ? (want === 1 ? 0 : 1) : want; // yes/no: YES is the first item
    if (m.cursor !== cur) return m.cursor < cur ? KEY.DOWN : KEY.UP;
    this.answers.shift(); this.given.push(want); this.seen = 0; this.held = 1; this.heldPc = s.pc; this.lastKey = KEY.A;
    return KEY.A;
  }

  // An in-game trade (`script.trade = { give(e, species, slot, count) }`, any row): the script stores the trade's index in
  // gSpecialVar_0x8008 and the species it asks for in gSpecialVar_0x8009 (pret trade.inc: the result of GetInGameTradeSpeciesInfo;
  // CFRU's hooked special keeps the same variables) and then opens the party menu. As soon as 0x8009 holds a value this case's script
  // set (`arm` records the variable before the case: a value the script did not set is no trade), the bot makes sure the party holds the
  // asked species (the case's give helper adds one more slot when no slot does) while the script is still on its offer text, and
  // when the party menu opens `want` is the slot to steer the cursor to (`tradeKey`). A menu that opens before the species was in
  // the party (the variables moved late) is left with B, which the script takes as a cancelled trade, and the case's own retry
  // talks again. Known weakness: some CFRU scripts leave other values in 0x8009 too (4 values seen on one build's 8008 rows), so a
  // non-trade row can get one extra party slot; the trade index cannot be a second witness (index 0 is a trade).
  // Async: `prepare` once per tick before `next`, with what `look` saw.
  async arm() { if (this.trade) { const v = sym('gSpecialVar_0x8004'); this.base = await this.e.r16(v + 10); } }
  async prepare(s) {
    if (!this.trade) return;
    if (!s.party) this.leave = false;
    if (s.free) { this.want = undefined; return; }
    const asked = await this.e.r16(sym('gSpecialVar_0x8004') + 10);
    if (!asked || asked > TRADE_SPECIES_MAX || asked === this.base || this.leave) return;
    if (this.want !== undefined) return;
    const n = await this.e.r8(sym('gPlayerPartyCount'));
    this.want = undefined;
    for (let i = 0; i < n && this.want === undefined; i++) if ((await partyMon(this.e, i)).species === asked) this.want = i;
    if (this.want === undefined && !this.provided) {
      const slot = Math.min(n, 5); // a full party loses its last slot (the lead stays)
      await this.trade.give(this.e, asked, slot, Math.max(n, slot + 1));
      this.provided = true; this.want = slot;
      if (s.party) { this.leave = true; this.want = undefined; }
    }
  }

  // The party menu of a trade: the cursor to the slot holding the asked species, then A (A again takes the slot's menu entry)
  tradeKey(p) {
    if (p.slot === this.want) return KEY.A;
    const k = `${p.slot}|${this.want}`;
    this.tk = this.tk?.k === k ? { k, n: this.tk.n + 1 } : { k, n: 0 };
    if (this.tk.n >= PARTY_STALL) return [KEY.B, KEY.RIGHT, KEY.LEFT][(this.tk.n - PARTY_STALL) % 3]; // a cursor that does not move that way
    return p.slot < this.want ? KEY.DOWN : KEY.UP;
  }

  // The party menu: pick the slots one by one (A opens the slot's menu, A again takes ENTER; DOWN moves on), then START jumps to
  // CONFIRM and A takes it. A menu that closes on the first pick (one Pokemon to choose) never gets past A
  partyKey(p) {
    const want = Math.min(p.n, 3);
    if (p.picked.length >= want) {
      // START moves the cursor to Confirm where the game maps it; where it does not (Radical Red's choose-half menu: the cursor stays
      // on the picked slot, which now that the picks are read from the right address is a hang), the next turn walks there with DOWN
      const i = this.pt = ((this.pt ?? -1) + 1) % 3;
      if (i === 0) { this.ps = p.slot; return KEY.START; }
      return i === 1 && p.slot === this.ps ? KEY.DOWN : KEY.A;
    }
    this.pt = -1;
    if (p.picked.includes(p.slot + 1)) return KEY.DOWN;
    // the same slot and picks for PARTY_STALL ticks: A on the slot is refused (a fainted Pokemon in a forced switch, a slot the rule
    // refuses): move the cursor on, as the generic rule's DOWN does
    const k = `${p.slot}|${p.picked.join()}`;
    this.pk = this.pk?.k === k ? { k, n: this.pk.n + 1 } : { k, n: 0 };
    // B first: the refusal's message box swallows the arrow
    if (this.pk.n >= PARTY_STALL + 2) { this.pk.n = 0; return KEY.DOWN; }
    if (this.pk.n >= PARTY_STALL) return KEY.B;
    return KEY.A;
  }

  // A screen the bot knows by its main callback (the game's own data, never a blind loop): the key for it, or null. The bag a
  // knocked-out boss opens to pick a ball (CFRU's catch prompt): the Poke Balls pocket, then A on its first ball (the row's bags hold one)
  screenKey(s) {
    if (s.party) return this.partyKey(s.party);
    if (s.bag >= 0) return s.bag === BALLS_POCKET ? KEY.A : KEY.RIGHT;
    return null;
  }

  // A move the battle refuses (Torment, Disable, Taunt, a Choice item: pret TrySetCantSelectMoveBattleScript) prints why and brings
  // the move list back with no action menu in between; A again picks the same move for ever (Sidney's Shiftry torments the
  // lead, and the link counters moving kept the generic rule from calling it stuck). Back in the list that way, the cursor first
  // leaves the refused move: the arrows in turn until it moves (at most 8), then the generic A. Null: the generic rule decides.
  moveKey(s) {
    const b = s.bmenu;
    if (b?.kind !== 'move') {
      if (b?.kind === 'action' || !s.bat) this.mv = null; // a new choice (or no battle): the next list is a first one
      else if (this.mv) this.mv.open = false;
      return null;
    }
    if (!this.mv) { this.mv = { open: true, avoid: null, k: 0 }; return null; }
    if (!this.mv.open) this.mv = { open: true, avoid: b.cursor, k: 0 };
    if (this.mv.avoid !== null && b.cursor === this.mv.avoid && this.mv.k < 8) return MOVE_ARROWS[this.mv.k++ % MOVE_ARROWS.length];
    this.mv.avoid = null;
    return null;
  }

  // The key to press this tick (0 = none) given what `look` saw. A free player in the overworld gets nothing: the case's own
  // actions (talk, step, ...) are not the bot's job.
  next(s) {
    if (s.free) { this.ring = []; this.idx = 0; this.mv = null; return 0; }
    const mv = this.moveKey(s);
    if (mv !== null) return mv;
    const mk = this.menuKey(s);
    if (mk !== null && (mk !== KEY.A || this.answers.length || this.given.length < 8)) { if (mk) this.ring = []; return mk; }
    // a shop (the mart's buy / sell / quit dialogue and its buy screen, whatever their callbacks are called in this ROM) is left with
    // B: every tick of a row that says `leaveShop` that is not a battle, the party menu or the bag; B also moves a message on
    // (the bot never buys: A on the dialogue's first row would open the buy screen again)
    if (this.leaveShop && !s.bat && !s.party && s.bag < 0) return KEY.B;
    if (s.party && this.leave) return KEY.B;
    // a row that says `leaveParty`: the party menu is left (a view-only menu whose slots all refuse, rr41 Puzzle Battle). In the
    // choose-half menu B asks "Cancel the battle?", a second B answers NO and A takes YES; A on the list opens a slot's menu, which
    // B closes. The cycle B, -, A, B gets out from any of the three (a B swallowed while the menu opens costs one turn)
    if (s.party && this.leaveParty) return LEAVE_PARTY[(this.lp = ((this.lp ?? -1) + 1) % LEAVE_PARTY.length)];
    if (s.party && this.want !== undefined) return this.tradeKey(s.party);
    const sk = this.screens ? this.screenKey(s) : null;
    if (sk !== null) return sk;
    this.ring.push(sig(s));
    const battle = s.cb2 === (A.BattleMainCB2 | 1);
    const need = battle ? 30 : 12; // a battle shows the same picture for long stretches (animations, the turn being played)
    while (this.ring.length > need) this.ring.shift(); // all the excess: a battle's 30 left over on the screen after it
    // the screen is working while it keeps showing new things; `need` ticks of at most 3 different pictures is a screen that does
    // not take A (a blinking cursor still counts as stuck): then the cycle (only A / B in a battle: an arrow would open the bag)
    const stuck = this.ring.length === need && new Set(this.ring).size <= 3;
    if (!stuck) { this.idx = 0; return KEY.A; }
    if (battle) return [KEY.A, KEY.A, KEY.A, KEY.B][(this.idx++) % 4];
    return UNSTICK[(this.idx++) % UNSTICK.length];
  }
}

// Presses the (emulator, mask) pairs at once for `hold` frames, releases them and waits; `d.step` advances both games
export async function tap(d, keys, hold = HOLD, wait = TICK - HOLD) {
  await Promise.all(keys.map(([e, m]) => e.keys(m)));
  await d.step(hold);
  await Promise.all(keys.map(([e]) => e.keys(0)));
  await d.step(wait);
}
