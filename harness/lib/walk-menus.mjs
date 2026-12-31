// SPDX-License-Identifier: GPL-3.0-or-later

// Emerald's menus by key presses, for the walk: teaching a machine from the bag, and reading the party's moves.
import { REC, sym } from './addr.mjs';
import { KEY } from './emu.mjs';
import { bagAll, bagCount, cb2, inOverworld, PLAYER_PARTY, PLAYER_PARTY_COUNT } from './game.mjs';
import { POWER } from './walk-moves.mjs';
import { PRICE } from './walk-items.mjs';

const BAG = 2; // MENU_ACTION_BAG
const HMS = new Set([15, 19, 57, 70, 148, 249, 127, 291]);
export const ORDER = ['GAEM', 'GAME', 'GEAM', 'GEMA', 'GMAE', 'GMEA', 'AGEM', 'AGME', 'AEGM', 'AEMG', 'AMGE', 'AMEG',
  'EGAM', 'EGMA', 'EAGM', 'EAMG', 'EMGA', 'EMAG', 'MGAE', 'MGEA', 'MAGE', 'MAEG', 'MEGA', 'MEAG'];

// the four move ids of each party Pokémon (the Attacks substructure, decrypted)
export async function partyMoves(e) {
  const n = Math.min(6, await e.r8(PLAYER_PARTY_COUNT)), all = [];
  for (let slot = 0; slot < n; slot++) {
    const b = await e.rr(PLAYER_PARTY + 100 * slot, 80);
    const pid = b.readUInt32LE(0), key = pid ^ b.readUInt32LE(4), at = 32 + 12 * ORDER[pid % 24].indexOf('A');
    const w = [0, 4].flatMap((o) => { const v = (b.readUInt32LE(at + o) ^ key) >>> 0; return [v & 0xffff, v >>> 16]; });
    all.push(w);
  }
  return all;
}
export const knows = async (e, move) => (await partyMoves(e)).some((m) => m.includes(move));

const tap = async (d, e, key, wait = 40) => { await e.keys(key); await d.step(4); await e.keys(0); await d.step(wait); };

// the bag's pockets as its screen orders them, and the entry under its cursor in the open one (struct BagPosition, pret)
export const UI_POCKETS = ['items', 'balls', 'tms', 'berries', 'key'];
export const inBag = async (e) => (await cb2(e)) === (sym('CB2_BagMenuRun') | 1);
export async function bagIds(e, pocket) { return (await bagAll(e)).filter(([p]) => p === pocket).map(([, id]) => id); }
// In an open bag: to `pocket`, then the cursor onto item `item`
export async function bagSelect(d, e, pocket, item) {
  const at = sym('gBagPosition'), want = UI_POCKETS.indexOf(pocket);
  for (let i = 0; i < 6 && (await e.r8(at + 5)) !== want; i++) await tap(d, e, KEY.RIGHT, 40);
  if ((await e.r8(at + 5)) !== want) throw new Error(`${e.name}: the bag never showed its ${pocket} pocket`);
  const index = (await bagIds(e, pocket)).indexOf(item);
  if (index < 0) throw new Error(`no item ${item} in ${e.name}'s bag`);
  const under = async () => (await e.r16(at + 8 + 2 * want)) + (await e.r16(at + 18 + 2 * want));
  for (let i = 0; i < 80 && (await under()) !== index; i++) await tap(d, e, (await under()) > index ? KEY.UP : KEY.DOWN, 16);
  if ((await under()) !== index) throw new Error(`${e.name}: the bag's cursor never reached item ${item}`);
}

// In a wild battle, at the action menu of battler `i`: BAG, the ball, USE
export async function throwBall(d, e, i, ball) {
  const cursor = sym('gActionSelectionCursor') + i;
  if ((await e.r8(cursor)) & 2) await tap(d, e, KEY.UP, 16);
  if (!((await e.r8(cursor)) & 1)) await tap(d, e, KEY.RIGHT, 16);
  await tap(d, e, KEY.A, 40);
  for (let n = 0; n < 40 && !(await inBag(e)); n++) await d.step(10);
  if (!(await inBag(e))) throw new Error(`${e.name}: the bag did not open in the battle`);
  await d.step(60);
  await bagSelect(d, e, 'balls', ball);
  await tap(d, e, KEY.A, 40);
  await tap(d, e, KEY.A, 60);
}

// The "choose your Pokemon" screen before a multi battle (struct PartyMenu: menu type in the low bits of +8, the cursor at
// +9): each healthy one is entered (A opens its menu, A takes ENTER), then START to the confirm button and A.
// Returns the key to press, or null on any other party screen
const CHOOSE_HALF = 4, ENTRIES = 3, CONFIRM = 6;
export async function chooseHalf(e) {
  const menu = await e.rr(sym('gPartyMenu') + 8, 2);
  if ((menu[0] & 0x0f) !== CHOOSE_HALF) return null;
  const cursor = menu[1], n = Math.min(6, await e.r8(PLAYER_PARTY_COUNT)), healthy = [];
  for (let slot = 0; slot < n; slot++) if (await e.r16(PLAYER_PARTY + 100 * slot + 86)) healthy.push(slot);
  const chosen = [...await e.rr(sym('gSelectedOrderFromParty'), ENTRIES)].filter(Boolean);
  if (chosen.length >= Math.min(ENTRIES, healthy.length)) return cursor === CONFIRM ? 'A' : 'START';
  return nextPick(cursor, healthy.filter((slot) => !chosen.includes(slot + 1)), REC.id === 'rr41');
}

// The key towards one of the `open` places. `columns`: Radical Red's screen, places 0 2 4 and 1 3 5, where DOWN never leaves its column
export function nextPick(cursor, open, columns) {
  if (open.includes(cursor)) return 'A';
  if (!columns || cursor >= CONFIRM || open.some((slot) => ((slot ^ cursor) & 1) === 0)) return 'DOWN';
  return cursor & 1 ? 'LEFT' : 'RIGHT';
}

// The party a multi battle shows when a Pokemon falls (menu type "in battle", layout "multi"): places 1, 4 and 5 are the
// partner's and 0 is the one that fights, so the next one comes from 2 or 3 (pret, reference only). null = not that screen
const IN_BATTLE = 1, MULTI = 2;
export const OWN_BENCH = [2, 3];
export async function replaceFallen(e) {
  const menu = await e.rr(sym('gPartyMenu') + 8, 2);
  if ((menu[0] & 0x0f) !== IN_BATTLE || ((menu[0] >> 4) & 0x03) !== MULTI) return null;
  const hp = (slot) => e.r16(PLAYER_PARTY + 100 * slot + 86);
  if (await hp(0)) return 'B'; // nothing has fallen: a change was offered
  for (const slot of OWN_BENCH) if (await hp(slot)) return menu[1] === slot ? 'A' : 'DOWN';
  return null;
}

async function openBag(d, e) {
  await tap(d, e, KEY.START, 60);
  for (let i = 0; i < 10; i++) {
    const at = await e.r8(sym('sStartMenuCursorPos'));
    if ((await e.r8(sym('sCurrentStartMenuActions') + at)) === BAG) break;
    await tap(d, e, KEY.DOWN, 16);
  }
  await tap(d, e, KEY.A, 120);
}

// A healing item of the bag on the party's `slot` (a party screen's place), by keys: from the field, or in a battle at the
// action menu of battler `i`. False where the bag did not lose one (nothing to do with it there, or the game refused)
export async function useItem(d, e, { item, slot: to }, i) {
  const party = sym('CB2_UpdatePartyMenu') | 1, had = await bagCount(e, item);
  for (const o of [d.A, d.B]) await o.keys(0); // the partner holds nothing down meanwhile
  if (i === null) await openBag(d, e);
  else {
    const cursor = sym('gActionSelectionCursor') + i;
    if ((await e.r8(cursor)) & 2) await tap(d, e, KEY.UP, 16);
    if (!((await e.r8(cursor)) & 1)) await tap(d, e, KEY.RIGHT, 16);
    await tap(d, e, KEY.A, 40);
  }
  for (let n = 0; n < 40 && !(await inBag(e)); n++) await d.step(10);
  if (await inBag(e)) {
    await d.step(60);
    await bagSelect(d, e, 'items', item);
    for (let n = 0; n < 6 && (await cb2(e)) !== party; n++) await tap(d, e, KEY.A, 60);
  }
  if ((await cb2(e)) === party) {
    await d.step(60);
    const slot = typeof to === 'function' ? await to() : to; // a place only the open party screen tells
    const under = () => e.r8(sym('gPartyMenu') + 9);
    for (let n = 0; n < 12 && (await under()) !== slot; n++) await tap(d, e, KEY.DOWN, 30);
    if ((await under()) === slot) await tap(d, e, KEY.A, 150);
    if ((await bagCount(e, item)) < had) await tap(d, e, KEY.A, 120);
  }
  // out of whatever is still open
  const menus = [sym('CB2_BagMenuRun') | 1, party];
  const open = async () => menus.includes(await cb2(e)) || (i === null && (!(await inOverworld(e)) || (await e.r8(sym('sLockFieldControls'))) !== 0));
  for (let n = 0; n < 20 && (await open()); n++) await tap(d, e, KEY.B, 90);
  await d.step(60);
  return (await bagCount(e, item)) < had;
}

// One Rare Candy on party place `slot` from the field's bag, then whatever the new level brings: its numbers, an attack to learn
// (`answer`: the key of that question, or null), an evolution. Returns whether the level rose
export async function useCandy(d, e, slot, { item, say, answer }) {
  const party = sym('CB2_UpdatePartyMenu') | 1, level = () => e.r8(PLAYER_PARTY + 100 * slot + 84), was = await level();
  const under = () => e.r8(sym('gPartyMenu') + 9);
  for (const o of [d.A, d.B]) await o.keys(0); // the partner holds nothing down meanwhile
  await openBag(d, e);
  for (let n = 0; n < 40 && !(await inBag(e)); n++) await d.step(10);
  if (await inBag(e)) {
    await d.step(60);
    await bagSelect(d, e, 'items', item);
    for (let n = 0; n < 6 && (await cb2(e)) !== party; n++) await tap(d, e, KEY.A, 60);
  }
  let asked = false;
  if ((await cb2(e)) === party) {
    await d.step(60);
    for (let n = 0; n < 12 && (await under()) !== slot; n++) await tap(d, e, KEY.DOWN, 30);
    if ((asked = (await under()) === slot)) await tap(d, e, KEY.A, 60);
  }
  for (let n = 0; n < 200; n++) {
    const field = await inOverworld(e);
    if (field && (await e.r8(sym('sLockFieldControls'))) === 0) break;
    const text = await say(), key = asked ? await answer(text) : null;
    // (no A in the start menu, in the bag or on a party that waits for a choice: it would open or use one more)
    await tap(d, e, key ?? (!asked || field || (await inBag(e)) || /won't have|Choose|Use on/i.test(text) ? KEY.B : KEY.A), 40);
  }
  await d.step(30);
  return (await level()) > was;
}

// Buys at the counter, facing the clerk: as many of `item` as make the bag hold `count`, or as `money` pays for. `row` is the
// item's place on the clerk's list. A is pressed until the screen leaves the field for that list: a town's clerk has one page
// more to say than the League's, and the walk may have opened the talk already. Returns what the bag then holds
export async function buyAt(d, e, { item, count, row, money }) {
  const had = await bagCount(e, item), n = Math.min(count - had, PRICE[item] ? Math.floor(money / PRICE[item]) : count);
  if (n <= 0) return had;
  for (const o of [d.A, d.B]) await o.keys(0); // the partner holds nothing down meanwhile
  for (let i = 0; i < 8 && (await inOverworld(e)); i++) await tap(d, e, KEY.A, 120);
  if (await inOverworld(e)) throw new Error(`${e.name}: the clerk's list never opened`);
  await d.step(90);
  for (let i = 0; i < row; i++) await tap(d, e, KEY.DOWN, 20);
  await tap(d, e, KEY.A, 240); // "how many?"
  for (let i = 1; i < n; i++) await tap(d, e, KEY.UP, 24);
  await tap(d, e, KEY.A, 150); // "that will be ..."
  await tap(d, e, KEY.A, 150); // yes
  await tap(d, e, KEY.A, 120); // "here you go"
  // out of the list, the shop's menu and the goodbye
  const free = async () => (await inOverworld(e)) && (await e.r8(sym('sLockFieldControls'))) === 0;
  for (let i = 0; i < 20 && !(await free()); i++) await tap(d, e, KEY.B, 90);
  const has = await bagCount(e, item);
  if (has <= had) throw new Error(`${e.name}: item ${item}: none of ${n} bought by keys`);
  return has; // fewer than meant where the quantity box dropped a press: the caller's count of the bag says it
}

// Teaches the machine `item` (its move `move`) to party Pokémon `slot`, from the bag: over the weakest move that is no HM
export async function teach(d, e, { item, move, slot = 0 }) {
  const party = sym('CB2_UpdatePartyMenu') | 1, moves = (await partyMoves(e))[slot];
  const forget = moves.map((m, i) => ({ i, n: m === 0 ? -1 : HMS.has(m) ? 1e9 : POWER[m]?.[0] ?? 0 })).sort((a, b) => a.n - b.n)[0];
  await openBag(d, e);
  await bagSelect(d, e, 'tms', item);
  for (let i = 0; i < 12 && (await cb2(e)) !== party; i++) await tap(d, e, KEY.A, 90);
  if ((await cb2(e)) !== party) throw new Error(`${e.name}: the party screen never opened for machine ${item}`);
  await d.step(60);
  // gPartyMenu.slotId: the screen drops keys while it fades in, so the cursor is read, not counted
  const under = () => e.r8(sym('gPartyMenu') + 9);
  for (let i = 0; i < 12 && (await under()) !== slot; i++) await tap(d, e, KEY.DOWN, 30);
  if ((await under()) !== slot) throw new Error(`${e.name}: the party cursor never reached slot ${slot}`);
  await tap(d, e, KEY.A, 20);
  if (forget.n >= 0) { // a full list: "delete a move?" yes, then the move on the summary screen
    for (let i = 0; i < 12 && (await cb2(e)) === party; i++) await tap(d, e, KEY.A, 90);
    await d.step(100);
    const setup = await cb2(e);
    for (let i = 0; i < 40 && (await cb2(e)) === setup; i++) await d.step(60);
    await d.step(60);
    for (let i = 0; i < forget.i; i++) await tap(d, e, KEY.DOWN, 20);
    await tap(d, e, KEY.A, 20);
  }
  await d.step(400);
  // the Pokemon taught, not the party: another one may know the move already
  const has = async () => (await partyMoves(e))[slot].includes(move);
  for (let i = 0; i < 9 && !(await has()); i++) await tap(d, e, KEY.A, 150);
  // back in the field with the menus shut: the callback is the field's again while the Start menu is still open
  const shut = async () => (await inOverworld(e)) && (await e.r8(sym('sLockFieldControls'))) === 0;
  for (let i = 0; i < 20 && !(await shut()); i++) await tap(d, e, KEY.B, 90);
  await d.step(60);
  if (!(await shut())) throw new Error(`${e.name}: the menus did not close after machine ${item}`);
  if (!(await has())) throw new Error(`${e.name}: move ${move} was not learnt from machine ${item}`);
}
