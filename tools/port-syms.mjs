#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Relocates every address the mod uses from a reference ROM (English Emerald BPEE rev0 by default, or English FireRed BPRE
// rev0 with --ref-game bpre) to another Western-language ROM of the same game and writes that ROM's data files. Method:
//.md 3.1-3.2; how to run it and the masking rules as built:; the FireRed
// reference:
//
//   node tools/port-syms.mjs <candidate.gba> [--out <dir>] [--report <file>]   writes lua/data/<code>[<rev>]/ by default
//   node tools/port-syms.mjs <candidate.gba> --compare <dir>                    writes nothing: compares with that folder
//   node tools/port-syms.mjs --self-test [--report <file>]                     the reference onto itself, compared with its data
//   node tools/port-syms.mjs --index <pret .sym>                               rebuilds the reference's index (REFS below)
//   any of them with --ref-game bpre | bpge                                    FireRed / LeafGreen reference (default bpee, Emerald)
//   any of them with --patch <ips|ups|bps>                                     a ROM hack: the candidate is the ROM with this patch
//                                                                               applied in memory (harness/lib/patch.mjs), never written
//
// The reference ROM is --ref <rom>, else $COOP_REF_ROM, else $COOP_ROM, and must be the reference game's ROM (SHA-1 of
// tools/games/<id>.mjs). Both ROMs are read, never written. What pret's .sym gives (sizes, callers, pointer witnesses) is kept
// in the reference's index (tools/port-syms-index*.json) as addresses and offsets only, so a port needs the two ROMs and nothing
// else. No ROM bytes are written anywhere but the 4/8-byte site records of expected.lua.
import { readFileSync, writeFileSync, mkdirSync, readdirSync, existsSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { crc32 } from 'node:zlib';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { GAMES } from './games/index.mjs';
import { gameImage } from '../harness/lib/patch.mjs';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
export const ROM = 0x08000000;
// The references a port relocates from (--ref-game). What is per game: the ROM hash, the pret symbol file, the data folder and
// stub header (tools/games/<game>.mjs `rom`, `pret`, `out`); our regions (`layout`: the stub base is where the free ROM checked
// below starts); the files rewritten by substituting their address tokens (`subst`) and the ones copied as they are (`copy`, no
// address in them); `lib`: the reference's own data are lua/data/*.lua, so the tokens of lua/lib and the names lua/ and the
// bench ask for are indexed here and names.lua / pinned.lua are built from them (Emerald); otherwise names.lua and pinned.lua are
// reference files like the others, their values relocated (FireRed: the keys of pinned.lua are BPEE addresses and stay).
export const REFS = {
  bpee: {
    game: 'bpee', short: 'BPEE', title: 'Pokémon Emerald', index: 'tools/port-syms-index.json', lib: true,
    subst: ['symbols.lua', 'sprites.lua', 'intro.lua'], copy: [],
    // EWRAM our mailbox lives in (patches/mailbox.h MB_ADDR 0x0203CF80): no word of the ROM may point into it (porting-gen3 3.3)
    ewram: [0x0203CF64, 0x02040000],
    // Our own memory map, not game data: kept as is (the free-ROM check and.md 3.3 cover them)
    layout: [0x08000000, 0x02000000, 0x0203CF64, 0x0203FFFF, 0x0203CF80, 0x08E43000, 0x08FF0000, 0x03007FF0],
    // u16 values a table must start with: the three starters
    invariants: { sStarterMon: [277, 280, 283] }, // internal species ids of Treecko, Torchic, Mudkip (national 252/255/258)
  },
  bpre: {
    game: 'bpre', short: 'BPRE', title: 'Pokémon FireRed', index: 'tools/port-syms-index-bpre.json', lib: false,
    // its data name script labels no aligned word points at (symbols.lua picks): witnessed by unaligned goto/call arguments
    scriptRefs: true,
    subst: ['symbols.lua', 'sprites.lua', 'intro.lua', 'tweaks.lua', 'names.lua', 'pinned.lua'],
    copy: ['flags.lua', 'npc.lua', 'storyscan.lua', 'trainer_cats.lua'],
    // FireRed's mailbox and the free EWRAM above its saveblocks (tools/games/bpre.mjs MAILBOX / FREE_EWRAM)
    ewram: [0x0203F780, 0x02040000],
    layout: [0x08000000, 0x02000000, 0x0203F780, 0x0203FFFF, 0x03007FF0],
    // the record's fields besides the identity (lua/data/roms.lua): FireRed rows carry the language and what the game lacks
    record: (I) => `lang = "${LANG_TAG[I.gameCode[3]] ?? '?'}", lacks = { "both_bikes" }, `,
    // Oak's lab has no sStarterMon: each ball's script holds its species (tweaks.lua rnd.starters); national = internal 1, 7, 4
    invariants: {
      'PalletTown_ProfessorOaksLab_EventScript_BulbasaurBall+0xa': [1],
      'PalletTown_ProfessorOaksLab_EventScript_SquirtleBall+0xa': [7],
      'PalletTown_ProfessorOaksLab_EventScript_CharmanderBall+0xa': [4],
    },
  },
};
// LeafGreen: FireRed's profile, its own index (built from pokeleafgreen.sym) so the version-exclusive data come from LeafGreen
// FireRed's languages end at 0x08EB218C..0x08EB22EC (LeafGreen's at ..0x08EB244C); one stub place for all. The stub cannot move
// down, so the table is at 0x08EB9000, 0x1000 above the English builds' (0x5B00 left these dumps under 200 bytes of margin)
REFS.bpre.langLayout = { stubBase: 0x08EB2500, tableBase: 0x08EB9000, tableMax: 0x2000, stubMax: 0x6B00 };
REFS.bpge = { ...REFS.bpre, game: 'bpge', short: 'BPGE', title: 'Pokémon LeafGreen', index: 'tools/port-syms-index-bpge.json' };
export function refProfile(id = 'bpee') {
  const P = REFS[id], G = GAMES[id];
  if (!P || !G) throw new Error(`no reference "${id}"; known: ${Object.keys(REFS).join(', ')}`);
  return { ...P, label: `${P.short} rev${G.revision}`, sha1: G.rom.sha1, sym: G.pret.sym, dir: G.out.dir, header: G.out.header,
    stub: G.portLayout ?? G.layout, lang: P.langLayout, free: [(G.portLayout ?? G.layout).stubBase, 0x09000000], layout: new Set(P.layout) };
}
const LANG = { E: 'English', S: 'Spanish', F: 'French', D: 'German', I: 'Italian' };
const LANG_TAG = { E: 'en', S: 'es', F: 'fr', D: 'de', I: 'it' };
// a data folder / record id: the game code, plus the revision when it is not 0 (bpre1), as in tools/games/
export const dataId = (I) => I.gameCode.toLowerCase() + (I.revision ? I.revision : '');
// The cartridge header (0x08000000..0x080000C0): fixed by the GBA format, the same place in every ROM. A token there (the
// revision byte 0xBC that romselect.lua reads) is a header field, not an address that moves.
const HEADER_END = 0x080000C0;
const MAX_DEPTH = 2;   // callers / witness containers followed from an item (index and relocation)
const WITNESSES = 6;   // pointer witnesses kept per item
const CALLERS = 4;     // BL callers kept per function
const NEIGHBOUR = 0x4000; // how far the neighbour rule and the RAM second witness look (bytes)

// ---------------------------------------------------------------- Thumb decoding (exported for the tests)
export const isPointer = (v) => (v >= 0x02000000 && v < 0x02040000) || (v >= 0x03000000 && v < 0x03008000) ||
  (v >= ROM && v < 0x09000000);
export const inRom = (v) => v >= ROM && v < 0x09000000;
export const isBL1 = (h) => (h & 0xF800) === 0xF000;
export const isBL2 = (h) => (h & 0xF800) === 0xF800;
// pc = address of the first halfword
export function blTarget(h1, h2, pc) {
  let d = ((h1 & 0x7FF) << 12) | ((h2 & 0x7FF) << 1);
  if (d & 0x400000) d -= 0x800000;
  return pc + 4 + d;
}
export function blEncode(pc, target) {
  const d = target - pc - 4;
  if (d & 1 || d < -0x400000 || d >= 0x400000) throw new Error(`BL out of range: ${pc.toString(16)} -> ${target.toString(16)}`);
  const v = (d >> 1) & 0x3FFFFF;
  return [0xF000 | (v >> 11), 0xF800 | (v & 0x7FF)];
}
// ldr rX,[pc,#imm8*4] (0x48xx-0x4Fxx) and adr = add rX,pc,#imm8*4 (0xA0xx-0xA7xx): the word they address
export const ldrPcTarget = (pc, h) => ((h & 0xF800) === 0x4800 ? ((pc + 4) & ~3) + (h & 0xFF) * 4 : null);
export const adrTarget = (pc, h) => ((h & 0xF800) === 0xA000 ? ((pc + 4) & ~3) + (h & 0xFF) * 4 : null);

// The reference bytes of a function with the parts that move between ROMs masked out:
// BL offsets; pool words that an ldr/adr of the function addresses and that hold a pointer; aligned words that point
// inside the function itself (switch jump tables). off is a file offset; its alignment is the address's.
export function maskFunction(buf, off, size) {
  const pat = Uint8Array.from(buf.subarray(off, off + size));
  const mask = new Uint8Array(pat.length).fill(0xFF);
  const stats = { bl: 0, pool: 0, adr: 0, jump: 0 };
  const refs = new Set();
  for (let i = 0; i + 2 <= pat.length; i += 2) {
    const h = buf.readUInt16LE(off + i);
    if (isBL1(h) && i + 4 <= pat.length && isBL2(buf.readUInt16LE(off + i + 2))) {
      mask[i] = 0; mask[i + 1] = 0xF8; mask[i + 2] = 0; mask[i + 3] = 0xF8;
      stats.bl++; i += 2; continue;
    }
    const t = ldrPcTarget(off + i, h) ?? adrTarget(off + i, h);
    if (t !== null && t >= off && t + 4 <= off + pat.length) {
      refs.add(t - off);
      if ((h & 0xF800) === 0xA000) stats.adr++;
    }
  }
  for (const r of refs) {
    if (mask[r] === 0xFF && isPointer(buf.readUInt32LE(off + r))) { mask.fill(0, r, r + 4); stats.pool++; }
  }
  for (let r = (4 - (off & 3)) & 3; r + 4 <= pat.length; r += 4) {
    const v = (buf.readUInt32LE(off + r) & ~1) - ROM;
    if (mask[r] === 0xFF && mask[r + 3] === 0xFF && v >= off && v < off + pat.length) { mask.fill(0, r, r + 4); stats.jump++; }
  }
  return { pat, mask, stats };
}

// Index of a ROM by halfword: the even offsets holding each of the 65536 values (built once per buffer).
const hwCache = new WeakMap();
function hwIndex(buf) {
  let ix = hwCache.get(buf);
  if (ix) return ix;
  const n = buf.length >> 1, start = new Uint32Array(65537), pos = new Uint32Array(n);
  for (let i = 0; i < n; i++) start[(buf[2 * i] | (buf[2 * i + 1] << 8)) + 1]++;
  for (let k = 0; k < 65536; k++) start[k + 1] += start[k];
  const fill = start.slice(0, 65536);
  for (let i = 0; i < n; i++) pos[fill[buf[2 * i] | (buf[2 * i + 1] << 8)]++] = i;
  ix = { start, pos };
  hwCache.set(buf, ix);
  return ix;
}

// Every offset s of buf with s % 2 == parity where the masked pattern matches, ascending, at most `limit`. Anchored on the
// pattern's rarest fully-kept halfword (from the halfword index).
export function findAll(buf, pat, mask, limit = 2, parity = 0) {
  const { start, pos } = hwIndex(buf);
  let best = -1, bestN = Infinity;
  for (let k = parity; k + 2 <= pat.length; k += 2) {
    if (mask[k] !== 0xFF || mask[k + 1] !== 0xFF) continue;
    const v = pat[k] | (pat[k + 1] << 8), n = start[v + 1] - start[v];
    if (n < bestN) { best = k; bestN = n; }
  }
  const out = [];
  if (best < 0) return out;
  const v = pat[best] | (pat[best + 1] << 8);
  for (let i = start[v]; i < start[v + 1]; i++) {
    const s = pos[i] * 2 - best;
    if (s < 0 || s + pat.length > buf.length) continue;
    let k = 0;
    while (k < pat.length && ((buf[s + k] ^ pat[k]) & mask[k]) === 0) k++;
    if (k === pat.length) { out.push(s); if (out.length >= limit) break; }
  }
  return out;
}
const fullMask = (n) => new Uint8Array(n).fill(0xFF);
// Data bytes with every 4-byte window that reads as a pointer masked (any alignment: script arguments are unaligned)
export function maskData(buf, off, n) {
  const pat = Uint8Array.from(buf.subarray(off, off + n)), mask = fullMask(pat.length);
  for (let r = 0; r + 4 <= pat.length; r++) if (isPointer(buf.readUInt32LE(off + r))) mask.fill(0, r, r + 4);
  return { pat, mask };
}
// every offset of an exact byte string, any alignment, ascending
const positions = (buf, bytes) => [...findAll(buf, bytes, fullMask(bytes.length), 1e6, 0), ...findAll(buf, bytes, fullMask(bytes.length), 1e6, 1)]
  .sort((x, y) => x - y);
const hex8 = (n) => (n >>> 0).toString(16).toUpperCase().padStart(8, '0');

// ---------------------------------------------------------------- the addresses the mod uses
// Data files rewritten by substituting addresses (shape and comments kept) are the profile's `subst`; onetime/pairs are
// special; expected is rebuilt.
const libFiles = () => ['lua/coop_main.lua', ...readdirSync(join(root, 'lua/lib'), { recursive: true }).map((f) => f.split('\\').join('/')).filter((f) => f.endsWith('.lua')).sort()
  .map((f) => `lua/lib/${f}`)];
const TOKEN_RE = /\b0x([0-9A-Fa-f]{8})\b/g;
// A reference pinned.lua maps BPEE addresses (the bench's spelling, lib/addr.mjs) to the reference's: only the values move.
// keysOff blanks the `[0x...]` keys so neither the index nor the substitution sees them.
const KEY_RE = /\[0x[0-9A-Fa-f]{8}\]/g;
const valuesOnly = (rel) => /(^|\/)pinned\.lua$/.test(rel);
const keysOff = (text) => text.replace(KEY_RE, (k) => ' '.repeat(k.length));
// every pointer-looking token of a file: [{ v, line }]
function tokens(rel) {
  const out = [];
  const src = readFileSync(join(root, rel), 'utf8');
  (valuesOnly(rel) ? keysOff(src) : src).split('\n').forEach((text, i) => {
    for (const m of text.matchAll(TOKEN_RE)) {
      const v = parseInt(m[1], 16);
      if (isPointer(v)) out.push({ v, line: i + 1 });
    }
  });
  return out;
}

// the names looked up through the wrappers that tolerate an absent name: symIf('Name') and known('A', 'B') (p75, story-case)
const tolerantNames = (text) => [...text.matchAll(/\b(?:symIf|known)\(\s*('\w+'(?:\s*,\s*'\w+')*)\s*\)/g)].flatMap((m) => [...m[1].matchAll(/'(\w+)'/g)].map((x) => x[1]));
// The pret names the bench asks for: every `sym('Name')`, `fn('Name')` and `sym('Name+0xOFF')` in harness/ (lib/addr.mjs). They are indexed and
// relocated like the tokens of lua/, so a scenario never pastes an address.
function harnessNames() {
  const out = new Set(), walkDir = (d) => {
    for (const e of readdirSync(join(root, d), { withFileTypes: true })) {
      if (e.isDirectory()) walkDir(`${d}/${e.name}`);
      else if (e.name.endsWith('.mjs')) {
        const text = readFileSync(join(root, d, e.name), 'utf8');
        for (const m of text.matchAll(/\b(?:sym|fn)\(\s*'(\w+(?:#\d+)?(?:\+0x[0-9a-f]+)?)'/g)) out.add(m[1]);
        // the wrappers that look a name up and tolerate its absence: symIf('Name') and known('A', 'B') (p75, story-case); a name only
        // one of them asks for must stay in the index, or the next rebuild drops its pin from every game's pinned.lua
        for (const n of tolerantNames(text)) out.add(n);
      }
    }
  };
  walkDir('harness');
  return [...out].sort();
}
// Names the bench asks for only through `orNull(() => sym('Name'))` (harness/lib/bot.mjs): it expects another game to lack them
// (FireRed's Task_ListMenuHandleInput), so a name pret's file does not have is a note for them, never a failed index.
function optionalHarnessNames() {
  const out = new Set(), walkDir = (d) => {
    for (const e of readdirSync(join(root, d), { withFileTypes: true })) {
      if (e.isDirectory()) walkDir(`${d}/${e.name}`);
      else if (e.name.endsWith('.mjs')) {
        const text = readFileSync(join(root, d, e.name), 'utf8');
        for (const m of text.matchAll(/\borNull\(\(\)\s*=>\s*(?:sym|fn)\(\s*'(\w+(?:#\d+)?(?:\+0x[0-9a-f]+)?)'/g)) out.add(m[1]);
        for (const n of tolerantNames(text)) out.add(n); // symIf / known: a name Emerald lacks (CB2_HofIdle) is a note too
      }
    }
  };
  walkDir('harness');
  return out;
}
// The pret names lua/ asks for: every `N("Name")` of lua/coop_main.lua and lua/lib (lib/names.lua), same spelling as the bench's.
// They are indexed with the bench's, relocated like the tokens, and written to the ROM's names.lua.
const LUA_NAME_RE = /\bN\("(\w+(?:#\d+)?(?:\+0x[0-9a-f]+)?)"\)/g;
function luaNames() {
  const out = new Set();
  for (const f of libFiles()) for (const m of readFileSync(join(root, f), 'utf8').matchAll(LUA_NAME_RE)) out.add(m[1]);
  return [...out].sort();
}
// the tokens of the harness names, as indexed: [{ v, line }]
const harnessTokens = (idx) => Object.values(idx.names ?? {}).map((h, i) => ({ v: parseInt(h, 16), line: i + 1 }));

// the files whose address tokens the index covers and the port relocates (the reference's data, and lua/ for Emerald)
const tokenFiles = (Pr) => [...Pr.subst.map((f) => `${Pr.dir}/${f}`), ...(Pr.lib ? libFiles() : [])];

// a symbol an expansion hack's generated symbols.lua defines (the hack data, the hack data)
const HACK_DIRS = []; // the expansion hacks' dirs are archived outside the repository
// DoBattleIntro: p12 asks it only for an expansion hack; those hacks' symbols are archived, so it is listed here (the index rebuild
// failed on it once the hacks moved to)
// tables the game points into at an odd address (a name field at +1), which the code heuristic below would take for a Thumb function
const FORCE_DATA = new Set(['gDecorations']);
const EXPANSION_ONLY = new Set(['DoBattleIntro']);
const expansionOnly = (name) => EXPANSION_ONLY.has(name) || HACK_DIRS.some((d) => existsSync(join(root, 'lua/data', d, 'symbols.lua')) &&
  new RegExp(`^\\s+${name} = 0x`, 'm').test(readFileSync(join(root, 'lua/data', d, 'symbols.lua'), 'utf8')));

// ---------------------------------------------------------------- index (from pret's .sym, reference only)
function buildIndex(ref, symPath, Pr = refProfile()) {
  const all = [];
  for (const l of readFileSync(symPath, 'utf8').split(/\r?\n/)) {
    const m = l.match(/^([0-9a-f]{8}) [lg] ([0-9a-f]{8}) ([^.\s]\S*)$/);
    if (m) all.push({ addr: parseInt(m[1], 16), size: parseInt(m[2], 16), name: m[3] });
  }
  // one symbol per start (the largest), each with its end (size, or the next start for labels of size 0)
  const byStart = new Map();
  for (const s of all) if (!byStart.has(s.addr) || byStart.get(s.addr).size < s.size) byStart.set(s.addr, s);
  const starts = [...byStart.keys()].sort((a, b) => a - b);
  starts.forEach((a, i) => {
    const s = byStart.get(a);
    s.end = s.size ? a + s.size : (starts[i + 1] ?? a + 4);
  });
  const containing = (p) => {
    let lo = 0, hi = starts.length - 1, at = -1;
    while (lo <= hi) { const mid = (lo + hi) >> 1; if (starts[mid] <= p) { at = mid; lo = mid + 1; } else hi = mid - 1; }
    const s = at >= 0 ? byStart.get(starts[at]) : null;
    return s && p < s.end ? s : null;
  };
  // the ROM: aligned pointer words and BL targets
  const words = new Map(), callersOf = new Map();
  const push = (m, k, v) => { const a = m.get(k); if (a) a.push(v); else m.set(k, [v]); };
  for (let p = 0; p + 4 <= ref.length; p += 2) {
    if (!(p & 3)) { const v = ref.readUInt32LE(p); if (isPointer(v)) push(words, v, p + ROM); }
    const h1 = ref.readUInt16LE(p);
    if (isBL1(h1) && isBL2(ref.readUInt16LE(p + 2))) {
      const t = blTarget(h1, ref.readUInt16LE(p + 2), p + ROM);
      if (inRom(t)) push(callersOf, t, p + ROM);
    }
  }
  const keys = [...words.keys()].sort((a, b) => a - b);
  const gameFn = new Set();
  for (const m of readFileSync(join(root, Pr.header), 'utf8').matchAll(/^#define ADDR_\w+ 0x([0-9A-F]{8})u$/gm)) {
    const v = parseInt(m[1], 16);
    if (v & 1) gameFn.add(v - 1);
  }
  // The veneer area (symbols.lua `veneer`, LinkTestScreen) is dead code: nothing calls it or points at it, which is why the
  // mod can write its bl-hook trampolines there. So no witness proves it is code; it is, by definition.
  const veneer = parseInt(readFileSync(join(root, Pr.dir, 'symbols.lua'), 'utf8').match(/veneer = \{ 0x([0-9A-F]{8})/)[1], 16);
  const isCode = (a) => a === veneer || gameFn.has(a) || words.has(a + 1) || (callersOf.get(a) ?? []).some((p) => containing(p)?.size);
  const symSize = (a) => byStart.get(a).end - a;

  const idx = { about: '', fn: {}, data: {}, items: {}, notes: [] };
  const H = hex8;
  // shallowest depth each entry was expanded at: an entry met deep first is expanded again when met shallower
  const level = new Map();
  const fresh = (a, depth) => !(depth > MAX_DEPTH || (level.has(a) && level.get(a) <= depth)) && level.set(a, depth);
  // anchors are better when their own masked body is unique in the reference (they will be found directly in the candidate)
  const uniq = new Map();
  const unique = (a) => {
    if (!uniq.has(a)) { const m = maskFunction(ref, a - ROM, symSize(a)); uniq.set(a, findAll(ref, m.pat, m.mask, 2).length === 1); }
    return uniq.get(a);
  };
  // pointer witnesses of value v (exact words; else words inside [v, v+size) as field references)
  const witnessesOf = (v, size, self, depth) => {
    const found = (words.get(v) ?? []).map((p) => [p, 0]);
    // a script label is reached by the unaligned pointer argument of a goto/call (Oak's lab picks): exact words at any alignment
    if (!found.length && Pr.scriptRefs && inRom(v)) {
      const needle = Buffer.alloc(4);
      needle.writeUInt32LE(v);
      for (const p of positions(ref, needle)) if (p & 3) found.push([p + ROM, 0]);
    }
    if (!found.length && size > 1) {
      for (let k = keys.findIndex((x) => x > v); k >= 0 && k < keys.length && keys[k] < v + size; k++) {
        for (const p of words.get(keys[k])) found.push([p, keys[k] - v]);
      }
    }
    const out = [];
    for (const [p, delta] of found) {
      const c = containing(p);
      if (!c || c.addr === self || (p >= self && p < self + size)) continue;
      const code = c.size > 0 && isCode(c.addr);
      out.push({ c, o: p - c.addr, delta, code, u: code && unique(c.addr) });
    }
    const seen = new Set();
    return out.filter((w) => !seen.has(w.c.addr) && seen.add(w.c.addr))
      .sort((a, b) => b.code - a.code || b.u - a.u || symSize(b.c.addr) - symSize(a.c.addr)).slice(0, WITNESSES)
      .map((w) => { (w.code ? addFn : addData)(w.c.addr, depth + 1); return [H(w.c.addr), w.o, w.delta]; });
  };
  function addFn(a, depth) {
    if (!fresh(a, depth)) return;
    idx.fn[H(a)] = [symSize(a), [], []];
    if (depth === MAX_DEPTH) return;
    const callers = [];
    for (const p of callersOf.get(a) ?? []) {
      const c = containing(p);
      if (c && c.size && c.addr !== a && isCode(c.addr) && !callers.some((x) => x.c === c)) callers.push({ c, o: p - c.addr });
    }
    callers.sort((x, y) => unique(y.c.addr) - unique(x.c.addr) || y.c.size - x.c.size);
    idx.fn[H(a)][1] = callers.slice(0, CALLERS).map((x) => { addFn(x.c.addr, depth + 1); return [H(x.c.addr), x.o]; });
    idx.fn[H(a)][2] = witnessesOf(a + 1, 1, a, depth).map(([c, o]) => [c, o, 1]);
  }
  function addData(a, depth) {
    if (idx.fn[H(a)] || !fresh(a, depth)) return;
    const size = byStart.get(a) ? symSize(a) : 4;
    idx.data[H(a)] = [size, []];
    if (depth < MAX_DEPTH) idx.data[H(a)][1] = witnessesOf(a, size, a, depth);
  }
  // sprite sheets: found by their bytes first
  const sheets = new Set([...readFileSync(join(root, Pr.dir, 'sprites.lua'), 'utf8').matchAll(/name = "[^"]+", addr = 0x([0-9A-F]{8})/g)]
    .map((m) => parseInt(m[1], 16)));
  const classify = (v) => {
    if (Pr.layout.has(v)) return { k: 'layout' };
    if (v >= ROM && v < HEADER_END) return { k: 'header', n: `cartridge header +0x${(v - ROM).toString(16)}` };
    const at = byStart.get(v);
    if (inRom(v) && v & 1 && byStart.get(v - 1) && !FORCE_DATA.has(byStart.get(v - 1).name) && isCode(v - 1)) { addFn(v - 1, 0); return { k: 'fn', c: H(v - 1), n: byStart.get(v - 1).name }; }
    if (at) {
      if (inRom(v) && !sheets.has(v) && !FORCE_DATA.has(at.name) && isCode(v)) { addFn(v, 0); return { k: 'fn', c: H(v), n: at.name }; }
      addData(v, 0);
      return { k: sheets.has(v) ? 'sheet' : 'data', c: H(v), n: at.name };
    }
    const c = containing(v);
    if (!c) return { k: 'unknown' };
    if (inRom(c.addr) && c.size && isCode(c.addr)) addFn(c.addr, 0); else addData(c.addr, 0);
    return { k: 'site', c: H(c.addr), o: v - c.addr, n: `${c.name}+0x${(v - c.addr).toString(16)}` };
  };
  for (const rel of tokenFiles(Pr)) {
    for (const t of tokens(rel)) {
      if (idx.items[H(t.v)]) continue;
      const it = classify(t.v);
      if (it.k === 'unknown') idx.notes.push(`${rel}:${t.line} 0x${H(t.v)}: no pret symbol contains it`);
      idx.items[H(t.v)] = it;
    }
  }
  // the bench's names: a code symbol keeps its Thumb bit (as a callback is stored); `Name+0xOFF` is a field or an offset
  const byName = new Map();
  for (const x of all) { if (!byName.has(x.name)) byName.set(x.name, new Set()); byName.get(x.name).add(x.addr); }
  idx.names = {};
  const optional = optionalHarnessNames();
  for (const full of Pr.lib ? new Set([...harnessNames(), ...luaNames()]) : []) {
    // `Name#2` is the second of several static symbols with that name (by address); `Name+0xOFF` an offset inside it
    const [, name, nth, off] = full.match(/^(\w+?)(?:#(\d+))?(?:\+(0x[0-9a-f]+))?$/);
    const at = [...(byName.get(name) ?? [])].sort((x, y) => x - y);
    // a name only an expansion hack has (p12's DoBattleIntro): the bench reads it from that ROM's symbols.lua, never from here
    if (!at.length && !nth && !off && expansionOnly(name)) { idx.notes.push(`harness name ${full}: not in ${Pr.sym}, read from a hack's symbols.lua`); continue; }
    if (!at.length && !nth && !off && optional.has(full)) { idx.notes.push(`harness name ${full}: not in ${Pr.sym}, optional in the bench (orNull)`); continue; }
    if (!at.length || (at.length > 1 && !nth) || (nth && !at[nth - 1])) throw new Error(`harness name ${full}: ${at.length ? `ambiguous in ${Pr.sym} (write Name#N)` : `not in ${Pr.sym}`}`);
    const a0 = at[nth ? nth - 1 : 0];
    const v = off ? a0 + parseInt(off, 16) : inRom(a0) && byStart.get(a0).size && !FORCE_DATA.has(name) && isCode(a0) ? a0 | 1 : a0;
    const it = classify(v);
    if (it.k === 'unknown') throw new Error(`harness name ${full}: no pret symbol contains 0x${H(v)}`);
    idx.items[H(v)] ??= it;
    idx.names[full] = H(v);
  }
  return idx;
}

// ---------------------------------------------------------------- relocation
export function relocator(ref, cand, idx, label = 'BPEE') {
  const memo = new Map(), busy = new Set();
  const mstats = { bl: 0, pool: 0, adr: 0, jump: 0, functions: 0 };
  const majority = (votes) => {
    const tally = new Map();
    for (const v of votes) tally.set(v, (tally.get(v) ?? 0) + 1);
    const ranked = [...tally].sort((a, b) => b[1] - a[1]);
    if (!ranked.length || (ranked[1] && ranked[1][1] === ranked[0][1])) return null;
    return { to: ranked[0][0], agree: ranked[0][1], of: votes.length };
  };
  // a result is memoised once; a failure found deep in the graph (where callers and witnesses are not followed) is
  // computed again when the same entry is asked for at a shallower depth
  const once = (key, depth, f) => {
    const old = memo.get(key);
    if (old && (old.to || old.depth <= depth)) return old;
    if (busy.has(key)) return { to: null, why: 'circular', depth: Infinity };
    busy.add(key);
    const r = f();
    busy.delete(key);
    r.depth = depth;
    memo.set(key, r);
    return r;
  };
  const any = (h, depth) => (idx.fn[h] ? fn(h, depth) : data(h, depth));
  // Pool order: the literals a function loads (ldr rX,[pc,#n]), by address, read from its first instruction up to its first
  // literal. A function found by its callers or a pointer (not by its body) may be compiled differently here (the English
  // FireRed keeps AGB_ASSERT paths the European release builds drop: other offsets, the same literals in the same order),
  // so its witness word is taken at the same position among the literals, not at the same offset. undefined: the reference word
  // is not a literal (the offset is used); null: this function has no literal at that position.
  const pool = (buf, start, size) => {
    const out = new Set();
    let first = start + size;
    for (let p = start; p + 2 <= Math.min(first, start + size); p += 2) {
      const t = ldrPcTarget(p, buf.readUInt16LE(p));
      if (t !== null && t > p) { out.add(t); first = Math.min(first, t); }
    }
    return [...out].sort((x, y) => x - y);
  };
  const poolWord = (c, o, to) => {
    const size = idx.fn[c]?.[0];
    const k = size ? pool(ref, parseInt(c, 16) - ROM, size).indexOf(parseInt(c, 16) - ROM + o) : -1;
    if (k < 0) return undefined;
    if (to - ROM < 0 || to - ROM + size > cand.length) return null; // placed outside the ROM (a hack: a bad vote)
    const t = pool(cand, to - ROM, size)[k];
    return t === undefined || t + 4 > cand.length ? null : cand.readUInt32LE(t);
  };
  const witnessVotes = (wits, depth, max = 3) => {
    // a code witness (a relocated function whose pool literal is read) outranks a data container, whose word may be
    // a copy that a translation never rewrote: the data containers only vote when no function witness did
    const code = wits.filter(([c]) => idx.fn[c]), vc = code.length && code.length < wits.length ? witnessVotes1(code, depth, max) : [];
    return vc.length ? vc : witnessVotes1(wits, depth, max);
  };
  const witnessVotes1 = (wits, depth, max) => {
    const votes = [];
    for (const [c, o, delta] of wits) {
      const r = any(c, depth + 1);
      if (!r.to) continue;
      const pw = idx.fn[c] && r.how !== 'unique' ? poolWord(c, o, r.to) : undefined;
      if (pw === null) continue;
      const at = r.to + o - ROM;
      if (pw === undefined && (at < 0 || at + 4 > cand.length)) continue;
      votes.push((pw ?? cand.readUInt32LE(at)) - delta);
      if (votes.filter((v) => v === votes.at(-1)).length >= max) break;
    }
    return votes;
  };
  // the masked body of a function and its hits in the candidate (up to 64, for the neighbour rule)
  const bodies = new Map();
  const body = (h) => {
    if (!bodies.has(h)) {
      const a = parseInt(h, 16), m = maskFunction(ref, a - ROM, idx.fn[h][0]);
      for (const k of ['bl', 'pool', 'adr', 'jump']) mstats[k] += m.stats[k];
      mstats.functions++;
      bodies.set(h, { m, hits: findAll(cand, m.pat, m.mask, 64) });
    }
    return bodies.get(h);
  };
  // neighbour rule: index functions whose body is unique give the local shift of the code; an ambiguous body is
  // accepted at the hit that the nearest such function below or above (within NEIGHBOUR bytes) predicts
  let anchors = null;
  const neighbour = (a, hits) => {
    if (!anchors) {
      anchors = Object.keys(idx.fn).map((h) => [parseInt(h, 16), body(h).hits]).filter(([, x]) => x.length === 1)
        .map(([b, x]) => [b, x[0] + ROM - b]).sort((x, y) => x[0] - y[0]);
    }
    let i = anchors.findIndex(([b]) => b > a);
    if (i < 0) i = anchors.length;
    const near = [anchors[i - 1], anchors[i]].filter((x) => x && Math.abs(x[0] - a) <= NEIGHBOUR);
    const picks = new Set(near.map(([, s]) => a + s).filter((t) => hits.includes(t - ROM)));
    return picks.size === 1 ? [...picks][0] : null;
  };
  function fn(h, depth = 0) {
    return once(`f${h}`, depth, () => {
      const a = parseInt(h, 16);
      const [size, callers, wits] = idx.fn[h];
      const { m, hits } = body(h);
      if (hits.length === 1) return { to: hits[0] + ROM, how: 'unique' };
      if (depth <= MAX_DEPTH) {
        const votes = [];
        for (const [c, o] of callers) {
          const r = fn(c, depth + 1);
          if (!r.to) continue;
          const p = r.to + o - ROM;
          if (p < 0 || p + 4 > cand.length) continue; // a caller placed outside the ROM (a hack: a bad pointer vote)
          const h1 = cand.readUInt16LE(p), h2 = cand.readUInt16LE(p + 2);
          if (isBL1(h1) && isBL2(h2)) votes.push(blTarget(h1, h2, r.to + o));
        }
        const v = majority(votes);
        if (v) return { to: v.to, how: 'caller' };
        const w = majority(witnessVotes(wits, depth).map((x) => x & ~1));
        if (w) return { to: w.to, how: 'pointer' };
      }
      if (hits.length) {
        const t = neighbour(a, hits);
        if (t) return { to: t, how: 'neighbour' };
        return { to: null, why: `body matches ${hits.length >= 64 ? '64+' : hits.length} places; no caller, pointer or neighbour picks one` };
      }
      for (const n of [32, 16]) {
        if (size <= n) continue;
        const p = findAll(cand, m.pat.subarray(0, n), m.mask.subarray(0, n), 2);
        if (p.length === 1) return { to: p[0] + ROM, how: 'prefix' };
      }
      return { to: null, why: 'no match (body or 16/32-byte prefix)' };
    });
  }
  // the first bytes of a ROM data item with every pointer-looking window masked, searched at the same parity
  const content = (a, size) => {
    const n = Math.min(64, Math.max(size, 16)), { pat, mask } = maskData(ref, a - ROM, n);
    const same = findAll(cand, pat, mask, 2, a & 1);
    // a translated ROM may move a byte-aligned script (no alignment) to the other parity: look there when the same one has no hit
    return same.length ? same : findAll(cand, pat, mask, 2, 1 - (a & 1));
  };
  function data(h, depth = 0) {
    return once(`d${h}`, depth, () => {
      const a = parseInt(h, 16);
      const [size, wits] = idx.data[h] ?? [4, []];
      let tried = 0;
      if (depth <= MAX_DEPTH) {
        const votes = witnessVotes(wits, depth);
        tried = votes.length;
        const v = majority(votes);
        if (v) return { to: v.to, how: v.agree >= 2 ? 'vote' : 'single', agree: v.agree, of: v.of, size };
      }
      if (inRom(a)) {
        const hits = content(a, size);
        if (hits.length === 1) return { to: hits[0] + ROM, how: 'content' };
      }
      return { to: null, why: !wits.length ? 'no pointer witness and no unique content'
        : tried ? 'pointer witnesses did not agree' : 'no witness container relocated' };
    });
  }
  // A translated text cannot match by content. Its second witness is the literal itself: the one witness container is a
  // relocated function (its own masked body matched exactly once here: the same offset; else: the same pool order, or,
  // when the reference word lies past the first pool (a function with several pools), the same offset loaded by an ldr here), the
  // witness word is one of its pool literals (loaded by an ldr, masked as a pointer), and the target is a string as the reference is: the byte before it
  // is the previous string's 0xFF terminator and an 0xFF ends it within 4x the reference length.
  const textAt = (buf, off, max) => off > 0 && buf[off - 1] === 0xFF && buf.subarray(off, off + max).includes(0xFF);
  const literal = (h, r) => {
    const a = parseInt(h, 16), size = idx.data[h]?.[0] ?? 0;
    if (!inRom(a) || !textAt(ref, a - ROM, size) || !textAt(cand, r.to - ROM, 4 * size)) return false;
    return (idx.data[h]?.[1] ?? []).some(([c, o, delta]) => {
      const f = memo.get(`f${c}`);
      if (delta || !f?.to || !body(c).m.mask.subarray(o, o + 4).every((b) => b === 0)) return false;
      // the same compiled code: the same offset; a function found otherwise: the same position among its literals
      if (f.how === 'unique') return cand.readUInt32LE(f.to - ROM + o) === r.to;
      const pw = poolWord(c, o, f.to), at = f.to - ROM + o;
      if (pw !== undefined) return pw === r.to;
      const start = f.to - ROM, size = idx.fn[c][0];
      let loaded = false;
      for (let p = start; p + 2 <= Math.min(start + size, cand.length) && !loaded; p += 2) loaded = ldrPcTarget(p, cand.readUInt16LE(p)) === at;
      return loaded && at + 4 <= cand.length && cand.readUInt32LE(at) === r.to;
    });
  };
  // a second witness for a single-reference item: for ROM data, the masked content at the target matches (numbers do
  // not change between languages); for a text, the literal rule above; else (RAM) an item within NEIGHBOUR bytes that was
  // voted by 2+ witnesses moved by the same amount. None: 'single (unconfirmed)', which the report lists as a problem.
  function confirmSingles() {
    const voted = [...memo.entries()].filter(([k, r]) => k[0] === 'd' && r.how === 'vote').map(([k, r]) => [parseInt(k.slice(1), 16), r.to]);
    for (const [k, r] of memo) {
      if (r.how !== 'single') continue;
      const a = parseInt(k.slice(1), 16), at = r.to - ROM;
      if (inRom(a)) {
        const n = Math.min(32, Math.max(r.size, 4)), { pat, mask } = maskData(ref, a - ROM, n);
        if (at >= 0 && at + n <= cand.length && pat.every((b, i) => ((cand[at + i] ^ b) & mask[i]) === 0)) { r.how = 'single+content'; continue; }
        if (literal(k.slice(1), r)) { r.how = 'single+literal'; continue; }
      }
      r.how = voted.some(([b, t]) => Math.abs(b - a) <= NEIGHBOUR && t - b === r.to - a) ? 'single+neighbour' : 'single (unconfirmed)';
    }
  }
  function sheet(v, h) {
    // exact search of a 64-byte window of the sheet: the first one that is unique in the reference; when the sheet's bytes all
    // repeat elsewhere (a duplicated sheet), the window seen fewest times, paired by order if both ROMs hold it as often
    const size = idx.data[h]?.[0] ?? 64, base = v - ROM, full = fullMask(64);
    let best = null;
    for (let off = 0; off + 64 <= Math.max(size, 64); off += 64) {
      const w = ref.subarray(base + off, base + off + 64);
      if (w.every((b) => b === w[0])) continue;
      const R = findAll(ref, w, full, 16, (base + off) & 1);
      if (!best || R.length < best.R.length) best = { off, w, R };
      if (R.length === 1) break;
    }
    if (!best) return data(h);
    const { off, w, R } = best, C = findAll(cand, w, full, 16, (base + off) & 1);
    if (R.length === 1 && C.length === 1) return { to: C[0] - off + ROM, how: off ? 'exact (later window)' : 'exact', window: off };
    if (R.length > 1 && R.length < 16 && R.length === C.length) return { to: C[R.indexOf(base + off)] - off + ROM, how: 'exact (copies paired by order)', window: off };
    const d = data(h);
    return d.to ? d : { to: null, why: `window +0x${off.toString(16)} seen ${R.length}x in ${label} and ${C.length}x here; ${d.why}` };
  }
  function item(v) {
    const it = idx.items[hex8(v)];
    if (!it) return { to: null, why: 'not in tools/port-syms-index.json (rebuild with --index)' };
    if (it.k === 'layout') return { to: v, how: 'layout' };
    if (it.k === 'header') return { to: v, how: 'header' };
    if (it.k === 'unknown') return { to: null, why: 'no pret symbol contains it' };
    if (it.k === 'fn') { const r = fn(it.c); return r.to ? { ...r, to: r.to | (v & 1) } : r; }
    if (it.k === 'sheet') return sheet(v, it.c);
    if (it.k === 'data') return data(it.c);
    const r = any(it.c, 0);
    if (!r.to) return r;
    const to = r.to + it.o;
    if (idx.fn[it.c]) { // a site inside a function: its halfword must be the reference's (RAM fields are not compared)
      const at = (to & ~1) - ROM;
      if (at < 0 || at + 2 > cand.length) return { to: null, why: `found at 0x${hex8(to)}, outside the ROM` };
      if (ref.readUInt16LE((v & ~1) - ROM) !== cand.readUInt16LE(at)) {
        return { to: null, why: `found at 0x${hex8(to)} but the halfword differs` };
      }
    }
    return { to, get how() { return `site/${r.how}`; } };
  }
  return { item, mstats, confirmSingles, data, fn };
}

// ---------------------------------------------------------------- map headers, one-time scripts, defeat texts
// Every script pointer reachable from the map headers, in walk order: [[where, pointer]]
export function walkMaps(rom, groups) {
  const u8 = (a) => rom[a - ROM], u16 = (a) => rom.readUInt16LE(a - ROM), u32 = (a) => rom.readUInt32LE(a - ROM);
  const G = [];
  for (let i = 0; i < 64; i++) {
    const g = u32(groups + 4 * i);
    if (!inRom(g) || g >= groups || (G.length && g <= G.at(-1))) break;
    G.push(g);
  }
  const out = [];
  for (let i = 0; i < G.length; i++) {
    const end = i + 1 < G.length ? G[i + 1] : groups;
    for (let h = G[i], m = 0; h < end; h += 4, m++) {
      const H = u32(h), at = `${i}.${m}`;
      if (!inRom(H)) continue;
      const E = u32(H + 4), S = u32(H + 8);
      if (inRom(E)) {
        const [no, , nc, nb] = [u8(E), u8(E + 1), u8(E + 2), u8(E + 3)];
        const [O, C, B] = [u32(E + 4), u32(E + 12), u32(E + 16)];
        for (let k = 0; k < no; k++) out.push([`${at} object ${k}`, u32(O + 24 * k + 16)]);
        for (let k = 0; k < nc; k++) out.push([`${at} coord ${k}`, u32(C + 16 * k + 12)]);
        for (let k = 0; k < nb; k++) if (u8(B + 12 * k + 5) < 5) out.push([`${at} bg ${k}`, u32(B + 12 * k + 8)]);
      }
      if (inRom(S)) {
        for (let p = S, n = 0; u8(p) !== 0 && n < 16; p += 5, n++) {
          const t = u8(p), q = u32(p + 1);
          if (!inRom(q)) break;
          if (t === 2 || t === 4) {
            for (let e = q, k = 0; u16(e) !== 0 && k < 64; e += 8, k++) out.push([`${at} mapscript ${n}.${k}`, u32(e + 4)]);
          } else out.push([`${at} mapscript ${n}`, q]);
        }
      }
    }
  }
  return { groups: G.length, scripts: out };
}

function scriptMap(ref, cand, refGroups, candGroups) {
  const a = walkMaps(ref, refGroups), b = walkMaps(cand, candGroups);
  const map = new Map(), conflicts = new Set();
  let opcodeDiff = 0;
  const same = a.scripts.length === b.scripts.length && a.scripts.every(([w], i) => b.scripts[i][0] === w);
  if (same) {
    a.scripts.forEach(([, p], i) => {
      const q = b.scripts[i][1];
      if (!inRom(p) || !inRom(q)) return;
      if (map.has(p) && map.get(p) !== q) conflicts.add(p);
      map.set(p, q);
    });
    for (const [p, q] of map) if (ref[p - ROM] !== cand[q - ROM]) opcodeDiff++;
  }
  return { map, conflicts, opcodeDiff, same, refCount: a.scripts.length, candCount: b.scripts.length, groups: [a.groups, b.groups] };
}

// The defeat text of trainer `id`: the pointer argument of its trainerbattle command (0x5C type u16 trainer u16 local_id,
// then pointers). The 6-byte command head is found in both ROMs and paired by order.
function defeatText(ref, cand, id, text, cache, label = 'BPEE') {
  const needle = Buffer.alloc(4);
  needle.writeUInt32LE(text);
  for (const q of positions(ref, needle)) {
    for (let j = 0; j < 4; j++) {
      const L = q - 6 - 4 * j;
      if (L < 0 || ref[L] !== 0x5C || ref.readUInt16LE(L + 2) !== id) continue;
      const head = ref.subarray(L, L + 6), key = head.toString('hex');
      if (!cache.has(key)) cache.set(key, [positions(ref, head), positions(cand, head)]);
      let [R, C] = cache.get(key);
      // a translated ROM may hold the same 6 bytes by chance (data): keep only the hits whose three words after the head are
      // pointers wherever BPEE's are (a command's arguments), when that leaves as many hits as BPEE has
      if (C.length > R.length) {
        const shape = (b, p) => [0, 1, 2].map((k) => (p + 6 + 4 * k + 4 <= b.length && isPointer(b.readUInt32LE(p + 6 + 4 * k)) ? 1 : 0)).join('');
        const keep = C.filter((c) => R.every((r) => shape(cand, c) === shape(ref, r)));
        if (keep.length === R.length) C = keep;
      }
      if (R.length !== C.length) return { to: null, why: `trainerbattle head seen ${R.length}x in BPEE, ${C.length}x here` };
      const to = cand.readUInt32LE(C[R.indexOf(L)] + 6 + 4 * j);
      return inRom(to) ? { to, how: 'trainerbattle' } : { to: null, why: 'argument is not a ROM pointer' };
    }
  }
  return { to: null, why: `no trainerbattle command with this text in ${label}` };
}

// When the head is seen a different number of times and the shape filter above cannot fix it (the reference itself holds
// the 6 bytes once as a command and once as data, so no single shape fits every hit), pair only the hits of the command's
// own shape: the ones whose three words after the head are pointers exactly where this command's are (FireRed French,
// trainer 93: a command, a data copy in both ROMs and one more data copy in the French graphics).
function defeatTextByShape(ref, cand, id, text, cache) {
  const needle = Buffer.alloc(4);
  needle.writeUInt32LE(text);
  const shape = (b, p) => [0, 1, 2].map((k) => (p + 6 + 4 * k + 4 <= b.length && isPointer(b.readUInt32LE(p + 6 + 4 * k)) ? 1 : 0)).join('');
  for (const q of positions(ref, needle)) {
    for (let j = 0; j < 4; j++) {
      const L = q - 6 - 4 * j;
      if (L < 0 || ref[L] !== 0x5C || ref.readUInt16LE(L + 2) !== id) continue;
      const key = ref.subarray(L, L + 6).toString('hex');
      if (!cache.has(key)) cache.set(key, [positions(ref, ref.subarray(L, L + 6)), positions(cand, ref.subarray(L, L + 6))]);
      const [R0, C0] = cache.get(key), want = shape(ref, L);
      const R = R0.filter((r) => shape(ref, r) === want), C = C0.filter((c) => shape(cand, c) === want);
      if (R.length !== C.length) return null;
      const to = cand.readUInt32LE(C[R.indexOf(L)] + 6 + 4 * j);
      return inRom(to) ? { to, how: 'trainerbattle' } : null;
    }
  }
  return null;
}

// ---------------------------------------------------------------- expected.lua (same output as tools/gen-expected.mjs)
export function genExpected(rom, symsSrc, ident, Pr = refProfile()) {
  const sites = [];
  for (const m of symsSrc.matchAll(/^\s+(\w+) = 0x([0-9A-F]{8}),$/gm)) {
    const addr = parseInt(m[2], 16);
    if (addr >= 0x08000000 && addr < 0x0A000000) sites.push([m[1], addr]);
  }
  const blAt = (off) => {
    const hi = rom.readUInt16LE(off), lo = rom.readUInt16LE(off + 2);
    return isBL1(hi) && isBL2(lo) ? blTarget(hi, lo, off + ROM) : null;
  };
  const errors = [], hooks = [], literals = [];
  const hookRe = /^\s+\{ "(\w+)", "(bl|entry3|entry|word)", 0x([0-9A-F]{8}), 0x([0-9A-F]{4}), (0x[0-9A-F]{8}|0) \},$/gm;
  for (const m of symsSrc.matchAll(hookRe)) {
    const [, name, kind] = m;
    const at = parseInt(m[3], 16), size = parseInt(m[4], 16), callee = Number(m[5]), base = at - ROM;
    if (kind === 'entry' || kind === 'entry3') { // entry3: the 12-byte entry that keeps r3 (lua/lib/loader.lua)
      if (at % 4 !== 0) errors.push(`${name}: the entry is not 4-aligned`);
      hooks.push([name, kind, at, rom.subarray(base, base + (kind === 'entry3' ? 12 : 8)).toString('hex')]);
      continue;
    }
    if (kind === 'word') { // FireRed: every aligned word of the function holding callee|1, each loaded by an ldr (gen-expected.mjs)
      const want = (callee | 1) >>> 0, words = [];
      for (let off = (base + 3) & ~3; off + 4 <= base + size; off += 4) if (rom.readUInt32LE(off) === want) words.push(off);
      const loaded = (w) => [...Array(size >> 1).keys()].some((i) => ldrPcTarget(base + 2 * i, rom.readUInt16LE(base + 2 * i)) === w);
      if (!words.length || !words.every(loaded)) { errors.push(`${name}: ${words.length} words, not each loaded by an ldr`); continue; }
      for (const w of words) hooks.push([name, kind, w + ROM, rom.subarray(w, w + 4).toString('hex')]);
      continue;
    }
    const found = [];
    for (let off = base; off + 4 <= base + size; off += 2) if (blAt(off) === callee) found.push(off);
    if (found.length !== 1) { errors.push(`${name}: ${found.length} BL calls (expected 1)`); continue; }
    hooks.push([name, kind, found[0] + ROM, rom.subarray(found[0], found[0] + 4).toString('hex')]);
  }
  const litRe = /^\s+\{ "(\w+)", 0x([0-9A-F]{8}), 0x([0-9A-F]{4}), 0x([0-9A-F]{8}), 0x([0-9A-F]{8}) \},$/gm;
  for (const m of symsSrc.matchAll(litRe)) {
    const [, name] = m;
    const base = parseInt(m[2], 16) - ROM, size = parseInt(m[3], 16), value = parseInt(m[4], 16);
    const at = [];
    for (let off = (base + 3) & ~3; off + 4 <= base + size; off += 4) if (rom.readUInt32LE(off) === value) at.push(off);
    const refs = at.length === 1 ? [...Array(size >> 1).keys()].map((i) => base + 2 * i)
      .filter((o) => ldrPcTarget(o, rom.readUInt16LE(o)) === at[0]) : [];
    if (at.length !== 1 || refs.length !== 1) { errors.push(`${name}: ${at.length} literals, ${refs.length} loads (expected 1 and 1)`); continue; }
    literals.push([name, at[0] + ROM, rom.subarray(at[0], at[0] + 4).toString('hex')]);
  }
  const vm = symsSrc.match(/^\s+veneer = \{ 0x([0-9A-F]{8}), 0x([0-9A-F]{4}) \}/m);
  const veneer = { base: parseInt(vm[1], 16), size: parseInt(vm[2], 16) };
  if (veneer.base % 4 !== 0) errors.push('the veneer is not 4-aligned');
  const vhead = rom.subarray(veneer.base - ROM, veneer.base - ROM + 4).toString('hex');
  const h8 = (n) => '0x' + hex8(n);
  const hooked = new Set(hooks.filter((x) => x[1] === 'entry' || x[1] === 'entry3').map((x) => x[2]));
  const lines = sites.filter(([, a]) => !hooked.has(a)).map(([name, addr]) => {
    const off = (addr & ~1) - ROM;
    return `    { "${name}", 0x${hex8(addr & ~1)}, "${rom.subarray(off, off + 4).toString('hex')}" },`;
  });
  const text = `-- Identity of the target ROM (${ident.gameCode} rev${ident.revision}) and the original bytes of every function that is called.
-- GENERATED by tools/port-syms.mjs; do not edit by hand. 4 bytes per site, not a dump.
return {
  sha1 = "${ident.sha1}",   -- informational only: mGBA gives the CRC32
  crc32 = 0x${ident.crc32.toString(16).padStart(8, '0')},
  gameCode = "${ident.gameCode}",
  revision = ${ident.revision},
  stubBase = 0x${Pr.stub.stubBase.toString(16).toUpperCase()},
  stubMax = 0x${Pr.stub.stubMax.toString(16).toUpperCase()},
  tableBase = 0x${Pr.stub.tableBase.toString(16).toUpperCase()},
  tableMax = 0x${Pr.stub.tableMax.toString(16).toUpperCase()},
  -- { name, address (without the Thumb bit), first 4 bytes }
  sites = {
${lines.join('\n')}
  },
  -- hooks: { name, kind, address where it is written, original bytes (4 'bl', 8 'entry') }
  hooks = {
${hooks.map(([n, k, a, b]) => `    { "${n}", "${k}", ${h8(a)}, "${b}" },`).join('\n')}
  },
  -- literals that Lua changes for the duration of a pair battle: { name, address, original bytes }
  literals = {
${literals.map(([n, a, b]) => `    { "${n}", ${h8(a)}, "${b}" },`).join('\n')}
  },
  -- 8-byte veneers in test code that the game never calls; head = their first 4 original bytes
  veneer = { base = ${h8(veneer.base)}, size = 0x${veneer.size.toString(16).toUpperCase()}, head = "${vhead}" },
}
`;
  return { text, errors, counts: { sites: lines.length, hooks: hooks.length, literals: literals.length } };
}

// ---------------------------------------------------------------- the port
export function identify(rom) {
  return {
    sha1: createHash('sha1').update(rom).digest('hex'), crc32: crc32(rom) >>> 0,
    gameCode: rom.subarray(0xAC, 0xB0).toString('latin1'), revision: rom[0xBC], title: rom.subarray(0xA0, 0xAC).toString('latin1'),
  };
}

// The stub's place for a candidate whose data end at `tailAbs` (first free byte, absolute address): its own layout (`own`); else the
// reference's language layout (FireRed/LeafGreen languages, the stub grew past what the +4 KB shift gives, so every
// language dump shares one place whose base is the longest language tail rounded up to 0x100 and whose end is the table's, which
// stays) when this ROM's data end below its base; else the reference's place moved by the shift rounded up to 4 KB.
export function stubPlace(Pr, own, tailAbs) {
  const shift = Math.max(0, Math.ceil((tailAbs - Pr.stub.stubBase) / 0x1000) * 0x1000);
  const lang = !own && shift && Pr.lang && tailAbs <= Pr.lang.stubBase ? Pr.lang : null;
  const stub = own ?? lang ?? { ...Pr.stub, stubBase: Pr.stub.stubBase + shift, tableBase: Pr.stub.tableBase + shift };
  return { stub, lang, shift };
}

export function port(ref, cand, idx, Pr = refProfile()) {
  const R = relocator(ref, cand, idx, Pr.short);
  const src = (f) => readFileSync(join(root, Pr.dir, f), 'utf8');
  const ident = identify(cand);
  // the stub's place: this ROM's own config (tools/games/<id>.mjs) when it has one; else the reference's, moved past this ROM's
  // data when that data reaches it. A translated ROM is longer than its reference (FireRed's languages end 0x166C..0x17CC bytes
  // past BPRE's end, into BPRE's stubBase): stub and table move together by the shift rounded up to 4 KB, sizes unchanged.
  let tail = cand.length;
  while (tail > 0 && cand[tail - 1] === 0xFF) tail--;
  const own = GAMES[dataId(ident)]?.layout;
  const { stub, lang, shift } = stubPlace(Pr, own, tail + ROM);
  const layout = { stub, tail: tail + ROM, free: own || shift ? [stub.stubBase, 0x09000000] : Pr.free,
    from: own ? `tools/games/${dataId(ident)}.mjs` : lang ? `${Pr.label}'s language layout (shared by every language dump)` : shift ? `${Pr.label} moved by +0x${shift.toString(16).toUpperCase()} past this ROM's data` : `${Pr.label}, the reference` };
  const results = new Map(); // token value -> { to, how } | { to: null, why }
  const rel = (v) => { if (!results.has(v)) results.set(v, R.item(v)); return results.get(v); };
  const where = new Map(); // token value -> [file:line]
  const substAll = (text) => text.replace(TOKEN_RE, (m, h) => {
    const v = parseInt(h, 16);
    if (!isPointer(v) || !rel(v).to) return m;
    const s = hex8(rel(v).to);
    return '0x' + (h === h.toUpperCase() ? s : s.toLowerCase());
  });
  // pinned.lua of a reference: the keys are BPEE addresses (the bench's spelling) and stay; only the values move
  const subst = (text, f) => (valuesOnly(f) ? text.split(/(\[0x[0-9A-Fa-f]{8}\])/).map((p, i) => (i % 2 ? p : substAll(p))).join('') : substAll(text));
  for (const f of [...tokenFiles(Pr), ...(Pr.lib ? ['harness'] : [])]) {
    for (const t of f === 'harness' ? harnessTokens(idx) : tokens(f)) {
      if (!where.has(t.v)) where.set(t.v, []);
      where.get(t.v).push(`${f}:${t.line}`);
      rel(t.v);
    }
  }
  R.confirmSingles();
  // table invariants: checked at the relocated address
  const invariants = [];
  for (const [h, it] of Object.entries(idx.items)) {
    const want = Pr.invariants[it.n], r = results.get(parseInt(h, 16));
    if (!want || !r) continue;
    const got = r.to ? want.map((_, i) => cand.readUInt16LE(r.to - ROM + 2 * i)) : [];
    invariants.push({ name: it.n, want, got, ok: want.every((x, i) => x === got[i]) });
  }
  const head = (file) => `-- GENERATED by tools/port-syms.mjs from ${Pr.dir}/${file} (${Pr.label}) for ${ident.gameCode} rev${ident.revision}; do not edit by hand.\n`;
  const retarget = (s) => s.split(`Target ROM: ${Pr.label}.`).join(`Target ROM: ${ident.gameCode} rev${ident.revision} (relocated from ${Pr.label}).`);
  const files = {};
  for (const f of Pr.subst) files[f] = head(f) + retarget(subst(src(f), f));
  // files with no address (flag policy, NPC classes, script-reading tables): the reference's, retargeted
  for (const f of Pr.copy) files[f] = head(f) + retarget(src(f));

  // one-time scripts through the map headers (gMapGroups is relocated like any data item)
  const groupsTok = Object.entries(idx.items).find(([, it]) => it.n === 'gMapGroups');
  const refGroups = groupsTok ? parseInt(groupsTok[0], 16) : null;
  const cg = refGroups ? rel(refGroups) : { to: null };
  const walk = cg.to ? scriptMap(ref, cand, refGroups, cg.to) : null;
  const onetime = { mapped: 0, unresolved: [] };
  const rows = [], keep = [];
  for (const line of src('onetime.lua').split('\n')) {
    const m = line.match(/^  \{ 0x([0-9A-F]{8}), (0x[0-9A-F]{4}), (\d) \},(.*)$/);
    if (!m) { keep.push(line); continue; }
    const a = parseInt(m[1], 16), to = walk?.same && !walk.conflicts.has(a) ? walk.map.get(a) : undefined;
    if (to === undefined) { onetime.unresolved.push(`0x${hex8(a)}${m[4]}`); rows.push([a, line]); continue; }
    onetime.mapped++;
    rows.push([to, `  { 0x${hex8(to)}, ${m[2]}, ${m[3]} },${m[4]}`]);
  }
  rows.sort((x, y) => x[0] - y[0]);
  const at = keep.indexOf('return {');
  files['onetime.lua'] = head('onetime.lua') + retarget([...keep.slice(0, at + 1), ...rows.map((r) => r[1]), ...keep.slice(at + 1)].join('\n'));

  // defeat texts (pairs.lua field 5)
  const pairs = { mapped: 0, none: 0, unresolved: [] };
  const cache = new Map();
  files['pairs.lua'] = head('pairs.lua') + retarget(src('pairs.lua').replace(
    /^(  \[(\d+)\] = \{ [^}]*, )0x([0-9a-f]{8})( \},.*)$/gm, (line, pre, id, t, post) => {
      const text = parseInt(t, 16);
      if (!text) { pairs.none++; return line; }
      let r = defeatText(ref, cand, Number(id), text, cache, Pr.short);
      if (!r.to && r.why.startsWith('trainerbattle head seen')) r = defeatTextByShape(ref, cand, Number(id), text, cache) ?? r;
      if (!r.to) { pairs.unresolved.push(`trainer ${id} 0x${t}: ${r.why}`); return line; }
      pairs.mapped++;
      return `${pre}0x${hex8(r.to).toLowerCase()}${post}`;
    }));

  // expected.lua from the relocated symbols
  const exp = genExpected(cand, files['symbols.lua'], ident, { ...Pr, stub: layout.stub });
  files['expected.lua'] = exp.text;

  // game_syms.h for the stub (patches/build.sh compiles one stub per ROM): the reference's header with every ADDR_x taken from
  // the relocated symbols.lua `addr` (the Thumb bit kept); the GAME_x constants are source-level, the same in every language
  const addrBlock = files['symbols.lua'].match(/^ {2}addr = \{\n([\s\S]*?)^ {2}\},/m)[1];
  const newAddr = new Map([...addrBlock.matchAll(/^ {4}(\w+) = 0x([0-9A-F]{8}),/gm)].map((m) => [m[1], parseInt(m[2], 16)]));
  const symsErrors = [];
  // The Thumb bit belongs to code only. A reference data symbol can sit on an odd address (gText_BoxFull 0x085E9125): there game_syms.h
  // and symbols.lua agree, while for code symbols.lua has the bit cleared and game_syms.h set.
  const refAddr = new Map([...src('symbols.lua').match(/^ {2}addr = \{\n([\s\S]*?)^ {2}\},/m)[1]
    .matchAll(/^ {4}(\w+) = 0x([0-9A-F]{8}),/gm)].map((m) => [m[1], parseInt(m[2], 16)]));
  files['game_syms.h'] = `/* GENERATED by tools/port-syms.mjs from ${Pr.header} (${Pr.label}) for ${ident.gameCode} rev${ident.revision}; do not edit by hand. */\n` +
    readFileSync(join(root, Pr.header), 'utf8').replace(/^\/\*[\s\S]*?\*\/\n/, '').replace(/^(#define ADDR_(\w+) )0x([0-9A-F]{8})u$/gm, (line, pre, n, v) => {
      if (!newAddr.has(n)) { symsErrors.push(`ADDR_${n} is not in symbols.lua addr`); return line; }
      const thumb = (parseInt(v, 16) & 1) && refAddr.get(n) !== parseInt(v, 16);
      return `${pre}0x${hex8(newAddr.get(n) | (thumb ? 1 : 0))}u`;
    });

  // (Emerald only: a FireRed reference's names.lua and pinned.lua are relocated above like its other files)
  const namesErrors = [];
  if (Pr.lib) {
    // names.lua: the address of every pret name lua/ asks for (lib/names.lua), the Thumb bit kept on a callback value
    let namesText = head('names.lua').replace('from lua/data/names.lua (BPEE rev0) ', 'from tools/port-syms-index.json (BPEE rev0 reference) ') +
      '-- pret name -> address in this ROM; a site is Name+0xOFF, a static shared by several symbols Name#N.\nreturn {\n';
    for (const full of luaNames()) {
      const h = idx.names?.[full];
      if (!h) { namesErrors.push(`${full}: not in tools/port-syms-index.json (node tools/port-syms.mjs --index <pokeemerald.sym>)`); continue; }
      const r = rel(parseInt(h, 16));
      if (!r.to) { namesErrors.push(`${full}: ${r.why}`); continue; }
      namesText += `  ["${full}"] = 0x${hex8(r.to)}, -- ${r.how}\n`;
    }
    files['names.lua'] = namesText + '}\n';

    // pinned.lua: each address token still written in lua/ or asked by the bench, in the BPEE spelling -> this ROM (the bench reads it, lib/addr.mjs)
    let pinned = `-- GENERATED by tools/port-syms.mjs; do not edit by hand. ${ident.gameCode} rev${ident.revision}.\n`;
    pinned += '-- BPEE rev0 address hard-coded in lua/ -> the same thing in this ROM, per file.\nreturn {\n';
    for (const f of [...libFiles(), 'harness']) {
      const ts = [...new Map((f === 'harness' ? harnessTokens(idx) : tokens(f)).map((t) => [t.v, t])).values()];
      if (!ts.length) continue;
      pinned += `  ["${f.replace(/^lua\//, '')}"] = {\n`;
      for (const t of ts) {
        const r = results.get(t.v), it = idx.items[hex8(t.v)];
        pinned += `    [0x${hex8(t.v)}] = ${r.to ? '0x' + hex8(r.to) : 'false'}, -- line ${t.line}: ${it?.n ?? it?.k ?? '?'}` +
          `${r.to ? ` (${r.how})` : ` UNRESOLVED: ${r.why}`}\n`;
      }
      pinned += '  },\n';
    }
    files['pinned.lua'] = pinned + '}\n';
  }

  // the reserved EWRAM tail: every EWRAM pool word the code loads (ldr rX,[pc,#n] in the code, which ends with the last
  // relocated function), the highest one below the block, and any inside it. Graphics and tables are not scanned: their
  // bytes read as EWRAM words by chance.
  let codeEnd = 0;
  for (const [v, r] of results) {
    const it = idx.items[hex8(v)];
    // a function "relocated" outside the image (a hack's pool word read as a pointer) does not extend the code
    if (r.to && it?.k === 'fn' && r.to >= ROM && r.to < ROM + cand.length) codeEnd = Math.max(codeEnd, (r.to & ~1) + idx.fn[it.c][0]);
  }
  // the veneer area must be dead code in this ROM too: no BL lands in it and no word of the code points into it. A word past
  // the code (graphics, tables) that reads as a pointer into it is listed apart: compressed art holds such words by chance
  // (FireRed rev 1: gMonBackPic_Delibird 0x08DC971C reads 0x08009703).
  const vm = files['symbols.lua'].match(/veneer = \{ 0x([0-9A-F]{8}), 0x([0-9A-F]{4}) \}/);
  const vb = parseInt(vm[1], 16), ve = vb + parseInt(vm[2], 16), veneerRefs = [], veneerData = [];
  for (let p = 0; p + 4 <= cand.length; p += 2) {
    const h1 = cand.readUInt16LE(p), w = p & 3 ? 0 : cand.readUInt32LE(p) & ~1;
    const t = isBL1(h1) && isBL2(cand.readUInt16LE(p + 2)) ? blTarget(h1, cand.readUInt16LE(p + 2), p + ROM) : 0;
    if ((t >= vb && t < ve) || (w >= vb && w < ve)) {
      if (p + ROM >= vb && p + ROM < ve) continue;
      (t >= vb && t < ve) || p + ROM < codeEnd ? veneerRefs.push(`0x${hex8(p + ROM)}`) : veneerData.push(`0x${hex8(p + ROM)}`);
    }
  }

  const ewram = { top: 0, inside: [], loads: 0, codeEnd };
  // a hack's relocated function may sit near the end of the image (its code moved to free ROM): never read past the image
  for (let p = 0; p + 2 <= Math.min(codeEnd - ROM, cand.length); p += 2) {
    const t = ldrPcTarget(p, cand.readUInt16LE(p));
    if (t === null || t + 4 > cand.length) continue;
    const w = cand.readUInt32LE(t);
    if (w < 0x02000000 || w >= 0x02040000) continue;
    ewram.loads++;
    if (w >= Pr.ewram[0]) ewram.inside.push(`0x${hex8(w)} loaded at 0x${hex8(p + ROM)}`);
    else if (w > ewram.top) ewram.top = w;
  }

  // free ROM
  // the stub layout is a 16 MiB cartridge's; a hack image of another size (32 MiB) fails, and its range is still read so the
  // report says where it is used
  let freeBad = -1;
  for (let i = layout.free[0] - ROM; i < Math.min(layout.free[1] - ROM, cand.length); i++) if (cand[i] !== 0xFF) { freeBad = i + ROM; break; }
  const sizeBad = cand.length !== 0x1000000 ? cand.length : 0;

  return { Pr, ident, layout, files, results, where, walk, onetime, pairs, exp, freeBad, sizeBad, invariants, veneerRefs, veneerData, symsErrors, namesErrors, ewram, mstats: R.mstats };
}

// ---------------------------------------------------------------- report
function category(v, it) {
  if (!it || it.k === 'unknown') return 'unclassified';
  if (it.k === 'layout') return 'layout (our memory map, kept)';
  if (it.k === 'header') return 'header fields (fixed by the GBA format, kept)';
  if (it.k === 'fn') return 'functions';
  if (it.k === 'sheet') return 'sprite sheets';
  if (it.k === 'site') return inRom(v) ? 'sites (offset in a ROM symbol)' : 'RAM fields (offset in a variable)';
  return inRom(v) ? 'ROM data' : 'RAM variables';
}
export function report(P, idx, selfTest) {
  const Pr = P.Pr ?? refProfile();
  const cats = new Map();
  for (const [v, r] of P.results) {
    const c = category(v, idx.items[hex8(v)]);
    if (!cats.has(c)) cats.set(c, { total: 0, how: {}, own: 0, bad: [] });
    const e = cats.get(c);
    e.total++;
    const k = r.to ? r.how : 'unresolved';
    e.how[k] = (e.how[k] ?? 0) + 1;
    if (r.to === v) e.own++;
    const label = `0x${hex8(v)} ${idx.items[hex8(v)]?.n ?? ''} (${(P.where.get(v) ?? []).join(', ')})`;
    if (!r.to) e.bad.push(`${label}: ${r.why}`);
    else if (selfTest && r.to !== v) e.bad.push(`${label}: mapped to 0x${hex8(r.to)}`);
    else if (r.how.includes('unconfirmed')) e.bad.push(`${label}: one witness at 0x${hex8(r.to)}, no second one confirms it`);
  }
  const I = P.ident;
  let md = `# port-syms report: ${I.gameCode} rev${I.revision}\n\n`;
  md += `ROM: \`${I.title}\` ${I.gameCode} rev${I.revision}, CRC32 \`${I.crc32.toString(16).padStart(8, '0')}\`, SHA-1 \`${I.sha1}\`.\n\n`;
  md += `| Category | Items | How (count) | ${selfTest ? 'At its own address' : 'Unresolved'} |\n|---|---:|---|---:|\n`;
  for (const [c, e] of [...cats].sort()) {
    const how = Object.entries(e.how).sort((a, b) => b[1] - a[1]).map(([k, n]) => `${k} ${n}`).join(', ');
    md += `| ${c} | ${e.total} | ${how} | ${selfTest ? `${e.own}/${e.total}` : e.how.unresolved ?? 0} |\n`;
  }
  const W = P.walk, ot = P.onetime, pr = P.pairs;
  const own = (n) => (selfTest ? `${n}/${n}` : 0);
  md += `| one-time scripts (map-header walk) | ${ot.mapped + ot.unresolved.length} | walk ${ot.mapped} | ${selfTest ? `${ot.mapped}/${ot.mapped + ot.unresolved.length}` : ot.unresolved.length} |\n`;
  md += `| defeat texts (pairs.lua) | ${pr.mapped + pr.unresolved.length} | trainerbattle ${pr.mapped} (+${pr.none} rows without text) | ${selfTest ? `${pr.mapped}/${pr.mapped + pr.unresolved.length}` : pr.unresolved.length} |\n`;
  md += `| expected.lua records | ${P.exp.counts.sites + P.exp.counts.hooks + P.exp.counts.literals + 1} | ${P.exp.counts.sites} sites, ${P.exp.counts.hooks} hooks, ${P.exp.counts.literals} literals, 1 veneer, rebuilt from the ROM | ${P.exp.errors.length ? P.exp.errors.length + ' errors' : own(P.exp.counts.sites + P.exp.counts.hooks + P.exp.counts.literals + 1)} |\n\n`;
  md += W ? `Map walk: ${W.groups.join(' / ')} groups, ${W.refCount} / ${W.candCount} script pointers (${Pr.short} / this ROM), ` +
    `${W.same ? 'same structure' : 'STRUCTURE DIFFERS'}, ${W.conflicts.size} conflicts, ${W.opcodeDiff} first-opcode differences.\n\n` : 'Map walk: gMapGroups not relocated.\n\n';
  for (const x of P.invariants) md += `Invariant ${x.name}: ${x.ok ? 'holds' : 'FAILS'} (${x.got.join(', ') || 'not relocated'}; expected ${x.want.join(', ')}).

`;
  md += `Veneer area: ${P.veneerRefs.length ? `REFERENCED from ${P.veneerRefs.slice(0, 8).join(', ')}` : 'dead code (no BL into it, no word points into it)'}` +
    `${P.veneerData?.length ? `; past the code (0x${hex8(P.ewram.codeEnd)}), data words read as pointers into it at ${P.veneerData.slice(0, 8).join(', ')} (not code: not a problem)` : ''}.

`;
  md += `Reserved EWRAM 0x${hex8(Pr.ewram[0])}..0x${hex8(Pr.ewram[1] - 1)}: ${P.ewram.inside.length ? `POINTED AT by ${P.ewram.inside.slice(0, 8).join(', ')}` : 'no pool word of the code points into it'}; ` +
    `the highest of the ${P.ewram.loads} EWRAM pool words the code (up to 0x${hex8(P.ewram.codeEnd)}) loads is 0x${hex8(P.ewram.top)}.\n\n`;
  md += `Free ROM 0x${hex8(P.layout.free[0])}..0x${hex8(P.layout.free[1])} (layout of ${P.layout.from}): ${P.freeBad < 0 ? 'all 0xFF' : `NOT FREE at 0x${hex8(P.freeBad)}`}; ` +
    `${P.sizeBad ? `the image is ${P.sizeBad / 0x100000} MiB, not the 16 MiB the layout is for; ` : ''}` +
    `this ROM's 0xFF tail starts at 0x${hex8(P.layout.tail)}.\n\n`;
  const s = P.mstats;
  md += `Masking over the ${s.functions} function bodies searched: ${s.bl} BL pairs, ${s.pool} pointer pool words (loaded by ldr/adr), ` +
    `${s.adr} adr forms, ${s.jump} jump-table words.\n\n`;
  const problems = [...[...cats].flatMap(([c, e]) => e.bad.map((b) => `${c}: ${b}`)), ...ot.unresolved.map((x) => `one-time: ${x}`),
    ...pr.unresolved.map((x) => `defeat text: ${x}`), ...P.exp.errors.map((x) => `expected.lua: ${x}`),
    ...P.symsErrors.map((x) => `game_syms.h: ${x}`), ...P.namesErrors.map((x) => `names.lua: ${x}`)];
  for (const x of P.invariants) if (!x.ok) problems.push(`invariant ${x.name} fails`);
  if (P.ewram.inside.length) problems.push(`the reserved EWRAM block is referenced (${P.ewram.inside.length}x)`);
  if (P.veneerRefs.length) problems.push(`the veneer area is referenced (${P.veneerRefs.length}x)`);
  if (W && (!W.same || W.conflicts.size || W.opcodeDiff)) problems.push('map walk: structure, conflicts or opcodes differ');
  md += problems.length ? `## Unresolved or wrong (${problems.length})\n\n${problems.map((p) => `- ${p}`).join('\n')}\n\n` : 'Nothing unresolved.\n\n';
  const id = dataId(I);
  const record = `{ id = "${id}", gameCode = "${I.gameCode}", revision = ${I.revision}, crc32 = 0x${I.crc32.toString(16).padStart(8, '0')}, ` +
    `sha1 = "${I.sha1}", title = "${Pr.title} (${LANG[I.gameCode[3]] ?? I.gameCode})", ${Pr.record ? Pr.record(I) : ''}dir = "${id}" }`;
  md += `ROM record for lua/data/roms.lua:\n\n    ${record}\n`;
  return { md, problems, record };
}

// ---------------------------------------------------------------- CLI
const stripComments = (s) => s.split('\n').map((l) => l.replace(/--.*$/, '').trimEnd()).filter(Boolean).join('\n');

// the generated files compared with a data folder, comments ignored (game_syms.h: its directives): [differing files]
function compare(files, dir, header) {
  const diffs = [], directives = (t) => t.split('\n').filter((l) => l.startsWith('#')).join('\n');
  for (const [f, text] of Object.entries(files)) {
    const p = f === 'game_syms.h' ? header : join(dir, f);
    if (!existsSync(p)) { diffs.push(`${f} (missing there)`); continue; }
    const old = readFileSync(p, 'utf8');
    if (f === 'game_syms.h' ? directives(old) !== directives(text) : stripComments(old) !== stripComments(text)) diffs.push(f);
  }
  return diffs;
}

function main(argv) {
  const opt = (k) => { const i = argv.indexOf(k); return i >= 0 ? argv[i + 1] : undefined; };
  let Pr;
  try { Pr = refProfile(opt('--ref-game') ?? 'bpee'); } catch (e) { console.error(e.message); return 2; }
  const refPath = opt('--ref') ?? process.env.COOP_REF_ROM ?? process.env.COOP_ROM;
  if (!refPath || !existsSync(refPath)) { console.error(`the reference ROM is needed: pass --ref <${Pr.label} .gba> or set COOP_REF_ROM / COOP_ROM`); return 2; }
  const ref = readFileSync(refPath);
  if (identify(ref).sha1 !== Pr.sha1) { console.error(`the reference ROM is not ${Pr.label} (SHA-1)`); return 1; }

  if (argv.includes('--index')) {
    const idx = buildIndex(ref, opt('--index'), Pr);
    idx.about = `GENERATED by tools/port-syms.mjs --index from pret ${Pr.sym.replace(/_rev\d+/, '')} (reference only) and ${Pr.label}; do not edit by hand. ` +
      'Addresses and offsets only. fn: [size, callers [fn, offset of the BL], pointer witnesses [container, offset, delta]]; ' +
      `data: [size, witnesses]; items: every address token of ${Pr.lib ? 'lua/data/{symbols,sprites}.lua and lua/lib, and the names the bench asks for' : `${Pr.dir}/{${Pr.subst.map((x) => x.replace('.lua', '')).join(',')}}.lua (pinned.lua: its values)`}; ` +
      'names: those names, as the token they index.';
    const json = JSON.stringify(idx).replace(/\],"/g, '],\n"').replace(/\},"/g, '},\n"');
    writeFileSync(join(root, Pr.index), json + '\n');
    console.log(`index: ${Object.keys(idx.items).length} items, ${Object.keys(idx.fn).length} functions, ${Object.keys(idx.data).length} data`);
    for (const n of idx.notes) console.log(`  note: ${n}`);
    return 0;
  }

  const idx = JSON.parse(readFileSync(join(root, Pr.index), 'utf8'));
  const selfTest = argv.includes('--self-test');
  const candPath = selfTest ? refPath : argv.find((a, i) => !a.startsWith('--') && !argv[i - 1]?.startsWith('--'));
  if (!candPath) { console.error('usage: node tools/port-syms.mjs [--ref-game bpre] <candidate.gba> [--out <dir> | --compare <dir>] [--report <file>] | --self-test | --index <sym>'); return 2; }
  // a ROM hack: --patch <file> applies the hack's patch to the candidate in memory (never written)
  const cand = opt('--patch') ? gameImage(candPath, opt('--patch')) : readFileSync(candPath);
  const t0 = Date.now();
  const P = port(ref, cand, idx, Pr);
  const rep = report(P, idx, selfTest);
  let fail = rep.problems.length > 0 || P.freeBad >= 0 || P.sizeBad > 0;
  let md = rep.md;
  const secs = () => `${((Date.now() - t0) / 1000).toFixed(1)} s`;
  if (selfTest) {
    // --write-names: the BPEE names.lua is this tool's own output for the reference ROM (the other files come from gen-tables)
    if (Pr.lib && argv.includes('--write-names')) writeFileSync(join(root, 'lua/data/names.lua'), P.files['names.lua']);
    // Emerald's pinned.lua is per lua/ file and this tool's alone (nothing to compare it with); FireRed's is a reference file
    const files = Object.fromEntries(Object.entries(P.files).filter(([f]) => !(Pr.lib && f === 'pinned.lua')));
    const diffs = compare(files, join(root, Pr.dir), join(root, Pr.header));
    md += `\nSelf-test: the ${Object.keys(files).length} generated files compared with ${Pr.dir} and ${Pr.header} (comments ignored): ` +
      `${diffs.length ? 'DIFFER: ' + diffs.join(', ') : 'all equal'}. ${secs()}.\n`;
    if (diffs.length) fail = true;
  } else if (opt('--compare')) {
    // a candidate that already has a data folder (bpre1 from bpre): the port must reproduce it; nothing is written
    const dir = opt('--compare');
    const diffs = compare(P.files, dir, join(dir, 'game_syms.h'));
    const copied = diffs.filter((f) => Pr.copy.includes(f)), moved = diffs.filter((f) => !Pr.copy.includes(f));
    md += `\nCompare: the ${Object.keys(P.files).length} generated files with ${dir} (comments ignored): ${moved.length ? 'DIFFER: ' + moved.join(', ') : 'all equal'}` +
      `${copied.length ? `; copied from the reference and different there (game data that is not an address): ${copied.join(', ')}` : ''}. ${secs()}.\n`;
    if (moved.length) fail = true;
  } else {
    const out = opt('--out') ?? join(root, 'lua/data', dataId(P.ident));
    if (join(out) === join(root, Pr.dir)) { console.error(`refusing to write into the reference's own folder ${Pr.dir} (use --self-test)`); return 2; }
    mkdirSync(out, { recursive: true });
    for (const [f, text] of Object.entries(P.files)) writeFileSync(join(out, f), text);
    md += `\nWrote ${Object.keys(P.files).join(', ')} to ${out}. ${secs()}.\n`;
  }
  if (opt('--report')) writeFileSync(opt('--report'), md);
  console.log(md);
  return fail ? 1 : 0;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) process.exitCode = main(process.argv.slice(2));
