#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Writes lua/data/storyside.lua: the places of Emerald's own code that read gSaveBlock2Ptr->playerGender to decide something of
// the STORY (which house is home, who the rival is, which branch a script takes). lua/lib/story_side.lua turns each of those
// one-byte loads towards a byte of its own, so a player keeps their character and two players share one story.
//
//   node tools/gen-story-sides.mjs <Emerald US rom> [--pret <dir>] [--check]
//
// The other languages are not listed address by address: a place is found in them by the shape of the code around it (a hash of
// the halfwords with every address masked, and which of the places of that shape it is, in ROM order). No ROM bytes are written.
import { readFileSync, writeFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const args = process.argv.slice(2);
const check = args.includes('--check');
const opt = (n, d) => (args.includes(n) ? args[args.indexOf(n) + 1] : d);
const pret = opt('--pret', process.env.PRET_DIR ?? join(process.env.HOME ?? '', '.cache/pret'));
const rom = readFileSync(args[0]);
if (createHash('sha1').update(rom).digest('hex') !== 'f3ae088181bf583e55daf962a92bb46f4f1d07b7') throw new Error('not Emerald US rev0');

export const STORY = [
  'ScrCmd_checkplayergender', // the map scripts (the maps of OWN_MAPS read the own one, lib/story_side.lua)
  'ExpandPlaceholder_RivalName', // {RIVAL} in every text
  'GetRivalSonDaughterString', // the rival is their parents' daughter or son
  'GameClear', // the home one wakes up in after the credits
  'CB_ExitFlyMap', // flying home
  'PlayerPC_TurnOff', // the script of one's own room
  'CheckForPlayersHouseNews', // the television of one's own house
  'GetMomOrDadStringForTVMessage',
  'MatchCall_GetEnabled_Rival', // whose calls the Match Call has
];
const CODE = 0x200000; // Emerald's code is well inside the first 2 MiB
const BACK = 16, FORTH = 10; // bytes of the window before and after the load
const LDRB8 = (h) => (h & 0xffc0) === (0x7800 | (8 << 6)); // ldrb rD, [rN, #8]

const mask = (h) => ((h & 0xf000) === 0xf000 ? 0xf000 : (h & 0xf800) === 0x4800 ? h & 0xff00 : h);
function hash(at, before, after) {
  let x = 0x811c9dc5;
  for (let o = at - before; o < at + after; o += 2) {
    const h = mask(rom.readUInt16LE(o));
    for (const b of [h & 0xff, h >> 8]) x = Math.imul(x ^ b, 0x01000193) >>> 0;
  }
  return x;
}

const syms = new Map();
for (const line of readFileSync(join(pret, 'symbols/pokeemerald.sym'), 'utf8').split('\n')) {
  const [addr, , size, name] = line.split(' ');
  if (name) syms.set(name, [parseInt(addr, 16) - 0x08000000, parseInt(size, 16)]);
}

const sites = STORY.map((name) => {
  const [from, size] = syms.get(name) ?? [];
  if (from === undefined) throw new Error(`no symbol ${name}`);
  const found = [], pools = [];
  for (let o = from; o < from + size; o += 2) {
    const h = rom.readUInt16LE(o);
    if (LDRB8(h)) found.push(o);
    if ((h & 0xf800) === 0x4800) pools.push(((o + 4) & ~3) + 4 * (h & 0xff));
  }
  if (found.length !== 1) throw new Error(`${name}: ${found.length} loads of the gender (expected 1)`);
  const at = found[0], hw = rom.readUInt16LE(at);
  const before = Math.min(BACK, at - from);
  const after = Math.min(FORTH, ...pools.filter((p) => p > at).map((p) => p - at)); // a literal pool differs between languages
  const want = hash(at, before, after);
  const same = [];
  for (let o = before; o < CODE; o += 2) if (rom.readUInt16LE(o) === hw && hash(o, before, after) === want) same.push(o);
  return { name, at: at + 0x08000000, hw, before, after, hash: want, count: same.length, nth: same.indexOf(at) + 1 };
});

const groups = JSON.parse(readFileSync(join(pret, 'master/data/maps/map_groups.json'), 'utf8'));
// The maps whose scripts read the gender only to draw the player: the player's own character stands on them
const OWN_MAPS = [
  'BattleFrontier_BattleTowerMultiCorridor', 'BattleFrontier_BattleTowerMultiBattleRoom', 'BattleFrontier_BattleDomeBattleRoom',
  'BattleFrontier_BattlePalaceBattleRoom', 'BattleFrontier_BattleFactoryBattleRoom', 'BattleFrontier_BattleArenaBattleRoom',
  'SlateportCity_BattleTentBattleRoom', 'FallarborTown_BattleTentBattleRoom', 'VerdanturfTown_BattleTentBattleRoom', 'ContestHall',
  'SouthernIsland_Interior',
];
const maps = OWN_MAPS.map((m) => {
  for (const [g, group] of groups.group_order.entries()) {
    const n = groups[group].indexOf(m);
    if (n >= 0) return { m, g, n };
  }
  throw new Error(`no map ${m}`);
});

const h = (v, w = 8) => '0x' + v.toString(16).toUpperCase().padStart(w, '0');
const text = `-- SPDX-License-Identifier: GPL-3.0-or-later

-- Emerald's reads of the player's gender that decide the story (lib/story_side.lua). Addresses and hashes are of the US ROM; the
-- other languages are found by the hash and the ordinal. GENERATED by tools/gen-story-sides.mjs; do not edit by hand.
return {
  code = ${h(CODE, 6)},
  -- at: the load of the gender; hw: that halfword; before, after: the window hashed; nth of count places of that shape
  sites = {
${sites.map((s) => `    { name = "${s.name}", at = ${h(s.at)}, hw = ${h(s.hw, 4)}, before = ${s.before}, after = ${s.after}, hash = ${h(s.hash)}, nth = ${s.nth}, count = ${s.count} },`).join('\n')}
  },
  -- maps (group * 256 + number) whose scripts draw the player: there the story's byte holds the player's own gender
  own_maps = {
${maps.map((x) => `    [${x.g * 256 + x.n}] = true, -- ${x.m}`).join('\n')}
  },
}
`;
const out = join(root, 'lua/data/storyside.lua');
if (check) {
  if (readFileSync(out, 'utf8').replace(/\r/g, '') !== text) { console.error('lua/data/storyside.lua is out of date'); process.exit(1); }
  console.log('lua/data/storyside.lua up to date');
} else {
  writeFileSync(out, text);
  console.log(`lua/data/storyside.lua written: ${sites.length} places (${sites.map((s) => `${s.nth}/${s.count}`).join(' ')})`);
}
