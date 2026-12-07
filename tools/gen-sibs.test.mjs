// SPDX-License-Identifier: GPL-3.0-or-later

// tools/gen-sibs.mjs. The committed lua/data/**/sibs.lua are what the ROMs give (needs the dumps; skipped without them),
// and the layout constants stay inside the top 64 KiB block the tweaks share.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { BEATS, BLOCK, SLOT, MAX_BEATS } from './gen-sibs.mjs';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');

test('the slots fit the top block and stay clear of the marker', () => {
  assert.ok(BLOCK + MAX_BEATS * SLOT <= 0x10000, 'inside the 64 KiB block');
  assert.ok(BLOCK + MAX_BEATS * SLOT <= 0xf000, 'below the marker page');
  assert.ok(BLOCK > 0xc9d2 + 0x100, 'above the tweaks backups');
  for (const fam of Object.values(BEATS)) assert.ok(fam.length <= MAX_BEATS);
});

test('every beat has a story label, an index and a pret label', () => {
  for (const fam of Object.values(BEATS)) for (const b of fam) {
    assert.match(b[0], /^[a-z]+$/); assert.match(b[1], /_/); assert.ok(Number.isInteger(b[2]) && b[2] >= 0); assert.match(b[3], /_Text_/);
  }
});

test('the committed sibs.lua files are what the ROMs give', { skip: !process.env.COOP_ROM && 'needs COOP_ROM (the dumps)' }, () => {
  const out = spawnSync(process.execPath, [join(ROOT, 'tools/gen-sibs.mjs'), '--check'], { encoding: 'utf8' });
  assert.equal(out.status, 0, out.stdout + out.stderr);
});

test('every record with a sibs file lists the same beat ids per game', () => {
  const files = [];
  const walk = (d) => { for (const e of readdirSync(d, { withFileTypes: true })) { const p = join(d, e.name); if (e.isDirectory()) walk(p); else if (e.name === 'sibs.lua') files.push(p); } };
  walk(join(ROOT, 'lua/data'));
  assert.ok(files.length >= 18, `${files.length} sibs.lua files`);
  const ids = { emerald: 'truck,birch,wallace', frlg: 'balls,dex,hof' };
  for (const f of files) {
    const s = readFileSync(f, 'utf8');
    const game = s.match(/game = "(\w+)"/)[1];
    const got = [...s.matchAll(/\{ id = "(\w+)"/g)].map((m) => m[1]).join(',');
    assert.equal(got, ids[game === 'emerald' ? 'emerald' : 'frlg'], f);
    assert.ok(existsSync(f));
  }
});
