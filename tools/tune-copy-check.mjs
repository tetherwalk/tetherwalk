#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// may a translated dump play its family's English difficulty calibration
// (lua/data/<id>/tune.lua, tools/tune-table.mjs)? The rows were measured on the English trainers, moves, type chart, species and AI
// scripts; a copy is right only if the dump holds the same data at its own addresses and its symbols give the runner
// (lua/lib/tune.lua addresses()) every address it reads. This reads both ROMs (never writes them) through each dump's symbols.lua.
//
//   node tools/tune-copy-check.mjs --ref <English ROM> --rom <dump ROM> --id <dump id> [--ref-id bpee|bpre|bpge] [--json]
//
// Checks: the runner's names and constants are present; gTrainers record by record (40 bytes, the 12-byte name at +4 left out; the
// party pointer dereferenced and its members compared byte for byte); the trainer count (the distance gTrainers -> gTypeEffectiveness
// is the English one: only fixed-size arrays lie between); gBattleMoves; gTypeEffectiveness; gSpeciesInfo; the battle AI scripts
// (found in the dump by a search, ROM pointers inside them masked); the entry of HandleTurnActionSelectionState; trainer_cats.lua (the Custom categories) the same as the
// family's; the battle RAM globals at the English distances (EWRAM from gBattleMons, IWRAM from gMain). Exit code 1 if any check fails.
import { readFileSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
// per reference: the data folder, the trainer count, and the battle AI scripts (pret .sym: gBattleAI_ScriptsTable up to the next table)
export const REFS = {
  bpee: { dir: null, trainers: 855, ai: [0x082DBEF8, 0x082DE350] },
  bpre: { dir: 'bpre', trainers: 743, ai: [0x081D9BF4, 0x081DBCF0] },
  bpge: { dir: 'bpge', trainers: 743, ai: [0x081D9BD0, 0x081DBCCC] },
};
const MOVES = 355, MOVE_BYTES = 12, SPECIES = 412, SPECIES_BYTES = 28, CHART_BYTES = 0x150, TR = 40;
// what lua/lib/tune.lua addresses() and for_game() read (gRngValue is optional: absent, the draw's seed is 0)
export const RUNNER_ADDR = ['gBattleMainFunc', 'HandleTurnActionSelectionState', 'gBattleOutcome', 'gBattleControllerExecFlags',
  'gBattleBufferA', 'gBattleBufferB', 'gBattleCommunication', 'gBattleMons', 'gBattleMoves', 'gAbsentBattlerFlags',
  'gBattlerPartyIndexes', 'gDisableStructs', 'gBattleStruct', 'gLastMoves', 'gStatuses3', 'gTrainers', 'gTypeEffectiveness',
  'gBattleTypeFlags', 'gTrainerBattleOpponent_A', 'gMain'];
export const RUNNER_CONST = ['STATE_WAIT_ACTION_CONFIRMED_STANDBY', 'BT_TRAINER', 'BT_DOUBLE'];
const RAM = RUNNER_ADDR.filter((n) => !['HandleTurnActionSelectionState', 'gBattleMoves', 'gTrainers', 'gTypeEffectiveness'].includes(n));

// symbols.lua -> { addr, const } (the generated form: `    name = value,` inside addr = { } and const = { })
export function readSymbols(dir) {
  const text = readFileSync(join(root, 'lua/data', dir ? `${dir}/symbols.lua` : 'symbols.lua'), 'utf8');
  const out = { addr: {}, const: {} };
  let part = null;
  for (const line of text.split('\n')) {
    const open = line.match(/^  (addr|const) = \{/);
    if (open) { part = open[1]; continue; }
    if (/^  \},?$/.test(line)) { part = null; continue; }
    const m = part && line.match(/^    (\w+) = (-?0x[0-9A-Fa-f]+|-?\d+),/);
    if (m) out[part][m[1]] = Number(m[2]);
  }
  return out;
}

function catsBody(dir) {
  const f = join(root, 'lua/data', dir ? `${dir}/trainer_cats.lua` : 'trainer_cats.lua');
  return existsSync(f) ? readFileSync(f, 'utf8').split('\n').filter((l) => !l.startsWith('--')).join('\n') : null;
}

export function check({ refRom, rom, id, refId }) {
  const R = REFS[refId];
  const a = readFileSync(refRom), b = readFileSync(rom);
  const own = id === refId ? R.dir : id; // the reference against itself: the self-test
  const SA = readSymbols(R.dir), SB = readSymbols(own);
  const res = [];
  const ok = (name, pass, detail = '') => res.push({ name, pass: !!pass, detail });
  const off = (p) => p - 0x08000000;
  const same = (pa, pb, n) => a.subarray(off(pa), off(pa) + n).equals(b.subarray(off(pb), off(pb) + n));

  const missA = RUNNER_ADDR.filter((n) => SB.addr[n] === undefined), missK = RUNNER_CONST.filter((n) => SB.const[n] === undefined);
  ok('the runner\'s addresses and constants are in symbols.lua', !missA.length && !missK.length, [...missA, ...missK].join(', '));
  const kDiff = RUNNER_CONST.filter((n) => SB.const[n] !== SA.const[n]);
  ok('its constants equal the English ones', !kDiff.length, kDiff.map((n) => `${n} ${SB.const[n]} vs ${SA.const[n]}`).join(', '));
  if (missA.includes('gTrainers') || missA.includes('gBattleMoves') || missA.includes('gTypeEffectiveness')) return res;

  // trainers: every record but its name; the party behind the pointer byte for byte
  const ta = SA.addr.gTrainers, tb = SB.addr.gTrainers;
  ok('the trainer count (gTrainers -> gTypeEffectiveness as in English)',
    SB.addr.gTypeEffectiveness - tb === SA.addr.gTypeEffectiveness - ta,
    `0x${(SB.addr.gTypeEffectiveness - tb).toString(16)} vs 0x${(SA.addr.gTypeEffectiveness - ta).toString(16)}`);
  const bad = [];
  let parties = 0, aiFlagsSeen = 0;
  for (let i = 0; i < R.trainers; i++) {
    const ra = off(ta + i * TR), rb = off(tb + i * TR);
    const ma = Buffer.concat([a.subarray(ra, ra + 4), a.subarray(ra + 16, ra + 36)]);
    const mb = Buffer.concat([b.subarray(rb, rb + 4), b.subarray(rb + 16, rb + 36)]);
    if (!ma.equals(mb)) { bad.push(`${i}: record`); continue; }
    if (a.readUInt32LE(ra + 0x1C)) aiFlagsSeen++;
    const size = a[ra + 32], each = (a[ra] & 1) ? 16 : 8;
    const pa = a.readUInt32LE(ra + 36), pb = b.readUInt32LE(rb + 36);
    if (size === 0) continue;
    if (pa >>> 24 !== 0x08 || pb >>> 24 !== 0x08) { bad.push(`${i}: party pointer`); continue; }
    if (!same(pa, pb, size * each)) bad.push(`${i}: party`);
    else parties++;
  }
  ok(`gTrainers: ${R.trainers} records equal but the names (aiFlags at +0x1C included), ${parties} parties byte for byte`,
    !bad.length, bad.slice(0, 8).join('; ') + (bad.length > 8 ? ` (+${bad.length - 8})` : ''));
  ok('gBattleMoves byte for byte', same(SA.addr.gBattleMoves, SB.addr.gBattleMoves, MOVES * MOVE_BYTES));
  ok('gTypeEffectiveness byte for byte', same(SA.addr.gTypeEffectiveness, SB.addr.gTypeEffectiveness, CHART_BYTES));
  if (SA.addr.gSpeciesInfo !== undefined && SB.addr.gSpeciesInfo !== undefined) {
    ok('gSpeciesInfo byte for byte', same(SA.addr.gSpeciesInfo, SB.addr.gSpeciesInfo, SPECIES * SPECIES_BYTES));
  } else ok('gSpeciesInfo byte for byte', false, 'not in symbols.lua');

  // battle AI scripts: the English span with its pointers into itself (its labels) masked, searched for in the dump; in the dump
  // each such pointer must be the English one moved by the same distance as the span
  const [s0, s1] = R.ai, span = a.subarray(off(s0), off(s1));
  const mask = new Uint8Array(span.length), starts = [];
  for (let i = 0; i + 3 < span.length; i++) {
    const p = span.readUInt32LE(i);
    if (p >= s0 && p < s1) { mask.fill(1, i, i + 4); starts.push(i); }
  }
  let anchor = 0; while (anchor < span.length && mask.subarray(anchor, anchor + 16).some((x) => x)) anchor++;
  const needle = span.subarray(anchor, anchor + 16);
  let found = -1, hits = 0;
  for (let at = b.indexOf(needle); at >= 0; at = b.indexOf(needle, at + 1)) {
    const base = at - anchor, delta = base - off(s0);
    let eq = base >= 0 && base + span.length <= b.length;
    for (let i = 0; eq && i < span.length; i++) if (!mask[i] && b[base + i] !== span[i]) eq = false;
    for (const i of eq ? starts : []) if (b.readUInt32LE(base + i) !== span.readUInt32LE(i) + delta) { eq = false; break; }
    if (eq) { found = base; hits++; }
  }
  ok(`the battle AI scripts (0x${span.length.toString(16)} bytes, ${starts.length} pointers relocated) are in the dump`, hits === 1,
    hits ? `at 0x${(found + 0x08000000).toString(16)}` : 'not found');

  const ca = catsBody(R.dir), cb = catsBody(own) ?? (refId === 'bpee' ? ca : null);
  // the runner steps in when gBattleMainFunc is this function: its address must be the function's entry, not a near miss (the
  // blunder knob of Very Easy and Easy would then never fire, silently). Its first 40 bytes come before its first call (a BL whose
  // offset moves with the build), so they are the English ones byte for byte
  const hf = (S) => (S.addr.HandleTurnActionSelectionState & ~1);
  ok('HandleTurnActionSelectionState opens with the English code (40 bytes, up to its first call)', same(hf(SA), hf(SB), 40),
    `at 0x${hf(SB).toString(16)}`);

  ok('trainer_cats.lua (the Custom categories) is the family\'s', ca !== null && ca === cb,
    catsBody(own) === null && own !== R.dir ? 'no own file: lua/data/trainer_cats.lua is served' : '');

  // distances inside one memory: EWRAM from gBattleMons, IWRAM from gMain (a translated build moves its IWRAM block as a whole)
  const origin = (S, n) => (S.addr[n] >>> 24 === S.addr.gMain >>> 24 ? 'gMain' : 'gBattleMons');
  const d = (S, n) => S.addr[n] - S.addr[origin(S, n)];
  const moved = RAM.filter((n) => !['gBattleMons', 'gMain'].includes(n) && (origin(SA, n) !== origin(SB, n) || d(SA, n) !== d(SB, n)));
  ok('the battle RAM globals sit at the English distances (EWRAM from gBattleMons, IWRAM from gMain)', !moved.length,
    moved.map((n) => `${n} ${origin(SB, n)}${d(SB, n) >= 0 ? '+' : ''}${d(SB, n)} vs ${d(SA, n)}`).join(', '));
  return res;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const args = process.argv.slice(2), get = (k) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : undefined; };
  const refRom = get('--ref'), rom = get('--rom'), id = get('--id');
  const refId = get('--ref-id') ?? 'bpee';
  if (!refRom || !rom || !id || !REFS[refId]) {
    console.error('usage: node tools/tune-copy-check.mjs --ref <English ROM> --rom <dump ROM> --id <dump id> [--ref-id bpee|bpre|bpge] [--json]');
    process.exit(2);
  }
  const res = check({ refRom, rom, id, refId });
  if (args.includes('--json')) console.log(JSON.stringify({ id, refId, res }));
  else for (const r of res) console.log(`${r.pass ? 'PASS' : 'FAIL'}  ${id}  ${r.name}${r.detail ? `  (${r.detail})` : ''}`);
  process.exit(res.every((r) => r.pass) ? 0 : 1);
}
