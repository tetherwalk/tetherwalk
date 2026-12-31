// SPDX-License-Identifier: GPL-3.0-or-later

// Reads of the Emerald state from outside the game, through memory. Addresses from the active ROM's symbols.lua (lua/data/ for
// BPEE, lua/data/<dir>/ for another ROM: lib/addr.mjs) plus the ones only the bench uses, by pret name (`sym`, lib/addr.mjs).
import { KEY } from './emu.mjs';
import { A, K, sym, PLACE, SPECIES } from './addr.mjs';

export { A };

// EWRAM bounds (GBA memory map, not game data)
const EWRAM = 0x02000000, EWRAM_END = 0x02040000;
export const OVERWORLD_CB2 = A.CB2_Overworld | 1;
export const MAP_OFFSET = 7;
// sWarpDestination (pret, reference only; the client does not use it, only the bench): { group u8, map u8, warpId u8, x s16, y s16 }
const SWARP = sym('sWarpDestination');

// An emulator that runs another language of the game carries its own addresses (`e.syms`, Duo.start romB)
const at = (e) => e.syms?.A ?? A; // `sym` of a name is symAt
const symAt = (e, name) => (e.syms ? e.syms.sym(name) : sym(name));
export const cb2 = (e) => e.r32(at(e).gMain + 4);
export const inOverworld = async (e) => (await cb2(e)) === (e.syms ? at(e).CB2_Overworld | 1 : OVERWORLD_CB2);

async function sb1(e) {
  const p = await e.r32(at(e).gSaveBlock1Ptr);
  return p >= EWRAM && p < EWRAM_END ? p : null;
}

// { x, y, group, map } from SaveBlock1, or null if no game is loaded yet
export async function pos(e) {
  const p = await sb1(e);
  if (!p) return null;
  const b = await e.rr(p, 6);
  return { x: b.readInt16LE(0), y: b.readInt16LE(2), group: b.readInt8(4), map: b.readInt8(5) };
}
export const posStr = (p) => (p ? `${p.group}:${p.map} (${p.x},${p.y})` : 'no game');

// CFRU (Radical Red, PLACE.extFlags) keeps the flags 0x900..0x18FF in its own EWRAM array, not in SaveBlock1: the byte of flag id there
const ext = (id) => (PLACE.extFlags && id >= 0x900 && id < 0x1900 ? PLACE.extFlags + ((id - 0x900) >> 3) : null);
export async function flag(e, id) {
  if (ext(id)) return ((await e.r8(ext(id))) >> (id & 7)) & 1;
  const p = await sb1(e);
  return ((await e.r8(p + K.SB1_FLAGS + (id >> 3))) >> (id & 7)) & 1;
}
// A flag that must end up set: the partner's arrives through the shared story (read every 20 frames, plus the network),
// so it is given up to 5 s before reading it. For a flag that must stay at 0, use `flag`.
export async function flagSet(d, e, id, max = 300) {
  await d.until(async () => (await flag(e, id)) === 1, { max });
  return flag(e, id);
}
export async function setFlag(e, id) {
  if (ext(id)) return e.w8(ext(id), (await e.r8(ext(id))) | (1 << (id & 7)));
  const p = await sb1(e);
  const a = p + K.SB1_FLAGS + (id >> 3);
  await e.w8(a, (await e.r8(a)) | (1 << (id & 7)));
}
export async function clearFlag(e, id) {
  const a = ext(id) ?? (await sb1(e)) + K.SB1_FLAGS + (id >> 3);
  await e.w8(a, (await e.r8(a)) & ~(1 << (id & 7)));
}
export async function varGet(e, idx) {
  return e.r16((await sb1(e)) + K.SB1_VARS + idx * 2);
}

// Player name (SaveBlock2): text in the game's encoding
export async function playerName(e) {
  const p = await e.r32(at(e).gSaveBlock2Ptr);
  const b = await e.rr(p, 8);
  let s = '';
  for (const c of b) {
    if (c === 0xff) break;
    s += c >= 0xbb && c <= 0xd4 ? String.fromCharCode(65 + c - 0xbb) : c >= 0xd5 && c <= 0xee ? String.fromCharCode(97 + c - 0xd5)
      : c >= 0xa1 && c <= 0xaa ? String.fromCharCode(48 + c - 0xa1) : '?';
  }
  return s;
}

// Walk `tiles` tiles in one direction: holds the key for the time of `tiles` steps (16 frames per step walking).
// Returns the final position. The first step toward a different direction only turns (4 more frames).
// The frames a direction is held to walk `tiles` tiles: 16 per tile + 2. A record whose first step starts earlier sets
// PLACE.walkPad (CFRU: the step starts on the key's first frame, so 16 + 2 frames already starts a second step).
export const holdFrames = (tiles) => (tiles ? tiles * 16 + (PLACE?.walkPad ?? 2) : 0);
export async function walk(e, dir, tiles = 1) {
  await e.keys(KEY[dir]);
  await e.frames(holdFrames(tiles));
  await e.keys(0);
  await e.frames(6);
  return pos(e);
}

// Goes toward (tx, ty) of the current map taking single steps; if it bumps it tries the other axis and then dodges. Stops at `maxSteps`,
// on arrival, or if the map changes or there is no overworld any more. Returns the last position.
export async function goTo(e, tx, ty, { maxSteps = 80, onStep } = {}) {
  let p = await pos(e);
  const map0 = `${p.group}:${p.map}`;
  let stuck = 0;
  for (let i = 0; i < maxSteps; i++) {
    if (p.x === tx && p.y === ty) break;
    const dx = tx - p.x, dy = ty - p.y;
    const horiz = dx !== 0 ? (dx > 0 ? 'RIGHT' : 'LEFT') : null;
    const vert = dy !== 0 ? (dy > 0 ? 'DOWN' : 'UP') : null;
    let dirs = Math.abs(dx) >= Math.abs(dy) ? [horiz, vert] : [vert, horiz];
    dirs = dirs.filter(Boolean);
    if (stuck >= 2) dirs = [...dirs.slice(1), ['UP', 'DOWN', 'LEFT', 'RIGHT'][i % 4]];
    const dir = dirs[stuck >= 2 ? 0 : Math.min(stuck, dirs.length - 1)] ?? dirs[0];
    await e.keys(KEY[dir]);
    await e.frames(PLACE?.walkPad === undefined ? 17 : holdFrames(1));
    await e.keys(0);
    await e.frames(3);
    const q = await pos(e);
    if (!q || `${q.group}:${q.map}` !== map0) return q;
    stuck = q.x === p.x && q.y === p.y ? stuck + 1 : 0;
    p = q;
    if (onStep) await onStep(p, i);
  }
  return p;
}

// Test teleport (does not exist in the game): from the home town, in front of the house door (PLACE.door; Littleroot (5,9)), it enters through the
// door and overwrites every frame the warp destination (sWarpDestination: group, map, 0xFF, x, y). It serves to place
// a player on any map without going through the story. `adv(n)` advances n frames (by default only this emulator; with
// two emulators in play the advance of both is passed). It stops when the final map is the requested one and there is control.
export async function warpVia(e, group, map, x, y, { door = PLACE.door, key = 'UP', maxFrames = 600, adv = (n) => e.frames(n) } = {}) {
  const p = await goTo(e, door[0], door[1], { maxSteps: 12 });
  if (p.x !== door[0] || p.y !== door[1]) throw new Error(`does not reach the door: ${posStr(p)}`);
  await e.keys(KEY[key]);
  const swarp = e.syms ? e.syms.sym('sWarpDestination') : SWARP;
  for (let i = 0; i < maxFrames; i++) {
    await adv(1);
    await e.w8(swarp, group); await e.w8(swarp + 1, map); await e.w8(swarp + 2, 0xff);
    await e.w16(swarp + 4, x); await e.w16(swarp + 6, y);
    const q = await pos(e);
    if (q && q.group === group && q.map === map && (await inOverworld(e))) { await e.keys(0); await adv(30); return pos(e); }
  }
  await e.keys(0);
  throw new Error(`the warp does not reach ${group}:${map}`);
}

// The partner's object as this emulator's Lua client sees it: { x, y, active, lid } or null if there is none.
export async function partnerObj(e) {
  const s = await e.lua('local c = coop.client; if not c.obj_id then return "none" end local o = c.save:object(c.obj_id); return o.x .. "," .. o.y .. "," .. tostring(o.active) .. "," .. o.local_id');
  if (s === 'none') return null;
  const [x, y, a, l] = s.split(',');
  return { x: Number(x), y: Number(y), active: a === 'true', lid: Number(l) };
}
export const po = (o) => (o ? `(${o.x},${o.y})${o.active ? '' : ' inactive'}` : 'no object');
export async function setVar(e, idx, v) {
  await e.w16((await sb1(e)) + K.SB1_VARS + idx * 2, v);
}

// A Pokémon in the party (personality 0 and trainer id 0: the data area is not encrypted, order G-A-E-M). By default a
// level 5 Treecko with Scratch and Growl in slot 0. Without a Pokémon the game does not allow entering a battle; the bench gives it one through
// memory (gPlayerParty and gPlayerPartyCount, pret). stat = the five non-HP stats; moves = [[id, PP], ...].
export const PLAYER_PARTY = sym('gPlayerParty'), PLAYER_PARTY_COUNT = sym('gPlayerPartyCount');
const partyOf = (e) => (e.syms ? e.syms.sym('gPlayerParty') : PLAYER_PARTY);
// The experience must lie in its level's band by the game's own growth rate: a hack may move a species to another rate
// (a rebuilt game's Treecko is Medium Fast, 125,000 at level 50, not Medium Slow's 117,360), and below the band 1.9.4's experience
// bar never finishes after a won battle. Where the data name the species row (expansion records: K.INFO_ROW,
// K.INFO_GROWTH, gSpeciesInfo, gExperienceTables) an experience outside the band becomes the level's first point; a value
// inside it is kept, and on the vanilla records (no such data) nothing changes.
const symOr = (n) => { try { return sym(n); } catch { return undefined; } };
const SPECIES_INFO = K.INFO_ROW && K.INFO_GROWTH !== undefined ? symOr('gSpeciesInfo') : undefined, EXP_TABLES = symOr('gExperienceTables');
async function expInBand(e, species, level, exp) {
  if (SPECIES_INFO === undefined || EXP_TABLES === undefined || level < 1 || level >= 100) return exp;
  const info = e.syms ? symAt(e, 'gSpeciesInfo') : SPECIES_INFO, tables = e.syms ? symAt(e, 'gExperienceTables') : EXP_TABLES;
  const rate = await e.r8(info + species * K.INFO_ROW + K.INFO_GROWTH), row = tables + rate * 101 * 4;
  const lo = await e.r32(row + level * 4), hi = await e.r32(row + (level + 1) * 4);
  return exp >= lo && exp < hi ? exp : lo;
}
// The party struct: pret's 100 bytes (level +84, HP +86), or a rebuilt game's flat 76 (K.MON_FLAT: nothing encrypted, the
// fields packed in words as lua/lib/mon.lua flat_layout reads them; level +60, HP +62)
// status +80 (pret) or +56 (flat); species +32 is the unencrypted read givePokemon's key 0 allows
// nick: the nickname (that flat struct keeps it at +38, after the met location and the OT name: its include/pokemon.h)
export const MON = K.MON_FLAT ? { flat: true, bytes: K.POKEMON_SIZE, level: 60, hp: 62, species: 16, status: 56, nick: 38 } : { flat: false, bytes: 100, level: 84, hp: 86, species: 32, status: 80, nick: 8 };
export function flatMon({ species, level, exp, hp, stat, moves, item, friendship }) {
  const mon = Buffer.alloc(MON.bytes), mv = (i) => moves[i]?.[0] ?? 0;
  mon.writeUInt32LE(((mv(0) & 0x7FF) | (exp << 11)) >>> 0, 8);
  mon.writeUInt32LE(((mv(1) & 0x7FF) | ((mv(2) & 0x7FF) << 11) | ((friendship & 0xFF) << 22)) >>> 0, 12);
  mon.writeUInt32LE(((species & 0xFFFF) | ((mv(3) & 0x7FF) << 16)) >>> 0, 16);
  mon.writeUInt32LE(((item & 0x3FF) | (2 << 16) | (level << 19)) >>> 0, 20); // heldItem, language English, metLevel
  mon.fill(0xff, 31, 50); mon[50] = 4; // OT name and nickname empty, Poké Ball
  moves.forEach(([, pp], i) => { mon[52 + i] = pp; });
  mon[60] = level; mon.writeUInt16LE(hp, 62); mon.writeUInt16LE(hp, 64);
  for (let i = 0; i < 5; i++) mon.writeUInt16LE(stat, 66 + i * 2);
  return mon;
}
// `base`: another party (gEnemyParty): the party count is then left alone
export async function givePokemon(e, { species = SPECIES.TREECKO, level = 5, exp = 135, hp = 20, stat = 10, moves = [[10, 35], [45, 40]],
  slot = 0, count = slot + 1, item = 0, friendship = 70, base = partyOf(e) } = {}) {
  if (MON.flat) {
    const mon = flatMon({ species, level, exp: await expInBand(e, species, level, exp), hp, stat, moves, item, friendship });
    for (let i = 0; i < MON.bytes; i += 4) await e.w32(base + slot * MON.bytes + i, mon.readUInt32LE(i));
    if (base === partyOf(e)) await e.w8(symAt(e, 'gPlayerPartyCount'), count);
    return species;
  }
  const mon = Buffer.alloc(100);
  mon.fill(0xff, 8, 18); mon[18] = 2; mon[19] = 2; mon.fill(0xff, 20, 27);
  const sec = Buffer.alloc(48);
  exp = await expInBand(e, species, level, exp);
  sec.writeUInt16LE(species, 0); sec.writeUInt16LE(item, 2); sec.writeUInt32LE(exp, 4); sec[9] = friendship; // species, item, experience, friendship
  moves.forEach(([id, pp], i) => { sec.writeUInt16LE(id, 12 + i * 2); sec[20 + i] = pp; });
  let sum = 0;
  for (let i = 0; i < 48; i += 2) sum = (sum + sec.readUInt16LE(i)) & 0xffff;
  mon.writeUInt16LE(sum, 28); sec.copy(mon, 32);
  mon[84] = level; mon.writeUInt16LE(hp, 86); mon.writeUInt16LE(hp, 88);
  for (let i = 0; i < 5; i++) mon.writeUInt16LE(stat, 90 + i * 2);
  for (let i = 0; i < 100; i += 4) await e.w32(base + slot * 100 + i, mon.readUInt32LE(i));
  if (base === partyOf(e)) await e.w8(symAt(e, 'gPlayerPartyCount'), count);
  return species;
}

// A Pokémon of another trainer above the badge cap (level 50, no badge) disobeys at random (sleeps, hurts itself, loses), so an original
// battle would depend on the ROM's RNG. Make the lead Pokémon A's own: OT id (SaveBlock2 +0x0A) and OT name (+0). The id is part of
// the key that encrypts the substructures (personality is 0 here, key = id), so they are re-encrypted with it.
// The player's own Pokémon is also registered as seen and caught, as the game does when it gives or catches one (pret
// ScriptGiveMon: FLAG_SET_SEEN, FLAG_SET_CAUGHT): a party the Pokédex does not know is a state real play never reaches, and
// the credits divide by the caught count (an empty Pokédex corrupts EWRAM and freezes the credits).
export async function giveOwn(e, mon) {
  await registerCaught(e, await givePokemon(e, mon));
  const slot = mon.slot ?? 0, addr = partyOf(e) + slot * MON.bytes;
  const sb2 = await e.r32(at(e).gSaveBlock2Ptr), id = Buffer.from(await e.rr(sb2 + 10, 4)).readUInt32LE(0), name = await e.rr(sb2, 7);
  if (MON.flat) { await e.w32(addr + 4, id); for (let i = 0; i < 7; i++) await e.w8(addr + 31 + i, name[i]); return; } // nothing encrypted
  const m = Buffer.from(await e.rr(addr, 100));
  // CFRU stores the substructures in the clear (PLACE.monPlain, K.MON_PLAIN): XOR-ing them with the id would scramble species and moves
  if (!PLACE.monPlain && !K.MON_PLAIN) for (let o = 32; o < 80; o += 4) m.writeUInt32LE((m.readUInt32LE(o) ^ id) >>> 0, o);
  m.writeUInt32LE(id, 4); name.copy(m, 20);
  for (let i = 0; i < 100; i += 4) await e.w32(addr + i, m.readUInt32LE(i));
}

// Battle (bench only): gBattleMons[4] (struct BattlePokemon, pret's 0x58 bytes: species +0, moves +0x0C, stages +0x18, PP +0x24,
// HP +0x28, max HP +0x2C; where the data place it elsewhere, K.BM_*: 1.9.2's is 0x60 bytes, a rebuilt game's species is +0x14) and how many there are.
export const BM = { species: K.BM_SPECIES ?? 0, bytes: K.BM_BYTES ?? 0x58, moves: K.BM_MOVES ?? 0x0C, stages: K.BM_STAGES ?? 0x18, pp: K.BM_PP ?? 0x24, hp: K.BM_HP ?? 0x28, maxHp: K.BM_MAX_HP ?? 0x2C, status1: K.BM_STATUS1 ?? 0x4C };
// a build whose battle side is not covered yet has no address for them yet: undefined, and the battle helpers are not called
export const BATTLE_MONS = symOr('gBattleMons'), BATTLE_MON_BYTES = BM.bytes, BATTLERS_COUNT = symOr('gBattlersCount');
// "species:HP" of each battler, e.g. "277:150 261:0 283:150 265:12"
export async function battleMons(e) {
  const b = await e.rr(BATTLE_MONS, 4 * BATTLE_MON_BYTES);
  const n = await e.r8(BATTLERS_COUNT);
  return Array.from({ length: n }, (_, i) => `${b.readUInt16LE(i * BATTLE_MON_BYTES + BM.species)}:${b.readUInt16LE(i * BATTLE_MON_BYTES + BM.hp)}`).join(' ');
}

// Walks back and forth through the grass until a wild battle starts (callback2 different from the overworld's). Returns true if it started.
export async function walkIntoBattle(e, { maxLegs = 80, dir = ['RIGHT', 'LEFT'], tiles = 4 } = {}) {
  for (let i = 0; i < maxLegs; i++) {
    await walk(e, dir[i % 2], tiles);
    if (!(await inOverworld(e))) { await e.frames(100); return true; }
  }
  return false;
}

// Running from the battle until back in the overworld. Returns true if it succeeds. The keys are steered by the game's own
// state (pret, bench only): only while this player's action menu takes keys (gBattlerControllerFuncs[battler] =
// HandleInputChooseAction) the cursor (gActionSelectionCursor: 0 FIGHT, 1 BAG, 2 POKEMON, 3 RUN) is moved to RUN and A
// pressed; on any other screen (texts, a failed escape, the bag) B. A blind DOWN, RIGHT, A, B got out of step on BPES, whose
// menu opens a few frames later: DOWN was lost, RIGHT and A opened the bag, B came back, and that repeated forever.
const CTRL_FUNCS = symOr('gBattlerControllerFuncs'), CHOOSE_ACTION = symOr('HandleInputChooseAction#1');
const ACTION_CURSOR = symOr('gActionSelectionCursor');
export async function runFromBattle(e, { maxRounds = 40, battler = 0 } = {}) {
  const funcs = e.syms ? symAt(e, 'gBattlerControllerFuncs') : CTRL_FUNCS, choose = e.syms ? symAt(e, 'HandleInputChooseAction#1') : CHOOSE_ACTION;
  const cursor = e.syms ? symAt(e, 'gActionSelectionCursor') : ACTION_CURSOR;
  for (let k = 0; k < maxRounds * 4; k++) {
    if (await inOverworld(e)) { await e.frames(60); return true; }
    if (((await e.r32(funcs + battler * 4)) & ~1) !== choose) { await e.press(KEY.B, 4, 20); continue; }
    // the menu's layout: PLACE.actionMenu where the game has its own (a rebuilt game: no BAG, RUN 2), else pret's 2x2
    const c = await e.r8(cursor + battler), menu = PLACE?.actionMenu ?? { run: 3, top: [0, 1] };
    if (c === menu.run) await e.press(KEY.A, 4, 60);
    else await e.press(menu.top.includes(c) ? KEY.DOWN : KEY.RIGHT, 4, 12);
  }
  return inOverworld(e);
}

// ---- deliveries ---------------------------------------------------------------------------------------------
// Bag (pret, reference only): SaveBlock1 + K.SB1_BAG, 0x2E8 bytes of { u16 item, u16 quantity ^ key } over the 5 pockets
// in a row; the key is the low 16 bits of SaveBlock2.encryptionKey (K.SB2_KEY). CFRU's bag (K.BAG_PTR) is five EWRAM arrays of
// the same slots reached through gBagPockets { u32 pointer, u16 slots } x 5. How many units there are of item `id`.
export const POCKET_ORDER = ['items', 'key', 'balls', 'tms', 'berries']; // also struct Item's pocket (1..5) minus one
const BAG_SLOTS = { items: K.BAG_ITEMS_N, key: K.BAG_KEY_N, balls: K.BAG_BALLS_N, tms: K.BAG_TMS_N, berries: K.BAG_BERRIES_N };
// where a pocket's first slot is, and how many slots it has
export async function bagAt(e, pocket = 'items') {
  if (K.BAG_PTR) return e.r32(K.BAG_PTR + 8 * POCKET_ORDER.indexOf(pocket));
  return (await sb1(e)) + K.SB1_BAG + PLACE.bag.pockets[pocket][0];
}
export const bagSlots = (pocket = 'items') => BAG_SLOTS[pocket];
async function bagKey(e) { return (await e.r32((await e.r32(at(e).gSaveBlock2Ptr)) + K.SB2_KEY)) & 0xffff; }
// every slot of every pocket that holds something, as [pocket, item id, quantity]
export async function bagAll(e) {
  const key = await bagKey(e), out = [];
  for (const pocket of POCKET_ORDER) {
    const b = await e.rr(await bagAt(e, pocket), 4 * BAG_SLOTS[pocket]);
    for (let i = 0; i < b.length; i += 4) if (b.readUInt16LE(i)) out.push([pocket, b.readUInt16LE(i), b.readUInt16LE(i + 2) ^ key]);
  }
  return out;
}
export async function bagCount(e, id) {
  const key = await bagKey(e);
  let n = 0;
  for (const pocket of POCKET_ORDER) {
    const b = await e.rr(await bagAt(e, pocket), 4 * BAG_SLOTS[pocket]);
    for (let i = 0; i < b.length; i += 4) if (b.readUInt16LE(i) === id) n += b.readUInt16LE(i + 2) ^ key;
  }
  return n;
}

// Puts `n` of item `id` in the first free slot of its pocket (bench only: a row's script that checks for an item, such as the
// Meteorite or a fossil). Pockets (pret, reference only) in the bag area above, per ROM (PLACE.bag: Emerald's items 30 slots at
// +0, key items 30 at +0x78, balls 16 at +0xF0, TMs/HMs 64 at +0x130, berries 46 at +0x230); the pocket from the item id ranges of Gen 3,
// or the one the caller names: read from the game's own item table (a hack whose items left those ranges: Radical Red) or
// fixed by the scenario (a rebuilt game's ids).
export async function giveItem(e, id, n = 1, pocket0 = null) {
  const pocket = pocket0 ?? (id >= 1 && id <= 12 ? 'balls' : id >= 133 && id <= 175 ? 'berries' : id >= 289 && id <= 346 ? 'tms'
    : (id >= 259 && id <= 288) || id >= 349 ? 'key' : 'items');
  const base = await bagAt(e, pocket), slots = BAG_SLOTS[pocket];
  const key = await bagKey(e);
  for (let i = 0; i < slots; i++) {
    const it = await e.r16(base + i * 4);
    if (it === 0 || it === id) { await e.w16(base + i * 4, id); await e.w16(base + i * 4 + 2, (n ^ key) & 0xffff); return true; }
  }
  return false;
}

// The layout facts of the game's own data (tools/games/*.mjs; pret's values by default): the Pokédex flags are in SaveBlock2 unless the
// data say DEX_IN_SB1 (1.9.2), each array is DEX_BYTES long, and the solo home (K.SB1_UNUSED) is in SaveBlock1 unless HOME_SB2
export const DEX_BYTES = K.DEX_BYTES ?? 52;
export async function dexBase(e) { return e.r32(K.DEX_IN_SB1 ? at(e).gSaveBlock1Ptr : at(e).gSaveBlock2Ptr); }
export async function homeBase(e) { return (await e.r32(K.HOME_SB2 ? at(e).gSaveBlock2Ptr : at(e).gSaveBlock1Ptr)) + K.SB1_UNUSED; }
// The national number of a species (internal id): sSpeciesToNationalPokedexNum on pret's layout, gSpeciesInfo's row where the data
// give INFO_NATDEX (1.9.2 has no such table); 0 when the game has neither
let SPECIES_TO_NATIONAL;
export async function nationalOf(e, species) {
  if (K.SB2_DEX_OWNED == null || K.SB2_DEX_OWNED === false) return 0; // a record whose Pokédex is not found yet (CFRU until placed): the scenarios note it (PLACE.dexWhy)
  if (K.INFO_NATDEX !== undefined) return e.r16(at(e).gSpeciesInfo + species * K.INFO_BYTES + K.INFO_NATDEX);
  if (K.NAT_DEX_COUNT !== undefined && species > K.NAT_DEX_COUNT) return 0; // a rebuilt game: a form, past the table
  SPECIES_TO_NATIONAL ??= sym('sSpeciesToNationalPokedexNum');
  return e.r16(SPECIES_TO_NATIONAL + (species - 1) * 2);
}

// The first n species (national numbers) seen and caught: SaveBlock2's Pokedex owned / seen arrays and the two "seen" copies in
// SaveBlock1 (the offsets are the game's own: K.SB2_DEX_*, K.SB1_SEEN*)
export async function setDex(e, n) {
  const sb2 = await dexBase(e), p = await sb1(e);
  for (let i = 0; i * 8 < n; i++) {
    const bits = Math.min(8, n - i * 8), v = (1 << bits) - 1;
    for (const a of [sb2 + K.SB2_DEX_OWNED + i, sb2 + K.SB2_DEX_SEEN + i, p + K.SB1_SEEN1 + i, p + K.SB1_SEEN2 + i]) await e.w8(a, v);
  }
}

// Species (internal number) `species` seen and caught, in the four copies the game checks together (GetSetPokedexFlag's
// FLAG_GET_CAUGHT clears all four when they disagree): SaveBlock2's owned and seen, SaveBlock1's two seen copies. The national
// number comes from the ROM's own table sSpeciesToNationalPokedexNum (u16, index species - 1; Hoenn species are shifted), asked
// on first use: a game whose data have no such table yet still imports the module. Where the data place no
// Pokédex flags (K.SB2_DEX_OWNED absent) nothing is registered.
export async function registerCaught(e, species) {
  // a record whose Pokédex is not found yet writes it false (CFRU until placed): false + offset would land in SaveBlock2's head
  if (K.SB2_DEX_OWNED === undefined || K.SB2_DEX_OWNED === false) return;
  const nat = await nationalOf(e, species);
  if (!nat) return;
  const sb2 = await dexBase(e), p = await sb1(e), at = (nat - 1) >> 3, bit = 1 << ((nat - 1) & 7);
  for (const a of [sb2 + K.SB2_DEX_OWNED + at, sb2 + K.SB2_DEX_SEEN + at, p + K.SB1_SEEN1 + at, p + K.SB1_SEEN2 + at]) {
    await e.w8(a, (await e.r8(a)) | bit);
  }
}

// A decrypted party Pokémon: personality, id and name (bytes) of the original trainer, and species. Key = id ^ personality;
// the order of the 4 substructures comes from personality % 24 (pret, reference only); the species is the first u16 of Growth
// (its low K.MON_SPECIES_MASK bits: 11 in 1.9.2's packed layout, lua/lib/mon.lua).
export const SUB_ORDER = ['GAEM', 'GAME', 'GEAM', 'GEMA', 'GMAE', 'GMEA', 'AGEM', 'AGME', 'AEGM', 'AEMG', 'AMGE', 'AMEG',
  'EGAM', 'EGMA', 'EAGM', 'EAMG', 'EMGA', 'EMAG', 'MGAE', 'MGEA', 'MAGE', 'MAEG', 'MEGA', 'MEAG'];
// `base`: another party (gEnemyParty); exp is Growth's second word (pret's layout), level the plain +84
export async function partyMon(e, slot, base = partyOf(e)) {
  if (MON.flat) {
    const f = await e.rr(base + slot * MON.bytes, MON.bytes);
    return { pid: f.readUInt32LE(0), ot: f.readUInt32LE(4), otName: f.subarray(31, 38).toString('hex'), species: f.readUInt16LE(16),
      exp: f.readUInt32LE(8) >>> 11, level: f[60],
      item: f.readUInt32LE(20) & 0x3FF, hp: f.readUInt16LE(62) };
  }
  const b = await e.rr(base + slot * 100, 100);
  const pid = b.readUInt32LE(0), ot = b.readUInt32LE(4);
  // CFRU keeps the substructures in the clear and in G, A, E, M order (K.MON_PLAIN)
  const g = K.MON_PLAIN ? 0 : SUB_ORDER[pid % 24].indexOf('G') * 12, key = K.MON_PLAIN ? 0 : pid ^ ot;
  const species = (b.readUInt32LE(32 + g) ^ key) & (K.MON_SPECIES_MASK ?? 0xffff);
  const exp = ((b.readUInt32LE(36 + g) ^ key) & (K.MON_EXP_MASK ?? 0xffffffff)) >>> 0;
  const item = ((b.readUInt32LE(32 + g) ^ key) >>> 16) & 0xffff;
  return { pid, ot, otName: b.subarray(20, 27).toString('hex'), species, exp, level: b[84], item, hp: b.readUInt16LE(86),
    ...(K.MON_PLAIN && { effort: b.subarray(56, 62).reduce((sum, n) => sum + n, 0) }) };
}
// Trainer id (SaveBlock2+0x0A) and name (+0, 7 bytes, in hex) of this game's player
export async function trainer(e) {
  const p = await e.r32(at(e).gSaveBlock2Ptr);
  return { id: (await e.rr(p + 0x0A, 4)).readUInt32LE(0), name: (await e.rr(p, 7)).toString('hex') }; // +0x0A is not aligned
}
// Pokédex "caught" (SaveBlock2 + K.SB2_DEX_OWNED, SaveBlock1 where the data say DEX_IN_SB1; bit of the game's number - 1)
export async function dexOwned(e, national) {
  if (K.SB2_DEX_OWNED == null || K.SB2_DEX_OWNED === false) return 0;
  if (PLACE.dexWhy) return null; // the game's dex arrays are not placed yet (PLACE.dexWhy says why): dexT notes the check instead
  const p = await dexBase(e);
  return ((await e.r8(p + K.SB2_DEX_OWNED + ((national - 1) >> 3))) >> ((national - 1) & 7)) & 1;
}
// A Pokédex check: noted with PLACE.dexWhy where the game's dex arrays are not placed yet, else a check (as wild-pair-battle to wild-pair-win's notes)
export const dexT = (t, name, ok, detail) => (PLACE.dexWhy ? t.note(`${name}: Pokédex not on this game yet: ${PLACE.dexWhy}`) : t.check(name, ok, detail));
// Is object `localId` of the current map on screen? (gObjectEvents: active bit 0, localId +8, map +9, group +10)
export async function objActive(e, localId) {
  const p = await pos(e);
  const b = await e.rr(at(e).gObjectEvents, 16 * 0x24);
  for (let i = 0; i < 16; i++) {
    const o = i * 0x24;
    if ((b[o] & 1) && b[o + 8] === localId && b[o + 9] === p.map && b[o + 10] === p.group) return true;
  }
  return false;
}
// A wandering NPC (the Cutter, the fisherman) is not always in front of the player. The map's own object (not the player 0xFF,
// not the partner's 0xF1) that stands orthogonally next to `e`'s player and is not moving: { dir, lid }, or null.
// gObjectEvents: flags +0 (bit 0 active), localId +8, currentCoords +0x10/+0x12 (s16, map coordinates + MAP_OFFSET),
// previousCoords +0x14/+0x16 (equal to the current ones when it is not moving).
export async function npcBeside(e) {
  const b = await e.rr(at(e).gObjectEvents, 16 * 0x24), me = b.subarray((await e.r8(at(e).gPlayerAvatar + 5)) * 0x24);
  const px = me.readInt16LE(0x10), py = me.readInt16LE(0x12);
  for (let i = 0; i < 16; i++) {
    const o = b.subarray(i * 0x24, (i + 1) * 0x24), lid = o[8];
    if (!(o[0] & 1) || lid === 0xFF || lid === 0xF1) continue;
    const x = o.readInt16LE(0x10), y = o.readInt16LE(0x12);
    if (x !== o.readInt16LE(0x14) || y !== o.readInt16LE(0x16)) continue;
    const dir = x === px && y === py - 1 ? 'UP' : x === px && y === py + 1 ? 'DOWN' : y === py && x === px - 1 ? 'LEFT' : y === py && x === px + 1 ? 'RIGHT' : null;
    if (dir) return { dir, lid };
  }
  return null;
}
// Waits (both games advancing) until an NPC stands next to the player (twice in a row, so it is not mid-wander), then turns the
// player toward it (a blocked step only turns). Returns { dir, lid } or null if it never came within `max` frames.
export async function faceNpc(d, e, max = 1200) {
  let last = null;
  for (let t = 0; t < max; t += 8) {
    const n = await npcBeside(e);
    if (n && last && n.dir === last.dir && n.lid === last.lid) {
      await e.keys(KEY[n.dir]); await d.step(4); await e.keys(0); await d.step(16);
      return n;
    }
    last = n;
    await d.step(8);
  }
  return null;
}

// Presses `key()` (A by default) on `e` while both advance until a script (or a battle) starts and ends: script
// stopped (sGlobalScriptContextStatus 2), controls free and in the overworld. Returns the presses or -1 if it did not start or did not end.
// `also`: another game that presses the same keys (a menu of a shared scene waits for both answers).
// `wait`: a predicate that must hold before a busy game counts as started: a shared scene (lock-step) has a quiet gap between
// the asker's wait and the partner's arrival, which would otherwise read as "the script ended" after 4 presses.
export async function runScript(d, e, { key = async () => KEY.A, max = 200, also = null, wait = null } = {}) {
  let started = false;
  for (let i = 0; i < max; i++) {
    const busy = !(await inOverworld(e)) || (await e.r8(at(e).sGlobalScriptContextStatus)) !== 2 || (await e.r8(at(e).sLockFieldControls)) !== 0;
    if (busy && (!wait || (await wait()))) started = true;
    else if (started) return i;
    const k = await key();
    await e.keys(k); if (also) await also.keys(k);
    await d.step(4); await e.keys(0); if (also) await also.keys(0); await d.step(14);
  }
  return -1;
}

// Pointers of the save blocks as they are now in memory: e.g. "SaveBlock1 0x02025A74  SaveBlock2 0x02024AC8" (BPEE)
export async function pointers(e) {
  const h = async (a) => `0x${(await e.r32(a)).toString(16).toUpperCase().padStart(8, '0')}`;
  return `SaveBlock1 ${await h(at(e).gSaveBlock1Ptr)}  SaveBlock2 ${await h(at(e).gSaveBlock2Ptr)}`;
}

// Sets rule k on the host (A) and waits until B sees it. The same as wild-exp-money-settings's own `rule`, here so a scenario can set a rule without
// importing wild-exp-money-settings, whose top level reads the pair battle's party levels a record may not have (a rebuilt game: wild-pair-run-and-evolve)
export async function setRule(d, k, v) {
  const lit = typeof v === 'string' ? `"${v}"` : String(v);
  const ok = await d.A.lua(`return tostring((coop.client:set_rule("${k}", ${lit})))`);
  const got = await d.until(async () => (await d.B.lua(`return tostring(coop.client:_rules().${k})`)) === String(v), { max: 300 });
  if (ok !== 'true' || got < 0) throw new Error(`rule ${k} = ${v}: set ${ok}, reaches B ${got >= 0}`);
}

// Turns the game's own "Auto Exp Gain" option on in both games where the record names it (a rebuilt game: the bench save has it off and
// Cmd_getexp then skips all EXP), and the same byte's evolutions option where the record
// names its bit (a rebuilt game: off, GetEvolutionTargetSpecies answers no target). A bench write: the mod never touches them.
export async function benchOptions(d) {
  if (!K.SB2_AUTO_EXP_GAIN) return;
  const mask = K.SB2_AUTO_EXP_GAIN_MASK | (K.SB2_EVOLUTIONS_MASK ?? 0);
  for (const e of [d.A, d.B]) { const opt = (await e.r32(at(e).gSaveBlock2Ptr)) + K.SB2_AUTO_EXP_GAIN; await e.w8(opt, (await e.r8(opt)) | mask); }
}
