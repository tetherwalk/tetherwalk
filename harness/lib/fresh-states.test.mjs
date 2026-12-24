// SPDX-License-Identifier: GPL-3.0-or-later

import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { freshStates } from './fresh-states.mjs';

test('a start state is made again when the boot that made it changed, and only then', () => {
  const dir = mkdtempSync(join(tmpdir(), 'fresh-states-'));
  try {
    const maker = join(dir, 'boot.mjs'), put = (n) => writeFileSync(join(dir, `${n}.ss0`), n), has = (n) => existsSync(join(dir, `${n}.ss0`));
    writeFileSync(maker, 'v1\n');
    put('littleroot'); put('mine'); // from before there was a stamp
    assert.deepEqual(freshStates(dir, ['littleroot', 'route102'], maker), ['littleroot']);
    assert.ok(!has('littleroot') && has('mine'), 'a file that is not a start state stays');
    put('littleroot');
    writeFileSync(maker, 'v1\r\n'); // the same file, checked out on Windows
    assert.deepEqual(freshStates(dir, ['littleroot'], maker), []);
    assert.ok(has('littleroot'));
    writeFileSync(maker, 'v2\n');
    assert.deepEqual(freshStates(dir, ['littleroot'], maker), ['littleroot']);
    assert.ok(!has('littleroot'));
  } finally { rmSync(dir, { recursive: true, force: true }); }
});
