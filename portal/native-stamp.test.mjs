// SPDX-License-Identifier: GPL-3.0-or-later

// portal/native-stamp.sh: a release refuses a native library that was not built from the C++ in this checkout. No Godot, no build.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { appendFileSync, cpSync, existsSync, lstatSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const PORTAL = dirname(fileURLToPath(import.meta.url));
const LIBS = { linux: 'libmgba_godot.linux.template_release.x86_64.so', windows: 'libmgba_godot.windows.template_release.x86_64.dll', android: 'libmgba_godot.android.template_release.arm64.so' };
const MAC = 'libmgba_godot.macos.template_release.arm64.dylib';

test('a library is accepted only when it was built from these sources', { skip: process.platform === 'win32' && 'needs sh' }, () => {
  const p = join(mkdtempSync(join(tmpdir(), 'stamp-')), 'portal');
  try {
    mkdirSync(join(p, 'src'), { recursive: true });
    mkdirSync(join(p, 'project', 'bin'), { recursive: true });
    cpSync(join(PORTAL, 'native-stamp.sh'), join(p, 'native-stamp.sh'));
    for (const f of ['CMakeLists.txt', 'build.sh', 'src/core.cpp']) writeFileSync(join(p, f), `${f} 1\n`);
    const run = (...args) => spawnSync('sh', [join(p, 'native-stamp.sh'), ...args], { encoding: 'utf8' });
    for (const [t, f] of Object.entries(LIBS)) writeFileSync(join(p, 'project', 'bin', f), `lib ${t}`);
    assert.equal(run('--check').status, 1, 'libraries nobody stamped');
    for (const t of Object.keys(LIBS)) assert.equal(run('--write', t).status, 0);
    assert.equal(run('--check').status, 0, 'all three built from these sources');
    assert.equal(run('--check', 'macos').status, 1, 'macOS is checked only on request');
    assert.equal(run('--write', 'macos').status, 1, 'no library to stamp');
    const mac = join(p, 'project', 'bin', MAC);
    assert.ok(!existsSync(`${mac}.stamp`));
    writeFileSync(mac, 'macOS library');
    assert.equal(run('--write', 'macos').status, 0);
    assert.equal(run('--check', 'macos').status, 0);
    appendFileSync(mac, 'changed');
    const stale = run('--check', 'macos');
    assert.equal(stale.status, 1);
    assert.match(stale.stderr, /the macos library .*run sh portal\/build\.sh\n$/);
    assert.equal(run('--check').status, 0, 'an outdated macOS dylib does not change the release check');
    assert.equal(run('--write', 'macos').status, 0);
    writeFileSync(join(p, 'project', 'bin', LIBS.linux), 'an older library copied over');
    const swapped = run('--check');
    assert.equal(swapped.status, 1);
    assert.match(swapped.stderr, /the linux library .*build-linux-portable/);
    assert.doesNotMatch(swapped.stderr, /windows|android/);
    run('--write', 'linux');
    appendFileSync(join(p, 'src/core.cpp'), 'a new function\n');
    assert.equal(run('--check', 'macos').status, 1);
    assert.equal(run('--check').stderr.trim().split('\n').length, 3, 'the C++ changed: all three are old');
  } finally { rmSync(resolve(p, '..'), { recursive: true, force: true }); }
});

test('stamp operations refuse symlinks without writing through them', { skip: process.platform === 'win32' && 'needs sh' }, (t) => {
  const p = mkdtempSync(join(tmpdir(), 'stamp links '));
  t.after(() => rmSync(p, { recursive: true, force: true }));
  const bin = join(p, 'bin');
  const lib = join(bin, MAC);
  const stamp = `${lib}.stamp`;
  mkdirSync(bin);
  writeFileSync(lib, 'library');
  const run = (action, dir = bin) => spawnSync('/bin/sh', [join(PORTAL, 'native-stamp.sh'), action, 'macos'], {
    env: { ...process.env, NATIVE_STAMP_BIN: dir }, encoding: 'utf8'
  });
  assert.equal(run('--write').status, 0);
  const original = readFileSync(stamp, 'utf8');
  const alias = join(p, 'alias');
  symlinkSync(bin, alias);
  for (const action of ['--check', '--write']) assert.equal(run(action, `${alias}/`).status, 1);
  for (const path of [stamp, lib]) {
    const data = readFileSync(path, 'utf8');
    const target = join(p, 'witness');
    rmSync(path);
    symlinkSync(target, path);
    assert.equal(run('--write').status, 1);
    assert.ok(!existsSync(target));
    writeFileSync(target, data);
    assert.equal(run('--check').status, 1, 'even a matching symlink is untrusted');
    writeFileSync(target, 'untouched');
    assert.equal(run('--write').status, 1);
    assert.ok(lstatSync(path).isSymbolicLink());
    assert.equal(readFileSync(target, 'utf8'), 'untouched');
    rmSync(target);
    rmSync(path);
    writeFileSync(path, data);
  }
  assert.equal(readFileSync(stamp, 'utf8'), original);
  assert.deepEqual(readdirSync(bin).sort(), [MAC, `${MAC}.stamp`]);
});

test('shasum keeps the legacy stamp bytes and hash failures cannot stamp a library', { skip: process.platform === 'win32' && 'needs sh' }, (t) => {
  const p = mkdtempSync(join(tmpdir(), 'mac stamp '));
  t.after(() => rmSync(p, { recursive: true, force: true }));
  const tools = join(p, 'tools');
  mkdirSync(tools);
  mkdirSync(join(p, 'src'));
  cpSync(join(PORTAL, 'native-stamp.sh'), join(p, 'native-stamp.sh'));
  for (const tool of ['dirname', 'find', 'sort', 'cat', 'mktemp', 'mv', 'rm']) {
    const found = spawnSync('/bin/sh', ['-c', `command -v ${tool}`], { encoding: 'utf8' });
    assert.equal(found.status, 0);
    symlinkSync(found.stdout.trim(), join(tools, tool));
  }
  symlinkSync(process.execPath, join(tools, 'node'));
  writeFileSync(join(tools, 'shasum'), `#!/bin/sh
test "$*" = "-a 256" || exit 2
node -e 'const bytes = require("node:fs").readFileSync(0);
console.log(require("node:crypto").createHash("sha256").update(bytes).digest("hex"), " -");
if (bytes.toString() === process.env.FAIL_HASH) process.exitCode = 7;'
`, { mode: 0o755 });
  const sha = (s) => createHash('sha256').update(s).digest('hex');
  const files = ['CMakeLists.txt', 'build.sh', 'src/core file.cpp'];
  for (const f of files) writeFileSync(join(p, f), f);
  writeFileSync(join(p, MAC), 'library');
  const stamp = join(p, `${MAC}.stamp`);
  const run = (action, fail = '') => spawnSync('/bin/sh', [join(p, 'native-stamp.sh'), action, 'macos'], {
    env: { PATH: tools, NATIVE_STAMP_BIN: p, FAIL_HASH: fail }, encoding: 'utf8'
  });
  const records = files.map((f) => `${sha(f)}  ${f}\n`).join('');
  for (const fail of [files[0], records, 'library']) {
    const result = run('--write', fail);
    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stderr, /SHA-256 calculation failed/);
    assert.ok(!existsSync(stamp));
  }
  assert.equal(run('--write').status, 0);
  assert.equal(readFileSync(stamp, 'utf8'), `${sha(records)} ${sha('library')}\n`);
  assert.equal(run('--check').status, 0);
  assert.equal(run('--check', 'library').status, 1);
  const witness = `${stamp}.XXXXXX`;
  writeFileSync(witness, 'untouched');
  const before = readdirSync(p).sort();
  writeFileSync(join(p, MAC), 'replacement');
  rmSync(join(tools, 'mv'));
  writeFileSync(join(tools, 'mv'), '#!/bin/sh\nexit 73\n', { mode: 0o755 });
  assert.equal(run('--write').status, 73);
  assert.deepEqual(readdirSync(p).sort(), before);
  assert.equal(readFileSync(witness, 'utf8'), 'untouched');
  assert.equal(readFileSync(stamp, 'utf8'), `${sha(records)} ${sha('library')}\n`);
  rmSync(join(tools, 'shasum'));
  assert.match(run('--write').stderr, /missing sha256sum or shasum/);
});

test('the build writes the stamp', () => {
  const build = readFileSync(join(PORTAL, 'build.sh'), 'utf8');
  assert.ok(build.indexOf('native-stamp.sh" --write "$TARGET"') > build.indexOf('--target mgba_godot'));
});

const RELEASE = join(PORTAL, 'release.sh');
test('the release checks the stamp before it builds', { skip: existsSync(RELEASE) ? false : 'no release script in this tree' }, () => {
  const release = readFileSync(RELEASE, 'utf8');
  const at = release.indexOf('native-stamp.sh" --check');
  assert.ok(at > 0 && at < release.indexOf('build_target android'));
});
