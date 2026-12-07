// SPDX-License-Identifier: GPL-3.0-or-later

// tools/keep-match.mjs: the matcher of a hack that keeps its base game's addresses, on small synthetic images.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { entryVeneer, diffRuns, runKept } from './keep-match.mjs';

const ROM = 0x08000000;
const mk = () => Buffer.alloc(0x100, 0);
const fnAt = (B, off, halves) => halves.forEach((h, i) => B.writeUInt16LE(h, off + i * 2));
// ldr r0,[pc,#0]; bx r0; (literal at +4)
const veneer = (B, off, target) => { fnAt(B, off, [0x4800, 0x4700]); B.writeUInt32LE(target, off + 4); };

test('entryVeneer reads "ldr rX,[pc]; bx rX" and its literal, and nothing else', () => {
  const B = mk();
  veneer(B, 0x10, 0x089E0001);
  assert.deepEqual(entryVeneer(B, ROM + 0x10), { skip: 0, target: 0x089E0001 });
  fnAt(B, 0x40, [0xB500, 0x4770]);
  assert.equal(entryVeneer(B, ROM + 0x40), null);
});

test('diffRuns lists the runs of differing bytes', () => {
  const R = mk(), T = mk();
  T[0x12] = 1; T[0x13] = 1; T[0x20] = 9;
  assert.deepEqual(diffRuns(R, T, ROM + 0x10, 0x20), [[2, 2], [16, 1]]);
});

test('runKept: same / entry / inside, RAM identity, ROM data kept only when equal', () => {
  const R = mk(), T = mk();
  fnAt(R, 0x00, [0xB500, 0x4770, 0x4770, 0x4770]);   // A: unchanged
  fnAt(T, 0x00, [0xB500, 0x4770, 0x4770, 0x4770]);
  fnAt(R, 0x10, [0xB500, 0x4770, 0x4770, 0x4770]);   // B: hooked
  veneer(T, 0x10, 0x08AA0001);
  fnAt(R, 0x20, [0xB500, 0x4770, 0x4770, 0x4770]);   // C: edited in place
  fnAt(T, 0x20, [0xB500, 0x4770, 0x46C0, 0x4770]);
  R.set([1, 2, 3, 4], 0x50); T.set([1, 2, 3, 4], 0x50);  // D: data equal
  R.set([1, 2, 3, 4], 0x60); T.set([1, 2, 3, 9], 0x60);  // E: data changed
  const items = [
    { name: 'A', kind: 'fn', key: ROM + 0x00 }, { name: 'B', kind: 'fn', key: ROM + 0x10 }, { name: 'C', kind: 'fn', key: ROM + 0x20 },
    { name: 'D', kind: 'data', key: ROM + 0x50 }, { name: 'E', kind: 'data', key: ROM + 0x60 }, { name: 'F', kind: 'data', key: 0x03005560 },
  ];
  const e = (it) => ({ addr: it.key, size: it.kind === 'fn' ? 8 : 4, span: it.kind === 'fn' ? 8 : 4, name: it.name });
  const { out, status } = runKept(R, T, items, e);
  const st = (n) => status.get(items.find((i) => i.name === n));
  assert.equal(st('A').state, 'same');
  assert.deepEqual([st('B').state, st('B').target], ['entry', 0x08AA0001]);
  assert.equal(st('C').state, 'inside');
  const to = (n) => out.find((o) => o.it.name === n).r.to;
  assert.equal(to('D'), ROM + 0x50);
  assert.equal(to('E'), null);
  assert.equal(to('F'), 0x03005560);
});
