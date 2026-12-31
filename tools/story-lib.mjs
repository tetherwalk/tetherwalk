// SPDX-License-Identifier: GPL-3.0-or-later

// Shared by tools/story-scan.mjs and tools/gen-story.mjs: loads one supported ROM plus its generated data (lua/data/<id>/)
// and reads the map events and the script bytecode straight from the ROM bytes.
// Nothing here knows a ROM address: the one it needs (gMapGroups) comes from the generated per-ROM data, and the opcode
// lengths, special names and var/flag names from lua/data/[<id>/]storyscan.lua (written by tools/gen-story.mjs).
import { readFileSync, readdirSync, existsSync, openSync, readSync, closeSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { romsDir } from './local-paths.mjs';
import { gameImage } from '../harness/lib/patch.mjs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

export const root = join(dirname(fileURLToPath(import.meta.url)), '..');
export const GBA = 0x08000000;
export const VARS_START = 0x4000;
const SPECIAL_VARS = 0x8000;
export const PLAYER_LOCALID = 255; // applymovement target of the player (LOCALID_PLAYER / OBJ_EVENT_ID_PLAYER)
// callstd ids that mean the same in Emerald and FireRed (asm/macros/event.inc, reference only)
export const STD = { OBTAIN_ITEM: 0, FIND_ITEM: 1, MSGBOX_YESNO: 5 };
// MAP_SCRIPT_* types (include/constants/map_scripts.h)
export const MS = { ON_LOAD: 1, ON_FRAME: 2, ON_TRANSITION: 3, ON_WARP_INTO: 4, ON_RESUME: 5 };

// ---------------------------------------------------------------- the generated Lua data (read as text, no Lua needed)
const num = (s) => Number(s);
const luaText = (rel) => readFileSync(join(root, 'lua/data', rel), 'utf8');

export function readRoms() {
  const out = [];
  for (const m of luaText('roms.lua').matchAll(/\{\s*id = "(\w+)",([^}]*)\}/g)) {
    const f = (k) => m[2].match(new RegExp(`${k} = ("[^"]*"|\\w+)`))?.[1];
    out.push({
      id: m[1], gameCode: f('gameCode').replace(/"/g, ''), revision: num(f('revision')), sha1: f('sha1').replace(/"/g, ''),
      title: f('title').replace(/"/g, ''), dir: f('dir') === 'nil' ? null : f('dir').replace(/"/g, ''),
    });
  }
  return out;
}

// lua/data/<dir>/<name>.lua, or lua/data/<name>.lua when the folder has none and the fallback is allowed
function dataTextOf(rec, name, fallback) {
  const own = rec.dir ? join(root, 'lua/data', rec.dir, `${name}.lua`) : join(root, 'lua/data', `${name}.lua`);
  if (existsSync(own)) return readFileSync(own, 'utf8');
  const base = join(root, 'lua/data', `${name}.lua`);
  if (fallback && existsSync(base)) return readFileSync(base, 'utf8');
  return null;
}
export const dataPath = (rec, name) => join(root, 'lua/data', rec.dir ?? '', `${name}.lua`);

// onetime.lua: [{ addr, flag, kind, label }]
export function parseOnetime(text) {
  return [...text.matchAll(/\{\s*(0x[0-9A-Fa-f]+),\s*(0x[0-9A-Fa-f]+),\s*(\d)\s*\},\s*--\s*(\S+)/g)]
    .map((m) => ({ addr: num(m[1]), flag: num(m[2]), kind: num(m[3]), label: m[4] }));
}

// flags.lua: policy strings, one digit per flag / var (0 not synced, 1 shared, 2 shared and the host wins)
export function parsePolicy(text) {
  const grab = (key, stop) => {
    const i = text.indexOf(`${key} = `);
    const j = stop ? text.indexOf(`${stop} = `, i) : text.length;
    return [...text.slice(i, j).matchAll(/"([0-9]+)"/g)].map((m) => m[1]).join('');
  };
  // own_vars: the per-player state vars whose map scenes are each player's own (lib/flagpolicy.lua own_var)
  const own = text.match(/own_vars = \{([^}]*)\}/);
  const ownVars = new Set(own ? [...own[1].matchAll(/0x[0-9A-Fa-f]+/g)].map((m) => Number(m[0])) : []);
  return { flags: grab('flags', 'vars'), vars: grab('vars', null), ownVars };
}

// The storyscan.lua written by tools/gen-story.mjs: sections `name = {`, one entry per line (formats in the file's header).
export function parseStoryData(text) {
  const d = { cmds: {}, tb: {}, specials: [], flags: {}, vars: {}, maps: {}, scripts: {}, natives: {} };
  let sec = null;
  for (const raw of text.split('\n')) {
    const line = raw.trim();
    let m;
    if ((m = line.match(/^(\w+) = \{$/))) { sec = m[1]; continue; }
    if (line === '},' || line === '}') { sec = null; continue; }
    if (!sec) continue;
    if (sec === 'cmds' && (m = line.match(/^\[(0x[0-9a-f]+)\] = \{ "(\w+)", (\d+|false) \},?$/))) {
      d.cmds[num(m[1])] = { name: m[2], len: m[3] === 'false' ? null : num(m[3]) };
    } else if (sec === 'tb' && (m = line.match(/^\[(\d+)\] = \{ (\d+(?:\.5)?), (-?\d+), (\d) \},?$/))) {
      d.tb[num(m[1])] = { n: num(m[2]), script: num(m[3]), rematch: m[4] === '1' };
    } else if (sec === 'natives' && (m = line.match(/^\[(0x[0-9A-Fa-f]+)\] = \{ "(\w+)", (\d+), (-?\d+), "(\w+)" \},?$/))) {
      d.natives[num(m[1])] = { name: m[2], len: num(m[3]), flagsAt: num(m[4]), as: m[5] };
    } else if (sec === 'specials' && (m = line.match(/^"(\w+)",?$/))) {
      d.specials.push(m[1]);
    } else if ((sec === 'flags' || sec === 'vars') && (m = line.match(/^\[(0x[0-9a-f]+)\] = "(\w+)",?$/))) {
      d[sec][num(m[1])] = m[2];
    } else if ((sec === 'maps' || sec === 'scripts') && (m = line.match(/^\["([^"]+)"\] = "(\w+)",?$/))) {
      d[sec][m[1]] = m[2];
    }
  }
  return d;
}

// The address of a symbol of this ROM by its pret name: names.lua (`["gMapGroups"] = 0x...`) or pinned.lua (`[old] = new, -- gMapGroups`)
function symbolAddr(rec, name) {
  const dataText = dataTextOf;
  const names = dataText(rec, 'names', !rec.dir);
  let m = names && names.match(new RegExp(`\\["${name}"\\]\\s*=\\s*(0x[0-9A-Fa-f]+)`));
  if (m) return num(m[1]);
  const pinned = dataText(rec, 'pinned', !rec.dir);
  m = pinned && pinned.match(new RegExp(`=\\s*(0x[0-9A-Fa-f]+),\\s*--\\s*${name}\\b`));
  if (m) return num(m[1]);
  return null;
}

// Finds the dump of one supported ROM: $COOP_ROM when it is that ROM, else this machine's dump folder ($COOP_ROMS, paths.conf or
// the neutral default of tools/local-paths.mjs, any depth), by game code + revision byte + SHA-1. Never copied, never written.
// The image of a hack's record: $COOP_ROM patched in memory by $COOP_PATCH when the result's SHA-1 is the record's, else null
function patchedImage(rec) {
  const { COOP_ROM: base, COOP_PATCH: patch } = process.env;
  if (!base || !patch || !existsSync(base) || !existsSync(patch)) return null;
  let img;
  try { img = gameImage(base, patch); } catch { return null; }
  return createHash('sha1').update(img).digest('hex') === rec.sha1 ? img : null;
}

export function findRom(rec) {
  const matches = (p) => {
    try {
      const fd = openSync(p, 'r');
      const b = Buffer.alloc(0xC0);
      readSync(fd, b, 0, 0xC0, 0);
      closeSync(fd);
      if (b.toString('latin1', 0xAC, 0xB0) !== rec.gameCode || b[0xBC] !== rec.revision) return false;
      return createHash('sha1').update(readFileSync(p)).digest('hex') === rec.sha1;
    } catch { return false; }
  };
  if (process.env.COOP_ROM && existsSync(process.env.COOP_ROM) && matches(process.env.COOP_ROM)) return process.env.COOP_ROM;
  const base = romsDir();
  const walk = (d, depth) => {
    if (depth > 6 || !existsSync(d)) return null;
    let ents;
    try { ents = readdirSync(d, { withFileTypes: true }); } catch { return null; }
    for (const e of ents) {
      const p = join(d, e.name);
      if (e.isFile() && /\.gba$/i.test(e.name) && matches(p)) return p;
    }
    for (const e of ents) if (e.isDirectory() && !e.name.startsWith('_')) { const r = walk(join(d, e.name), depth + 1); if (r) return r; }
    return null;
  };
  return walk(base, 0);
}

// ---------------------------------------------------------------- one game: ROM + data + readers
// opts.romPath: use this file; opts.data: storyscan data to use instead of the committed file (the generator's first pass).
// A build without a dump on disk has no dump on disk and no committed data yet: opts.rom is the image in memory,
// opts.texts the generated files by name (flags, onetime, symbols), opts.groupsAddr its gMapGroups and opts.groupsKey the XOR key
// of a table a hack keeps encrypted (readMapsKeyed).
function mapTableOf(rec) {
  const p = join(dirname(fileURLToPath(import.meta.url)), 'games', `${rec.id}.mjs`);
  if (!existsSync(p)) return null;
  const m = readFileSync(p, 'utf8').match(/^\s*mapTable:\s*\{\s*addr:\s*(0x[0-9A-Fa-f]+)\s*,\s*key:\s*(0x[0-9A-Fa-f]+|\d+)/m);
  return m ? { addr: Number(m[1]), key: Number(m[2]) } : null;
}

export function loadGame(id, opts = {}) {
  const rec = readRoms().find((r) => r.id === id);
  if (!rec) throw new Error(`unknown ROM id "${id}"; known: ${readRoms().map((r) => r.id).join(', ')}`);
  // a ROM hack has no dump of its own: its image is $COOP_ROM patched in memory by $COOP_PATCH, when that image is
  // this record's (the bench runs a hack that way; nothing is written)
  const hackImage = opts.rom || opts.romPath ? null : patchedImage(rec);
  const romPath = opts.rom || hackImage ? null : opts.romPath ?? findRom(rec);
  if (!romPath && !opts.rom && !hackImage) throw new Error(`no ${rec.title} dump found (set COOP_ROM to it, or COOP_ROMS to the folder that holds the dumps)`);
  const rom = opts.rom ?? hackImage ?? readFileSync(romPath);
  const dataText = (r, name, fallback) => opts.texts?.[name] ?? dataTextOf(r, name, fallback);
  const g = { id, rec, romPath, rom };
  g.policy = parsePolicy(dataText(rec, 'flags', true));
  g.onetime = parseOnetime(dataText(rec, 'onetime', false) ?? '');
  g.onetimeBy = new Map(g.onetime.map((e) => [e.addr, e]));
  const sd = opts.data ?? dataText(rec, 'storyscan', true);
  if (!sd) throw new Error(`lua/data/${rec.dir ? `${rec.dir}/` : ''}storyscan.lua is missing: node tools/gen-story.mjs --game ${id} <pret-master> <pret-symbols>`);
  g.data = typeof sd === 'string' ? parseStoryData(sd) : sd;
  g.data.noDecor = !symbolAddr(rec, 'gDecorations'); // the route guide lists decoration shops only where the ROM has the table
  // the trainer flags (TRAINER_FLAGS_START + trainer id): checktrainerflag and the trainer's own battle read and write them
  const symText = dataText(rec, 'symbols', true) ?? '';
  const tfs = symText.match(/\bTRAINER_FLAGS_START\s*=\s*(0x[0-9A-Fa-f]+|\d+)/);
  g.trainerFlagsStart = tfs ? num(tfs[1]) : null;
  // the roots of the exclusive picks in the field (symbols.lua "picks", tools/gen-tables.mjs): each player's own choice, which
  // waits for the partner's; none on a game that picks in its own screen (Emerald)
  g.pickRoots = new Set([...symText.matchAll(/\broots = \{([^}]*)\}/g)]
    .flatMap((m) => [...m[1].matchAll(/\[(0x[0-9A-Fa-f]+)\]/g)].map((r) => num(r[1]))));
  // a hack that moved gMapGroups (Radical Red) says where in its tools/games/<id>.mjs (mapTable: { addr, key })
  const hackTable = opts.groupsAddr === undefined && opts.rom === undefined ? mapTableOf(rec) : null;
  g.groupsAddr = opts.groupsAddr ?? hackTable?.addr ?? symbolAddr(rec, 'gMapGroups');
  g.groupsKey = opts.groupsKey ?? hackTable?.key ?? null;
  if (g.groupsAddr === null) throw new Error(`gMapGroups is not in the generated data of ${id}`);
  Object.assign(g, readers(rom));
  g.maps = readMaps(g);
  return g;
}

export function readers(rom) {
  const ok = (a) => a >= GBA && a < GBA + rom.length;
  return {
    ok,
    r8: (a) => (ok(a) ? rom[a - GBA] : undefined),
    r16: (a) => (ok(a + 1) ? rom.readUInt16LE(a - GBA) : undefined),
    r32: (a) => (ok(a + 3) ? rom.readUInt32LE(a - GBA) : undefined),
    s16: (a) => (ok(a + 1) ? rom.readInt16LE(a - GBA) : undefined),
  };
}
const isRomPtr = (g, v) => v !== undefined && v >= GBA && v < GBA + g.rom.length;

// Every map header: [{ g, m, key: "g.m", name, header, events, scripts }] in group/map order. The group table is one pointer per
// group (to that group's list of MapHeader pointers); the lists sit right below the table, one after the other.
// A hack that keeps the table encrypted (each slot XOR a key, g.groupsKey) has its group arrays anywhere in the ROM, so a
// group runs to the next group's array or to the first slot that is not a well-formed header (a layout of 1..256 by 1..256 blocks
// with its border and map pointers, an event table with sane counts); on FireRed rev 0 (key 0) the same walk gives pret's 43 groups.
function readMapsKeyed(g) {
  const starts = [];
  for (let i = 0; i < 128; i++) {
    const v = (g.r32(g.groupsAddr + 4 * i) ^ g.groupsKey) >>> 0;
    if (!isRomPtr(g, v)) break;
    starts.push(v);
  }
  const first = new Set(starts);
  const wellFormed = (h) => {
    if (!isRomPtr(g, h)) return false;
    const lay = g.r32(h), ev = g.r32(h + 4);
    if (!isRomPtr(g, lay) || !isRomPtr(g, ev)) return false;
    const w = g.r32(lay), hh = g.r32(lay + 4);
    return w > 0 && w <= 256 && hh > 0 && hh <= 256 && isRomPtr(g, g.r32(lay + 8)) && isRomPtr(g, g.r32(lay + 12)) && g.r8(ev) <= 64 && g.r8(ev + 1) <= 64;
  };
  const maps = [];
  starts.forEach((s, gi) => {
    for (let mi = 0, a = s; mi < 256; mi++, a += 4) {
      if (a !== s && first.has(a)) break;
      const h = g.r32(a);
      if (!wellFormed(h)) break;
      const key = `${gi}.${mi}`;
      maps.push({ g: gi, m: mi, key, name: g.data.maps[key] ?? `map${key}`, header: h, events: g.r32(h + 4), scripts: g.r32(h + 8) });
    }
  });
  g.groupCount = starts.length;
  return maps;
}

function readMaps(g) {
  if (g.groupsKey != null) return readMapsKeyed(g);
  const starts = [];
  for (let i = 0; i < 64; i++) {
    const v = g.r32(g.groupsAddr + 4 * i);
    if (!isRomPtr(g, v) || v >= g.groupsAddr || (starts.length && v <= starts[starts.length - 1])) break;
    starts.push(v);
  }
  const maps = [];
  starts.forEach((s, gi) => {
    const end = gi + 1 < starts.length ? starts[gi + 1] : g.groupsAddr;
    for (let mi = 0; mi < (end - s) / 4; mi++) {
      const h = g.r32(s + 4 * mi);
      if (!isRomPtr(g, h)) continue;
      const key = `${gi}.${mi}`;
      maps.push({ g: gi, m: mi, key, name: g.data.maps[key] ?? `map${key}`, header: h, events: g.r32(h + 4), scripts: g.r32(h + 8) });
    }
  });
  g.groupCount = starts.length;
  return maps;
}

// The script roots of one map: every object, coord (trigger) and bg (sign) event with a script, every ON_FRAME table entry,
// and the arrival scripts (ON_LOAD, ON_TRANSITION, ON_RESUME, ON_WARP_INTO entries) as src "arrival".
// { src: npc|trigger|sign|frame|arrival, key: "g.m:o3", addr, var, val (trigger/frame condition) }
export function mapRoots(g, map) {
  const out = [];
  const ev = map.events;
  if (isRomPtr(g, ev)) {
    const nObj = g.r8(ev), nCoord = g.r8(ev + 2), nBg = g.r8(ev + 3);
    const pObj = g.r32(ev + 4), pCoord = g.r32(ev + 12), pBg = g.r32(ev + 16);
    for (let i = 0; i < nObj && isRomPtr(g, pObj); i++) {
      const a = pObj + i * 24, s = g.r32(a + 16);
      if (isRomPtr(g, s)) out.push({ src: 'npc', key: `${map.key}:o${i}`, addr: s, tx: g.s16(a + 4), ty: g.s16(a + 6), lid: g.r8(a), hide: g.r16(a + 20), trainer: g.r16(a + 12) });
    }
    for (let i = 0; i < nCoord && isRomPtr(g, pCoord); i++) {
      const a = pCoord + i * 16, s = g.r32(a + 12);
      if (isRomPtr(g, s)) out.push({ src: 'trigger', key: `${map.key}:c${i}`, addr: s, var: g.r16(a + 6), val: g.r16(a + 8), tx: g.s16(a), ty: g.s16(a + 2) });
    }
    for (let i = 0; i < nBg && isRomPtr(g, pBg); i++) {
      const a = pBg + i * 12, kind = g.r8(a + 5), s = g.r32(a + 8);
      if (kind <= 4 && isRomPtr(g, s)) out.push({ src: 'sign', key: `${map.key}:b${i}`, addr: s, tx: g.s16(a), ty: g.s16(a + 2), kind });
    }
  }
  const ms = map.scripts;
  for (let i = 0; i < 16 && isRomPtr(g, ms); i++) {
    const t = g.r8(ms + i * 5);
    if (!t) break;
    const p = g.r32(ms + i * 5 + 1);
    if (!isRomPtr(g, p)) continue;
    if (t === MS.ON_FRAME || t === MS.ON_WARP_INTO) {
      for (let j = 0; j < 32; j++) {
        const a = p + j * 8, v = g.r16(a);
        if (!v) break;
        const s = g.r32(a + 4);
        if (isRomPtr(g, s)) out.push({ src: t === MS.ON_FRAME ? 'frame' : 'arrival', key: `${map.key}:${t === MS.ON_FRAME ? 'f' : 'w'}${j}`, addr: s, var: v, val: g.r16(a + 2) });
      }
    } else if (t === MS.ON_LOAD || t === MS.ON_TRANSITION || t === MS.ON_RESUME) {
      out.push({ src: 'arrival', key: `${map.key}:s${t}`, addr: p });
    }
  }
  return out;
}

// ---------------------------------------------------------------- the script walker
export const policyOfFlag = (g, id) => Number(g.policy.flags[id] ?? 0);
export const policyOfVar = (g, id) => (id >= VARS_START && id < SPECIAL_VARS ? Number(g.policy.vars[id - VARS_START] ?? 0) : 0);

// Reads every command reachable from `root` through goto, call, goto_if, call_if and the continuation script of trainerbattle (so
// through the compare + goto_if chains that switch/case compile to), to `maxDepth` hops. Every branch is taken: this is "what
// can this script do", not "what does it do now". wall(addr) true: the walk does not go past that command (what is left
// unreached is behind it). Returns the features of the script:
//   wFlags / wVars: ids written (any policy); cFlags: the flags among them some clearflag clears; finds: ground-item pickups (std FIND_ITEM); rFlags / rVars: ids checked; ops: Map command name -> count;
//   specials: Map special index -> count; uiSpecials: specials directly followed by waitstate;
//   trainers: Set of trainer ids (rematch types left out); menus: [{ addr, kind: 'yesno'|'multi' }];
//   warps: Set; unknown: opcodes met that the table does not know (the way they were on ends there)
export function analyse(g, rootAddr, maxDepth = 8, wall = null) {
  const cmds = g.data.cmds;
  const f = {
    wFlags: new Set(), cFlags: new Set(), finds: 0, wVars: new Set(), rFlags: new Set(), rVars: new Set(), ops: new Map(), specials: new Map(),
    uiSpecials: new Set(), trainers: new Set(), menus: [], warps: new Set(), wild: 0, wildSpecies: new Set(), movePlayer: 0, items: 0, givemon: 0,
    naming: 0, unknown: new Set(), unknownAt: [], reach: 0,
  };
  const seen = new Set();
  const stack = [[rootAddr, 0]];
  const bump = (m, k) => m.set(k, (m.get(k) ?? 0) + 1);
  while (stack.length) {
    const [start, depth] = stack.pop();
    if (depth > maxDepth) continue;
    let a = start;
    for (let steps = 0; steps < 5000; steps++) {
      if (seen.has(a) || !g.ok(a) || wall?.(a)) break;
      seen.add(a);
      const c = cmds[g.r8(a)];
      if (!c) { f.unknown.add(g.r8(a)); f.unknownAt.push(a); break; }
      let len = c.len;
      const name = c.name;
      f.reach++;
      bump(f.ops, name);
      let end = false;
      if (name === 'trainerbattle') {
        const type = g.r8(a + 1), t = g.data.tb[type];
        if (!t) { f.unknown.add(`trainerbattle:${type}`); f.unknownAt.push(a); break; }
        len = 6 + 4 * t.n;
        if (!t.rematch) f.trainers.add(g.r16(a + 2));
        if (t.script >= 0) stack.push([g.r32(a + 6 + 4 * t.script), depth + 1]);
      } else if (name === 'goto' || name === 'call') {
        stack.push([g.r32(a + 1), depth + 1]);
        if (name === 'goto') end = true;
      } else if (name === 'goto_if' || name === 'call_if') {
        stack.push([g.r32(a + 2), depth + 1]);
      } else if (name === 'setflag' || name === 'clearflag') {
        f.wFlags.add(g.r16(a + 1));
        if (name === 'clearflag') f.cFlags.add(g.r16(a + 1));
      } else if (name === 'checkflag') {
        f.rFlags.add(g.r16(a + 1));
      } else if (/^(setvar|addvar|subvar|copyvar|setorcopyvar)$/.test(name)) {
        f.wVars.add(g.r16(a + 1));
        if (name === 'copyvar' || name === 'setorcopyvar') f.rVars.add(g.r16(a + 3));
      } else if (name === 'compare_var_to_value' || name === 'compare_var_to_var') {
        f.rVars.add(g.r16(a + 1));
        if (name === 'compare_var_to_var') f.rVars.add(g.r16(a + 3));
      } else if (name === 'special' || name === 'specialvar') {
        const idx = g.r16(a + (name === 'special' ? 1 : 3));
        bump(f.specials, idx);
        if (name === 'specialvar') f.wVars.add(g.r16(a + 1));
        if (cmds[g.r8(a + len)]?.name === 'waitstate') f.uiSpecials.add(idx);
        const sn = g.data.specials[idx] ?? '';
        if (/Nickname|NamingScreen/.test(sn)) f.naming++;
        if (/ScrollableMultichoice/.test(sn)) f.menus.push({ addr: a, kind: 'multi' });
      } else if (name === 'callstd' || name === 'callstd_if' || name === 'gotostd' || name === 'gotostd_if') {
        const id = g.r8(a + (name.endsWith('_if') ? 2 : 1));
        if (id === STD.MSGBOX_YESNO) f.menus.push({ addr: a, kind: 'yesno' });
        if (id === STD.OBTAIN_ITEM || id === STD.FIND_ITEM) f.items++;
        if (id === STD.FIND_ITEM) f.finds++;
        if (name === 'gotostd') end = true;
      } else if (name === 'yesnobox') {
        f.menus.push({ addr: a, kind: 'yesno' });
      } else if (/^(multichoice|multichoicedefault|multichoicegrid|dynmultichoice)$/.test(name)) {
        f.menus.push({ addr: a, kind: 'multi' });
      } else if (name === 'givemon' || name === 'giveegg') {
        f.givemon++;
      } else if (name === 'callnative' && g.data.natives?.[g.r32(a + 1) & ~1]) {
        // a native with its arguments inline after the pointer (pokeemerald-expansion: givemon is callnative ScrCmd_createmon plus
        // its fields, one 2-byte field per bit of a flags word); storyscan.lua natives gives the fixed bytes and the flags word
        const nat = g.data.natives[g.r32(a + 1) & ~1];
        let w = nat.flagsAt >= 0 ? g.r32(a + 5 + nat.flagsAt) ?? 0 : 0, bits = 0;
        for (; w; w >>>= 1) bits += w & 1;
        len = 5 + nat.len + 2 * bits;
        bump(f.ops, nat.as);
        if (nat.as === 'givemon') f.givemon++;
      } else if (name === 'additem') {
        f.items++;
      } else if (/^warp/.test(name)) {
        f.warps.add(`${name}:${g.r8(a + 1)}.${g.r8(a + 2)}.${g.r8(a + 3)}`);
        // a warp followed by waitstate never returns to the script: what follows is data (movement lists, text), not code
        if (cmds[g.r8(a + len)]?.name === 'waitstate') end = true;
      } else if (name === 'dowildbattle' || name === 'setwildbattle') {
        f.wild++;
        if (name === 'setwildbattle') f.wildSpecies.add(g.r16(a + 1)); // the species id (u16) right after the opcode
      } else if (name === 'applymovement' || name === 'applywaitmovement') {
        if (g.r16(a + 1) === PLAYER_LOCALID) f.movePlayer++;
      } else if (/^(end|return|endram|returnram)$/.test(name)) {
        end = true;
      }
      if (len === null || len === undefined) { f.unknown.add(`len:${name}`); break; }
      if (end) break;
      a += len;
    }
  }
  f.seen = seen;
  return f;
}
