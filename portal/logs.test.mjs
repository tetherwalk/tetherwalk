// SPDX-License-Identifier: GPL-3.0-or-later

import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { mainSource } from './main_source.mjs';

const PROJECT = join(resolve(dirname(fileURLToPath(import.meta.url)), '..'), 'portal', 'project');

test('the engine keeps about 20 log files (one per session, none rotated within a session)', () => {
  const m = /^file_logging\/max_log_files=(\d+)$/m.exec(readFileSync(join(PROJECT, 'project.godot'), 'utf8'));
  assert.ok(m, 'max_log_files is set');
  assert.ok(Number(m[1]) >= 20, `max_log_files=${m[1]}`);
});

test('the slot migration does not list a saves folder that does not exist', () => {
  // main.gd only delegates to the ROM controller (screens/rom_screen.gd), which holds the body: take the last definition
  const main = mainSource();
  const body = main.slice(main.lastIndexOf('func _migrate_slots()'));
  const guard = body.search(/dir_exists_absolute\([\w.]*saves_dir\)/);
  const list = body.search(/DirAccess\.get_files_at\([\w.]*saves_dir\)/);
  assert.ok(guard > 0 && list > guard, 'the folder is checked before it is listed');
});
