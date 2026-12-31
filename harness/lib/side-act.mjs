// SPDX-License-Identifier: GPL-3.0-or-later

// Key drivers of the side-content walk with people and machines (harness/walk-people.mjs): what a game shows, the presses of
// one conversation as a generator (one key per tick), what each game holds, and the invented setup around a thing.
import { KEY } from './emu.mjs';
import { A, K, REC, sym } from './addr.mjs';
import { BOX_MON } from './side-drive.mjs';
import { bagAll, bagAt, bagSlots, partyMon, flag, giveItem, pos, posStr, PLAYER_PARTY_COUNT } from './game.mjs';
import { sharedStory } from './continue-bench.mjs';

export const TICK = 5;
const orNull = (name) => { try { return sym(name) & ~1; } catch { return null; } };
let S = null;
const syms = () => (S ??= {
  yesno: orNull('Task_HandleYesNoInput'), multi: orNull('Task_HandleMultichoiceInput'), grid: orNull('Task_HandleMultichoiceGridInput'),
  list: orNull('Task_ListMenuHandleInput'), shopYes: orNull('Task_CallYesOrNoCallback'), cursor: sym('sMenu#3') + 2,
});

// What one game shows: cb2, whether it is free in the field, the script menus and the functions of the active tasks
export async function screen(e) {
  const s = syms();
  const cb2 = await e.r32(A.gMain + 4), lock = await e.r8(A.sLockFieldControls), status = await e.r8(A.sGlobalScriptContextStatus);
  const t = await e.rr(A.gTasks, 16 * 0x28), tasks = [];
  for (let i = 0; i < 16; i++) if (t[i * 0x28 + 4]) tasks.push(t.readUInt32LE(i * 0x28) & ~1);
  const has = (f) => f !== null && tasks.includes(f >>> 0);
  const overworld = cb2 === (A.CB2_Overworld | 1);
  return {
    cb2, overworld, free: overworld && lock === 0 && status === 2, tasks, has: (name) => has(orNull(name)),
    yesno: has(s.yesno) || has(s.shopYes), multi: has(s.multi) || has(s.grid), list: has(s.list),
    is: (name) => (cb2 & ~1) === orNull(name),
  };
}
export const menuCursor = (e) => e.r8(syms().cursor);
export const free = async (e) => (await screen(e)).free;

// --- presses, one key per tick ---------------------------------------------------------------------------------------------
export function* wait(n) { for (let i = 0; i < n; i++) yield 0; }
export function* tap(key, after = 3) { yield key; yield* wait(after); }
// waits for `pred`, pressing `key` now and then; false when it never held
export async function* until(pred, { key = 0, every = 6, max = 300 } = {}) {
  for (let i = 0; i < max; i++) {
    if (await pred()) return true;
    yield key && i % every === every - 1 ? key : 0;
  }
  return false;
}
// The cursor of the open script menu taken to `want` (two columns where `columns` says so), then A
// the party screen's cursor from the first place to `slot`: one column in FireRed, two in Radical Red
export function* toMember(slot, after = 5) {
  const two = REC.id === 'rr41';
  for (let i = two ? slot >> 1 : slot; i > 0; i--) yield* tap(KEY.DOWN, after);
  if (two && slot & 1) yield* tap(KEY.RIGHT, after);
}
export async function* choose(e, want, columns = 1) {
  for (let i = 0; i < 24; i++) {
    const cur = await menuCursor(e);
    if (cur === want) break;
    if (columns > 1 && cur % columns !== want % columns) yield* tap(cur % columns < want % columns ? KEY.RIGHT : KEY.LEFT, 3);
    else yield* tap(cur < want ? KEY.DOWN : KEY.UP, 3);
  }
  yield* tap(KEY.A, 6);
}

// A in front of the thing until the field locks (the turn first: a press during the turn is not read). False: nobody answered
export async function* talk(e, dir, tries = 4) {
  for (let i = 0; i < tries; i++) {
    if (!(await free(e))) return true;
    yield* tap(KEY[dir], 4);
    yield KEY.A;
    for (let n = 0; n < 8; n++) { yield 0; if (!(await free(e))) return true; }
  }
  return !(await free(e));
}

// The conversation, to the field being free again. c.answers: the yes/no answers in order (the last stays; none: No); c.multi(e): the keys of a
// multiple choice; c.screens(c, s): keys of a screen of the thing's own, or null for the usual press.
export async function* converse(c, { max = 700 } = {}) {
  let quiet = 0;
  for (let t = 0; t < max; t++) {
    const s = await screen(c.e);
    if (s.free) {
      if (++quiet > 8) return true;
      yield 0;
      continue;
    }
    quiet = 0;
    const own = c.screens?.(c, s);
    if (own && (yield* own)) continue;
    if (s.yesno) {
      // the last answer stays: a shared menu asks again where the two differed
      const yes = (c.answers.length > 1 ? c.answers.shift() : c.answers[0]) ?? false;
      c.asked++;
      // a shared scene's menu goes on once both gave the same answer: the partner with nothing of its own to do says it too
      c.d.said = yes;
      yield* wait(3);
      yield* tap(yes ? KEY.A : KEY.B, REC.id === 'rr41' ? 0 : 8);
      // Radical Red's box may come up slower than the press: the same answer again, not the next one
      for (let i = 0, gone = REC.id !== 'rr41'; !gone && i < 3; i++) {
        for (let n = 0; n < 8 && !gone; n++) { gone = !(await screen(c.e)).yesno; if (!gone) yield 0; }
        if (!gone) yield yes ? KEY.A : KEY.B;
      }
    } else if (s.multi && c.multi) yield* c.multi(c);
    else if (s.is('CB2_NamingScreen') || s.is('CB2_LoadNamingScreen')) { yield* tap(KEY.START, 6); yield* tap(KEY.A, 12); }
    else if (s.multi) yield* tap(KEY.B, 6);
    else yield* tap(t % 2 ? KEY.A : 0, 2);
  }
  return false;
}

// --- what a game holds ------------------------------------------------------------------------------------------------------
export const sb1 = (e) => e.r32(A.gSaveBlock1Ptr);
const sb2key = async (e) => e.r32((await e.r32(A.gSaveBlock2Ptr)) + K.SB2_KEY);
export const money = async (e) => (((await e.r32((await sb1(e)) + K.SB1_MONEY)) ^ (await sb2key(e))) >>> 0);
export const setMoney = async (e, v) => e.w32((await sb1(e)) + K.SB1_MONEY, (v ^ (await sb2key(e))) >>> 0);
// pret global.h SaveBlock1: the coins and the PC's 30 item slots follow the money
const COINS = 4, PC_ITEMS = 8, PC_SLOTS = 30;
export const coins = async (e) => ((await e.r16((await sb1(e)) + K.SB1_MONEY + COINS)) ^ ((await sb2key(e)) & 0xffff));
export const setCoins = async (e, v) => e.w16((await sb1(e)) + K.SB1_MONEY + COINS, (v ^ (await sb2key(e))) & 0xffff);
export async function pcItems(e) {
  const b = await e.rr((await sb1(e)) + K.SB1_MONEY + PC_ITEMS, 4 * PC_SLOTS), out = {};
  for (let i = 0; i < b.length; i += 4) if (b.readUInt16LE(i)) out[b.readUInt16LE(i)] = (out[b.readUInt16LE(i)] ?? 0) + b.readUInt16LE(i + 2);
  return out;
}
// the PC's item slots set to `list` of [id, count], the rest empty
export async function setPcItems(e, list) {
  const at = (await sb1(e)) + K.SB1_MONEY + PC_ITEMS;
  for (let i = 0; i < PC_SLOTS; i++) { await e.w16(at + 4 * i, list[i]?.[0] ?? 0); await e.w16(at + 4 * i + 2, list[i]?.[1] ?? 0); }
}
export async function boxes(e) {
  const storage = await e.r32(sym('gPokemonStoragePtr')), b = await e.rr(storage + 4, 14 * 30 * BOX_MON), out = [];
  for (let at = 0; at < b.length; at += BOX_MON) if (b.readUInt32LE(at) || b.readUInt32LE(at + 4)) out.push(b.readUInt32LE(at));
  return out;
}
export async function party(e) {
  const out = [];
  for (let i = 0, n = await e.r8(PLAYER_PARTY_COUNT); i < n; i++) out.push((await partyMon(e, i)).species);
  return out;
}
export async function held(e, flags = []) {
  const bag = {};
  for (const [, id, n] of await bagAll(e)) bag[id] = (bag[id] ?? 0) + n;
  const set = {};
  for (const f of flags) set[f] = await flag(e, f);
  return {
    bag, money: await money(e), coins: await coins(e), party: await party(e), boxed: (await boxes(e)).length, pc: await pcItems(e),
    flags: set, story: (await sharedStory(e)).split(',').filter(Boolean), pos: posStr(await pos(e)),
  };
}
const delta = (a, b) => Object.fromEntries([...new Set([...Object.keys(a), ...Object.keys(b)])].map((k) => [k, (b[k] ?? 0) - (a[k] ?? 0)]).filter(([, n]) => n));
// what changed between two reads, as { bag: {id: n}, money, coins, party: n, boxed: n, pc: {id: n} }, only what moved
export function changed(a, b) {
  const out = {};
  const bag = delta(a.bag, b.bag), pc = delta(a.pc, b.pc);
  if (Object.keys(bag).length) out.bag = bag;
  if (Object.keys(pc).length) out.pc = pc;
  for (const k of ['money', 'coins', 'boxed']) if (b[k] !== a[k]) out[k] = b[k] - a[k];
  if (b.party.length !== a.party.length) out.party = b.party.length - a.party.length;
  return out;
}
const canon = (o) => JSON.stringify(o, (k, v) => (v && typeof v === 'object' && !Array.isArray(v) ? Object.fromEntries(Object.entries(v).sort()) : v));
export const same = (a, b) => canon(a) === canon(b);
export { canon };

// --- invented setup ---------------------------------------------------------------------------------------------------------
// every slot of `id` taken out of its pocket, the rest kept in order
export async function takeItem(e, id) {
  for (const pocket of ['items', 'key', 'balls', 'tms', 'berries']) {
    const at = await bagAt(e, pocket), n = bagSlots(pocket), b = await e.rr(at, 4 * n), keep = [];
    let found = false;
    for (let i = 0; i < n; i++) {
      const item = b.readUInt16LE(4 * i);
      if (item === id) found = true; else if (item) keep.push([item, b.readUInt16LE(4 * i + 2)]);
    }
    if (!found) continue;
    for (let i = 0; i < n; i++) { await e.w16(at + 4 * i, keep[i]?.[0] ?? 0); await e.w16(at + 4 * i + 2, keep[i]?.[1] ?? (await sb2key(e)) & 0xffff); }
  }
}
// the pocket filled with other things of its kind, so that nothing more fits (items from `ids`)
export async function fillPocket(e, pocket, ids) {
  const at = await bagAt(e, pocket), n = bagSlots(pocket), b = await e.rr(at, 4 * n);
  const have = new Set();
  for (let i = 0; i < n; i++) have.add(b.readUInt16LE(4 * i));
  const spare = ids.filter((x) => !have.has(x));
  for (let i = 0; i < n; i++) if (!b.readUInt16LE(4 * i)) {
    const id = spare.shift();
    if (id === undefined) break;
    await giveItem(e, id, 1, pocket);
  }
}

// fill and unfill of one pocket for the things with a `full` way. The pocket is kept as items and counts, not as bytes: the game
// moves its save blocks and their key on some screens
export function roomIn(pocket, ids) {
  const kept = new Map();
  return {
    async fill({ e, k }) {
      const at = await bagAt(e, pocket), key = (await sb2key(e)) & 0xffff, b = await e.rr(at, 4 * bagSlots(pocket));
      kept.set(k, Array.from({ length: bagSlots(pocket) }, (_, i) => [b.readUInt16LE(4 * i), b.readUInt16LE(4 * i + 2) ^ key]));
      await fillPocket(e, pocket, ids);
    },
    async unfill({ e, k }) {
      const at = await bagAt(e, pocket), key = (await sb2key(e)) & 0xffff;
      for (const [i, [id, n]] of kept.get(k).entries()) { await e.w16(at + 4 * i, id); await e.w16(at + 4 * i + 2, n ^ key); }
    },
  };
}
