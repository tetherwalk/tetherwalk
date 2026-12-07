#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Locates the mod's functions, RAM variables and ROM data of a reference build (its image and its .sym) in a target image
// built from related source: another language of the same game, or another build of the same engine family (a ROM hack
// rebuilt on pokeemerald-expansion). Unlike tools/port-syms.mjs, which assumes the same code moved as a whole, it
// expects bodies that changed in places, so it ranks every answer: located with high confidence / ambiguous / not found.
// Method and its precision on known pairs:
//
//   node tools/sig-match.mjs --ref <rom> --sym <ref .sym> --target <rom> [--patch <ips|ups|bps>]
//        [--items <index json>] [--truth <lua/data/<id> folder | target .sym>] [--report <file>] [--json <file>]
//
// --items: the names to locate, default tools/port-syms-index.json (the mod's Emerald list, as port-syms counts it).
// --patch: the target is --target with this patch applied in memory (harness/lib/patch.mjs), never written.
// --truth: the known answer, to measure precision: a lua/data/<id> folder (symbols.lua addr and names.lua) or the target's .sym.
// Both images are read, never written; nothing of either is written anywhere but addresses in the report.
//
// The tiers, strongest first (each answer keeps the tier that found it):
//   body       the reference body with what moves masked (BL offsets, pointer pool words, jump-table words) found once in the
//              target, and either long (>= LONG bytes) or placed in order between its neighbours' answers
//   neighbour  several hits, one of them at the shift of the nearest body answer
//   call       a BL at the same offset of an already located caller (or a pool word of one) points there; high with two
//              agreeing witnesses, or one witness and a body similar at that address
//   between    between two located neighbours: at the predicted address, or the body's first bytes found once in the gap
//   prefix     the body's first bytes found once in the whole target (high only when the rest is similar too)
//   pool       data: the pool words of located functions at the same slots give its new address (a vote over witnesses)
//   content    data: its first bytes (pointer windows masked) found once in the target
import { readFileSync, writeFileSync, readdirSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findAll, blTarget, isBL1, isBL2, ldrPcTarget } from './port-syms.mjs';
import { gameImage } from '../harness/lib/patch.mjs';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
export const ROM = 0x08000000;
const ROM_END = ROM + 0x02000000;     // a 32 MiB cartridge: expansion builds put code and data past 16 MiB
export const LONG = 64;               // a unique masked body this long is trusted without its neighbours
const MAX_FN = 0x8000;                // larger ROM symbols are data, not functions
const PREFIX = [32, 24, 16];          // first-bytes windows tried by the gap and prefix tiers
const SIMILAR = 0.75;                 // halfwords equal at the same offsets for a weak tier to count as high
const NEAR = 0x40000;                 // two answers further apart than this are not neighbours
const ROUNDS = 6;

export const isPtr = (v) => (v >= 0x02000000 && v < 0x02040000) || (v >= 0x03000000 && v < 0x03008000) || (v >= ROM && v < ROM_END);
export const inRom = (v) => v >= ROM && v < ROM_END;
const hex8 = (n) => (n >>> 0).toString(16).toUpperCase().padStart(8, '0');

// ---------------------------------------------------------------- inputs
// A pret/expansion .sym ("addr bind size name", from objdump -t): every entry, the ones of each name, and sizes for the
// entries that have none (asm labels: scripts, tables) taken as the distance to the next symbol.
export function parseSym(text) {
  const list = [];
  for (const line of text.split('\n')) {
    // "addr bind size name", or objdump's own line where the sym script left it ("addr g F section size .hidden name")
    const m = /^([0-9a-fA-F]{8}) (\w) ([0-9a-fA-F]{8}) (\S+)/.exec(line) ??
      /^([0-9a-fA-F]{8}) (\w)\s.*?\s([0-9a-fA-F]{8})\s+(?:\.hidden\s+)?(\S+)\s*$/.exec(line);
    if (m) list.push({ addr: parseInt(m[1], 16), size: parseInt(m[3], 16), name: m[4], local: m[2] === 'l' });
  }
  list.sort((a, b) => a.addr - b.addr || b.size - a.size);
  for (let i = 0; i < list.length; i++) {
    const e = list[i];
    e.span = e.size;
    if (!e.size) { let j = i + 1; while (j < list.length && list[j].addr === e.addr) j++; e.span = j < list.length ? list[j].addr - e.addr : 0; }
  }
  const byName = new Map();
  for (const e of list) { if (!byName.has(e.name)) byName.set(e.name, []); byName.get(e.name).push(e); }
  return { list, byName };
}

// pokeemerald names the expansion renamed, for a reference built from it: tried only when the pret name is absent, and
// reported as renamed (the successor may have another layout: gItemsInfo and gMovesInfo are new structs, IsMoveHM the same
// function; checked in the expansion's 1.9.2 source)
export const RENAMES = {
  gItems: 'gItemsInfo', gBattleMoves: 'gMovesInfo', IsMoveHm: 'IsMoveHM', IsHMMove2: 'IsMoveHM', GetItemHoldEffect: 'ItemId_GetHoldEffect',
  GetItemImportance: 'ItemId_GetImportance', gTrainerFrontPicTable: 'gTrainerSprites',
  gObjectEventPic_BrendanNormal: 'gObjectEventPic_BrendanNormalRunning', gObjectEventPic_MayNormal: 'gObjectEventPic_MayNormalRunning',
};

// The mod's items from a port-syms index: { name, base, offset, kind (fn | data | site | sheet), category, key }
export function modItems(index) {
  const out = [];
  for (const [key, it] of Object.entries(index.items)) {
    if (!it.n || !['fn', 'data', 'site', 'sheet'].includes(it.k)) continue;
    const m = /^(.*?)(?:\+0x([0-9a-f]+))?$/i.exec(it.n);
    const v = parseInt(key, 16);
    out.push({ name: it.n, base: m[1], offset: m[2] ? parseInt(m[2], 16) : 0, kind: it.k, key: v, container: it.c ? parseInt(it.c, 16) : v,
      category: category(v, it.k) });
  }
  return out;
}
export function category(v, k) {
  if (k === 'fn') return 'functions';
  if (k === 'sheet') return 'sprite sheets';
  if (k === 'site') return inRom(v) ? 'sites (offset in a ROM symbol)' : 'RAM fields (offset in a variable)';
  return inRom(v) ? 'ROM data' : 'RAM variables';
}

// The known answer. A .sym of the target: by name (names defined once). A lua/data/<id> folder: by reference address, pairing
// the address tokens of each of its files with the same file of the reference folder (lua/data, the files port-syms
// rewrites token by token), plus pinned.lua's [reference] = target pairs; a key paired with two values is dropped.
export function readTruth(path, refDir = join(root, 'lua/data')) {
  const byName = new Map(), byKey = new Map();
  if (path.endsWith('.sym')) {
    for (const [n, es] of parseSym(readFileSync(path, 'utf8')).byName) if (es.length === 1) byName.set(n, es[0].addr);
    return { byName, byKey };
  }
  const toks = (f) => [...readFileSync(f, 'utf8').replace(/--.*$/gm, '').matchAll(/0x([0-9A-Fa-f]{8})\b/g)].map((m) => parseInt(m[1], 16));
  const bad = new Set();
  const put = (k, v) => { if (byKey.has(k) && byKey.get(k) !== v) bad.add(k); else byKey.set(k, v); };
  for (const f of readdirSync(path).filter((x) => x.endsWith('.lua'))) {
    if (f === 'pinned.lua') {
      for (const m of readFileSync(join(path, f), 'utf8').matchAll(/\[0x([0-9A-Fa-f]{8})\] = 0x([0-9A-Fa-f]{8})/g)) put(parseInt(m[1], 16), parseInt(m[2], 16));
      continue;
    }
    if (!existsSync(join(refDir, f))) continue;
    const a = toks(join(refDir, f)), b = toks(join(path, f));
    if (a.length === b.length) a.forEach((k, i) => put(k, b[i]));
  }
  for (const k of bad) byKey.delete(k);
  return { byName, byKey };
}

// ---------------------------------------------------------------- signatures
// The body at file offset off with what moves between builds masked: BL offsets, pool words an ldr of the body loads that hold
// a pointer, aligned words pointing inside the body (jump tables). Non-pointer pool constants stay: a struct offset that
// changed is a real difference. pools / bls: where the ldr-pc loads and the BL pairs are.
export function signature(buf, off, size) {
  const n = Math.max(0, Math.min(size, buf.length - off)) & ~1;
  const pat = Uint8Array.from(buf.subarray(off, off + n)), mask = new Uint8Array(n).fill(0xFF);
  const pools = [], bls = [];
  for (let i = 0; i + 2 <= n; i += 2) {
    const h = buf.readUInt16LE(off + i);
    if (isBL1(h) && i + 4 <= n && isBL2(buf.readUInt16LE(off + i + 2))) {
      mask[i] = 0; mask[i + 1] = 0xF8; mask[i + 2] = 0; mask[i + 3] = 0xF8;
      bls.push(i); i += 2; continue;
    }
    const t = ldrPcTarget(off + i, h);
    if (t !== null && t - off + 4 <= n) pools.push({ at: i, slot: t - off });
  }
  for (const p of pools) if (isPtr(buf.readUInt32LE(off + p.slot))) mask.fill(0, p.slot, p.slot + 4);
  for (let r = (4 - (off & 3)) & 3; r + 4 <= n; r += 4) {
    const v = (buf.readUInt32LE(off + r) & ~1) - ROM;
    if (mask[r] === 0xFF && mask[r + 3] === 0xFF && v >= off && v < off + n) mask.fill(0, r, r + 4);
  }
  return { pat, mask, pools, bls, n };
}

// Fraction of the signature's halfwords equal (under the mask) at the same offsets of the target at file offset t
export function similarity(sig, T, t) {
  if (t < 0 || t + 2 > T.length || !sig.n) return 0;
  let same = 0, all = 0;
  for (let k = 0; k + 2 <= sig.n && t + k + 2 <= T.length; k += 2) {
    all++;
    if (((T[t + k] ^ sig.pat[k]) & sig.mask[k]) === 0 && ((T[t + k + 1] ^ sig.pat[k + 1]) & sig.mask[k + 1]) === 0) same++;
  }
  return all ? same / (sig.n / 2) : 0;
}

// Pairs the reference body (file offset r) with the target at t: BL targets and pool words at the same offsets, where the
// target has the same instruction (a BL, or the same ldr-pc halfword). Gives callee votes, data votes and changed constants.
export function pairBodies(sig, R, r, T, t) {
  const calls = [], words = [], consts = [];
  for (const i of sig.bls) {
    if (t + i + 4 > T.length) continue;
    const a1 = T.readUInt16LE(t + i), a2 = T.readUInt16LE(t + i + 2);
    if (!isBL1(a1) || !isBL2(a2)) continue;
    calls.push([blTarget(R.readUInt16LE(r + i), R.readUInt16LE(r + i + 2), ROM + r + i), blTarget(a1, a2, ROM + t + i)]);
  }
  for (const p of sig.pools) {
    if (t + p.slot + 4 > T.length || T.readUInt16LE(t + p.at) !== R.readUInt16LE(r + p.at)) continue;
    const vr = R.readUInt32LE(r + p.slot), vt = T.readUInt32LE(t + p.slot);
    if (isPtr(vr) && isPtr(vt)) words.push([vr, vt]);
    else if (!isPtr(vr) && !isPtr(vt) && vr !== vt) consts.push([p.slot, vr, vt]);
  }
  return { calls, words, consts };
}

// ---------------------------------------------------------------- matching
// R, T: images; sym: parseSym of the reference. Returns the function map (reference address -> answer) after every tier.
export function matchFunctions(R, T, sym, { want = [], log = () => {} } = {}) {
  const fns = new Map();       // ref addr -> { size, sig }
  const addFn = (addr, size) => {
    const off = (addr & ~1) - ROM;
    if (off < 0 || off + 4 > R.length || fns.has(addr & ~1)) return;
    fns.set(addr & ~1, { size, off });
  };
  for (const e of sym.list) if (inRom(e.addr) && !(e.addr & 1) && e.size >= 8 && e.size <= MAX_FN) addFn(e.addr, e.size);
  for (const w of want) if (!fns.has(w.addr & ~1) && w.size >= 4) addFn(w.addr, w.size);
  const sigOf = (a) => { const f = fns.get(a); if (!f.sig) f.sig = signature(R, f.off, f.size); return f.sig; };

  // tier "body": every function, the survey's numbers come with it
  const res = new Map(), multi = new Map(), survey = { functions: 0, once: 0, several: 0, nowhere: 0 };
  for (const [a, f] of fns) {
    const s = sigOf(a);
    if (s.n < 4) continue;
    const hits = findAll(T, s.pat, s.mask, 4, f.off & 1);
    survey.functions++;
    if (hits.length === 1) { survey.once++; res.set(a, { to: ROM + hits[0], how: 'body', high: true, sim: 1 }); }
    else if (hits.length > 1) { survey.several++; multi.set(a, hits); }
    else survey.nowhere++;
    if (!s.bls.length && !s.pools.length && s.n > 512) f.sig = null; // keep memory down: big bodies are re-cut on demand
  }
  // a unique hit that is short must sit in order between its neighbours' answers (a tiny body matches by chance elsewhere)
  const order = () => [...res].filter(([, x]) => x.how === 'body').sort((x, y) => x[0] - y[0]);
  {
    const o = order();
    for (let i = 0; i < o.length; i++) {
      const [a, x] = o[i];
      if (fns.get(a).size >= LONG) continue;
      const okWith = (j) => j >= 0 && j < o.length && Math.abs(o[j][0] - a) < NEAR &&
        Math.sign(o[j][1].to - x.to) === Math.sign(o[j][0] - a) && Math.abs((o[j][1].to - o[j][0]) - (x.to - a)) < NEAR;
      if (!okWith(i - 1) && !okWith(i + 1)) { x.high = false; x.how = 'body (isolated)'; }
    }
  }
  const anchors = () => [...res].filter(([, x]) => x.high && (x.how === 'body' || x.how === 'neighbour')).sort((x, y) => x[0] - y[0]);
  const around = (A, a) => {   // nearest anchors below and above a
    let lo = 0, hi = A.length;
    while (lo < hi) { const m = (lo + hi) >> 1; if (A[m][0] < a) lo = m + 1; else hi = m; }
    const below = lo > 0 && a - A[lo - 1][0] < NEAR ? A[lo - 1] : null;
    let k = lo; while (k < A.length && A[k][0] === a) k++;
    const above = k < A.length && A[k][0] - a < NEAR ? A[k] : null;
    return [below, above];
  };

  for (let round = 0; round < ROUNDS; round++) {
    let added = 0;
    const A = anchors();
    // tier "neighbour": several hits, one at a neighbour's shift
    for (const [a, hits] of multi) {
      if (res.get(a)?.high) continue;
      const [b, c] = around(A, a);
      const shifts = [b, c].filter(Boolean).map(([ra, x]) => x.to - ra);
      const pick = hits.filter((h) => shifts.includes(ROM + h - a));
      if (pick.length === 1) { res.set(a, { to: ROM + pick[0], how: 'neighbour', high: true, sim: 1 }); added++; }
    }
    // tier "call": votes from the BLs and pool words of every located function
    const votes = new Map();
    const vote = (ra, ta, from, sim) => {
      if (!fns.has(ra & ~1)) return;
      const k = ra & ~1;
      if (!votes.has(k)) votes.set(k, new Map());
      const m = votes.get(k), t = ta & ~1;
      if (!m.has(t)) m.set(t, new Set());
      m.get(t).add(from);
    };
    for (const [a, x] of res) {
      if (!x.high) continue;
      const s = sigOf(a), pr = pairBodies(s, R, a - ROM, T, x.to - ROM);
      for (const [rc, tc] of pr.calls) vote(rc, tc, a);
      for (const [rv, tv] of pr.words) if (inRom(rv) && (rv & 1)) vote(rv, tv, a); // a pointer to a Thumb function (callbacks)
    }
    for (const [a, m] of votes) {
      if (res.get(a)?.high) continue;
      const ranked = [...m].sort((x, y) => y[1].size - x[1].size);
      const [t, by] = ranked[0], rival = ranked[1]?.[1].size ?? 0;
      const sim = similarity(sigOf(a), T, t - ROM);
      const high = by.size > rival && (by.size >= 2 || sim >= SIMILAR);
      const prev = res.get(a);
      if (!prev || (high && !prev.high)) { res.set(a, { to: t, how: 'call', high, sim, witnesses: by.size }); added++; }
    }
    // tier "between": two located neighbours with the same shift predict the address; otherwise search the gap
    for (const w of want) {
      const a = w.addr & ~1;
      if (!fns.has(a) || res.get(a)?.high) continue;
      const [b, c] = around(A, a);
      if (!b || !c) continue;
      const s = sigOf(a), sb = b[1].to - b[0], sc = c[1].to - c[0];
      let got = null;
      if (sb === sc) {
        const t = a + sb - ROM, sim = similarity(s, T, t);
        if (sim >= 0.5) got = { to: ROM + t, how: 'between', high: sim >= SIMILAR, sim };
      }
      if (!got && c[1].to > b[1].to) {
        const lo = b[1].to - ROM, hi = c[1].to - ROM;
        for (const n of PREFIX) {
          if (s.n < n) continue;
          const win = T.subarray(lo, hi), hits = findAll(win, s.pat.subarray(0, n), s.mask.subarray(0, n), 2, ((a - ROM) ^ lo) & 1);
          if (hits.length === 1) { const t = lo + hits[0], sim = similarity(s, T, t); got = { to: ROM + t, how: 'between', high: sim >= SIMILAR, sim }; break; }
          if (hits.length > 1) break;
        }
      }
      const prev = res.get(a);
      if (got && (!prev || (got.high && !prev.high))) { res.set(a, got); added++; }
    }
    log(`round ${round + 1}: ${added} new or upgraded answers`);
    if (!added) break;
  }
  // tier "prefix": what is left of the wanted functions, by its first bytes anywhere
  for (const w of want) {
    const a = w.addr & ~1;
    if (!fns.has(a) || res.has(a)) continue;
    const s = sigOf(a);
    for (const n of PREFIX) {
      if (s.n < n) continue;
      const hits = findAll(T, s.pat.subarray(0, n), s.mask.subarray(0, n), 2, (a - ROM) & 1);
      if (hits.length === 1) { const sim = similarity(s, T, hits[0]); res.set(a, { to: ROM + hits[0], how: 'prefix', high: sim >= 0.9, sim }); break; }
      if (hits.length > 1) break;
    }
  }
  for (const [a, hits] of multi) if (!res.has(a)) res.set(a, { to: null, how: `several (${hits.length}${hits.length >= 4 ? '+' : ''})`, high: false, hits: hits.map((h) => ROM + h) });
  // two reference functions on one target address: neither is high unless one is a body answer and the other is not
  const byTo = new Map();
  for (const [a, x] of res) if (x.to && x.high) { if (!byTo.has(x.to)) byTo.set(x.to, []); byTo.get(x.to).push(a); }
  // (the one body answer keeps it; else the one with at least twice the witnesses of every other, and two or more)
  for (const as of byTo.values()) {
    if (as.length < 2) continue;
    const strong = as.filter((a) => res.get(a).how === 'body'), w = (a) => res.get(a).witnesses ?? 0;
    const byW = [...as].sort((x, y) => w(y) - w(x));
    const keep = strong.length === 1 ? strong[0] : !strong.length && w(byW[0]) >= 2 && w(byW[0]) >= 2 * w(byW[1]) ? byW[0] : null;
    for (const a of as) if (a !== keep) { res.get(a).high = false; res.get(a).how += ' (shared target)'; }
  }
  return { res, survey, fns, sigOf };
}

// Pool votes for data: every pointer word a located function loads, paired with the target's word at the same slot.
// For a symbol [addr, addr+span), the answer is the delta most witnesses (distinct functions) agree on.
export function dataVotes(R, T, M) {
  const pairs = [];
  for (const [a, x] of M.res) {
    if (!x.high) continue;
    const pr = pairBodies(M.sigOf(a), R, a - ROM, T, x.to - ROM);
    for (const [vr, vt] of pr.words) pairs.push([vr, vt, a]);
  }
  pairs.sort((x, y) => x[0] - y[0]);
  return pairs;
}
export function locateData(pairs, addr, span) {
  let lo = 0, hi = pairs.length;
  while (lo < hi) { const m = (lo + hi) >> 1; if (pairs[m][0] < addr) lo = m + 1; else hi = m; }
  const deltas = new Map();
  for (let i = lo; i < pairs.length && pairs[i][0] < addr + Math.max(span, 1); i++) {
    const d = pairs[i][1] - pairs[i][0];
    if (!deltas.has(d)) deltas.set(d, new Set());
    deltas.get(d).add(pairs[i][2]);
  }
  if (!deltas.size) return null;
  const ranked = [...deltas].sort((x, y) => y[1].size - x[1].size);
  const [d, by] = ranked[0], total = ranked.reduce((s, r) => s + r[1].size, 0);
  return { to: addr + d, how: 'pool', high: by.size >= 2 && by.size >= 0.8 * total, witnesses: by.size, against: total - by.size };
}

// Exact content: the first bytes of a data symbol (every 4-byte window that reads as a pointer masked) found once
export function locateContent(R, T, addr, span, n = 64) {
  const off = addr - ROM, len = Math.min(span || n, n, R.length - off);
  if (len < 8) return null;
  const pat = Uint8Array.from(R.subarray(off, off + len)), mask = new Uint8Array(len).fill(0xFF);
  for (let r = 0; r + 4 <= len; r++) if (isPtr(R.readUInt32LE(off + r))) mask.fill(0, r, r + 4);
  let kept = 0; for (const b of mask) if (b) kept++;
  if (kept < 8) return null;
  const hits = [...findAll(T, pat, mask, 2, 0), ...findAll(T, pat, mask, 2, 1)].sort((x, y) => x - y);
  if (!hits.length) return null;
  return hits.length === 1 && (hits[0] & 1) === (off & 1)
    ? { to: ROM + hits[0], how: 'content', high: true }
    : { to: null, how: `content (several)`, high: false };
}

// Data bytes equal at the same offsets (pointer windows masked on both sides), over the first n bytes: a single pool witness
// whose address holds the same content is confirmed
export function contentSimilarity(R, T, r, t, span, n = 64) {
  const len = Math.min(span || n, n, R.length - r, T.length - t);
  if (len < 8 || t < 0) return 0;
  let same = 0, all = 0;
  for (let k = 0; k < len; k++) {
    let ptr = false;
    for (let j = Math.max(0, k - 3); j <= k && !ptr; j++) if (j + 4 <= len && (isPtr(R.readUInt32LE(r + j)) || isPtr(T.readUInt32LE(t + j)))) ptr = true;
    if (ptr) continue;
    all++;
    if (R[r + k] === T[t + k]) same++;
  }
  return all >= 8 ? same / all : 0;
}
// Graphics: the first 64-byte window of the block that occurs once in the reference, searched exactly in the target
export function locateSheet(R, T, addr, span, n = 64) {
  const off = addr - ROM, full = new Uint8Array(n).fill(0xFF);
  for (let k = 0; k + n <= Math.max(span, n) && off + k + n <= R.length; k += 16) {
    const w = R.subarray(off + k, off + k + n);
    if (findAll(R, w, full, 2, (off + k) & 1).length + findAll(R, w, full, 2, ((off + k) & 1) ^ 1).length !== 1) continue;
    const hits = findAll(T, w, full, 2, (off + k) & 1);
    if (hits.length === 1) return { to: ROM + hits[0] - k, how: k ? `unique window at +${k}` : 'content', high: true };
    return hits.length ? { to: null, how: 'content (several)', high: false } : null;
  }
  return null;
}

// ---------------------------------------------------------------- the whole run
export function run(R, T, sym, items, { log = () => {} } = {}) {
  const ref = new Map();     // item -> reference entry
  const missing = [], renamed = new Set();
  const pick = (it) => {
    let es = sym.byName.get(it.base);
    if (!es && RENAMES[it.base] && sym.byName.has(RENAMES[it.base])) { es = sym.byName.get(RENAMES[it.base]); renamed.add(it); }
    if (!es) return null;
    if (es.length === 1) return es[0];
    const at = es.find((e) => (e.addr & ~1) === (it.container & ~1));
    return at ?? (es.filter((e) => !e.local).length === 1 ? es.find((e) => !e.local) : 'several');
  };
  for (const it of items) {
    const e = pick(it);
    if (!e) missing.push(it);
    else ref.set(it, e === 'several' ? null : e);
  }
  const want = [...ref].filter(([it, e]) => e && (it.kind === 'fn' || (it.kind === 'site' && inRom(e.addr)))).map(([, e]) => ({ addr: e.addr, size: e.span }));
  const M = matchFunctions(R, T, sym, { want, log });
  const D = locateAllData(R, T, M, [...ref].filter(([it, e]) => e && it.kind === 'data').map(([, e]) => e));
  const pairs = D.pairs;
  const out = [];
  for (const it of items) {
    if (!ref.has(it)) { out.push({ it, ref: null, r: { to: null, how: 'not in the reference build', high: false, absent: true } }); continue; }
    const e = ref.get(it);
    if (!e) { out.push({ it, ref: null, r: { to: null, how: 'name not unique in the reference', high: false } }); continue; }
    let r;
    if (it.kind === 'fn') r = M.res.get(e.addr & ~1) ?? { to: null, how: 'not found', high: false };
    else if (it.kind === 'site' && inRom(e.addr)) {
      const f = M.res.get(e.addr & ~1);
      if (!f?.to) r = { to: null, how: 'container not found', high: false };
      else {
        const same = R.readUInt32LE(e.addr - ROM + it.offset) === T.readUInt32LE(f.to - ROM + it.offset);
        r = { to: f.to + it.offset, how: `${f.how} + offset`, high: f.high && (f.how === 'body' || same), sameBytes: same };
      }
    } else if (it.kind === 'site') {
      const v = locateData(pairs, e.addr, e.span);
      r = v ? { ...v, to: v.to + it.offset, how: 'pool + offset (layout to check)' } : { to: null, how: 'not found', high: false };
    } else if (it.kind === 'sheet') {
      r = locateSheet(R, T, e.addr, e.span) ?? { to: null, how: 'not found', high: false };
    } else r = D.res.get(e.addr) ?? { to: null, how: 'not found', high: false };
    if (renamed.has(it)) r = { ...r, how: `${r.how} (renamed ${RENAMES[it.base]})` };
    out.push({ it, ref: e, r });
  }
  return { out, survey: M.survey, M, missing };
}

// Every data symbol: pool votes of the located functions; a single witness confirmed by the same content at that address;
// then the pointer words of each located ROM block, paired at the same offsets, vote for the blocks they point at (a
// table of pointers locates what it lists); last, a content search for what has no witness. Repeated until nothing changes.
export function locateAllData(R, T, M, entries) {
  const pairs = dataVotes(R, T, M), res = new Map(), paired = new Set();
  const sorted = () => pairs.sort((x, y) => x[0] - y[0]);
  for (let round = 0; round < ROUNDS; round++) {
    let added = 0;
    for (const e of entries) {
      if (res.get(e.addr)?.high) continue;
      let r = locateData(pairs, e.addr, e.span);
      if (r && !r.high && inRom(e.addr) && contentSimilarity(R, T, e.addr - ROM, r.to - ROM, e.span) >= 0.9) r = { ...r, high: true, how: 'pool + same content' };
      if (!r && inRom(e.addr)) r = locateContent(R, T, e.addr, e.span);
      const prev = res.get(e.addr);
      if (r && (!prev || (r.high && !prev.high))) { res.set(e.addr, r); added++; }
    }
    for (const [a, r] of res) {
      if (!r.high || !inRom(a) || paired.has(a)) continue;
      paired.add(a);
      const e = entries.find((x) => x.addr === a), span = Math.min(e?.span ?? 0, 0x4000);
      for (let k = (4 - (a & 3)) & 3; k + 4 <= span; k += 4) {
        const vr = R.readUInt32LE(a - ROM + k), vt = T.readUInt32LE(r.to - ROM + k);
        if (isPtr(vr) && isPtr(vt)) pairs.push([vr, vt, a]);
      }
    }
    sorted();
    if (!added) break;
  }
  return { res, pairs };
}

export function verdict(r) { return r.absent ? 'absent' : r.to && r.high ? 'high' : r.to || /several/.test(r.how) ? 'ambiguous' : 'not found'; }

// Per category: items, high, ambiguous, not found, absent from the reference; with a truth, how many of each were right
export function summarize(out, truth) {
  const cats = new Map();
  for (const o of out) {
    const c = o.it.category;
    if (!cats.has(c)) cats.set(c, { items: 0, high: 0, ambiguous: 0, 'not found': 0, absent: 0, checked: { high: [0, 0], ambiguous: [0, 0] }, wrong: [] });
    const e = cats.get(c), v = verdict(o.r);
    e.items++; e[v]++;
    if (!truth || !o.r.to || (v !== 'high' && v !== 'ambiguous')) continue;
    const want = truth.byKey.get(o.it.key) ?? truth.byName.get(o.it.name) ?? (o.it.offset ? undefined : truth.byName.get(o.it.base));
    if (want === undefined) continue;
    const ok = want === o.r.to || (o.it.kind === 'fn' && (want & ~1) === (o.r.to & ~1));
    e.checked[v][ok ? 0 : 1]++;
    if (!ok) e.wrong.push(`${o.it.name}: ${v} via ${o.r.how} at 0x${hex8(o.r.to)}, truth 0x${hex8(want)}`);
  }
  return cats;
}

export function report(res, truth, label) {
  const cats = summarize(res.out, truth), s = res.survey;
  let md = `# sig-match: ${label}\n\n`;
  md += `Body survey: ${s.functions} reference functions (sym entries of 8..${MAX_FN} bytes), found once ${s.once}, several times ${s.several}, nowhere ${s.nowhere}.\n\n`;
  md += `| Category | Items | High confidence | Ambiguous | Not found | Not in the reference build |${truth ? ' High right / wrong | Ambiguous right / wrong |' : ''}\n`;
  md += `|---|---:|---:|---:|---:|---:|${truth ? '---:|---:|' : ''}\n`;
  for (const [c, e] of [...cats].sort()) {
    md += `| ${c} | ${e.items} | ${e.high} | ${e.ambiguous} | ${e['not found']} | ${e.absent} |` +
      `${truth ? ` ${e.checked.high.join(' / ')} | ${e.checked.ambiguous.join(' / ')} |` : ''}\n`;
  }
  const how = new Map();
  for (const o of res.out) { const k = `${verdict(o.r)}: ${o.r.how}`; how.set(k, (how.get(k) ?? 0) + 1); }
  md += `\nBy tier: ${[...how].sort((x, y) => y[1] - x[1]).map(([k, n]) => `${k} ${n}`).join('; ')}.\n\n`;
  const wrong = [...cats.values()].flatMap((e) => e.wrong);
  if (truth) md += wrong.length ? `## Wrong answers (${wrong.length})\n\n${wrong.map((w) => `- ${w}`).join('\n')}\n\n` : 'No wrong answer against the truth.\n\n';
  md += `## Every item\n\n| Item | Category | Reference | Answer | Verdict | How |\n|---|---|---|---|---|---|\n`;
  for (const o of res.out) {
    md += `| ${o.it.name} | ${o.it.category} | ${o.ref ? '0x' + hex8(o.ref.addr + o.it.offset) : '-'} | ${o.r.to ? '0x' + hex8(o.r.to) : '-'} | ${verdict(o.r)} | ${o.r.how}` +
      `${o.r.sim !== undefined && o.r.sim < 1 ? ` (similar ${(o.r.sim * 100).toFixed(0)} %)` : ''}${o.r.witnesses ? ` (${o.r.witnesses} witnesses${o.r.against ? `, ${o.r.against} against` : ''})` : ''} |\n`;
  }
  return md;
}

// ---------------------------------------------------------------- CLI
function main(argv) {
  const opt = (k) => { const i = argv.indexOf(k); return i >= 0 ? argv[i + 1] : undefined; };
  const refP = opt('--ref'), symP = opt('--sym'), tgtP = opt('--target');
  if (!refP || !symP || !tgtP) {
    console.error('usage: node tools/sig-match.mjs --ref <rom> --sym <ref .sym> --target <rom> [--patch <file>] [--items <index json>] [--truth <dir|.sym>] [--report <file>] [--json <file>]');
    return 2;
  }
  const t0 = Date.now();
  const R = gameImage(refP, ''), T = gameImage(tgtP, opt('--patch') ?? '');
  const sym = parseSym(readFileSync(symP, 'utf8'));
  const items = modItems(JSON.parse(readFileSync(opt('--items') ?? join(root, 'tools/port-syms-index.json'), 'utf8')));
  const res = run(R, T, sym, items, { log: (m) => console.error(m) });
  const truth = opt('--truth') ? readTruth(opt('--truth')) : null;
  const tail = (p) => p.split('/').slice(-2).join('/');   // the folder names the build when every image is pokeemerald.gba
  const md = report(res, truth, `${tail(refP)} -> ${tail(tgtP)}${opt('--patch') ? ' + ' + opt('--patch').split('/').pop() : ''}`) +
    `\nRun time ${((Date.now() - t0) / 1000).toFixed(1)} s.\n`;
  if (opt('--report')) writeFileSync(opt('--report'), md);
  if (opt('--json')) {
    writeFileSync(opt('--json'), JSON.stringify(Object.fromEntries(res.out.map((o) => [o.it.name, {
      category: o.it.category, ref: o.ref ? o.ref.addr + o.it.offset : null, to: o.r.to, verdict: verdict(o.r), how: o.r.how, sim: o.r.sim,
    }])), null, 1));
  }
  console.log(md.split('## Every item')[0]);
  return 0;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) process.exitCode = main(process.argv.slice(2));
