// SPDX-License-Identifier: GPL-3.0-or-later

// Tests of tools/sig-match.mjs on synthetic images: the .sym reader, the masked signature, each matching tier (body, call,
// between), the data votes and content searches, the truth reader and the report's right/wrong counts. No ROM needed.
// Run: node --test tools/
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, writeFileSync, mkdirSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { blEncode } from './port-syms.mjs';
import {
  ROM, parseSym, signature, similarity, matchFunctions, locateData, locateSheet, readTruth, modItems, run, summarize, verdict, report,
} from './sig-match.mjs';

// deterministic filler halfwords in 0x1000..0x37FF: never a BL, an ldr-pc or a push/pop, and no word of two of them is a pointer
function filler(seed) {
  let s = seed >>> 0;
  return () => { s = (Math.imul(s, 1103515245) + 12345) >>> 0; return 0x1000 + ((s >>> 8) % 0x2800); };
}

// A Thumb function at file offset off (4-aligned): push, n filler halfwords, an ldr r0..r7 for each pool word, a BL to each
// callee, more filler, pop, then the pool. Returns its size in bytes.
function writeFn(buf, off, { seed, n = 24, pool = [], calls = [] }) {
  const f = filler(seed), code = [0xB5F0];
  for (let i = 0; i < n; i++) code.push(f());
  const ldrAt = pool.map((_, j) => { code.push(0); return code.length - 1; });
  const blAt = calls.map(() => { code.push(0, 0); return code.length - 2; });
  for (let i = 0; i < n; i++) code.push(f());
  code.push(0xBDF0);
  if (code.length & 1) code.push(0x46C0);
  const poolOff = off + 2 * code.length;
  ldrAt.forEach((p, j) => {
    const pc = ROM + off + 2 * p, slot = ROM + poolOff + 4 * j, imm = (slot - ((pc + 4) & ~3)) / 4;
    code[p] = 0x4800 | (j << 8) | imm;
  });
  blAt.forEach((p, j) => { const [h1, h2] = blEncode(ROM + off + 2 * p, calls[j]); code[p] = h1; code[p + 1] = h2; });
  code.forEach((h, i) => buf.writeUInt16LE(h, off + 2 * i));
  pool.forEach((w, j) => buf.writeUInt32LE(w >>> 0, poolOff + 4 * j));
  return 2 * code.length + 4 * pool.length;
}
const writeTiny = (buf, off) => [0x2001, 0x4770, 0x2002, 0x4770].forEach((h, i) => buf.writeUInt16LE(h, off + 2 * i));
const writeBlock = (buf, off, seed, n = 64) => { const f = filler(seed); for (let i = 0; i < n; i += 2) buf.writeUInt16LE(f(), off + i); };

// The pair used below. Reference: FnA 0x100, FnD 0x200, FnB 0x300, Tiny 0x800, tables at 0x4000 / 0x4800, a sheet at 0x6000.
// Target: A, D, B moved by +0x40 (D with one halfword edited), Tiny at 0xA00 with a decoy copy at 0xC00, the RAM variables
// moved by +0x800, the tables by +0x1000, the sheet by +0x1000.
const RAM_FOO = 0x02001000, RAM_BAR = 0x02003000, TAB = ROM + 0x4000, INFO = ROM + 0x4800, SHEET = ROM + 0x6000;
function pair() {
  const R = Buffer.alloc(0x10000, 0xFF), T = Buffer.alloc(0x10000, 0xFF);
  const sizes = {};
  for (const [img, d, tiny, ram, tab] of [[R, 0, 0x800, 0, 0], [T, 0x40, 0xA00, 0x800, 0x1000]]) {
    sizes.A = writeFn(img, 0x100 + d, { seed: 1, pool: [RAM_FOO + ram, RAM_BAR + ram, TAB + tab], calls: [ROM + tiny] });
    sizes.D = writeFn(img, 0x200 + d, { seed: 2 });
    sizes.B = writeFn(img, 0x300 + d, { seed: 3, pool: [RAM_FOO + ram], calls: [ROM + tiny] });
    writeTiny(img, tiny);
    writeBlock(img, TAB - ROM + tab, 10);
    writeBlock(img, INFO - ROM + tab, 11);
    writeBlock(img, SHEET - ROM + tab, 12, 128);
  }
  writeTiny(T, 0xC00);
  T.writeUInt16LE(0x3000 ^ T.readUInt16LE(0x240 + 12), 0x240 + 12); // the edit inside D
  const h = (v) => v.toString(16).padStart(8, '0');
  const sym = [
    `${h(ROM + 0x100)} g ${h(sizes.A)} FnA`, `${h(ROM + 0x200)} g ${h(sizes.D)} FnD`, `${h(ROM + 0x300)} g ${h(sizes.B)} FnB`,
    `${h(ROM + 0x800)} g 00000008 Tiny`, `${h(TAB)} g 00000040 gTable`, `${h(INFO)} g 00000040 gItemsInfo`,
    `${h(SHEET)} g 00000080 gSheet`, `${h(RAM_FOO)} g 00000004 gFoo`, `${h(RAM_BAR)} g 00000004 gBar`,
  ].join('\n');
  return { R, T, sym: parseSym(sym), sizes };
}

test('parseSym: both line forms, sizes of label entries taken to the next symbol', () => {
  const s = parseSym([
    '08000100 g 00000020 FnA',
    '08000200 l 00000000 sLabel',
    '08000240 g F lib_text 00000010 .hidden __udivsi3',
    '02000000 g 00000004 gVar',
  ].join('\n'));
  assert.equal(s.list.length, 4);
  assert.equal(s.byName.get('sLabel')[0].span, 0x40);
  assert.equal(s.byName.get('sLabel')[0].local, true);
  assert.equal(s.byName.get('__udivsi3')[0].size, 0x10);
  assert.equal(s.byName.get('FnA')[0].span, 0x20);
});

test('signature masks BL offsets and pointer pool words, keeps opcodes and constants', () => {
  const buf = Buffer.alloc(0x200, 0xFF);
  const n = writeFn(buf, 0, { seed: 5, n: 4, pool: [0x02001234, 0x0000ABCD], calls: [ROM + 0x100] });
  const s = signature(buf, 0, n);
  assert.equal(s.bls.length, 1);
  assert.equal(s.pools.length, 2);
  const bl = s.bls[0];
  assert.deepEqual([...s.mask.subarray(bl, bl + 4)], [0, 0xF8, 0, 0xF8]);
  const [p0, p1] = s.pools.map((p) => p.slot);
  assert.deepEqual([...s.mask.subarray(p0, p0 + 4)], [0, 0, 0, 0]);         // a RAM pointer moves
  assert.deepEqual([...s.mask.subarray(p1, p1 + 4)], [255, 255, 255, 255]); // a constant stays
  assert.equal(similarity(s, buf, 0), 1);
  const edited = Buffer.from(buf); edited.writeUInt16LE(0x3333, 2);
  assert.equal(similarity(s, edited, 0), (s.n / 2 - 1) / (s.n / 2));
});

test('matchFunctions: body, call (two witnesses on a short body found twice) and between (an edited body)', () => {
  const { R, T, sym, sizes } = pair();
  const want = [{ addr: ROM + 0x200, size: sizes.D }, { addr: ROM + 0x800, size: 8 }];
  const { res, survey } = matchFunctions(R, T, sym, { want });
  assert.deepEqual([res.get(ROM + 0x100).to, res.get(ROM + 0x100).how, res.get(ROM + 0x100).high], [ROM + 0x140, 'body', true]);
  assert.equal(res.get(ROM + 0x300).to, ROM + 0x340);
  const tiny = res.get(ROM + 0x800);
  assert.deepEqual([tiny.to, tiny.how, tiny.high, tiny.witnesses], [ROM + 0xA00, 'call', true, 2]);
  const d = res.get(ROM + 0x200);
  assert.deepEqual([d.to, d.how, d.high], [ROM + 0x240, 'between', true]);
  assert.ok(d.sim < 1 && d.sim >= 0.75);
  assert.equal(survey.once, 5);    // A, B and the three ROM data entries (every ROM entry of the .sym is surveyed)
  assert.equal(survey.several, 1); // Tiny
});

test('locateData: the majority delta, high only with two agreeing witnesses', () => {
  const pairs = [[0x02001000, 0x02001800, 1], [0x02001000, 0x02001800, 2], [0x02003000, 0x02003800, 1], [0x02005000, 0x02005010, 1],
    [0x02005000, 0x02005020, 2], [0x02005000, 0x02005020, 3]];
  assert.deepEqual(locateData(pairs, 0x02001000, 4), { to: 0x02001800, how: 'pool', high: true, witnesses: 2, against: 0 });
  assert.equal(locateData(pairs, 0x02003000, 4).high, false);
  const split = locateData(pairs, 0x02005000, 4);
  assert.deepEqual([split.to, split.high, split.against], [0x02005020, false, 1]); // 2 of 3 is below 80 %
  assert.equal(locateData(pairs, 0x02007000, 4), null);
});

test('locateSheet: the first window unique in the reference, found once in the target', () => {
  const R = Buffer.alloc(0x1000, 0), T = Buffer.alloc(0x2000, 0);
  writeBlock(R, 0x400, 7, 128); writeBlock(T, 0x1400, 7, 128);
  assert.deepEqual(locateSheet(R, T, ROM + 0x400, 128), { to: ROM + 0x1400, how: 'content', high: true });
  R.fill(0, 0x400, 0x440); T.fill(0, 0x1400, 0x1440); // the first 64 bytes are no longer unique: the next window is used
  const r = locateSheet(R, T, ROM + 0x400, 128);
  assert.equal(r.to, ROM + 0x1400);
  assert.match(r.how, /^unique window at \+/);
});

test('run + summarize: every category, a renamed name, an absent name, right and wrong counted against a truth', () => {
  const { R, T, sym } = pair();
  const h = (v) => '0x' + v.toString(16).toUpperCase();
  const items = modItems({ items: {
    [h(ROM + 0x101)]: { k: 'fn', n: 'FnA' }, [h(ROM + 0x201)]: { k: 'fn', n: 'FnD' }, [h(ROM + 0x801)]: { k: 'fn', n: 'Tiny' },
    [h(ROM + 0x110)]: { k: 'site', n: 'FnA+0x10', c: h(ROM + 0x101) },
    [h(RAM_FOO)]: { k: 'data', n: 'gFoo' }, [h(RAM_BAR)]: { k: 'data', n: 'gBar' }, [h(RAM_FOO + 2)]: { k: 'site', n: 'gFoo+0x2', c: h(RAM_FOO) },
    [h(TAB)]: { k: 'data', n: 'gTable' }, [h(ROM + 0x9000)]: { k: 'data', n: 'gItems' }, [h(SHEET)]: { k: 'sheet', n: 'gSheet' },
    [h(ROM + 0x9100)]: { k: 'fn', n: 'GoneFn' },
  } });
  const res = run(R, T, sym, items);
  const by = Object.fromEntries(res.out.map((o) => [o.it.name, o.r]));
  assert.deepEqual([by.FnA.to, verdict(by.FnA)], [ROM + 0x140, 'high']);
  assert.deepEqual([by.FnD.to, verdict(by.FnD)], [ROM + 0x240, 'high']);
  assert.deepEqual([by['FnA+0x10'].to, verdict(by['FnA+0x10'])], [ROM + 0x150, 'high']);
  assert.deepEqual([by.gFoo.to, verdict(by.gFoo)], [RAM_FOO + 0x800, 'high']);
  assert.deepEqual([by.gBar.to, verdict(by.gBar)], [RAM_BAR + 0x800, 'ambiguous']);   // one witness
  assert.deepEqual([by['gFoo+0x2'].to, by['gFoo+0x2'].how], [RAM_FOO + 0x802, 'pool + offset (layout to check)']);
  assert.deepEqual([by.gTable.to, by.gTable.how], [TAB + 0x1000, 'pool + same content']);
  assert.deepEqual([by.gItems.to, by.gItems.how], [INFO + 0x1000, 'content (renamed gItemsInfo)']);
  assert.deepEqual([by.gSheet.to, verdict(by.gSheet)], [SHEET + 0x1000, 'high']);
  assert.equal(verdict(by.GoneFn), 'absent');

  const truth = { byKey: new Map(), byName: new Map([['FnA', ROM + 0x141], ['gFoo', RAM_FOO + 0x800], ['gBar', RAM_BAR], ['gTable', TAB + 0x1000]]) };
  const cats = summarize(res.out, truth);
  assert.deepEqual(cats.get('functions').checked.high, [1, 0]);        // a Thumb-odd truth matches the even answer
  assert.deepEqual(cats.get('RAM variables').checked.high, [1, 0]);
  assert.deepEqual(cats.get('RAM variables').checked.ambiguous, [0, 1]); // gBar's truth disagrees: counted wrong
  assert.equal(cats.get('functions').absent, 1);
  const md = report(res, truth, 'synthetic');
  assert.match(md, /## Wrong answers \(1\)/);
  assert.match(md, /gBar: ambiguous via pool/);
});

test('readTruth: a lua/data folder paired token by token with the reference folder, pinned pairs, conflicts dropped; a .sym by name', () => {
  const dir = mkdtempSync(join(tmpdir(), 'sig-match-'));
  try {
    const ref = join(dir, 'ref'), tgt = join(dir, 'tgt');
    mkdirSync(ref); mkdirSync(tgt);
    writeFileSync(join(ref, 'symbols.lua'), 'a = 0x08001000, -- 0x0BADBEEF\nb = 0x02000010,\nc = 0x08002000,\n');
    writeFileSync(join(tgt, 'symbols.lua'), 'a = 0x08001100, -- 0x0BADF00D\nb = 0x02000020,\nc = 0x08002100,\n');
    writeFileSync(join(ref, 'sprites.lua'), 'x = 0x08003000\n');
    writeFileSync(join(tgt, 'sprites.lua'), 'x = 0x08003000, y = 0x08003004\n');          // counts differ: ignored
    writeFileSync(join(ref, 'menus.lua'), 'z = 0x08002000\n');
    writeFileSync(join(tgt, 'menus.lua'), 'z = 0x08002200\n');                            // c paired twice, differently
    writeFileSync(join(tgt, 'pinned.lua'), 'return { [0x08004000] = 0x08004444 }\n');
    const t = readTruth(tgt, ref);
    assert.equal(t.byKey.get(0x08001000), 0x08001100);
    assert.equal(t.byKey.get(0x02000010), 0x02000020);
    assert.equal(t.byKey.has(0x08002000), false);
    assert.equal(t.byKey.has(0x08003000), false);
    assert.equal(t.byKey.has(0x0BADBEEF), false);
    assert.equal(t.byKey.get(0x08004000), 0x08004444);
    writeFileSync(join(dir, 't.sym'), '08001100 g 00000010 FnA\n08001200 l 00000004 sTwice\n08001300 l 00000004 sTwice\n');
    const s = readTruth(join(dir, 't.sym'));
    assert.equal(s.byName.get('FnA'), 0x08001100);
    assert.equal(s.byName.has('sTwice'), false);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});
