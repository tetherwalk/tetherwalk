// SPDX-License-Identifier: GPL-3.0-or-later

// The engine error guard of check.mjs (engine-errors.mjs): an unlisted engine line is reported, a listed one only for its check.
import test from 'node:test';
import assert from 'node:assert/strict';
import { unexpected } from './engine-errors.mjs';

test('an unexpected engine line is reported, the listed ones are not', () => {
  const lost = 'ERROR: Parent node is busy setting up children, `add_child()` failed.';
  assert.deepEqual(unexpected('res://tests/check_lobby.gd', `LOBBY a=ok\n${lost}\n   at: add_child (scene/main/node.cpp:1)`), [lost]);
  assert.deepEqual(unexpected('res://tests/check_lobby.gd', 'SCRIPT ERROR: Invalid call.'), ['SCRIPT ERROR: Invalid call.']);
  assert.deepEqual(unexpected('res://tests/check_lobby.gd', 'WARNING: 4 ObjectDB instances were leaked at exit.\nWARNING: 1 ObjectDB instance was leaked at exit.\nERROR: 1 resources still in use at exit (run with --verbose for details).'), []);
  const junk = 'ERROR: Parse JSON failed. Error at line 0: Expected key';
  assert.deepEqual(unexpected('res://tests/ui/check_ui_extras_achievements.gd', junk), []);
  assert.deepEqual(unexpected('res://tests/check_lobby.gd', junk), [junk]);
});
