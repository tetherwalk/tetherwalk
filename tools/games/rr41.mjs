// SPDX-License-Identifier: GPL-3.0-or-later

// Pokemon Radical Red 4.1 (Radical Red v4.1.ups over FireRed English rev 0): a CLOSED CFRU build. `rr41` stays playable = false.
import fr0 from './fr0.mjs';
import bpre from './bpre.mjs';
import { LEGEND_CFRU } from './legend-dex.mjs';

const ROM = 0x08000000;

// ---------------------------------------------------------------- the 32 MiB layout
// The stub, its one-time table and the art live in the 1.6 MB 0xFF run
// 0x08B71D04..0x08D004D7 that the game never reads (stub 0x08C21000, table 0x08C28000, art up to 0x08C4E000: 180 KiB in all; the stub
// space is 0x7000 bytes and ends where the table starts); a private generator
// re-reads the whole span on every run. The second veneer area (the stub is out of bl range of CFRU's code at 0x0871C950..0x093F2204)
// is at 0x09380000, inside the 453 KB run 0x09351620..0x093C0000. The image ends in an all-0xFF tail from 0x09FC6548; the tail page
// 0x09FE2000 is off limits (FireRed's AGBPrintInit reads 0x09FE20F8 at boot), so `tail` starts above it, and the tweak backups take the
// image's last 64 KiB (lib/rom.lua TOP: 0x09FF0000).
export const layout = { stubBase: 0x08C21000, stubMax: 0x7000, tableBase: 0x08C28000, tableMax: 0x2000, artEnd: 0x08C4E000, tail: 0x09FE3000 };
const allFF = (T, from, to) => { for (let p = from - ROM; p < to - ROM; p++) if (T[p] !== 0xFF) return p + ROM; return 0; };
// the Pokedex arrays inside SaveBlock1 (static there). DexScreen_GetSetPokedexFlag loads them as absolute EWRAM words; the
// layout check below reads those words from the image (the constants cannot use a reference decoder: FireRed adds immediates to the pointer)
const SB1_STATIC = 0x0202552C, DEX_SEEN_AT = 0x310, DEX_OWNED_AT = 0x3B4;
const dexArray = (at, what) => ({ fixed: at, why: `${what}: SaveBlock1 (static ${SB1_STATIC.toString(16)}) + 0x${at.toString(16)}, the absolute word DexScreen_GetSetPokedexFlag loads in this image (checked by layoutCheck)` });
// The eight gym leaders' trainer ids: FireRed's rows for Brock .. Blaine (Sabrina 420 before Blaine 419), and Clair, who has the
// eighth Gym in Radical Red. Her row is class 8 and her badge script fights it with a type-3 trainerbattle; row 350 is still
// Giovanni's class-84 row, which no script fights. LEADER_8_MATE is her own one-Pokemon row, fought by a later event.
const CLAIR = 74, CLAIR_EVENT = 38;
const LEADER_IDS = [414, 415, 416, 417, 418, 420, 419, CLAIR];
const LEADER_ROWS = { [CLAIR]: { cls: 8, battle: 3 } }; // the class and trainerbattle type of a leader that is not the usual 84 and 1
// Rows that are never paired and that the scripts cannot tell (pairs.readScripts finds the others). A pair battle marks both rows,
// and the hack's classes for special people are not the ones pairs.boss names
const SOLO = [
  48, // Misty's second team, after the badge: a type-1 battle like any trainer's, beside an ordinary one of her gym
];
const GTRAINERS = 0x0823EAC8, TRAINER_ROW = 40;
const leaderId = (i) => {
  const { cls = 84, battle = 1 } = LEADER_ROWS[LEADER_IDS[i]] ?? {};
  return { fixed: LEADER_IDS[i], why: `trainer id ${LEADER_IDS[i]}: a class-${cls} row of gTrainers fought by a type-${battle} trainerbattle in the image (layoutCheck)` };
};
export function layoutCheck(T) {
  const errors = [];
  const imgEnd = ROM + T.length, top = imgEnd - 0x10000;
  let bad = allFF(T, layout.tableBase + layout.tableMax, layout.artEnd);
  if (bad) errors.push(`byte 0x${bad.toString(16)} of the art span is not 0xFF`);
  bad = allFF(T, layout.tail, imgEnd);
  if (bad) errors.push(`byte 0x${bad.toString(16)} of the tail is not 0xFF`);
  if (layout.tail < 0x09FE3000 || top < layout.tail) errors.push('the tail must start above the AGBPrintInit page and below the top 64 KiB block');
  if (T.length !== 0x2000000) errors.push(`the image is 0x${T.length.toString(16)} bytes, not 32 MiB`);
  const end = layout.tableBase + layout.tableMax;
  if (layout.stubBase + layout.stubMax > layout.tableBase) errors.push('the stub space overlaps the table');
  if (end >= 0x09FE0000) errors.push('the stub space reaches the tail page AGBPrintInit reads');
  else if (end - ROM > T.length) errors.push('the stub space runs past the end of the image');
  else for (let p = layout.stubBase - ROM; p < end - ROM; p++) if (T[p] !== 0xFF) {
    errors.push(`byte 0x${(p + ROM).toString(16)} of the stub space is 0x${T[p].toString(16)}, not 0xFF`); break;
  }
  // the gym leaders: each id is a row with a name, a party and the class LEADER_ROWS names (84, TRAINER_CLASS_LEADER, for all but
  // Clair), and a trainerbattle of its type names it
  for (const id of LEADER_IDS) {
    const { cls = 84, battle = 1 } = LEADER_ROWS[id] ?? {};
    const row = GTRAINERS - ROM + id * TRAINER_ROW;
    if (T[row + 1] !== cls || T[row + 4] === 0xFF || T[row + 32] < 1) errors.push(`gTrainers row ${id} is not a gym leader row (class ${T[row + 1]})`);
    let hit = false;
    for (let o = 0; o + 4 <= T.length && !hit; o++) if (T[o] === 0x5C && T[o + 1] === battle && T[o + 2] === (id & 255) && T[o + 3] === id >> 8) hit = true;
    if (!hit) errors.push(`no type-${battle} trainerbattle names the gym leader ${id}`);
  }
  // the prize table: 4-byte { class, rate } rows ended by class 0xFF within 105 rows, the first row the gym leaders' (class 84)
  {
    let k = 0;
    while (k < 105 && T[0x0824F220 - ROM + k * 4] !== 0xFF) k++;
    if (k >= 105 || T[0x0824F220 - ROM] !== 84) errors.push('gTrainerMoneyTable does not read as { class, rate, u16 } rows ended by 0xFF with the gym leaders first');
  }
  // the one-hit KO clause: Radical Red has no one-hit KO move. CFRU's move table (0x091521D0, 12-byte rows as
  // FireRed's: Pound row 1 and Tackle row 33 are { 0, 40, 0, 100, 35 }) has no row with EFFECT_OHKO (38) in its first 0x300 rows (Horn
  // Drill, Guillotine and Sheer Cold are 1-power hits, Fissure a 100-power move), and RunBattleScriptCommands (0x08015C74) indexes
  // CFRU's own copy of gBattleScriptingCommandsTable (its pool word at +0x24), whose tryKO entry (0x93) is CFRU code, so FireRed's
  // Cmd_tryKO (the clause's two sites) never runs: tweaksLight.off refuses clause_ohko
  {
    const mv = 0x091521D0 - ROM, row = (m) => [...T.slice(mv + m * 12, mv + m * 12 + 5)].join(",");
    if (row(1) !== "0,40,0,100,35" || row(33) !== "0,40,0,100,35") errors.push("CFRU's move table is not at 0x091521D0 (Pound and Tackle rows)");
    else for (let m = 0; m < 0x300; m++) if (T[mv + m * 12] === 38) { errors.push(`move ${m} has EFFECT_OHKO: clause_ohko's refusal is wrong`); break; }
    const tbl = T.readUInt32LE(0x08015C98 - ROM), ko = tbl >= ROM && tbl - ROM + 0x94 * 4 <= T.length ? T.readUInt32LE(tbl - ROM + 0x93 * 4) : 0;
    // the same table's getexp entry (0x23) is CFRU code too, so FireRed's Cmd_getexp (exp_share "none" writes there) never runs
    const ge = tbl >= ROM && tbl - ROM + 0x24 * 4 <= T.length ? T.readUInt32LE(tbl - ROM + 0x23 * 4) : 0;
    if (tbl === 0x0825011C || ge < 0x09000000) errors.push(`the battle script commands' table (0x${tbl.toString(16)}) runs getexp at 0x${ge.toString(16)}: FireRed's Cmd_getexp is live, exp_share's refusal is wrong`);
    if (tbl === 0x0825011C || ko < 0x09000000) errors.push(`the battle script commands' table (0x${tbl.toString(16)}) runs tryKO at 0x${ko.toString(16)}: FireRed's Cmd_tryKO is live, clause_ohko's refusal is wrong`);
  }
  // the Fighting Dojo's picks (gifts.ownChoice and the dojo pick group): each ball script's givemon species
  for (const [at, sp] of [[0x09054F3B, 1235], [0x09054EDD, 1240]]) {
    if (T[at - ROM] !== 0x79 || T.readUInt16LE(at + 1 - ROM) !== sp) errors.push(`the dojo ball script's givemon at 0x${at.toString(16)} is not species ${sp}: gifts.ownChoice is wrong`);
  }
  // the Final Duel's town (extraConsts HOME_GROUP/HOME_MAP): gMapGroups (0x083526A8, FireRed's place) group 3, map 0 is Pallet Town
  {
    const g3 = T.readUInt32LE(0x083526A8 + 3 * 4 - ROM), hdr = g3 >= ROM && g3 - ROM < T.length ? T.readUInt32LE(g3 - ROM) : 0;
    if (!(hdr >= ROM && hdr - ROM + 0x15 <= T.length) || T[hdr - ROM + 0x14] !== 0x58) errors.push("gMapGroups group 3's first map is not Pallet Town (MAPSEC 0x58): HOME_GROUP/HOME_MAP are wrong");
  }
  // the Pokedex arrays: DexScreen_GetSetPokedexFlag (0x08104AB0, 0x10C bytes) loads exactly these two absolute words
  const lits = new Set();
  for (let o = 0; o < 0x10C; o += 2) {
    const h = T.readUInt16LE(0x08104AB0 - ROM + o);
    if ((h & 0xF800) === 0x4800) lits.add(T.readUInt32LE((((0x08104AB0 + o + 4) & ~3) + (h & 255) * 4) - ROM));
  }
  for (const w of [SB1_STATIC + DEX_SEEN_AT, SB1_STATIC + DEX_OWNED_AT]) if (!lits.has(w)) errors.push(`DexScreen_GetSetPokedexFlag does not load 0x${w.toString(16)}`);
  return errors;
}

// ---------------------------------------------------------------- why a name stays unresolved
// Each unresolved name is filed under the module that would look it up: 'stub' (the stub and its hooks), 'tables' (the data tables
// still to be located) or 'none' (not needed on this hack). The label is a grouping key of the generator's report only; the generated
// files print the reason alone. The names the reference build itself lacks keep the FireRed port's grouping (bpre's own "absent in
// FireRed" list, the same stub patches/games/frlg.c serves).
const byModule = {
  // the tables the pair rules, the guide and the settings that are left off still read; a setting that needs
  // one is refused in data/rr41/tweaks.lua off (with data/roms.lua lacks) until the table is located
  tables: [
    'gBattleMoves', 'gLevelUpLearnsets', 'gTMHMLearnsets', 'sTutorLearnsets',
    ],
  // Radical Red has no items_mask literal to change (CFRU's gate has no link mask): the stub's items_gate bl hook gives the "items in wild
  // battles only" rule instead (tools/games/rr41.mjs cfruItemsGateBl); the rest is absent from FireRed itself
  // (pokefirered.sym): not needed, the client runs without them as on FireRed (bpre's own absent-in-FireRed rows)
  // plus the art tables (lib/art.lua's read-only fallback): Radical Red's player art comes from its own data, so nothing reads them
  none: ['gTrainerFrontPicTable', 'gTrainerFrontPicPaletteTable', 'sKantoTrainerCardBadges_Gfx', 'sKantoTrainerCardBadges_Pal',
    'literal items_mask', 'CB2_ChooseStarter', 'CB2_StarterChoose', 'Task_HandleConfirmStarterInput', 'Task_HandleStarterChooseInput', 'sStarterMon',
    'CB2_StartWallClock', 'CB2_ViewWallClock', 'CB2_WallClock', 'gRegionMapEntries'],
};
export const stubGuards = {};
const settled = {
  gEvolutionTable: ['tables', "Radical Red keeps its own evolution table (0x097CD9B0; kept-match finds no FireRed copy): the added trade evolutions and the evolution randomizer wait for it"],
  ItemUseOutOfBattle_CannotUse: ['tables', "withheld: the trade evolutions by stone wait for gEvolutionTable (lib/tweaks.lua turns them on when both callbacks are known)"],
  // trade items as stones (trade_evo): the value is not offered on this hack (lib/tweaks.lua, roms.lua lacks)
  'hook evo_item': ['none', 'not needed on this hack: it does not offer trade_evo'],
  'hook evo_item_cb': ['none', 'not needed on this hack: it does not offer trade_evo'],
  // The Pokemon Center heal replay for the partner exists on the FireRed/LeafGreen ports only; a CFRU hack keeps GAME_SERVICES 0.
  // The reference build resolves both (FireRed's own), so they are withheld: written false, as the committed data always had them.
  FldEff_PokecenterHeal: ['none', 'not applicable: the mod replays the Pokemon Center heal effect for the partner on the FireRed/LeafGreen ports only; this CFRU hack keeps GAME_SERVICES 0'],
  Task_PokecenterHeal: ['none', 'not applicable: the mod replays the Pokemon Center heal effect for the partner on the FireRed/LeafGreen ports only; this CFRU hack keeps GAME_SERVICES 0'],
  FieldEffectStart: ['none', 'not applicable: the mod replays the Pokemon Center heal effect for the partner on the FireRed/LeafGreen ports only; this CFRU hack keeps GAME_SERVICES 0'],
  sSpritePaletteTags: ['none', 'not applicable: the mod replays the Pokemon Center heal effect for the partner on the FireRed/LeafGreen ports only; this CFRU hack keeps GAME_SERVICES 0'],
  // the config carries this line (a hand edit of names.lua would differ from every regeneration)
  gDecorations: ['none', 'not on this game, guide decoration shops are Emerald-only'],
  // found in the image, kept off: the feed omits the names until the hack's own tables are read
  gNatureNamePointers: ['none', 'not resolved for this hack, the feed omits the nature name until it is'],
  gTypeNames: ['none', 'not resolved for this hack, the feed omits type names until it is'],
};
// found in the image but written false (a private generator resolve): see each one's reason in `settled`
export const withheld = ['ItemUseOutOfBattle_CannotUse', 'FldEff_PokecenterHeal', 'Task_PokecenterHeal', 'FieldEffectStart', 'sSpritePaletteTags', 'gNatureNamePointers', 'gTypeNames'];
const phaseByName = new Map([...Object.entries(byModule).flatMap(([p, ns]) => ns.map((n) => [n, p])),
  ...Object.entries(settled).map(([n, [p]]) => [n, p])]);
// The tweak sites (Name+0xOFF, lib/tweaks.lua): FireRed's code is kept by CFRU almost everywhere, so a site is FireRed's address when the
// halfword read in this image is FireRed's (a private generator refuses one that is not); the rest are 'none' with the reason and
// their rules are in tweaks.off. An unlisted FireRed site cannot slip in: the generator refuses a name this table does not list.
const tweakSites = {
  'ChooseWildMonIndex_Fishing+0x32': { at: 0x0808288E, orig: 0x2945 },
  'ChooseWildMonIndex_Fishing+0x3a': { at: 0x08082896, orig: 0x293B },
  'ChooseWildMonIndex_Fishing+0x42': { at: 0x0808289E, orig: 0x383C },
  'ChooseWildMonIndex_Fishing+0x48': { at: 0x080828A4, orig: 0x2813 },
  'ChooseWildMonIndex_Fishing+0x50': { at: 0x080828AC, orig: 0x3850 },
  'ChooseWildMonIndex_Fishing+0x56': { at: 0x080828B2, orig: 0x2813 },
  'ChooseWildMonIndex_Fishing+0x5e': { at: 0x080828BA, orig: 0x2927 },
  'ChooseWildMonIndex_Fishing+0x66': { at: 0x080828C2, orig: 0x3828 },
  'ChooseWildMonIndex_Fishing+0x6c': { at: 0x080828C8, orig: 0x2827 },
  'ChooseWildMonIndex_Fishing+0x74': { at: 0x080828D0, orig: 0x3850 },
  'ChooseWildMonIndex_Fishing+0x7a': { at: 0x080828D6, orig: 0x280E },
  'ChooseWildMonIndex_Fishing+0x82': { at: 0x080828DE, orig: 0x385F },
  'ChooseWildMonIndex_Fishing+0x88': { at: 0x080828E4, orig: 0x2803 },
  'ChooseWildMonIndex_Fishing+0x8e': { at: 0x080828EA, orig: 0x2963 },
  'ChooseWildMonIndex_Fishing+0x90': { at: 0x080828EC, orig: 0xD100 },
  'ChooseWildMonIndex_Land+0x14': { at: 0x08082760, orig: 0x2913 },
  'ChooseWildMonIndex_Land+0x16': { at: 0x08082762, orig: 0xD801 },
  'ChooseWildMonIndex_Land+0xa': { at: 0x08082756, orig: 0x2164 },
  'ChooseWildMonIndex_WaterRock+0x14': { at: 0x0808281C, orig: 0x1C0A },
  'ChooseWildMonIndex_WaterRock+0x16': { at: 0x0808281E, orig: 0x293B },
  'ChooseWildMonIndex_WaterRock+0xa': { at: 0x08082812, orig: 0x2164 },
  'Cmd_getexp+0x154': { phase: 'none', why: "CFRU runs its own getexp (its battle script commands' table, entry 0x23, checked by layoutCheck), so FireRed's Cmd_getexp (the three Exp. Share compares) is never run" },
  'Cmd_getexp+0x25a': { phase: 'none', why: "CFRU runs its own getexp (its battle script commands' table, entry 0x23, checked by layoutCheck), so FireRed's Cmd_getexp (the three Exp. Share compares) is never run" },
  'Cmd_getexp+0x33e': { phase: 'none', why: "CFRU runs its own getexp (its battle script commands' table, entry 0x23, checked by layoutCheck), so FireRed's Cmd_getexp (the three Exp. Share compares) is never run" },
  'Cmd_tryKO+0x198': { phase: 'none', why: "CFRU runs its own tryKO (its battle script commands' table, entry 0x93, checked by layoutCheck), so FireRed's Cmd_tryKO is never run" },
  'Cmd_tryKO+0x210': { phase: 'none', why: "CFRU runs its own tryKO (its battle script commands' table, entry 0x93, checked by layoutCheck), so FireRed's Cmd_tryKO is never run" },
  'Cmd_trygivecaughtmonnick+0xda': { at: 0x0802DE0A, orig: 0xD114 },
  'Cmd_trygivecaughtmonnick+0xfa': { at: 0x0802DE2A, orig: 0xD100 },
  'EncounterOddsCheck+0x10': { at: 0x08082BB0, orig: 0x21C8 },
  'EncounterOddsCheck+0x12': { at: 0x08082BB2, orig: 0x00C9 },
  'EnterSafariMode+0x12': { phase: 'none', why: "Radical Red replaces EnterSafariMode with a thunk to CFRU's own code, so FireRed's site is not run" },
  'EnterSafariMode+0x1a': { phase: 'none', why: "Radical Red replaces EnterSafariMode with a thunk to CFRU's own code, so FireRed's site is not run" },
  'GetEggCyclesToSubtract+0x38': { phase: 'none', why: "FireRed itself has no such site (its code differs from Emerald's here)" },
  'GetEggCyclesToSubtract+0x4a': { phase: 'none', why: "FireRed itself has no such site (its code differs from Emerald's here)" },
  'IsHMMove2+0x1e': { phase: 'none', why: "Radical Red replaces IsHMMove2 with a thunk to CFRU's own code, so FireRed's site is not run" },
  'IsMoveHm+0x18': { phase: 'none', why: "Radical Red replaces IsMoveHm with a thunk to CFRU's own code, so FireRed's site is not run" },
  'IsRunningDisallowed+0x10': { at: 0x080BD498, orig: 0xD006 },
  'MonGainEVs+0x42': { at: 0x080438D2, orig: 0x2201 },
  'MonGainEVs+0x48': { at: 0x080438D8, orig: 0x2202 },
  'Overworld_IsBikingAllowed+0xc': { at: 0x08055CA4, orig: 0xD004 },
  'PlayerNotOnBikeMoving+0x76': { phase: 'none', why: "Radical Red replaces PlayerNotOnBikeMoving with a thunk to CFRU's own code, so FireRed's site is not run" },
  'PokemonUseItemEffects+0x454': { phase: 'none', why: "the halfword at FireRed's site is 0x28FA here, not 0x2864: CFRU rewrote this code" },
  'PokemonUseItemEffects+0x456': { phase: 'none', why: "the Rare Candy cap needs both of its sites and +0x454 was rewritten by CFRU" },
  'SafariZoneTakeStep+0x12': { phase: 'none', why: "safari_steps has no partner site here: EnterSafariMode is CFRU's own (a thunk), so the Safari rules are off" },
  'Task_LearnedMove+0x32': { phase: 'none', why: "the halfword at FireRed's site is 0x0904 here, not 0xD803: CFRU rewrote this code" },
  'TryProduceOrHatchEgg+0x5e': { at: 0x08046322, orig: 0x2164 },
};

export const phaseOf = (name, where) => phaseByName.get(name) ?? (/\+0x/.test(name) ? tweakSites[name]?.phase : 'stub');
export const settledWhy = (name) => settled[name]?.[1];

// ---------------------------------------------------------------- constants
// A constant not listed keeps FireRed's value (lua/data/bpre/): the base game's own enums and ids, which CFRU keeps. What is listed is a
// layout the hack could move; each is witnessed in the image or unresolved with its phase. Spec kinds are a private generator's.
// Radical Red's bag is CFRU's moved gBagPockets: the EWRAM arrays hold 450/75/50/128/75 slots, the ROM table of them is at 0x09147E08 (found by its first row, 0x0203BB20 and 450).
const BAG_TABLE = { at: 0x09147E08, n: 5, stride: 8, slot: 4 };
const bagRow = (index) => ({ romTable: { ...BAG_TABLE }, index });
const NO_AT = ['none', 'not applicable: the bag is out of SaveBlock1: five separate EWRAM arrays reached through gBagPockets (pointer + u16 capacity), not offsets into a block'];
export const consts = {
  // SaveBlock1 keeps money, flags, vars and game stats where FireRed has them (CFRU's include/global.h, reference only; the same witnesses
  // the same witnesses as the other CFRU build; the functions are FireRed's bytes here too)
  SB1_FLAGS: { enc: 'InitEventData' },
  SB1_VARS: { enc: 'InitEventData' },
  SB1_MONEY: { enc: 'ScrCmd_checkmoney' },
  SB1_GAME_STATS: { enc: 'GetGameStat' },
  SB1_DAYCARE: { enc: 'GetDaycareState' },
  SB1_DAYCARE_5: { pool: 'PutMonInRoute5Daycare', ref: 0x3C98, value: (w) => w },
  SB2_KEY: { enc: 'GetGameStat' },
  // the national dex switch (EnableNationalPokedex)
  NAT_FLAG: { enc: 'EnableNationalPokedex' }, NAT_VAR: { pool: 'EnableNationalPokedex', ref: 16462, value: (w) => w },
  NAT_MAGIC: { enc: 'EnableNationalPokedex' }, NAT_VALUE: { pool: 'EnableNationalPokedex', ref: 25176, value: (w) => w },
  // the bag: five pockets of u16 capacity in a ROM table, each an EWRAM array
  BAG_ITEMS_N: bagRow(0), BAG_KEY_N: bagRow(1), BAG_BALLS_N: bagRow(2), BAG_TMS_N: bagRow(3), BAG_BERRIES_N: bagRow(4),
  BAG_ITEMS_AT: { unresolved: NO_AT }, BAG_KEY_AT: { unresolved: NO_AT }, BAG_BALLS_AT: { unresolved: NO_AT },
  BAG_TMS_AT: { unresolved: NO_AT }, BAG_BERRIES_AT: { unresolved: NO_AT },
  SB1_BAG: { unresolved: NO_AT },
  // the mailbox and the free span stay at FireRed's address (EWRAM 0x0203F780..0x0203FF08, 0x788 bytes; measured: 
  // 0 game writes and 0 reads in four 400,000-frame runs, 0 game hits in a pair battle): not listed here, so the base game's value stands.
  // The solo home moves into SaveBlock2's filler: +0xB20..+0xF20, where SB2_KEY (0xF20) begins
  SB1_UNUSED: { fixed: 0xB20, why: 'SaveBlock2 +0xB20..+0xF20, only MoveSaveBlocks_ResetHeap copying the block onto itself and the save checksum writes there; the home marker ended 0 bytes off after 216,000 frames; ends where SB2_KEY (0xF20) begins' },
  SB1_UNUSED_BYTES: { fixed: 0x400, why: 'the 1,024-byte marker survived; 0xB20 + 0x400 = SB2_KEY' },
  // the Pokedex arrays: CFRU replaced the two literal loads of gSaveBlock2Ptr in
  // DexScreen_GetSetPokedexFlag (the +0x5C seen and +0x28 owned arrays) by absolute EWRAM words, SaveBlock1's static address (0x0202552C)
  // + 0x310 for seen and + 0x3B4 for caught: two arrays of 164 bytes (1,312 species), as the other CFRU builds keep them; the
  // function reads both through the same pool words, the witness below takes them from the image. A second "seen" copy does not exist
  SB2_DEX_SEEN: dexArray(DEX_SEEN_AT, 'the seen array'), SB2_DEX_OWNED: dexArray(DEX_OWNED_AT, 'the caught array'),
  SB1_SEEN1: dexArray(DEX_SEEN_AT, 'the seen array (no second copy)'), SB1_SEEN2: dexArray(DEX_SEEN_AT, 'the seen array (no second copy)'),
  // EnableNationalPokedex is FireRed's, down to the strb into SaveBlock2 (+0x1B) and the pool words
  SB2_DEX_MAGIC: { read: { fn: 'EnableNationalPokedex', size: 0x40, what: 'the first strb offset (nationalMagic)',
    f: (v) => { const h = v.hw.find((q) => (q & 0xF800) === 0x7000); return h === undefined ? NaN : (h >> 6) & 31; } } },
  // Kanto is kept and the eight leaders are the same trainer ids as FireRed's: rows of Radical Red's own gTrainers, class 84
  // (checked in layoutCheck), each fought by a type-1 trainerbattle in the image. The ids are FireRed's order (Sabrina 420 is 6th, Blaine 419 7th)
  GYM_LEADER_1: leaderId(0), GYM_LEADER_2: leaderId(1), GYM_LEADER_3: leaderId(2), GYM_LEADER_4: leaderId(3),
  GYM_LEADER_5: leaderId(4), GYM_LEADER_6: leaderId(5), GYM_LEADER_7: leaderId(6), GYM_LEADER_8: leaderId(7),
  // saves written while the mod still took row 350 for the eighth leader hold her pair win as her mark plus this one (lib/achieve.lua)
  LEADER_8_OLD_MATE: { fixed: CLAIR_EVENT, why: `trainer id ${CLAIR_EVENT}: Clair's one-Pokemon row, which an older pairing fought beside trainer ${CLAIR}` },
  // the Final Duel's town: Pallet Town, FireRed's map 3.0, where both players start and the bench's town state stands. Radical
  // Red keeps gMapGroups in FireRed's place and replaces only groups 1 and 2 (its new maps); group 3's first header is still the one whose
  // region map section is MAPSEC_PALLET_TOWN (0x58), checked by layoutCheck
  HOME_GROUP: { fixed: 3, why: "Pallet Town (FireRed's map 3.0, kept by Radical Red: gMapGroups group 3's first header has MAPSEC_PALLET_TOWN, layoutCheck)" },
  HOME_MAP: { fixed: 0, why: 'as HOME_GROUP' },
  // Radical Red keeps FireRed's GetMapName and sMapNames' place (it rewrote the names, not the table's shape): the first named
  // section is the -(first << 16) literal the section is offset by, the count the cmp bound + 1 (the route guide's area name)
  MAP_NAMES_FIRST: { read: { fn: 'GetMapName', what: 'the first named region-map section (the literal -(first << 16) the section is offset by)',
    f: (v) => (v.pools[0] ? (-(v.pools[0].value | 0)) >> 16 : NaN) } },
  MAP_NAMES_N: { read: { fn: 'GetMapName', what: 'the named sections (the first cmp rX, #n - 1 before the bhi)',
    f: (v) => { const h = v.hw.find((q) => (q & 0xF800) === 0x2800); return h === undefined ? NaN : (h & 0xFF) + 1; } } },
};
// FireRed's OpponentHandleDrawTrainerPic is CFRU's entry hook (ldr r0, [pc]; bx r0; .word target); the target pushes and first calls
// LoadCorrectTrainerPicId, whose every `ldr rX, =IWRAM` + `ldrh rY, [rX, #imm]` pair reads the second opponent's trainer id
function cfruOppB(img) {
  const e = img.located('OpponentHandleDrawTrainerPic');
  if (e == null) return 'OpponentHandleDrawTrainerPic is not located';
  if (img.u16(e) !== 0x4800 || img.u16(e + 2) !== 0x4700) return `OpponentHandleDrawTrainerPic (0x${e.toString(16)}) is not CFRU's ldr/bx hook`;
  const t = img.u32(e + 4) & ~1;
  if ((img.u16(t) & 0xFF00) !== 0xB500) return `CFRU's OpponentHandleDrawTrainerPic (0x${t.toString(16)}) does not start with a push`;
  const fn = img.bl(t + 2);
  if (fn == null) return `CFRU's OpponentHandleDrawTrainerPic (0x${t.toString(16)}) does not call first`;
  const sites = [];
  let end = fn + 0x200;
  for (let a = fn; a < end; a += 2) {
    const h = img.u16(a);
    if ((h & 0xF800) !== 0x4800) continue;
    end = Math.min(end, ((a + 4) & ~3) + (h & 0xFF) * 4);
    const rd = (h >> 8) & 7, base = img.ldr(a);
    if (!(base >= 0x03000000 && base < 0x03008000)) continue;
    for (let j = 1; j <= 2; j++) {
      const n = img.u16(a + 2 * j);
      if ((n & 0xF800) === 0x8800 && ((n >> 3) & 7) === rd) { sites.push(base + ((n >> 6) & 31) * 2); break; }
    }
  }
  if (sites.length < 2 || new Set(sites).size !== 1) return `LoadCorrectTrainerPicId (0x${fn.toString(16)}) reads ${sites.length} IWRAM halfwords: ${sites.map((x) => x.toString(16))}`;
  return sites[0];
}
// CFRU's form changes reach the controllers as SetMonData REQUEST_FORM_CHANGE_BATTLE; CFRU hooks that case of the Player's, Opponent's
// and LinkOpponent's Set*MonData with `ldr r0, [pc]; bx r0; .word routine` (4-aligned), the routine being `bl HandleFormChange;
// ldr r0, =<the case's end>; bx r0`. The CFRU hook sites inside a reference function: [site, bl target]
function cfruFormSites(img, name) {
  const f = img.ref(name);
  if (!f) return `${name} is not in the reference build`;
  const out = [];
  for (let a = f.at; a < f.at + f.size; a += 4) {
    if (img.u16(a) !== 0x4800 || img.u16(a + 2) !== 0x4700) continue;
    const r = img.u32(a + 4) & ~1;
    if (!(r >= 0x08800000 && r < 0x0A000000)) continue;
    const fn = img.bl(r);
    if (fn == null || (img.u16(r + 4) & 0xFF00) !== 0x4800 || img.u16(r + 6) !== 0x4700) continue;
    const end = img.ldr(r + 4) & ~1;
    if (end > a && end < f.at + f.size) out.push([a, fn]);
  }
  return out;
}
function cfruFormChange(img) {
  const s = cfruFormSites(img, 'SetPlayerMonData');
  if (typeof s === 'string') return s;
  if (s.length !== 1) return `SetPlayerMonData holds ${s.length} CFRU form-change hooks, not one`;
  return s[0][1] | 1;
}
function cfruLinkPartnerSetMon(img) {
  const f = img.ref('SetLinkPartnerMonData');
  if (!f) return 'SetLinkPartnerMonData is not in the reference build';
  if (!img.same(f.at, 8)) return "SetLinkPartnerMonData's first 8 bytes are not the reference's (the stub's trampoline replays them)";
  const s = cfruFormSites(img, 'SetLinkPartnerMonData');
  if (typeof s === 'string' || s.length) return 'CFRU hooks the form-change case of SetLinkPartnerMonData: the stub\'s lp_set_mon is not needed';
  return f.at;
}
// ---------------------------------------------------------------- Radical Red's own facts
// Each is decoded from the image on every run: a value the base game and CFRU's public source do not hold.
// The difficulty modes are flags the new-game scripts (the span 0x0904F000..0x0904F900) set and clear; the
// witness wants the flag set and cleared there
const MODE_SPAN = [0x0904F000, 0x0904F900];
function scriptFlagHits(img, op, flag, from, to) {
  let n = 0;
  for (let a = from; a < to; a++) if ((img.u16(a) & 0xFF) === op && img.u16(a + 1) === flag) n++;
  return n;
}
const modeFlag = (flag) => (img) => {
  const s = scriptFlagHits(img, 0x29, flag, ...MODE_SPAN), c = scriptFlagHits(img, 0x2A, flag, ...MODE_SPAN);
  return s && c ? flag : `flag 0x${flag.toString(16)} is set ${s} and cleared ${c} times in the new-game scripts 0x0904F000..0x0904F900`;
};
// The bedroom's questions hide SAVE in the START menu with a flag (set first thing by the script at 0x0904EDD0), and the step on the
// bedroom's stairs shows it again (0x0904F71E: clearflag, a goto to the next command, then its own trigger var set to 1)
// The step is a trigger tile of the bedroom (map 4.1), on the warp to the ground floor: nobody leaves on foot without it
const NO_SAVE = { flag: 0x91D, var: 0x511B, ask: 0x0904EDD0, step: 0x0904F71E, group: 4, map: 1 };
const noSave = (what) => (img) => {
  const u8 = (a) => img.u16(a) & 0xFF;
  if (u8(NO_SAVE.ask + 5) !== 0x29 || img.u16(NO_SAVE.ask + 6) !== NO_SAVE.flag) return `the questions do not set flag 0x${NO_SAVE.flag.toString(16)}`;
  if (u8(NO_SAVE.step) !== 0x2A || img.u16(NO_SAVE.step + 1) !== NO_SAVE.flag) return `the stairs do not clear flag 0x${NO_SAVE.flag.toString(16)}`;
  if (u8(NO_SAVE.step + 8) !== 0x16 || img.u16(NO_SAVE.step + 9) !== NO_SAVE.var || img.u16(NO_SAVE.step + 11) !== 1) return `the stairs do not set var 0x${NO_SAVE.var.toString(16)} to 1`;
  // the bedroom's header (gMapGroups 0x083526A8), its events (+4), and among the triggers (count +2, list +0xC, 16 bytes each: x, y,
  // elevation, var, value, script) the step's, with a warp (count +1, list +8, 8 bytes each: x, y) on the same tile
  const ev = img.u32(img.u32(img.u32(0x083526A8 + NO_SAVE.group * 4) + NO_SAVE.map * 4) + 4), tiles = img.u32(ev + 0xC), warps = img.u32(ev + 8);
  const at = Array.from({ length: u8(ev + 2) }, (_, i) => tiles + i * 16).find((p) => img.u32(p + 12) === NO_SAVE.step && img.u16(p + 6) === NO_SAVE.var && img.u16(p + 8) === 0);
  if (!at) return `map ${NO_SAVE.group}.${NO_SAVE.map} has no trigger tile for the stairs' step`;
  if (!Array.from({ length: u8(ev + 1) }, (_, i) => warps + i * 8).some((p) => img.u32(p) === img.u32(at))) return "the step's tile is not the bedroom's stairs";
  return NO_SAVE[what];
};
// the Exp. Share is the key item's toggle (its script at 0x088015C8: checkflag 0x906 first, then setflag / clearflag)
const expShareFlag = (img) => {
  const at = 0x088015C8, flag = 0x906;
  if (scriptFlagHits(img, 0x2B, flag, at, at + 1) !== 1) return `the Exp. Share script at 0x${at.toString(16)} does not start with checkflag 0x906`;
  if (!scriptFlagHits(img, 0x2A, flag, at, at + 0x40)) return 'the Exp. Share script clears no flag 0x906';
  return flag;
};
// Radical Red's CreateNPCTrainerParty (party, trainerId, firstTrainer, side): FireRed's is edited inside and dead (CB2_InitBattleInternal
// goes to CFRU's BuildTrainerPartySetup). BuildTrainerPartySetup ends with the DOUBLE-clearing mask 0xFF9FFFFE (the pool word
// 0x0907C790); the function is the bl target that code calls four times in the 0x500 bytes before that word. It sits at 0x0907B625
const NPC_PARTY = 0x0907B625;
const cfruNpcParty = (img) => {
  let lit = 0;
  for (let a = 0x0907C000; a < 0x0907D000; a += 4) if (img.u32(a) === 0xFF9FFFFE) { if (lit) return 'the mask 0xFF9FFFFE is not unique in BuildTrainerPartySetup'; lit = a; }
  if (!lit) return 'BuildTrainerPartySetup\'s mask 0xFF9FFFFE is not found';
  let n = 0;
  for (let a = lit - 0x500; a < lit; a += 2) if (img.bl(a) === (NPC_PARTY & ~1)) n++;
  if (n < 3) return `BuildTrainerPartySetup calls 0x${NPC_PARTY.toString(16)} ${n} times (needs 3 or more)`;
  if ((img.u16(NPC_PARTY & ~1) & 0xFF00) !== 0xB500) return `0x${NPC_PARTY.toString(16)} does not start with a push of lr`;
  return NPC_PARTY;
};
// (witnesses of the same shape on other CFRU builds): CFRU's StandardWildEncounter replaced FireRed's at its entry (ldr rX,=target;
// bx rX) and calls its own TryGenerateWildMon for the land and the water tables: `movs r2, #3; movs r1, rN; bl <it>` (Radical Red passes
// the area in a register where other builds have #0 / #1), both sites the same callee. The stub's wild_gen_land replays that function's first
// 8 bytes: push {r4-r7, lr}; movs r6, #15; movs r4, #0; sub sp, #36 (other builds hold the 15 in r7; patches/games/frlg.c FR_WILD_GEN_HEAD)
const RR_WILD_HEAD = 'f0b50f26' + '002489b0';
function cfruWildGen(img) {
  const f = img.ref('StandardWildEncounter');
  if (!f) return 'StandardWildEncounter is not in the reference build';
  const h = img.u16(f.at);
  if ((h & 0xF800) !== 0x4800 || img.u16(f.at + 2) !== (0x4700 | (((h >> 8) & 7) << 3))) return `StandardWildEncounter (0x${f.at.toString(16)}) is not CFRU's ldr/bx hook`;
  const t = img.ldr(f.at) & ~1;
  if (!(t >= 0x08800000 && t < 0x0A000000)) return `CFRU's StandardWildEncounter target 0x${t.toString(16)} is not in the hack's code`;
  const hit = [];
  for (let a = t; a < t + 0x400; a += 2) {
    const to = img.bl(a);
    if (to == null || img.u16(a - 4) !== 0x2203 || (img.u16(a - 2) & 0xFFC7) !== 0x0001) continue; // movs r2, #3; movs r1, rN
    hit.push(to);
  }
  if (hit.length !== 2 || new Set(hit).size !== 1) return `CFRU's StandardWildEncounter (0x${t.toString(16)}) has ${hit.length} land/water TryGenerateWildMon call sites, or they differ`;
  const fn = hit[0];
  let head = '';
  for (let i = 0; i < 8; i += 2) head += img.u16(fn + i).toString(16).padStart(4, '0').replace(/^(..)(..)$/, '$2$1');
  if (head !== RR_WILD_HEAD) return `CFRU's TryGenerateWildMon (0x${fn.toString(16)}) starts ${head}, not ${RR_WILD_HEAD} (the stub replays those 8 bytes)`;
  return fn;
}
// CFRU's party range loader (battler, *first, *last) -> the battler's party, which every CFRU count of "who can come in"
// reads (its HasNoMonsToSwitch, its jumpifcantswitch's and forcerandomswitch's checks): in a link multi a player's battler gets its own
// half only. Witness: the first bl of CFRU's HasNoMonsToSwitch (FireRed's entry veneer's target). The stub's party_range widens a
// player's battler to the six in a pair battle and replays the first 8 bytes: push {r0-r2, r4-r7, lr}; ldr r6, [pc, #172]; movs r5, r0;
// movs r4, r1 (CFRU_PARTY_RANGE_R6: the word that ldr loads, read here)
const RR_RANGE_HEAD = 'f7b52b4e05000c00';
function cfruPartyRange(img) {
  const f = img.ref('HasNoMonsToSwitch');
  if (!f) return 'HasNoMonsToSwitch is not in the reference build';
  const h = img.u16(f.at);
  if ((h & 0xF800) !== 0x4800 || img.u16(f.at + 2) !== (0x4700 | (((h >> 8) & 7) << 3))) return `HasNoMonsToSwitch (0x${f.at.toString(16)}) is not CFRU's ldr/bx hook`;
  const t = img.ldr(f.at) & ~1;
  let fn = null;
  for (let a = t; a < t + 0x40 && fn == null; a += 2) fn = img.bl(a);
  if (fn == null) return `CFRU's HasNoMonsToSwitch (0x${t.toString(16)}) makes no call in its first 0x40 bytes`;
  let head = '';
  for (let i = 0; i < 8; i += 2) head += img.u16(fn + i).toString(16).padStart(4, '0').replace(/^(..)(..)$/, '$2$1');
  if (head !== RR_RANGE_HEAD) return `CFRU's party range loader (0x${fn.toString(16)}) starts ${head}, not ${RR_RANGE_HEAD} (the stub replays those 8 bytes)`;
  return fn;
}
const cfruPartyRangeR6 = (img) => {
  const fn = cfruPartyRange(img);
  return typeof fn === 'number' ? img.u32(((fn + 6) & ~3) + 172) : fn; // ldr r6, [pc, #172] at fn + 2
};
// CFRU's command 0xB0 (trysetspikes, 0x090A2358 on Radical Red 4.1), the hazard setter. Its Toxic Debris branch (the scripting
// battler's ability 202, damaged, not the attacker) reads the toxic spikes of the side opposite the attacker's, which is the holder's own
// side, and at 2 layers executes `pop {pc}` without advancing gBattlescriptCurrInstr or taking its fail pointer: B_ACTION_EXEC_SCRIPT runs
// the same command every frame, forever. The stub's tryspikes_guard wraps it and, when the pointer did not move,
// takes the fail pointer. It replays the first 8 bytes: push {r3-r7, lr}; ldr r5, [pc, #588] (gBattlerAttacker); ldr r3, [pc, #588]
// (a function); ldrb r0, [r5] (CFRU_TRYSPIKES_R5 and _R3: the words those two ldr load, read here)
const RR_TRYSPIKES_HEAD = 'f8b5934d934b2878';
function cfruTrySpikes(img) {
  const fn = cfruCmd(img, 0xB0);
  if (typeof fn === 'string') return fn;
  const h = headOf(img, fn);
  if (h !== RR_TRYSPIKES_HEAD) return `CFRU's command 0xB0 (0x${fn.toString(16)}) starts ${h}, not ${RR_TRYSPIKES_HEAD} (the stub replays those 8 bytes)`;
  return fn;
}
const cfruTrySpikesWord = (off) => (img) => {
  const fn = cfruTrySpikes(img);
  return typeof fn === 'number' ? img.ldr(fn + off) : fn;
};
// CFRU's "has this side used its Mega Evolution (r1 = 0) or its Ultra Burst (r1 = 1)" (0x090A9764 on Radical Red 4.1), which the move
// request asks before it offers either. For a player's battler it reads that battler's mark alone when gBattleTypeFlags has CFRU's partner
// battle (`lsls r3, #9; bpl`: bit 22) and either battler's otherwise: it does not know the link multi battle, where the code that performs
// the Mega Evolution marks the one battler only. The stub's mega_used asks it with the partner battle's bit set, and replays its first 8
// bytes: push {r3-r7, lr}; ldr r6, [pc, #136] (CFRU_MEGA_USED_R6); movs r5, r0; movs r4, r1. Witness: the one function of the hack's
// code that starts so, loads GetBattlerSide, gNewBS and gBattleTypeFlags, and tests that bit
const RR_MEGA_USED_HEAD = 'f8b5224e05000c00';
function cfruMegaUsed(img) {
  const side = img.ref('GetBattlerSide'), flags = img.ref('gBattleTypeFlags'), bs = cfruNewBs(img);
  if (!side || !flags) return 'GetBattlerSide or gBattleTypeFlags is not in the reference build';
  if (typeof bs === 'string') return bs;
  const w0 = 0x4E22B5F8, w1 = 0x000C0005, hits = []; // the head, as words
  for (let a = 0x09000000; a < 0x09200000; a += 4) {
    if (img.u32(a) !== w0 || img.u32(a + 4) !== w1) continue;
    if (img.ldr(a + 2) === (side.at | 1) && img.ldr(a + 0x16) === bs && img.ldr(a + 0x1C) === flags.at && img.u16(a + 0x20) === 0x025B) hits.push(a);
  }
  return hits.length === 1 ? hits[0] : `${hits.length} functions start ${RR_MEGA_USED_HEAD} and test the partner battle's bit, not 1`;
}
const cfruMegaUsedR6 = (img) => { const fn = cfruMegaUsed(img); return typeof fn === 'number' ? img.ldr(fn + 2) : fn; };
// the bit that function's `lsls r3, #9` brings to the sign: CFRU's own flag of the battle beside a partner
const cfruPartnerFlag = (img) => { const fn = cfruMegaUsed(img); return typeof fn === 'number' ? 2 ** (31 - ((img.u16(fn + 0x20) >> 6) & 31)) : fn; };
// the capture runs CFRU's own commands. RunBattleScriptCommands (FireRed's, kept) loads CFRU's command table; its rows 0xEF
// (handleballthrow), 0xF0 (givecaughtmon) and 0xF1 (trysetcaughtmondexflags) are CFRU's functions, so the stub's wild_ball,
// catch_give and catch_dex (on FireRed's three) sit on them instead (cfru.stub.retarget) and replay their first 8 bytes:
//   handleballthrow: push {r4-r7, lr}; ldr r3, =gBattleControllerExecFlags; ldr r3, [r3]; sub sp, #44
//   givecaughtmon: push {r3-r7, lr}; bl <the caught mon: GetBankPartyData(gBattlerTarget)>; movs r4, r0
//   trysetcaughtmondexflags: push {r0-r2, r4-r7, lr}; bl <the same>; ldr r3, [pc, #N] (CFRU_DEX_FLAGS_R3: the word it loads)
// CFRU's handleballthrow ends a capture on its own BattleScript_SuccessBallThrow (CFRU_BALL_SUCCESS: the script literal of its body
// whose first 8 bytes are FireRed's)
const cfruCmd = (img, id) => {
  const r = img.ref('RunBattleScriptCommands');
  if (!r) return 'RunBattleScriptCommands is not in the reference build';
  if (img.u16(r.at + 0xA) >> 11 !== 9) return `RunBattleScriptCommands (0x${r.at.toString(16)}) has no ldr of the command table at +0xA`;
  const table = img.ldr(r.at + 0xA);
  if (!(table >= 0x08800000 && table < 0x0A000000)) return `the command table 0x${table.toString(16)} is not the hack's`;
  const fn = img.u32(table + id * 4);
  if (!(fn & 1) || fn < 0x08800000 || fn >= 0x0A000000) return `command 0x${id.toString(16)} (0x${fn.toString(16)}) is not a function of the hack's`;
  return fn & ~1;
};
const headOf = (img, fn, n = 8) => { let h = ''; for (let i = 0; i < n; i += 2) h += img.u16(fn + i).toString(16).padStart(4, '0').replace(/^(..)(..)$/, '$2$1'); return h; };
function cfruBallThrow(img) {
  const fn = cfruCmd(img, 0xEF);
  if (typeof fn === 'string') return fn;
  const ref = img.ref('Cmd_handleballthrow');
  if (!ref) return 'Cmd_handleballthrow is not in the reference build';
  const h = headOf(img, fn);
  if (h.slice(0, 4) !== 'f0b5' || (img.u16(fn + 2) & 0xFF00) !== 0x4B00 || h.slice(8) !== '1b688bb0') return `CFRU's handleballthrow (0x${fn.toString(16)}) starts ${h}, not push {r4-r7, lr}; ldr r3, [pc]; ldr r3, [r3]; sub sp, #44`;
  if (img.ldr(fn + 2) !== img.ldr(ref.at + 4)) return `CFRU's handleballthrow loads 0x${img.ldr(fn + 2).toString(16)}, not FireRed's gBattleControllerExecFlags`;
  return fn;
}
function cfruBallSuccess(img) {
  const fn = cfruBallThrow(img);
  if (typeof fn === 'string') return fn;
  const ref = img.ref('BattleScript_SuccessBallThrow');
  if (!ref) return 'BattleScript_SuccessBallThrow is not in the reference build';
  const want = headOf(img, ref.at, 8);
  const hits = new Set();
  for (let a = fn; a < fn + 0x800; a += 2) {
    if (img.u16(a) >> 11 !== 9) continue; // ldr rN, [pc, #imm]
    const v = img.ldr(a);
    if (v >= 0x08800000 && v < 0x0A000000 && headOf(img, v, 8) === want) hits.add(v); // a script: any byte address
  }
  return hits.size === 1 ? [...hits][0] : `CFRU's handleballthrow loads ${hits.size} hack scripts that start as BattleScript_SuccessBallThrow, not 1`;
}
const cfruCatchHead = (id, push, tail) => (img) => {
  const fn = cfruCmd(img, id);
  if (typeof fn === 'string') return fn;
  if (img.u16(fn) !== push || img.bl(fn + 2) == null || (img.u16(fn + 6) & tail[1]) !== tail[0]) return `CFRU's command 0x${id.toString(16)} (0x${fn.toString(16)}) starts ${headOf(img, fn)}, not the push, bl, ${tail[2]} the stub replays`;
  return fn;
};
const cfruGiveCaught = cfruCatchHead(0xF0, 0xB5F8, [0x0004, 0xFFFF, 'movs r4, r0']);
const cfruDexFlags = cfruCatchHead(0xF1, 0xB5F7, [0x4B00, 0xFF00, 'ldr r3, [pc]']);
function cfruCaughtMon(img) {
  const g = cfruGiveCaught(img), d = cfruDexFlags(img);
  if (typeof g === 'string') return g;
  if (typeof d === 'string') return d;
  if (img.bl(g + 2) !== img.bl(d + 2)) return `CFRU's givecaughtmon and trysetcaughtmondexflags call 0x${img.bl(g + 2).toString(16)} and 0x${img.bl(d + 2).toString(16)}, not one function`;
  return img.bl(g + 2);
}
// CFRU's packed PC: CopyMonToPC (SendMonToPC) jumps to CFRU's own, whose loop over the slots and the boxes (cmp r5, #slots;
// cmp r4, #boxes, after it stores the mon) calls accessors that all take their box out of one table of pointers, a word per box, and
// step by the size of a record. The table's run of EWRAM pointers one box apart must begin it and every box must have its pointer
function cfruPc(img) {
  const ref = img.ref('CopyMonToPC');
  if (!ref) return 'CopyMonToPC is not in the reference build';
  if (img.u16(ref.at) !== 0x4900 || img.u16(ref.at + 2) !== 0x4708) return `SendMonToPC (0x${ref.at.toString(16)}) is not CFRU's ldr/bx hook`;
  const fn = img.ldr(ref.at) & ~1, calls = [];
  let boxes = 0, slots = 0;
  for (let a = fn; a < fn + 0x80; a += 2) {
    const to = img.bl(a), h = img.u16(a);
    if (to != null) { calls.push(to); a += 2; } else if ((h & 0xFF00) === 0x2D00) slots ||= h & 0xFF; else if ((h & 0xFF00) === 0x2C00) boxes ||= h & 0xFF;
  }
  // the box size a table tells, 0 when it is no table: `boxes` different EWRAM pointers, the first two one box apart
  const step = (t) => {
    if (!(t >= 0x08000000 && t + boxes * 4 <= 0x0A000000) || t & 3) return 0;
    const at = [];
    for (let i = 0; i < boxes; i++) at.push(img.u32(t + i * 4));
    const n = at[1] - at[0];
    return n > 0 && new Set(at).size === boxes && at.every((p) => p >= 0x02000000 && p + n <= 0x02040000) ? n : 0;
  };
  const hit = new Map();
  for (const c of boxes > 1 && slots ? calls : []) {
    const seen = new Set();
    let n = 0;
    for (let a = c; a < c + 0x60; a += 2) {
      const h = img.u16(a);
      seen.add(h);
      const t = (h & 0xF800) === 0x4800 ? img.ldr(a) : 0, by = step(t);
      if (by) { hit.set(t, by); n = by; }
    }
    // the accessor's own bounds: cmp r0, #boxes - 1; cmp r1, #slots - 1
    if (n && !(seen.has(0x2800 | (boxes - 1)) && seen.has(0x2900 | (slots - 1)))) return `CFRU's box accessor 0x${c.toString(16)} is not bound by ${boxes} boxes of ${slots}`;
  }
  if (hit.size !== 1) return `CFRU's SendMonToPC (0x${fn.toString(16)}, ${boxes} boxes of ${slots}) reaches ${hit.size} box tables, not one`;
  const [[table, bytes]] = hit;
  const size = bytes / slots;
  if (!Number.isInteger(size)) return `a box of CFRU's PC takes ${bytes} bytes, not ${slots} records`;
  return { table, size, boxes, slots };
}
const cfruPcOf = (key) => (img) => { const p = cfruPc(img); return typeof p === 'string' ? p : p[key]; };
// CFRU's forcerandomswitch (row 0x8F; Roar, Whirlwind, Dragon Tail). In the link multi it counts monsCount = 3 and draws
// Random() % 3 + firstMonId from the party range, which the pair battle widens to 6: only the master's own three slots are ever drawn, so
// the draw spins forever when those cannot go in. Its first 8 bytes (push {r4-r7, lr}; ldr r3, =gBattlescriptCurrInstr;
// sub sp, #36; str r3, [sp, #12]) are replayed by the stub; the checks below pin the shape the stub's pool_force_switch relies on:
// the script pointer's word is FireRed's gBattlescriptCurrInstr, the first call is the bank getter, and one function below the command is
// called twice (the trainer branch's and the wild branch's), CFRU's TryDoForceSwitchOut
function cfruForceSwitch(img) {
  const fn = cfruCmd(img, 0x8F);
  if (typeof fn === 'string') return fn;
  const ref = img.ref('Cmd_jumpifcantswitch');
  if (!ref) return 'Cmd_jumpifcantswitch is not in the reference build';
  const h = headOf(img, fn);
  if (h.slice(0, 4) !== 'f0b5' || (img.u16(fn + 2) & 0xFF00) !== 0x4B00 || h.slice(8) !== '89b00393') return `CFRU's forcerandomswitch (0x${fn.toString(16)}) starts ${h}, not push {r4-r7, lr}; ldr r3, [pc]; sub sp, #36; str r3, [sp, #12]`;
  if (img.ldr(fn + 2) !== img.ldr(ref.at + 6)) return `CFRU's forcerandomswitch loads 0x${img.ldr(fn + 2).toString(16)}, not FireRed's gBattlescriptCurrInstr`;
  return fn;
}
function cfruTryForce(img) {
  const fn = cfruForceSwitch(img);
  if (typeof fn === 'string') return fn;
  const calls = new Map();
  for (let a = fn; a < fn + 0x200; a += 2) { const t = img.bl(a); if (t != null) calls.set(t, (calls.get(t) ?? 0) + 1); }
  const twice = [...calls].filter(([t, n]) => n === 2 && t < fn && t > fn - 0x1000);
  return twice.length === 1 ? twice[0][0] : `CFRU's forcerandomswitch calls ${twice.length} functions just below it twice, not 1`;
}
function cfruGetBank(img) {
  const fn = cfruForceSwitch(img);
  if (typeof fn === 'string') return fn;
  const t = img.bl(fn + 0xC);
  return t == null ? "CFRU's forcerandomswitch has no bl at +0xC (the bank getter)" : t;
}
// CFRU's own BattleAI_SetupAIData(defaultScoreMoves), which sets the AI flags in force (GetAIFlags: the table flags of
// gTrainerBattleOpponent_A, or of both opponents ORed in a TWO_OPPONENTS battle). CFRU replaced every caller of FireRed's (its
// OpponentHandleChooseMove and BattleAI_HandleItemUseBeforeAISetup are entry veneers), so the stub's ai_setup on FireRed's never ran
// and both opponents of a pair battle played with trainer A's flags. Witness: the one call after `movs r0, #15` in CFRU's
// OpponentHandleChooseMove, the same callee as in CFRU's BattleAI_HandleItemUseBeforeAISetup. The stub's ai_setup sits on it
// (cfru.stub.retarget) and replays its first 8 bytes: push {r0-r2, r4-r7, lr}; ldr r6, =gBattleResources; ldr r3, [r6]; ldr r3, [r3, #20]
function cfruAiSetup(img) {
  const calls = (name) => {
    const f = img.ref(name);
    if (!f) return `${name} is not in the reference build`;
    const h = img.u16(f.at);
    if ((h & 0xF800) !== 0x4800 || img.u16(f.at + 2) !== (0x4700 | (((h >> 8) & 7) << 3))) return `${name} (0x${f.at.toString(16)}) is not CFRU's ldr/bx hook`;
    const t = img.ldr(f.at) & ~1, hit = new Set();
    for (let a = t + 2; a < t + 0x200; a += 2) { const c = img.bl(a); if (c != null && img.u16(a - 2) === 0x200F) hit.add(c); }
    return hit.size === 1 ? [...hit][0] : `CFRU's ${name} (0x${t.toString(16)}) calls ${hit.size} functions right after movs r0, #15, not 1`;
  };
  const fn = calls('OpponentHandleChooseMove'), also = calls('BattleAI_HandleItemUseBeforeAISetup');
  if (typeof fn === 'string') return fn;
  if (also !== fn) return `CFRU's BattleAI_HandleItemUseBeforeAISetup sets up ${typeof also === 'string' ? `nothing (${also})` : `0x${also.toString(16)}`}, not 0x${fn.toString(16)}`;
  const ref = img.ref('BattleAI_SetupAIData');
  if (!ref) return 'BattleAI_SetupAIData is not in the reference build';
  if (img.u16(fn) !== 0xB5F7 || (img.u16(fn + 2) & 0xFF00) !== 0x4E00 || img.u16(fn + 4) !== 0x6833 || img.u16(fn + 6) !== 0x695B) return `CFRU's BattleAI_SetupAIData (0x${fn.toString(16)}) starts ${headOf(img, fn)}, not push {r0-r2, r4-r7, lr}; ldr r6, [pc]; ldr r3, [r6]; ldr r3, [r3, #20]`;
  if (img.ldr(fn + 2) !== img.ldr(ref.at + 2)) return `CFRU's BattleAI_SetupAIData loads 0x${img.ldr(fn + 2).toString(16)}, not FireRed's gBattleResources`;
  return fn;
}
// the opponent CHOOSEMOVE reply Extreme+'s hook (lib/aiplus_hook.lua) writes in place of CFRU's own. CFRU's
// OpponentHandleChooseMove (FireRed's entry is its ldr/bx hook) replies through its own EmitMoveChosen, which writes
// [CONTROLLER_TWORETURNVALUES 0x21, 10, move slot, target, mega, ultra burst, z-move, dynamax] and hands that many bytes to FireRed's
// PrepareBufferDataTransfer; CFRU's hook in HandleTurnActionSelectionState's B_ACTION_USE_MOVE case ORs bytes 4..7 into its side state,
// so a reply shorter than CFRU's leaves stale bytes there. CFRU_MOVE_REPLY: the `movs r2, #n` of the
// callee of the handler that stores 0x21 and 10 and loads PrepareBufferDataTransfer's address.
function cfruChooseMove(img) {
  const f = img.ref('OpponentHandleChooseMove');
  if (!f) return 'OpponentHandleChooseMove is not in the reference build';
  const h = img.u16(f.at);
  if ((h & 0xF800) !== 0x4800 || img.u16(f.at + 2) !== (0x4700 | (((h >> 8) & 7) << 3))) return `OpponentHandleChooseMove (0x${f.at.toString(16)}) is not CFRU's ldr/bx hook`;
  return img.ldr(f.at) & ~1;
}
function cfruMoveReply(img) {
  const t = cfruChooseMove(img);
  if (typeof t === 'string') return t;
  const prep = img.ref('PrepareBufferDataTransfer');
  if (!prep) return 'PrepareBufferDataTransfer is not in the reference build';
  const sizes = new Set();
  for (let a = t + 2; a < t + 0x300; a += 2) {
    const c = img.bl(a);
    if (c == null) continue;
    let n = null, cmd = false, chose = false, toPrep = false;
    for (let q = c & ~1; q < (c & ~1) + 0x40; q += 2) {
      const x = img.u16(q);
      if (x === 0x2121) cmd = true; // movs r1, #0x21
      if (x === 0x240A) chose = true; // movs r4, #10
      if ((x & 0xFF00) === 0x2200) n = x & 0xFF; // movs r2, #n
      if ((x & 0xF800) === 0x4800 && (img.ldr(q) >>> 0) === ((prep.at | 1) >>> 0)) toPrep = true;
      if ((x & 0xFF00) === 0xBD00) break; // pop {.., pc}
    }
    if (cmd && chose && toPrep && n != null) sizes.add(n);
  }
  if (sizes.size !== 1) return `CFRU's OpponentHandleChooseMove (0x${t.toString(16)}) calls ${sizes.size} move-reply writers, not 1`;
  const n = [...sizes][0];
  return n >= 4 && n <= 16 ? n : `CFRU's move reply is ${n} bytes`;
}
// CFRU_CMS_MEGA: the offset in the CHOOSEMOVE request (gBattleBufferA[battler]) of canMegaEvolve, which CFRU's handler tests before it
// asks its Mega decision: the prologue keeps &gBattleBufferA[active][4] (the ChooseMoveStruct) at [sp, #32], and the one
// `ldr r2, [sp, #32]; adds r2, #k; ldrb r2, [r2]` of the handler reads the flag (+4 + k)
function cfruMegaFlag(img) {
  const t = cfruChooseMove(img);
  if (typeof t === 'string') return t;
  const bufA = img.ref('gBattleBufferA');
  if (!bufA) return 'gBattleBufferA is not in the reference build';
  let pro = false, pool = false;
  for (let a = t; a < t + 0x20; a += 2) {
    const x = img.u16(a);
    if ((x & 0xF800) === 0x4800 && (img.ldr(a) >>> 0) === (bufA.at >>> 0)) pool = true;
    if (x === 0x3304 && img.u16(a + 2) === 0x189B && img.u16(a + 6) === 0x9308) pro = true; // adds r3, #4; adds r3, r2; ..; str r3, [sp, #32]
  }
  if (!pool || !pro) return `CFRU's OpponentHandleChooseMove (0x${t.toString(16)}) does not keep &gBattleBufferA[active][4] at [sp, #32]`;
  const sites = [];
  for (let a = t; a < t + 0x300; a += 2) {
    if (img.u16(a) === 0x9A08 && (img.u16(a + 2) & 0xFF00) === 0x3200 && img.u16(a + 4) === 0x7812) sites.push(img.u16(a + 2) & 0xFF);
  }
  return sites.length === 1 ? 4 + sites[0] : `CFRU's OpponentHandleChooseMove reads ${sites.length} bytes of its move info through [sp, #32], not 1`;
}
// CFRU queues each fainted battler's end-of-turn switch-in in a byte of its own battle struct (a bit per battler, behind the
// pointer gNewBS in its RAM) and drops a battler that has no replacement only in its BattleScript_FaintedMonEnd. A link multi's
// script (the pair battle) never reaches that one, so CFRU switched a battler with no replacement back in as an empty Pokémon (
// species 0, 1 HP, and the master waited for its action). The stub's pool_has_no_mons drops it from the queue in a pair battle.
// Witness: CFRU's HandleFaintedMonActions (FireRed's entry hook's target) loads the CFRU BattleScript_HandleFaintedMon whose
// `jumpifbyte CMP_NOT_EQUAL, gBattleOutcome, 0, <end>` lands on `callasm <fn>; end2`, and fn is
//   ldr r3, =gNewBS; ldr r2, [r3]; ldr r3, =gBattlerFainted; ldrb r3, [r3]; ldr r1, =gBitTable; lsls r3, #2; adds r3, r1; ldr r1, [r3];
//   movs r3, r2; adds r3, #<queue>; ldrb r2, [r3]; bics r2, r1; strb r2, [r3]; bx lr
// (CFRU_NEW_BS: the pointer's address; CFRU_SWITCH_QUEUE: the byte's offset)
function cfruFaintQueue(img) {
  const f = img.ref('HandleFaintedMonActions'), outcome = img.ref('gBattleOutcome'), fainted = img.ref('gBattlerFainted'), bits = img.ref('gBitTable');
  if (!f || !outcome || !fainted || !bits) return 'HandleFaintedMonActions, gBattleOutcome, gBattlerFainted or gBitTable is not in the reference build';
  const h = img.u16(f.at);
  if ((h & 0xF800) !== 0x4800 || img.u16(f.at + 2) !== (0x4700 | (((h >> 8) & 7) << 3))) return `HandleFaintedMonActions (0x${f.at.toString(16)}) is not CFRU's ldr/bx hook`;
  const t = img.ldr(f.at) & ~1, rom = (w) => w >= 0x08000000 && w < 0x0A000000, u8 = (a) => img.u16(a & ~1) >> ((a & 1) * 8) & 0xFF;
  const hits = new Set();
  for (let a = t; a < t + 0x800; a += 2) {
    if ((img.u16(a) & 0xF800) !== 0x4800) continue;
    const s = img.ldr(a);
    // checkteamslost <ptr>; jumpifbyte CMP_NOT_EQUAL(1), gBattleOutcome, 0, <end>; end: callasm (0xF8) <fn>; end2 (0x3E)
    if (!rom(s) || u8(s) !== 0x24 || u8(s + 5) !== 0x29 || u8(s + 6) !== 1 || u8(s + 11) !== 0) continue;
    const word = (a2) => (u8(a2) | u8(a2 + 1) << 8 | u8(a2 + 2) << 16 | u8(a2 + 3) << 24) >>> 0;
    if (word(s + 7) !== outcome.at) continue;
    const end = word(s + 12);
    if (!rom(end) || u8(end) !== 0xF8 || u8(end + 5) !== 0x3E) continue;
    hits.add(word(end + 1) & ~1);
  }
  if (hits.size !== 1) return `CFRU's HandleFaintedMonActions (0x${t.toString(16)}) loads ${hits.size} fainted-mon scripts that end on callasm; end2, not 1`;
  const fn = [...hits][0], want = [0x4B00, 0x681A, 0x4B00, 0x781B, 0x4900, 0x009B, 0x185B, 0x6819, 0x0013, 0x3300, 0x781A, 0x438A, 0x701A, 0x4770];
  for (const [i, w] of want.entries()) {
    const got = img.u16(fn + i * 2), mask = [0, 2, 4, 9].includes(i) ? 0xFF00 : 0xFFFF;
    if ((got & mask) !== w) return `CFRU's FaintedMonEnd callasm (0x${fn.toString(16)}) is not the queue clear: ${headOf(img, fn, 28)}`;
  }
  // img.ref drops bit 0 (gBattlerFainted is odd)
  if ((img.ldr(fn + 4) & ~1) !== fainted.at || img.ldr(fn + 8) !== bits.at) return `CFRU's FaintedMonEnd callasm (0x${fn.toString(16)}) does not load FireRed's gBattlerFainted and gBitTable`;
  const ptr = img.ldr(fn);
  if (!(ptr >= 0x02000000 && ptr < 0x02040000)) return `CFRU's FaintedMonEnd callasm loads 0x${ptr.toString(16)}, not an EWRAM pointer`;
  return { ptr, off: img.u16(fn + 18) & 0xFF };
}
const cfruNewBs = (img) => { const q = cfruFaintQueue(img); return typeof q === 'string' ? q : q.ptr; };
const cfruSwitchQueue = (img) => { const q = cfruFaintQueue(img); return typeof q === 'string' ? q : q.off; };
// CFRU's HandleFaintedMonActions gives back its place to every absent battler with a Pokémon left, and asks that of CFRU's own
// HasNoMonsToSwitch, not of FireRed's entry where the stub's shared-team rule hooks in: the one bl in it whose target is the function
// that entry leads to (the stub's faint_none bl hook)
function cfruFaintNone(img) {
  const to = [];
  for (const n of ['HandleFaintedMonActions', 'HasNoMonsToSwitch']) {
    const f = img.ref(n);
    if (!f) return `${n} is not in the reference build`;
    const h = img.u16(f.at);
    if ((h & 0xF800) !== 0x4800 || img.u16(f.at + 2) !== (0x4700 | (((h >> 8) & 7) << 3))) return `${n} (0x${f.at.toString(16)}) is not CFRU's ldr/bx hook`;
    to.push(img.ldr(f.at) & ~1);
  }
  const [from, target] = to, hits = [];
  for (let a = from; a < from + 0x200; a += 2) if (img.bl(a) === target) hits.push(a);
  if (hits.length !== 1) return `CFRU's HandleFaintedMonActions (0x${from.toString(16)}) calls its HasNoMonsToSwitch ${hits.length} times, not once`;
  // the battlers it goes on handling although absent, a byte of CFRU's battle struct: movs r3, #<offset>; mov ip, r3, its one such pair
  const off = [];
  for (let a = from; a < from + 0x600; a += 2) if ((img.u16(a) & 0xFF00) === 0x2300 && img.u16(a + 2) === 0x469C) off.push(img.u16(a) & 0xFF);
  return off.length === 1 ? { bl: hits[0], again: off[0] } : `CFRU's HandleFaintedMonActions (0x${from.toString(16)}) has ${off.length} movs r3; mov ip, r3 pairs, not 1`;
}
const cfruFaintNoneBl = (img) => { const f = cfruFaintNone(img); return typeof f === 'string' ? f : f.bl; };
const cfruFaintAgain = (img) => { const f = cfruFaintNone(img); return typeof f === 'string' ? f : f.again; };
const cfruDexFlagsR3 = (img) => { const d = cfruDexFlags(img); return typeof d === 'string' ? d : img.ldr(d + 6); };
// CFRU's getexp (row 0x23 of its command table) sends a mon's EXP update to the battler the mon stands under, the slave's
// battler 2 for the slave's mon on the field, so only the slave's copy gains it and the level-up's battle data from the master then
// writes the old values back. Its one pool word of PrepareBufferDataTransfer, loaded by the one ldr after `movs r2, #6`
// (the 6-byte CONTROLLER_EXPUPDATE transfer), becomes the stub's exp_xfer (a word hook): on the master it sends every EXP update to
// battler 0, as the reference's Cmd_getexp hook does (patches/coop.c lvl_getexp)
function cfruExpXfer(img) {
  const fn = cfruCmd(img, 0x23);
  if (typeof fn === 'string') return fn;
  const ref = img.ref('PrepareBufferDataTransfer');
  if (!ref) return 'PrepareBufferDataTransfer is not in the reference build';
  const want = (ref.at | 1) >>> 0, words = [];
  for (let a = (fn + 3) & ~3; a < fn + 0x1000; a += 4) if (img.u32(a) === want) words.push(a);
  if (words.length !== 1) return `CFRU's getexp (0x${fn.toString(16)}) holds ${words.length} pool words of PrepareBufferDataTransfer, not one`;
  const lds = [];
  for (let a = fn; a < words[0]; a += 2) if ((img.u16(a) & 0xF800) === 0x4800 && ((a + 4) & ~3) + (img.u16(a) & 0xFF) * 4 === words[0]) lds.push(a);
  if (lds.length !== 1 || img.u16(lds[0] - 2) !== 0x2206) return `CFRU's getexp loads its PrepareBufferDataTransfer word ${lds.length} times, or not after movs r2, #6`;
  return words[0];
}
// the Exp. Share pass at the end of CFRU's getexp. It tests FlagGet(0x906) once (ldr r0 of the pool word 0x906, then ldr r3 of
// FlagGet's word, the bx r3 veneer and cmp r0, #0; one earlier call drops its result), and its scan of the party skips a Pokémon for which GetMonData(mon, MON_DATA_IS_EGG = 45) is
// true (movs r1, #45 then ldr r3 of GetMonData's word, within 0x100 bytes after the flag: checked, so the pass is the one described).
// The scan stops at the first empty slot. The stub's share_flag (this word) and share_mon (below) word hooks make the share per player
// in the pair battle (notes, section 4)
const MON_DATA_IS_EGG = 45;
// CFRU's givepaydaymoney (row 0x91): it sums, over the party, 5 x level x the Pay Day uses kept as one byte per party index at +0xF8 of
// its dynamic battle struct (FireRed's gPaydayMoney stays 0 through the battle). The pointer to that struct is the pool word of the
// `ldr r7, [pc]; ldr r3, [r7]; adds r3, r3, r5; adds r3, #0xF8; ldrb r3, [r3]` its loop opens with
function cfruPaydayBs(img) {
  const fn = cfruCmd(img, 0x91);
  if (typeof fn === 'string') return fn;
  const hits = [];
  for (let a = fn; a < fn + 0x100; a += 2) {
    if ((img.u16(a) & 0xF800) === 0x4800 && (img.u16(a) >> 8 & 7) === 7 && img.u16(a + 2) === 0x683B && img.u16(a + 4) === 0x195B && img.u16(a + 6) === 0x33F8 && img.u16(a + 8) === 0x781B) hits.push(img.ldr(a));
  }
  if (hits.length !== 1) return `CFRU's givepaydaymoney (0x${fn.toString(16)}) loads the Pay Day counts ${hits.length} times, not once`;
  if (!(hits[0] >= 0x02000000 && hits[0] < 0x02040000)) return `the pointer 0x${hits[0].toString(16)} is not an EWRAM word`;
  return hits[0];
}
function cfruShare(img) {
  const fn = cfruCmd(img, 0x23);
  if (typeof fn === 'string') return fn;
  const fg = img.ref('FlagGet'), gm = img.ref('GetMonData3');
  if (!fg || !gm) return 'FlagGet or GetMonData3 (GetMonData) is not in the reference build';
  const hits = [];
  for (let a = fn; a < fn + 0x1000; a += 2) {
    if ((img.u16(a) & 0xFF00) !== 0x4800 || img.ldr(a) !== 0x906 || (img.u16(a + 2) & 0xFF00) !== 0x4B00 || img.ldr(a + 2) !== ((fg.at | 1) >>> 0)) continue;
    // the pass tests the result (bl to the bx r3 veneer, then cmp r0, #0); an earlier call in the KO count drops it
    if (img.u16(a + 8) !== 0x2800) continue;
    hits.push(a + 2);
  }
  if (hits.length !== 1) return `CFRU's getexp (0x${fn.toString(16)}) tests FlagGet(0x906) ${hits.length} times, not once`;
  const egg = [];
  for (let a = hits[0]; a < hits[0] + 0x100; a += 2) {
    if (img.u16(a) === (0x2100 | MON_DATA_IS_EGG) && (img.u16(a + 2) & 0xFF00) === 0x4B00 && img.ldr(a + 2) === ((gm.at | 1) >>> 0)) egg.push(a + 2);
  }
  if (egg.length !== 1) return `the Exp. Share scan after 0x${hits[0].toString(16)} reads MON_DATA_IS_EGG through GetMonData ${egg.length} times, not once`;
  const word = (ld) => ((ld + 4) & ~3) + (img.u16(ld) & 0xFF) * 4;
  return word(hits[0]);
}
// the call the pass makes to the party range loader right after its FlagGet test (bl to cfruPartyRange's function, within 0x40 bytes
// of the test). The stub's party_range recognises the pass by this return address (CFRU_SHARE_PASS_RET, Thumb bit set) and starts its scan at
// the partner's half when the master's half holds nothing to share with (the gap of notes, section 4)
function cfruSharePassRet(img) {
  const fn = cfruCmd(img, 0x23), range = cfruPartyRange(img);
  if (typeof fn === 'string') return fn;
  if (typeof range === 'string') return range;
  const fg = img.ref('FlagGet');
  if (!fg) return 'FlagGet is not in the reference build';
  const tests = [];
  for (let a = fn; a < fn + 0x1000; a += 2) {
    if ((img.u16(a) & 0xFF00) === 0x4800 && img.ldr(a) === 0x906 && (img.u16(a + 2) & 0xFF00) === 0x4B00 && img.ldr(a + 2) === ((fg.at | 1) >>> 0) && img.u16(a + 8) === 0x2800) tests.push(a);
  }
  if (tests.length !== 1) return `CFRU's getexp tests FlagGet(0x906) ${tests.length} times, not once`;
  const rets = [];
  for (let a = tests[0]; a < tests[0] + 0x40; a += 2) if (img.bl(a) != null && img.bl(a) === range) rets.push(a + 4);
  if (rets.length !== 1) return `the Exp. Share pass calls the party range loader ${rets.length} times within 0x40 bytes of its FlagGet test, not once`;
  return (rets[0] | 1) >>> 0;
}
// the gate of "items cannot be used" in the battle's action selection. RR keeps FireRed's HandleTurnActionSelectionState but its
// B_ACTION_USE_ITEM case is a `ldr rN, [pc]; bx rN` thunk into CFRU's code, which opens with `bl <gate>; cmp r0, #0; beq/bne +2` and then two
// `ldr r0, [pc]; bx r0` jumps: back into the function (items allowed, the gate returned 0) or to the code that sets FireRed's
// BattleScript_ActionSelectionItemsCantBeUsed (0x081D96A4, a literal within 0x50 bytes of that target). The gate (CFRU's check of Hardcore's
// no-items rule and the like) has no link mask: the stub's items_gate is a bl hook on this call
const FR_ITEMS_CANT_SCRIPT = 0x081D96A4;
function cfruItemsGateBl(img) {
  const f = img.ref('HandleTurnActionSelectionState');
  if (!f) return 'HandleTurnActionSelectionState is not in the reference build';
  const hits = [];
  for (let a = f.at & ~1; a < (f.at & ~1) + 0x800; a += 2) {
    const h = img.u16(a);
    if ((h & 0xF800) !== 0x4800 || img.u16(a + 2) !== (0x4700 | (((h >> 8) & 7) << 3))) continue;
    const t = (img.ldr(a) & ~1) >>> 0;
    if (t < 0x09000000 || !img.bl(t) || img.u16(t + 4) !== 0x2800 || (img.u16(t + 6) & 0xFEFF) !== 0xD001) continue;
    // the two jumps after the test: one of the two targets reaches the literal of the "can't be used" script
    const jumps = [t + 8, t + 12].map((j) => ((img.u16(j) & 0xF800) === 0x4800 && img.u16(j + 2) === 0x4700 ? img.ldr(j) : 0));
    const cant = jumps.filter((j) => { for (let w = (j & ~1); w < (j & ~1) + 0x50; w += 2) if (img.u32(w) === FR_ITEMS_CANT_SCRIPT && (w & 3) === 0) return true; return false; });
    if (cant.length === 1) hits.push(t);
  }
  if (hits.length !== 1) return `HandleTurnActionSelectionState has ${hits.length} jumps into CFRU's code that test a gate and reach the "items can't be used" script, not one`;
  return hits[0];
}
// FireRed's TrySwitchInPokemon refuses the multi partner's slots (1, 4, 5) naming the partner. CFRU replaced its call of
// GetTrainerPartnerName with a `ldr r0, [pc]; bx r0` thunk into its own code: `bl <IsTagBattle>; cmp r0, #0; beq; bl <its tag
// partner's name>; adds r1, r0, #0; adds r0, r4, #0; ldr r2, [pc]; bx r2` (back to the StringCopy), then `ldr r2, [pc]` of
// GetTrainerPartnerName for the other case, which CFRU calls through that bx r2 and then falls into unrelated code: in a link multi the
// refusal leaves the party screen without its task and the battle hung. The stub's ally_tag and
// ally_name bl hooks take the tag branch in the pair battle, with FireRed's own name. Returns the thunk's target (its first bl).
export function cfruAllyThunk(img) {
  const f = img.ref('TrySwitchInPokemon');
  if (!f) return 'TrySwitchInPokemon is not in the reference build';
  const hits = [];
  for (let a = f.at; a < f.at + 0x40; a += 2) {
    const h = img.u16(a);
    if ((h & 0xF800) !== 0x4800 || img.u16(a + 2) !== (0x4700 | (((h >> 8) & 7) << 3))) continue;
    const t = (img.ldr(a) & ~1) >>> 0;
    if (!img.bl(t) || img.u16(t + 4) !== 0x2800 || (img.u16(t + 6) & 0xFF00) !== 0xD000 || !img.bl(t + 8)) continue;
    if (img.u16(t + 12) !== 0x1C01 || img.u16(t + 14) !== 0x1C20 || (img.u16(t + 16) & 0xFF00) !== 0x4A00 || img.u16(t + 18) !== 0x4710) continue;
    const back = img.ldr(t + 16), name = img.ldr(t + 20);
    if ((img.u16(t + 20) & 0xFF00) !== 0x4A00 || !(back & 1) || (back & ~1) <= f.at || (back & ~1) >= f.at + f.size) continue;
    if (!(name & 1) || name >= 0x08200000) continue;
    hits.push(t);
  }
  if (hits.length !== 1) return `TrySwitchInPokemon has ${hits.length} jumps into CFRU's ally-name code (bl, cmp, beq, bl, back to the function), not one`;
  return hits[0];
}
const allyThunk = (img, f) => { const t = cfruAllyThunk(img); return typeof t === 'string' ? t : f(t); };
export const CFRU_ALLY_CONSTS = {
  CFRU_ALLY_TAG_BL: { witness: { image: (img) => allyThunk(img, (t) => t), what: "the first bl of CFRU's thunk in TrySwitchInPokemon's multi refusal, its tag battle test (the stub's ally_tag bl hook: the tag branch in the pair battle)" } },
  CFRU_ALLY_TAG_FN: { witness: { image: (img) => allyThunk(img, (t) => img.bl(t)), what: "CFRU's tag battle test that bl calls (ally_tag calls it outside the pair battle)" } },
  CFRU_ALLY_NAME_BL: { witness: { image: (img) => allyThunk(img, (t) => t + 8), what: "the thunk's second bl, its tag partner's name (the stub's ally_name bl hook: FireRed's partner name in the pair battle)" } },
  CFRU_ALLY_NAME_FN: { witness: { image: (img) => allyThunk(img, (t) => img.bl(t + 8)), what: "CFRU's tag partner's name that bl calls (ally_name calls it outside the pair battle)" } },
  CFRU_ALLY_PARTNER_NAME: { witness: { image: (img) => allyThunk(img, (t) => img.ldr(t + 20)), what: "the pool word of FireRed's GetTrainerPartnerName the thunk loads for a non-tag multi (Thumb bit set; ally_name calls it in the pair battle)" } },
};
// FireRed asks `gBattleTypeFlags & BATTLE_TYPE_MULTI` on the two ways into a doubles fight: BattleIntroPlayerSendsOutMonAnimation
// (does the second player throw too?) and Task_StartSendOutAnim (does a player's ball task send its own Pokémon only?). CFRU put a
// `ldr r0, [pc]; bx r0` thunk at each, to `bl <its tag battle test>` and back to FireRed's `cmp r0, #0`. That test (the one CFRU put
// over IsMultiBattle) wants a trainer or an in-game partner, so a wild pair answers no: the second player's trainer picture never
// leaves, its health box never shows and its partner's game never draws its Pokémon. The stub's intro_tag and sendout_tag bl hooks
// answer "multi" in the pair battle. Returns the bl of the thunk in function `name`.
export function cfruTagThunk(img, name) {
  const f = img.ref(name), multi = img.ref('IsMultiBattle');
  if (!f || !multi) return `${f ? 'IsMultiBattle' : name} is not in the reference build`;
  const test = (img.ldr(multi.at) & ~1) >>> 0, hits = [];
  for (let a = f.at; a < f.at + f.size; a += 2) {
    const h = img.u16(a);
    if ((h & 0xF800) !== 0x4800 || img.u16(a + 2) !== (0x4700 | (((h >> 8) & 7) << 3))) continue;
    const t = (img.ldr(a) & ~1) >>> 0;
    if (!img.bl(t) || (img.bl(t) & ~1) >>> 0 !== test) continue;
    const back = img.u16(t + 4);
    if ((back & 0xF800) !== 0x4800 || img.u16(t + 6) !== (0x4700 | (((back >> 8) & 7) << 3))) continue;
    if ((img.ldr(t + 4) & ~1) >>> 0 !== a + 8) continue;
    hits.push(t);
  }
  if (hits.length !== 1) return `${name} has ${hits.length} jumps into CFRU's tag battle test and back, not one`;
  return hits[0];
}
const tagThunk = (img, name, f) => { const t = cfruTagThunk(img, name); return typeof t === 'string' ? t : f(t); };
// the player's own of the engine's files' Task_StartSendOutAnim
const SENDOUT = 'Task_StartSendOutAnim@PlayerHandleIntroTrainerBallThrow';
export const CFRU_TAG_CONSTS = {
  CFRU_INTRO_TAG_BL: { witness: { image: (img) => tagThunk(img, 'BattleIntroPlayerSendsOutMonAnimation', (t) => t), what: "the bl of CFRU's thunk in BattleIntroPlayerSendsOutMonAnimation, its tag battle test (the stub's intro_tag bl hook: the second player throws in the pair battle)" } },
  CFRU_SENDOUT_TAG_BL: { witness: { image: (img) => tagThunk(img, SENDOUT, (t) => t), what: "the bl of CFRU's thunk in Task_StartSendOutAnim, the same test (the stub's sendout_tag bl hook: each player's ball sends its own Pokémon in the pair battle)" } },
  CFRU_TAG_FN: { witness: { image: (img) => tagThunk(img, SENDOUT, (t) => img.bl(t)), what: "CFRU's tag battle test those two bl call (the one over IsMultiBattle; the hooks call it outside the pair battle)" } },
};
// The pass above only switches the share on (it stops at the first Pokémon it would share with); getexp's per-Pokémon step then gives
// the share's EXP to every non-participant that is not an egg. That step loads GetMonData into r6 once (the one ldr r6 of GetMonData's
// word in getexp: species, HP, then MON_DATA_IS_EGG through it) and reads the participant bit from gBattleStruct + 0x53 (adds r3, #83)
// right after: the stub's share_mon word hook makes a non-participant of the player whose share is off read as an egg there
function cfruShareMon(img) {
  const fn = cfruCmd(img, 0x23);
  if (typeof fn === 'string') return fn;
  const gm = img.ref('GetMonData3');
  if (!gm) return 'GetMonData3 (GetMonData) is not in the reference build';
  const hits = [];
  for (let a = fn; a < fn + 0x1000; a += 2) if ((img.u16(a) & 0xFF00) === 0x4E00 && img.ldr(a) === ((gm.at | 1) >>> 0)) hits.push(a);
  if (hits.length !== 1) return `CFRU's getexp (0x${fn.toString(16)}) loads GetMonData into r6 ${hits.length} times, not once`;
  const at = hits[0], has = (h, n) => { for (let a = at; a < at + n; a += 2) if (img.u16(a) === h) return true; return false; };
  if (!has(0x212D, 0x50)) return `getexp's step after 0x${at.toString(16)} does not ask MON_DATA_IS_EGG (movs r1, #45)`;
  if (!has(0x3353, 0x20)) return `getexp's step after 0x${at.toString(16)} does not read gBattleStruct + 0x53 (adds r3, #83)`;
  return ((at + 4) & ~3) + (img.u16(at) & 0xFF) * 4;
}
// CFRU keeps flags 0x900..0x18FF in its own EWRAM array, not in SaveBlock1 (notes): FireRed's GetFlagPointer
// (FlagGet's first call) becomes a ldr r1, bx r1 veneer into CFRU's, whose first call returns the byte of an expanded flag (ldr r3 of -0x900 first, then
// asrs r0, r3, #3 and ldr r3 of the array). lib/save.lua's flag() reads such a flag there: the "ps" tell's Exp. Share (flag 0x906)
const CFRU_FLAG_BASE = 0x900;
function cfruExtFlags(img) {
  const fg = img.ref('FlagGet');
  if (!fg) return 'FlagGet is not in the reference build';
  let g = null;
  for (let a = fg.at; a < fg.at + 0x10 && g == null; a += 2) g = img.bl(a);
  if (g == null) return `FlagGet (0x${fg.at.toString(16)}) makes no call in its first 0x10 bytes`;
  if (img.u16(g) !== 0x4900 || img.u16(g + 2) !== 0x4708) return `GetFlagPointer (0x${g.toString(16)}, FlagGet's first call) starts ${headOf(img, g)}, not CFRU's ldr r1, bx r1 veneer`;
  const fn = (img.ldr(g) & ~1) >>> 0;
  let t = null;
  for (let a = fn; a < fn + 0x20 && t == null; a += 2) t = img.bl(a);
  if (t == null) return `CFRU's GetFlagPointer (0x${fn.toString(16)}) makes no call in its first 0x20 bytes`;
  if ((img.u16(t) & 0xFF00) !== 0x4B00 || img.ldr(t) !== (-CFRU_FLAG_BASE >>> 0)) return `the expanded flag function (0x${t.toString(16)}) starts ${headOf(img, t)}, not ldr r3 of -0x900`;
  for (let a = t; a < t + 0x30; a += 2) {
    if (img.u16(a) !== 0x10D8 || (img.u16(a + 2) & 0xFF00) !== 0x4B00) continue;
    const v = img.ldr(a + 2);
    return v >= 0x02000000 && v < 0x02040000 ? v : `the expanded flag function (0x${t.toString(16)}) adds 0x${v.toString(16)}, not an EWRAM array`;
  }
  return `the expanded flag function (0x${t.toString(16)}) has no asrs r0, r3, #3 then ldr r3`;
}
// CFRU keeps the vars 0x5000..0x51FF in an EWRAM array of its own too (right after the flags': 0x200 bytes later). The story's
// scene vars of Radical Red live there (0x5042, 0x5043, ...). The helper CFRU's GetVarPointer calls first (the class of an id) returns the
// pointer for that range: `ldr r3, [-0x5000]; ldr r2, [0x1FF]; adds r3, r0, r3; (u16); cmp r3, r2; bhi other; ldr r3, [array - 2 * 0x5000]; lsls r0, r0, #1;
// adds r0, r0, r3; bx lr`. The array is that last literal plus twice the first id.
function cfruExtVars(img) {
  const vg = img.ref('VarGet');
  if (!vg) return 'VarGet is not in the reference build';
  let g = null;
  for (let a = vg.at; a < vg.at + 0x10 && g == null; a += 2) g = img.bl(a);
  if (g == null) return `VarGet (0x${vg.at.toString(16)}) makes no call in its first 0x10 bytes`;
  if (img.u16(g) !== 0x4900 || img.u16(g + 2) !== 0x4708) return `GetVarPointer (0x${g.toString(16)}, VarGet's first call) starts ${headOf(img, g)}, not CFRU's ldr r1, bx r1 veneer`;
  const fn = (img.ldr(g) & ~1) >>> 0;
  let h = null;
  for (let a = fn; a < fn + 0x20 && h == null; a += 2) h = img.bl(a);
  if (h == null) return `CFRU's GetVarPointer (0x${fn.toString(16)}) makes no call in its first 0x20 bytes`;
  const shape = [[0, 0xFF00, 0x4B00], [2, 0xFF00, 0x4A00], [4, 0xFFFF, 0x18C3], [6, 0xFFFF, 0x041B], [8, 0xFFFF, 0x0C1B], [10, 0xFFFF, 0x4293], [12, 0xFF00, 0xD800],
    [14, 0xFF00, 0x4B00], [16, 0xFFFF, 0x0040], [18, 0xFFFF, 0x18C0], [20, 0xFFFF, 0x4770]];
  for (const [o, mask, want] of shape) if ((img.u16(h + o) & mask) !== want) return `the var range helper (0x${h.toString(16)}) differs at +${o}: ${headOf(img, h)}`;
  const neg = img.ldr(h), lim = img.ldr(h + 2), base = img.ldr(h + 14);
  if (neg !== (-0x5000 >>> 0) || lim !== 0x1FF) return `the var range helper (0x${h.toString(16)}) tests ${(neg >>> 0).toString(16)} / ${lim.toString(16)}, not 0x5000 / 0x1FF`;
  const at = (base + 2 * 0x5000) >>> 0;
  return at >= 0x02000000 && at < 0x02040000 ? at : `the var range helper (0x${h.toString(16)}) adds 0x${base.toString(16)}, not an EWRAM array`;
}
// (witness of the same shape on other CFRU builds): gBagPockets, the RAM table of five { pointer, u16 slots } that CFRU's bag code walks: CheckBagHasItem
// loads its address as the only EWRAM literal of its body. The bench's bagAt (and lib/save.lua's bag copy) read it
function cfruBagPockets(img) {
  const f = img.ref('CheckBagHasItem');
  if (!f) return 'CheckBagHasItem is not in the reference build';
  const seen = new Set();
  for (let a = f.at; a < f.at + 0x60; a += 2) {
    if ((img.u16(a) & 0xF800) !== 0x4800) continue;
    const v = img.ldr(a);
    if (v >= 0x02000000 && v < 0x02040000) seen.add(v);
  }
  if (seen.size !== 1) return `CheckBagHasItem (0x${f.at.toString(16)}) loads ${seen.size} distinct EWRAM literals, not the one gBagPockets`;
  return [...seen][0];
}
// the pair's EXP rules on CFRU's getexp (row 0x23), whose prologue the stub's lvl_getexp replays (KO counting and the
// receiver's choice): movs r1, #100; push {r4-r7, lr}; ldr r4, [pc]; ldr r3, [r4]
const cfruGetexp = (img) => {
  const fn = cfruCmd(img, 0x23);
  if (typeof fn === 'string') return fn;
  const h = headOf(img, fn);
  return h === '6421f0b5744c2368' ? fn : `CFRU's getexp (0x${fn.toString(16)}) starts ${h}, not movs r1, #100; push {r4-r7, lr}; ldr r4, [pc]; ldr r3, [r4]`;
};
function cfruGetexpVar(img) {
  const d = cfruGetexp(img);
  if (typeof d !== 'number') return d;
  const v = img.ldr(d + 4);
  return v >= 0x02000000 && v < 0x02040000 ? v : `CFRU's getexp loads 0x${v.toString(16)} at +4, not an EWRAM variable`;
}
// The amount CFRU's getexp works out leaves through one call, max(1, amount): movs r0, #1; bl <max>; movs r4, r0; ldr r3; ldr r2;
// str r0, [r3] (gBattleMoveDamage). The stub's cfru_exp is a bl hook on that call: the pair's "half" rule, the percent and the cap
// apply to the amount before the game stores it, writes the experience update and builds the text
function cfruExpMaxBl(img) {
  const fn = cfruGetexp(img);
  if (typeof fn !== 'number') return fn;
  const hits = [];
  for (let a = fn + 2; a < fn + 0x800; a += 2) {
    const t = img.bl(a);
    if (t == null || img.u16(a - 2) !== 0x2001 || img.u16(a + 4) !== 0x0004 || img.u16(a + 10) !== 0x6018) continue;
    if (img.u16(t) !== 0x4288 || img.u16(t + 2) !== 0xD200 || img.u16(t + 4) !== 0x0008 || img.u16(t + 6) !== 0x4770) continue;
    hits.push(a);
  }
  return hits.length === 1 ? hits[0] : `CFRU's getexp has ${hits.length} calls of max(1, amount) followed by the store, not one`;
}
// the one pool word of IsTradedMon in getexp (loaded twice: the multiplier's check and the text's): "traded" (x1.5) relative to the mon's own player, none with XF_NO_TRADED
function cfruTraded(img) {
  const fn = cfruCmd(img, 0x23);
  if (typeof fn === 'string') return fn;
  const ref = img.ref('IsTradedMon');
  if (!ref) return 'IsTradedMon is not in the reference build';
  const want = (ref.at | 1) >>> 0, words = [];
  for (let a = (fn + 3) & ~3; a < fn + 0x1000; a += 4) if (img.u32(a) === want) words.push(a);
  return words.length === 1 ? words[0] : `CFRU's getexp holds ${words.length} pool words of IsTradedMon, not one`;
}
export const extraConsts = {
  VAR_COOP_RIVAL: 0x40C2,
  // the solo home is in SaveBlock2 (lib/save.lua reads gSaveBlock2Ptr when this is 1). SaveBlock2 never moves here either
  // (gSaveBlock2Ptr stays 0x02024588), so the pointer read is safe
  HOME_SB2: 1,
  // the damage oracle (patches/oracle.c, GAME_CFRU_DMG_CALC variant) calls CFRU's own AI estimator natively
  // (a private spike): 0x09087080 (attacker, target, move, zeroed 256-byte struct) -> damage
  CFRU_DMG_CALC: { witness: { image: (img) => (img.u16(0x09087080) === 0xB5F0 && img.u16(0x09087082) === 0x0017 && img.u16(0x09087084) === 0xB09D && img.u16(0x09087086) === 0x000A
    && (img.bl(0x090DE88E) & ~1) === 0x09087080 ? 0x09087081 : "no calculator prologue at 0x09087080 called by the bl at 0x090DE88E"),
    what: "CFRU's AI estimator (attacker, target, move, zeroed 256-byte struct) -> damage: its prologue b5f0 0017 b09d 000a, called by the bl at 0x090DE88E of 0x090DE740 (Thumb bit set)" } },
  CFRU_MOVES: { witness: { image: (img) => (img.u16(0x091521D0 + 12) >> 8 === 40 && img.u16(0x091521D0 + 12 * 33) >> 8 === 40 ? 0x091521D0 : 'no move table (Pound and Tackle are power 40 at rows 1 and 33)'),
    what: "CFRU's repointed move table (12-byte rows, power at +1); the oracle skips cells whose power is below 2" } },
  ORACLE_ROLL: 93, // the share of the top roll CFRU's estimator returns (a private spike); lib/aiplus.lua widens the real hit's range with it
  // the rules Extreme+'s search reads (lib/aiplus_search.lua M.ruleset); a game without them plays the Gen 3 ones. Each is CFRU's
  // own setting, not a measured address: the critical hit is 1/24 at x1.5 (the Gen 6+ rule
  // CFRU plays); the move table's split byte is at +10 of its 12-byte rows (0 physical, 1 special, 2 status: Pound 0, Ember 1,
  // Protect 2, read off the image); Fairy is type 23 and brings the Gen 6+ chart; the base game's table has 355 rows, and a CFRU move below
  // that whose effect id differs from the base game's was retagged by CFRU (lib/aiplus_hook.lua move_cell)
  AIPLUS_CRIT_DENOM: 24,
  AIPLUS_CRIT_X10: 15,
  AIPLUS_MOVE_SPLIT: 10,
  AIPLUS_TYPE_FAIRY: 23,
  AIPLUS_BASE_MOVES: 355,
  // Extreme+ plays this game's pair battles through the play path (lib/aiplus.lua capable(): a game whose oracle is not the top roll
  // says here that the hook and the search are written for its engine; CFRU's controller, rules and roll are the data above)
  AIPLUS_PLAY: 1,
  // CFRU's Toxic Debris command (battlescript opcode 0xB0) never advances the script on its third trigger (two layers already set):
  // the battle soft-locks. lua/lib/aiplus_hook.lua Team:frame() steps the script past it (its operand is a pointer, 5 bytes in all)
  CFRU_HAZARD_OP: 0xB0, CFRU_HAZARD_LEN: 5,
  // the lists of sound channels end now and then in a false value and the engine never comes back (seen three times in long games):
  // lua/lib/sound_guard.lua clears it. The value: where MPlayMain's walk of a track's channels starts (ldrb r1, [r4]), 0x28 bytes long
  SOUND_CHAIN_WALK: 0x081DCA8E,
  // the switches CFRU puts out at the end of a battle: its table of halfwords (0x905 ... 0x1079, the one 0x09090ABC loads) and how many.
  // lua/lib/pair.lua does the same in the game that does not run the battle
  CFRU_BATTLE_CLEAR: 0x091476B0, CFRU_BATTLE_CLEAR_N: 28,
  CFRU_ORACLE_SCRATCH: 0x02020010, // bytes the estimator leaves behind (about 10-21), saved and restored by the oracle
  // the area bitmap (lib/challenge.lua: one bit per map section, 32 bytes) sits at +0x40 of the solo home, the offset the other games use there;
  // the home is SaveBlock2 +0xB20 (1,024 bytes, measured free) and it is carried by the save like the rest of the home
  AREAS_OFF: 0x40,
  // the Pokedex flag arrays are in SaveBlock1 (lib/save.lua reads gSaveBlock1Ptr when this is 1) and span DEX_BYTES: 164 bytes, 1,312 species
  // gSpeciesInfo's rows 0..1375 are species (tweaksLight species.n): the challenge rules and the observation messages must accept all of them,
  // not FireRed's 411 (a wild Machop is 66 but a Gen 8 form is 1324; the species clause let those catches through before)
  SPECIES_COUNT: 1376,
  // CFRU's moved item table (gItems 0x093C0000, tweaksLight items.n): 750 rows, the last whose id (+14) is its index is 749. The route
  // guide's names and prices, the trade's held-item bound and the extras read ITEMS_COUNT; without it they stopped at FireRed's 376 and an
  // RR item (a shop's 641, a gift's 586) had no name and no price
  ITEMS_COUNT: 750,
  DEX_IN_SB1: 1, DEX_BYTES: (c) => { if (c.SB2_DEX_OWNED - c.SB2_DEX_SEEN !== 164) throw new Error('the dex arrays are not 164 bytes apart'); return 164; },
  // the battle structs the stub and lib/pair.lua index: CFRU keeps FireRed's struct BattlePokemon, BattleStruct and BattleResults, and each
  // offset is witnessed by a FireRed function the image keeps and still reaches
  BM_BYTES: { witness: { body: 'Cmd_hpthresholds', what: 'sizeof(struct BattlePokemon), the gBattleMons stride of gBattleMons[opposing].hp' }, ref: 0x58 },
  BM_HP: { witness: { body: 'Cmd_hpthresholds', op: 'ldrh', what: 'hp' }, ref: 0x28 },
  BS_MON_TO_SWITCH_INTO: { witness: { body: 'Cmd_forcerandomswitch', op: 'adds', what: 'gBattleStruct->monToSwitchIntoId[battler] (FireRed\'s own command: the battle runs CFRU\'s table)' }, ref: 0x5C },
  BS_EXP_GETTER_MON: { witness: { body: 'Cmd_handlelearnnewmove', op: 'ldrb', what: 'gBattleStruct->expGetterMonId (CFRU\'s command table points at it)' }, ref: 0x10 },
  BATTLE_RESULTS_TURNS: { witness: { body: 'Cmd_get_turn_count', op: 'ldrb', what: 'gBattleResults.battleTurnCounter' }, ref: 0x13 },
  CTRL_NOP: { witness: { body: 'LinkOpponentBufferRunCommand', op: 'cmp', what: 'the handler bound (CONTROLLER_TERMINATOR_NOP) of the controller the pair battle\'s partner runs' }, ref: 56 },
  // the OBS snapshot's gender: CFRU keeps FireRed's 28-byte struct BaseStats, genderRatio the u8 at +16. Measured on the image, gSpeciesInfo 0x097B98EC: Pikachu 127, Magnemite 255, Tauros 0, Miltank 254, Charmander 31, Ditto 255
  INFO_GENDER: { witness: { fixed: 16, why: 'genderRatio, +16 of a gSpeciesInfo row: Pikachu 127, Magnemite 255, Tauros 0, Miltank 254' }, ref: 16 },
  TRAINER_SIZE: { witness: { body: 'GetSumOfEnemyPartyLevel', what: 'sizeof(struct Trainer), the gTrainers stride ((id * 5) << 3)' }, ref: 0x28 },
  TRAINER_NAME: { witness: { body: 'LoadEvent_DefeatedGymLeader', what: 'gTrainers[id].trainerName (the quest log reads it)' }, ref: 4 },
  // CFRU's second opponent, its form change and the LinkPartner's SetMonData (the same CFRU code shapes as on other builds)
  CFRU_LINK_SLIDE: 1,
  CFRU_OPP_B: { witness: { image: cfruOppB, what: "gTrainerBattleOpponent_B: the IWRAM halfword CFRU's LoadCorrectTrainerPicId (the first call of its OpponentHandleDrawTrainerPic, which FireRed's entry jumps to) reads with ldrh at every site" } },
  CFRU_FORM_CHANGE: { witness: { image: cfruFormChange, what: "CFRU's HandleFormChange: the bl of the routine CFRU's hook in SetPlayerMonData's form-change case jumps to" } },
  CFRU_LP_SET_MON: { witness: { image: cfruLinkPartnerSetMon, what: "FireRed's SetLinkPartnerMonData, kept by CFRU (its first 8 bytes and no CFRU hook in its span)" } },
  // the difficulty modes, the Exp. Share toggle and Radical Red's own CreateNPCTrainerParty
  RR_FLAG_MIN_GRINDING: { witness: { image: modeFlag(0x1032), what: 'Min Grinding: the flag the new-game scripts set and clear (Hardcore sets it too)' } },
  RR_FLAG_EASY: { witness: { image: modeFlag(0x1033), what: 'Easy mode: set and cleared by the new-game scripts' } },
  RR_FLAG_HARDCORE: { witness: { image: modeFlag(0x1034), what: 'Hardcore mode: set and cleared by the new-game scripts' } },
  RR_FLAG_RESTRICTED: { witness: { image: modeFlag(0x103C), what: 'Restricted mode: set and cleared by the new-game scripts' } },
  // each player's own (the RR_FLAG_ prefix keeps the flag out of the shared story, extStory below): lib/gamerules.lua shows SAVE again
  // to a player who is out of the bedroom with the flag still set
  RR_FLAG_NO_SAVE: { witness: { image: noSave('flag'), what: 'the START menu has no SAVE while it is set: set by the new-game questions, cleared by the step on the bedroom stairs' } },
  RR_NO_SAVE_GROUP: { witness: { image: noSave('group'), what: 'the map group of the bedroom, the one place where RR_FLAG_NO_SAVE has a reason to be set' } },
  RR_NO_SAVE_MAP: { witness: { image: noSave('map'), what: 'as RR_NO_SAVE_GROUP: its map number' } },
  RR_VAR_NO_SAVE_DONE: { witness: { image: noSave('var'), what: 'the var of that step, shared story up to 0.1.0-alpha.4: lib/reunite.lua compares it as they do when one of them is in the room' } },
  RR_FLAG_RESTRICT_PLAYER: { witness: { image: modeFlag(0x10BE), what: "the player's move and ability restrictions (Restricted and Hardcore set it)" } },
  // the randomizer menu's choices (the same script span; each flag is set by "has been set / turned on" and cleared by "toggled off",
  // read from the texts that follow the setflag / clearflag in the span)
  RR_FLAG_RANDOM_SPECIES: { witness: { image: modeFlag(0x940), what: 'Species Randomizer (encounters, trainers and gifts): set and cleared by the new-game scripts' } },
  RR_FLAG_RANDOM_SCALED: { witness: { image: modeFlag(0x93A), what: 'Scaled Randomizer (reasonable Pokemon for where the player is): set and cleared by the new-game scripts' } },
  RR_FLAG_RANDOM_LEARNSETS: { witness: { image: modeFlag(0x941), what: 'Learnset Randomizer: set and cleared by the new-game scripts' } },
  RR_FLAG_RANDOM_ABILITIES: { witness: { image: modeFlag(0x942), what: 'Ability Randomizer (the player\'s abilities): set and cleared by the new-game scripts' } },
  RR_FLAG_EXP_SHARE: { witness: { image: expShareFlag, what: "the Exp. Share key item's toggle (flag, off in a new game)" } },
  // the wild pair and the bag on CFRU
  BAG_PTR: { witness: { image: cfruBagPockets, what: "gBagPockets: the one EWRAM literal in CheckBagHasItem's body (CFRU's bag is five EWRAM arrays reached through it)" } },
  CFRU_PARTY_RANGE: { witness: { image: cfruPartyRange, what: "CFRU's party range loader: the first call of CFRU's HasNoMonsToSwitch (FireRed's entry veneer), whose first 8 bytes the stub replays" } },
  CFRU_TRYSPIKES: { witness: { image: cfruTrySpikes, what: "CFRU's command 0xB0 (trysetspikes): row 0xB0 of CFRU's command table, whose first 8 bytes the stub replays (its Toxic Debris branch can return without advancing)" } },
  CFRU_TRYSPIKES_R5: { witness: { image: cfruTrySpikesWord(2), what: "the word command 0xB0's ldr r5, [pc, #588] loads (the stub's replay loads it as a literal)" } },
  CFRU_TRYSPIKES_R3: { witness: { image: cfruTrySpikesWord(4), what: "the word command 0xB0's ldr r3, [pc, #588] loads (the stub's replay loads it as a literal)" } },
  CFRU_MEGA_USED: { witness: { image: cfruMegaUsed, what: "CFRU's check of a side's used Mega Evolution or Ultra Burst: the one function with its first 8 bytes (which the stub replays), GetBattlerSide, gNewBS, gBattleTypeFlags and the partner battle's bit" } },
  CFRU_MEGA_USED_R6: { witness: { image: cfruMegaUsedR6, what: "the word that check's ldr r6, [pc, #136] loads (GetBattlerSide; the stub's replay loads it as a literal)" } },
  CFRU_BT_PARTNER: { witness: { image: cfruPartnerFlag, what: "gBattleTypeFlags's bit of CFRU's battle beside a partner: the one that check's lsls r3, #9 tests" } },
  CFRU_PARTY_RANGE_R6: { witness: { image: cfruPartyRangeR6, what: "the word the party range loader's ldr r6, [pc, #172] loads (the stub's replay loads it as a literal)" } },
  // CFRU's wild pair stands battler 1 on enemy slot 0 and battler 3 on slot 3 (measured): after a capture the slave's lib/pair.lua
  // points both opponents' indexes at slot 0, as the stub's GAME_CATCH_INDEXES does on the master (patches/games/frlg.c)
  CATCH_INDEXES_BOTH: 1,
  CFRU_BALL_THROW: { witness: { image: cfruBallThrow, what: "CFRU's handleballthrow: row 0xEF of CFRU's command table (RunBattleScriptCommands' literal), whose first 8 bytes the stub replays" } },
  CFRU_BALL_SUCCESS: { witness: { image: cfruBallSuccess, what: "CFRU's BattleScript_SuccessBallThrow: the one script its handleballthrow loads that starts as FireRed's" } },
  CFRU_GIVE_CAUGHT: { witness: { image: cfruGiveCaught, what: "CFRU's givecaughtmon: row 0xF0 of CFRU's command table (push, bl, movs r4, r0: the stub replays them)" } },
  CFRU_DEX_FLAGS: { witness: { image: cfruDexFlags, what: "CFRU's trysetcaughtmondexflags: row 0xF1 of CFRU's command table (push, bl, ldr r3: the stub replays them)" } },
  CFRU_EXT_VARS: { witness: { image: cfruExtVars, what: "CFRU's array of the vars 0x5000..0x51FF (the helper its GetVarPointer calls first): lib/save.lua reads and writes the scene vars of Radical Red's story there" } },
  CFRU_EXT_FLAGS: { witness: { image: cfruExtFlags, what: "CFRU's array of the flags 0x900..0x18FF (its GetFlagPointer's): lib/save.lua's flag() reads Radical Red's Exp. Share flag 0x906 there" } },
  CFRU_ITEMS_GATE_BL: { witness: { image: cfruItemsGateBl, what: "the bl of the gate CFRU's code opens the B_ACTION_USE_ITEM case with (the stub's items_gate bl hook: the 'items in wild battles only' rule)" } },
  CFRU_ITEMS_GATE_FN: { witness: { image: (img) => { const at = cfruItemsGateBl(img); return typeof at === 'string' ? at : img.bl(at); }, what: "the gate function that bl calls (items_gate calls it unless the rule refuses)" } },
  ...CFRU_ALLY_CONSTS,
  ...CFRU_TAG_CONSTS,
  CFRU_SHARE_PASS_RET: { witness: { image: cfruSharePassRet, what: "the return address (Thumb bit set) of the Exp. Share pass's call to the party range loader in CFRU's getexp (the stub's party_range starts the pass's scan at the partner's half when the master's half has nothing to share with)" } },
  CFRU_SHARE_FLAG: { witness: { image: cfruShare, what: "CFRU getexp's Exp. Share pass: the pool word of FlagGet its FlagGet(0x906) loads (the stub's share_flag word hook: either player's share in the pair battle)" } },
  CFRU_SHARE_MON: { witness: { image: cfruShareMon, what: "CFRU getexp's per-Pokémon step: the pool word of GetMonData its one ldr r6 loads (the stub's share_mon word hook: a non-participant of the player whose share is off reads as an egg)" } },
  CFRU_EXP_XFER: { witness: { image: cfruExpXfer, what: "CFRU getexp's one pool word of PrepareBufferDataTransfer (the EXP update's transfer): the stub's exp_xfer word hook sends it to the master's battler 0" } },
  CFRU_CAUGHT_MON: { witness: { image: cfruCaughtMon, what: "the function CFRU's givecaughtmon and trysetcaughtmondexflags call first (the caught mon), which the stub's replays call" } },
  CFRU_DEX_FLAGS_R3: { witness: { image: cfruDexFlagsR3, what: "the word CFRU's trysetcaughtmondexflags' ldr r3 loads (the stub's replay loads it as a literal)" } },
  CFRU_GETEXP: { witness: { image: cfruGetexp, what: "CFRU's Cmd_getexp: row 0x23 of CFRU's command table, whose first 8 bytes the stub's lvl_getexp replays (KO counting, the receiver's choice)" } },
  CFRU_GETEXP_VAR: { witness: { image: cfruGetexpVar, what: "the EWRAM variable CFRU's Cmd_getexp loads in the 8 bytes the stub replays" } },
  CFRU_EXP_MAX_BL: { witness: { image: cfruExpMaxBl, what: "the bl of max(1, amount) at the end of CFRU's getexp's amount (the stub's cfru_exp bl hook: the pair's EXP rules)" } },
  CFRU_EXP_TRADED: { witness: { image: cfruTraded, what: "CFRU getexp's one pool word of IsTradedMon (the stub's cfru_traded word hook: traded relative to the owner)" } },
  MON_PLAIN: 1, GETEXP_CHOSEN_STATE: 4,
  // the PC as CFRU keeps it, read by lib/mon.lua (personality +0, OT id +4, nickname +8 as in a BoxPokemon, the species at +28)
  CFRU_PC_TABLE: { witness: { image: cfruPcOf('table'), what: "the table of box pointers CFRU's SendMonToPC reaches its boxes through" } },
  CFRU_PC_BOXES: { witness: { image: cfruPcOf('boxes'), what: "the boxes CFRU's SendMonToPC looks through" } },
  CFRU_PC_SLOTS: { witness: { image: cfruPcOf('slots'), what: "the places of a box CFRU's SendMonToPC looks through" } },
  CFRU_PC_SIZE: { witness: { image: cfruPcOf('size'), what: "the bytes of a record of CFRU's PC" } },
  CFRU_PC_SPECIES: 28,
  CFRU_PAYDAY_NEWBS: { witness: { image: cfruPaydayBs, what: "the EWRAM pointer to CFRU's dynamic battle struct that CFRU's givepaydaymoney reads the Pay Day uses from (one byte per party index at +0xF8, the Lua pair's Pay Day split reads it)" } },
  CFRU_PAYDAY_OFF: 0xF8,
  CFRU_SENT_IN_OFF: 0xD2, // the Exp. Share pass reads the participants' bits (one per party index) at +0xD2 of the same struct (CFRU_PAYDAY_NEWBS)
  CFRU_FORCE: { witness: { image: cfruForceSwitch, what: "CFRU's forcerandomswitch: row 0x8F of CFRU's command table, whose first 8 bytes the stub replays (the pair battle's Roar draws over the whole shared party)" } },
  CFRU_TRYFORCE: { witness: { image: cfruTryForce, what: "CFRU's TryDoForceSwitchOut: the function its forcerandomswitch calls twice (nonzero = go on and draw the replacement)" } },
  CFRU_GETBANK: { witness: { image: cfruGetBank, what: "CFRU's GetBankForBattleScript: the first call of its forcerandomswitch" } },
  CFRU_WILD_GEN: { witness: { image: cfruWildGen, what: "CFRU's TryGenerateWildMon: the callee of the land and water sites of CFRU's StandardWildEncounter (FireRed's entry veneer), whose first 8 bytes the stub replays" } },
  // the Final Duel on CFRU (measured): (1) CFRU turns a double battle into a single at battle
  // start when gEnemyParty has fewer than two usable Pokemon, and a link battle's gEnemyParty is filled by the party trade only later
  // (flags 0x2e/0x2a without, 0x2f/0x2b with a filled gEnemyParty): the stub's GAME_DUEL_PREPARE fills it with a copy of the player's
  // own party, which the trade overwrites; (2) the master leaves the battle on the non-link path (its gBattleTypeFlags are 0 by the time
  // SetBattleEndCallbacks runs), so it never sends the closing handshake nor closes its link: lib/pair.lua's end_duel sends the
  // handshake's command for it and the stub's GAME_DUEL_FINISH closes the link
  CFRU_DUEL: { witness: { fixed: 1, why: "CFRU's link battle: a double demoted when gEnemyParty is empty at battle start, the master's end without the link close (measured)" } },
  // Extreme+'s CHOOSEMOVE reply on CFRU (lib/aiplus_hook.lua): CFRU's own reply length (bytes 4..7 are the Mega, Ultra Burst,
  // Z-move and Dynamax requests CFRU's turn selection ORs into its side state), and the canMegaEvolve flag of the request, on which the
  // hook leaves the move choice to CFRU's AI (Extreme+ never chooses a Mega, a Z-move or a Max Move in this cut)
  CFRU_MOVE_REPLY: { witness: { image: cfruMoveReply, what: "the size CFRU's EmitMoveChosen (the callee of its OpponentHandleChooseMove that stores 0x21, 10 and calls PrepareBufferDataTransfer) hands over: [0x21, 10, slot, target, mega, ultra, z, dynamax]" } },
  CFRU_CMS_MEGA: { witness: { image: cfruMegaFlag, what: "canMegaEvolve's offset in the CHOOSEMOVE request (gBattleBufferA[battler]): 4 + the one adds of the ldr r2, [sp, #32] (&gBattleBufferA[active][4]) CFRU's OpponentHandleChooseMove tests before its Mega decision" } },
  CFRU_AI_SETUP: { witness: { image: cfruAiSetup, what: "CFRU's BattleAI_SetupAIData: the callee of `movs r0, #15; bl` in CFRU's OpponentHandleChooseMove and BattleAI_HandleItemUseBeforeAISetup, whose first 8 bytes the stub's ai_setup replays (each opponent of a pair battle with its own trainer's AI flags)" } },
  CFRU_NEW_BS: { witness: { image: cfruNewBs, what: "CFRU's gNewBS (the pointer to its own battle struct): the first pool word of the callasm of CFRU's BattleScript_FaintedMonEnd, reached from CFRU's HandleFaintedMonActions" } },
  CFRU_SWITCH_QUEUE: { witness: { image: cfruSwitchQueue, what: "the offset in CFRU's battle struct of its end-of-turn switch-in queue (a bit per battler), which that callasm clears for gBattlerFainted (the stub's pool_has_no_mons clears it for a pair battler with no replacement)" } },
  CFRU_FAINT_NONE_BL: { witness: { image: cfruFaintNoneBl, what: "the one bl to CFRU's HasNoMonsToSwitch in CFRU's HandleFaintedMonActions, which decides whether an absent battler gets its place back (the stub's faint_none bl hook: the shared team's rule)" } },
  CFRU_FAINT_AGAIN: { witness: { image: cfruFaintAgain, what: "the offset in CFRU's battle struct of the battlers (a bit each) whose fainted-mon script CFRU's HandleFaintedMonActions runs again at every later faint although they are absent (the stub's faint_none takes one with nobody left out)" } },
  // FireRed's gHitMarker (CFRU keeps it where FireRed has it): its HITMARKER_FAINTED bits (28-31) tell which battlers a
  // fainted-mon script still has to replace. The stub's pool_has_no_mons clears battler 2's in battler 0's pass when battler 0 has
  // nothing left, so battler 2's own pass takes its pick
  CFRU_HIT_MARKER: { witness: { pool: 'Cmd_checkteamslost', ref: 0x02023DD0, value: (w) => w }, ref: 0x02023DD0 },
  RR_CreateNPCTrainerParty: { witness: { image: cfruNpcParty, what: "Radical Red's CreateNPCTrainerParty(party, trainerId, firstTrainer, side), the four-argument builder BuildTrainerPartySetup calls" } },
};

export default {
  id: 'rr41', ref: 'fr0', closed: true, keep: true, target: 'Pokémon Radical Red 4.1',
  giftMarks: { base: 'bpre' }, // lua/data/rr41/giftmarks.lua (a private generator)
  // Oak's lab rival: the rival takes the third ball in both games, as in FireRed (the CFRU reference 'fr0' keeps 'own'). The hack's
  // own scripts were moved to 0x0904xxxx but its 30 rival compares (VAR_STARTER_MON == 0-2) still sit in FireRed's script area, so the
  // scan names that range. VAR_COOP_RIVAL is FireRed's 0x40C2 (extraConsts).
  story: { ...fr0.story, picks: { ...fr0.story.picks, rival: 'third', gate_value: 2, rival_from: 0x08160000, rival_to: 0x08170000, rival_sites: 30 } },
  code: 'BPRE', revision: 0,
  rom: { base: '41cb23d8dccc8ebd7c649cd8fbb58eeace6e2fdc', sha1: '964f951a0fdaf209e4ea1344883ef0d557bb3a80', crc32: 0xfba55dd8 },
  engine: fr0.engine,
  out: { dir: 'lua/data/rr41', header: 'lua/data/rr41/game_syms.h' },
  // ROM bytes the hack itself gets wrong, repaired at install (lib/romfix.lua; a private generator romfix.lua). Each: the pointer (4 bytes
  // at `at`, its original `orig`) is re-aimed at `to`; `ctx` is the bytes that identify what the pointer belongs to, `script` the
  // bytes `to` must start with. Revival Blessing (move 780, Gen 9) is the hack's own battle script for effect 168's chain entry
  // `jumpifhalfword gCurrentMove == 780`; its commands 0x76, 0xB4 and 0x82 consume 3 + 6 + 5 bytes where the script was written for
  // 4, so the game jumps to 0x0102023E. Metronome draws it about once in 800 uses. FireRed's own
  // BattleScript_ButItFailedAtkStringPpReduce (attackstring, ppreduce, pause, orbyte MOVE_RESULT_FAILED, resultmessage,
  // waitmessage, goto BattleScript_MoveEnd) makes the move fail the way any failed move does.
  romFixes: [{
    name: 'revival_blessing_script', at: 0x09006004, orig: 'ae600009', to: 0x081D7DF0,
    ctx: { at: 0x09005FFC, hex: '2a004a3d02020c03' },
    script: '0203392000' + '33cc3d020220' + '0f124000' + '284e691d08',
    why: "Revival Blessing's battle script (move 780) runs off its own end into 0x0102023E; the move now fails (\"But it failed!\")",
  }],
  layout, layoutCheck, pins: {
  // Kanto is kept and the map table is plain: FireRed's table with 43 groups, 41 group pointers unchanged
  gMapGroups: { at: 0x083526A8, data: true, witness: { inPlace: true, min: 38 } },
  gScriptCmdTable: { at: 0x0815F9B4, data: true, witness: { inPlace: true, min: 180 } },
  gSpecials: { at: 0x0815FD60, data: true, witness: { inPlace: true, min: 100 } },
  // Radical Red rewrote gTrainers' rows in place (GetSumOfEnemyPartyLevel still loads FireRed's 0x0823EAC8) and moved gSpeciesInfo to
  // 0x097B98EC, which every kept FireRed function loads; gText_BoxFull stays where FireRed has it
  gTrainers: { at: 0x0823EAC8, data: true, witness: { ldr: 'GetSumOfEnemyPartyLevel', off: 0xA } },
  gSpeciesInfo: { at: 0x097B98EC, data: true, witness: { ldr: 'BattleStartClearSetData', off: 0x172 } },
  // CFRU moved the item table (rows of 44 bytes: name at +0, id +14, price +16; row 1 is the Master Ball); the kept ItemId_Get* functions load the new base
  gItems: { at: 0x093C0000, data: true, witness: { ldr: 'ItemId_GetImportance', off: 6 } },
  // the Pokedex flag function, rewritten in place (its two SaveBlock pointer loads became absolute words); the kept GetSetPokedexFlag calls it
  DexScreen_GetSetPokedexFlag: { at: 0x08104AB0, witness: { bl: 'GetSetPokedexFlag', off: 0xC } },
  // CFRU moved the national-number table (u16 per species - 1); the kept SpeciesToNationalPokedexNum loads the new base
  sSpeciesToNationalPokedexNum: { at: 0x098218F0, data: true, moved: true, witness: { ldr: 'SpeciesToNationalPokedexNum', off: 10 } },
  // CFRU moved the species names (11-byte rows, row 1 is Bulbasaur); the kept GetSpeciesName loads the new base (its species
  // bound became nops). The route guide's gifts and the observation lines name RR's species through it
  gSpeciesNames: { at: 0x094042CC, data: true, moved: true, witness: { ldr: 'GetSpeciesName', off: 0x10 } },
  // Radical Red moved the wild headers (142 rows of FireRed's 20 bytes, ended by group 0xFF; FireRed's 0x083C9CB8 is wiped);
  // FireRed's GetCurrentMapWildMonHeaderId and the other 13 kept wild functions load the new base. The route guide's wild tables
  gWildMonHeaders: { at: 0x0872C984, data: true, moved: true, witness: { ldr: 'GetCurrentMapWildMonHeaderId', off: 4 } },
  // the map names stay in FireRed's place (Radical Red rewrote the words, not the pointer table); the kept GetMapName loads it
  sMapNames: { at: 0x083F1CAC, data: true, witness: { ldr: 'GetMapName', off: 0x2C } },
  // the kept ScrCmd_waitbuttonpress hands the script context CFRU's own wait (its pool word at +0x40 rewritten: A or B, or a
  // held key with a check of its own), so the native a script waits on is that one, not FireRed's. Screen sync tells a button wait by
  // it (lib/screen.lua)
  WaitForAorBPress: { at: 0x090C0EE8, moved: true, witness: { ldr: 'ScrCmd_waitbuttonpress', off: 0x22 } },
  // the prize table stays at FireRed's address (rows of { class, rate, u16 }, 4 bytes, ended by class 0xFF; the first row is the
  // gym leaders'); CFRU's prize code and the kept Cmd_getmoneyreward both load it through the ldr at +0xC4
  gTrainerMoneyTable: { at: 0x0824F220, data: true, witness: { ldr: 'Cmd_getmoneyreward', off: 0xC4 } },
  gText_BoxFull: { at: 0x08416631, data: true, witness: { ldr: 'BattleUseFunc_PokeBallEtc' } },
  // RR sweep (Puzzle Battle rows): CFRU moved the half-party picks (u8 slot + 1 each) out of FireRed's 0x0203B0D4 into its own EWRAM;
  // all 17 of FireRed's literal sites load the new address (CursorCB_Enter, ReducePlayerPartyToThree, ...), none the old one, and a
  // probe of the party menu saw the picks [1, 3] land there. The kept ClearSelectedPartyOrder holds it in its pool word (+0x10)
  gSelectedOrderFromParty: { at: 0x0203C750, data: true, moved: true, witness: { word: 'ClearSelectedPartyOrder', off: 0x10 } },
  // the saving message keeps FireRed's address but Radical Red rewrote its words (19 of 34 bytes: other letter cases), so kept-match
  // cannot vouch for the bytes; the save dialog's print callback still loads it
  gText_SavingDontTurnOff: { at: 0x081C5625, data: true, witness: { ldr: 'SaveDialogCB_PrintSavingDontTurnOffPower', off: 0x6 } },
  // the menu icons. CFRU moved gMonIconTable (a pointer per species to its 1,024-byte icon, then the palette's 32 bytes) and
  // gMonIconPaletteIndices (a byte per species, 0-2) into its own space and left FireRed's copies behind (kept-match used to take those for the
  // tables: stale pointers into wiped space). The palette table (3 real rows of { data, tag, pad }) stays at FireRed's place with one row repointed
  // (so kept-match cannot vouch for it). The kept FireRed functions load all three; the witnesses read the new words
  gMonIconTable: { at: 0x097FE6CC, data: true, moved: true, witness: { ldr: 'GetMonIconTiles' } },
  gMonIconPaletteIndices: { at: 0x097FE164, data: true, moved: true, witness: { ldr: 'SafeLoadMonIconPalette' } },
  gMonIconPaletteTable: { at: 0x083D4038, data: true, witness: { ldr: 'LoadMonIconPalettes' } },
}, consts, extraConsts, stubGuards, headerFields: {}, bagCheck: () => null, phaseOf, settledWhy, withheld,
  // the leaders' TMs, read off what runs after each gym's battle is won (the only time they are given): Lt. Surge (417),
  // Koga (324), Sabrina (441; 429 in Hardcore) and Clair, who leads the eighth gym (444), give other TMs than FireRed's.
  // In badge order, the Hardcore one last. leaderDefeat: Brock (map 6.2, local id 1, trainer 414) gives TM39 in the
  // continue script of his trainerbattle (the bench's LEADER_DEFEAT witnessed by a private generator)
  // the story state CFRU keeps in its own EWRAM arrays (CFRU_EXT_FLAGS: 0x900..0x18FF, CFRU_EXT_VARS: 0x5000..0x51FF); the policy
  // of that range is decided from the image's scripts (a private generator); the hack's own options (the RR_FLAG_* constants) stay per player
  // RR's own randomizer (ours stays off): both players take the host's switches and trainer ID
  storyTrainerTypes: true, // the story scan knows the hack's own trainerbattle types (the static sweep reads them)
  ownRandomizer: { flags: [0x940, 0x93A, 0x941, 0x942], why: "RR's species / scaled / learnset / ability randomizer follow these flags and the trainer ID" },
  // the hack's difficulty mode (the RR_FLAG_* options below) follows the host the same way, until the
  // guest's game has started. The ids are the RR_FLAG_* constants'
  ownMode: { flags: [0x1032, 0x1033, 0x1034, 0x103C, 0x10BE], vars: [], why: 'Min Grinding, Easy, Hardcore, Restricted and the restricted player: the master decides a pair battle' },
  // which ownMode flag is which, for dif_extreme_hack_hardest, chal_hack_restricted and fun_min_grinding_clear
  ownModeNames: { hardest: 0x1034, restricted: 0x103C, minGrinding: 0x1032, why: 'Hardcore is the hardest mode, then Restricted and Min Grinding (the RR_FLAG_* ids above)' },
  legendDex: LEGEND_CFRU,
  // the hack's own achievement rows, written to lua/data/rr41/achieve.lua by
  // tools/gen-achieve.mjs and read by lib/achieve.lua. Row fields: rule S|X|D (+ preset, unchanged, level), flags (names of flags.lua, all set),
  // mode (an own_mode_* name of symbols.lua), steady (mode read as the ledger kept it), rnd (the hack's randomizer was on), edge (fires on the
  // game clear), label (the event carries the hack mode). The two FireRed rows use FireRed's flag ids: a real run still has to confirm them
  achieve: {
    dex: [50, 100, 250, 500],
    rows: [
      { id: 'story_ss_ticket', group: 'St', shown: 'hidden', rule: 'S', flags: ['FLAG_GOT_SS_TICKET'] },
      { id: 'col_rods', group: 'Co', shown: 'visible', rule: 'S', flags: ['FLAG_GOT_OLD_ROD', 'FLAG_GOT_GOOD_ROD', 'FLAG_GOT_SUPER_ROD'] },
      { id: 'dif_extreme_hack_hardest', group: 'Di', shown: 'visible', rule: 'D', level: 'extreme', mode: 'hardest', edge: true, label: true },
      { id: 'chal_hack_randomlocke', group: 'Ch', shown: 'visible', rule: 'X', preset: 'nuzlocke', rnd: true, edge: true },
      { id: 'chal_hack_restricted', group: 'Ch', shown: 'visible', rule: 'X', unchanged: true, mode: 'restricted', edge: true },
      { id: 'fun_min_grinding_clear', group: 'Fu', shown: 'hidden', rule: 'S', mode: 'min_grinding', steady: true, edge: true },
    ],
  },
  extStory: { flags: { first: 0x900, count: 0x1000, own: ['RR_FLAG_'], exclude: [...[0x952, 0x953, 0x954].map((id) => ({ id, why: 'the Fighting Dojo\'s "already picked" flag and its balls\' own: each player picks for themselves (bpre\'s per-player dojo flags)' })), { id: 0x1043, why: 'Celadon\'s Pokémon Center: the hide flag its arrival script toggles for the aide; synced, a player alone was held at the door' }, { id: 0x900, why: 'the engine\'s own flag, read by 33 byte patterns and set by scripts around battles: synced, the first rival battle in Oak\'s lab never ended' }, { id: 0x915, why: 'set by 44 scripts and cleared by 11 around trainer battles, read by none: the engine\'s own battle toggle; synced, it kept a pair battle from ending' }, { id: 0x104E, why: 'set by 11 scripts right before a trainerbattle or a battle special and cleared by 10, checked by none, read by 7 literals of the engine: a battle toggle; synced, the two games ended a finished pair battle with it different (found by the story sweep)' }, { id: 0x90E, why: 'set by 32 scripts before a boss trainerbattle (15 of them right after 0x915), cleared and checked by none, read by 3 literals of the engine: a battle toggle; synced, the Whitney and Bugsy rows ended a finished pair battle with it different (found by the story sweep)' }, { id: 0x104F, why: 'set by 3 scripts right before a trainerbattle (the Cinnabar quiz and the like), cleared and checked by none, read by 2 literals of the engine: a battle toggle like 0x104E; synced, the two games ended a finished pair battle with it different (found by the story sweep)' }, { id: 0x926, why: 'set by 17 script commands and cleared by 11, checked by none, read by 5 literals of the engine: a battle toggle like 0x915; synced, the two games ended Archer and Ariana\'s Heatran battle with it different (found by the story sweep)' }, ...[
    [0x90F, 'the Hidden Ability asked for a Pokemon being bought'], [0x913, 'the shiny form asked for a Pokemon being bought'],
    [0x917, 'an egg move being taught'], [0x94F, 'the kind of Egg being handed over'], [0x103E, 'the kind of Egg being handed over'], [0x104A, 'the kind of Egg being handed over'],
    [0x91B, 'the Sandshrew race being run'], [0x1073, 'a place left only by its own way out'],
    [0x1042, 'a trial battle with a lent team'], [0x1048, 'a trial battle shown to its end'],
    [0x1065, 'a Normal streak of the battle house'], [0x1066, 'a Hardcore streak of the battle house'],
  ].map(([id, what]) => ({ id, why: `${what}: set and cleared around it by the scripts and read by the engine's code; synced, the one player's choice worked in the other's game too, and was lost when the other's script cleared it (found by reading, 0x913 seen in two games)` })), ...[0x902, 0x903, 0x909, 0x90B, 0x90C, 0x104B].map((id) => ({ id, once: true, why: 'one of the 28 flags the engine clears by itself after every battle (its list at 0x91476B0): no script clears it, so it looked like story; synced, the partner\'s next battle ran under it' })),
    { id: 0x1054, why: 'hides the follower placeholder (lid 20) in the Viridian PC; synced, a player taking his follower made the partner\'s game spawn a stray placeholder there' }, { id: 0x1055, why: '"a follower is out", read by the engine\'s map-load code to rebuild the follower; synced, the partner\'s next map change built a phantom follower (flags 0) from his own party lead that CFRU treats as blocking the Bike, Fly and Escape Rope' }] }, vars: { first: 0x5000, count: 0x200,
    // the bedroom stairs show SAVE again after the questions: as shared story the partner's step was this player's too, theirs never ran
    // and SAVE stayed hidden for the whole game. And the ground floor scenes of four Pokémon Centers on the first visit: an aide's gifts and talk, each player's own. As shared
    // story they held a player alone in Viridian's center without one step
    own: [{ id: NO_SAVE.var, why: 'the bedroom stairs: the step that gives the START menu its SAVE back' }, { id: 0x513B, why: 'Viridian: an aide\'s items' }, { id: 0x5128, why: 'Celadon: an egg' }, { id: 0x5149, why: 'Fuchsia: an egg' },
      { id: 0x513D, why: 'Indigo Plateau: the challenge rules' }] } },
  // Radical Red's own one-off wild encounters (a setwildbattle of a legendary or mythical species in an event script, e.g.
  // Victory Road 2F's Suicune) are unique legendaries too: their flags join the legend list. National numbers: the never-drawn list
  // of the randomizer below plus the Gen 9 Paradox "Treasures" the hack stages as one-offs (Gouging Fire, Raging Bolt, Iron Boulder,
  // Iron Crown); the species id maps to its number through the same table the randomizer reads
  wildLegend: { national: 0x098218F0, dex: [...LEGEND_CFRU, 772, 773, 793, 794, 795, 796, 797, 798, 799, 803, 804, 805, 806, 808, 809, 888, 889, 890, 891, 892, 893, 894,
    895, 896, 897, 898, 905, 1001, 1002, 1003, 1004, 1007, 1008, 1009, 1010, 1014, 1015, 1016, 1017, 1020, 1021, 1022, 1023, 1024, 1025] },
  imageTrainers: true, // the hack's own trainers have no FireRed row: without one a player alone could battle them
  // the hack's bosses that talk before the battle: the four League rooms and Giovanni (one trainer per difficulty, so FireRed's id is
  // never there), then its own people of the routes. Each flag is the one the script sets on winning
  imageBosses: { '1.75:o0': 0x4B8, '1.76:o0': 0x4B9, '1.77:o0': 0x4BA, '1.78:o0': 0x4BB, '5.1:o7': 0x827, '1.73:o17': 0x1024, '1.95:o9': 0x93D,
    '1.97:o20': 0x93E, '1.124:o4': 0x1053, '3.26:o16': 0x102C, '3.29:o14': 0x933, '3.33:o15': 0x102F, '3.38:o13': 0x96C, '3.44:o13': 0x931,
    '3.45:o29': 0x1019, '8.2:o6': 0x1003, '10.19:o4': 0x102E, '10.19:o5': 0x102E, '12.1:o2': 0x96E },
  legendAnyStart: true, // the one-time table pairs a legendary by its done flag even when the image's script starts with other commands
  // ownChoice: Oak's lab's three (FireRed's ids) and the Fighting Dojo's two Tauros (the givemon of its ball scripts,
  // checked by layoutCheck), each player's own pick, never sent to the partner
  gifts: { ownChoice: [1, 7, 4, 1235, 1240], leaderTm: [327, 291, 417, 307, 324, 441, 326, 444, 429], leaderDefeat: { group: 6, map: 2, lid: 1, lenient: true } },
  picks: [{
    what: "Radical Red's own Oak's lab ball scripts (Bulbasaur, Squirtle, Charmander)", selVar: 0x4001, doneVar: 0x4055, doneValue: 3,
    roots: [[0x0904FA29, 0], [0x0904FA6D, 1], [0x0904FAB1, 2]],
    confirm: [[0x0904FDFA, 0x0904FE19], [0x0904FE19, 0x0904FE38], [0x0904FE38, 0x0904FE57]],
    park: [[0x0904FEF1, 0x0904FF00], [0x0904FF00, 0x0904FF0F], [0x0904FF0F, 0x0904FF1E]],
  }, {
    // the Fighting Dojo: Radical Red rewrote both ball scripts (map 14.2, local
    // ids 6 at (5,3) and 7 at (7,3), FireRed's Hitmonlee and Hitmonchan places). Each tests flag 0x952 (already taken), shows its
    // Pokemon (species 1235 and 1240), asks with callstd 5 and on YES gives it, plays the fanfare, says so, waits for the fanfare,
    // removes its ball and sets 0x952 plus its own flag (0x953, 0x954). No index var and no nickname prompt: the confirm range is
    // the root itself and the park is the "received" stretch, from after the givemon to the setflag 0x952. The flags are CFRU's own
    // (0x900 and up), so the reference's rows on 0x0278 never pair: the roots take them (rows)
    what: "Radical Red's own Fighting Dojo ball scripts", ref: 0x0816EC00, doneFlag: 0x952,
    roots: [[0x09054F04, 0], [0x09054EA6, 1]],
    confirm: [[0x09054F04, 0x09054F30, 0], [0x09054EA6, 0x09054ED2, 1]],
    park: [[0x09054F4A, 0x09054F5A], [0x09054EEC, 0x09054EFC]],
    rows: ['SaffronCity_Dojo_EventScript_HitmonleeBall', 'SaffronCity_Dojo_EventScript_HitmonchanBall'],
  }],
  // the tweaks: lib/tweaks.lua on FireRed's code sites (tweakSites above) and the item prices (gItems, FireRed's 44-byte row);
  // everything that reads a CFRU table not yet located is refused with its reason (data/roms.lua lacks them)
  tweaksLight: {
    rate: { div: 1600, orig: [0x21C8, 0x00C9] },
    // the wild tables by the hour. CFRU's GetCurrentMapWildMonHeader looks the map up here first and falls back to gWildMonHeaders, per
    // map and per kind (land, water, rods, rock), only where the table of the hour has none: for these 83 maps FireRed's table is
    // read at no hour. 17:00 to 03:59 the first, 04:00 to 16:59 the second. Its swarm table is empty (length 0 at 0x09166424)
    // clock: the lookup takes the first table when either of two functions says so (night: 20:00 to 03:59; evening: 17:00 to 19:59) and
    // else the second. Both read one byte, the hour of CFRU's gClock (0x03005EA0 + 6), which the game refreshes from the cartridge's
    // clock once a second (0x090B8A30; VAR 0x5132 forces 8, 1 or 18). The generator runs both for every hour
    wildMore: { fn: 0x090C3550, size: 0xBC, tables: [[0x09166428, 'evening and night'], [0x09166AB8, 'morning and day']],
      clock: { hour: 0x03005EA6, first: [0x0908CC04, 0x0908CFDC] } },
    add: [
      { at: 0x08046340, orig: 0x0600, key: 'egg_hatch', map: { 200: 0x0640 }, what: 'TryProduceOrHatchEgg+0x7c' },
      { at: 0x08046342, orig: 0x0E00, key: 'egg_hatch', map: { 200: 0x0E40 }, what: 'TryProduceOrHatchEgg+0x7e' },
      { at: 0x08046344, orig: 0x28FF, key: 'egg_hatch', map: { 200: 0x287F }, what: 'TryProduceOrHatchEgg+0x80' },
      // CFRU's GetAIFlags (the callee of BattleAI_SetupAIData, 0x090C77B0) answers `movs r0, #7; lsls r3, r3, #28; bmi` for
      // every trainer battle (flag 0x08000000 of its battle-type word) before it reads gTrainers[...].aiFlags, so Radical Red's table
      // never decides the AI. The bmi at +0x8C is the one branch to that fixed 7; a nop (movs r8, r8) lets the battle fall into the table
      // read, which lib/tweaks.lua writes for ai_level only while a level is not original (key ai_table, derived there)
      { at: 0x090C783C, orig: 0xD4C8, key: 'ai_table', map: { on: 0x46C0 }, what: "GetAIFlags+0x8C: the bmi to the fixed 7 of a trainer battle" },
    ],
    // 750 rows: the last row whose id (+14) is its index is 749; the price (+16) is a u16; the backup block is 0x1800 (1500 bytes)
    // gTrainers: 743 rows of 40 bytes, FireRed's count; row 743 is already other data (read in this image)
    trainers: 743,
    // the route guide's bounds (no randomizer block carries them here): FireRed's 43 map groups (gMapGroups unmoved, read
    // again by the generator), FireRed's item-ball graphics 92 (K.OBJ_EVENT_GFX_ITEM_BALL), the 1376 species rows (species.n)
    guide: { groups: 43, itemGfx: 92, species: 1376 },
    items: { base: 0x093C0000, bytes: 44, id: 14, price: 16, n: 750, backup: 0x1800 },
    // gSpeciesInfo's rows 0..1375 are species (row 1376 on is other data: pointers, 0xFF00); the catch rate is byte 8; the backup
    // is clear of the other tweaks' blocks (trainer_ai ends at 0x2AE7, MARK is 0x1F00-0x1FFF)
    // the strongest Pokemon of each leader's party (party pointer +36, size +32, 16-byte mons with the level at +2; read in this image), in
    // FireRed's order and raised to a running maximum: the badge order of the story comes from the story, so a cap never drops when a later leader is weaker
    // (Koga 68 before Sabrina 58, Giovanni's row 350 is FireRed's own 50); the ninth entry (after eight badges) repeats the last
    boss: { ids: LEADER_IDS, party: 36, n: 32, mon: 16, lvl: 2 },
    species: { base: 0x097B98EC, bytes: 0x1C, at: 8, n: 1376, backup: 0x3000 },
    // wild_level / wild_scaled write the level bytes of gWildMonHeaders and of the two tables by the hour (wildMore): 4533 slots, 9066
    // bytes of originals, more than lib/tweaks.lua's block at 0x0800 (which lies over rnd_evos here). They take the free run behind
    // trainer_ai's block, which moves down from 0xB200 to make room (0xAB00..0xB69B; wild_level 0xB700..0xDA69; the siblings' pages
    // start at 0xE000). The app does not offer the two rules yet (data/roms.lua lacks them): no check in the game has proven them
    backup: { wild: 0xB700, ai: 0xAB00 },
    off: {
      trade_evo: "the evolution table gEvolutionTable is CFRU's own and not located yet",
      hm_forget: "IsHMMove2 and IsMoveHm are CFRU's own code in Radical Red (thunks), not FireRed's",
      tm_reusable: "Task_LearnedMove was rewritten by CFRU: FireRed's site is not there",
      own_autorun: "PlayerNotOnBikeMoving is CFRU's own code in Radical Red (a thunk)",
      safari_balls: "EnterSafariMode is CFRU's own code in Radical Red (a thunk)",
      safari_steps: "EnterSafariMode is CFRU's own code in Radical Red (a thunk)",
      candy_cap: "PokemonUseItemEffects was rewritten by CFRU at the Rare Candy check",
      clause_ohko: "Radical Red has no one-hit KO move (no EFFECT_OHKO row in its move table: Horn Drill, Guillotine and Sheer Cold are 1-power hits) and FireRed's Cmd_tryKO, where the clause writes, is not run (CFRU's own tryKO)",
      exp_share: "Radical Red's battle runs CFRU's own getexp (entry 0x23 of its battle script commands' table), not FireRed's Cmd_getexp where the \"none\" value writes; the held Exp. Share and the per-player share stay CFRU's own",
      evs: "the EV gain sites (MonGainEVs) are not the code Radical Red runs: forced to \"none\" the EV bytes did not change; EVs are gained as in the original game",
      egg_hatch: "the egg cycle sites (GetEggCyclesToSubtract) do not speed up hatching on Radical Red: the egg-hatch probe dropped 1 cycle at 100 % and at 200 %",
    },
    // the mod's randomizer on CFRU's tables, offered beside the hack's own (rnd_ours,
    // "one active": lib/randomizer.lua GATED, lib/coop.lua clears the own_rnd flags while ours is on). The hack's own randomizer
    // stays the default: every option needs rnd_ours "on" here, and data/roms.lua still lacks them.
    // Each value is read again in this image by a private generator (the witnesses next to each line there).
    rnd: {
      // gSpeciesInfo rows 0..1375 (species.n above); gTrainers 743 rows of FireRed's 40 bytes; FireRed's 43 map groups and item-ball
      // graphics 92; the last item row 749 (items.n - 1); FireRed's key-item pocket 2
      species: 1376, groups: 43, itemGfx: 92, itemMax: 749, keyPocket: 2,
      // the lab's balls in the order of the sites' triplets: Grass, Water, Fire (Bulbasaur, Squirtle, Charmander, then each region's row)
      starterTypes: [12, 11, 10],
      // Radical Red's starters are no FireRed ball script (those at 0x08169BAB are not referenced): each choice is `setvar 0x5124 species`
      // (16 24 51 ss ss) followed by `bufferspeciesname STR_VAR_2, species` (7D 01 ss ss), the lab's text that names it. 27 sites: the
      // three Kanto balls, then eight regions' rows of three. Both halfwords of a site are the starter of its slot
      starterVar: 0x5124, starterSites: 27,
      // the rival's lines (species 1-9) in the trainers of FireRed's rival classes, the starter weak to the player's (FireRed's own rule)
      rival: { classes: [81, 89, 90], slots: [1, 1, 1, 3, 3, 3, 2, 2, 2] },
      // CFRU's own evolution table (0x097CD9B0, settled above): 16 entries of { u16 method, param, target, 0 } per species; method 254
      // is a mega evolution (left as it is: the form belongs to its species), 0 no entry
      evo: { base: 0x097CD9B0, per: 16, bytes: 8, skip: [254] },
      // the national number of species id s at (s - 1) * 2 (sSpeciesToNationalPokedexNum): the base forms (the first id of each number)
      // make the draw pool; the forms and megas after them keep their number and stay out of it
      national: 0x098218F0,
      // the level-up lists (CFRU's pointer table, a pointer per species to { u16 move, u8 level } until level 0xFF): read, not written
      // (rnd_moves is absent), to give a replaced trainer Pokémon with hand-written moves its own; the backup of those moves (767
      // Pokémon x 4 x u16 = 6136 bytes) has an offset of its own
      learnsets: 0x0980175C, trainerMovesBackup: 0xE600,
      // the draw's types: CFRU keeps FireRed's 0-17 (9 is ???) and adds Fairy 23
      types: [0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17, 23],
      // abilities (u8 at +22 and +23; the hidden one at +26 is left as it is): the draw takes the ids real species hold, but Wonder
      // Guard (Emerald's own rule) and the abilities that change a species' form or need its own data (Radical Red's ids, read in its
      // ability names at 0x090E32C0: Gulp Missile 35, As One 73 and 77, Hunger Switch 76, Zen Mode 155, Battle Bond 156, Disguise 159,
      // Power Construct 165, Schooling 168, Shields Down 170, Multitype 180, Stance Change 211, Ice Face 250)
      abilityNames: 0x090E32C0,
      abilityBan: [25, 35, 73, 76, 77, 155, 156, 159, 165, 168, 170, 180, 211, 250],
      // never drawn: the legendaries and mythicals (national numbers: the achievements' list plus Type: Null, Silvally, the Ultra Beasts,
      // Meltan, Melmetal, Galar's and Paldea's) and Shedinja (303, as on Emerald)
      legendDex: [...LEGEND_CFRU, 772, 773, 793, 794, 795, 796, 797, 798, 799, 803, 804, 805, 806, 808, 809, 888, 889, 890, 891, 892, 893, 894,
        895, 896, 897, 898, 905, 1001, 1002, 1003, 1004, 1007, 1008, 1009, 1010, 1014, 1015, 1016, 1017, 1024, 1025],
      // backups (lib/tweaks.lua; the free blocks of.md's rr41 row: money 0x0200, prices 0x1800, MARK 0x1F00,
      // trainer levels 0x2000, catch 0x3000, trainer_ai 0xB200, the siblings' pages 0xE000): each table in 0x100 blocks of its own
      backup: { rnd_starters: 0x0000, rnd_evos: 0x0800, rnd_types: 0x3600, rnd_abilities: 0x4100, rnd_stats: 0x4C00,
        rnd_trainers: 0x6D00, rnd_wild: 0x8000, rnd_items: 0xA400 }, // rnd_wild: 4533 slots with the two tables by the hour (wildMore)
      // the options CFRU's tables do not carry for the mod (lib/randomizer.lua ABSENT: forced off here, coop.off_here() lists them)
      absent: {
        rnd_moves: "Radical Red's level-up lists (CFRU's pointer table at 0x0980175C, 3-byte entries) hold 18429 moves: their originals need 36.9 KB, more than the free backup blocks",
        rnd_tms: "CFRU's TM and tutor compatibility is not FireRed's u64 per species and its layout is not measured",
        rnd_start_moves: "it edits the level-up lists (rnd_moves), absent here",
        rnd_ban_moves: "it edits the level-up lists (rnd_moves), absent here",
        rnd_metronome: "it edits the level-up lists (rnd_moves), absent here",
        rnd_tm_moves: "the TMs' moves are CFRU's own table (IsMoveHm is a thunk) and are not measured",
        rnd_statics: "Radical Red's gifts and static encounters are its own scripts (CFRU), not FireRed's sites",
        rnd_evolved: "Radical Red's trainers, levels and evolution table are its own (CFRU): the mod does not evolve its teams",
        starter_1: "Radical Red has its own starter screen and its own randomizer: the mod does not choose its starters",
        starter_2: "Radical Red has its own starter screen and its own randomizer: the mod does not choose its starters",
        starter_3: "Radical Red has its own starter screen and its own randomizer: the mod does not choose its starters",
        rnd_shops: "Radical Red's marts are CFRU's own (pokemart lists not measured)",
        rnd_trades: "Radical Red's in-game trades are not measured (CFRU's trade table)",
      },
    },
  },
  tweakSites, tweakSitesDefault: { phase: 'none', why: 'not a FireRed tweak site' },
  // the trainer pairings (a private generator): FireRed's rule over the image's own battles and trainer tables; struct Trainer is
  // pret FireRed's 40-byte row (CFRU's include/battle.h, reference only)
  // Clair's class is not the leaders', so she is listed to go alone as they do; SOLO is paired with nobody. readScripts: the
  // scripts also say who is never paired (a private generator); trainerFlags is FireRed's TRAINER_FLAGS_START
  pairs: { ...bpre.pairs, leaderIds: [CLAIR], solo: SOLO, readScripts: { trainerFlags: 0x500 }, money: { table: 'gTrainerMoneyTable', via: 'Cmd_getmoneyreward', scan: 0x1C4, stride: 4 } },
  // (tools/trainer-cats.mjs): the Custom difficulty categories. The class names are pokefirered's constants by number (the
  // hack keeps FireRed's class numbering for these); the grunts (TEAM_ROCKET, TEAM_AQUA/MAGMA rows named Owen, Logan, Thug) stay route
  // trainers: the evil category is "admins and bosses". 69 is a TEAM_AQUA row that is Giovanni (Cerulean Cave). CFRU's rematch
  // battles re-fight the one-time ids, so "post" is a list: 735-741 are the Elite Four and Champion second round (pokefirered's
  // TRAINER_ELITE_FOUR_*_2 and TRAINER_CHAMPION_REMATCH_*).
  cats: {
    classes: {
      leader: ['TRAINER_CLASS_LEADER'], elite: ['TRAINER_CLASS_ELITE_FOUR'], champion: ['TRAINER_CLASS_CHAMPION'],
      rival: ['TRAINER_CLASS_RIVAL_EARLY', 'TRAINER_CLASS_RIVAL_LATE'],
      evil: ['TRAINER_CLASS_BOSS', 'TRAINER_CLASS_AQUA_LEADER', 'TRAINER_CLASS_MAGMA_LEADER', 'TRAINER_CLASS_AQUA_ADMIN', 'TRAINER_CLASS_MAGMA_ADMIN'],
    },
    // Lance's two rows (86, 87: the two variants the room fights) have a class of their own; 413, FireRed's row, is not fought
    ids: { leader: [CLAIR], elite: [86, 87], evil: [69, 350], post: [735, 736, 737, 738, 739, 740, 741] },
    expect: { leader: 8, elite: 4, champion: 1 },
  },
  trainer: { bytes: 0x28, flags: 0, cls: 1, double: 0x18, n: 0x20, party: 0x24 },
  trainerMon: { bytes: [8, 16, 8, 16], species: 4, lvl: 2 },
  trainerTypes: {
    10: { name: 'TRAINER_BATTLE_MULTI', n: 3.5, script: -1 },
    11: { name: 'TRAINER_BATTLE_TWO_OPPONENTS', n: 7, script: -1 },
    12: { name: 'TRAINER_BATTLE_TAG', n: 2, script: -1 },
    13: { name: 'TRAINER_BATTLE_SINGLE_SCALED', as: 'TRAINER_BATTLE_SINGLE', n: 2, script: -1 },
    14: { name: 'TRAINER_BATTLE_DOUBLE_SCALED', as: 'TRAINER_BATTLE_DOUBLE', n: 3, script: -1 },
    15: { name: 'TRAINER_BATTLE_SINGLE_NO_INTRO_TEXT_SCALED', as: 'TRAINER_BATTLE_SINGLE_NO_INTRO_TEXT', n: 1, script: -1 },
    16: { name: 'TRAINER_BATTLE_REMATCH_TWO_OPPONENTS', n: 7, script: -1, rematch: true },
  },
  veneer: 'LinkTestScreen',
  modVarSpans: { VAR_COOP_CHEAT_LOG: 7 },
  storyTables: ['gScriptCmdTable', 'gSpecials', 'gMapGroups'],
  storyFns: ['VarGet', 'VarSet', 'GetVarPointer'],
  // CFRU's changes, read from the image on every run (tools/cfru-data.mjs -> lua/data/rr41/cfru.lua), Radical Red's values:
  // the EXP literal and bank site of atk23_getexp (0x090946ED), the reverts EndOfBattleThings (0x09090751) calls, the entry hooks the stub
  // wraps (the common set minus CreateNPCTrainerParty, plus Intro_WaitForShinyAnimAndHealthbox), the second veneer area
  cfru: {
    literal: { at: 0x090948F4, word: 0x0E080982, cleared: 0x0E080980 },
    bankSite: { at: 0x09094C00, bytes: 'cf4b1b680340' },
    reverts: { FormsRevert: 0x09099F45, MegaRevert: 0x090A951D, GigantamaxRevert: 0x0908D669, EndOfBattleThings: 0x09090751, UpdateBurmy: 0x09099CDD },
    hooks: {
      GetTrainerBattleTransition: 0x0906EE71, GetBattleBGM: 0x0906EC61, ScriptGiveMon: 0x0907767D,
      OpponentHandleDrawTrainerPic: 0x090687D1, OpponentHandleTrainerSlide: 0x09068915, HandleEndTurn_BattleWon: 0x09090125,
      HandleEndTurn_BattleLost: 0x09090B63, HandleInputChooseAction: 0x090A9EA1, HandleInputChooseMove: 0x090AB8B9,
      IsMultiBattle: 0x090AD5BD, CalculateMonStats: 0x090788FD, Intro_WaitForShinyAnimAndHealthbox: 0x09044513,
    },
    veneerArea: { at: 0x09380000, bytes: 0x100 },
    followerState: { at: 0x0203B818, minUses: 40 }, // CFRU's gFollowerState (79 / 63 aligned literals measured in the image)
    stub: {
      forward: {
        pool_has_no_mons: 'HasNoMonsToSwitch', show_intro_text: 'BufferStringBattle', ball_task: 'AnimTask_ThrowBall',
        catch_dexinfo: 'Cmd_displaydexinfo', ai_switch: 'AI_TrySwitchOrUseItem', opp_choose_mon: 'OpponentHandleChoosePokemon',
        pic_draw_opp: 'OpponentHandleDrawTrainerPic', pic_slide_opp: 'OpponentHandleTrainerSlide',
        opp_intro_wait: 'Intro_WaitForShinyAnimAndHealthbox',
      },
      retarget: { wild_gen_land: 'CFRU_WILD_GEN', wild_ball: 'CFRU_BALL_THROW', catch_give: 'CFRU_GIVE_CAUGHT', catch_dex: 'CFRU_DEX_FLAGS', pool_force_switch: 'CFRU_FORCE', lvl_getexp: 'CFRU_GETEXP',
        ai_setup: 'CFRU_AI_SETUP' },
      // hooks on the hack's own functions (an image constant each), appended after the reference's rows
      extraAt: { party_range: 'CFRU_PARTY_RANGE', tryspikes_guard: 'CFRU_TRYSPIKES', mega_used: 'CFRU_MEGA_USED' },
      // a word hook on a pool word of the hack's getexp (an image constant), the callee a reference function
      // a bl hook on a call of getexp (cfru.stub.extraBl: hook -> the image constant of the bl)
      extraBl: { cfru_exp: 'CFRU_EXP_MAX_BL', items_gate: { at: 'CFRU_ITEMS_GATE_BL', alone: true },
        ally_tag: { at: 'CFRU_ALLY_TAG_BL', alone: true }, ally_name: { at: 'CFRU_ALLY_NAME_BL', alone: true },
        intro_tag: { at: 'CFRU_INTRO_TAG_BL', alone: true }, sendout_tag: { at: 'CFRU_SENDOUT_TAG_BL', alone: true },
        faint_none: { at: 'CFRU_FAINT_NONE_BL', alone: true } },
      extraWord: { cfru_traded: { at: 'CFRU_EXP_TRADED', fn: 'IsTradedMon', anyLoads: true }, exp_xfer: { at: 'CFRU_EXP_XFER', fn: 'PrepareBufferDataTransfer' }, share_flag: { at: 'CFRU_SHARE_FLAG', fn: 'FlagGet' },
        share_mon: { at: 'CFRU_SHARE_MON', fn: 'GetMonData3' } },
      moves: { pair_trainer_battle: 0x090B1308, ball_anim: 0x0907DA40 },
      extra: { link_opp_exec_completed: 'LinkOpponentBufferExecCompleted', lp_set_mon: 'SetLinkPartnerMonData', bs_pop: 'BattleScriptPop', link_opp_slide: 'LinkOpponentHandleTrainerSlide' },
      expFn: 0x090946EC,
    },
  },
  mapTable: { addr: 0x083526A8, key: 0 },
  // the roots whose decode stops on bytes the tables do not know (tools/story-classify.mjs fails on one not listed here)
  frlgArt: true, // FireRed's small Red and Leaf, found again in the moved tables (a private generator)
  storyStrays: {
    0x08000000: "Viridian Forest's NPC points at the ROM header (an unused placeholder, not a script): it reads no flag and sets none",
  },
};
