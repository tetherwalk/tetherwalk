// SPDX-License-Identifier: GPL-3.0-or-later
// The library (borders) and the picture filters: store, import limits against hostile files, layout, "off = nothing changes" and the
// screen reached from Settings (check_library.gd); the filters as drawn (check_picture_filters.gd). No ROM needed.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot } from '../harness/lib/platform.mjs';

const GODOT = findGodot();
const PROJECT = join(dirname(fileURLToPath(import.meta.url)), 'project');
const skip = spawnSync(GODOT, ['--version']).status === 0 ? false : 'no Godot';

test('library store, border import, layout and screen', { skip }, () => {
  const dir = mkdtempSync(join(tmpdir(), 'library-'));
  try {
    const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_library.gd'],
      // In English whatever the system speaks: the checks compare the app's English sentences.
      { encoding: 'utf8', timeout: 180000, env: { ...process.env, COOP_PORTAL_LANG: 'en', XDG_DATA_HOME: dir, COOP_PORTAL_CFG: join(dir, 'portal.cfg') } });
    const out = r.stdout + r.stderr;
    const lines = out.split('\n').filter((l) => l.startsWith('LIB '));
    assert.deepEqual(lines.filter((l) => l.includes('=FAIL')), []);
    assert.ok(out.includes('LIB done'), out.slice(-3000));
    assert.deepEqual(out.split('\n').filter((l) => l.includes('SCRIPT ERROR')), []);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

const here = dirname(fileURLToPath(import.meta.url));
const read = (...p) => readFileSync(join(here, ...p), 'utf8');

test('every screen filter is offered with its words in docs/settings.md, and every outside one is credited', () => {
  const row = read('..', 'docs', 'settings.md').split('\n').find((l) => l.startsWith('| Screen filter | `video/screen_filter` |'));
  const list = /"id": "screen_filter"[\s\S]*?"values": \[([\s\S]*?)\]\},/.exec(read('project', 'video_prefs.gd'))[1];
  const labels = [...list.matchAll(/\["(\w+)", "([^"]+)"\]/g)].filter(([, id]) => id !== 'none');
  assert.equal(labels.length, 7);
  for (const [, id, label] of labels) {
    // the words before a bracket: "Smooth curves (needs a faster device)" is "smooth curves" in the guide
    assert.ok(row.toLowerCase().includes(label.split(' (')[0].toLowerCase()), `${id}: "${label}" is not in the row of docs/settings.md`);
  }
  const notice = read('NOTICE.txt'), exp = read('export.sh');
  for (const [file, licence] of [['picture_filter_outlines.gdshader', 'SameBoy-LICENSE-Expat.txt'], ['picture_filter_curves.gdshader', 'xBR-LICENSE-MIT.txt']]) {
    assert.ok(read('project', file).includes('Copyright'), `${file} keeps its authors`);
    assert.ok(notice.includes(file) && notice.includes(`licenses/${licence}`), `NOTICE.txt credits ${file}`);
    assert.ok(read('licenses', licence).includes('Permission is hereby granted'), licence);
    assert.ok(exp.includes(`cp "$P/licenses/${licence}"`), `${licence} is shipped`);
  }
});

// A virtual screen: nothing shows on a display
const virtual = process.platform === 'linux' && spawnSync('xvfb-run', ['--help']).status === 0;

test('the screen filters as drawn, and one a device cannot run', { skip: skip || (virtual ? false : 'no xvfb-run') }, () => {
  const dir = mkdtempSync(join(tmpdir(), 'filters-'));
  try {
    const r = spawnSync('xvfb-run', ['-a', '-s', '-screen 0 1920x1200x24', GODOT, '--path', PROJECT, '--script', 'res://tests/check_picture_filters.gd',
      '--display-driver', 'x11', '--rendering-driver', 'opengl3', '--audio-driver', 'Dummy'],
    { encoding: 'utf8', timeout: 180000, env: { ...process.env, XDG_DATA_HOME: dir, COOP_PORTAL_CFG: join(dir, 'portal.cfg') } });
    const out = r.stdout + r.stderr;
    assert.deepEqual(out.split('\n').filter((l) => l.startsWith('PIC ') && l.includes('=FAIL')), []);
    assert.ok(out.includes('PIC done'), out.slice(-3000));
    assert.deepEqual(out.split('\n').filter((l) => l.includes('SCRIPT ERROR') || l.includes('SHADER ERROR')), []);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
