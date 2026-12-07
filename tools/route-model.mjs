#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Route model of the co-op EXP and money. Deterministic: the same ROM gives the same table.
//
//   node tools/route-model.mjs [--rom <file>] [--json] [--wild 0,10,25] [--pair 100,125,150,175,200]
//
// --rom   the dump to read (default COOP_ROM, else the machine's Emerald, tools/local-paths.mjs); BPEE or BPRE rev0
// --json  prints the tables as JSON instead of text
//
// What it does: for each stretch of the vanilla route between two leaders (SECTIONS, below; the order of a first playthrough),
// it takes the trainers the pairing table places on those maps (lua/data/<id>/pairs.lua, its map comment), reads their
// parties from the ROM in memory (gTrainers, gSpeciesInfo, gExperienceTables: lua/data/<id>/symbols.lua) and sums the EXP
// the game's own formula gives (pret Cmd_getexp, src/battle_script_commands.c):
//   calc = expYield * level / 7, split among the living participants, x1.5 in a trainer battle (rounded down at each step).
// Solo: every trainer once, one participant (the starter carries the whole EXP). Pair: every battle of the co-op once
// (a pair of trainers, a gym trainer met alone and again beside their leader, a leader or loner alone with their whole party,
// the rival split with the small rival), each opponent split between the two players' participants (one each: calc / 2),
// then x exp_pair / 100 (the stub's exp_tune, patches/coop.c). Wild battles are bracketed (--wild: battles per section,
// solo): a pair meets about twice as many (either player's step can start one) and each is a 2v2
// whose two Pokemon are each split in two, so a pair battle is worth about one solo wild battle to each player (x exp_pair).
// The mean wild EXP of a section is the slot-weighted mean of its maps' land tables (water where a section has no land).
// Levels: the starter (level 5, its curve read from the ROM) after the section's EXP. Money: start 3000, every prize once;
// a pair splits each battle's total in two (prize_split 50; lua/lib/pair.lua prize_share). Nothing ROM-derived is written:
// the ROM is read in memory and only the computed numbers are printed.
import { readFileSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { homedir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { defaultRom } from './local-paths.mjs';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const PRET = process.env.PRET_DIR || join(homedir(), '.cache', 'pret');

// ---- the game's formula (pure) ----
// Cmd_getexp: the EXP one participant gets for one opponent. n = living participants (viaSentIn), trainer = trainer battle.
// share = Exp. Share holders, holder = this one holds it (and was not sent in). mine (a pair): this player's own
// participants among the n; then share counts this player's holders only, and the stub's exp_split halves only this player's
// pool, floor(calc * mine / n), as the game does alone (patches/coop.c). Without mine, the game's rule over the whole party.
export function gain(expYield, level, { n = 1, trainer = false, share = 0, holder = false, pct = 100, mine = 0 } = {}) {
  const calc = Math.floor((expYield * level) / 7) & 0xffff;
  let d;
  if (share && mine) { // a pair with a holder of this player's: half of this player's pool to its participants, half to its holders
    const pool = Math.floor(Math.floor((calc * mine) / n) / 2);
    d = Math.max(1, holder ? Math.floor(pool / share) : Math.floor(pool / mine));
  } else if (share) { // at least one Exp. Share holder in the party: half to the participants, half to the holders
    d = holder ? 0 : Math.max(1, Math.floor(Math.floor(calc / 2) / n));
    if (holder) d = Math.max(1, Math.floor(Math.floor(calc / 2) / share));
  } else d = Math.max(1, Math.floor(calc / n));
  if (trainer) d = Math.floor((d * 150) / 100);
  return pct === 100 ? d : Math.floor((d * pct) / 100);
}
// The level a Pokemon with `exp` has on its growth curve (table: the 101 thresholds of gExperienceTables[growth])
export function levelOf(table, exp) {
  let l = 1;
  while (l < 100 && table[l + 1] <= exp) l++;
  return l;
}
// Medium Slow (growth 3), the curve of the six starters; for the test and as the fallback of a ROM-less run
export const mediumSlow = (n) => (n <= 1 ? 0 : Math.floor((6 * n ** 3) / 5 - 15 * n ** 2 + 100 * n - 140));

// ---- the route (game knowledge, not ROM data): sections in the order of a first playthrough ----
// maps: the trainers' maps (the pairing table's comment); wild: the maps whose wild tables the section's encounters come from.
// rival: the variant met (the player's starter decides it); skip: trainer constants left out (optional, post-game).
// Left out on Emerald: the Trick House, Routes 132-134, the S.S. Tidal, Meteor Falls' Steven, the Seashore House is in;
// on FireRed: the Sevii Islands 4-7 (post-game) and every rematch.
export const SECTIONS = {
  bpee: {
    starter: 283, // Mudkip: the rival (May) then has Treecko
    rival: /^TRAINER_(MAY)_.*_TREECKO$/, rivalAny: /^TRAINER_(MAY|BRENDAN)_/,
    skip: /_[2-9]$/, // the Gabby and Ty interviews after the first are rematches
    list: [
      { leader: 'Roxanne', boss: /^TRAINER_ROXANNE_1$/, maps: ['Route103:rival', 'Route102', 'Route104', 'PetalburgWoods', 'RustboroCity_Gym'], wild: ['Route101', 'Route102', 'Route103', 'Route104', 'PetalburgWoods'] },
      { leader: 'Brawly', boss: /^TRAINER_BRAWLY_1$/, maps: ['Route104:rival', 'Route116', 'RusturfTunnel', 'DewfordTown_Gym'], wild: ['Route116', 'RusturfTunnel', 'GraniteCave_1F'] },
      { leader: 'Wattson', boss: /^TRAINER_WATTSON_1$/, maps: ['Route109', 'Route109_SeashoreHouse', 'SlateportCity_OceanicMuseum_2F', 'Route110', 'MauvilleCity', 'MauvilleCity_Gym'], wild: ['Route110'] },
      { leader: 'Flannery', boss: /^TRAINER_FLANNERY_1$/, maps: ['Route117', 'Route111', 'Route112', 'MtChimney', 'JaggedPass', 'Route113', 'Route114', 'LavaridgeTown_Gym_1F', 'LavaridgeTown_Gym_B1F'], wild: ['Route117', 'Route111', 'Route112', 'FieryPath', 'Route113', 'Route114', 'JaggedPass'] },
      { leader: 'Norman', boss: /^TRAINER_NORMAN_1$/, maps: ['PetalburgCity_Gym'], wild: ['Route117', 'RusturfTunnel', 'Route104', 'PetalburgWoods'] },
      { leader: 'Winona', boss: /^TRAINER_WINONA_1$/, maps: ['Route105', 'Route106', 'Route107', 'Route108', 'AbandonedShip_Corridors_1F', 'AbandonedShip_Corridors_B1F', 'AbandonedShip_Rooms_1F', 'AbandonedShip_Rooms2_1F', 'Route103', 'Route118', 'Route119', 'Route119_WeatherInstitute_1F', 'Route119_WeatherInstitute_2F', 'FortreeCity_Gym'], wild: ['Route118', 'Route119'] },
      { leader: 'Tate & Liza', boss: /^TRAINER_TATE_AND_LIZA_1$/, maps: ['Route120', 'Route121', 'MtPyre_2F', 'MtPyre_3F', 'MtPyre_4F', 'MtPyre_5F', 'MtPyre_6F', 'MtPyre_Summit', 'LilycoveCity', 'Route115', 'MagmaHideout_1F', 'MagmaHideout_2F_1R', 'MagmaHideout_2F_2R', 'MagmaHideout_3F_1R', 'MagmaHideout_3F_2R', 'MagmaHideout_4F', 'Route123', 'AquaHideout_1F', 'AquaHideout_B1F', 'AquaHideout_B2F', 'Route124', 'Route125', 'MossdeepCity_Gym'], wild: ['Route120', 'Route121', 'MtPyre_1F', 'MtPyre_Exterior', 'Route123', 'MagmaHideout_1F'] },
      { leader: 'Juan', boss: /^TRAINER_JUAN_1$/, maps: ['MossdeepCity_SpaceCenter_1F', 'MossdeepCity_SpaceCenter_2F', 'Route126', 'Route127', 'Route128', 'SeafloorCavern_Room1', 'SeafloorCavern_Room3', 'SeafloorCavern_Room4', 'SeafloorCavern_Room9', 'SootopolisCity_Gym_1F', 'SootopolisCity_Gym_B1F'], wild: ['SeafloorCavern_Room1', 'Route126', 'Route127', 'Route128'] },
      { leader: 'League', boss: /^TRAINER_SIDNEY$/, after: /^TRAINER_(PHOEBE|GLACIA|DRAKE)$/, maps: ['Route129', 'Route130', 'Route131', 'MeteorFalls_1F_2R', 'VictoryRoad_1F', 'VictoryRoad_B1F', 'VictoryRoad_B2F', 'EverGrandeCity_SidneysRoom', 'EverGrandeCity_PhoebesRoom', 'EverGrandeCity_GlaciasRoom', 'EverGrandeCity_DrakesRoom'], wild: ['VictoryRoad_1F', 'VictoryRoad_B1F', 'VictoryRoad_B2F'] },
      { leader: 'Champion', boss: /^TRAINER_WALLACE$/, maps: ['EverGrandeCity_ChampionsRoom'], wild: [] },
    ],
  },
  bpre: {
    starter: 1, // Bulbasaur: the rival then has Charmander
    rival: /^TRAINER_(RIVAL|CHAMPION_FIRST)_.*CHARMANDER$|^TRAINER_CHAMPION_FIRST_CHARMANDER$/, rivalAny: /^TRAINER_(RIVAL|CHAMPION)_/,
    skip: /_2$|REMATCH/,
    list: [
      { leader: 'Brock', boss: /^TRAINER_LEADER_BROCK$/, maps: ['ViridianForest', 'PewterCity_Gym'], wild: ['Route1', 'Route22', 'Route2', 'ViridianForest'] },
      { leader: 'Misty', boss: /^TRAINER_LEADER_MISTY$/, maps: ['Route3', 'MtMoon_1F', 'MtMoon_B2F', 'Route4', 'CeruleanCity', 'Route24', 'Route25', 'CeruleanCity_Gym'], wild: ['Route3', 'MtMoon_1F', 'MtMoon_B1F', 'MtMoon_B2F', 'Route4', 'Route24', 'Route25'] },
      { leader: 'Lt. Surge', boss: /^TRAINER_LEADER_LT_SURGE$/, maps: ['Route6', 'SSAnne_1F_Room2', 'SSAnne_1F_Room5', 'SSAnne_1F_Room7', 'SSAnne_2F_Corridor', 'SSAnne_2F_Room2', 'SSAnne_2F_Room4', 'SSAnne_B1F_Room1', 'SSAnne_B1F_Room2', 'SSAnne_B1F_Room3', 'SSAnne_B1F_Room4', 'SSAnne_Deck', 'VermilionCity_Gym'], wild: ['Route5', 'Route6'] },
      { leader: 'Erika', boss: /^TRAINER_LEADER_ERIKA$/, maps: ['Route11', 'Route9', 'Route10', 'RockTunnel_1F', 'RockTunnel_B1F', 'Route8', 'CeladonCity_GameCorner', 'RocketHideout_B1F', 'RocketHideout_B2F', 'RocketHideout_B3F', 'RocketHideout_B4F', 'CeladonCity_Gym'], wild: ['Route11', 'Route9', 'Route10', 'RockTunnel_1F', 'RockTunnel_B1F', 'Route8', 'Route7'] },
      { leader: 'Koga', boss: /^TRAINER_LEADER_KOGA$/, maps: ['PokemonTower_2F', 'PokemonTower_3F', 'PokemonTower_4F', 'PokemonTower_5F', 'PokemonTower_6F', 'PokemonTower_7F', 'Route12', 'Route13', 'Route14', 'Route15', 'Route16', 'Route17', 'Route18', 'FuchsiaCity_Gym'], wild: ['PokemonTower_3F', 'PokemonTower_5F', 'Route12', 'Route13', 'Route14', 'Route15', 'Route16', 'Route17', 'Route18'] },
      { leader: 'Sabrina', boss: /^TRAINER_LEADER_SABRINA$/, maps: ['SilphCo_2F', 'SilphCo_3F', 'SilphCo_4F', 'SilphCo_5F', 'SilphCo_6F', 'SilphCo_7F', 'SilphCo_8F', 'SilphCo_9F', 'SilphCo_10F', 'SilphCo_11F', 'SaffronCity_Dojo', 'SaffronCity_Gym'], wild: ['Route7', 'Route8'] },
      { leader: 'Blaine', boss: /^TRAINER_LEADER_BLAINE$/, maps: ['Route19', 'Route20', 'Route21_North', 'Route21_South', 'PokemonMansion_1F', 'PokemonMansion_2F', 'PokemonMansion_3F', 'PokemonMansion_B1F', 'CinnabarIsland_Gym'], wild: ['SeafoamIslands_1F', 'SeafoamIslands_B1F', 'Route21_North', 'PokemonMansion_1F', 'PokemonMansion_2F'] },
      { leader: 'Giovanni', boss: /^TRAINER_LEADER_GIOVANNI$/, maps: ['OneIsland_KindleRoad', 'OneIsland_TreasureBeach', 'MtEmber_Exterior', 'ThreeIsland', 'ThreeIsland_BondBridge', 'ViridianCity_Gym'], wild: ['OneIsland_KindleRoad', 'MtEmber_Exterior', 'ThreeIsland_BondBridge'] },
      { leader: 'League', boss: /^TRAINER_ELITE_FOUR_LORELEI$/, after: /^TRAINER_ELITE_FOUR_(BRUNO|AGATHA|LANCE)$/, maps: ['Route22', 'VictoryRoad_1F', 'VictoryRoad_2F', 'VictoryRoad_3F', 'PokemonLeague_LoreleisRoom', 'PokemonLeague_BrunosRoom', 'PokemonLeague_AgathasRoom', 'PokemonLeague_LancesRoom'], wild: ['Route23', 'VictoryRoad_1F', 'VictoryRoad_2F', 'VictoryRoad_3F'] },
      { leader: 'Champion', boss: /^TRAINER_CHAMPION_FIRST_CHARMANDER$/, maps: ['PokemonLeague_ChampionsRoom'], wild: [] },
    ],
  },
};

// ---- the inputs, read live ----
// lua/data/<id>/pairs.lua: id -> { partner, kind, prize, mons, name, map }
export function parsePairs(text) {
  const out = new Map();
  const re = /^\s*\[(\d+)\] = \{ (\d+), (\d+), (\d+), (\d+), [^}]*\}, -- (TRAINER_\w+)(?: \+ (TRAINER_\w+))? \((\w+)\)/;
  for (const line of text.split('\n')) {
    const m = re.exec(line);
    if (m) out.set(+m[1], { id: +m[1], partner: +m[2], kind: +m[3], prize: +m[4], mons: +m[5], name: m[6], partnerName: m[7] ?? null, map: m[8] });
  }
  return out;
}
export function parseSymbols(text) {
  const out = {};
  for (const m of text.matchAll(/^\s*(\w+) = (0x[0-9A-Fa-f]+),/gm)) out[m[1]] = parseInt(m[2], 16);
  return out;
}
const sym = (text, name) => { const m = new RegExp(`^([0-9a-f]{8}) \\w \\w+ ${name}$`, 'm').exec(text); return m ? parseInt(m[1], 16) : null; };

export class Rom {
  constructor(buf) { this.b = buf; this.code = buf.toString('latin1', 0xac, 0xb0); this.rev = buf[0xbc]; }
  at(p) { return (p >>> 0) - 0x08000000; }
  u8(p) { return this.b[this.at(p)]; }
  u16(p) { return this.b.readUInt16LE(this.at(p)); }
  u32(p) { return this.b.readUInt32LE(this.at(p)); }
}

// One trainer's party: [{ species, level }] (gTrainers: 0x28 bytes, partyFlags +0, partySize +0x20, party +0x24; a party mon
// is 8 bytes, 16 with custom moves (partyFlags bit 0): iv +0, lvl +2, species +4)
export function trainerParty(rom, gTrainers, id) {
  const t = gTrainers + id * 0x28, flags = rom.u8(t), n = rom.u8(t + 0x20), p = rom.u32(t + 0x24), size = flags & 1 ? 16 : 8;
  const out = [];
  for (let i = 0; i < n; i++) out.push({ level: rom.u8(p + i * size + 2), species: rom.u16(p + i * size + 4) });
  return out;
}
// gSpeciesInfo (0x1C bytes): expYield +9, growthRate +19
export const speciesInfo = (rom, gSpeciesInfo, sp) => ({ yield: rom.u8(gSpeciesInfo + sp * 0x1c + 9), growth: rom.u8(gSpeciesInfo + sp * 0x1c + 19) });
export const expTable = (rom, gExp, growth) => Array.from({ length: 101 }, (_, l) => rom.u32(gExp + (growth * 101 + l) * 4));
// gWildMonHeaders (20 bytes: group, num, pad, land, water, rock, fish; ends at group 0xFF); land rates of pret's 12 slots
const LAND_RATES = [20, 20, 10, 10, 10, 10, 5, 5, 4, 4, 1, 1], WATER_RATES = [60, 30, 5, 4, 1];
export function wildTables(rom, headers) {
  const out = new Map();
  for (let h = headers; rom.u8(h) !== 0xff; h += 20) {
    const key = `${rom.u8(h)}:${rom.u8(h + 1)}`;
    const slots = (ptr, rates) => { if (!ptr) return null; const mons = rom.u32(ptr + 4); return rates.map((r, i) => ({ rate: r, min: rom.u8(mons + i * 4), max: rom.u8(mons + i * 4 + 1), species: rom.u16(mons + i * 4 + 2) })); };
    if (!out.has(key)) out.set(key, { land: slots(rom.u32(h + 4), LAND_RATES), water: slots(rom.u32(h + 8), WATER_RATES) });
  }
  return out;
}
// The mean EXP of one wild battle (one participant, no trainer x1.5) over a table's slots, levels uniform in min..max
export function wildMean(slots, yieldOf) {
  let sum = 0, w = 0;
  for (const s of slots) {
    let e = 0;
    for (let l = s.min; l <= s.max; l++) e += gain(yieldOf(s.species), l);
    sum += s.rate * e / (s.max - s.min + 1); w += s.rate;
  }
  return w ? sum / w : 0;
}

// ---- the battles of each section ----
// solo: every trainer of the section's maps once. pair: each battle the co-op makes of them once: a pair (both ids, either
// order once), a gym trainer alone (kind 3) and again beside the leader (kind 1), a leader or loner alone (3, 4), the rival
// (5, its party split with the small rival). In a pair each trainer brings at most 3 (CreateNPCTrainerParty with
// TWO_OPPONENTS); alone, the whole party.
export function sectionBattles(pairs, section, game) {
  const g = SECTIONS[game];
  const ids = [];
  for (const spec of section.maps) {
    const [map, only] = spec.split(':');
    for (const t of pairs.values()) {
      if (t.map !== map || g.skip.test(t.name)) continue;
      const isRival = g.rivalAny.test(t.name);
      // a rival met on a map another section names as `map:rival` belongs to that section only
      const rivalElsewhere = g.list.some((o) => o.maps.includes(`${map}:rival`));
      if (only === 'rival' ? !isRival : (isRival && rivalElsewhere)) continue;
      if (isRival && !g.rival.test(t.name)) continue;
      ids.push(t);
    }
  }
  const solo = ids.map((t) => [t.id]);
  const seen = new Set(), pair = [];
  for (const t of ids) {
    const both = t.partner && (t.kind === 1 || t.kind === 2);
    const key = both ? [t.id, t.partner].sort((a, b) => a - b).join('+') : String(t.id);
    if (seen.has(key)) continue;
    seen.add(key);
    pair.push(both ? [t.id, t.partner] : [t.id]);
  }
  return { solo, pair, trainers: ids };
}

// The model over the whole route for one ROM. For each section, the EXP the starter gets: the section's trainer EXP (solo:
// one participant; pair: calc / 2, x exp_pair) and its wild EXP, shared with the rest of the team (team[i] Pokemon taking
// turns: the starter gets 1 / team of it). The row of a leader is the state on arrival: every battle of its section but the
// leader's own (and, at the League, the Elite Four after the first, `after`), which go into the next row.
export const TEAM = [2, 3, 3, 4, 5, 6, 6, 6, 6, 6];
export function model(ctx, { wild = [0, 10, 25], pairPct = [100, 125, 150, 175, 200], start = 5, team = TEAM } = {}) {
  const { game, pairs, party, info, table, wildOf } = ctx;
  const g = SECTIONS[game];
  const curve = table(info(g.starter).growth);
  const exp0 = curve[start];
  const yieldOf = (sp) => info(sp).yield;
  const trainerExp = (mons, n) => mons.reduce((s, m) => s + gain(yieldOf(m.species), m.level, { n, trainer: true }), 0);
  const prizeOf = (id) => pairs.get(id)?.prize ?? 0;
  const late = (s, ids) => ids.some((id) => s.boss?.test(pairs.get(id).name) || s.after?.test(pairs.get(id).name));
  // the starter's EXP so far: solo and pair (before exp_pair) from trainers; mean wild EXP of one battle, per section weight
  const acc = { solo: 0, pairBase: 0, wildW: 0, mSolo: 3000, mPair: 3000 };
  const rows = [];
  g.list.forEach((s, i) => {
    const share = 1 / (team[i] ?? team[team.length - 1]);
    const b = sectionBattles(pairs, s, game);
    const tabs = s.wild.map((m) => wildOf(m)).filter(Boolean);
    const land = tabs.map((t) => t.land).filter(Boolean), water = tabs.map((t) => t.water).filter(Boolean);
    const use = land.length ? land : water;
    const wmean = use.length ? use.reduce((x, t) => x + wildMean(t, yieldOf), 0) / use.length : 0;
    const add = (pass) => {
      for (const [id] of b.solo) if (late(s, [id]) === pass) { acc.solo += trainerExp(party(id), 1) * share; acc.mSolo += prizeOf(id); }
      for (const ids of b.pair) if (late(s, ids) === pass) {
        const mons = ids.length === 2 ? ids.flatMap((id) => party(id).slice(0, 3)) : party(ids[0]);
        acc.pairBase += trainerExp(mons, 2) * share;
        acc.mPair += Math.floor(ids.reduce((x, id) => x + prizeOf(id), 0) / 2);
      }
    };
    add(false);
    acc.wildW += wmean * share; // the section's wild battles happen before its leader
    rows.push({ leader: s.leader, ...acc, trainers: b.trainers.length, battles: b.pair.length });
    add(true);
  });
  const lv = (e) => levelOf(curve, exp0 + Math.floor(e));
  return rows.map((r) => {
    const out = { leader: r.leader, moneySolo: r.mSolo, moneyPair: r.mPair, solo: {}, pair: {},
      exp: { solo: Math.round(r.solo), pairBase: Math.round(r.pairBase), wildPerBattle: Math.round(r.wildW) }, trainers: r.trainers, battles: r.battles };
    for (const w of wild) {
      out.solo[w] = lv(r.solo + w * r.wildW);
      out.pair[w] = {};
      for (const p of pairPct) out.pair[w][p] = lv(((r.pairBase + 2 * w * r.wildW) * p) / 100);
    }
    return out;
  });
}

// The context of a ROM: its pairing table, symbols, and the readers
export function romContext(romPath) {
  const rom = new Rom(readFileSync(romPath));
  if (rom.rev !== 0 || !['BPEE', 'BPRE'].includes(rom.code)) throw new Error(`route model: ${rom.code} rev${rom.rev} has no section list (BPEE and BPRE rev0)`);
  const game = rom.code.toLowerCase();
  const dataDir = join(ROOT, 'lua', 'data', game === 'bpee' ? '' : game);
  const pairs = parsePairs(readFileSync(join(dataDir, 'pairs.lua'), 'utf8'));
  const S = parseSymbols(readFileSync(join(dataDir, 'symbols.lua'), 'utf8'));
  const symFile = game === 'bpee' ? join(PRET, 'symbols', 'pokeemerald.sym') : join(PRET, 'pokefirered-sym', 'pokefirered.sym');
  const groupsFile = join(PRET, game === 'bpee' ? 'master' : 'pokefirered', 'data', 'maps', 'map_groups.json');
  for (const f of [symFile, groupsFile]) if (!existsSync(f)) throw new Error(`route model: ${f} is missing (set PRET_DIR)`);
  const symText = readFileSync(symFile, 'utf8');
  const headers = sym(symText, 'gWildMonHeaders');
  const groups = JSON.parse(readFileSync(groupsFile, 'utf8'));
  const mapId = new Map();
  groups.group_order.forEach((gname, gi) => groups[gname].forEach((m, mi) => mapId.set(m, `${gi}:${mi}`)));
  const wild = wildTables(rom, headers);
  for (const s of SECTIONS[game].list) for (const m of [...s.maps.map((x) => x.split(':')[0]), ...s.wild]) if (!mapId.has(m)) throw new Error(`route model: unknown map ${m}`);
  const infoCache = new Map(), tableCache = new Map();
  return {
    game, pairs, rom,
    party: (id) => trainerParty(rom, S.gTrainers, id),
    info: (sp) => { if (!infoCache.has(sp)) infoCache.set(sp, speciesInfo(rom, S.gSpeciesInfo, sp)); return infoCache.get(sp); },
    table: (g) => { if (!tableCache.has(g)) tableCache.set(g, expTable(rom, S.gExperienceTables, g)); return tableCache.get(g); },
    wildOf: (map) => wild.get(mapId.get(map)) ?? null,
  };
}

function fmt(rows, wild, pairPct, game) {
  const L = [];
  L.push(`${game.toUpperCase()}: level on arrival at each leader (starter from level 5; wild battles per section, solo: ${wild.join(' / ')})`);
  L.push(['leader', 'solo', ...pairPct.map((p) => `pair ${p}`), 'money solo', 'money pair'].join(' | '));
  for (const r of rows) {
    const rng = (f) => wild.map(f).join('-');
    L.push([r.leader, rng((w) => r.solo[w]), ...pairPct.map((p) => rng((w) => r.pair[w][p])), r.moneySolo, r.moneyPair].join(' | '));
  }
  return L.join('\n');
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const a = process.argv.slice(2), opt = (k) => { const i = a.indexOf(k); return i >= 0 ? a[i + 1] : null; };
  const romPath = opt('--rom') || process.env.COOP_ROM || defaultRom();
  const wild = (opt('--wild') || '0,10,25').split(',').map(Number), pairPct = (opt('--pair') || '100,125,150,175,200').split(',').map(Number);
  const ctx = romContext(romPath);
  const rows = model(ctx, { wild, pairPct });
  if (a.includes('--json')) console.log(JSON.stringify(rows, null, 1));
  else console.log(fmt(rows, wild, pairPct, ctx.game));
}
