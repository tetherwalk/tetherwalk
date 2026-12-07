// SPDX-License-Identifier: GPL-3.0-or-later

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cpSync, writeFileSync, mkdtempSync, appendFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { guard } from './address-guard.mjs';

const root = join(import.meta.dirname, '..');
test('the tree passes the guard', () => { assert.deepEqual(guard(root), []); });
test('a planted literal fails it', () => {
  const t = mkdtempSync(join(tmpdir(), 'guard-'));
  for (const d of ['lua/lib', 'harness', 'tools']) cpSync(join(root, d), join(t, d), { recursive: true });
  cpSync(join(root, 'lua/coop_main.lua'), join(t, 'lua/coop_main.lua'));
  appendFileSync(join(t, 'lua/lib/strings.lua'), '\nlocal planted = 0x08123456\n');
  const e = guard(t);
  assert.equal(e.length, 1); assert.match(e[0], /strings\.lua: new hard-coded address 0x08123456/);
  rmSync(t, { recursive: true, force: true });
});
test('a stale allowlist entry fails it', () => {
  const t = mkdtempSync(join(tmpdir(), 'guard-'));
  for (const d of ['lua/lib', 'harness', 'tools']) cpSync(join(root, d), join(t, d), { recursive: true });
  cpSync(join(root, 'lua/coop_main.lua'), join(t, 'lua/coop_main.lua'));
  appendFileSync(join(t, 'tools/address-allowlist.txt'), 'lua/lib/strings.lua|0x08999999|test\n');
  assert.equal(guard(t).length, 1);
  rmSync(t, { recursive: true, force: true });
});
