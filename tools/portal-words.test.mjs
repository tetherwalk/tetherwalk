// SPDX-License-Identifier: GPL-3.0-or-later

// portal-words: the character set, the name tables and the verdicts on synthetic data (no ROM).
import test from 'node:test';
import assert from 'node:assert/strict';
import { decode, nameTable, findMoveNames, romStrings, classify, fold, distance, TERMS, langOfId } from './portal-words.mjs';

const enc = (s) => [...s].map((c) => {
  if (c === ' ') return 0;
  if (c === '-') return 0xAE;
  if (c >= 'A' && c <= 'Z') return 0xBB + c.charCodeAt(0) - 65;
  if (c >= 'a' && c <= 'z') return 0xD5 + c.charCodeAt(0) - 97;
  if (c === 'Ä') return 0xF1;
  if (c === 'Í') return 0x5A;
  throw new Error(c);
});
const entry = (s, size) => { const b = new Array(size).fill(0xFF); enc(s).forEach((x, i) => { b[i] = x; }); return b; };

test('decode reads the Gen 3 character set up to the terminator', () => {
  assert.equal(decode(Uint8Array.from([...enc('ROCÍO ALMA'), 0xFF]), 0), 'ROCÍO ALMA');
  assert.equal(decode(Uint8Array.from([...enc('ÄTHER'), 0xFF]), 0), 'ÄTHER');
  assert.equal(decode(Uint8Array.from([0xBB, 0x7F, 0xFF]), 0), null, 'a byte that is not a character is refused');
  assert.equal(decode(Uint8Array.from([0xBB, 0xBB]), 0, 2), null, 'no terminator');
});

test('nameTable and findMoveNames find the move table by its shape', () => {
  const rows = ['-', ...Array.from({ length: 354 }, (_, i) => `MOVE${String.fromCharCode(65 + (i % 26))}${String.fromCharCode(65 + Math.floor(i / 26))}`)];
  const table = rows.flatMap((r) => entry(r, 13));
  const buf = new Uint8Array(0x100000 + 64 + table.length + 64).fill(0xFF);
  buf.set(table, 0x100000 + 64);
  const found = findMoveNames(buf);
  assert.ok(found, 'table found');
  assert.equal(found[0], '-');
  assert.equal(found[1], 'MOVEAA');
  assert.equal(nameTable(buf, 0x100000 + 64, 13, 2)[1], 'MOVEAA');
});

test('romStrings collects the text strings of a buffer', () => {
  const buf = new Uint8Array(0x100000 + 40).fill(0xFF);
  buf.set([...enc('Alto Mando'), 0xFF], 0x100000 + 8);
  assert.ok(romStrings(buf).has('Alto Mando'));
});

test('classify: found, different, not in the ROM, not in Gen 3', () => {
  const tables = { items: { 191: 'CUORUGIADA' }, moves: { 57: 'SURF' } };
  const soul = TERMS.find((t) => t.en === 'Soul Dew');
  assert.equal(classify(soul, tables, 'Niente Cuoripuro', undefined, new Set()).state, 'different');
  assert.equal(classify(soul, tables, 'Niente Cuoru Giada', undefined, new Set()).state, 'found', 'spaces and case do not matter');
  assert.equal(classify(soul, tables, 'x', undefined, new Set()).rom, 'CUORUGIADA');
  const surf = TERMS.find((t) => t.en === 'Surf');
  assert.equal(classify(surf, { moves: {} }, 'Surf', undefined, new Set()).state, 'not in the ROM');
  assert.equal(classify(TERMS.find((t) => t.en === 'Shiny Charm'), tables, 'x', [], new Set()).state, 'not in Gen 3');
  const elite = TERMS.find((t) => t.en === 'Elite Four');
  assert.equal(classify(elite, tables, '', ['Alto Mando'], new Set(['Il Alto Mando attende'])).state, 'found');
  const miss = classify(elite, tables, '', ['Superquattro'], new Set(['Superquadro qui']));
  assert.equal(miss.state, 'not in the ROM');
  assert.deepEqual(miss.near.slice(0, 1), ['superquadro']);
});

test('fold, distance and the language of an id', () => {
  assert.equal(fold('Caña Vieja'), 'canavieja');
  assert.equal(distance('abc', 'abd'), 1);
  assert.equal(langOfId('bpes'), 'es');
  assert.equal(langOfId('bpge1'), 'en');
  assert.equal(langOfId('bpri'), 'it');
});
