// SPDX-License-Identifier: GPL-3.0-or-later

// What the walk towards the League needs besides walking: legs made of story steps, the team given by memory (the walk tests
// the story, not the robot's strength: every use is printed as HELP), and the Strength boulders. No ROM or RAM address here.
import { talkSpots, DIRS } from './nav.mjs';
import { PLAYER_PARTY, PLAYER_PARTY_COUNT, inOverworld, bagCount, flag, cb2 } from './game.mjs';
import { A, K, sym } from './addr.mjs';
import { PRICE, startMenu } from './walk-items.mjs';
import { KEY } from './emu.mjs';
import { giveUpSlot, moveTable } from './walk-team.mjs';

// --- the team -----------------------------------------------------------------------------------------------------------

// The memory help, behind one switch (WALK_HELP=1) and of levels and stats alone: healing, shopping, teaching and the Pokemon
// that carry an HM are always by keys
export const HELP = process.env.WALK_HELP === '1';
export const MOVE = { cut: 15, surf: 57, strength: 70 };
const LEVEL = 100, EXP = 1059860, MAX_HP = 400, STAT = 250;
// the order of a Gen 3 party mon's four substructs by personality % 24 (pret, reference only)
const ORDERS = ['GAEM', 'GAME', 'GEAM', 'GEMA', 'GMAE', 'GMEA', 'AGEM', 'AGME', 'AEGM', 'AEMG', 'AMGE', 'AMEG', 'EGAM', 'EGMA', 'EAGM', 'EAMG',
  'EMGA', 'EMAG', 'MGAE', 'MGEA', 'MAGE', 'MAEG', 'MEGA', 'MEAG'];

// A party struct read apart: its encrypted part opened (vanilla games encrypt and shuffle it, CFRU stores it in the clear and
// in order)
async function open(e, hack, slot) {
  const at = PLAYER_PARTY + slot * 100, mon = Buffer.from(await e.rr(at, 100)), pers = mon.readUInt32LE(0);
  const key = hack ? 0 : (pers ^ mon.readUInt32LE(4)) >>> 0, secure = Buffer.from(mon.subarray(32, 80)), order = hack ? 'GAEM' : ORDERS[pers % 24];
  const crypt = () => { for (let i = 0; i < 48; i += 4) secure.writeUInt32LE((secure.readUInt32LE(i) ^ key) >>> 0, i); };
  crypt();
  return { at, mon, secure, crypt, growth: order.indexOf('G') * 12, attacks: order.indexOf('A') * 12 };
}

// The moves of one Pokemon of the party (read only)
export async function movesOf(e, hack, slot) {
  const { secure, attacks } = await open(e, hack, slot);
  return [0, 1, 2, 3].map((i) => secure.readUInt16LE(attacks + 2 * i));
}

// The moves of every Pokemon of the party, slot by slot (read only)
export async function partyMoves(e, hack) {
  const out = [], n = Math.min(6, await e.r8(PLAYER_PARTY_COUNT));
  for (let slot = 0; slot < n; slot++) out.push(await movesOf(e, hack, slot));
  return out;
}

// WALK_HELP only: every Pokemon of the party at level 100 with high stats. Its moves stay what it learned. Returns every
// Pokemon as it was found (`raised`: for the HELP line): the whole team, because no nurse stands between the Elite Four's rooms
export async function strengthen(e, hack) {
  const n = Math.min(6, await e.r8(PLAYER_PARTY_COUNT)), team = [];
  for (let slot = 0; slot < n; slot++) {
    const { at, mon, secure, crypt, growth, attacks } = await open(e, hack, slot);
    const moves = [0, 1, 2, 3].map((i) => `${secure.readUInt16LE(attacks + 2 * i)}x${secure[attacks + 8 + i]}`);
    const raised = mon[84] !== LEVEL;
    team.push({ raised, text: `species ${secure.readUInt16LE(growth)} at level ${mon[84]}, moves x PP ${moves.join(' ')}` });
    if (!raised) continue;
    secure.writeUInt32LE(EXP, growth + 4);
    let sum = 0;
    for (let i = 0; i < 48; i += 2) sum = (sum + secure.readUInt16LE(i)) & 0xffff;
    mon.writeUInt16LE(sum, 28);
    crypt();
    secure.copy(mon, 32);
    mon[84] = LEVEL;
    for (const o of [86, 88]) mon.writeUInt16LE(MAX_HP, o);
    for (let i = 0; i < 5; i++) mon.writeUInt16LE(STAT, 90 + i * 2);
    for (let i = 0; i < 100; i += 4) await e.w32(at + i, mon.readUInt32LE(i));
  }
  return team;
}

// --- menus by keys ------------------------------------------------------------------------------------------------------

const ITEM_TM_CASE = 364;
// An HM taught from the bag, key by key, as a player does it: START, BAG, the key items, the TM Case, the HM, the Pokemon in
// `slot`, and the status move given up for it where it knows four. Each yield is one press (0 = a tick waited).
export async function* teach(e, hack, { item, move, slot }, keep) {
  const wait = function* (n) { for (let i = 0; i < n; i++) yield 0; };
  const press = function* (k, n = 2) { yield k; yield* wait(n); };
  const chosen = () => e.r16(sym('gSpecialVar_ItemId'));
  const knows = async () => (await partyMoves(e, hack))[slot]?.includes(move);
  yield* startMenu(e);
  for (let i = 0; i < 10; i++) { // the start menu: POKeDEX, POKeMON, BAG
    const cur = await e.r8(sym('sStartMenuCursorPos'));
    if (cur === 2) break;
    yield* press(cur < 2 ? KEY.DOWN : KEY.UP);
  }
  yield* press(KEY.A, 30);
  for (let i = 0; i < 6; i++) { // the key items' pocket
    const pocket = await e.r16(sym('gBagMenuState') + 6);
    if (pocket === 1) break;
    yield* press(pocket < 1 ? KEY.RIGHT : KEY.LEFT, 8);
  }
  for (let i = 0; i < 24; i++) yield* press(KEY.UP, 1);
  for (let i = 0; i < 24; i++) {
    yield* press(KEY.A, 8);
    if ((await chosen()) === ITEM_TM_CASE) break;
    yield* press(KEY.B, 6);
    yield* press(KEY.DOWN, 3);
  }
  yield* press(KEY.A, 40); // open it
  for (let i = 0; i < 40; i++) yield* press(KEY.UP, 1);
  for (let i = 0; i < 60; i++) {
    yield* press(KEY.A, 8);
    if ((await chosen()) === item) break;
    yield* press(KEY.B, 6);
    yield* press(KEY.DOWN, 3);
  }
  yield* press(KEY.A, 40); // USE: the party opens
  // to the slot by where the menu says its cursor is (byte 9 of gPartyMenu): with two columns DOWN skips every other slot,
  // and the second one is only come to by UP from the fourth
  for (const key of [KEY.DOWN, KEY.DOWN, KEY.DOWN, KEY.DOWN, KEY.DOWN, KEY.RIGHT, KEY.UP, KEY.DOWN, KEY.DOWN]) {
    if ((await e.r8(sym('gPartyMenu') + 9)) === slot) break;
    yield* press(key, 4);
  }
  const party = await e.r32(A.gMain + 4);
  let forgot = false;
  yield* press(KEY.A, 20);
  for (let i = 0; i < 60 && !(await knows()); i++) {
    if (!forgot && (await e.r32(A.gMain + 4)) !== party) { // the summary's list of moves, the first one marked
      yield* wait(20);
      const give = giveUpSlot(await moveTable(e), (await partyMoves(e, hack))[slot], keep);
      for (let n = 0; n < give; n++) yield* press(KEY.DOWN, 4);
      yield* press(KEY.A, 20);
      forgot = true;
    } else yield* press(KEY.A, 12);
  }
  for (let i = 0; i < 30; i++) { // out of every menu
    if ((await inOverworld(e)) && !(await e.r8(A.sLockFieldControls))) break;
    yield* press(KEY.B, 10);
  }
}

// The Pokemon in `slot` of the party put at its head, key by key: START, POKeMON, it, SWITCH, the first place
export async function* toHead(e, slot) {
  const wait = function* (n) { for (let i = 0; i < n; i++) yield 0; };
  const press = function* (k, n = 4) { yield k; yield* wait(n); };
  // the party menu's cursors: byte 9 of gPartyMenu picks the Pokemon, byte 10 the place it changes with
  const cursorTo = async function* (byte, want) {
    for (const key of [KEY.DOWN, KEY.UP, KEY.LEFT, KEY.RIGHT, KEY.DOWN, KEY.LEFT, KEY.UP]) {
      if ((await e.r8(sym('gPartyMenu') + byte)) === want) break;
      yield* press(key, 6);
    }
  };
  yield* startMenu(e);
  for (let i = 0; i < 10; i++) { // the start menu: POKeDEX, POKeMON
    const cur = await e.r8(sym('sStartMenuCursorPos'));
    if (cur === 1) break;
    yield* press(cur < 1 ? KEY.DOWN : KEY.UP);
  }
  yield* press(KEY.A, 60);
  yield* cursorTo(9, slot);
  yield* press(KEY.A, 30);
  // the Pokemon's own menu ends SWITCH, ITEM, CANCEL, whatever field moves stand above: three UPs from the top
  for (let i = 0; i < 3; i++) yield* press(KEY.UP, 6);
  yield* press(KEY.A, 30);
  yield* cursorTo(10, 0);
  yield* press(KEY.A, 60);
  for (let i = 0; i < 30; i++) { // out of every menu
    if ((await inOverworld(e)) && !(await e.r8(A.sLockFieldControls))) break;
    yield* press(KEY.B, 10);
  }
}

// each player's own Pokemon of that species (`species`: A's, B's), the second of the party, goes to its head
export const atHead = (...species) => ({
  head: true,
  until: (s, k) => s.lead?.species === species[k], want: () => null });

// A player with nothing to do, at the counter the partner's step heals at: two tiles back, or the partner waits for ever
export function makeWay(ctx, k, s) {
  const mate = ctx.me[1 - k];
  if (!ctx.list?.[mate.step]?.heal || mate.healed || mate.pos?.map !== s.map) return null;
  const nurse = ctx.at.centers[0].objects.filter((o) => ctx.at.centers.every((c) => c.objects.some((q) => q.gfx === o.gfx))).sort((a, b) => a.y - b.y)[0];
  const here = ctx.world.maps.get(s.map)?.objects.find((o) => o.gfx === nurse.gfx);
  if (!here || !around(ctx, s.map, here.x, here.y).some((t) => t.x === s.x && t.y === s.y)) return null;
  return { walk: (t) => t.map === s.map && t.y >= s.y + 2, id: 'make way' };
}

// Radical Red's clerks sell by badges: a chain of `checkflag` (2b) and `goto_if` set (06 01), the highest badge first, each to
// a list of its own, then a `goto` (05) to the list of a player with none. Where that chain leads now, or null without one
async function byBadges(e, script) {
  for (let i = 0; i + 9 <= script.length; i++) {
    if (script[i] !== 0x2b || script[i + 3] !== 0x06 || script[i + 4] !== 1) continue;
    if (await flag(e, script.readUInt16LE(i + 1))) return script.readUInt32LE(i + 5);
    if (script[i + 9] === 0x05) return script.readUInt32LE(i + 10);
    i += 8;
  }
  return null;
}

// The items a map's clerk sells, in the menu's order: the list the clerk's script gives the shop (its `pokemart` command, 86)
// (with `wanted`, the clerk who sells that, where a floor has several)
export async function stock(e, m, wanted = null) {
  for (const o of m.objects) {
    if (!o.script) continue;
    const long = await e.rr(o.script, 128), to = await byBadges(e, long);
    const there = to ? await e.rr(to, 8) : null;
    const script = there?.[0] === 0x86 ? there : long.subarray(0, 64);
    for (let i = 0; i < script.length - 4; i++) {
      const at = script[i] === 0x86 ? script.readUInt32LE(i + 1) : 0;
      if (![8, 9].includes(at >>> 24)) continue; // a pointer into the cartridge
      const list = await e.rr(at, 40), items = [];
      for (let n = 0; n < 40 && list.readUInt16LE(n); n += 2) items.push(list.readUInt16LE(n));
      // what every shop of the early story sells at least one of: Poke, Great and Ultra Ball, the potions
      if (items.includes(wanted) || items.some((id) => [2, 3, 4, 13, 19, 20, 21, 22].includes(id))) return { lid: o.lid, items };
    }
  }
  return null;
}

// the money in the player's purse, as the save keeps it (encrypted with the save's key)
const money = async (e) => (((await e.r32((await e.r32(A.gSaveBlock1Ptr)) + K.SB1_MONEY)) ^
  (await e.r32((await e.r32(A.gSaveBlock2Ptr)) + K.SB2_KEY))) >>> 0);

// The row under the cursor of the open list of `total` rows, or null while there is none: a list menu keeps its template in its
// task's data (gTasks: 16 of 0x28 bytes, in use at 4, data at 8; rows in all at data 0xC, the scroll at 0x18, the row at 0x1A)
async function listRow(e, total) {
  const t = await e.rr(A.gTasks, 16 * 0x28);
  for (let i = 0; i < 16; i++) {
    const at = i * 0x28, items = t.readUInt32LE(at + 8);
    if (t[at + 4] && items >>> 24 === 2 && t.readUInt16LE(at + 8 + 0xc) === total) return t.readUInt16LE(at + 8 + 0x18) + t.readUInt16LE(at + 8 + 0x1a);
  }
  return null;
}

// Bought at the counter key by key, facing the clerk: A, BUY, down the list to the item, the number, YES, and out: as many as
// make the bag hold `count`, or as the money pays for. Throws where the bag did not get them (the menus were not where a
// player finds them)
export async function* buy(e, m, { item, count: wanted, price = PRICE[item], optional }, bought) {
  const wait = function* (n) { for (let i = 0; i < n; i++) yield 0; };
  const press = function* (k, n = 4) { yield k; yield* wait(n); };
  const shop = await stock(e, m, item), row = shop?.items.indexOf(item) ?? -1;
  // `optional`: a clerk who does not sell it yet is left, and the leg goes on without
  if (row < 0 && optional) { console.log(`  ${m.name ?? m.key} does not sell item ${item}: gone without`); bought(); return; }
  if (row < 0) throw new Error(`${m.name ?? m.key} does not sell item ${item}: ${shop?.items.join(' ') ?? 'no shop list'}`);
  const had = await bagCount(e, item);
  const count = Math.min(wanted - had, price ? Math.floor((await money(e)) / price) : wanted);
  if (count <= 0) { bought(); return; }
  // The game may swallow an A right after the last sale's goodbye, and the clerk answers nobody for a while when the partner
  // is buying too: pressed again until the screen locks, or every press after it would land one menu late (in SELL)
  yield* wait(8);
  for (let i = 0; i < 60 && !(await e.r8(A.sLockFieldControls)); i++) yield* press(KEY.A, 20);
  if (!(await e.r8(A.sLockFieldControls))) throw new Error(`item ${item}: the clerk does not answer`);
  yield* wait(40); // "May I help you?"
  // A on BUY, until the list is open: a press the game did not take is pressed again
  const total = shop.items.length + 1, seen = [];
  for (let i = 0; i < 8 && (await listRow(e, total)) === null; i++) {
    seen.push(`${(await cb2(e)).toString(16)}/${await e.r8(A.sLockFieldControls)}`);
    yield* press(KEY.A, 80);
  }
  yield* wait(40);
  // by where the list says its cursor is: a DOWN pressed while the list is still fading in is lost, and the next row is bought
  for (let i = 0; i < 40; i++) {
    const at = await listRow(e, total);
    if (at === row) break;
    if (at === null) yield* wait(10);
    else yield* press(at < row ? KEY.DOWN : KEY.UP, 8);
  }
  if ((await listRow(e, total)) !== row) throw new Error(`item ${item}: the shop's cursor never stood on row ${row} (${await listRow(e, total)}; ${seen.join(' ')})`);
  yield* press(KEY.A, 60); // "Certainly. How many?"
  for (let i = 1; i < count; i++) yield* press(KEY.UP, 6);
  yield* press(KEY.A, 60); // "... that will be $x"
  yield* press(KEY.A, 60); // YES
  yield* press(KEY.A, 30); // "Here you are"
  for (let i = 0; i < 40; i++) { // out of the list, the shop's menu and the goodbye
    if ((await inOverworld(e)) && !(await e.r8(A.sLockFieldControls))) break;
    yield* press(KEY.B, 20);
  }
  const has = await bagCount(e, item);
  if (has <= had) throw new Error(`item ${item}: none of ${count} bought by keys`);
  bought();
}

// --- legs made of steps -------------------------------------------------------------------------------------------------

// A leg whose players each go through `list` in order. A step: { until(s, k, ctx), want(ctx, k, s), no?, pick? }; it is over
// once `until` holds, and stays over. `no`: the game's yes/no questions are answered No during it; `pick`: the entry of a
// multiple-choice menu; `fights`: a wild battle of this step is fought, not run from.
export function stepLeg(id, title, list, opts = {}) {
  const step = (ctx, k, s) => {
    const me = ctx.me[k];
    me.step ??= 0;
    // judged only with the player free: as a battle or a map loads the game moves its save blocks, and the flags read then are
    // noise that would end a step never done
    while (s.free && me.step < list.length && list[me.step].until(s, k, ctx)) {
      me.step++;
      me.picked = false;
      me.healed = false;
      me.bought = false;
      me.low = false;
      me.mended = false;
      me.tries = 0;
      console.log(`  [${id}] ${'AB'[k]}: step ${me.step}/${list.length} over at ${s.map} (${s.x},${s.y})`);
    }
    return me.step;
  };
  return { id, title, frames: 60 * 60 * 40, team: true, flee: true, list,
    want: (ctx, k, s) => list[step(ctx, k, s)]?.want(ctx, k, s) ?? null,
    done: (ctx, k, s) => step(ctx, k, s) >= list.length,
    ...opts };
}

const keyOf = (ctx, name) => ctx.at.by(name).key;
export const onMap = (key) => ({ walk: (t) => t.map === key, id: `map ${key}` });

// the player stands on that map
export const go = (name, extra = {}) => ({ until: (s, k, ctx) => s.map === keyOf(ctx, name), want: (ctx) => onMap(keyOf(ctx, name)), ...extra });

// both have stood on that map, whoever gets there first waiting on it: a way that opens only to the pair is walked by the pair
export const together = (name) => {
  const step = { until: (s, k, ctx) => { if (s.map === keyOf(ctx, name)) (ctx.me[k].stoodOn ??= new Set()).add(step); return ctx.me.every((m) => m.stoodOn?.has(step)); },
    want: (ctx) => onMap(keyOf(ctx, name)) };
  return step;
};

// stands where it is until its six are over that part of their HP, or it has nothing more to give them
export const mended = (part) => ({ mend: part, until: (s, k, ctx) => !!ctx.me[k].mended, want: () => null });

// on that tile (or until `until`)
export const tile = (name, x, y, until, extra = {}) => ({
  until: until ?? ((s, k, ctx) => s.map === keyOf(ctx, name) && s.x === x && s.y === y),
  want: (ctx) => { const key = keyOf(ctx, name); return { walk: (t) => t.map === key && t.x === x && t.y === y, id: `tile ${key} ${x},${y}` }; }, ...extra });

// next to the object `lid` of that map, where it stands now when it is on screen
export function objectAt(ctx, s, name, lid) {
  const key = keyOf(ctx, name), o = s.live.find((t) => t.map === key && t.lid === lid) ?? ctx.world.maps.get(key).objects.find((t) => t.lid === lid);
  if (!o) throw new Error(`no object ${lid} on ${name}`);
  return o;
}
export function talkTo(ctx, s, name, lid) {
  const key = keyOf(ctx, name), o = objectAt(ctx, s, name, lid);
  // from another map too the way is to the person: a floor may have parts that do not meet, and "any tile of it" led by a warp
  // panel into Silph's shut part of 7F, out of it by the same panel, and in again for ever. `far`: that map will do when no way
  // to where they stand is known (they may be somewhere else by then)
  return { spots: around(ctx, key, o.x, o.y), id: `talk ${key}:${lid} ${o.x},${o.y}`, ...(s.map !== key && { far: key }) };
}
export const around = (ctx, key, x, y) => talkSpots(ctx.world, ctx.world.maps.get(key), x, y).map((t) => ({ map: key, ...t }));
export const talk = (name, lid, until, extra = {}) => ({ until, want: (ctx, k, s) => talkTo(ctx, s, name, lid), ...extra });

// face what is at a tile and press A (a sign, a statue, a poster)
export const examine = (name, x, y, until, extra = {}) => ({
  // aimed at the thing itself from any map: a floor may have parts that do not meet, reached by different stairs
  until, want: (ctx) => { const key = keyOf(ctx, name); return { spots: around(ctx, key, x, y).filter((t) => !extra.face || t.dir === extra.face), id: `examine ${key} ${x},${y}` }; }, ...extra });

// an HM taught to one of the two (`who`), into the Pokemon in `slot` of its party, or into its `species` wherever it stands
export const learn = (who, item, move, slot = 0, species = null) => ({
  until: (s, k, ctx) => k !== who || !!(species ? ctx.me[k].party?.some((m) => m.includes(move)) : ctx.me[k].party?.[slot]?.includes(move)),
  want: () => null, teach: { item, move, slot, species } });

// The nurse of that town's center heals: talked to across the counter, the step over once the game has taken the player in
export function heal(name) {
  return { heal: true, until: (s, k, ctx) => !!ctx.me[k].healed && s.free,
    want: (ctx, k, s) => {
      const key = keyOf(ctx, name);
      if (s.map !== key) return onMap(key);
      // the person every center has, the topmost of them
      const nurse = ctx.at.centers[0].objects.filter((o) => ctx.at.centers.every((c) => c.objects.some((q) => q.gfx === o.gfx))).sort((a, b) => a.y - b.y)[0];
      const o = ctx.world.maps.get(key).objects.filter((q) => q.gfx === nurse.gfx)[0];
      return { spots: around(ctx, key, o.x, o.y), id: 'nurse' };
    } };
}

// Bought from the clerk of that shop (`shop`: { item, count }); the runner plays the counter's menus once the player is there.
// `lid`: the clerk's local id, where the floor has several (a department store)
export const shopping = (name, item, count, price, optional = false, lid = 1) => ({
  shop: { item, count, price, optional },
  until: (s, k, ctx) => !!ctx.me[k].bought && s.free,
  want: (ctx, k, s) => {
    const key = keyOf(ctx, name);
    if (s.map !== key) return onMap(key);
    // the clerk stands behind the counter of every Mart as its first person
    const o = objectAt(ctx, s, name, lid);
    return { spots: around(ctx, key, o.x, o.y), id: 'clerk' };
  },
});

export const CANDY = process.env.WALK_CANDY === '1';
// (three levels more for each battle lost in the leg, as the training asks. One that has fainted takes no candy: the nurse of the map
// `center` first. Seen: the second player's starter went against Giovanni two levels under the rest of its team)
export const candied = (count, to, center = null) => {
  const nurse = center && heal(center);
  const step = { heal: !!nurse, candies: { count, to: (ctx, k) => Math.min(100, to + 3 * (ctx.me[k].losses ?? 0)) },
    until: (s, k, ctx) => {
      const me = ctx.me[k], l = s.party?.slice(0, count) ?? (s.lead ? [s.lead] : []), asked = step.candies.to(ctx, k);
      const down = !!nurse && l.some((m) => m.hp === 0 && m.level < asked);
      if (down && me.nursed !== step) { me.nursed = step; me.healed = false; }
      if (!down && me.nursed === step) { me.nursed = null; me.healed = false; }
      return !!l.length && !down && (l.every((m) => m.level >= asked) || me.fed === step);
    },
    want: (ctx, k, s) => (nurse && ctx.me[k].nursed === step ? nurse.want(ctx, k, s) : null) };
  return step;
};
export const CAPPED = 9000; // ticks, 40 minutes of game time, without one level gained
export function train(name, center, level, spot = null) {
  if (CANDY && level && level <= 100) return candied(1, level, center);
  const nurse = heal(center);
  // after a lost battle the leg starts again with more to learn: three levels for each. Radical Red's own cap may lie under
  // that (four losses to Erika asked for 48, and 47 is as far as it goes there): no level gained for long ends it too
  const step = { heal: true, fights: true,
    until: (s, k, ctx) => {
      const me = ctx.me[k], now = s.lead?.level ?? 0, losses = me.losses ?? 0, was = me.trained;
      const same = was?.step === step && was.now === now;
      // (counted anew after a loss: the way to the leader and back is no training; a cap once seen stays seen)
      if (!same || was.losses !== losses) me.trained = { step, now, losses, tick: ctx.tick, capped: same && was.capped };
      if (ctx.tick - me.trained.tick > CAPPED) me.trained.capped = true;
      return (now >= Math.min(100, level + 3 * losses) || me.trained.capped) && !me.low;
    },
    want: (ctx, k, s) => {
      const me = ctx.me[k], key = keyOf(ctx, name);
      if (s.lead && (s.lead.hp < s.lead.maxHp * 0.4 || me.healWanted)) me.low = true;
      if (me.low && me.healed && s.lead.hp === s.lead.maxHp) { me.low = false; me.healed = false; me.healWanted = false; }
      if (me.low) return nurse.want(ctx, k, s);
      if (spot?.inside) return { grind: { inside: key } };
      // a box of a cave is walked to from inside it: its barriers are open in the game's map alone, not in the cartridge's
      if (spot && s.map !== key) return onMap(key);
      // the grass of that map is the goal from anywhere: the way to it may leave the map (a route's gatehouse) and come back
      return { grind: spot ?? true, on: key };
    } };
  return step;
}

// The tiles walked to from a boss without a warp: a tile that is near in a straight line may be across a wall, in another
// room (Sabrina's gym), and a partner standing there never answers the leader's scene
export function roomOf(m, x, y) {
  const seen = new Set([y * m.w + x]), todo = [[x, y]];
  while (todo.length) {
    const [a, b] = todo.pop();
    for (const [dx, dy] of Object.values(DIRS)) {
      const c = a + dx, d = b + dy, i = d * m.w + c;
      if (c < 0 || d < 0 || c >= m.w || d >= m.h || seen.has(i) || m.col[i] !== 0 || Math.max(Math.abs(c - x), Math.abs(d - y)) > 8) continue;
      seen.add(i);
      todo.push([c, d]);
    }
  }
  return (t) => seen.has(t.y * m.w + t.x);
}

// whether this player, by `boss`, is on its way to talk to the boss of its present step
export const talking = (me) => me.boss !== undefined && me.boss === me.step;

// A gym leader (or any boss) for both: the host talks once the partner is in the room and near, the partner waits close by
// (a pair battle takes both in; a leader fought alone is then talked to by the partner, until the badge is its own)
export const boss = (name, lid, until, extra = {}) => ({
  until,
  want: (ctx, k, s) => {
    const key = keyOf(ctx, name);
    if (s.map !== key) return onMap(key);
    const o = objectAt(ctx, s, name, lid);
    const inRoom = roomOf(ctx.world.maps.get(key), o.x, o.y);
    const near = (t) => t.map === key && [2, 3, 4].includes(Math.max(Math.abs(t.x - o.x), Math.abs(t.y - o.y))) && inRoom(t);
    const mate = ctx.me[1 - k].pos;
    if (k === 1 && !(mate && until(mate, 0, ctx))) return { walk: near, id: `near ${key}:${lid}` };
    // the host talks with the partner near, and out of its bag: whoever is in a menu then is left out, and the leader's whole
    // team falls on the host alone (`fit`: the partner's last look at its party found nothing to heal, a moment ago)
    const me = ctx.me[k], was = talking(me);
    me.boss = undefined;
    if (k === 0 && mate && !until(mate, 1, ctx)) {
      if (!(!ctx.me[1].macro && (was || ctx.tick - (ctx.me[1].fit ?? -99) <= 24) && mate.map === key && Math.max(Math.abs(mate.x - o.x), Math.abs(mate.y - o.y)) <= 6 && inRoom(mate))) return { walk: near, id: `near ${key}:${lid}` };
      me.boss = me.step;
    }
    return { spots: around(ctx, key, o.x, o.y), id: `boss ${key}:${lid}` };
  },
  ...extra,
});

// --- the field ----------------------------------------------------------------------------------------------------------

export const CUT_TREE = 95; // the graphics of the tree Cut removes
const STRENGTH_ON = 0x805; // FLAG_SYS_USE_STRENGTH: asked once per map, at any boulder

// The collision of the map a game stands on, as it is now: doors, barriers and beams are changed by script, per game
export async function liveMap(e, m) {
  const head = await e.rr(sym('gBackupMapLayout'), 12), w = head.readInt32LE(0);
  const cells = await e.rr(head.readUInt32LE(8), 2 * w * (m.h + 2 * K.MAP_OFFSET));
  const col = m.col.slice(), beh = m.beh.slice();
  for (let y = 0; y < m.h; y++) for (let x = 0; x < m.w; x++) {
    const v = cells.readUInt16LE(2 * ((y + K.MAP_OFFSET) * w + x + K.MAP_OFFSET));
    col[y * m.w + x] = (v >> 10) & 3;
    if (m.behaviorOf) beh[y * m.w + x] = m.behaviorOf(v & 0x3ff);
  }
  return { ...m, col, beh };
}

// The key that takes the menu a script opened to the entry `want`, A on it; null where no such menu is open
export async function menuKey(e, want) {
  const task = sym('Task_HandleMultichoiceInput') & ~1, tasks = await e.rr(A.gTasks, 16 * 0x28);
  for (let i = 0; i < 16; i++) {
    if ((tasks.readUInt32LE(i * 0x28) & ~1) !== task || !tasks[i * 0x28 + 4]) continue;
    const cur = await e.r8(sym('sMenu#3') + 2);
    return cur === want ? KEY.A : cur < want ? KEY.DOWN : KEY.UP;
  }
  return null;
}

// --- Strength boulders --------------------------------------------------------------------------------------------------

// The first key that pushes the boulder standing on `from` onto `to`: a search over (player, boulder). A push moves the
// boulder one tile and leaves the player where it was. `taken(x, y)`: a wall, a warp or another object. null = no way.
// `m.elev`, where given: neither steps between two heights but over a tile of height 0 (a slope), as the game has it.
export function pushKey(m, player, from, to, taken) {
  const height = ([x, y]) => m.elev?.[y * m.w + x] ?? 0;
  const level = (a, b) => !height(a) || !height(b) || height(a) === height(b);
  const free = (x, y) => x >= 0 && y >= 0 && x < m.w && y < m.h && !taken(x, y);
  const id = (p, b) => (p[1] * m.w + p[0]) * m.w * m.h + b[1] * m.w + b[0];
  let queue = [{ p: player, b: from, first: null }];
  const seen = new Set([id(player, from)]);
  while (queue.length) {
    const next = [];
    for (const { p, b, first } of queue) {
      for (const [dir, [dx, dy]] of Object.entries(DIRS)) {
        let np = [p[0] + dx, p[1] + dy], nb = b;
        if (np[0] === b[0] && np[1] === b[1]) {
          if (!level(p, b)) continue;
          nb = [b[0] + dx, b[1] + dy];
          // the place it is pushed to may be one nobody walks on (a hole)
          if (!(free(nb[0], nb[1]) && level(b, nb)) && !(nb[0] === to[0] && nb[1] === to[1])) continue;
          np = p;
        } else if (!free(np[0], np[1]) || !level(p, np)) continue;
        if (nb[0] === to[0] && nb[1] === to[1]) return first ?? dir;
        const k = id(np, nb);
        if (!seen.has(k)) { seen.add(k); next.push({ p: np, b: nb, first: first ?? dir }); }
      }
    }
    queue = next;
  }
  return null;
}

// The boulder `lid` of that map pushed onto (x, y), as a player does it: Strength asked at the boulder, then the walking and
// the pushes of pushKey, one at a time from wherever the two stand. Over once `done` holds.
export const push = (name, lid, x, y, done) => ({
  until: done, pushes: true,
  want: (ctx, k, s) => {
    const key = keyOf(ctx, name);
    if (s.map !== key) return onMap(key);
    const o = objectAt(ctx, s, name, lid);
    if (!s.has(STRENGTH_ON)) return { spots: around(ctx, key, o.x, o.y), id: `boulder ${lid}` };
    const m = ctx.me[k].world?.maps.get(key) ?? ctx.world.maps.get(key);
    const others = new Set([...m.objects.filter((t) => !t.flag || !s.has(t.flag)).map((t) => s.live.find((q) => q.map === key && q.lid === t.lid) ?? t),
      ...s.live.filter((t) => t.map === key)].filter((t) => t.lid !== lid).map((t) => `${t.x},${t.y}`));
    const falls = new Set(m.warps.filter((w) => ctx.world.rules.stepWarps.includes(m.beh[w.y * m.w + w.x])).map((w) => `${w.x},${w.y}`));
    const taken = (a, b) => m.col[b * m.w + a] !== 0 || m.elev[b * m.w + a] === 15 || others.has(`${a},${b}`) || falls.has(`${a},${b}`);
    const dir = pushKey(m, [s.x, s.y], [o.x, o.y], [x, y], taken);
    ctx.me[k].noPush = !dir && Math.abs(s.x - o.x) + Math.abs(s.y - o.y) === 1; // beside it already: somebody stands where the push needs to
    // no way to push from here (the walk there crosses another height, a ladder or another floor): walk up to it first
    return dir ? { key: dir, id: `push ${key}:${lid}` } : { spots: around(ctx, key, o.x, o.y), id: `boulder ${lid}` };
  },
});
// a step for one of the two only (`who`): the other goes on to the next
export const only = (who, step) => ({ ...step, both: step.until, until: (s, k, ctx) => k !== who || step.until(s, k, ctx) });
// A barrier a script opens only in the game that runs it stays shut in the partner's while they stand on that map (a finding
// about the mod): out through `away` and in again, as a player would, until (x, y) of the map is open in this game
// `mat`: the exit tile of an `away` whose way back the finder does not know (an elevator)
export const reenter = (name, x, y, away, { mat, ...extra } = {}) => {
  const open = (s, k, ctx) => {
    const m = s.map === keyOf(ctx, name) && ctx.me[k].world?.maps.get(s.map);
    return !!m && m.col[y * m.w + x] === 0;
  };
  // only for a player standing on that map with the door shut: one who comes to it later loads it open, and sending him out
  // and back would bring him in by another way
  const shut = [false, false];
  return [
    { until: (s, k, ctx) => open(s, k, ctx) || s.map === keyOf(ctx, away) || (!shut[k] && s.map !== keyOf(ctx, name)), want: (ctx, k, s) => {
      if (s.map === keyOf(ctx, name) && ctx.me[k].world) {
        shut[k] = true;
        if (!ctx.me[k].shutSaid) console.log(`  MOD: ${name} (${x},${y}) stays shut in ${'AB'[k]}'s game after the partner opened it: out and in again`);
        ctx.me[k].shutSaid = true;
      }
      return onMap(keyOf(ctx, away));
    }, ...extra },
    { until: (s, k, ctx) => !shut[k] || open(s, k, ctx), want: (ctx, k, s) => (!mat || s.map !== keyOf(ctx, away) ? onMap(keyOf(ctx, name))
      : s.x === mat[0] && s.y === mat[1] ? { key: 'DOWN', walk: () => false, id: 'out again' } : { walk: (t) => t.map === s.map && t.x === mat[0] && t.y === mat[1], id: 'the way out' }), ...extra },
  ];
};

// stands still until the other has arrived on that map
export const waitMate = (name) => ({ until: (s, k, ctx) => ctx.me[1 - k].pos?.map === keyOf(ctx, name), want: () => null });
