// SPDX-License-Identifier: GPL-3.0-or-later

import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';
import { readBundle, writeZip, sha1, slotOfPath, bundleSlots, defaultSlot, pickState, checkpointEntries, run, findBase } from '../tools/report-load.mjs';
import { readConf } from '../tools/local-paths.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const scratch = scratchEnv('g6');
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';

test('G6 bundle: FORMAT 3 round trip, conflicts, FORMAT 2 compatibility, carry, D40, D41', { skip, timeout: 120000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_slot_bundle.gd'], { encoding: 'utf8', timeout: 100000, windowsHide: true, env: scratch.env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('G6 '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2000));
  assert.ok(lines.length > 50, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-1500));
  assert.equal(r.status, 0, text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('G6 done (0 failed)')), lines.slice(-3).join('\n'));
});

// ---- tools/report-load.mjs over a FORMAT 3 bundle (built here, no Godot)

const EMERALD = 'f3ae088181bf583e55daf962a92bb46f4f1d07b7';
const tmp = mkdtempSync(join(tmpdir(), 'g6-bundle-'));
test.after(() => rmSync(tmp, { recursive: true, force: true }));

function fakeSav(k) {
  const b = Buffer.alloc(131072);
  for (let i = 0; i < b.length; i++) b[i] = (i * 5 + k) & 0xff;
  b.writeUInt32LE(0x08012025, 0xff8);
  return b;
}

// slots 1 (together, a save), 2 (alone, a checkpoint), 4 (alone, a save and a checkpoint); the player was in slot 4
function bundle3({ format = 3, slot = 4 } = {}) {
  const files = {
    [`saves/${EMERALD}.sav`]: fakeSav(1),
    [`saves/${EMERALD}.s4.sav`]: fakeSav(4),
    [`checkpoints/${EMERALD}.solo/index.json`]: JSON.stringify({ v: 1, pairs: {}, solo: [{ id: 'solo-2', t: 1790000002, zone: 'Route 101', n: 1 }] }),
    [`checkpoints/${EMERALD}.solo/solo-2.ss`]: 'state of slot two',
    [`checkpoints/${EMERALD}.s4/index.json`]: JSON.stringify({ v: 1, pairs: {}, solo: [{ id: 'solo-4', t: 1790000004, zone: 'Route 104', n: 1 }] }),
    [`checkpoints/${EMERALD}.s4/solo-4.ss`]: 'state of slot four',
    'portal.cfg': '[personal]\nown_autorun=true\n',
    'crash.txt': 'Build: 41\n',
  };
  if (format >= 3) files[`saves/${EMERALD}.slots.json`] = JSON.stringify({ format: 1, sha1: EMERALD, slots: {
    1: { slot: 1, kind: 'together' }, 2: { slot: 2, kind: 'alone' }, 4: { slot: 4, kind: 'alone', profile: 'mine' } } });
  const list = Object.entries(files).map(([path, v]) => ({ path, sha1: sha1(Buffer.from(v)), bytes: Buffer.from(v).length, ...(slotOfPath(path) ? { slot: slotOfPath(path) } : {}) }));
  const manifest = { format, build: 41, build_hash: 'abc', platform: 'linux', lang: 'es', time: '2026-11-03T12:00:00Z',
    rom: { id: 'BPEE', sha1: EMERALD, base_sha1: EMERALD, hack: null, patch_sha1: null }, slot, partner: { build: 41 }, files: list };
  const p = join(tmp, `b${format}-${slot}.zip`);
  writeFileSync(p, writeZip({ 'manifest.json': JSON.stringify(manifest), ...files }));
  return readBundle(p) && { path: p, ...readBundle(p) };
}

test('G6 report-load: slotOfPath over six slots, the sidecar and the other files', () => {
  const s = 'a'.repeat(40);
  assert.equal(slotOfPath(`saves/${s}.sav`), 1);
  assert.equal(slotOfPath(`saves/${s}.solo.sav`), 2);
  for (const n of [3, 4, 5, 6]) {
    assert.equal(slotOfPath(`saves/${s}.s${n}.sav`), n);
    assert.equal(slotOfPath(`checkpoints/${s}.s${n}/one.ss`), n);
  }
  assert.equal(slotOfPath(`checkpoints/${s}.solo/index.json`), 2);
  assert.equal(slotOfPath(`saves/${s}.slots.json`), 0);
  assert.equal(slotOfPath('portal.cfg'), 0);
  assert.equal(slotOfPath('crash.txt'), 0);
});

test('G6 report-load: a format 3 bundle reads whole and lists its slots', () => {
  const b = bundle3();
  assert.deepEqual(b.problems, []);
  assert.deepEqual(b.extras, []);
  assert.deepEqual(bundleSlots(b).map((x) => [x.slot, x.kind, x.save > 0, x.checkpoints, x.record]),
    [[1, 'together', true, 0, true], [2, 'alone', false, 1, true], [4, 'alone', true, 1, true]]);
  assert.equal(checkpointEntries(b, 4).length, 1);
  assert.equal(checkpointEntries(b, 4)[0].id, 'solo-4');
  assert.equal(checkpointEntries(b).length, 2);
});

test('G6 report-load: the slot a bundle opens, and pickState for any slot 1 to 6', () => {
  const b = bundle3();
  assert.equal(defaultSlot(b), 4);
  assert.equal(defaultSlot(b, true), 1, 'a pair is together-kind: slot 4 is alone, so slot 1');
  const p4 = pickState(b, 4);
  assert.equal(p4.slot, 4);
  assert.equal(p4.entry.id, 'solo-4');
  assert.equal(p4.savPath, `saves/${EMERALD}.s4.sav`);
  assert.equal(pickState(b, 4, { sav: true }).entry, null);
  assert.equal(pickState(b, 2).entry.id, 'solo-2');
  assert.equal(pickState(b, 1).entry, null, 'slot 1 has a save and no checkpoint');
  assert.equal(pickState(b, 1).savPath, `saves/${EMERALD}.sav`);
  assert.throws(() => pickState(b, 5), /slot 5 holds no save and no checkpoint in this format 3 bundle \(slots with files: 1, 2, 4\)/);
  assert.throws(() => pickState(b, 4, { cp: 'solo-2' }), /checkpoint solo-2 is not in slot 4/);
});

test('G6 report-load: a format 2 bundle keeps its old reading (slot 2 = alone, no sidecar)', () => {
  const b = bundle3({ format: 2, slot: 2 });
  assert.equal(defaultSlot(b), 2);
  assert.equal(bundleSlots(b).find((x) => x.slot === 2).kind, 'alone');
  assert.equal(bundleSlots(b).find((x) => x.slot === 4).kind, 'together', 'no record, no rule: together (a format 2 device had no slot 4)');
  assert.equal(defaultSlot(bundle3({ format: 2, slot: 4 })), 1, 'a format 2 bundle never names a slot above 2');
});

const conf = readConf();
const haveRom = !!findBase(EMERALD, conf);
const haveHost = [join(ROOT, '.local', 'bin', 'coophost'), join(ROOT, '.local', 'bin', 'coophost.exe')].some(existsSync);
test('G6 report-load --slot 4 loads slot 4 of a bundle onto the bench', { skip: (!haveRom && 'no Emerald dump on this machine') || (!haveHost && 'the bench host is not built (sh harness/build.sh)'), timeout: 280_000 }, async () => {
  const b = bundle3({ slot: 1 });
  const lines = [];
  const r = await run([b.path, '--slot', '4', '--sav'], (l) => lines.push(l));
  assert.equal(r.players.length, 1, lines.join('\n'));
  assert.match(r.players[0].from, /^slot 4, battery save saves\/[0-9a-f]{40}\.s4\.sav$/, lines.join('\n'));
  assert.ok(!lines.some((l) => /PROBLEM/.test(l)), lines.join('\n'));
  await assert.rejects(() => run([b.path, '--slot', '5', '--sav'], () => {}), /slot 5 holds no save/);
});
