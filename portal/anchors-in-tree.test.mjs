// SPDX-License-Identifier: GPL-3.0-or-later

// set_anchors_preset() keeps the place a control has now. Called on a control that is already in the tree (in its own _ready, or
// after add_child) that place is 0 x 0 at the top left: the pad's keyboard was drawn outside the window that way, and every check
// of its focus passed. There, set_anchors_and_offsets_preset() is the one to call. No Godot needed.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const PROJECT = resolve(dirname(fileURLToPath(import.meta.url)), 'project');

function lateAnchors(source) {
  const found = [];
  let fn = '';
  let added = new Set();
  source.split('\n').forEach((line, i) => {
    const code = line.split('#')[0];
    const start = code.match(/^(?:static )?func (\w+)/);
    if (start) [fn, added] = [start[1], new Set()];
    for (const m of code.matchAll(/add_child\(([\w.]+)[,)]/g)) added.add(m[1]);
    const use = code.match(/(?:([\w.]+)\.)?\bset_anchors_preset\(/);
    if (use && (use[1] ? added.has(use[1]) : /^_(ready|enter_tree)$/.test(fn))) found.push(i + 1);
  });
  return found;
}

test('the rule sees both ways of getting it wrong, and leaves the right ones', () => {
  assert.deepEqual(lateAnchors('func _ready() -> void:\n\tset_anchors_preset(X)'), [2]);
  assert.deepEqual(lateAnchors('func a():\n\tadd_child(box)\n\tbox.set_anchors_preset(X)'), [3]);
  assert.deepEqual(lateAnchors('func _init():\n\tset_anchors_preset(X)\nfunc a():\n\tbox.set_anchors_preset(X)\n\tadd_child(box)\nfunc b():\n\tbox.set_anchors_and_offsets_preset(X)'), []);
});

test('no control of the app is anchored after it entered the tree', () => {
  const found = [];
  for (const name of readdirSync(PROJECT, { recursive: true })) {
    if (!name.endsWith('.gd') || name.startsWith('tests')) continue;
    for (const line of lateAnchors(readFileSync(join(PROJECT, name), 'utf8'))) found.push(`${name}:${line}`);
  }
  assert.deepEqual(found, []);
});
