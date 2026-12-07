// SPDX-License-Identifier: GPL-3.0-or-later

// obs-snapshot-personality: the OBS snapshot (lib/obs.lua) carries each Pokémon's personality value, gender and
// held item, in the party and in the graveyard, and the partner's copy of them is checked field by field.
// (1) Six Pokémon in A's party, each with a personality, a species with a known gender ratio and an item (invented setup, written as
//     the game's own struct: the personality, then the substructures encrypted with it on a pret layout). The snapshot's pid and held
//     item must equal what the game's party memory holds, decoded here independently of lib/mon.lua; gender must follow the species
//     ratio the ROM keeps (read from the running game; its value for four known species is asserted too, which pins the offset).
// (2) One of them at 0 HP is in the graveyard with the same three fields after the old four.
// (3) B's snapshot reaches A over the real extras channel (A's OBS view on) with the new fields equal to B's memory.
// (4) A bad partner field is dropped alone: the same message with a bad pid, gender and item reaches A's peer data with the rest intact.
//   COOP_ROM=<FireRed English rev0> [COOP_PATCH=<Radical Red 4.1 .ups>] COOP_LOCAL=.local-<id> node harness/run.mjs obs-snapshot-personality
import { Duo } from '../lib/duo.mjs';
import { A, K, REC, sym } from '../lib/addr.mjs';
import { givePokemon, PLAYER_PARTY, MON } from '../lib/game.mjs';

export const title = 'OBS snapshot: personality, gender and held item match the game\'s party data; a bad partner field is dropped';
export const unlocked = true;
export function skip() {
  if (K.INFO_GENDER === undefined || MON.flat || K.MON_SPECIES_MASK !== undefined) return `needs the species gender ratio (INFO_GENDER) and a pret-style Pokémon struct; the active ROM is ${REC.id}`;
  return undefined;
}

// species with a known ratio (the numbers 1-251 are the same on every Gen 3 game) and the byte the ROM must hold for each
const KNOWN = { 25: 127, 81: 255, 128: 0, 241: 254 }; // Pikachu, Magnemite, Tauros, Miltank
const BIG_ITEM = K.ITEMS_COUNT && K.ITEMS_COUNT > 500 ? 500 : 100; // above FireRed's 376 on the big hacks
// a personality that is a multiple of 24 (so the substructure order stays G A E M) with low byte `low` (a multiple of 8: 256 is 16 mod 24)
// and the upper 24 bits at or above `hi`
const pidWith = (low, hi) => { for (let h = hi; h < hi + 24; h++) { const v = (h * 256 + low) >>> 0; if (v % 24 === 0) return v; } throw new Error(`no pid for ${low}`); };
const PARTY = [
  { species: 25, pid: pidWith(0x10, 0x1A2B3C), item: 13 },        // Pikachu, low byte 16 < 127: female
  { species: 25, pid: pidWith(0xF0, 0x0D0E0F), item: BIG_ITEM },  // Pikachu, low byte 240 >= 127: male
  { species: 81, pid: pidWith(0x30, 0x445566), item: 0, hp: 0 },  // Magnemite, genderless, no item, fallen
  { species: 128, pid: pidWith(0x78, 0x778899), item: 4 },        // Tauros, always male
  { species: 241, pid: pidWith(0x08, 0xAABBCC), item: 17 },       // Miltank, always female
  { species: 4, pid: pidWith(0x20, 0x010203), item: 0 },          // Charmander (31)
];

// Writes slot `i` as the game's own struct: givePokemon's plain struct (personality 0, OT id 0), then the personality and, on a layout
// that encrypts, the 48 bytes of substructures XOR-ed with it (the key is personality ^ OT id)
async function put(e, i, m) {
  await givePokemon(e, { species: m.species, level: 20 + i, hp: m.hp ?? 30, item: m.item, slot: i, count: PARTY.length });
  const at = PLAYER_PARTY + i * MON.bytes;
  if (!K.MON_PLAIN) for (let o = 32; o < 80; o += 4) await e.w32(at + o, ((await e.r32(at + o)) ^ m.pid) >>> 0);
  await e.w32(at, m.pid >>> 0);
}

// The substructure order of a personality (pret: the 24 permutations of G A E M in lexicographic order) and the item it holds, read from
// the raw 100 bytes without lib/mon.lua
const ORDERS = (() => {
  const out = [], rank = { G: 0, A: 1, E: 2, M: 3 };
  const go = (pre, rest) => { if (!rest.length) out.push(pre); else for (const c of rest) go(pre + c, rest.filter((x) => x !== c)); };
  go('', ['G', 'A', 'E', 'M']);
  return out.sort((a, b) => [...a].map((c) => rank[c]).join('').localeCompare([...b].map((c) => rank[c]).join('')));
})();
function rawFields(raw) {
  const pid = raw.readUInt32LE(0), otid = raw.readUInt32LE(4), key = K.MON_PLAIN ? 0 : (pid ^ otid) >>> 0;
  const g = K.MON_PLAIN ? 0 : ORDERS[pid % 24].indexOf('G');
  const word = (raw.readUInt32LE(32 + g * 12) ^ key) >>> 0;
  return { pid, species: word & 0xFFFF, item: word >>> 16 };
}
const ratioOf = async (e, species) => e.r8(sym('gSpeciesInfo') + species * (K.INFO_BYTES ?? 28) + K.INFO_GENDER);
const genderOf = (ratio, pid) => (ratio === 255 ? 2 : ratio === 254 ? 1 : ratio === 0 ? 0 : (pid & 0xFF) >= ratio ? 0 : 1);
const hex = (n) => `0x${(n >>> 0).toString(16)}`;

async function snap(e) {
  return JSON.parse(await e.lua('return require("lib.json").encode(require("lib.obs").new(coop.client.env.mem, coop.client.save):snapshot())'));
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    t.note(`invented setup: ${PARTY.length} Pokémon with chosen personalities and items written into A's party and into B's (the game's own struct)`);
    const known = {};
    const ratios = {};
    for (const sp of new Set(PARTY.map((m) => m.species))) ratios[sp] = await ratioOf(d.A, sp);
    for (const sp of Object.keys(KNOWN)) known[sp] = ratios[sp] ?? await ratioOf(d.A, Number(sp));
    t.check('the ROM keeps the known gender ratios where INFO_GENDER points (Pikachu 127, Magnemite 255, Tauros 0, Miltank 254)',
      Object.entries(KNOWN).every(([sp, r]) => known[sp] === r), JSON.stringify(known));

    for (const [i, m] of PARTY.entries()) await put(d.A, i, m);
    const raws = [];
    for (let i = 0; i < PARTY.length; i++) raws.push(rawFields(Buffer.from(await d.A.rr(PLAYER_PARTY + i * MON.bytes, MON.bytes))));
    t.check('(setup) the party memory holds the chosen personalities, species and items',
      raws.every((r, i) => r.pid === PARTY[i].pid >>> 0 && r.species === PARTY[i].species && r.item === PARTY[i].item), JSON.stringify(raws.map((r) => [hex(r.pid), r.species, r.item])));

    // (1) the snapshot against the memory
    const s = await snap(d.A);
    const bad = [];
    for (const [i, r] of raws.entries()) {
      const p = s.p[i], want = genderOf(ratios[r.species], r.pid);
      if (!p || p.pv !== r.pid) bad.push(`slot ${i} pid ${p?.pv} vs ${hex(r.pid)}`);
      else if ((p.it ?? 0) !== r.item) bad.push(`slot ${i} item ${p.it} vs ${r.item}`);
      else if (p.g !== want) bad.push(`slot ${i} gender ${p.g} vs ${want}`);
    }
    t.check('(1) the snapshot\'s pid and held item equal the game\'s party data for every slot, and gender follows the species ratio',
      s.p.length === PARTY.length && bad.length === 0, bad.join('; ') || `${s.p.length} slots: ${s.p.map((p) => `${hex(p.pv)}/${p.g}/${p.it ?? '-'}`).join(' ')}`);
    t.check('(1) an empty item is absent from the entry, and the old fields are where they were',
      s.p[2].it === undefined && s.p[0].s === 25 && s.p[0].l === 20 && s.p[0].h === 30 && s.p[0].m === 30, JSON.stringify(s.p[2]));

    // (2) the graveyard: the party Pokémon at 0 HP, the old four fields then pid, gender, item
    const dead = s.d.find((e) => e[0] === 81);
    t.check('(2) the fallen Pokémon is in the graveyard with pid, gender and item after the old four fields',
      s.d.length === 1 && dead?.length === 7 && dead[4] === PARTY[2].pid >>> 0 && dead[5] === 2 && dead[6] === 0, JSON.stringify(s.d));

    // (3) B's team reaches A over the extras channel with the fields intact
    for (const [i, m] of PARTY.entries()) await put(d.B, i, { ...m, hp: 30, item: m.item });
    await d.A.lua('coop.client:set_extras({ ob = true })');
    const rawsB = [];
    for (let i = 0; i < PARTY.length; i++) rawsB.push(rawFields(Buffer.from(await d.B.rr(PLAYER_PARTY + i * MON.bytes, MON.bytes))));
    const peer = async () => JSON.parse(await d.A.lua('local o = coop.client.x.peer.o; return o and require("lib.json").encode(o) or "null"'));
    let got = null;
    const used = await d.until(async () => { got = await peer(); return !!got && got.p.length === PARTY.length && got.p[5]?.pv !== undefined; }, { max: 1500 });
    const badB = [];
    if (got) for (const [i, r] of rawsB.entries()) {
      const p = got.p[i];
      if (!p || p.pv !== r.pid || (p.it ?? 0) !== r.item || p.g !== genderOf(ratios[r.species], r.pid)) badB.push(`slot ${i}: ${JSON.stringify(p)}`);
    }
    t.check('(3) B\'s snapshot reaches A with pid, gender and item equal to B\'s party memory', used >= 0 && badB.length === 0,
      badB.join('; ') || `after ${used} frames: ${got?.p.map((p) => `${hex(p.pv)}/${p.g}/${p.it ?? '-'}`).join(' ')}`);

    // (4) a bad field in the partner's message is dropped alone, the rest of the entry and the other entries stay
    await d.A.lua(`local c = coop.client
      c:_x_on_px({ o = { p = { { s = 25, l = 9, h = 5, m = 20, pv = -1, g = 7, it = 99999 }, { s = 81, l = 3, pv = 12, g = 2, it = 1 } },
        d = { { 25, 4, 18, "Z", 1.5, 9, "x" } } } })`);
    const p4 = await peer();
    const [a, b] = p4.p, z = p4.d[0];
    t.check('(4) a bad pid, gender and item are dropped from the entry, which keeps its level and HP; a good entry passes whole',
      p4.p.length === 2 && a.s === 25 && a.l === 9 && a.h === 5 && a.pv === undefined && a.g === undefined && a.it === undefined &&
      b.pv === 12 && b.g === 2 && b.it === 1, JSON.stringify(p4.p));
    t.check('(4) a graveyard entry with bad new fields falls back to pid 0, gender unknown (3), item 0, keeping its nickname',
      p4.d.length === 1 && z[3] === 'Z' && z[4] === 0 && z[5] === 3 && z[6] === 0, JSON.stringify(p4.d));
  } finally { await d.close(); }
}
