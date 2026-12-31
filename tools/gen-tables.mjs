#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Generates the data tables of one game from a pret checkout (used only as a reference).
//
//   node tools/gen-tables.mjs [--game <id>] [--check] [--header] <pret-master> <pret-symbols>
//
// --game <id>    which game and revision (tools/games/<id>.mjs); default bpee. bpre = FireRed rev0.
// <pret-master>  checkout of the master branch (include/constants, data/maps, data/scripts)
// <pret-symbols> checkout of the symbols branch (the game's .sym file)
// --check        generates in memory and fails if a committed file differs (nothing is written)
// --header       also writes game_syms.h next to the data when the config leaves it off (no stub is built for the game yet)
//
// Outputs (committed), under the game's out.dir (lua/data for BPEE, lua/data/<id> for the others):
//   flags.lua      flag and var sync policy
//   onetime.lua    "one-time" scripts (trainers and story)
//   symbols.lua    addresses and constants used by Lua
//   npc.lua        class of each movement type (look, wander, ...), by pret's name (tools/npc-classes.mjs)
//   game_syms.h    the same addresses/constants for the Thumb code (patches/game_syms.h for BPEE)
//
// Only DATA is generated (ids, addresses). No pret code is copied into the repo.
// Requires arm-none-eabi-gcc (ARM_GCC variable or on the PATH) to evaluate the constants with the
// C preprocessor, which is the only reliable way to resolve expressions like (START + 0x1F).
// Everything that differs between games is in tools/games/<id>.mjs.
import { spawnSync } from 'node:child_process';
import { readFileSync, readdirSync, writeFileSync, mkdtempSync, existsSync, mkdirSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { parseArgs, commit, writer, root } from './games/index.mjs';
import { cEnumValue } from './c-enum.mjs';
import { parseMovementTypes, parseMovementActions, renderLua as renderNpcLua } from './npc-classes.mjs';
import { LEGEND_GEN3, legendLine } from './games/legend-dex.mjs';

const opts = parseArgs(process.argv.slice(2));
const G = opts.game;
const [pretMaster, pretSymbols] = opts.args;
if (!pretMaster || !pretSymbols) {
  console.error('usage: node tools/gen-tables.mjs [--game <id>] [--check] [--header] <pret-master> <pret-symbols>');
  process.exit(2);
}
const gcc = process.env.ARM_GCC || 'arm-none-eabi-gcc';
const masterCommit = commit(pretMaster);
const symbolsCommit = commit(pretSymbols);

// ---------------------------------------------------------------- symbols
const syms = new Map();
const symSize = new Map();
const symAll = new Map(); // every copy of a name: statics of several files share one (FireRed's controllers)
for (const line of readFileSync(join(pretSymbols, G.pret.sym), 'utf8').split(/\r?\n/)) {
  const m = line.match(/^([0-9a-f]{8}) (\w) ([0-9a-f]{8}) (\S+)$/);
  if (!m) continue;
  const e = { addr: parseInt(m[1], 16), size: parseInt(m[3], 16) };
  syms.set(m[4], e.addr); symSize.set(m[4], e.size);
  if (!symAll.has(m[4])) symAll.set(m[4], []);
  symAll.get(m[4]).push(e);
}
// The name the client uses -> the name in this game's pret tree (G.alias; most are the same). 'Name@Neighbor' is the copy of
// Name nearest to Neighbor (a static in the same file); 'Name#N' the N-th copy by address (tools/port-syms.mjs spells it so).
const pretName = (n) => (G.alias && G.alias[n]) || n;
const lookup = (r) => {
  const site = r.match(/^(\w+)\+0x([0-9a-f]+)$/); // Name+0xOFF: an instruction inside a function (the site's offset in this game)
  if (site) { const b = lookup(site[1]); return b && { addr: b.addr + parseInt(site[2], 16), size: 2 }; }
  const [name, near] = r.split('@');
  const nth = !near && name.match(/^(\w+)#(\d+)$/);
  if (nth) return [...(symAll.get(nth[1]) ?? [])].sort((x, y) => x.addr - y.addr)[nth[2] - 1] ?? null;
  if (!near) return syms.has(name) ? { addr: syms.get(name), size: symSize.get(name) } : null;
  if (!symAll.has(name) || !syms.has(near)) return null;
  const at = syms.get(near);
  return symAll.get(name).reduce((b, e) => (Math.abs(e.addr - at) < Math.abs(b.addr - at) ? e : b));
};
const sym = (n) => {
  const r = pretName(n), e = lookup(r);
  if (!e) throw new Error(`symbol missing from ${G.pret.sym}: ${r}${r === n ? '' : ` (the client's ${n})`}`);
  return e.addr;
};
const sizeOf = (n) => lookup(pretName(n))?.size;

// Symbols used by Lua and/or the Thumb code. Function = true: it is Thumb code (called with bit 0).
// the damage oracle's symbols (G.oracle, patches/oracle.c) go last, only where the config carries it; then
// the difficulty runner's (G.tune, tools/games/bpee.mjs tune), a subset of the oracle's, so the order of a game with both is unchanged
const SYMS = { ...G.syms, ...(G.oracle?.syms ?? {}), ...(G.tune?.syms ?? {}) };
// ROM literals that Lua changes ONLY for the duration of a pair battle
const LITERALS = G.literals;
// Hooks
const HOOKS = G.hooks;
const VENEER = G.veneer;
const symOut = {};
for (const n of Object.keys(SYMS)) symOut[n] = sym(n);

// ------------------------------------------------- evaluation with the preprocessor
function evalConsts(names, headers) {
  const dir = mkdtempSync(join(tmpdir(), 'gen-tables-'));
  const src = join(dir, 'c.c');
  const body = headers.map((h) => `#include "${h}"`).join('\n') + '\n' +
    names.map((n, i) => `const unsigned long v${i} = (unsigned long)(${n}) + 0x40000000ul;`).join('\n') + '\n';
  writeFileSync(src, body);
  // Some headers include files that the pret build generates (map_event_ids.h, ...):
  // they are replaced by empty files; they only define local ids that are not needed here.
  const stub = join(dir, 'stub');
  mkdirSync(join(stub, 'constants'), { recursive: true });
  let r;
  for (let tries = 0; tries < 12; tries++) {
    r = spawnSync(gcc, ['-S', '-o', '-', ...(G.cflags ?? []), '-I', join(pretMaster, 'include'), '-idirafter', stub, src],
      { encoding: 'utf8', maxBuffer: 1 << 28, windowsHide: true });
    const miss = r.status !== 0 && r.stderr.match(/fatal error: (constants\/\w+\.h): No such file/);
    if (!miss) break;
    writeFileSync(join(stub, miss[1]), '');
  }
  if (r.status !== 0) throw new Error(`gcc failed evaluating constants:\n${r.stderr.slice(0, 2000)}`);
  const out = new Map();
  const lines = r.stdout.split(/\r?\n/);
  for (let i = 0; i < lines.length; i++) {
    const m = lines[i].match(/^v(\d+):$/);
    if (!m) continue;
    for (let j = i + 1; j < lines.length; j++) {
      const w = lines[j].match(/^\s*\.word\s+(-?\d+)/);
      if (w) { out.set(names[Number(m[1])], (Number(w[1]) >>> 0) - 0x40000000); break; }
      if (/^v\d+:/.test(lines[j])) break;
    }
  }
  for (const n of names) if (!out.has(n)) throw new Error(`constant without a value: ${n}`);
  return out;
}
// The constants the Lua client and the stub read (G.consts): 'NAME' (key = pret name), [key, 'EXPR'] or [key, number]
// [key, { enum: 'src/file.c', name }] is an enumerator of a C source file in this game's own pret tree (tools/c-enum.mjs)
const enumConst = ([k, e]) => (e && typeof e === 'object' ? [k, cEnumValue(readFileSync(join(pretMaster, e.enum), 'utf8'), e.name)] : [k, e]);
const constList = [...G.consts.map((e) => (typeof e === 'string' ? [e, e] : enumConst(e))),
  ...G.giftConsts.map((n) => [n, n]), ...G.tradeConsts.map((n) => [n, n]), ...(G.oracle?.consts ?? [])];
const HEADERS = G.headers;
const defNames = (file, re) => [...readFileSync(join(pretMaster, 'include', file), 'utf8')
  .matchAll(re)].map((m) => m[1]);

const flagNames = defNames('constants/flags.h', /^#define (FLAG_\w+)\s/gm);
const varNames = defNames('constants/vars.h', /^#define (VAR_\w+)\s/gm);
const trainerNames = defNames('constants/opponents.h', /^#define (TRAINER_\w+)\s/gm)
  .filter((n) => !/^TRAINER_(FLAGS|PIC|CLASS|BACK)_/.test(n));

const CONST_NAMES = [
  'FLAGS_COUNT', 'TRAINER_FLAGS_START', 'MAX_TRAINERS_COUNT', 'VARS_START',
  ...G.flags.named,
  ...constList.map(([, e]) => e).filter((e) => typeof e === 'string'),
  ...LITERALS.flatMap((l) => [l.value, l.clear]),
  ...Object.values(G.gifts ?? {}).flat(),
  ...(G.giftOnce ?? []).flatMap((r) => r.slice(2)),
];
const vals = evalConsts([...new Set([...CONST_NAMES, ...flagNames, ...varNames, ...trainerNames])], HEADERS);
const C = (n) => vals.get(n);
const FLAGS_COUNT = C('FLAGS_COUNT');
const VARS_START = C('VARS_START');
const VARS_COUNT = G.vars.count;
const TRAINER_FLAGS_START = C('TRAINER_FLAGS_START');

// A var the client uses for its own state must be unreferenced in the whole pret tree, unless pret itself calls it unused
// (the name matches G.vars.unused). The scan runs only for the vars the config picks by a plain name.
{
  const unusedRe = new RegExp(G.vars.unused);
  const picked = [...new Set(constList.filter(([k, e]) => /^VAR_COOP_/.test(k) && typeof e === 'string' && !unusedRe.test(e)).map(([, e]) => e))];
  if (picked.length) {
    const left = new Set(picked);
    const walk = (d) => {
      for (const e of readdirSync(d, { withFileTypes: true })) {
        const p = join(d, e.name);
        if (e.isDirectory()) { if (!['.git', 'graphics', 'sound', 'build', 'tools'].includes(e.name)) walk(p); continue; }
        if (!/\.(c|h|inc|s|json|txt|pory|mk)$/i.test(e.name) || /(^|[\\/])constants[\\/]vars\.h$/.test(p)) continue;
        const text = readFileSync(p, 'utf8');
        for (const n of [...left]) {
          if (new RegExp(`\\b${n}\\b`).test(text) || new RegExp(`\\b0x${C(n).toString(16)}\\b`, 'i').test(text)) left.delete(n);
        }
      }
    };
    for (const d of ['src', 'include', 'data', 'asm']) if (existsSync(join(pretMaster, d))) walk(join(pretMaster, d));
    if (left.size !== picked.length) {
      throw new Error(`the config picks vars that pret references: ${picked.filter((n) => !left.has(n)).join(', ')}`);
    }
  }
}

// ---------------------------------------------------------------- flag policy
// Values: '0' not synced, '1' shared (union on join), '2' shared (the host wins on join).
const PER_PLAYER_FLAGS = G.flags.perPlayer;
const TRANSIENT_FLAGS = G.flags.transient;
for (const n of [...PER_PLAYER_FLAGS, ...TRANSIENT_FLAGS]) {
  if (!vals.has(n)) throw new Error(`the exclusion list names a flag that no longer exists: ${n}`);
}
// Unique legendaries: with the rule `legendaries = "each"` (default) these flags are not
// shared (lib/flagpolicy.lua); with "thrower" they follow the normal policy. The ones that close the encounter (DEFEATED/CAUGHT) and those
// of the map object that shows it (HIDE_).
const LEGEND_FLAGS = G.flags.legend;
for (const n of LEGEND_FLAGS) if (!vals.has(n)) throw new Error(`the legendaries list names a flag that no longer exists: ${n}`);
const skipRe = new RegExp(G.flags.skip);
const toggleRe = new RegExp(G.flags.toggle);
const flagPolicy = new Array(FLAGS_COUNT).fill('0');
const flagNameById = new Map();
for (const n of flagNames) {
  const id = C(n);
  if (id >= FLAGS_COUNT) continue; // special flags (not saved in the array)
  if (!flagNameById.has(id)) flagNameById.set(id, n);
  if (id < G.flags.tempCount) continue; // temporary
  if (skipRe.test(n) || PER_PLAYER_FLAGS.includes(n) || TRANSIENT_FLAGS.includes(n)) continue;
  flagPolicy[id] = toggleRe.test(n) ? '2' : '1';
}
// Trainers with no name in flags.h (TRAINER_FLAGS_START + id) are already covered by range:
for (let i = 0; i < C('MAX_TRAINERS_COUNT'); i++) {
  const id = TRAINER_FLAGS_START + i;
  if (id < FLAGS_COUNT) flagPolicy[id] = '1';
}

// ---------------------------------------------------------------- var policy
const SHARED_VAR_RE = new RegExp(G.vars.shared);
const NOT_SHARED_VARS = G.vars.notShared; // per-player states, minigames or unrelated to the story
const EXTRA_SHARED_VARS = G.vars.extraShared;
for (const n of [...NOT_SHARED_VARS, ...EXTRA_SHARED_VARS]) {
  if (!vals.has(n)) throw new Error(`the vars list names a var that no longer exists: ${n}`);
}
const RIDE_VARS = G.vars.rides ?? []; // own-scene vars a ride sets for the one who takes it
const ONCE_SHARED_VARS = G.vars.onceShared ?? []; // own-scene vars a published version still shared as story
const OWN_SCENE_VARS = G.vars.ownScenes ?? []; // per-player states whose scenes are each player's own
for (const n of OWN_SCENE_VARS) {
  if (!vals.has(n)) throw new Error(`the own-scene vars list names a var that no longer exists: ${n}`);
  if (!NOT_SHARED_VARS.includes(n)) throw new Error(`an own-scene var must be not shared: ${n}`);
}
// a boat's own state that is each player's own (G.vars.ferries): which side of the FireRed pier's ticket guard they stand on
const FERRY_OWN_VARS = (G.vars.ferries ?? []).flatMap((f) => f.state).filter((n) => NOT_SHARED_VARS.includes(n));
const UNUSED_VAR_RE = new RegExp(G.vars.unused);
const varPolicy = new Array(VARS_COUNT).fill('0');
const varNameById = new Map();
for (const n of varNames) {
  const id = C(n) - VARS_START;
  if (id < 0 || id >= VARS_COUNT) continue;
  if (!varNameById.has(id)) varNameById.set(id, n);
  if (id < G.vars.tempCount) continue; // temporary
  if (UNUSED_VAR_RE.test(n)) continue;
  if ((SHARED_VAR_RE.test(n) && !NOT_SHARED_VARS.includes(n)) || EXTRA_SHARED_VARS.includes(n)) varPolicy[id] = '1';
}

// ---------------------------------------------------------------- one-time scripts
const mapsDir = join(pretMaster, 'data', 'maps');
const labelBody = new Map(); // label -> lines
const labelFile = new Map(); // label -> its scripts file
const labelNext = new Map(); // label -> the label below it in its file (a script without an `end` runs on into it)
const equs = new Map(); // file -> Map(.equ name -> value): a map's own names for its temp vars (FireRed's Oak's lab)
const readScripts = (file, bodies = labelBody) => {
  let cur = null, last = null;
  for (const raw of readFileSync(file, 'utf8').split('\n')) {
    const line = raw.replace(/@.*$/, '').trim();
    const e = line.match(/^\.equ\s+(\w+)\s*,\s*(\w+)/);
    if (e) { if (!equs.has(file)) equs.set(file, new Map()); equs.get(file).set(e[1], e[2]); continue; }
    const m = line.match(/^(\w+)::?$/);
    if (m) { if (last) labelNext.set(last, m[1]); last = m[1]; cur = []; bodies.set(m[1], cur); labelFile.set(m[1], file); continue; }
    if (cur && line) cur.push(line);
  }
};
for (const d of readdirSync(mapsDir)) {
  const f = join(mapsDir, d, 'scripts.inc');
  if (existsSync(f)) readScripts(f);
}
for (const f of readdirSync(join(pretMaster, 'data', 'scripts'))) {
  if (f.endsWith('.inc')) readScripts(join(pretMaster, 'data', 'scripts', f));
}
// The scripts every map calls ("the bag is full", an empty return): read only to follow a scene to its end (`runs`)
const commonBody = new Map();
readScripts(join(pretMaster, 'data', 'event_scripts.s'), commonBody);

// Flags a new game already sets (G.flags.preset: the reset script's setflag lines): never a "done" mark, or the scene would read as
// done from the start (FireRed's FLAG_HIDE_OAK_IN_PALLET_TOWN, set by EventScript_ResetAllMapFlags, is the last flag Oak's
// trigger sets). Emerald has no preset list: its table stays as it was.
const presetFlags = new Set();
if (G.flags.preset) {
  // only that label is read (the file's other labels are not map scripts and must not enter the one-time table)
  let inLabel = false;
  for (const raw of readFileSync(join(pretMaster, G.flags.preset.file), 'utf8').split('\n')) {
    const line = raw.replace(/@.*$/, '').trim(), l = line.match(/^(\w+)::?$/);
    if (l) { inLabel = l[1] === G.flags.preset.label; continue; }
    const m = inLabel && line.match(/^setflag\s+(FLAG_\w+)/);
    if (m) presetFlags.add(m[1]);
  }
  if (!presetFlags.size) throw new Error(`${G.flags.preset.label} sets no flag in ${G.flags.preset.file}`);
}

const isSharedFlag = (n) => {
  const id = vals.get(n);
  return id !== undefined && id < FLAGS_COUNT && flagPolicy[id] !== '0';
};
const isSharedVar = (n) => {
  const id = vals.get(n) - VARS_START;
  return vals.has(n) && id >= 0 && id < VARS_COUNT && varPolicy[id] === '1';
};

const STORY = G.story || {};
const SAILINGS = new Set(STORY.sailings ?? []); // the specials that carry this player over the sea (FireRed's Seagallop)
// Every flag name a reader mentions, per flag: the script labels that read it (anything but setflag / clearflag) and the lines of
// C code and data outside the scripts that name it (a FlagSet / FlagClear is a write). A flag whose readers all lie in the
// labels one root reaches carries nothing for any other script: a flavour flag.
const flagReaders = new Map(); // flag -> Set(label) | '*' (read outside the scripts)
const readerOf = (n) => flagReaders.get(n) ?? flagReaders.set(n, new Set()).get(n);
if (STORY.services) {
  for (const [label, lines] of labelBody) {
    for (const line of lines) {
      const cmd = line.match(/^(\w+)/)?.[1];
      if (cmd === 'setflag' || cmd === 'clearflag') continue;
      for (const m of line.matchAll(/\bFLAG_\w+/g)) readerOf(m[0]).add(label);
    }
  }
  const outside = (d) => {
    for (const e of readdirSync(d, { withFileTypes: true })) {
      const p = join(d, e.name);
      if (e.isDirectory()) { if (!['.git', 'graphics', 'sound', 'build', 'tools'].includes(e.name)) outside(p); continue; }
      if (!/\.(c|h|json|inc|s)$/i.test(e.name) || /(^|[\\/])constants[\\/]flags\.h$/.test(p)) continue;
      // the scripts were read above; map.json files are read here (an object's `flag` field hides it: a reader)
      if (e.name === 'scripts.inc' || (/[\\/]data[\\/]scripts[\\/]/.test(p) && e.name.endsWith('.inc'))) continue;
      for (const line of readFileSync(p, 'utf8').split('\n')) {
        if (/Flag(Set|Clear)\(\s*FLAG_\w+\s*\)/.test(line) && !/FlagGet|FlagToggle/.test(line)) continue;
        for (const m of line.matchAll(/\bFLAG_\w+/g)) flagReaders.set(m[0], '*');
      }
    }
  };
  for (const d of ['src', 'include', 'data']) if (existsSync(join(pretMaster, d))) outside(join(pretMaster, d));
}
// What makes a script a service: a heal or a shop. A gift (giveitem, givemon) is not: its "received" flag is a once-only gate that
// the partner must not inherit through the flag sync, and a tutor or a trade needs the party screen of a scene.
const PER_PLAYER_ACT = /^pokemart\w*$/;
const PER_PLAYER_SPECIAL = /^special(?:var)?\s+(?:\w+\s*,\s*)?HealPlayerParty\b/;

// Follows goto/call (and, with story.cases, each `case value, label` of a `switch`) to a certain depth within the known labels.
// found.reach: every label walked; found.flags: the shared flags set; found.varWrite: a shared var written; found.acts: a
// per-player act (heal, items, money, a shop); found.warp / found.battle: effects that are never a service.
function analyse(label, ext = false) {
  const maxDepth = ext ? 10 : 4;
  const seen = new Set();
  const found = { trainer: null, flags: [], vars: false, varWrite: false, rematchOnly: false, reach: seen, acts: false, warp: false, battle: false, give: null };
  const walk = (l, depth, viaCase) => {
    if (seen.has(l) || depth > maxDepth || !labelBody.has(l)) return;
    seen.add(l);
    for (const line of labelBody.get(l)) {
      let m = line.match(/^trainerbattle_(\w+)\s+(TRAINER_\w+)/) || line.match(/^trainerbattle\s+(\w+)\s*,\s*(TRAINER_\w+)/);
      if (m) {
        const rematch = /rematch/i.test(m[1]) || /^TRAINER_BATTLE_REMATCH/.test(m[1]);
        // a trainer behind a `case` is part of a story scene (Norman, the rivals), not a trainer who sees the player
        if (rematch) { if (!found.trainer) found.rematchOnly = true; }
        else if (!ext && !found.trainer && vals.has(m[2])) found.trainer = m[2];
        found.battle = true;
        continue;
      }
      m = line.match(/^setflag\s+(FLAG_\w+)/);
      if (m && isSharedFlag(m[1])) found.flags.push(m[1]);
      m = line.match(/^setvar\s+(VAR_\w+)/);
      if (m && isSharedVar(m[1])) found.vars = true;
      m = line.match(/^(?:setvar|addvar|subvar|copyvar)\s+(VAR_\w+)/);
      if (m && isSharedVar(m[1])) found.varWrite = true;
      if (m && RIDE_VARS.includes(m[1])) found.ride = true;
      if (m && FERRY_OWN_VARS.includes(m[1])) found.ferry = true;
      if (SAILINGS.has(line.match(/^special\s+(\w+)/)?.[1])) found.sails = true;
      if (/^(?:msgbox|message|applymovement)\b/.test(line)) found.shows = true;
      if (/^(?:dowildbattle|setwildbattle)\b/.test(line)) found.battle = true;
      if (/^warp\w*\b/.test(line)) found.warp = true;
      if (!found.give && /^givemon\b/.test(line)) found.give = l; // the label that gives a Pokemon (story.picks)
      const cmd = line.match(/^(\w+)/)?.[1];
      if (PER_PLAYER_ACT.test(cmd || '') || PER_PLAYER_SPECIAL.test(line)) found.acts = true;
      m = line.match(/^(?:goto|call)(?:_if_\w+)?\s+(?:[^,]+,\s*){0,2}?(\w+)\s*$/);
      if (m) { walk(m[1], depth + 1, viaCase); continue; }
      m = ext ? line.match(/^case\s+[^,]+,\s*(\w+)\s*$/) : null;
      if (m) walk(m[1], depth + 1, true);
    }
  };
  walk(label, 0, false);
  return found;
}

const isAct = (line) => PER_PLAYER_ACT.test(line.match(/^(\w+)/)?.[1] || '') || PER_PLAYER_SPECIAL.test(line);

// Can a line that `hit` accepts (a per-player act by default: heal, items, money, a shop) be reached from `root` when flag `f` is
// set (assume = true) or clear (false)?
// A path-sensitive walk of the script text: goto / call with their returns, `goto_if_set` / `call_if_set` and their unset forms
// decided by the assumption for `f` and forked for any other flag, every other condition forked, each `case` of a `switch`
// forked with the fall-through kept. The difference between a service and a once-only gift: the nurse heals whether or not she
// already mentioned the Gold Card, a gift giver only gives while its "received" flag is clear.
function actReachable(root, f, assume, hit = isAct) {
  const seen = new Set();
  const work = [{ l: root, i: 0, st: [] }];
  for (let steps = 0; work.length && steps < 20000; steps++) {
    const w = work.pop();
    const body = labelBody.get(w.l);
    if (!body || w.i >= body.length) continue;
    const key = `${w.l}:${w.i}:${w.st.join('>')}`;
    if (seen.has(key)) continue;
    seen.add(key);
    const line = body[w.i];
    const cmd = line.match(/^(\w+)/)?.[1] || '';
    if (hit(line)) return true;
    const next = { l: w.l, i: w.i + 1, st: w.st };
    if (cmd === 'end' || cmd === 'endscript' || cmd === 'gotostd') continue;
    if (cmd === 'return') { if (w.st.length) { const r = w.st[w.st.length - 1]; work.push({ l: r.l, i: r.i, st: w.st.slice(0, -1) }); } continue; }
    let m = line.match(/^goto\s+(\w+)\s*$/);
    if (m) { work.push({ l: m[1], i: 0, st: w.st }); continue; }
    m = line.match(/^call\s+(\w+)\s*$/);
    if (m) { work.push({ l: m[1], i: 0, st: [...w.st, next] }); continue; }
    m = line.match(/^(goto|call)_if_(\w+)\s+(.*)$/);
    if (m) {
      const parts = m[3].split(',').map((x) => x.trim()), to = parts[parts.length - 1];
      const isFlag = (m[2] === 'set' || m[2] === 'unset') && parts.length === 2;
      const taken = isFlag && parts[0] === f ? (m[2] === 'set') === assume : null; // null: either
      const jump = { l: to, i: 0, st: m[1] === 'call' ? [...w.st, next] : w.st };
      if (taken !== false) work.push(jump);
      if (taken !== true) work.push(next);
      continue;
    }
    m = line.match(/^case\s+[^,]+,\s*(\w+)\s*$/);
    if (m) work.push({ l: m[1], i: 0, st: w.st });
    work.push(next);
  }
  return false;
}

// A per-player service: it writes no shared var and no shared flag but flavour flags
// (flags no other script reads), it warps nowhere and starts no battle, and its per-player act (heal, items, money, a shop) is
// there whether each of those flags is set or clear. Never gated, never in lock-step: each player has their own.
function isService(label, a) {
  if (!STORY.services || a.trainer || a.varWrite || a.warp || a.battle || !a.acts || !a.flags.length) return false;
  return a.flags.every((n) => {
    const r = flagReaders.get(n);
    return (r === undefined || (r !== '*' && [...r].every((l) => a.reach.has(l)))) && actReachable(label, n, true) && actReachable(label, n, false);
  });
}

// A sailing: a script that reaches one of the sailing specials and writes nothing of the story but flavour flags (flags no other
// script reads: "the sailor has seen your ticket"). It takes this player only, so it is each player's own, as a service is. One that
// also writes a boat's own state (G.vars.ferries: FireRed's pier tiles, whose script is the ticket check of the S.S. Anne until she
// has left) is the boat's scene, kind 4: shared as any scene until the var of `open` says the boat only sails (lib/coop/lockstep.lua).
function isSailing(a, b) {
  if (!b.sails || a.trainer || b.varWrite || b.battle || b.give || !b.flags.length) return false;
  return b.flags.every((n) => {
    const r = flagReaders.get(n);
    return r === undefined || (r !== '*' && [...r].every((l) => b.reach.has(l)));
  });
}

// A switch (Pokemon Mansion's statues): a script whose whole effect on the story is one shared flag that it sets while clear and
// clears while set. Nothing in it happens once, so it is no scene to run together: the flag is no "done" mark (a second press would
// be "already done"), and whoever stands there presses it alone; the flag sync carries the switch to the partner. It keeps kind 0,
// like a service. Not a switch: one that also writes a shared var or another shared flag, warps, battles or gives something (Mauville
// Gym's floor switches write a var too).
const GIVES = /^(?:give\w+|additem|addmoney|addcoins|addpc\w*|finditem|removeitem|takeitem|trade\w*)\b/;
function isSwitch(label, a) {
  const flags = [...new Set(a.flags)], f = flags[0];
  if (flags.length !== 1 || a.trainer || a.vars || a.varWrite || a.warp || a.battle || a.acts || a.give) return false;
  for (const l of a.reach) for (const line of labelBody.get(l)) {
    const c = line.match(/^clearflag\s+(FLAG_\w+)/);
    if (GIVES.test(line) || (c && c[1] !== f && isSharedFlag(c[1]))) return false;
  }
  const writes = (cmd) => (line) => line.match(/^(\w+)\s+(FLAG_\w+)/)?.[1] === cmd && line.match(/^\w+\s+(FLAG_\w+)/)[1] === f;
  return actReachable(label, f, false, writes('setflag')) && !actReachable(label, f, true, writes('setflag'))
    && actReachable(label, f, true, writes('clearflag')) && !actReachable(label, f, false, writes('clearflag'));
}

// ---- the mark that ends a scene ------------------------------------------------------------------------------------------
// A scene's "done" flag must say that nothing shared is left to do in its script: the partner's game refuses a scene that is done.
// A script may mark itself on its first talk and go on from its second one (Steven in Mossdeep's Space Center), so the flag it sets
// first is not always the one that ends it. `runs` follows the script text from `start` (what is known of flags and vars when it
// starts; the rest forks both ways) as the reader of lib/follow.lua does with the bytecode. It returns the states it can end in, and
// whether some way writes a shared flag or var to a value it is not known to have.
const NOT_KEPT = /^!|^VAR_(RESULT|FACING|LAST_TALKED|0x8|TEMP_|ITEM_ID)|^FLAG_(TEMP|DAILY)_/; // a daily flag is clear again tomorrow
const num = (x) => (/^(0x[0-9A-Fa-f]+|\d+)$/.test(x) ? Number(x) : vals.get(x));
const RUN_STEPS = 60000;
function runs(root, start, objFlag) {
  const ends = new Map(), seen = new Set(), work = [{ l: root, i: 0, st: [], k: start }];
  let writes = null, steps = 0;
  const keep = (k) => Object.fromEntries(Object.entries(k).filter(([n]) => !NOT_KEPT.test(n)).sort(([x], [y]) => (x < y ? -1 : 1)));
  while (work.length) {
    if (++steps > RUN_STEPS) return { ends: [...ends.values()], writes: writes ?? 'too long to read', cut: true };
    const w = work.pop();
    const body = labelBody.get(w.l) ?? commonBody.get(w.l);
    const over = () => { const e = keep(w.k); ends.set(JSON.stringify(e), e); };
    if (!body) { over(); continue; }
    if (w.i >= body.length) { const n = labelNext.get(w.l); if (n) work.push({ ...w, l: n, i: 0 }); else over(); continue; }
    const key = `${w.l}:${w.i}:${w.st.map((r) => `${r.l}:${r.i}`).join('>')}:${JSON.stringify(w.k)}`;
    if (seen.has(key)) continue;
    seen.add(key);
    const line = body[w.i], cmd = line.match(/^(\w+)/)?.[1] || '';
    const args = line.slice(cmd.length).split(',').map((x) => x.trim()).filter(Boolean);
    const next = { ...w, i: w.i + 1 };
    const know = (n, v) => ({ ...next, k: { ...w.k, [n]: v } });
    const forget = (n) => { const k = { ...w.k }; delete k[n]; return { ...next, k }; };
    const to = (l, call, k = w.k) => ({ l, i: 0, st: call ? [...w.st, { l: w.l, i: w.i + 1 }] : w.st, k });
    if (cmd === 'end' || cmd === 'endscript' || cmd === 'gotostd') { over(); continue; }
    if (cmd === 'return') { if (w.st.length) { const r = w.st[w.st.length - 1]; work.push({ l: r.l, i: r.i, st: w.st.slice(0, -1), k: w.k }); } else over(); continue; }
    if ((cmd === 'goto' || cmd === 'call') && args.length === 1) { work.push(to(args[0], cmd === 'call')); continue; }
    let m = cmd.match(/^(goto|call)_if_(\w+)$/);
    if (m) {
      const l = args[args.length - 1], call = m[1] === 'call', c = m[2], n = args[0];
      if ((c === 'set' || c === 'unset') && args.length === 2) {
        const on = c === 'set' ? 1 : 0;
        if (w.k[n] !== 1 - on) work.push(to(l, call, { ...w.k, [n]: on }));
        if (w.k[n] !== on) work.push(know(n, 1 - on));
        continue;
      }
      const v = w.k[n], x = num(args[1]);
      if (args.length === 3 && x !== undefined && v !== undefined) {
        const yes = { eq: v === x, ne: v !== x, lt: v < x, le: v <= x, gt: v > x, ge: v >= x }[c];
        if (yes !== false) work.push(to(l, call));
        if (yes !== true) work.push(next);
        continue;
      }
      const eq = args.length === 3 && x !== undefined ? { ...w.k, [n]: x } : w.k;
      work.push(to(l, call, c === 'eq' ? eq : w.k));
      if (c === 'eq' && n === 'VAR_FACING' && x !== undefined) { // one `goto_if_eq` for each of the four sides leaves no way past them
        const not = (w.k['!FACING'] ?? 0) | (1 << x);
        if (not !== 0b11110) work.push({ ...next, k: { ...w.k, '!FACING': not } });
        continue;
      }
      work.push(c === 'ne' ? { ...next, k: eq } : next);
      continue;
    }
    if (cmd === 'switch') { work.push({ ...next, sw: args[0] }); continue; }
    if (cmd === 'case') {
      const v = w.k[w.sw], x = num(args[0]);
      if (v === undefined || x === undefined || v === x) work.push(to(args[1], false, x !== undefined && w.sw ? { ...w.k, [w.sw]: x } : w.k));
      if (v === undefined || v !== x) work.push(next);
      continue;
    }
    if (cmd === 'setflag' || cmd === 'clearflag') {
      const v = cmd === 'setflag' ? 1 : 0;
      if (isSharedFlag(args[0]) && w.k[args[0]] !== v) writes ??= line;
      work.push(know(args[0], v));
      continue;
    }
    if (/^(setvar|addvar|subvar|copyvar|setorcopyvar|specialvar)$/.test(cmd)) {
      const old = w.k[args[0]], x = num(args[1]);
      const v = cmd === 'setvar' ? x : old === undefined || x === undefined ? undefined : cmd === 'addvar' ? old + x : cmd === 'subvar' ? old - x : undefined;
      if (isSharedVar(args[0]) && (v === undefined || v !== old)) writes ??= line;
      work.push(v === undefined ? forget(args[0]) : know(args[0], v));
      continue;
    }
    if (cmd === 'removeobject') { const f = objFlag(args[0]); work.push(f ? know(f, 1) : next); continue; } // the game sets the object's own flag
    for (const x of args) if (/^trainerbattle/.test(cmd) && /_EventScript_/.test(x) && labelBody.has(x)) work.push(to(x, false));
    work.push(next);
  }
  return { ends: [...ends.values()], writes };
}
// The ways into a script on its map: a person (there while the flag that hides them is clear), a trigger tile (while its var has its
// value), a sign. Returns what is known at each start.
function waysIn(map, label) {
  const list = [];
  for (const o of map.object_events || []) if (o.script === label) list.push(/^FLAG_/.test(o.flag) ? { [o.flag]: 0 } : {});
  for (const c of map.coord_events || []) if (c.script === label) list.push(/^VAR_/.test(c.var) && num(String(c.var_value)) !== undefined ? { [c.var]: num(String(c.var_value)) } : {});
  if ((map.bg_events || []).some((b) => b.script === label)) list.push({});
  return list;
}
// With flag f set by the script itself, what can a later run still write to the shared story? `left` is that
// line, `ends` says that some way sets f and nothing is left after any of them. (Neither: the script is too long to follow.)
function leftAfter(map, label, f) {
  const objs = map.object_events || [];
  const ways = waysIn(map, label);
  let set = false;
  for (const way of ways) {
    const objFlag = (id) => {
      const o = id === 'VAR_LAST_TALKED' ? objs.find((x) => x.script === label) : objs.find((x) => x.local_id === id) ?? objs[(num(id) ?? 0) - 1];
      return o && /^FLAG_/.test(o.flag) ? o.flag : null;
    };
    for (const end of runs(label, { ...way, [f]: 0 }, objFlag).ends) {
      if (end[f] !== 1) continue;
      set = true;
      for (const again of ways) {
        if (Object.entries(again).some(([n, v]) => n in end && end[n] !== v)) continue; // that way in is closed: the person is gone, the tile's var moved on
        const r = runs(label, { ...again, ...end }, objFlag);
        if (r.writes) return { left: r.cut ? null : r.writes, ends: false };
      }
    }
  }
  return { left: null, ends: set };
}

// kind 0 = a per-player service or a switch, 1 = trainer, 2 = shared story scene, 3 = a unique legendary's encounter (each player's own battle),
// 4 = a boat's scene that turns into a sailing (isSailing)
const oneTime = []; // { label, addr, flag, kind }
const stats = { trainer: 0, story: 0, service: 0, own: 0, boat: 0, noAddr: 0, rematchOnly: 0 };
const LEGEND_IDS = new Set(LEGEND_FLAGS.map((n) => C(n)));
const switches = [];
const goesOn = []; // scenes whose first flag does not end them
const seenLabels = new Set();
for (const d of readdirSync(mapsDir)) {
  const f = join(mapsDir, d, 'map.json');
  if (!existsSync(f)) continue;
  const map = JSON.parse(readFileSync(f, 'utf8'));
  const refs = [...(map.object_events || []), ...(map.coord_events || []), ...(STORY.cases ? map.bg_events || [] : [])]
    .map((e) => e.script).filter((s) => s && s !== '0x0' && /^\w+$/.test(s));
  for (const label of refs) {
    if (seenLabels.has(label)) continue;
    seenLabels.add(label);
    const a = analyse(label);
    const b = STORY.cases || STORY.services ? analyse(label, true) : a; // the longer reading: `case` followed, deeper
    const toggles = isSwitch(label, b);
    let kind = 0; let flag = 0;
    if (a.trainer) {
      kind = 1; flag = TRAINER_FLAGS_START + C(a.trainer);
    } else if (toggles || isService(label, b)) {
      kind = 0; flag = C(b.flags.find((n) => !/^FLAG_HIDE_/.test(n)) || b.flags[0]);
    } else if (isSailing(a, b)) {
      kind = b.ferry ? 4 : 0;
    } else if (b.ride && !b.flags.length && !b.vars && !b.varWrite) { // a ride (G.vars.rides): whoever asks, alone
      kind = 0;
    } else if (b.ferry && !b.flags.length && !b.vars && !b.varWrite) {
      // a boat's own state and nothing shared: a scene (the ticket check, both show theirs) when it shows something, nobody's when it does not
      kind = b.shows ? 2 : 0;
    } else if (a.flags.length || a.vars || (STORY.cases && (b.flags.length || b.vars))) {
      const w = a.flags.length || a.vars ? a : b; // the older reading decides the done flag of a row it already found
      kind = 2;
      // "done" = the first story flag it sets; the HIDE_ ones only if there is no other
      const marks = w.flags.filter((n) => !presetFlags.has(n));
      // (a "no room" flag, FLAG_NO_ROOM_FOR_*, marks the retry when the bag or party was full: it is set on the way to the gift, not
      // when the scene is done, and FireRed's script may walk its label first)
      const real = marks.find((n) => !/^FLAG_(HIDE|NO_ROOM)_/.test(n)) || marks.find((n) => !/^FLAG_HIDE_/.test(n)) || marks[0];
      flag = real ? C(real) : 0;
      // a unique legendary's encounter closes on a legend flag (G.flags.legend, not the HIDE_ ones): every player fights their own, so it is no shared
      // scene. The loader, the stub's table and Lua all read this one kind.
      const closer = w.flags.find((n) => LEGEND_IDS.has(C(n)) && !/^FLAG_HIDE_/.test(n));
      if (closer) { kind = 3; flag = C(closer); }
      else if (real && syms.has(label)) {
        const { left } = leftAfter(map, label, real);
        if (left) { // it goes on after that flag: the flag that does end it, or no "done" flag at all
          const all = [...new Set([...marks, ...b.flags.filter((n) => !presetFlags.has(n))])].filter((n) => !/^FLAG_NO_ROOM_/.test(n));
          const good = all.filter((n) => n !== real && leftAfter(map, label, n).ends);
          const end = good.find((n) => !/^FLAG_HIDE_/.test(n)); // (a HIDE_ flag comes and goes with the person)
          flag = end ? C(end) : 0;
          goesOn.push(`${label}: ${real} -> ${end ?? 'none'} (left: ${left})`);
        }
      }
    } else {
      if (a.rematchOnly) stats.rematchOnly++;
      continue;
    }
    if (!syms.has(label)) { stats.noAddr++; continue; }
    if (toggles) switches.push(label);
    oneTime.push({ label, addr: sym(label), flag, kind, map: d, object: (map.object_events || []).some((o) => o.script === label), b });
    if (kind === 1) stats.trainer++; else if (kind === 0) stats.service++; else if (kind === 3) stats.own++; else if (kind === 4) stats.boat++; else stats.story++;
  }
}
// The exclusive picks (G.story.picks;): sibling story rows on one map, each an object (a ball) whose script
// gives a Pokemon and copies its own index into VAR_STARTER_MON, with the same done flag: Oak's three balls. Each player picks
// their own (kind 3: never a shared scene, never in lock-step); the first to confirm a ball has it (lib/coop.lua _field_pick).
// What Lua needs, all read from the script text: each root's index (its `setvar X, n` for the X the give copies), the var X,
// and the address ranges of the confirm (the labels with a yes/no before the give) and of the park (the labels after the give
// that go to the label writing the shared var: the rival walking to his ball, a native wait both games park in until both
// have picked).
const picks = [];
if (STORY.picks) {
  const romAddrs = [...new Set([...syms.values()].filter((x) => x >= 0x08000000 && x < 0x0A000000))].sort((x, y) => x - y);
  const range = (label) => { // [the label, the next symbol): its body
    const at = sym(label);
    let lo = 0, hi = romAddrs.length;
    while (lo < hi) { const mid = (lo + hi) >> 1; if (romAddrs[mid] <= at) lo = mid + 1; else hi = mid; }
    return [at, romAddrs[lo] ?? at + 1];
  };
  const equ = (label, n) => equs.get(labelFile.get(label))?.get(n) ?? n;
  const groups = new Map();
  for (const e of oneTime) {
    if (e.kind !== 2 || !e.object || !e.b.give) continue;
    const copy = labelBody.get(e.b.give).map((l) => l.match(/^copyvar\s+VAR_STARTER_MON\s*,\s*(\w+)/)).find(Boolean);
    if (!copy) continue;
    const k = `${e.map}:${e.flag}:${e.b.give}`;
    if (!groups.has(k)) groups.set(k, { give: e.b.give, sel: copy[1], rows: [] });
    groups.get(k).rows.push(e);
  }
  for (const grp of groups.values()) {
    if (grp.rows.length < 2) continue;
    const selName = equ(grp.give, grp.sel), selVar = C(selName);
    if (selVar === undefined) throw new Error(`pick: unknown var ${selName}`);
    const after = analyse(grp.give, true).reach;
    const roots = [], confirm = new Map(), park = new Map();
    for (const e of grp.rows) {
      const set = labelBody.get(e.label).map((l) => l.match(/^setvar\s+(\w+)\s*,\s*(\d+)\s*$/)).find((m) => m && m[1] === grp.sel);
      if (!set) throw new Error(`pick: ${e.label} sets no ${grp.sel}`);
      e.kind = 3; // each player's own: the stub's table, Lua's STORY and the runtime list read this kind
      roots.push([e.addr, Number(set[2]), e.label]);
      for (const l of e.b.reach) {
        if (after.has(l)) continue;
        if (labelBody.get(l).some((x) => /\bMSGBOX_YESNO\b|^yesnobox\b/.test(x))) confirm.set(l, range(l));
      }
    }
    // the shared var the park's target sets (setvar VAR, n): once it holds n here, the partner's game went on (it was synced)
    let parkVar = null;
    const writesShared = (t) => labelBody.has(t) && labelBody.get(t).some((y) => {
      const v = y.match(/^setvar\s+(VAR_\w+)\s*,\s*(\d+)\s*$/);
      if (v && isSharedVar(v[1])) { parkVar = parkVar || [v[1], Number(v[2])]; return true; }
      return false;
    });
    for (const l of after) {
      for (const x of labelBody.get(l)) {
        const m = x.match(/^goto\s+(\w+)\s*$/);
        if (m && writesShared(m[1])) park.set(l, range(l));
      }
    }
    if (!confirm.size || !park.size) throw new Error(`pick: ${grp.give} has no confirm (${confirm.size}) or no park (${park.size})`);
    picks.push({ roots, selVar, selName, confirm, park, parkVar, rival: STORY.picks.rival, third: STORY.picks.rival === 'third' ? STORY.picks : null });
    stats.story -= grp.rows.length;
    stats.pick = (stats.pick || 0) + grp.rows.length;
  }
  // Named groups (G.story.picks.groups: lists of root labels, index = place in the list): sibling
  // objects whose scripts give one thing each (a Pokemon, an item) and keep no index in a var (the Fighting Dojo's two balls,
  // Mt. Moon's two fossils). From the script text: a root's confirm is each label with a yes/no that only that root reaches (it
  // carries the index, so no var is read); the done flag is the one shared flag every root's path sets; the park is each label
  // that sets it (a native wait there comes before the flag). A park label that is also a confirm (the give is inline in the
  // root, after its yes/no: the fossils) parks only after this player's YES (after_yes: the root's lock is a native wait too).
  const YESNO = /\bMSGBOX_YESNO\b|^yesnobox\b/;
  for (const labels of STORY.picks.groups ?? []) {
    const rows = labels.map((l) => {
      const e = oneTime.find((x) => x.label === l);
      if (!e || e.kind !== 2) throw new Error(`pick: ${l} is no one-time story script (${e ? 'kind ' + e.kind : 'not in the table'})`);
      return e;
    });
    const reach = rows.map((e) => analyse(e.label, true).reach);
    const roots = [], confirm = new Map(), park = new Map();
    rows.forEach((e, i) => {
      e.kind = 3;
      roots.push([e.addr, i, e.label]);
      for (const l of reach[i]) {
        if (reach.some((r, j) => j !== i && r.has(l))) continue;
        if (labelBody.get(l).some((x) => YESNO.test(x))) confirm.set(l, [...range(l), i]);
      }
    });
    const sets = reach.map((r) => new Set([...r].flatMap((l) => labelBody.get(l).map((x) => x.match(/^setflag\s+(FLAG_\w+)/)?.[1])
      .filter((f) => f && isSharedFlag(f)))));
    const common = [...sets[0]].filter((f) => sets.every((s) => s.has(f)));
    if (common.length !== 1) throw new Error(`pick: ${labels.join(', ')} share ${common.length} done flags (${common.join(', ')}), want 1`);
    const done = common[0], setsDone = new RegExp(`^setflag\\s+${done}\\s*$`);
    for (const r of reach) for (const l of r) if (labelBody.get(l).some((x) => setsDone.test(x))) park.set(l, [...range(l), confirm.has(l)]);
    if (confirm.size !== rows.length || !park.size) {
      throw new Error(`pick: ${labels.join(', ')}: ${confirm.size} confirms for ${rows.length} roots, ${park.size} parks`);
    }
    picks.push({ roots, confirm, park, doneFlag: done });
    stats.story -= rows.length;
    stats.pick = (stats.pick || 0) + rows.length;
  }
}
oneTime.sort((x, y) => x.addr - y.addr);
for (let i = 1; i < oneTime.length; i++) {
  if (oneTime[i].addr === oneTime[i - 1].addr) throw new Error(`repeated addresses: ${oneTime[i].label}`);
}

// ---------------------------------------------------------------- output
const hex = (n, w = 8) => '0x' + n.toString(16).toUpperCase().padStart(w, '0');
const header = (what) => `-- ${what}\n-- GENERATED by tools/gen-tables.mjs; do not edit by hand.\n` +
  `-- Source (reference only): pret/${G.pret.name} master ${masterCommit}, symbols ${symbolsCommit}. Target ROM: ${G.target}.\n`;

// Ground and hidden items (G.flags.items): the flags of each player's own pick-ups, as ranges (lib/flagpolicy.lua M.item).
// From explicit ranges, flag names (a regex) and the item balls of the maps (an OBJ_EVENT_GFX_ITEM_BALL whose script matches).
const itemRanges = (() => {
  const it = G.flags.items, ids = new Set();
  for (const [lo, hi] of it.ranges ?? []) for (let i = lo; i <= hi; i++) ids.add(i);
  if (it.names) for (const n of flagNames) if (new RegExp(it.names).test(n) && C(n) < FLAGS_COUNT) ids.add(C(n));
  if (it.balls) {
    for (const d of readdirSync(mapsDir)) {
      const f = join(mapsDir, d, 'map.json');
      if (!existsSync(f)) continue;
      for (const o of JSON.parse(readFileSync(f, 'utf8')).object_events ?? []) {
        if (o.graphics_id !== 'OBJ_EVENT_GFX_ITEM_BALL' || !new RegExp(it.balls).test(o.script ?? '') || !vals.has(o.flag)) continue;
        ids.add(C(o.flag));
      }
    }
  }
  const out = [];
  for (const i of [...ids].sort((a, b) => a - b)) {
    const l = out[out.length - 1];
    if (l && i === l[1] + 1) l[1] = i; else out.push([i, i]);
  }
  return out;
})();

const chunk = (s, n) => s.match(new RegExp(`.{1,${n}}`, 'g')).map((x) => `  "${x}"`).join(' ..\n');
const namedFlags = G.flags.named;
let flagsLua = header('Flag and var sync policy (docs/protocol.md)');
flagsLua += `-- 0 = not synced; 1 = shared (union on join); 2 = shared (the host wins on join).\n`;
flagsLua += `return {\n  flags_count = ${FLAGS_COUNT},\n  vars_count = ${VARS_COUNT},\n  vars_start = ${hex(VARS_START, 4)},\n`;
// G.flags.ownPick: each player's own in the data, story flags for the analysis above
const OWN_PICK = new Set((G.flags.ownPick ?? []).map((n) => { if (!vals.has(n)) throw new Error(`ownPick names a flag that no longer exists: ${n}`); return C(n); }));
flagsLua += `  flags = \n${chunk(flagPolicy.map((v, id) => (OWN_PICK.has(id) ? '0' : v)).join(''), 64)},\n  vars = \n${chunk(varPolicy.join(''), 64)},\n  named = {\n`;
for (const n of namedFlags) flagsLua += `    ${n} = ${hex(C(n), 4)},\n`;
flagsLua += '  },\n  -- unique legendaries: not shared with legendaries = "each" (lib/flagpolicy.lua)\n  legend = {\n';
for (const n of LEGEND_FLAGS) flagsLua += `    ${hex(C(n), 4)}, -- ${n}\n`;
flagsLua += '  },\n  -- ground and hidden items: each player\'s own, never synced (lib/flagpolicy.lua); { first, last } ranges\n  items = {\n';
for (const [lo, hi] of itemRanges) flagsLua += `    { ${hex(lo, 4)}, ${hex(hi, 4)} },\n`;
if (OWN_SCENE_VARS.length) {
  flagsLua += '  },\n  -- per-player states whose map scenes are each player\'s own, never shared (lib/flagpolicy.lua own_var)\n  own_vars = {\n';
  for (const n of OWN_SCENE_VARS) flagsLua += `    ${hex(C(n), 4)}, -- ${n}\n`;
}
if (ONCE_SHARED_VARS.length) {
  flagsLua += '  },\n  -- each player\'s own now, shared story up to 0.1.0-alpha.5 (lib/reunite.lua, against an older build)\n  once_shared = {\n';
  for (const n of ONCE_SHARED_VARS) flagsLua += `    ${hex(C(n), 4)}, -- ${n}\n`;
}
// the boats between two shores: their own state and the maps of each shore but the last (group << 8 | map)
const mapGroups = JSON.parse(readFileSync(join(mapsDir, 'map_groups.json'), 'utf8'));
if (G.vars.ferries) {
  flagsLua += '  },\n  -- boats between two shores: own state (flag and var ids) and the shore of each map, group << 8 | map (lib/flagpolicy.lua apart)\n  ferries = {\n';
  for (const f of G.vars.ferries) {
    for (const n of f.state) if (!vals.has(n)) throw new Error(`a ferry names a flag or var that no longer exists: ${n}`);
    flagsLua += `    { own = {\n${f.state.map((n) => `      [${hex(C(n), 4)}] = true, -- ${n}\n`).join('')}    }, shore = {\n`;
    f.shores.forEach((re, i) => {
      const ids = mapGroups.group_order.flatMap((g, gi) => mapGroups[g].flatMap((n, mi) => (f.shores.findIndex((r) => new RegExp(r).test(n)) === i ? [gi << 8 | mi] : [])));
      if (!ids.length) throw new Error(`a ferry's shore names no map: ${re}`);
      for (let k = 0; k < ids.length; k += 8) flagsLua += `      ${ids.slice(k, k + 8).map((id) => `[${hex(id, 4)}] = ${i + 1},`).join(' ')}\n`;
    });
    flagsLua += '    }';
    if (f.open) {
      flagsLua += `, open = { -- once the var holds this, its sailings are each player's own\n`;
      for (const [n, v] of Object.entries(f.open)) {
        if (!vals.has(n)) throw new Error(`a ferry names a var that no longer exists: ${n}`);
        flagsLua += `      [${hex(C(n), 4)}] = ${v}, -- ${n}\n`;
      }
      flagsLua += '    }';
    }
    flagsLua += ' },\n';
  }
}
flagsLua += '  },\n}\n';

let oneLua = header('One-time scripts: { ROM address, "done" flag (0 = always), type 0=service 1=trainer 2=story 3=legendary' + (stats.boat ? " 4=boat's scene" : '') + ' }');
oneLua += `-- ${stats.trainer} trainers and ${stats.story} story scripts; sorted by address.\n`;
oneLua += `return {\n`;
for (const e of oneTime) oneLua += `  { ${hex(e.addr)}, ${hex(e.flag, 4)}, ${e.kind} }, -- ${e.label}\n`;
oneLua += '}\n';

// key -> value, in the order of the config (the order of lua/data/symbols.lua and of game_syms.h)
const constOut = Object.fromEntries(constList.map(([k, e]) => [k, typeof e === 'number' ? e : C(e)]));
let symLua = header(`Addresses (${G.target}) and constants used by the Lua client`);
symLua += 'return {\n  addr = {\n';
for (const [n, v] of Object.entries(symOut)) symLua += `    ${n} = ${hex(v)},\n`;
symLua += '  },\n  const = {\n';
for (const [n, v] of Object.entries(constOut)) symLua += `    ${n} = ${v},\n`;
symLua += '  },\n';
if (G.gifts) {
  // the deliveries as lists of ids (G.gifts; lua/lib/gifts.lua, lib/gamerules.lua): no game's names are written in lua/lib
  const list = (ns) => `{ ${ns.map((n) => C(n)).join(', ')} }`;
  symLua += `  -- deliveries (gifts in tools/games/${G.id}.mjs): ${Object.values(G.gifts).flat().join(', ')}\n`;
  symLua += `  gifts = { leader_tm = ${list(G.gifts.leaderTm)}, bikes = ${list(G.gifts.bikes)}, own_choice = ${list(G.gifts.ownChoice)}${G.gifts.ownItems ? `, own_items = ${list(G.gifts.ownItems)}` : ''} },\n`;
}
if (G.giftOnce) {
  // { map group, map number, done flag, hide flag, flag that shows it again } (0 = none)
  const rows = G.giftOnce.map(([g, n, ...f]) => `{ ${[g, n, ...[0, 1, 2].map((i) => (f[i] ? C(f[i]) : 0))].join(', ')} }`);
  symLua += `  -- the gift Pokemon and eggs each player gets once (giftOnce in tools/games/${G.id}.mjs, lib/gifts.lua)\n`;
  symLua += `  gift_once = { ${rows.join(', ')} },\n`;
}
if (picks.length) {
  // a confirm range may carry its root's index (idx), a park range after_yes; the first group is the one with an index var
  const rs = (m, key) => [...m.values()].map(([x, y, z]) => `{ ${hex(x)}, ${hex(y)}${z === undefined || z === false ? '' : `, ${key} = ${z}`} }`).join(', ');
  symLua += `  -- the exclusive picks (story.picks in tools/games/${G.id}.mjs, lib/coop.lua _field_pick), one group each: each root\n`;
  symLua += `  -- script -> its index, where the index is read (sel_var, or the confirm range's idx), the confirm's and the park's script\n`;
  symLua += `  -- ranges, what shows the partner went on past the park (done_var = done_value, or done_flag), whose pick the rival counters\n  picks = {\n`;
  for (const p of picks) {
    symLua += `    {\n      roots = { ${p.roots.map(([x, n]) => `[${hex(x)}] = ${n}`).join(', ')} }, -- ${p.roots.map((r) => r[2]).join(', ')}\n`;
    if (p.selVar !== undefined) symLua += `      sel_var = ${hex(p.selVar, 4)}, -- ${p.selName}\n`;
    symLua += `      confirm = { ${rs(p.confirm, 'idx')} }, -- ${[...p.confirm.keys()].join(', ')}\n`;
    symLua += `      park = { ${rs(p.park, 'after_yes')} }, -- ${[...p.park.keys()].join(', ')}\n`;
    if (p.parkVar) symLua += `      done_var = ${hex(C(p.parkVar[0]), 4)}, done_value = ${p.parkVar[1]}, -- ${p.parkVar[0]}: the partner went on past the park\n`;
    if (p.doneFlag) symLua += `      done_flag = ${hex(C(p.doneFlag), 4)}, -- ${p.doneFlag}: the partner went on past the park\n`;
    if (p.rival) symLua += `      rival = "${p.rival}",\n`;
    if (p.third) symLua += `      gate_value = ${p.third.gate_value}, ${p.third.rival_from !== undefined ? `rival_from = ${hex(p.third.rival_from, 8)}, rival_to = ${hex(p.third.rival_to, 8)}` : `rival_window = ${hex(p.third.rival_window, 4)}`}, rival_sites = ${p.third.rival_sites}, -- the host-first gate and the 30-site scan\n`;
    symLua += '    },\n';
  }
  symLua += '  },\n';
}
// the legendaries' national numbers (tools/games/legend-dex.mjs), their own block
symLua += legendLine(LEGEND_GEN3);
symLua += '  -- hooks (HOOKS in tools/gen-tables.mjs): { name, kind, touched function, its size, called function }\n  hooks = {\n';
for (const k of HOOKS) {
  const call = k.kind === 'bl' || k.kind === 'word'; // 'word': the literal-pool word of caller that holds callee|1
  const at = call ? k.caller : k.fn;
  symLua += `    { "${k.name}", "${k.kind}", ${hex(sym(at))}, ${hex(sizeOf(at), 4)}, ${call ? hex(sym(k.callee)) : 0} },\n`;
}
symLua += '  },\n  -- literals (LITERALS in tools/gen-tables.mjs): { name, function, its size, original value, value during battle }\n  literals = {\n';
for (const l of LITERALS) {
  symLua += `    { "${l.name}", ${hex(sym(l.fn))}, ${hex(sizeOf(l.fn), 4)}, ${hex(C(l.value))}, ${hex(C(l.value) & ~C(l.clear))} },\n`;
}
symLua += '  },\n';
if (G.pending && G.pending.length) {
  symLua += `  -- NOT in the tables above (config.pending in tools/games/${G.id}.mjs): the counterpart is absent from this game, has another\n`;
  symLua += `  -- shape, or is mapped but must be re-read. Nothing here is invented.\n`;
  for (const k of G.pending) symLua += `  --   ${k.kind} ${k.name}: ${k.status}: ${k.why}\n`;
}
symLua += `  veneer = { ${hex(sym(VENEER))}, ${hex(sizeOf(VENEER), 4)} }, -- ${VENEER}\n}\n`;

let h = `/* GENERATED by tools/gen-tables.mjs; do not edit by hand.\n * Source (reference only): pret/${G.pret.name} master ${masterCommit}, symbols ${symbolsCommit}. Target ROM: ${G.target}.\n */\n`;
h += '#ifndef COOP_GAME_SYMS_H\n#define COOP_GAME_SYMS_H\n';
for (const [n, isFn] of Object.entries(SYMS)) {
  h += `#define ADDR_${n} ${hex(symOut[n] | (isFn ? 1 : 0))}u\n`;
}
for (const [n, v] of Object.entries(constOut)) h += `#define GAME_${n} ${v}u\n`;
h += '#endif\n';

// harness/lib/addr.mjs reads [0xBPEE] = 0xTHIS lines: the BPEE address of everything lua/ and the bench hard-code (the index
// tools/port-syms.mjs builds), relocated by pret name through this game's .sym instead of by content search
let pinnedLua = null;
if (G.pinned) {
  const idx = JSON.parse(readFileSync(join(root, G.pinned.index), 'utf8')).items;
  pinnedLua = header('BPEE rev0 address hard-coded in lua/ and the bench -> the same symbol in this ROM, by pret name');
  pinnedLua += '-- A symbol this game has no counterpart for is listed in the last comment: harness/lib/addr.mjs refuses it by name.\nreturn {\n';
  const none = [];
  for (const [bpee, it] of Object.entries(idx).sort()) {
    if (!it.n || (it.k !== 'fn' && it.k !== 'data')) continue;
    const r = pretName(it.n), e = lookup(r);
    if (e) pinnedLua += `  [0x${bpee.toUpperCase()}] = ${hex(e.addr)}, -- ${it.n}${r === it.n ? '' : ` (${r})`}\n`;
    else none.push(it.n);
  }
  pinnedLua += `  -- no counterpart in ${G.pret.sym} (${none.length}):\n`;
  for (let i = 0; i < none.length; i += 4) pinnedLua += `  --   ${none.slice(i, i + 4).join(', ')}\n`;
  pinnedLua += '}\n';
}

// names.lua (lib/names.lua): the address of every pret name lua/ asks for with N("Name"), by pret name through this game's
// .sym (G.alias), the Thumb bit on code as a callback is stored (the kind comes from the index tools/port-syms.mjs built for
// BPEE). A name this game has no counterpart for is written as false, with the reason: the module that asks for it turns
// that feature off on this game ("not on this game yet"), never a guessed address. A site (Name+0xOFF) or a static shared by
// several symbols (Name#N) is an offset inside Emerald's code: false until it is re-read for this game and gives it an
// alias (G.alias, e.g. 'sMenu#3' -> 'sMenu@sYesNoWindowId').
let namesLua = null;
if (G.names) {
  const idx = JSON.parse(readFileSync(join(root, G.pinned.index), 'utf8'));
  const libs = ['lua/coop_main.lua', ...readdirSync(join(root, 'lua/lib'), { recursive: true }).map((f) => f.split('\\').join('/')).filter((f) => f.endsWith('.lua')).map((f) => `lua/lib/${f}`)];
  const wanted = new Set();
  for (const f of libs) for (const m of readFileSync(join(root, f), 'utf8').matchAll(/\bN\("(\w+(?:#\d+)?(?:\+0x[0-9a-f]+)?)"\)/g)) wanted.add(m[1]);
  namesLua = header(`pret name -> address in this ROM (lib/names.lua), by pret name through ${G.pret.sym}; false = not on this game yet`);
  namesLua += 'return {\n';
  for (const n of [...wanted].sort()) {
    const r = pretName(n), site = /[+#]/.test(n) && !(G.alias && G.alias[n]), e = site ? null : lookup(r);
    if (!e) {
      const why = site ? "a site or shared static in Emerald's code" : `absent from ${G.pret.sym}`;
      namesLua += `  ["${n}"] = false, -- ${why}\n`;
      continue;
    }
    const code = (parseInt(idx.names?.[n] ?? '0', 16) & 1) === 1;
    namesLua += `  ["${n}"] = ${hex(e.addr | (code ? 1 : 0))},${r === n ? '' : ` -- ${r}`}\n`;
  }
  namesLua += '}\n';
}

// intro.lua (lib/screen.lua): the screens before the game and a new game's intro of this game (G.intro), as callback and task
// addresses (the Thumb bit on, as gMain.callback2 and a task's func hold them). Every name is resolved here, so a name this
// game lacks fails the generator instead of leaving a feature off. tools/port-syms.mjs relocates the BPEE file for BPES.
let introLua = null;
if (G.intro) {
  const I = G.intro;
  const name = (n) => `${n}${pretName(n) === n ? '' : ` (${pretName(n)})`}`;
  const fn = (n) => `${hex(sym(n) | 1)}, -- ${name(n)}\n`;
  const set = (names, pad) => `{\n${names.map((n) => `${pad}  [${hex(sym(n) | 1)}] = true, -- ${name(n)}\n`).join('')}${pad}}`;
  const field = (k, v, pad) => {
    if (v === undefined) return '';
    if (typeof v === 'string' && k !== 'text') return `${pad}${k} = ${fn(v)}`;
    if (typeof v === 'string') return `${pad}${k} = "${v}",\n`;
    if (typeof v === 'boolean' || typeof v === 'number') return `${pad}${k} = ${v},\n`;
    if (Array.isArray(v) && typeof v[0] === 'number') return `${pad}${k} = { ${v.join(', ')} },\n`;
    return `${pad}${k} = ${set(v, pad)},\n`;
  };
  const record = (e, pad) => `{\n${Object.entries(e).map(([k, v]) => field(k, v, pad + '  ')).join('')}${pad}},\n`;
  introLua = header(`the screens before the game and a new game's intro (lib/screen.lua), from tools/games/${G.id}.mjs intro`);
  introLua += '-- stages: first match wins (cb2 = its callback2s; task = a task that must run, data = { i, v } its data[i] == v; speech =\n' +
    '-- the speech task runs; after = only from that stage on). Code addresses carry the Thumb bit.\nreturn {\n';
  introLua += '  stages = {\n' + I.stages.map((e) => `    ${record(e, '    ')}`).join('') + '  },\n';
  for (const k of ['nostart', 'menu', 'speech', 'gender']) {
    const v = I[k];
    if (v === undefined) continue;
    introLua += Array.isArray(v) ? field(k, v, '  ') : `  ${k} = ${record(v, '  ')}`;
  }
  for (const k of ['press', 'names']) introLua += `  ${k} = {\n${(I[k] ?? []).map((e) => `    ${record(e, '    ')}`).join('')}  },\n`;
  introLua += '}\n';
}
// the movement-type classes of the NPC sync, by pret's name of each type (tools/npc-classes.mjs)
const moveTypes = parseMovementTypes(readFileSync(join(pretMaster, 'include/constants/event_object_movement.h'), 'utf8'));
if (moveTypes.length < 60) throw new Error('event_object_movement.h: too few MOVEMENT_TYPE_ defines');
const turning = mapGroups.group_order.flatMap((g, gi) => mapGroups[g].flatMap((name, mi) => {
  const f = join(mapsDir, name, 'scripts.inc');
  return existsSync(f) && /^\s*moverotatingtileobjects\b/m.test(readFileSync(f, 'utf8')) ? [{ key: `${gi}:${mi}`, name }] : [];
}));
const npcLua = renderNpcLua(header('Movement-type classes of the NPC sync'), moveTypes,
  parseMovementActions(readFileSync(join(pretMaster, 'include/constants/event_object_movement.h'), 'utf8')), turning);

// tweaks.lua (lib/tweaks.lua, lib/randomizer.lua): what differs from Emerald's rules besides the address (G.tweaks)
let tweaksLua = null;
if (G.tweaks) {
  const T = G.tweaks;
  const h = (n) => '0x' + n.toString(16).toUpperCase().padStart(4, '0');
  const mapLua = (m) => '{ ' + Object.entries(m).map(([k, v]) => `[${k}] = ${h(v)}`).join(', ') + ' }';
  tweaksLua = header(`what differs from Emerald in lib/tweaks.lua's rules besides the address, from tools/games/${G.id}.mjs tweaks`);
  tweaksLua += 'return {\n';
  tweaksLua += `  rate = { div = ${T.rate.div}, orig = { ${T.rate.orig.map(h).join(', ')} } },\n`;
  tweaksLua += '  sites = { -- Emerald site name -> { original halfword, values } on this game\n';
  for (const [n, s] of Object.entries(T.sites)) tweaksLua += `    ["${n}"] = { orig = ${h(s.orig)}, map = ${mapLua(s.map)} },\n`;
  tweaksLua += '  },\n  add = { -- { address, original, rule key, values }: sites this game has and Emerald does not\n';
  for (const a of T.add) tweaksLua += `    { ${hex(sym(a.fn) + a.off)}, ${h(a.orig)}, "${a.key}", ${mapLua(a.map)} }, -- ${a.fn}+0x${a.off.toString(16)}\n`;
  tweaksLua += `  },\n  counts = { ${Object.entries(T.counts).map(([k, v]) => `${k} = ${v}`).join(', ')} },\n`;
  tweaksLua += `  dex = { magic = 0x${T.dex.magic.toString(16).toUpperCase().padStart(2, '0')} },
`;
  if (T.dexStory) {
    const D = T.dexStory;
    const specials = [...readFileSync(join(pretMaster, 'data/specials.inc'), 'utf8').matchAll(/^\s+def_special\s+(\w+)/gm)].map((m) => m[1]);
    const slot = (n) => {
      const i = specials.indexOf(n);
      if (i < 0) throw new Error(`specials.inc: no ${n}`);
      return hex(sym('gSpecials') + 4 * i);
    };
    const value = (n) => {
      if (C(n) === undefined) throw new Error(`dexStory: unknown constant ${n}`);
      return h(C(n));
    };
    tweaksLua += `  dexStory = { -- the National Pokedex during a first playthrough: gSpecials slots and the trip's marks\n`;
    tweaksLua += `    slot = ${slot(D.special)}, orig = ${hex(sym(D.special) | 1)}, none = ${slot(D.none)},\n`;
    tweaksLua += `    celio = ${value(D.celio)}, trip = ${value(D.trip)}, delivered = { ${D.delivered.map(value).join(', ')} },\n  },\n`;
  }
  if (T.areas) tweaksLua += `  areas = { off = 0x${T.areas.off.toString(16)} }, -- one encounter per area: bitmap by map section in SaveBlock1's unused area\n`;
  if (T.boss) { // the strongest level of each boss party, from pret's trainer_parties.h
    const src = readFileSync(join(pretMaster, 'src/data/trainer_parties.h'), 'utf8');
    const top = (name) => {
      const i = src.indexOf(`sParty_${name}[]`);
      if (i < 0) throw new Error(`trainer_parties.h: no sParty_${name}`);
      const body = src.slice(i, src.indexOf('};', i));
      return Math.max(...[...body.matchAll(/\.lvl = (\d+)/g)].map((m) => +m[1]));
    };
    const lv = T.boss.map((b) => Math.max(...[].concat(b).map(top)));
    tweaksLua += `  boss = { ${lv.map((n, i) => (i === 0 ? '[0] = ' : '') + n).join(', ')} }, -- the strongest Pokemon of the next boss by badges 0-8 (8: the Champion's)\n`;
  }
  const R = T.rnd;
  tweaksLua += '  rnd = {\n';
  for (const k of ['species', 'trainers', 'groups', 'itemGfx', 'itemMax', 'keyPocket', 'poolMax']) tweaksLua += `    ${k} = ${R[k]},\n`;
  tweaksLua += `    tutorMask = { ${R.tutorMask.map((n) => '0x' + n.toString(16).toUpperCase().padStart(2, '0')).join(', ')} },\n`;
  tweaksLua += `    starterTypes = { ${R.starterTypes.join(', ')} },\n    starters = { -- { address of a u16 species, starter slot }\n`;
  for (const s of R.starters) tweaksLua += `      { ${hex(sym(s.fn) + s.off)}, ${s.slot} }, -- ${s.fn}+0x${s.off.toString(16)}\n`;
  tweaksLua += `    },\n    rival = { classes = { ${R.rival.classes.join(', ')} }, slots = { ${R.rival.slots.join(', ')} } },\n  },\n}\n`;
}

// lua/data/<dir>/sprites.lua: the small characters' art (lib/art.lua, tools/sprite-small.mjs --game). Every address is a pret
// symbol of this game; the row maps are G.sprites'. The file is one Lua table literal per sheet so the bench tool can read it too.
let spritesLua = null;
if (G.sprites) {
  const S = G.sprites;
  const list = (a) => `{ ${a.join(', ')} }`;
  spritesLua = header(`the small characters' art on ${G.id}: sheets with their row maps, characters, the tables rewritten (tools/games/${G.id}.mjs sprites)`);
  spritesLua += 'return {\n';
  spritesLua += `  own_version = ${S.ownVersion}, -- gLinkPlayers[].version of this game's own players (the partner is Ruby's in a pair battle)\n`;
  spritesLua += `  partner_gfx = { host = { [0] = ${S.partner.host[0]}, [1] = ${S.partner.host[1]} }, guest = { [0] = ${S.partner.guest[0]}, [1] = ${S.partner.guest[1]} } },\n`;
  spritesLua += '  small_rival_pic = {}, -- the rival is not the player\'s character on this game: no small rival picture\n';
  spritesLua += '  sheets = {\n';
  for (const s of S.sheets) {
    spritesLua += `    { name = "${s.name}", addr = ${hex(sym(s.sym))}, size = 0x${s.size.toString(16).toUpperCase()}, w = ${s.w}, h = ${s.h}, cut = ${list(s.cut)}, head = ${s.head}` +
      `${s.shift ? `, shift = ${list(s.shift)}` : ''}${s.crop ? ', crop = true' : ''}, recolour = {}, pal = ${hex(sym(s.pal))}${s.palLz ? ', pal_lz = true' : ''} },\n`;
  }
  spritesLua += '  },\n  chars = {\n';
  for (const c of S.chars) {
    spritesLua += `    { who = "${c.who}",\n      gfx = {\n`;
    for (const g of c.gfx) spritesLua += `        { ${g.id}, ${hex(sym(g.info))}, ${g.n}, { ${g.kinds.map((k) => `"${k}"`).join(', ')} } }, -- ${g.info}\n`;
    spritesLua += `      },\n      spare = { ${c.spare.id}, ${hex(sym(c.spare.info))} }, -- ${c.spare.info}\n`;
    const b = c.back, sb = c.spare_back;
    spritesLua += `      back = { pic = ${b.pic}, n = ${b.n}, images = ${hex(sym(b.images))}, anims = ${hex(sym(b.anims))}, pal = ${hex(sym(b.pal))} },\n`;
    spritesLua += `      spare_back = { pic = ${sb.pic}, images = ${hex(sym(sb.images))}, anims = ${hex(sym(sb.anims))}, pal = ${hex(sym(sb.pal))} } },\n`;
  }
  spritesLua += '  },\n';
  const T = S.tables;
  spritesLua += `  GFX_INFO_PTRS = ${hex(sym(T.GFX_INFO_PTRS))}, BACK_TEMPLATES = ${hex(sym(T.BACK_TEMPLATES))}, BACK_ANIMS = ${hex(sym(T.BACK_ANIMS))}, BACK_PALS = ${hex(sym(T.BACK_PALS))},\n}\n`;
}

const out = writer(opts.check);
const dir = G.out.dir;
if (tweaksLua) out.write(`${dir}/tweaks.lua`, tweaksLua);
if (spritesLua) out.write(`${dir}/sprites.lua`, spritesLua);
out.write(`${dir}/flags.lua`, flagsLua);
out.write(`${dir}/onetime.lua`, oneLua);
out.write(`${dir}/symbols.lua`, symLua);
out.write(`${dir}/npc.lua`, npcLua);
if (pinnedLua) out.write(`${dir}/pinned.lua`, pinnedLua);
if (namesLua) out.write(`${dir}/names.lua`, namesLua);
if (introLua) out.write(`${dir}/intro.lua`, introLua);
const headerPath = G.out.header || (opts.header ? `${dir}/game_syms.h` : null);
if (headerPath) out.write(headerPath, h);

const shared = (s) => [...s].filter((c) => c !== '0').length;
console.log(`flags: ${FLAGS_COUNT} (${shared(flagPolicy.join(''))} shared); vars: ${shared(varPolicy.join(''))} shared of ${VARS_COUNT}`);
console.log(`one-time: ${stats.trainer} trainers, ${stats.story} story, ${stats.service} services${switches.length ? ` (switches: ${switches.join(', ')})` : ''}, ${stats.own} legendaries${stats.boat ? `, ${stats.boat} boat's scenes` : ''}${stats.pick ? `, ${stats.pick} in a pick` : ''} (no address: ${stats.noAddr}, rematch only: ${stats.rematchOnly})`);
for (const l of goesOn) console.log(`  goes on after its first flag: ${l}`);
process.exit(out.done(`gen-tables ${G.id}`));
