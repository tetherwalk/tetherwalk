// SPDX-License-Identifier: GPL-3.0-or-later

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseConf, readConf, defaultRom, NEUTRAL_ROM, NEUTRAL_ROMS } from './local-paths.mjs';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

test('parseConf reads rom and roms, ignores comments and other keys', () => {
  assert.deepEqual(parseConf('# note\nrom = /a/b.gba\r\nroms=/c d\nother=1\n#rom=/no\n'), { rom: '/a/b.gba', roms: '/c d' });
});

test('without a file the defaults are neutral', () => {
  assert.deepEqual(readConf(join(tmpdir(), 'tetherwalk-no-such-file.conf')), {});
  assert.equal(defaultRom({}), NEUTRAL_ROM);
  assert.ok(NEUTRAL_ROM.startsWith(NEUTRAL_ROMS));
});

test('a file overrides the default', () => {
  const d = mkdtempSync(join(tmpdir(), 'lp-'));
  try {
    writeFileSync(join(d, 'p.conf'), 'rom=/x/y.gba\n');
    assert.equal(defaultRom(readConf(join(d, 'p.conf'))), '/x/y.gba');
  } finally { rmSync(d, { recursive: true, force: true }); }
});
