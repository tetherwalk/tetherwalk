// SPDX-License-Identifier: GPL-3.0-or-later

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cpSync, mkdtempSync, appendFileSync, rmSync, mkdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { guard, scan } from './colour-guard.mjs';

const root = join(import.meta.dirname, '..');
function copy() {
  const t = mkdtempSync(join(tmpdir(), 'colour-guard-'));
  mkdirSync(join(t, 'portal'), { recursive: true });
  cpSync(join(root, 'portal/project'), join(t, 'portal/project'), { recursive: true, filter: (s) => !/\.(png|ogg|wav|import|uid)$|\/\.godot/.test(s) });
  cpSync(join(root, 'tools'), join(t, 'tools'), { recursive: true });
  return t;
}
test('the tree passes the guard', () => { assert.deepEqual(guard(root), []); });
test('what counts as a literal', () => {
  const hit = (s) => scan(s).length;
  assert.equal(hit('var a := Color(0.1, 0.2, 0.3)'), 1);
  assert.equal(hit('var a := Color("ffd24a")'), 1);
  assert.equal(hit('var a := Color.WHITE'), 1);
  assert.equal(hit('x.add_theme_font_size_override("font_size", 16)'), 1);
  assert.equal(hit('var a := Color(p.bg, 0.5)'), 0); // derived from a token
  assert.equal(hit('var a := 1 # Color(0, 0, 0) in a comment'), 0);
});
test('a planted colour literal fails it', () => {
  const t = copy();
  appendFileSync(join(t, 'portal/project/saves_screen.gd'), '\nvar planted := Color(0.1, 0.2, 0.3)\n');
  const e = guard(t);
  assert.equal(e.length, 1); assert.match(e[0], /saves_screen\.gd:\d+: Color\(0\.1, 0\.2, 0\.3\)/);
  rmSync(t, { recursive: true, force: true });
});
test('a planted font-size override fails it', () => {
  const t = copy();
  appendFileSync(join(t, 'portal/project/saves_screen.gd'), '\nfunc planted(l):\n\tl.add_theme_font_size_override("font_size", 12)\n');
  const e = guard(t);
  assert.equal(e.length, 1); assert.match(e[0], /add_theme_font_size_override/);
  rmSync(t, { recursive: true, force: true });
});
test('a stale allowlist entry fails it', () => {
  const t = copy();
  appendFileSync(join(t, 'tools/colour-allowlist.txt'), 'portal/project/saves_screen.gd|Color(9, 9, 9)|test\n');
  assert.equal(guard(t).length, 1);
  rmSync(t, { recursive: true, force: true });
});
