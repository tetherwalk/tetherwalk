// SPDX-License-Identifier: GPL-3.0-or-later

// Healing items by keys: which one to use on whom, and the presses for it, between battles and in one. Gen 3's item ids and
// prices. No ROM or RAM address here.
import { bagAll, bagCount, cb2, inOverworld, partyMon } from './game.mjs';
import { A, sym } from './addr.mjs';
import { KEY } from './emu.mjs';

export const ITEM = { potion: 13, fullRestore: 19, maxPotion: 20, hyperPotion: 21, superPotion: 22, fullHeal: 23, revive: 24, maxRevive: 25 };
export const PRICE = { 13: 300, 19: 3000, 20: 2500, 21: 1200, 22: 700, 23: 600, 24: 1500 };
const HEALS = [ITEM.fullRestore, ITEM.maxPotion, ITEM.hyperPotion, ITEM.superPotion, ITEM.potion];
const REVIVES = [ITEM.maxRevive, ITEM.revive];
const CURES = [ITEM.fullHeal, ITEM.fullRestore];
// status1 bits (Gen 3): sleep's count, poison, burn, freeze, paralysis, bad poison
export const STATUS = { any: 0xff, lasting: 0x07 | 0x20 | 0x80 };

// The first standing Pokemon of `party` ([{ hp, status }]) with a status in `mask`, and what cures it; { item, slot } or null
export function pickCure(party, have, mask = STATUS.any) {
  const item = CURES.find((id) => (have.get(id) ?? 0) > 0);
  const slot = party.findIndex((m) => m.hp > 0 && (m.status & mask));
  return item && slot >= 0 ? { item, slot } : null;
}

// `party`: [{ hp, maxHp }] in the order the party screen shows; `have`: item id -> how many; `low`: the share of its HP under
// which a Pokemon is worth a heal. The fallen first, then the worst hurt; { item, slot } or null.
export function pickItem(party, have, low) {
  const of = (ids) => ids.find((id) => (have.get(id) ?? 0) > 0);
  const fallen = party.findIndex((m) => m.maxHp > 0 && m.hp === 0), revive = of(REVIVES);
  if (fallen >= 0 && revive) return { item: revive, slot: fallen };
  const heal = of(HEALS);
  let slot = -1;
  party.forEach((m, i) => { if (m.hp > 0 && m.hp < m.maxHp * low && (slot < 0 || m.hp / m.maxHp < party[slot].hp / party[slot].maxHp)) slot = i; });
  if (heal && slot >= 0) return { item: heal, slot };
  // a status (`status`: the party struct's condition word, only those worth a turn are asked for by the caller)
  const cure = of([ITEM.fullHeal]), ill = party.findIndex((m) => m.hp > 0 && m.status);
  return cure && ill >= 0 ? { item: cure, slot: ill } : null;
}

const wait = function* (n) { for (let i = 0; i < n; i++) yield 0; };
const press = function* (k, n = 2) { yield k; yield* wait(n); };

// In an open bag: to the Items pocket (the first), then down it to the item, whose own menu A leaves open
export async function* choose(e, item) {
  for (let i = 0; i < 6; i++) {
    if ((await e.r16(sym('gBagMenuState') + 6)) === 0) break;
    yield* press(KEY.LEFT, 12);
  }
  // up to the top first, however long the list, then straight down to where the bag has it, then one by one from there should
  // the list not be in that order
  const all = await bagAll(e), list = all.filter(([pocket]) => pocket === all.find(([, id]) => id === item)?.[0]), row = list.findIndex(([, id]) => id === item);
  for (let i = 0; i < Math.max(30, list.length + 2); i++) yield* press(KEY.UP, 1);
  for (let i = 0; i < row; i++) yield* press(KEY.DOWN, 3);
  for (let i = 0; i < 30; i++) {
    if (await inOverworld(e)) return false; // the bag closed: a key more would walk the player off
    yield* press(KEY.A, 8);
    if ((await e.r16(sym('gSpecialVar_ItemId'))) === item) return true;
    yield* press(KEY.B, 6);
    yield* press(KEY.DOWN, 3);
  }
  return false;
}

// The open party screen's cursor taken to the place `goal` tells, by where each key was seen to lead: the screen has another
// layout in FireRed, in Radical Red and in a battle shared by two (where from place 1 DOWN led to 4 and never to 5), so none is
// written down. The shortest known way is walked, else the nearest key not tried yet. Gives the places it was on
export async function* partyTo(e, there, goal) {
  const been = [], cursor = () => e.r8(sym('gPartyMenu') + 9), leads = new Map();
  for (let i = 0; i < 40 && !(await there()); i++) {
    const at = await cursor(), key = partyKey(leads, at, await goal());
    yield* press(key, 4);
    leads.set(`${at},${key}`, await cursor());
    been.push(at);
    if (i % 14 === 13) leads.clear(); // a press the game swallowed taught that its key leads nowhere
  }
  return been;
}
export function partyKey(leads, at, to) {
  const keys = to >= at ? [KEY.DOWN, KEY.RIGHT, KEY.LEFT, KEY.UP] : [KEY.UP, KEY.LEFT, KEY.RIGHT, KEY.DOWN];
  const seen = new Set([at]), queue = [[at, null]];
  let untried = null;
  for (const [n, first] of queue) {
    if (n === to && first) return first;
    for (const k of keys) {
      const next = leads.get(`${n},${k}`);
      if (next === undefined) untried ??= first ?? k;
      else if (!seen.has(next)) { seen.add(next); queue.push([next, first ?? k]); }
    }
  }
  return untried ?? keys[0];
}

// USE, on to the Pokemon, A. It is looked for by its species where the menu's cursor stands (byte 9 of gPartyMenu): in a battle
// the game keeps the party in the screen's own order while the menu is open, and with two columns DOWN alone skips slots
// `hold`: GIVE it to be held, the item's second choice, instead (YES where another is held: they are switched)
async function* give(e, { item, slot, species, pid, hold, seen }) {
  const had = await bagCount(e, item);
  if (hold) yield* press(KEY.DOWN, 6);
  yield* press(KEY.A, 40);
  const there = async () => {
    const at = await e.r8(sym('gPartyMenu') + 9);
    if (!species) return at === slot;
    if (at >= 6) return false;
    const m = await partyMon(e, at);
    return m.species === species && (pid === undefined || m.pid === pid);
  };
  const been = yield* partyTo(e, there, async () => {
    if (species) for (let n = 0; n < 6; n++) { const m = await partyMon(e, n); if (m.species === species && (pid === undefined || m.pid === pid)) return n; }
    return slot;
  });
  if (!(await there())) return `its place not reached, the cursor was on ${been}`; // nothing given: the caller's B closes the menus
  yield* press(KEY.A, 80);
  if (seen) await seen();
  yield* press(KEY.A, 40); // "... was restored"
  // over another held thing it asks first whether to switch the two: YES, once the message is read
  for (let i = 0; hold && i < 3 && (await bagCount(e, item)) >= had; i++) yield* press(KEY.A, 60);
}

// From the battle's action menu to POKeMON, on to the one with that species, HP and level (two players may bring the same
// species), and send it out. `done` says whether the party menu closed by itself
export async function* switchInBattle(e, { species, hp, level, pid }, cursor, done) {
  for (let i = 0; i < 6; i++) {
    const c = await cursor();
    if (c === 2) break;
    yield* press(c & 1 ? KEY.LEFT : KEY.DOWN, 4);
  }
  yield* press(KEY.A, 60);
  const there = async () => {
    const at = await e.r8(sym('gPartyMenu') + 9);
    if (at >= 6) return false;
    const m = await partyMon(e, at);
    return m.species === species && m.hp === hp && m.level === level && (pid === undefined || m.pid === pid);
  };
  yield* partyTo(e, there, async () => {
    for (let n = 0; n < 6; n++) { const m = await partyMon(e, n); if (m.species === species && m.hp === hp && m.level === level && (pid === undefined || m.pid === pid)) return n; }
    return 0;
  });
  if (await there()) {
    yield* press(KEY.A, 40);
    yield* press(KEY.A, 80);
  }
  const open = async () => (await cb2(e)) === (sym('CB2_UpdatePartyMenu') | 1);
  const sent = !(await open());
  for (let i = 0; i < 12 && (await open()); i++) yield* press(KEY.B, 20);
  done(sent);
}

// START, pressed until the menu is there: the game takes no key while a scene walks the player (off the S.S. Anne), and the presses
// meant for the menu would then steer the player about. The menu holds the controls with no script running, a scene with one
// (`may`: a scene that began meanwhile is no fault, the answer is false)
export async function* startMenu(e, may = false) {
  for (let i = 0; i < 20; i++) {
    const busy = (await e.r8(A.sLockFieldControls)) !== 0 || (await e.r8(A.sGlobalScriptContextStatus)) !== 2;
    if (!busy) yield KEY.START;
    for (let n = 0; n < 8; n++) yield 0;
    if (!busy && (await e.r8(A.sLockFieldControls)) !== 0 && (await e.r8(A.sGlobalScriptContextStatus)) === 2) return true;
  }
  if (may) return false;
  throw new Error(`${e.name}: the START menu does not open`);
}

// From the field: START, BAG, the item, the Pokemon, and out. `out` says whether the player is walking again
export async function* useInField(e, pick, out, done) {
  const had = await bagCount(e, pick.item);
  // medicine is taken out again once the scene is over (the Champion's begins on the player's first steps in the room)
  if (!(yield* startMenu(e, !pick.hold))) return;
  for (let i = 0; i < 10; i++) { // the start menu: POKeDEX, POKeMON, BAG
    const cur = await e.r8(sym('sStartMenuCursorPos'));
    if (cur === 2) break;
    yield* press(cur < 2 ? KEY.DOWN : KEY.UP);
  }
  yield* press(KEY.A, 40);
  // (how far it got, for the log when nothing was used)
  const got = (await cb2(e)) !== (sym('CB2_BagMenuRun') | 1) ? 'the bag did not open' : !(yield* choose(e, pick.item)) ? 'not found in the bag' : (yield* give(e, pick)) ?? 'pressed on it';
  for (let i = 0; i < 30 && !(await out()); i++) yield* press(KEY.B, 10);
  done((await bagCount(e, pick.item)) < had, got);
}

// One Rare Candy (the bag kept full by the app's own setting, `WALK_CANDY=1`), used as a player does: START, BAG, the candy, the Pokemon,
// then whatever the new level brings: its numbers, an attack to learn (`answer`: the key of that question, or null), an evolution
export async function* useCandy(e, pick, { say, answer, out, done }) {
  const level = async () => (await partyMon(e, pick.slot)).level, was = await level();
  if (!(yield* startMenu(e, true))) return;
  for (let i = 0; i < 10; i++) {
    const cur = await e.r8(sym('sStartMenuCursorPos'));
    if (cur === 2) break;
    yield* press(cur < 2 ? KEY.DOWN : KEY.UP);
  }
  yield* press(KEY.A, 40);
  const bag = sym('CB2_BagMenuRun') | 1;
  let got = '';
  if ((await cb2(e)) !== bag) got = 'the bag did not open';
  else if (!(yield* choose(e, pick.item))) got = 'not found in the bag';
  else {
    yield* press(KEY.A, 40);
    const been = yield* partyTo(e, async () => (await e.r8(sym('gPartyMenu') + 9)) === pick.slot, async () => pick.slot);
    if ((await e.r8(sym('gPartyMenu') + 9)) !== pick.slot) got = `its place not reached, the cursor was on ${been}`;
    else yield* press(KEY.A, 40);
  }
  for (let i = 0; i < 400 && !(await out()); i++) {
    const text = await say(), key = got ? null : await answer(text);
    // (no A in the start menu, in the bag or on a party that waits for a choice: it would open or use one more)
    yield* press(key ?? (got || (await cb2(e)) === bag || (await inOverworld(e)) || /won't have|Choose|Use on/i.test(text) ? KEY.B : KEY.A), 8);
  }
  done((await level()) - was, got);
}

// From the battle's action menu (FIGHT BAG over POKeMON RUN): `cursor` reads where it stands
export async function* useInBattle(e, pick, cursor, done) {
  const had = await bagCount(e, pick.item);
  for (let i = 0; i < 6; i++) {
    const c = await cursor();
    if (c === 1) break;
    yield* press(c & 2 ? KEY.UP : KEY.RIGHT, 4);
  }
  yield* press(KEY.A, 50);
  // (how far it got, for the log when nothing was used)
  const got = !(yield* choose(e, pick.item)) ? 'not found in the bag' : (yield* give(e, pick)) ?? 'pressed on it';
  // still in the bag or the party: an item that would do nothing, or a slot that is not the one meant
  const menus = [sym('CB2_BagMenuRun') | 1, sym('CB2_UpdatePartyMenu') | 1];
  for (let i = 0; i < 12 && menus.includes(await cb2(e)); i++) yield* press(KEY.B, 20);
  done((await bagCount(e, pick.item)) < had, got);
}
