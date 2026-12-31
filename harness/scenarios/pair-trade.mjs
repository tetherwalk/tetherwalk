// SPDX-License-Identifier: GPL-3.0-or-later

// pair-trade (.2): a trade between the players keeps both Pokémon exactly. A talks to B's avatar: our menu, "Trade Pokémon",
// the native party screen, B's native yes/no and party screen, A's confirmation and the native in-game trade scene in both games.
// A gives a shiny Pikachu from a third trainer (foreign original trainer) with ribbons, Pokérus, EVs, IVs, held item and
// nickname; B gives a Zigzagoon with its own state. Each must arrive byte for byte (only friendship becomes 70, the native trade
// rule), still shiny, with its original trainer, and the receiver's Pokédex marks it seen and caught. Also measures the trade.
// Invented memory setup (it does not exist in the game): both side by side in the Cutter's house (Rustboro City), two Pokémon each built
// by the bench, and B with another trainer id and name (both start from the same save).
import { KEY } from '../lib/emu.mjs';
import { A, MON, flatMon, pos, posStr, inOverworld, dexOwned, dexT, nationalOf, bagAt, bagSlots } from '../lib/game.mjs';
import { bothAt } from './shared-hm-tm-key-items.mjs';
import { sym, K, PLACE, SPECIES } from '../lib/addr.mjs';

export const title = 'trade between the players: both Pokémon exact (shiny with a foreign trainer), Pokédex, native scene';
export const unlocked = true;

export const PARTY = sym('gPlayerParty'), PARTY_COUNT = sym('gPlayerPartyCount');
// the PC: boxes of 30 BoxPokemon, 80 bytes each
// an emulator that runs another language of the game carries its own addresses (e.syms, Duo.start romB)
const partyOf = (e) => (e.syms ? e.syms.sym('gPlayerParty') : PARTY);
export const countOf = (e) => (e.syms ? e.syms.sym('gPlayerPartyCount') : PARTY_COUNT);
const at = (e) => e.syms?.A ?? A;
export const BOXB = MON.flat ? 52 : 80, BOXES = K.PC_BOXES ?? 14;
const STORAGE_PTR = sym('gPokemonStoragePtr'); // gPokemonStoragePtr (pret, reference only; bench only)
const ORDER = ['GAEM', 'GAME', 'GEAM', 'GEMA', 'GMAE', 'GMEA', 'AGEM', 'AGME', 'AEGM', 'AEMG', 'AMGE', 'AMEG',
  'EGAM', 'EGMA', 'EAGM', 'EAMG', 'EMGA', 'EMAG', 'MGAE', 'MGEA', 'MAGE', 'MAEG', 'MEGA', 'MEAG'];
// the items by the game's own ids (K.ITEM_*: 1.9.2 renumbered them), pret's by default
export const ITEM = { POTION: PLACE.bag.stand ?? K.ITEM_POTION ?? 13, ANTIDOTE: K.ITEM_ANTIDOTE ?? 14, KINGS_ROCK: K.ITEM_KINGS_ROCK ?? 187,
  EVERSTONE: K.ITEM_EVERSTONE ?? 195, METAL_COAT: K.ITEM_METAL_COAT ?? 199, MACH_BIKE: K.ITEM_MACH_BIKE ?? 259 };
export const UI = { SAY: 1, SHOW: 2, ASK: 3, MENU: 4, PARTY: 5, BAG: 6, SCENE: 7 };

// Text in the game's charset (capital and small letters), padded with 0xFF
export function gtext(s, len) {
  const b = Buffer.alloc(len, 0xff);
  [...s].forEach((c, i) => { b[i] = c >= 'a' ? 0xd5 + c.charCodeAt(0) - 97 : 0xbb + c.charCodeAt(0) - 65; });
  return b;
}

// A Pokémon as the game keeps it (struct Pokemon, 100 bytes), built by the bench. ivs/evs: HP, Atk, Def, Speed, SpAtk, SpDef.
// On 1.9.2's packed layout (K.MON_PACKED, lua/lib/mon.lua) the Ball is pokeball:6 of Growth +10 (Misc's bits 11-14 are
// dynamaxLevel there) and the ability abilityNum:2 at bits 29-30 of Misc +8 (the IV word's bit 31 is gigantamaxFactor)
export function makeMon({ pid, ot, species, item = 0, exp = 2000, friendship = 120, moves = [[84, 30], [98, 25]], ppBonuses = 0,
  evs = [0, 0, 0, 0, 0, 0], ivs = [10, 10, 10, 10, 10, 10], pokerus = 0, metLocation = 16, metLevel = 5, ball = 4, otGender = 0,
  ability = 0, ribbons = 0, nick = 'MON', otName = 'OT', level = 15, hp = 40, egg = false }) {
  if (MON.flat) { // A game's flat struct: pid, ot id, the packed words, then the OT name (+31) and the nickname (+38); no EVs/IVs/ribbons are kept here
    const mon = flatMon({ species, level, exp, hp, stat: 20, moves, item, friendship });
    mon.writeUInt32LE(pid >>> 0, 0); mon.writeUInt32LE(ot >>> 0, 4);
    gtext(otName, 7).copy(mon, 31); gtext(nick, 10).copy(mon, MON.nick);
    if (egg) mon.writeUInt32LE((mon.readUInt32LE(20) | (1 << 15)) >>> 0, 20); // isEgg: bit 15 of the word with the held item and the nature
    return mon;
  }
  const sub = { G: Buffer.alloc(12), A: Buffer.alloc(12), E: Buffer.alloc(12), M: Buffer.alloc(12) };
  sub.G.writeUInt16LE(species, 0); sub.G.writeUInt16LE(item, 2); sub.G.writeUInt32LE(exp, 4); sub.G[8] = ppBonuses; sub.G[9] = friendship;
  moves.forEach(([m, pp], i) => { sub.A.writeUInt16LE(m, i * 2); sub.A[8 + i] = pp; });
  evs.forEach((v, i) => { sub.E[i] = v; });
  sub.M[0] = pokerus; sub.M[1] = metLocation;
  const packed = !!K.MON_PACKED;
  if (packed) sub.G.writeUInt16LE(ball & 0x3f, 10);
  sub.M.writeUInt16LE(metLevel | (3 << 7) | (packed ? 0 : ball << 11) | (otGender << 15), 2);
  sub.M.writeUInt32LE((ivs.reduce((w, v, i) => w | (v << (i * 5)), 0) | ((egg ? 1 : 0) << 30) | (packed ? 0 : ability << 31)) >>> 0, 4);
  sub.M.writeUInt32LE((packed ? (ribbons & 0x1fffffff) | (ability << 29) : ribbons) >>> 0, 8);
  const plain = !!K.MON_PLAIN; // CFRU: in the clear, always G, A, E, M, checksum 0
  const mon = Buffer.alloc(100);
  mon.writeUInt32LE(pid >>> 0, 0); mon.writeUInt32LE(ot >>> 0, 4);
  gtext(nick, 10).copy(mon, 8); mon[18] = 2; mon[19] = 2 | (egg ? 4 : 0); gtext(otName, 7).copy(mon, 20);
  let sum = 0;
  for (const k of 'GAEM') for (let i = 0; i < 12; i += 2) sum = (sum + sub[k].readUInt16LE(i)) & 0xffff;
  mon.writeUInt16LE(plain ? 0 : sum, 28);
  const key = plain ? 0 : (pid ^ ot) >>> 0;
  [...(plain ? 'GAEM' : ORDER[(pid >>> 0) % 24])].forEach((k, i) => {
    for (let w = 0; w < 12; w += 4) mon.writeUInt32LE((sub[k].readUInt32LE(w) ^ key) >>> 0, 32 + i * 12 + w);
  });
  mon[84] = level; mon[85] = 0xff; mon.writeUInt16LE(hp, 86); mon.writeUInt16LE(hp, 88);
  for (let i = 0; i < 5; i++) mon.writeUInt16LE(20 + i, 90 + i * 2);
  return mon;
}

// A party Pokémon in the clear: the raw bytes, the 48 bytes of data in G-A-E-M order and the main fields
export function openMon(raw) {
  if (MON.flat) {
    const pid = raw.readUInt32LE(0), ot = raw.readUInt32LE(4);
    return { raw, pid, ot, plain: raw, shiny: ((ot & 0xffff) ^ (ot >>> 16) ^ (pid & 0xffff) ^ (pid >>> 16)) < 8, species: raw.readUInt16LE(MON.species),
      item: raw.readUInt32LE(20) & 0x3ff, friendship: (raw.readUInt32LE(12) >>> 22) & 0xff };
  }
  const pid = raw.readUInt32LE(0), ot = raw.readUInt32LE(4), key = K.MON_PLAIN ? 0 : (pid ^ ot) >>> 0;
  const sub = {};
  [...(K.MON_PLAIN ? 'GAEM' : ORDER[pid % 24])].forEach((k, i) => {
    sub[k] = Buffer.alloc(12);
    for (let w = 0; w < 12; w += 4) sub[k].writeUInt32LE((raw.readUInt32LE(32 + i * 12 + w) ^ key) >>> 0, w);
  });
  const plain = Buffer.concat([sub.G, sub.A, sub.E, sub.M]);
  const shiny = ((ot & 0xffff) ^ (ot >>> 16) ^ (pid & 0xffff) ^ (pid >>> 16)) < 8;
  return { raw, pid, ot, plain, shiny, species: sub.G.readUInt16LE(0) & (K.MON_SPECIES_MASK ?? 0xffff),
    item: sub.G.readUInt16LE(2) & (K.MON_ITEM_MASK ?? 0xffff), friendship: sub.G[9] };
}
export const readMon = async (e, slot) => openMon(await e.rr(partyOf(e) + slot * MON.bytes, MON.bytes));
export async function setParty(e, mons) {
  for (let s = 0; s < 6; s++) {
    const m = mons[s] ?? Buffer.alloc(MON.bytes);
    for (let i = 0; i < MON.bytes; i += 4) await e.w32(partyOf(e) + s * MON.bytes + i, m.readUInt32LE(i));
  }
  await e.w8(countOf(e), mons.length);
}
// Same Pokémon, except what a trade changes natively (friendship 70; the mail slot is empty)
export function sameMon(got, sent) {
  if (MON.flat) { // the whole struct but the friendship byte (bits 22-29 of the word at +12) and the mail slot (the byte after the level)
    const a = Buffer.from(got.raw), b = Buffer.from(sent.raw);
    for (const m of [a, b]) { m.writeUInt32LE((m.readUInt32LE(12) & ~(0xff << 22)) >>> 0, 12); m[MON.level + 1] = 0xff; } // the mail slot is empty after a trade
    return a.equals(b);
  }
  const a = Buffer.from(got.plain), b = Buffer.from(sent.plain);
  a[9] = b[9] = 0;
  const head = (m) => Buffer.concat([m.raw.subarray(0, 28), m.raw.subarray(80, 85), m.raw.subarray(86, 100)]);
  return a.equals(b) && head(got).equals(head(sent)) && got.friendship === 70 && got.raw[85] === 0xff;
}
// Where two Pokémon differ (for the check details): data bytes as d<i>, struct bytes as r<i>
export function diffMon(got, sent) {
  if (MON.flat) return [...got.raw].map((v, i) => (v !== sent.raw[i] ? `r${i}:${sent.raw[i]}>${v}` : '')).filter(Boolean).join(' ') || 'same';
  const out = [];
  for (let i = 0; i < 48; i++) if (got.plain[i] !== sent.plain[i]) out.push(`d${i}:${sent.plain[i]}>${got.plain[i]}`);
  for (let i = 0; i < 100; i++) if ((i < 28 || i >= 80) && got.raw[i] !== sent.raw[i]) out.push(`r${i}:${sent.raw[i]}>${got.raw[i]}`);
  return out.join(' ') || 'same';
}
export const hexOf = (m) => `pid ${m.pid.toString(16)} ot ${m.ot.toString(16)} species ${m.species} item ${m.item} fr ${m.friendship}${m.shiny ? ' shiny' : ''}`;

// Another trainer for B (id and first letter of the name): both start from the same save
export async function otherTrainer(e) {
  const sb2 = await e.r32(at(e).gSaveBlock2Ptr);
  for (const [i, v] of [0x1C, 0xD4, 0x67, 0x2B].entries()) await e.w8(sb2 + 0x0A + i, v); // id 0x2B67D41C (unaligned)
  await e.w8(sb2, 0xBD); // "C"
}

// Fills the PC (14 boxes of 30) with copies of party slot 0: IsPokemonStorageFull
export async function fillPc(e) {
  if (PLACE.pc) { // CFRU's packed storage: PLACE.pc boxes behind a pointer table, a nonzero species in every slot (as wild-pair-catch-no-room)
    const c = PLACE.pc;
    await e.lua(`local m = coop.client.env.mem
      for b = 0, ${c.boxes - 1} do local base = m.read32(${c.table} + b * 4)
        for i = 0, ${c.slots - 1} do m.write32(base + i * ${c.size}, 0x0BADF00D) m.write32(base + i * ${c.size} + 4, 0x0BADF00D) m.write16(base + i * ${c.size} + ${c.speciesAt}, 1) end end`);
    return;
  }
  await e.lua(`local s = emu:read32(${STORAGE_PTR}) + 4
    local m = emu:readRange(${PARTY}, ${BOXB})
    for i = 0, ${BOXES} * 30 - 1 do for k = 0, ${BOXB - 1}, 4 do emu:write32(s + i * ${BOXB} + k, (string.unpack("<I4", m, k + 1))) end end`);
}

// The trade step this game is in: { id, ui } (ui 0 = waiting for the network or opening; null = no trade)
export async function step(e) {
  const s = await e.lua(`local s = coop.client.trade.s
    if not s then return "none" end
    local y = s.y
    return tostring(y):gsub("%s", "") .. " " .. tostring(y and y.sent and y.ui or 0)`);
  if (s === 'none') return null;
  const [id, ui] = s.split(' ');
  return { id, ui: Number(ui) };
}
const tap = async (d, e, key, hold = 4, after = 8) => { await e.keys(key); await d.step(hold); await e.keys(0); await d.step(after); };

// Plays the trade UI with the keys, in both games, until neither has a trade and both are free in the world.
// plans: Map(emu -> { menu: n or [n, ...] one per menu, party: [slot or null = B], ask: [true/false], bag: true, hold: true = no keys }).
// bag: false = B; [[key, frames after], ...] = those taps (FireRed's TM Case and Berry Pouch); otherwise A, A.
// each(f): called every 10 frames (to cut the network at a given step). stop(): ends the drive early (a battle started).
// Returns the frames used or -1.
export async function drive(d, plans, { max = 6000, each, stop } = {}) {
  const seen = new Map();
  let calm = 0;
  for (let f = 0; f <= max; f += 10) {
    let any = false;
    for (const e of [d.A, d.B]) {
      const st = await step(e);
      if (!st) continue;
      any = true;
      const plan = plans.get(e) ?? {};
      if (plan.hold) continue;
      let k = seen.get(e);
      if (!k || k.id !== st.id || k.ui !== st.ui) { k = { id: st.id, ui: st.ui, t0: e.frame, last: -1000, done: false }; seen.set(e, k); }
      const age = e.frame - k.t0;
      if (st.ui === UI.SAY || st.ui === UI.SCENE) {
        if (e.frame - k.last >= (st.ui === UI.SAY ? 20 : 30)) { k.last = e.frame; await tap(d, e, KEY.A); }
      } else if (st.ui === UI.ASK) {
        if (k.yes === undefined) k.yes = (plan.ask ?? []).length ? plan.ask.shift() : true;
        if (e.frame - k.last >= 20) { k.last = e.frame; await tap(d, e, k.yes ? KEY.A : KEY.B); }
      } else if (st.ui === UI.MENU && !k.done && age >= 20) {
        k.done = true;
        const downs = Array.isArray(plan.menu) ? plan.menu.shift() ?? 0 : plan.menu ?? 0;
        for (let i = 0; i < downs; i++) await tap(d, e, KEY.DOWN);
        await tap(d, e, KEY.A);
      } else if (st.ui === UI.PARTY && !k.done && age >= 150 && !(await inOverworld(e))) {
        k.done = true;
        const slot = (plan.party ?? []).length ? plan.party.shift() : 0;
        if (slot === null) await tap(d, e, KEY.B);
        else {
          // the keys from slot 0 to `slot`: DOWN each (the vanilla column), or the place's own (PLACE.partyKeys, a grid party screen)
          const keys = PLACE.partyKeys?.[slot] ?? Array(slot).fill('DOWN');
          for (const key of keys) await tap(d, e, KEY[key]);
          await tap(d, e, KEY.A);
        }
      } else if (st.ui === UI.BAG && !k.done && age >= 180 && !(await inOverworld(e))) {
        k.done = true;
        if (Array.isArray(plan.bag)) { for (const [key, after] of plan.bag) await tap(d, e, key, 4, after); continue; }
        await tap(d, e, KEY.A, 4, 30);
        await tap(d, e, plan.bag === false ? KEY.B : KEY.A);
      }
    }
    if (!any) {
      const free = async (e) => (await inOverworld(e)) && (await e.r8(at(e).sLockFieldControls)) === 0;
      calm = (await free(d.A)) && (await free(d.B)) ? calm + 1 : 0;
      if (calm >= 3) return f;
    } else calm = 0;
    if (each) await each(f);
    if (stop && await stop()) return f;
    await d.step(10);
  }
  return -1;
}

// A turns to B's avatar (one tile to the right) and presses A: our menu. Returns whether A's trade session started.
export async function talk(d, e = d.A, dir = 'RIGHT') {
  await tap(d, e, KEY[dir], 4, 16);
  for (let i = 0; i < 5; i++) {
    await tap(d, e, KEY.A, 4, 16);
    if (await step(e)) return true;
  }
  return false;
}
export const last = async (e) => e.lua(`local l = coop.client.trade.last
  return l and string.format("%s %s %s %s %s", l.role, tostring(l.kind), tostring(l.result), tostring(l.frames), tostring(l.handover)) or "none"`);
export const journals = async (e) => e.lua(`local t = coop.client.trade local n = 0
  for _ in pairs(t.committed) do n = n + 1 end for _ in pairs(t.doubts) do n = n + 1 end return tostring(n)`).then(Number);

// A pocket (pret, reference only: SaveBlock1 + K.SB1_BAG, PLACE.bag.pockets[pocket] slots (Emerald's items 30) { u16 item, u16
// quantity ^ low 16 bits of SaveBlock2 + K.SB2_KEY }): exactly these [item, quantity] pairs, the rest empty
export async function setPocket(e, items, pocket = 'items') {
  const base = await bagAt(e, pocket), key = (await e.r32((await e.r32(A.gSaveBlock2Ptr)) + K.SB2_KEY)) & 0xffff;
  const slots = bagSlots(pocket);
  for (let i = 0; i < slots; i++) {
    const [id, qty] = items[i] ?? [0, 0];
    await e.w16(base + i * 4, id);
    await e.w16(base + i * 4 + 2, qty ^ key);
  }
}
// The 80 bytes of the PC Pokémon with this personality, or null
export async function inPc(e, pid) {
  if (PLACE.pc) { // CFRU's packed storage: the record (PLACE.pc.size bytes: pid +0, ot +4, nickname +8, species at speciesAt)
    const c = PLACE.pc;
    const at = Number(await e.lua(`local m = coop.client.env.mem
      for b = 0, ${c.boxes - 1} do local base = m.read32(${c.table} + b * 4)
        for i = 0, ${c.slots - 1} do local a = base + i * ${c.size}
          if m.read32(a) == ${pid >>> 0} and m.read32(a + 4) ~= 0 then return tostring(a) end end end
      return "0"`));
    return at ? e.rr(at, c.size) : null;
  }
  const at = Number(await e.lua(`local s = emu:read32(${STORAGE_PTR}) + 4
    for i = 0, ${BOXES} * 30 - 1 do if emu:read32(s + i * ${BOXB}) == ${pid >>> 0} and emu:read32(s + i * ${BOXB} + 4) ~= 0 then return tostring(s + i * ${BOXB}) end end
    return "0"`));
  return at ? e.rr(at, BOXB) : null;
}
// Whether a PC record is this Pokémon: byte for byte on the vanilla 80-byte box mon; on CFRU's packed record the identity (pid, ot,
// nickname, species) the receiver keeps
export function pcSame(box, mon) {
  if (!box) return false;
  if (!PLACE.pc) return box.equals(mon.raw.subarray(0, BOXB));
  return box.readUInt32LE(0) === mon.pid && box.readUInt32LE(4) === mon.ot && box.subarray(8, 18).equals(mon.raw.subarray(8, 18)) &&
    box.readUInt16LE(PLACE.pc.speciesAt) === mon.species;
}
// Both parties as they are (count and the 6 slots)
export const parties = async (d) => Buffer.concat([Buffer.from([await d.A.r8(PARTY_COUNT), await d.B.r8(PARTY_COUNT)]),
  await d.A.rr(PARTY, 600), await d.B.rr(PARTY, 600)]);

// Waits (up to `frames`) for both journals to close: the "tk" may still be on its way when both are free. Returns [A, B].
export async function settled(d, frames = 900) {
  let n = [];
  for (let f = 0; f <= frames; f += 30) {
    n = [await journals(d.A), await journals(d.B)];
    if (n[0] === 0 && n[1] === 0) break;
    await d.step(30);
  }
  return n;
}

// The two games run two versions of the app and one of them knows that such a pair does not trade
export const refusesTrades = async (d) => {
  for (const e of [d.A, d.B]) if ((await e.lua('local c = coop.client; return tostring(c._trade_build ~= nil and c:_trade_build())')) === 'true') return true;
  return false;
};

// Both next to each other indoors (PLACE.trade: Emerald's Cutter's house in Rustboro City, A at (4,6), B at (5,6)), each with their party
export async function tradeDuo(states, partyA, partyB, before) {
  const T = PLACE.trade;
  return bothAt(states, T.group, T.map, T.a, T.b, async (x) => {
    await setParty(x.A, partyA);
    await setParty(x.B, partyB);
    await otherTrainer(x.B);
    if (before) await before(x);
  });
}

// A shiny Pikachu from a third trainer (id 0x1234ABCD, "ROSA"), with everything set
const SHINY_OT = 0x1234abcd;
const shinyPid = (((SHINY_OT & 0xffff) ^ (SHINY_OT >>> 16) ^ 0x5678 ^ 3) << 16 | 0x5678) >>> 0;
export const SHINY = makeMon({ pid: shinyPid, ot: SHINY_OT, species: 25, item: ITEM.ANTIDOTE, exp: 5000, friendship: 200,
  moves: [[84, 28], [45, 40], [86, 18], [98, 30]], ppBonuses: 0x1B, evs: [12, 34, 56, 78, 90, 20], ivs: [31, 0, 15, 30, 7, 22],
  pokerus: 0x13, metLocation: 21, metLevel: 9, ball: 1, otGender: 1, ability: 1, ribbons: 0x0480_1249, nick: 'Sparky',
  otName: 'ROSA', level: 20, hp: 47 });
export const ZIG = makeMon({ pid: 0x0BADF00D, ot: 0x2B67D41C, species: SPECIES.ZIGZAGOON, item: ITEM.POTION, exp: 900, friendship: 90,
  moves: [[33, 35], [39, 30]], evs: [1, 2, 3, 4, 5, 6], ivs: [3, 6, 9, 12, 15, 18], metLocation: 17, metLevel: 3, nick: 'Ziggy',
  otName: 'CB', level: 9, hp: 28 });
export const FILLER = (n, species = SPECIES.MUDKIP) => makeMon({ pid: 0x11110000 + n, ot: 0x22220000 + n, species, nick: 'FILL', otName: 'X', hp: 30 });

export default async function (t, states) {
  // (tradeWhy removed)
  const d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)]);
  try {
    // what each one holds right before the talk: the game may already have run its own daily rules on the built Pokémon
    // (the RTC day changed, so the Pokérus days count down natively)
    const sent = [await readMon(d.A, 0), await readMon(d.B, 0)];
    t.note(`invented setup: both side by side in ${PLACE.trade.where}, two Pokémon each built by the bench, B with their own trainer`);
    t.check('setup: side by side, B\'s avatar in A\'s game, two Pokémon each, a shiny Pikachu from a third trainer',
      sent[0].shiny && (await d.A.r8(PARTY_COUNT)) === 2 && (await d.B.r8(PARTY_COUNT)) === 2 && !!(await d.A.lua('return coop.client.obj_id')),
      `A ${posStr(await pos(d.A))} B ${posStr(await pos(d.B))}; ${hexOf(sent[0])}`);
    // the receiver's Pokédex by the game's own numbers (an expansion hack has its own: nationalOf)
    const no = [await nationalOf(d.A, SPECIES.ZIGZAGOON), await nationalOf(d.B, 25)];
    const dex0 = [await dexOwned(d.A, no[0]), await dexOwned(d.B, no[1])];
    const t0 = d.A.frame;
    const started = await talk(d);
    const used = await drive(d, new Map([[d.A, { menu: 0, party: [0], ask: [true] }], [d.B, { ask: [true], party: [0] }]]));
    const secs = ((d.A.frame - t0) / 60).toFixed(1);
    const got = [await readMon(d.A, 0), await readMon(d.B, 0)];
    t.check('A talks to B\'s avatar, both go through the menus and the native scene, and both end free in the world',
      started && used >= 0, `start ${started}, ${used} frames; A ${await last(d.A)}; B ${await last(d.B)}`);
    t.check('B receives A\'s shiny Pikachu byte for byte (IVs, EVs, moves and PP, item, nickname, ribbons, Pokérus, met data), still shiny, with its original trainer',
      sameMon(got[1], sent[0]) && got[1].shiny && got[1].ot === SHINY_OT, `B slot 0: ${hexOf(got[1])}; ${diffMon(got[1], sent[0])}`);
    t.check('A receives B\'s Zigzagoon byte for byte (friendship 70, the native rule)', sameMon(got[0], sent[1]), `A slot 0: ${hexOf(got[0])}; ${diffMon(got[0], sent[1])}`);
    t.check('both keep their other Pokémon and the party count', (await d.A.r8(PARTY_COUNT)) === 2 && (await d.B.r8(PARTY_COUNT)) === 2 &&
      (await readMon(d.A, 1)).pid === openMon(FILLER(1)).pid && (await readMon(d.B, 1)).pid === openMon(FILLER(2)).pid, 'party counts 2 / 2');
    dexT(t, 'the receiver\'s Pokédex: seen and caught', dex0[0] === 0 && dex0[1] === 0 && (await dexOwned(d.A, no[0])) === 1 && (await dexOwned(d.B, no[1])) === 1,
      `before A ${dex0[0]} B ${dex0[1]} (numbers ${no.join(', ')})`);
    const open = await settled(d);
    t.check('journals closed in both (commit acknowledged)', open[0] === 0 && open[1] === 0, `committed + doubts: A ${open[0]} B ${open[1]}`);
    t.note(`trade duration: ${secs} s from the talk to both free (keys included); A ${await last(d.A)} (role kind result frames handover)`);
  } finally { await d.close(); }
}
