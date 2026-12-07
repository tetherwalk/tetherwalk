#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Generates lua/data/[<id>/]storyscan.lua: the tables tools/story-scan.mjs needs to read a game's scripts from the ROM bytes.
//
//   node tools/gen-story.mjs [--game <id>] [--check] <pret-master> <pret-symbols>
//
// --game <id>   bpee (default; BPES reads the same file, it is the same game) or bpre
// <pret-master> checkout of the master branch (asm/macros/event.inc, data/specials.inc, data/maps, include/constants)
// <pret-symbols> checkout of the symbols branch (the game's .sym file)
// --check       generates in memory and fails if the committed file differs (needs the ROM, like the scan)
//
// What it writes (only DATA: ids, indexes, names; no pret code):
//   cmds     opcode -> command name and byte length, from the macros of event.inc
//   tb       trainerbattle: for each type, the number of pointers it carries, which one is the continuation script, rematch or not
//   specials the special-name table: index -> name (the order of data/specials.inc, which is the order of gSpecials in the ROM)
//   maps     "group.map" -> map name (data/maps/map_groups.json)
//   flags, vars  names of the flags and vars the story roots touch (only those, to keep the file small)
//   scripts  "group.map:<event>" -> label of every story root, found by reading the reference ROM and looking its script
//            address up in the symbols; the key is the event's place in the map, so the same file serves every ROM of the game
// The ROM is $COOP_ROM (or found like the scan does) and is only read. Pass 1 writes everything but flags, vars and scripts,
// pass 2 runs the scan with that and fills them in.
import { readFileSync, writeFileSync, readdirSync, existsSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { loadGame, readRoms, dataPath, root } from './story-lib.mjs';
import { scan } from './story-scan.mjs';

const GAMES = { bpee: { pret: 'pokeemerald.sym', rom: 'bpee' }, bpre: { pret: 'pokefirered.sym', rom: 'bpre' },
  bpge: { pret: 'pokeleafgreen.sym', rom: 'bpge' },
  bpre1: { pret: 'pokefirered_rev1.sym', rom: 'bpre1' },
  bpge1: { pret: 'pokeleafgreen_rev1.sym', rom: 'bpge1' } };

// ---------------------------------------------------------------- event.inc: opcodes and lengths
export function parseCommands(pret) {
  const text = readFileSync(join(pret, 'asm/macros/event.inc'), 'utf8');
  const macros = [];
  let cur = null;
  for (const raw of text.split(/\r?\n/)) {
    const line = raw.replace(/@.*$/, '').trim();
    let m;
    if ((m = line.match(/^\.macro\s+(\w+)/))) { cur = { name: m[1], body: [] }; continue; }
    if (line === '.endm') { if (cur) macros.push(cur); cur = null; continue; }
    if (cur && line) cur.body.push(line);
  }
  // opcode names of Emerald (SCR_OP_*): the order of data/script_cmd_table.inc; FireRed writes the byte itself
  const enumOf = new Map();
  const tablePath = join(pret, 'data/script_cmd_table.inc');
  if (existsSync(tablePath)) {
    for (const l of readFileSync(tablePath, 'utf8').split(/\r?\n/)) {
      const m = l.match(/script_cmd_table_entry\s+(SCR_OP_\w+)\s+\w+\s+@\s+(0x[0-9a-f]+)/i);
      if (m) enumOf.set(m[1], Number(m[2]));
    }
  }
  const bytes = { '.byte': 1, '.2byte': 2, '.4byte': 4 };
  const cmds = new Map();
  const aliases = [];
  // Length of a macro body: bytes outside any conditional, plus each .if chain: the branches' byte counts must agree, or differ
  // only because a branch is a warning (then the longest wins: waitstate's .else); anything else is variable (trainerbattle)
  const lengthOf = (body) => {
    let i = 0;
    // sequence of lines up to the next .else/.elseif/.endif (left unconsumed) or the end of the body
    const seq = () => {
      const r = { len: 0, variable: false, warn: false };
      while (i < body.length) {
        const l = body[i];
        if (/^\.(else|elseif|endif)\b/.test(l)) break;
        if (/^\.(warning|error)\b/.test(l)) { r.warn = true; i++; continue; }
        if (/^\.if\w*\b/.test(l)) {
          const kind = l.split(/\s+/)[0];
          i++;
          const branches = [seq()];
          while (i < body.length && !/^\.endif\b/.test(body[i])) { i++; branches.push(seq()); }
          i++; // the .endif
          // .ifb: the argument is absent (base form); .ifnb: present (second branch, or nothing)
          let pick = null;
          if (kind === '.ifb') pick = branches[0];
          else if (kind === '.ifnb') pick = branches[1] ?? { len: 0, variable: false, warn: false };
          if (pick) { r.len += pick.len; r.variable ||= pick.variable; continue; }
          const lens = new Set(branches.map((x) => x.len));
          if (lens.size === 1) r.len += branches[0].len;
          else if (branches.some((x) => x.warn)) r.len += Math.max(...lens);
          else r.variable = true;
          r.variable ||= branches.some((x) => x.variable);
          continue;
        }
        const m = l.match(/^(\.byte|\.2byte|\.4byte)\b/);
        if (m) r.len += bytes[m[1]];
        i++;
      }
      return r;
    };
    return seq();
  };
  for (const mc of macros) {
    const first = mc.body.map((l) => l.match(/^\.byte\s+(SCR_OP_\w+|0x[0-9a-fA-F]+)$/)).find(Boolean);
    if (!first) continue;
    const opv = /^SCR_OP_/.test(first[1]) ? enumOf.get(first[1]) : Number(first[1]);
    if (opv === undefined || Number.isNaN(opv)) continue;
    const { len, variable } = lengthOf(mc.body);
    const entry = { name: mc.name, len: variable ? null : len, op: opv, scr: /^SCR_OP_/.test(first[1]) ? first[1] : null };
    if (cmds.has(opv)) aliases.push([cmds.get(opv).name, mc.name, opv]);
    // the macro whose name is the opcode's own wins over a later alias
    if (!cmds.has(opv) || (entry.scr && entry.scr.toLowerCase() === `scr_op_${entry.name}`)) cmds.set(opv, entry);
  }
  // Opcodes the script engine has but pret writes no macro for (no map script uses them as a macro; the ROM's bytecode does):
  // the `at` variants of the object commands take a map group and number after the usual arguments. Lengths from the engine.
  for (const [op, name, len] of NO_MACRO) if (!cmds.has(op)) cmds.set(op, { name, len, op, scr: null });
  for (const c of cmds.values()) if (LEN_FIXES[c.name] !== undefined) c.len = LEN_FIXES[c.name];
  return { cmds, aliases };
}
// opcode, name, byte length (opcode + u16 local id [+ 4-byte movement pointer] + u8 map group + u8 map number)
const NO_MACRO = [[0x50, 'applymovementat', 9], [0x52, 'waitmovementat', 5], [0x54, 'removeobjectat', 5], [0x56, 'addobjectat', 5]];
// Commands whose macro calls another macro for part of its arguments (`map \map` = group byte + number byte, the `out` byte of the
// buffer commands): the byte counter above does not expand nested macros, so it undercounts them. Lengths from the script engine
// (ScrCmd_*), checked by the walk: with these the scan meets no unknown opcode in either Emerald ROM. Applied by name, so FireRed
// (other opcode numbers) gets the same fix.
export const LEN_FIXES = {
  warp: 8, warpsilent: 8, warpdoor: 8, warpteleport: 8, setwarp: 8, setdynamicwarp: 8, setdivewarp: 8, setholewarp: 8,
  setescapewarp: 8, warpspinenter: 8, warpmossdeepgym: 8, warpwhitefade: 8, warphole: 3,
  showobjectat: 5, hideobjectat: 5, setobjectsubpriority: 6, resetobjectsubpriority: 5,
  bufferspeciesname: 4, bufferleadmonspeciesname: 2, bufferpartymonnick: 4, bufferitemname: 4, bufferdecorationname: 4,
  buffermovename: 4, buffernumberstring: 4, bufferstdstring: 4, bufferstring: 6, bufferboxname: 4, bufferitemnameplural: 6,
  vbufferstring: 6, buffertrainerclassname: 4, buffertrainername: 4, buffercontestname: 4,
};

// trainerbattle: per type, the 4-byte pointers it carries (.4byte lines of its branch) and which one is "event script"
export function parseTrainerTypes(pret) {
  const text = readFileSync(join(pret, 'asm/macros/event.inc'), 'utf8');
  const consts = new Map();
  const bs = readFileSync(join(pret, 'include/constants/battle_setup.h'), 'utf8');
  for (const m of bs.matchAll(/#define\s+(TRAINER_BATTLE_\w+)\s+(\d+)/g)) consts.set(m[1], Number(m[2]));
  const i = text.indexOf('.macro trainerbattle ');
  const body = text.slice(i, text.indexOf('.endm', i)).split(/\r?\n/);
  const out = new Map();
  let cur = null;
  for (const raw of body) {
    const line = raw.trim();
    const m = line.match(/^\.(?:else)?if\s+\\type\s*==\s*(\w+)/);
    if (m) { cur = { name: m[1], n: 0, script: -1 }; out.set(consts.get(m[1]), cur); continue; }
    if (cur && /^\.4byte/.test(line)) { if (/event script/.test(line)) cur.script = cur.n; cur.n++; }
  }
  for (const v of out.values()) v.rematch = /REMATCH/.test(v.name);
  return out;
}

export function parseSpecials(pret) {
  const text = readFileSync(join(pret, 'data/specials.inc'), 'utf8');
  return [...text.matchAll(/^\s*def_special\s+(\w+)/gm)].map((m) => m[1]);
}

export function parseMapNames(pret) {
  const j = JSON.parse(readFileSync(join(pret, 'data/maps/map_groups.json'), 'utf8'));
  const out = new Map();
  j.group_order.forEach((gname, g) => (j[gname] ?? []).forEach((name, m) => out.set(`${g}.${m}`, name)));
  return out;
}

// #define NAME expr in include/constants/*.h, resolved by repeated substitution (no C preprocessor needed for these headers)
export function parseDefines(pret) {
  const dir = join(pret, 'include/constants');
  const raw = [];
  for (const f of readdirSync(dir)) {
    if (!f.endsWith('.h')) continue;
    for (const line of readFileSync(join(dir, f), 'utf8').split(/\r?\n/)) {
      const m = line.match(/^#define\s+(\w+)\s+(.+?)\s*(?:\/\/.*)?$/);
      if (m) raw.push([m[1], m[2].replace(/\/\*.*?\*\//g, '').trim()]);
    }
  }
  const defs = new Map();
  for (let pass = 0; pass < 8; pass++) {
    for (const [n, e] of raw) {
      if (defs.has(n)) continue;
      const s = e.replace(/\b[A-Za-z_]\w*\b/g, (w) => (defs.has(w) ? String(defs.get(w)) : `__${w}`));
      if (/__|"|\bsizeof\b/.test(s) || !/^[\s\dxXa-fA-F+\-*()<>|&~]+$/.test(s)) continue;
      try { defs.set(n, Function(`return (${s})`)()); } catch { /* not a number */ }
    }
  }
  return defs;
}

// ---------------------------------------------------------------- the file
const hex = (n, w = 2) => `0x${n.toString(16).padStart(w, '0')}`;
export function render(game, parts) {
  const L = [];
  L.push(`-- Script-reading tables for tools/story-scan.mjs`);
  L.push(`-- GENERATED by tools/gen-story.mjs; do not edit by hand.`);
  L.push(`-- Source (reference only): pret ${game !== 'bpee' ? 'pokefirered' : 'pokeemerald'} master ${parts.masterCommit}, symbols ${parts.symbolsCommit}. Game: ${game.toUpperCase()}.`);
  L.push(`-- cmds [opcode] = { macro name, byte length or false }; tb [type] = { 4-byte pointers, continuation-script index or -1, rematch 0/1 };`);
  L.push(`-- specials = names in gSpecials order; maps/scripts keys are "group.map" and "group.map:o|c|b|f<n>" (object, coord, bg event, ON_FRAME entry).`);
  L.push(`return {`);
  L.push(`  cmds = {`);
  for (const op of [...parts.cmds.keys()].sort((a, b) => a - b)) {
    const c = parts.cmds.get(op);
    L.push(`    [${hex(op)}] = { "${c.name}", ${c.len === null ? 'false' : c.len} },`);
  }
  L.push(`  },`, `  tb = {`);
  for (const t of [...parts.tb.keys()].sort((a, b) => a - b)) {
    const v = parts.tb.get(t);
    L.push(`    [${t}] = { ${v.n}, ${v.script}, ${v.rematch ? 1 : 0} },`);
  }
  // natives [function] = { name, fixed argument bytes after the pointer, offset of the flags word or -1, the macro it stands for }:
  // only a build whose scripts pass arguments inline to callnative (a private generator)
  if (parts.natives?.size) {
    L.push(`  },`, `  natives = {`);
    for (const a of [...parts.natives.keys()].sort((x, y) => x - y)) { const n = parts.natives.get(a); L.push(`    [${hex(a, 8)}] = { "${n.name}", ${n.len}, ${n.flagsAt}, "${n.as}" },`); }
  }
  L.push(`  },`, `  specials = {`);
  parts.specials.forEach((s) => L.push(`    "${s}",`));
  L.push(`  },`, `  maps = {`);
  const keys = (m) => [...m.keys()].sort((a, b) => { const [x1, y1] = a.split(/[.:]/).map(Number); const [x2, y2] = b.split(/[.:]/).map(Number); return x1 - x2 || y1 - y2 || (a < b ? -1 : a > b ? 1 : 0); });
  for (const k of keys(parts.maps)) L.push(`    ["${k}"] = "${parts.maps.get(k)}",`);
  L.push(`  },`, `  flags = {`);
  for (const id of [...parts.flags.keys()].sort((a, b) => a - b)) L.push(`    [${hex(id, 3)}] = "${parts.flags.get(id)}",`);
  L.push(`  },`, `  vars = {`);
  for (const id of [...parts.vars.keys()].sort((a, b) => a - b)) L.push(`    [${hex(id, 4)}] = "${parts.vars.get(id)}",`);
  L.push(`  },`, `  scripts = {`);
  for (const k of keys(parts.scripts)) L.push(`    ["${k}"] = "${parts.scripts.get(k)}",`);
  L.push(`  },`, `}`, '');
  return L.join('\n');
}

const gitCommit = async (dir) => {
  const { execSync } = await import('node:child_process');
  try { return execSync('git rev-parse --short=8 HEAD', { cwd: dir, windowsHide: true, stdio: ['ignore', 'pipe', 'ignore'] }).toString().trim(); } catch { return 'unknown'; }
};

async function main() {
  const argv = process.argv.slice(2);
  let game = 'bpee', check = false;
  const args = [];
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === '--check') check = true;
    else if (argv[i] === '--game') game = argv[++i];
    else args.push(argv[i]);
  }
  const [pret, pretSyms] = args;
  if (!GAMES[game] || !pret || !pretSyms) { console.error('usage: node tools/gen-story.mjs [--game bpee|bpre|bpge] [--check] <pret-master> <pret-symbols>'); process.exit(2); }
  const rec = readRoms().find((r) => r.id === GAMES[game].rom);
  const { cmds, aliases } = parseCommands(pret);
  const tb = parseTrainerTypes(pret);
  const specials = parseSpecials(pret);
  const maps = parseMapNames(pret);
  const parts = { cmds, tb, specials, maps, flags: new Map(), vars: new Map(), scripts: new Map(),
    masterCommit: await gitCommit(pret), symbolsCommit: await gitCommit(pretSyms) };
  // pass 1: no names yet
  const g = loadGame(rec.id, { data: parseDataFromParts(parts) });
  const sym = new Map(); // address -> labels
  for (const line of readFileSync(join(pretSyms, GAMES[game].pret), 'utf8').split(/\r?\n/)) {
    const m = line.match(/^([0-9a-f]{8}) (\w) ([0-9a-f]{8}) (\S+)$/);
    if (m) { const a = parseInt(m[1], 16); (sym.get(a) ?? sym.set(a, []).get(a)).push(m[4]); }
  }
  const defs = parseDefines(pret);
  const byValue = (prefix, lo, hi) => {
    const out = new Map();
    for (const [n, v] of defs) if (n.startsWith(prefix) && v >= lo && v < hi && !out.has(v)) out.set(v, n.slice(prefix.length));
    return out;
  };
  const flagNames = byValue('FLAG_', 0, 0x1000), varNames = byValue('VAR_', 0x4000, 0x8000);
  // pass 2: the scan says which roots are story and which ids they touch
  const res = scan(g);
  for (const r of res.rows) {
    const labels = sym.get(r.addr) ?? [];
    const pick = labels.find((n) => /_EventScript_|_MapScripts|EventScript/.test(n)) ?? labels[0];
    if (pick) parts.scripts.set(r.key, pick);
  }
  let missing = 0;
  for (const id of res.touchedFlags) { if (flagNames.has(id)) parts.flags.set(id, flagNames.get(id)); else missing++; }
  for (const id of res.touchedVars) { if (varNames.has(id)) parts.vars.set(id, varNames.get(id)); else missing++; }
  const text = render(game, parts);
  const out = dataPath(rec, 'storyscan').replace(/\\/g, '/');
  const target = game === 'bpee' ? join(root, 'lua/data/storyscan.lua') : out;
  if (check) {
    const have = existsSync(target) ? readFileSync(target, 'utf8').replace(/\r\n/g, '\n') : null;
    if (have !== text) { console.error(`gen-story: ${target} does not reproduce; run without --check`); process.exit(1); }
    console.log('gen-story: storyscan.lua is up to date');
    return;
  }
  writeFileSync(target, text);
  console.log(`gen-story: wrote ${target}: ${cmds.size} commands (${aliases.length} aliases), ${tb.size} trainer types, ${specials.length} specials, ${maps.size} maps, ${parts.scripts.size} script labels, ${parts.flags.size} flags, ${parts.vars.size} vars; ${missing} touched ids without a name`);
}

// the data object loadGame accepts for pass 1
function parseDataFromParts(p) {
  const d = { cmds: {}, tb: {}, specials: p.specials, flags: {}, vars: {}, maps: {}, scripts: {} };
  for (const [op, c] of p.cmds) d.cmds[op] = { name: c.name, len: c.len };
  for (const [t, v] of p.tb) d.tb[t] = { n: v.n, script: v.script, rematch: v.rematch };
  for (const [k, v] of p.maps) d.maps[k] = v;
  return d;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) main();
