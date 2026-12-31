// SPDX-License-Identifier: GPL-3.0-or-later

// Tests of tools/story-scan.mjs and tools/story-lib.mjs. The unit checks run everywhere; the ROM checks need $COOP_ROM
// (Emerald) or the per-ROM record and are skipped without one. Run: node --test tools/
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { maintainerPathIn } from './maintainer-data.mjs';
import { findRom, readRoms, loadGame, mapRoots } from './story-lib.mjs';
import { scan, ownMenus, menusLua } from './story-scan.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const romPath = (() => { try { return findRom(readRoms().find((r) => r.id === 'bpee')); } catch { return null; } })();
const haveRom = !!romPath && existsSync(romPath);
// the generated data (lua/data/storyscan.lua) and the design document are private: the public export carries neither
const haveStory = existsSync(join(here, '..', 'lua', 'data', 'storyscan.lua'));
const noStory = haveStory ? false : 'lua/data/storyscan.lua is not in this tree (generated data, not exported)';
const skip = noStory || (haveRom ? false : 'no BPEE ROM (set COOP_ROM)');

test('generated storyscan data is present and shaped', { skip: noStory }, () => {
  const text = readFileSync(join(here, '..', 'lua', 'data', 'storyscan.lua'), 'utf8');
  assert.match(text, /GENERATED/);
  assert.match(text, /\[0x16\] = \{ "setvar", 5 \}/);
  assert.match(text, /\[0x4f\] = \{ "applymovement", 7 \}/); // .ifb: the base form, not the sum of both branches
});

// the inventory is maintainer data (absent in the public repository): the test needs it
const designDoc = maintainerPathIn(join(here, '..'), 'docs', 'story-interactions-design.md');
test('BPEE scan reproduces the section 2 inventory within 5 rows per side', { skip: skip || (existsSync(designDoc) ? false : 'no maintainer inventory of story interactions') }, () => {
  const g = loadGame('bpee', { romPath });
  const rows = scan(g).rows.filter((r) => r.src !== 'arrival' && r.core !== false);
  const doc = readFileSync(designDoc, 'utf8').split('\n');
  const sec = new Set();
  for (const l of doc) { const m = l.match(/^\| \d+ \| \S+ \| `([^`]+)`/); if (m) sec.add(m[1]); }
  const mine = new Set(rows.map((r) => r.label).filter(Boolean));
  // in the inventory, no longer story: the museum's counter, where each player pays their own way in (tools/games/bpee.mjs notShared)
  const own = /^SlateportCity_OceanicMuseum_1F_EventScript_PayEntranceFee(Left|Right)$/;
  assert.ok(![...mine].some((x) => own.test(x)), 'the counter is nobody\'s scene');
  const missing = [...sec].filter((x) => !mine.has(x) && !own.test(x));
  // extras outside the Battle Frontier (section 2 keeps the Frontier as a list of 20)
  const extra = [...mine].filter((x) => !sec.has(x) && !/^BattleFrontier_/.test(x));
  assert.ok(missing.length <= 5 && extra.length <= 5, `missing ${missing.join(',')} extra ${extra.join(',')}`);
});

test('BPEE map roots: Petalburg gym trigger is found with its var condition', { skip }, () => {
  const g = loadGame('bpee', { romPath });
  const rows = scan(g).rows;
  const r = rows.find((x) => x.label === 'PetalburgCity_EventScript_ShowGymToPlayer0');
  assert.ok(r, 'root found');
  assert.equal(r.src, 'trigger');
  assert.equal(r.family, 'F3');
  assert.ok(typeof mapRoots === 'function');
});

test('BPEE own menus: the lab nickname menu is own and joins at GoSeeRival, multichoice too; lua/data/menus.lua is up to date', { skip }, () => {
  const g = loadGame('bpee', { romPath });
  const list = ownMenus(g, scan(g).rows);
  const lab = list.find((e) => e.root === 'LittlerootTown_ProfessorBirchsLab_EventScript_GiveStarterEvent');
  assert.ok(lab, 'the lab menu is found');
  assert.equal(lab.join, 0x081F9E17); // LittlerootTown_ProfessorBirchsLab_EventScript_GoSeeRival (pret symbols, reference only)
  assert.equal(lab.key, lab.menu + 2); // a msgbox: the callstd's return address on top of the script stack
  assert.equal(lab.wait, lab.join + 8); // GoSeeRival's msgbox (loadword 6 bytes, callstd 2): the first wait after the join
  assert.ok(list.some((e) => e.kind === 'multi'), 'a multiple choice is own too');
  assert.ok(list.find((e) => e.root === 'MauvilleCity_BikeShop_EventScript_Rydel' && e.kind === 'multi'), "Rydel's bike choice");
  assert.ok(!list.some((e) => e.root === 'FallarborTown_Mart_EventScript_MetronomeTutor'), 'a tutor writes its taught flag on YES only: a story menu');
  // `switch VAR_RESULT` (copyvar VAR_0x8000, then compares) is followed per answer; the coin game's wrong guess ends the
  // scene while the right one goes on to the TM: different shared writes, so a story menu (before, an own menu whose join the
  // wrong guess never reached: the other player waited there for ever)
  assert.ok(!list.some((e) => e.root === 'FortreeCity_House2_EventScript_HiddenPowerGiver'), 'the coin game is a story menu');
  // a join is reached on every way: GoSeeRival's "Don't be that way" yes/no asks again on NO (a loop, left out) and joins on YES
  const again = list.find((e) => e.menu === 0x081F9E4E); // DeclineSeeingRival's msgbox (pret symbols, reference only)
  assert.ok(again && again.wait === 0x081F9E3E, "the re-asked yes/no waits at AgreeToSeeRival's msgbox");
  // a shop-like menu whose ways end apart (a loop of purchases, then leave) has no join: own until the scene ends
  const clerk = list.find((e) => e.root === 'SlateportCity_EventScript_BerryPowderClerk');
  assert.ok(clerk && clerk.join === 0 && clerk.wait === 0, 'the berry powder clerk is own to the end');
  const file = readFileSync(join(here, '..', 'lua', 'data', 'menus.lua'), 'utf8').replaceAll('\r\n', '\n');
  assert.equal(file, menusLua(g, list), 'rerun: node tools/story-scan.mjs bpee --menus');
});
