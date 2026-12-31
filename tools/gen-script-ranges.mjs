#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Writes lua/data/<id>/scriptranges.lua: where each script position of the family's reference (English rev 0) is in every other
// dump of that game. Two players in two languages name a script position by the reference's; each one turns it into its own
// (lib/scriptpos.lua). The files hold positions only: nothing of the game's text or data.
//
// Method: both dumps are walked together, command by command, from every script a map header starts, from the standard
// scripts (gStdScripts) and from the scripts the engine's code starts (CODE_ROOTS), through every goto, call and
// trainer-battle continuation. The two must have the same commands in the same order, with the same operands except pointers;
// the places where the translations are known to differ are listed below and anything else fails the run. What was walked
// becomes ranges of one constant shift, plus one row of 0 bytes per known difference: the position just before it
// (lib/scriptpos.lua says who reads it first). Every walked position must then have an answer both ways.
//
//   node tools/gen-script-ranges.mjs [--roms <dir>] [--sym <dir>]           writes the files
//   node tools/gen-script-ranges.mjs --check [...]                           writes nothing, exits 1 when one does not reproduce
//
// It reads the maintainer's own dumps (found by SHA-1 under --roms, else $COOP_ROMS; never written, never copied) and pret's
// symbol files (--sym, else $PRET_DIR/pokefirered-sym; default ~/.cache/pret).
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { join } from 'node:path';
import { homedir } from 'node:os';
import { pathToFileURL } from 'node:url';
import { maskFunction, findAll, walkMaps } from './port-syms.mjs';
import { root, readRoms, findRom, parseStoryData } from './story-lib.mjs';

const ROM = 0x08000000;

// The reference of each game and the dumps translated into it. Emerald is not listed: nothing was walked for it, so
// lib/scriptpos.lua refuses every position there.
export const FAMILIES = {
  bpre: { sym: 'pokefirered.sym', ids: ['bpre', 'bpre1', 'bprs', 'bprf', 'bprd', 'bpri'] },
  bpge: { sym: 'pokeleafgreen.sym', ids: ['bpge', 'bpge1', 'bpgs', 'bpgf', 'bpgd', 'bpgi'] },
};

// The known differences, by the reference's label and offset: at that command a translation has other commands than the
// reference. `ref` and `own` are the bytes each side skips before the two go on together (setvar is 5 bytes, waitse 1,
// delay and special 3). Applied only where the commands really differ.
export const KNOWN = [
  { at: ['Route24_EventScript_BattleRocket', 0x2C], ref: 0, own: 5, why: 'Nugget Bridge: one setvar before the battle' },
  { at: ['Route16_EventScript_Snorlax', 0x3A], ref: 1, own: 0, why: 'Route 16 Snorlax: one waitse less' },
  { at: ['Route12_EventScript_Snorlax', 0x3A], ref: 1, own: 0, why: 'Route 12 Snorlax: one waitse less' },
  { at: ['Route4_PokemonCenter_1F_EventScript_PayForMagikarp', 0x14], ref: 0, own: 3, why: 'Magikarp seller: one delay more' },
  { at: ['CableClub_EventScript_TrainerCardDataOverwritten', 0x6], ref: 0, own: 3, why: 'Cable Club card: one delay more' },
  { at: ['SilphCo_7F_EventScript_ReceiveLaprasParty', 0xC], ref: 0, own: 3, why: 'Lapras to the party: one delay more' },
  { at: ['SilphCo_7F_EventScript_ReceiveLaprasPC', 0xC], ref: 0, own: 3, why: 'Lapras to the PC: one delay more' },
  { at: ['EventScript_TryDoRematchBattle', 0x2E], ref: 0, own: 3, why: 'rematch: one special more' },
  { at: ['EventScript_TryDoDoubleRematchBattle', 0x37], ref: 0, own: 3, why: 'double rematch: one special more' },
];
// Scripts no map header starts: the engine's code holds their address (a trainer seen or spoken to, waterfall, an egg
// hatching, a repel wearing off). FireRed and LeafGreen keep dive's scripts, but nothing holds their address: never run.
export const CODE_ROOTS = [
  'EventScript_DoTrainerBattleFromApproach', 'EventScript_TryDoNormalTrainerBattle', 'EventScript_TryDoDoubleTrainerBattle',
  'EventScript_DoNoIntroTrainerBattle', 'EventScript_TryDoRematchBattle', 'EventScript_TryDoDoubleRematchBattle',
  'EventScript_Waterfall', 'EventScript_CantUseWaterfall', 'EventScript_EggHatch', 'EventScript_RepelWoreOff',
];
// Commands whose operand a translation may change: a wait of another length moves nothing and writes nothing
const TIMING = new Set(['delay']);

const isRomPtr = (v) => v >= ROM && v < 0x09000000;
const hex = (n) => `0x${(n >>> 0).toString(16).toUpperCase().padStart(8, '0')}`;

// True when byte `i` of the `n` bytes at a (ref) / b (own) lies in a 4-byte window that is a ROM pointer on both sides
function inPointer(ref, own, a, b, i, lo, n) {
  for (let r = Math.max(lo, i - 3); r <= Math.min(i, n - 4); r++) {
    if (isRomPtr(ref.readUInt32LE(a - ROM + r)) && isRomPtr(own.readUInt32LE(b - ROM + r))) return true;
  }
  return false;
}

/** Walks two dumps together. `roots` = [[refAddr, ownAddr, where]], `data` = the script tables { cmds, tb }, `known` = Map of
 * reference address -> { ref, own, why } (bytes to skip on each side). Returns { map: refAddr -> { to, len }, points: refAddr ->
 * ownAddr as they stood before a known difference, used, problems }. */
export function walkPairs(ref, own, roots, data, known = new Map()) {
  const map = new Map(), points = new Map(), used = new Set(), problems = [];
  const u32 = (rom, a) => rom.readUInt32LE(a - ROM);
  const stack = [...roots];
  while (stack.length) {
    let [a, b, where] = stack.pop(), prev = '';
    for (;;) {
      if (!isRomPtr(a) || !isRomPtr(b) || a - ROM >= ref.length || b - ROM >= own.length) {
        problems.push(`${where}: ${hex(a)} / ${hex(b)} is not a script position`);
        break;
      }
      const k = known.get(a);
      if (k && differs(ref, own, a, b, data)) {
        used.add(a);
        if (points.has(a) && points.get(a) !== b) problems.push(`${where}: ${hex(a)} is both ${hex(points.get(a))} and ${hex(b)}`);
        points.set(a, b);
        a += k.ref;
        b += k.own;
      }
      const seen = map.get(a);
      if (seen) {
        if (seen.to !== b) problems.push(`${where}: ${hex(a)} is both ${hex(seen.to)} and ${hex(b)}`);
        break;
      }
      const op = ref[a - ROM], c = data.cmds[op];
      if (own[b - ROM] !== op) { problems.push(`${where}: at ${hex(a)} the command is ${op}, at ${hex(b)} it is ${own[b - ROM]}`); break; }
      if (!c) { problems.push(`${where}: unknown command ${op} at ${hex(a)}`); break; }
      let len = c.len;
      if (c.name === 'trainerbattle') {
        const t = data.tb[ref[a - ROM + 1]];
        len = t && own[b - ROM + 1] === ref[a - ROM + 1] ? 6 + 4 * t.n : null;
      }
      if (!len) { problems.push(`${where}: unknown length of ${c.name} at ${hex(a)}`); break; }
      for (let i = 1; i < len && !TIMING.has(c.name); i++) {
        if (ref[a - ROM + i] !== own[b - ROM + i] && !inPointer(ref, own, a, b, i, 1, len)) {
          problems.push(`${where}: ${c.name} at ${hex(a)} / ${hex(b)} has another operand at +${i}`);
          break;
        }
      }
      map.set(a, { to: b, len });
      const branch = (r) => stack.push([u32(ref, a + r), u32(own, b + r), where]);
      if (c.name === 'goto' || c.name === 'call') branch(1);
      else if (c.name === 'goto_if' || c.name === 'call_if') branch(2);
      else if (c.name === 'trainerbattle') {
        const t = data.tb[ref[a - ROM + 1]];
        if (t.script >= 0) branch(6 + 4 * t.script);
      }
      if (/^(end|return|endram|returnram|goto|gotostd|gotopostbattlescript|gotobeatenscript)$/.test(c.name)) break;
      // a warp followed by waitstate never comes back: what follows the waitstate is data
      if (c.name === 'waitstate' && /^warp/.test(prev)) break;
      prev = c.name;
      a += len;
      b += len;
    }
  }
  return { map, points, used, problems };
}

// True when the commands at a (ref) and b (own) are not the same one: another opcode or another operand that is no pointer
function differs(ref, own, a, b, data) {
  const c = data.cmds[ref[a - ROM]];
  if (own[b - ROM] !== ref[a - ROM]) return true;
  if (!c?.len || TIMING.has(c.name)) return false;
  for (let i = 1; i < c.len; i++) if (ref[a - ROM + i] !== own[b - ROM + i] && !inPointer(ref, own, a, b, i, 1, c.len)) return true;
  return false;
}

/** What lib/scriptpos.lua answers: `v` in column `col` (0 the reference, 1 the own ROM) -> the other column, or undefined. A
 * point comes before the ranges from the reference, after them towards it. */
export function lookup(ranges, points, col, v) {
  const row = ranges.find((r) => v >= r[col] && v - r[col] < r[2]);
  const point = [...points].find((p) => p[col] === v);
  if (point && (!col || !row)) return point[1 - col];
  return row ? row[1 - col] + (v - row[col]) : undefined;
}

/** Every position the walk passed, on either side, has an answer: a list of those that do not. */
export function unanswered(ranges, points, map) {
  const out = [];
  for (const [a, { to }] of map) {
    if (lookup(ranges, points, 0, a) === undefined) out.push(`${hex(a)} of the reference has no position here`);
    if (lookup(ranges, points, 1, to) === undefined) out.push(`${hex(to)} here has no position in the reference`);
  }
  for (const [a, b] of points) {
    if (lookup(ranges, points, 0, a) !== b) out.push(`${hex(a)} of the reference does not come to ${hex(b)}`);
    if (lookup(ranges, points, 1, b) === undefined) out.push(`${hex(b)} here has no position in the reference`);
  }
  return out;
}

/** The walked commands as ranges [refLo, ownLo, bytes] of one shift, ascending. Two neighbours of the same shift are one range
 * only when every byte between them is the same in both dumps (pointers aside). */
export function toRanges(ref, own, map) {
  const out = [], problems = [];
  let cur = null;
  for (const [a, { to, len }] of [...map].sort((x, y) => x[0] - y[0])) {
    const shift = to - a;
    if (cur && cur.shift === shift && sameBytes(ref, own, cur.hi, a, shift)) {
      cur.hi = Math.max(cur.hi, a + len);
      continue;
    }
    if (cur && a < cur.hi) problems.push(`${hex(a)}: two shifts for the same bytes`);
    cur = { lo: a, hi: a + len, shift };
    out.push(cur);
  }
  const ranges = out.map((r) => [r.lo, r.lo + r.shift, r.hi - r.lo]);
  const byOwn = [...ranges].sort((x, y) => x[1] - y[1]);
  for (let i = 1; i < byOwn.length; i++) {
    if (byOwn[i][1] < byOwn[i - 1][1] + byOwn[i - 1][2]) problems.push(`${hex(byOwn[i][1])}: two ranges land on the same bytes`);
  }
  return { ranges, problems };
}

function sameBytes(ref, own, from, to, shift) {
  for (let p = from; p < to; p++) {
    if (ref[p - ROM] === own[p + shift - ROM]) continue;
    const lo = from - p; // window offsets relative to p, never before the gap
    let ptr = false;
    for (let r = Math.max(lo, -3); r <= Math.min(0, to - p - 4); r++) {
      if (isRomPtr(ref.readUInt32LE(p + r - ROM)) && isRomPtr(own.readUInt32LE(p + r + shift - ROM))) { ptr = true; break; }
    }
    if (!ptr) return false;
  }
  return true;
}

export function render(id, refId, ranges, points = []) {
  return [
    '-- SPDX-License-Identifier: GPL-3.0-or-later',
    '',
    `-- GENERATED by tools/gen-script-ranges.mjs; do not edit by hand. Script positions of ${id} against the reference ${refId}.`,
    '-- Each row: the position in the reference, the position in this ROM, how many bytes (lib/scriptpos.lua). Positions only.',
    '-- A row of 0 bytes is one position just before a known difference (lib/scriptpos.lua says when it is read).',
    'return {',
    `  id = "${id}", ref = "${refId}",`,
    ...[...ranges, ...[...points].sort((x, y) => x[0] - y[0]).map(([r, o]) => [r, o, 0])]
      .map(([r, o, n]) => `  { ${hex(r)}, ${hex(o)}, 0x${n.toString(16).toUpperCase()} },`),
    '}',
    '',
  ].join('\n');
}

// ---------------------------------------------------------------- the dumps and pret's symbols
function readSym(path) {
  const out = new Map();
  for (const l of readFileSync(path, 'utf8').split(/\r?\n/)) {
    const m = l.match(/^([0-9a-f]{8}) \w ([0-9a-f]{8}) (\S+)$/);
    if (m && !out.has(m[3])) out.set(m[3], { addr: parseInt(m[1], 16), size: parseInt(m[2], 16) });
  }
  return out;
}

const groupsOf = (rec) => {
  const m = readFileSync(join(root, 'lua/data', rec.dir, 'names.lua'), 'utf8').match(/\["gMapGroups"\] = (0x[0-9A-F]{8})/);
  if (!m) throw new Error(`lua/data/${rec.dir}/names.lua has no gMapGroups`);
  return Number(m[1]);
};

// gStdScripts of a dump: ScrCmd_gotostd reads it from its literal pool; the function is found by its masked bytes
function stdScripts(refRom, ownRom, sym) {
  const fn = sym.get('ScrCmd_gotostd'), table = sym.get('gStdScripts').addr, end = sym.get('gStdScriptsEnd').addr;
  const off = fn.addr - ROM;
  const at = [];
  for (let r = 0; r + 4 <= fn.size; r += 4) if (refRom.readUInt32LE(off + r) === table) at.push(r);
  const { pat, mask } = maskFunction(refRom, off, fn.size);
  const found = new Set(findAll(ownRom, pat, mask, 16).map((s) => ownRom.readUInt32LE(s + at[0])));
  if (at.length !== 1 || found.size !== 1) throw new Error(`gStdScripts not found (${[...found].map(hex).join(', ')})`);
  return { ref: table, own: [...found][0], count: (end - table) / 4 };
}

// The literal words a Thumb function loads (ldr rX, [pc, #n]), as offsets in the order of the first load of each
function literals(rom, start, size) {
  const out = new Set(), pool = new Set();
  for (let p = start; p < start + size && p + 2 <= rom.length; p += 2) {
    const h = rom.readUInt16LE(p);
    if (pool.has(p) || (h & 0xF800) !== 0x4800) continue;
    const t = ((p + 4) & ~3) + 4 * (h & 0xFF);
    out.add(t);
    pool.add(t).add(t + 2);
  }
  return [...out];
}

/** The word of the own ROM that is loaded where the reference's function at `start` loads the word at `off`; undefined when it
 * cannot be told. The same function by its masked bytes; else (a translation compiled it a little differently) the one that
 * starts like it, as long as it starts, and then the word of the same place among its loads, every load before and after it
 * that is no ROM address being the same value in both. */
export function ownLiteral(ref, own, start, size, off) {
  const { pat, mask } = maskFunction(ref, start, size);
  const whole = findAll(own, pat, mask, 2);
  if (whole.length === 1) return own.readUInt32LE(whole[0] + off - start);
  let at = [];
  for (let n = size - 2; n >= 16 && !at.length; n -= 2) at = findAll(own, pat.subarray(0, n), mask.subarray(0, n), 2);
  if (at.length !== 1) return undefined;
  const a = literals(ref, start, size), b = literals(own, at[0], size).slice(0, a.length), i = a.indexOf(off);
  const same = (x, j) => {
    const v = ref.readUInt32LE(x), w = own.readUInt32LE(b[j]);
    return isRomPtr(v) ? isRomPtr(w) : v === w;
  };
  return i >= 0 && b.length === a.length && a.every(same) ? own.readUInt32LE(b[i]) : undefined;
}

// The own address of each CODE_ROOTS script: the words of the reference holding its address, each read at the same place of
// the same function in the own ROM. Every function that can be read must say the same; the walk checks the script itself.
function codeRoots(refRom, ownRom, sym) {
  const want = new Map(CODE_ROOTS.map((label) => {
    const s = sym.get(label);
    if (!s) throw new Error(`no symbol ${label}`);
    return [s.addr, { label, hits: [] }];
  }));
  for (let off = 0; off + 4 <= refRom.length; off += 4) want.get(refRom.readUInt32LE(off))?.hits.push(off);
  const sized = [...sym.values()].filter((s) => s.size > 0).sort((x, y) => x.addr - y.addr);
  const holding = (a) => sized.findLast((s) => s.addr <= a && a < s.addr + s.size);
  return [...want].map(([addr, { label, hits }]) => {
    const found = new Set();
    for (const off of hits) {
      const fn = holding(ROM + off);
      const v = fn && ownLiteral(refRom, ownRom, fn.addr - ROM, fn.size, off);
      if (v !== undefined) found.add(v);
    }
    if (found.size !== 1) throw new Error(`${label} not found (${[...found].map(hex).join(', ') || 'no function'})`);
    return [addr, [...found][0], label];
  });
}

function rootsOf(refRom, ownRom, refGroups, ownGroups, sym) {
  const a = walkMaps(refRom, refGroups).scripts, b = walkMaps(ownRom, ownGroups).scripts;
  if (a.length !== b.length || a.some(([w], i) => b[i][0] !== w)) throw new Error('the map headers do not list the same scripts');
  const roots = [];
  a.forEach(([where, p], i) => { if (isRomPtr(p) || isRomPtr(b[i][1])) roots.push([p, b[i][1], where]); });
  const std = stdScripts(refRom, ownRom, sym);
  for (let i = 0; i < std.count; i++) {
    roots.push([refRom.readUInt32LE(std.ref - ROM + 4 * i), ownRom.readUInt32LE(std.own - ROM + 4 * i), `std ${i}`]);
  }
  roots.push(...codeRoots(refRom, ownRom, sym));
  return roots;
}

function main(argv) {
  const opt = (n) => { const i = argv.indexOf(n); return i >= 0 ? argv[i + 1] : undefined; };
  if (opt('--roms')) process.env.COOP_ROMS = opt('--roms');
  const symDir = opt('--sym') ?? join(process.env.PRET_DIR ?? join(homedir(), '.cache/pret'), 'pokefirered-sym');
  const check = argv.includes('--check');
  const roms = readRoms(), data = parseStoryData(readFileSync(join(root, 'lua/data/bpre/storyscan.lua'), 'utf8'));
  const dump = (rec) => {
    const p = findRom(rec);
    if (!p) throw new Error(`no ${rec.title} dump found (--roms <dir> or COOP_ROMS)`);
    return readFileSync(p);
  };
  let bad = 0;
  const files = [];
  for (const [refId, F] of Object.entries(FAMILIES)) {
    const sym = readSym(join(symDir, F.sym));
    const known = new Map();
    const refRec = roms.find((r) => r.id === refId), refRom = dump(refRec), refGroups = groupsOf(refRec);
    let all = []; // the reference's positions: F.ids starts with the reference
    for (const id of F.ids) {
      const rec = roms.find((r) => r.id === id), ownRom = dump(rec);
      known.clear();
      for (const k of KNOWN) known.set(sym.get(k.at[0]).addr + k.at[1], k);
      const w = walkPairs(refRom, ownRom, rootsOf(refRom, ownRom, refGroups, groupsOf(rec), sym), data, known);
      const R = toRanges(refRom, ownRom, w.map);
      // every position the reference can name exists here, and every position walked here has one in the reference
      if (id === refId) all = [...w.map.keys()];
      const lacking = all.filter((a) => lookup(R.ranges, w.points, 0, a) === undefined);
      const problems = [...w.problems, ...R.problems, ...unanswered(R.ranges, w.points, w.map),
        ...lacking.map((a) => `${hex(a)} of the reference has no position here`)];
      console.log(`${id}: ${w.map.size} commands, ${R.ranges.length} ranges, ${w.used.size} known differences, ${problems.length} problems`);
      for (const p of [...new Set(problems)].slice(0, 40)) console.log(`  ${p}`);
      if (problems.length) bad++;
      else files.push([join(root, 'lua/data', rec.dir, 'scriptranges.lua'), render(id, refId, R.ranges, w.points)]);
    }
  }
  if (bad) return 1; // nothing is written when one dump did not walk
  for (const [path, text] of files) {
    if (!check) writeFileSync(path, text);
    else if (!existsSync(path) || readFileSync(path, 'utf8') !== text) { console.error(`does not reproduce: ${path}`); bad++; }
  }
  return bad ? 1 : 0;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) process.exit(main(process.argv.slice(2)));
