// SPDX-License-Identifier: GPL-3.0-or-later

// portal/native-stamp.sh: a release refuses a native library that was not built from the C++ in this checkout. No Godot, no build.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { appendFileSync, cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const PORTAL = dirname(fileURLToPath(import.meta.url));
const LIBS = { linux: 'libmgba_godot.linux.template_release.x86_64.so', windows: 'libmgba_godot.windows.template_release.x86_64.dll', android: 'libmgba_godot.android.template_release.arm64.so' };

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
    writeFileSync(join(p, 'project', 'bin', LIBS.linux), 'an older library copied over');
    const swapped = run('--check');
    assert.equal(swapped.status, 1);
    assert.match(swapped.stderr, /the linux library .*build-linux-portable/);
    assert.doesNotMatch(swapped.stderr, /windows|android/);
    run('--write', 'linux');
    appendFileSync(join(p, 'src/core.cpp'), 'a new function\n');
    assert.equal(run('--check').stderr.trim().split('\n').length, 3, 'the C++ changed: all three are old');
  } finally { rmSync(resolve(p, '..'), { recursive: true, force: true }); }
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
