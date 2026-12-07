// SPDX-License-Identifier: GPL-3.0-or-later

// Tests of tools/port-syms.mjs: Thumb decoding, masking, the search and the relocation on synthetic ROMs; with $COOP_ROM,
// real BPEE functions moved with their BLs and pools rewritten, and the BPEE self-test; with BPRE rev0 in $COOP_REF_ROM or
// $COOP_ROM, the FireRed self-test (--ref-game bpre). Run: node --test tools/
import test from 'node:test';
import { createHash } from 'node:crypto';
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  ROM, refProfile, stubPlace, blTarget, blEncode, ldrPcTarget, adrTarget, maskFunction, maskData, findAll, relocator,
} from './port-syms.mjs';
import { GAMES } from './games/index.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const hex = (n) => (n >>> 0).toString(16).toUpperCase().padStart(8, '0');

test('BL encode and decode round-trip, both directions', () => {
  assert.deepEqual(blEncode(ROM, ROM + 4), [0xF000, 0xF800]);
  for (const [pc, t] of [[0x08001000, 0x08001234], [0x08100000, 0x08000100], [0x08000000, 0x083FFFFE], [0x08300002, 0x08000004]]) {
    const [h1, h2] = blEncode(pc, t);
    assert.equal(blTarget(h1, h2, pc), t);
  }
  assert.throws(() => blEncode(ROM, ROM + 0x400004));
});

test('ldr rX,[pc,#imm] and adr address the word-aligned pc+4', () => {
  assert.equal(ldrPcTarget(0x08000002, 0x4801), 0x08000008); // (0x08000006 & ~3) + 4
  assert.equal(ldrPcTarget(0x08000000, 0x4F02), 0x0800000C);
  assert.equal(ldrPcTarget(0x08000000, 0x6800), null);       // ldr r0,[r0] is not pc-relative
  assert.equal(adrTarget(0x08000006, 0xA101), 0x0800000C);
  assert.equal(adrTarget(0x08000006, 0xB500), null);
});

// a small Thumb function: push, ldr r0 (RAM pointer), ldr r1 (ROM pointer), bl callee, ldr, pop, nop, pool
function writeF1(buf, off, callee, ram, romData) {
  const at = (i, h) => buf.writeUInt16LE(h, off + i);
  at(0, 0xB510); at(2, 0x4803); at(4, 0x4904);
  const [h1, h2] = blEncode(off + 6 + ROM, callee);
  at(6, h1); at(8, h2); at(10, 0x6800); at(12, 0xBD10); at(14, 0x46C0);
  buf.writeUInt32LE(ram, off + 0x10); buf.writeUInt32LE(0x0000ABCD, off + 0x14);
  buf.writeUInt32LE(romData, off + 0x18); buf.writeUInt32LE(0x0000FFFF, off + 0x1C);
}
const writeTiny = (buf, off) => [0x2001, 0x4770, 0x46C0, 0x46C0].forEach((h, i) => buf.writeUInt16LE(h, off + 2 * i));
const writeF3 = (buf, off) => [0xB500, 0x2102, 0x1840, 0x3001, 0xBD00, 0x46C0].forEach((h, i) => buf.writeUInt16LE(h, off + 2 * i));

test('masking keeps the opcodes and drops what moves: BL offsets, pointer pool words, jump-table words', () => {
  const buf = Buffer.alloc(0x40, 0xFF);
  writeF1(buf, 0, ROM + 0x100, 0x02001234, ROM + 0x8000);
  const { pat, mask, stats } = maskFunction(buf, 0, 0x20);
  assert.deepEqual(stats, { bl: 1, pool: 2, adr: 0, jump: 0 });
  assert.deepEqual([...mask.subarray(6, 10)], [0x00, 0xF8, 0x00, 0xF8]);   // BL: offset bits out, opcode bits in
  assert.deepEqual([...mask.subarray(0x10, 0x14)], [0, 0, 0, 0]);          // RAM pointer loaded by ldr r0
  assert.deepEqual([...mask.subarray(0x14, 0x18)], [255, 255, 255, 255]);  // a constant that is not a pointer stays
  assert.deepEqual([...mask.subarray(0x18, 0x1C)], [0, 0, 0, 0]);          // ROM pointer loaded by ldr r1
  assert.equal(pat[0], 0x10);
  // a switch: adr into the function and a word pointing inside it
  const sw = Buffer.alloc(0x10, 0);
  sw.writeUInt16LE(0xA001, 0); sw.writeUInt16LE(0x4770, 2); sw.writeUInt32LE(ROM + 0x0A, 4); sw.writeUInt32LE(ROM + 0x0C, 8);
  const s2 = maskFunction(sw, 0, 0x10).stats;
  assert.equal(s2.adr, 1);
  assert.equal(s2.pool + s2.jump, 2);
});

test('findAll: masked match at the asked parity, ascending, limited; maskData masks unaligned pointers', () => {
  const buf = Buffer.alloc(0x100, 0);
  const needle = Buffer.from([0x11, 0x22, 0x33, 0x44, 0x55, 0x66]);
  needle.copy(buf, 0x10); needle.copy(buf, 0x31); needle.copy(buf, 0x80);
  const full = new Uint8Array(6).fill(0xFF);
  assert.deepEqual(findAll(buf, needle, full, 10, 0), [0x10, 0x80]);
  assert.deepEqual(findAll(buf, needle, full, 10, 1), [0x31]);
  assert.deepEqual(findAll(buf, needle, full, 1, 0), [0x10]);
  const d = Buffer.alloc(12, 0x01);
  d.writeUInt32LE(0x08123456, 3);
  const { mask } = maskData(d, 0, 12);
  assert.deepEqual([...mask], [255, 255, 255, 0, 0, 0, 0, 255, 255, 255, 255, 255]);
});

// Two synthetic ROMs: in the candidate the code moved by +0x40, a ROM table by +0x100 and a RAM variable by +0x240.
test('relocation on a shifted synthetic ROM: unique body, caller BL, pointer votes, neighbour, site', () => {
  const N = 0x10000, ref = Buffer.alloc(N), cand = Buffer.alloc(N);
  let x = 12345;
  for (let i = 0; i < N; i++) { x = (Math.imul(x, 1103515245) + 12345) >>> 0; ref[i] = x >>> 24; }
  ref.copy(cand);
  const F1 = 0x1000, F2 = 0x1100, DUP = 0x1200, F3 = 0x1300, F3DUP = 0x5000, D = 0x8000, V = 0x02001234;
  const CODE = 0x40, DATA = 0x100, RAM = 0x240;
  const table = Buffer.from('a ROM table that keeps its bytes');
  writeF1(ref, F1, ROM + F2, V, ROM + D); writeTiny(ref, F2); writeTiny(ref, DUP); writeF3(ref, F3); writeF3(ref, F3DUP);
  table.copy(ref, D);
  cand.fill(0xFF, F1, F3 + 0x10); cand.fill(0xFF, D, D + 0x20);
  writeF1(cand, F1 + CODE, ROM + F2 + CODE, V + RAM, ROM + D + DATA); writeTiny(cand, F2 + CODE); writeTiny(cand, DUP + CODE);
  writeF3(cand, F3 + CODE); writeF3(cand, F3DUP);
  table.copy(cand, D + DATA);
  const h = (o) => hex(ROM + o);
  const idx = {
    fn: { [h(F1)]: [0x20, [], []], [h(F2)]: [8, [[h(F1), 6]], []], [h(F3)]: [12, [], []] },
    data: { [hex(V)]: [4, [[h(F1), 0x10, 0]]], [h(D)]: [32, [[h(F1), 0x18, 0]]] },
    items: {
      [h(F1 + 1)]: { k: 'fn', c: h(F1) }, [h(F2 + 1)]: { k: 'fn', c: h(F2) }, [h(F3 + 1)]: { k: 'fn', c: h(F3) },
      [hex(V)]: { k: 'data', c: hex(V) }, [h(D)]: { k: 'data', c: h(D) }, [h(F1 + 0xA)]: { k: 'site', c: h(F1), o: 0xA },
    },
  };
  const R = relocator(ref, cand, idx);
  const r = (v) => R.item(v);
  assert.deepEqual([r(ROM + F1 + 1).to, r(ROM + F1 + 1).how], [ROM + F1 + CODE + 1, 'unique']);
  assert.deepEqual([r(ROM + F2 + 1).to, r(ROM + F2 + 1).how], [ROM + F2 + CODE + 1, 'caller']);
  assert.deepEqual([r(ROM + F3 + 1).to, r(ROM + F3 + 1).how], [ROM + F3 + CODE + 1, 'neighbour']);
  assert.equal(r(V).to, V + RAM);
  assert.equal(r(ROM + D).to, ROM + D + DATA);
  assert.deepEqual([r(ROM + F1 + 0xA).to, r(ROM + F1 + 0xA).how], [ROM + F1 + CODE + 0xA, 'site/unique']);
  R.confirmSingles();
  assert.equal(r(ROM + D).how, 'single+content');
  assert.equal(r(V).how, 'single (unconfirmed)'); // no voted neighbour variable here
});

// A translated text: content cannot match, the one witness is a pool literal of a function relocated by its unique body.
test('single text vote: confirmed by the literal of a uniquely relocated function, only when the target is a string', () => {
  const run = (prev) => {
    const N = 0x4000, ref = Buffer.alloc(N, 0x11), cand = Buffer.alloc(N, 0x11);
    const F1 = 0x1000, T = 0x2001, T2 = 0x3003, V = 0x02001234;
    writeF1(ref, F1, ROM + 0x1800, V, ROM + T); writeTiny(ref, 0x1800);
    writeF1(cand, F1 + 0x40, ROM + 0x1840, V, ROM + T2); writeTiny(cand, 0x1840);
    Buffer.from([0xFF, 0xCE, 0xDC, 0xD9, 0xFF]).copy(ref, T - 1);              // "The" between two strings
    Buffer.from([prev, 0xC6, 0xD5, 0xE7, 0xD5, 0xFF]).copy(cand, T2 - 1);      // its translation, 1 byte longer
    const h = (o) => hex(ROM + o);
    const idx = {
      fn: { [h(F1)]: [0x20, [], []] }, data: { [h(T)]: [4, [[h(F1), 0x18, 0]]] },
      items: { [h(T)]: { k: 'data', c: h(T) } },
    };
    const R = relocator(ref, cand, idx);
    assert.equal(R.item(ROM + T).to, ROM + T2);
    R.confirmSingles();
    return R.item(ROM + T).how;
  };
  assert.equal(run(0xFF), 'single+literal');
  assert.equal(run(0x00), 'single (unconfirmed)'); // not the start of a string: not confirmed
});

// The English FireRed keeps AGB_ASSERT paths its European release builds drop: a function found by its caller (its body
// differs) holds the same literals in the same order at other offsets, so its witness word is read by pool order.
test('pool order: the witness of a function compiled differently is its literal at the same position, confirmed as a text', () => {
  const N = 0x4000, ref = Buffer.alloc(N, 0x11), cand = Buffer.alloc(N, 0x11);
  const F1 = 0x1000, G = 0x1800, G2 = 0x1840, T = 0x2001, T2 = 0x3003, V = 0x02001234;
  writeF1(ref, F1, ROM + G, V, ROM + 0x2800); writeF1(cand, F1 + 0x40, ROM + G2, V, ROM + 0x2800);
  [0x4801, 0x4902, 0x4770, 0x46C0].forEach((x, i) => ref.writeUInt16LE(x, G + 2 * i));
  ref.writeUInt32LE(V, G + 8); ref.writeUInt32LE(ROM + T, G + 0xC);
  [0x46C0, 0x4801, 0x4902, 0x4770].forEach((x, i) => cand.writeUInt16LE(x, G2 + 2 * i));
  cand.writeUInt32LE(V, G2 + 8); cand.writeUInt32LE(0, G2 + 0xC); cand.writeUInt32LE(ROM + T2, G2 + 0x10);
  Buffer.from([0xFF, 0xCE, 0xDC, 0xD9, 0xFF]).copy(ref, T - 1);
  Buffer.from([0xFF, 0xC6, 0xD5, 0xE7, 0xD5, 0xFF]).copy(cand, T2 - 1);
  const h = (o) => hex(ROM + o);
  const idx = {
    fn: { [h(F1)]: [0x20, [], []], [h(G)]: [0x10, [[h(F1), 6]], []] }, data: { [h(T)]: [4, [[h(G), 0xC, 0]]] },
    items: { [h(T)]: { k: 'data', c: h(T) }, [h(G + 1)]: { k: 'fn', c: h(G) } },
  };
  const R = relocator(ref, cand, idx);
  assert.deepEqual([R.item(ROM + G + 1).to, R.item(ROM + G + 1).how], [ROM + G2 + 1, 'caller']);
  assert.equal(R.item(ROM + T).to, ROM + T2);
  R.confirmSingles();
  assert.equal(R.item(ROM + T).how, 'single+literal');
});

const romPath = process.env.COOP_ROM;
// the reference is BPEE rev0 (the tool refuses any other ROM as the reference): with another COOP_ROM these two tests skip
const SHA1_BPEE = 'f3ae088181bf583e55daf962a92bb46f4f1d07b7';
const haveRom = !!romPath && existsSync(romPath) && createHash('sha1').update(readFileSync(romPath)).digest('hex') === SHA1_BPEE;
// the generated data files read by tools only (pinned.lua, storyscan.lua) are not in the public export, nor are their comments (lean data)
const noPinned = existsSync(join(here, '..', 'lua/data/bpre/pinned.lua')) ? false : 'lua/data/<id>/pinned.lua is not in this tree (generated data, not exported)';
const noRom = !haveRom && (romPath ? 'COOP_ROM is not the BPEE rev0 reference' : 'COOP_ROM not set');

test('real BPEE functions moved with their BLs and pools rewritten still match once', { skip: noRom }, () => {
  const ref = readFileSync(romPath), cand = Buffer.from(ref);
  const idx = JSON.parse(readFileSync(join(here, 'port-syms-index.json'), 'utf8'));
  const picks = Object.entries(idx.fn).map(([k, [size]]) => [parseInt(k, 16) - ROM, size])
    .filter(([off, size]) => size >= 48 && size <= 0x300 && maskFunction(ref, off, size).stats.bl >= 2
      && findAll(ref, ...Object.values(maskFunction(ref, off, size)).slice(0, 2), 2).length === 1)
    .slice(0, 6);
  assert.equal(picks.length, 6);
  const MOVE = 0x80000; // half a megabyte later: BLs stay in range and keep their callee
  for (const [off, size] of picks) cand.fill(0xFF, off, off + size);
  picks.forEach(([off, size]) => {
    const to = off + MOVE;
    ref.copy(cand, to, off, off + size);
    const { mask } = maskFunction(ref, off, size);
    for (let i = 0; i + 4 <= size; i += 2) {
      if (mask[i + 1] === 0xF8 && mask[i] === 0) { // a BL: the same callee from the new place
        const [h1, h2] = blEncode(to + i + ROM, blTarget(ref.readUInt16LE(off + i), ref.readUInt16LE(off + i + 2), off + i + ROM));
        cand.writeUInt16LE(h1, to + i); cand.writeUInt16LE(h2, to + i + 2);
        i += 2;
      } else if (!mask[i] && !mask[i + 1] && !mask[i + 2] && !mask[i + 3] && !((to + i) & 3)) {
        cand.writeUInt32LE(ref.readUInt32LE(off + i) + 0x40, to + i); // the data it points at moved
        i += 2;
      }
    }
  });
  picks.forEach(([off, size]) => {
    const { pat, mask } = maskFunction(ref, off, size);
    assert.deepEqual(findAll(cand, pat, mask, 2), [off + MOVE], `function 0x${hex(off + ROM)}`);
  });
});

test('BPEE self-test: every item at its own address, generated data equal to lua/data', { skip: noPinned || noRom }, () => {
  const out = execFileSync(process.execPath, [join(here, 'port-syms.mjs'), '--ref', romPath, '--self-test'], { encoding: 'utf8', windowsHide: true });
  assert.match(out, /Nothing unresolved\./);
  assert.match(out, /all equal\./);
});

// FireRed as the reference (--ref-game bpre): the BPRE rev0 dump from $COOP_REF_ROM, else $COOP_ROM; skipped without it
const SHA1_BPRE = GAMES.bpre.rom.sha1;
const frPath = [process.env.COOP_REF_ROM, romPath].find((p) => p && existsSync(p) && createHash('sha1').update(readFileSync(p)).digest('hex') === SHA1_BPRE);
test('BPRE self-test: every item at its own address, generated data equal to lua/data/bpre', { skip: noPinned || (!frPath && 'neither COOP_REF_ROM nor COOP_ROM is the BPRE rev0 reference') }, () => {
  const out = execFileSync(process.execPath, [join(here, 'port-syms.mjs'), '--ref-game', 'bpre', '--ref', frPath, '--self-test'], { encoding: 'utf8', windowsHide: true });
  assert.match(out, /Nothing unresolved\./);
  assert.match(out, /all equal\./);
});

// FireRed/LeafGreen languages: one stub place for the eight dumps, the one committed in lua/data/<id>/expected.lua.
// The tails are the first free byte of each dump (the ROMs end in 0xFF padding), read once with the dump verification of roms.md.
test('FRLG language dumps get the shared language layout, equal to the committed expected.lua', () => {
  const tails = {
    bprs: 0x08EB229C, bprf: 0x08EB21A0, bprd: 0x08EB218C, bpri: 0x08EB22EC,
    bpgs: 0x08EB2388, bpgf: 0x08EB2318, bpgd: 0x08EB2338, bpgi: 0x08EB244C,
  };
  const field = (txt, k) => parseInt(new RegExp(`^  ${k} = (0x[0-9A-Fa-f]+),`, 'm').exec(txt)[1], 16);
  for (const [id, tail] of Object.entries(tails)) {
    const Pr = refProfile(id.startsWith('bpg') ? 'bpge' : 'bpre');
    const { stub, lang } = stubPlace(Pr, undefined, tail);
    const committed = readFileSync(join(here, '..', 'lua/data', id, 'expected.lua'), 'utf8');
    assert.ok(lang, `${id}: the language layout applies`);
    for (const k of ['stubBase', 'stubMax', 'tableBase', 'tableMax']) assert.equal(stub[k], field(committed, k), `${id} ${k}`);
    assert.ok(tail <= stub.stubBase, `${id}: its data end below the stub`);
    assert.equal(stub.stubBase + stub.stubMax, stub.tableBase, `${id}: the stub ends where the table starts`);
  }
});

test('stub place: own layout wins, English tails and Emerald keep the old rules', () => {
  const fr = refProfile('bpre');
  const own = { stubBase: 1, stubMax: 2, tableBase: 3, tableMax: 4 };
  assert.equal(stubPlace(fr, own, 0x08EB244C).stub, own);
  assert.equal(stubPlace(fr, undefined, 0x08EB0B20).shift, 0);                 // English FireRed: the reference's own place
  const past = stubPlace(fr, undefined, 0x08EB2600);                           // past the language base: only the shift is left
  assert.equal(past.lang, null);
  assert.equal(past.stub.stubBase, fr.stub.stubBase + past.shift);
  const em = refProfile('bpee');                                               // Emerald has no language layout: shift only
  const r = stubPlace(em, undefined, em.stub.stubBase + 0x10);
  assert.equal(r.lang, null);
  assert.equal(r.stub.stubBase, em.stub.stubBase + 0x1000);
});

test('FRLG data: GameClear is the same function in names.lua and pinned.lua, and the reference indexes list every names.lua token', { skip: noPinned }, () => {
  const read = (id, f) => readFileSync(join(here, '..', 'lua/data', id, f), 'utf8');
  const get = (txt, re) => parseInt(re.exec(txt)[1], 16);
  const ids = ['bpre', 'bpre1', 'bprs', 'bprf', 'bprd', 'bpri', 'bpge', 'bpge1', 'bpgs', 'bpgf', 'bpgd', 'bpgi'];
  for (const id of ids) {
    const named = get(read(id, 'names.lua'), /\["GameClear"\] = 0x([0-9A-F]{8})/);
    const pinned = get(read(id, 'pinned.lua'), /\[0x08137735\] = 0x([0-9A-F]{8})/);
    assert.equal(named, pinned + 1, `${id}: names.lua GameClear is the pinned function with the Thumb bit`);
  }
  // a stale index leaves a token unclassified and the port keeps the reference address (the bug this guards: LeafGreen languages)
  for (const [id, index] of [['bpre', 'port-syms-index-bpre.json'], ['bpge', 'port-syms-index-bpge.json']]) {
    const items = JSON.parse(readFileSync(join(here, index), 'utf8')).items;
    for (const m of read(id, 'names.lua').matchAll(/= 0x([0-9A-F]{8}),/g)) assert.ok(items[m[1]], `${index}: 0x${m[1]} (names.lua of ${id}) is not indexed; rebuild with --index`);
  }
});

test('FRLG data: the eight language folders name the surf, icon, item and sprite functions, pinned.lua agrees with symbols.lua, and none keeps the English address', { skip: noPinned }, () => {
  const read = (id, f) => readFileSync(join(here, '..', 'lua/data', id, f), 'utf8');
  const syms = (id) => new Map([...read(id, 'symbols.lua').matchAll(/^\s*(\w+) = 0x([0-9A-F]{8}),/gm)].map((m) => [m[1], parseInt(m[2], 16)]));
  const pins = (id) => [...read(id, 'pinned.lua').matchAll(/\[0x[0-9A-F]{8}\] = 0x([0-9A-F]{8}), -- (\w+)\s*$/gm)].map((m) => [m[2], parseInt(m[1], 16)]);
  const FNS = ['DestroySprite', 'PokemonUseItemEffects', 'FldEff_SurfBlob', 'UpdateSurfBlobFieldEffect', 'FldEff_QuestionMarkIcon', 'gFieldEffectArguments'];
  for (const [id, english] of [['bprs', 'bpre'], ['bprf', 'bpre'], ['bprd', 'bpre'], ['bpri', 'bpre'], ['bpgs', 'bpge'], ['bpgf', 'bpge'], ['bpgd', 'bpge'], ['bpgi', 'bpge']]) {
    const own = syms(id), eng = syms(english), header = read(id, 'game_syms.h');
    for (const n of FNS) {
      assert.ok(own.has(n), `${id}: symbols.lua names ${n}`);
      assert.ok(header.includes(`#define ADDR_${n} 0x${hex(own.get(n) | (n.startsWith('g') ? 0 : 1))}u`), `${id}: game_syms.h has ${n} as symbols.lua`);
      // every function moved in every language dump; only the RAM variable keeps its address
      if (!n.startsWith('g')) assert.notEqual(own.get(n), eng.get(n), `${id}: ${n} is not the English address`);
    }
    for (const [n, v] of pins(id)) if (own.has(n)) assert.equal(v, own.get(n), `${id}: pinned.lua ${n} equals symbols.lua`);
  }
});
