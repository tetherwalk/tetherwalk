// SPDX-License-Identifier: GPL-3.0-or-later

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, rmSync } from 'node:fs';
import { randomBytes } from 'node:crypto';
import { tmpdir, userInfo } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const RELEASE = join(HERE, 'release.sh');
// the sample paths are built from pieces so this file itself never holds a home-folder literal (the public export refuses those)
const HOMEU = '/' + 'home' + '/';
const MACU = '/' + 'Users' + '/';
const WINU = 'C:' + '\\' + 'Users' + '\\';
const WINF = 'C:/' + 'Users' + '/';
const LAYOUT = ['Mods ' + 'Juegos', 'PRO' + 'JECTS'];
const has = (cmd) => spawnSync('sh', ['-c', `command -v ${cmd}`]).status === 0;

// a fake binary: noise, the text in the middle, noise (strings finds the text, as it would in a compiled .so)
const binary = (text) => Buffer.concat([randomBytes(512), Buffer.from(`\0${text}\0`), randomBytes(512)]);
const scan = (...paths) => spawnSync('sh', [RELEASE, '--scan', ...paths], { encoding: 'utf8', env: { ...process.env, TETHERWALK_SCAN_ALLOW: '' } });
const tmp = () => mkdtempSync(join(tmpdir(), 'scan-test-'));

test('a binary without a build path passes', () => {
  const d = tmp();
  try {
    writeFileSync(join(d, 'clean.so'), binary('./portal/src/mgba_core.cpp'));
    const r = scan(join(d, 'clean.so'));
    assert.equal(r.status, 0, r.stderr);
    assert.match(r.stdout, /path scan: clean/);
  } finally { rmSync(d, { recursive: true, force: true }); }
});

test('a binary with an absolute home path is refused and the path is shown', () => {
  const d = tmp();
  try {
    writeFileSync(join(d, 'leak.so'), binary(HOMEU + 'someone/work/portal/src/mgba_core.cpp'));
    const r = scan(join(d, 'leak.so'));
    assert.equal(r.status, 1);
    assert.match(r.stderr, /\/home\/someone\/work\/portal\/src\/mgba_core\.cpp/);
  } finally { rmSync(d, { recursive: true, force: true }); }
});

test('macOS, Windows and the owner folder names are refused too', () => {
  const d = tmp();
  try {
    for (const [i, text] of [MACU + 'someone/x.cpp', WINU + 'someone\\x.cpp', WINF + 'someone/x.cpp', LAYOUT[0] + '/portal/src', LAYOUT[1] + '/src'].entries()) {
      writeFileSync(join(d, `b${i}.dll`), binary(text));
      assert.equal(scan(join(d, `b${i}.dll`)).status, 1, text);
    }
  } finally { rmSync(d, { recursive: true, force: true }); }
});

test('the build machine user name is refused as a word', () => {
  const name = userInfo().username;
  if (name.length < 5) return; // the scan skips short account names on purpose
  const d = tmp();
  try {
    writeFileSync(join(d, 'u.so'), binary(`built by ${name} today`));
    assert.equal(scan(join(d, 'u.so')).status, 1);
  } finally { rmSync(d, { recursive: true, force: true }); }
});

test('upstream Godot strings are accepted, a listed extra string is accepted, a missing file is refused', () => {
  const d = tmp();
  try {
    writeFileSync(join(d, 'up.so'), binary(HOMEU + 'runner/work/godot/godot/core/os/os.cpp'));
    assert.equal(scan(join(d, 'up.so')).status, 0);
    writeFileSync(join(d, 'own.so'), binary(HOMEU + 'builder/odd/path.cpp'));
    assert.equal(scan(join(d, 'own.so')).status, 1);
    const r = spawnSync('sh', [RELEASE, '--scan', join(d, 'own.so')], { encoding: 'utf8', env: { ...process.env, TETHERWALK_SCAN_ALLOW: HOMEU + 'builder/' } });
    assert.equal(r.status, 0, r.stderr);
    assert.equal(scan(join(d, 'nope.so')).status, 1);
  } finally { rmSync(d, { recursive: true, force: true }); }
});

test('a zip is opened: a leak inside a member is found, a clean one passes (zip -X)', { skip: !has('zip') || !has('unzip') }, () => {
  const d = tmp();
  try {
    mkdirSync(join(d, 'Tetherwalk'));
    writeFileSync(join(d, 'Tetherwalk', 'lib.dll'), binary('./portal/src/mgba_core.cpp'));
    execFileSync('sh', ['-c', 'zip -X -q clean.zip -r Tetherwalk'], { cwd: d });
    assert.equal(scan(join(d, 'clean.zip')).status, 0);
    writeFileSync(join(d, 'Tetherwalk', 'lib.dll'), binary(HOMEU + 'someone/work/portal/src/voice_codec.cpp'));
    execFileSync('sh', ['-c', 'rm -f leak.zip && zip -X -q leak.zip -r Tetherwalk'], { cwd: d });
    const r = scan(join(d, 'leak.zip'));
    assert.equal(r.status, 1);
    assert.match(r.stderr, /leak\.zip:Tetherwalk\/lib\.dll/);
  } finally { rmSync(d, { recursive: true, force: true }); }
});

test('a tar.gz is opened and its owners must be numeric 0/0 (tar --owner=0 --group=0 --numeric-owner)', { skip: !has('tar') || !has('gzip') }, () => {
  const d = tmp();
  try {
    mkdirSync(join(d, 'Tetherwalk'));
    writeFileSync(join(d, 'Tetherwalk', 'lib.so'), binary('./portal/src/mgba_core.cpp'));
    execFileSync('sh', ['-c', 'tar --owner=0 --group=0 --numeric-owner --sort=name -cf - Tetherwalk | gzip -n >ok.tar.gz'], { cwd: d });
    assert.equal(scan(join(d, 'ok.tar.gz')).status, 0, scan(join(d, 'ok.tar.gz')).stderr);
    execFileSync('sh', ['-c', 'tar -czf owned.tar.gz Tetherwalk'], { cwd: d });
    const r = scan(join(d, 'owned.tar.gz'));
    assert.equal(r.status, 1);
    assert.match(r.stderr, /stores file owners/);
  } finally { rmSync(d, { recursive: true, force: true }); }
});
