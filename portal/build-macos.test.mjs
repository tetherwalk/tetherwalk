// SPDX-License-Identifier: GPL-3.0-or-later

// Run a copy of build.sh on synthetic archives with an isolated PATH: no SDK, network, compiler or user cache.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, realpathSync, rmSync, symlinkSync, utimesSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const opts = { skip: process.platform === 'win32' && 'needs POSIX sh' };
const dylib = 'libmgba_godot.macos.template_release.arm64.dylib';
const treeFor = (root, dir) => join(root, 'by-clone', createHash('sha256').update(realpathSync(dir)).digest('hex'));
const syntheticHash = createHash('sha256').update('synthetic archive').digest('hex');
const script = readFileSync(new URL('build.sh', import.meta.url), 'utf8').replace(/_SHA256=[a-f0-9]{64}/g, `_SHA256=${syntheticHash}`);

function fixture(t) {
  const home = mkdtempSync(join(tmpdir(), 'mac preflight '));
  t.after(() => rmSync(home, { recursive: true, force: true }));
  const bin = join(home, 'developer tools');
  const sdk = join(home, 'Mac OS.sdk');
  const root = join(home, 'Library/Caches/coop-portal');
  const trace = join(home, 'commands');
  mkdirSync(bin);
  mkdirSync(sdk);
  function clone(name) {
    const dir = join(home, name);
    mkdirSync(dir);
    writeFileSync(join(dir, 'build.sh'), script);
    for (const f of ['build-lock.sh', 'native-stamp.sh', 'CMakeLists.txt']) copyFileSync(new URL(f, import.meta.url), join(dir, f));
    mkdirSync(join(dir, 'src'));
    writeFileSync(join(dir, 'src/core.cpp'), 'synthetic source');
    return dir;
  }
  const portal = clone('portal one');
  const tree = treeFor(root, portal);
  const build = join(tree, 'build-macos-arm64');
  const deps = join(tree, 'deps');
  for (const tool of ['dirname', 'mkdir', 'python3', 'basename', 'grep', 'mktemp', 'mv', 'tail', 'sed', 'sh', 'ls', 'find', 'sort', 'cat', 'head']) {
    const found = spawnSync('/bin/sh', ['-c', `command -v ${tool}`], { encoding: 'utf8' });
    assert.equal(found.status, 0, `missing test prerequisite: ${tool}`);
    symlinkSync(found.stdout.trim(), join(bin, ['sed', 'mv'].includes(tool) ? `real-${tool}` : tool));
  }
  const stub = (name, body) => writeFileSync(join(bin, name), `#!/bin/sh
set -eu
{ printf '%s' "\${0##*/}"; printf '\\t%s' "$@"; printf '\\n'; } >> "$TRACE"
${body}
`, { mode: 0o755 });
  stub('uname', 'case $1 in -s) echo "${HOST_TEST:-Darwin}" ;; -m) echo "${ARCH:-arm64}" ;; esac');
  stub(
    'xcrun',
    `test "$1 $2" = "--sdk macosx"
case $3 in
  --find) echo "$PATH/$4" ;;
  --show-sdk-path) echo "$TEST_SDK" ;;
  *) exit 2 ;;
esac`
  );
  // Only remove extraction fixtures; build-tree cleanup is always log-only.
  stub('rm', `case "\${FAIL:-}" in
  tar|mv)
    test "$1" = -rf; test "$2" = --; test "$#" = 3
    case "$3" in
      "$TEST_DEPS"/mgba-0.10.5.tmp.??????) python3 -IB -c 'import shutil, sys; shutil.rmtree(sys.argv[1])' "$3" ;;
      *) exit 93 ;;
    esac ;;
esac`);
  stub('mv', '[ "\${FAIL:-}" != mv ] || exit 95; exec real-mv "$@"');
  stub('sed', '[ "$1" = -i ] || exec real-sed "$@"');
  stub('curl', 'test "$2" = -o; printf %s "\${DATA:-synthetic archive}" > "$3"');
  const digest = `python3 -IB -c 'import hashlib, sys; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest(), " -")'
exit "\${HASH_RC:-0}"`;
  stub('sha256sum', `test "$#" = 0; ${digest}`);
  stub('shasum', `test "$*" = "-a 256"; ${digest}`);
  stub('tar', `test "$1" = xzf && test "$3" = -C
case "$2" in
  */lua-*) mkdir -p "$4/src"; for f in lua luac 'test file'; do : > "$4/src/$f.c"; done ;;
  */mgba-*) echo original > "$4/CMakeLists.txt" ;;
esac
[ "\${FAIL:-}" != tar ] || exit 94`);
  for (const name of ['clang', 'gcc', 'x86_64-w64-mingw32-clang']) stub(name, 'for arg do :; done; echo object > "$arg"');
  for (const name of ['ar', 'llvm-ar']) stub(name, '[ "\${OMIT:-}" = lua ] || echo archive > "$2"');
  for (const name of ['clang++', 'g++', 'ranlib', 'ninja']) stub(name, 'exit 90');
  stub('lipo', 'test "$1" = -archs; echo "\${LIB_ARCH:-arm64}"; exit "\${LIPO_RC:-0}"');
  stub('cmake', `if [ "$1" = --build ]; then
  if [ "\${FAIL:-}" = "$4" ]; then echo "error: failed $4"; exit 91; fi
  if [ "$4" = mgba_godot ]; then
    mkdir -p "$TEST_PORTAL/project/bin"
    if [ "\${OMIT:-}" != "$4" ]; then echo "\${LINK_BYTES:-library}" > "$TEST_PORTAL/project/bin/${dylib}"; fi
    exit 0
  fi
  if [ "\${OMIT:-}" != "$4" ]; then echo archive > "$2/lib$4.a"; fi
  if [ "$4" = mgba ]; then
    mkdir -p "$2/include/mgba"
    echo "\${FLAGS:-#define USE_LUA 1}" > "$2/include/mgba/flags.h"
  fi
else
  while [ "$1" != -B ]; do shift; done
  case "$2" in */ext) if [ "\${HOST_TEST:-Darwin}" != Darwin ]; then echo "extension configure probe"; exit 92; fi ;; esac
  mkdir -p "$2"; : > "$2/build.ninja"
fi`);
  function run(args = [], extra = {}, dir = portal) {
    writeFileSync(trace, '');
    return spawnSync('/bin/sh', [join(dir, 'build.sh'), ...args], {
      cwd: home,
      encoding: 'utf8',
      timeout: 10000,
      env: { HOME: home, PATH: bin, TEST_SDK: sdk, TEST_DEPS: deps, TEST_PORTAL: dir, TRACE: trace, BUILD_LOCK_WAIT: '0', ...extra }
    });
  }
  const calls = (tool) => readFileSync(trace, 'utf8').split('\n').filter((s) => s.startsWith(`${tool}\t`)).map((s) => s.split('\t').slice(1));
  return { home, bin, sdk, root, portal, clone, run, calls, build, deps };
}

test('Darwin rejects Intel/Rosetta, cross targets and unknown flags before creating the cache', opts, (t) => {
  const { root, run } = fixture(t);
  const intel = run(['--clean'], { ARCH: 'x86_64' });
  assert.equal(intel.status, 1);
  assert.match(intel.stderr, /native arm64 .*x86_64.*Intel Macs and Rosetta/);
  for (const target of ['android', 'windows', 'linux']) {
    const result = run([`--${target}`, '--fetch']);
    assert.equal(result.status, 1);
    assert.match(result.stderr, new RegExp(`cross-compiling from macOS to ${target}`));
  }
  assert.equal(run(['--macos']).status, 2);
  assert.ok(!existsSync(root));
});

test('--fetch verifies all six archives, reuses sources and never cleans or compiles', opts, (t) => {
  const { portal, deps, build, run, calls } = fixture(t);
  mkdirSync(join(build, 'lua'), { recursive: true }); // stale tree without .pathmap
  const first = run(['--fetch', '--clean']);
  assert.equal(first.status, 0, first.stderr);
  assert.ok(first.stdout.includes(`sources ready in ${deps}`));
  assert.equal(new Set(calls('curl').map((args) => args[3])).size, 6);
  assert.equal(calls('sha256sum').length, 6);
  assert.equal(calls('tar').length, 6);
  for (const tool of ['rm', 'cmake', 'clang', 'ar', 'shasum']) assert.deepEqual(calls(tool), []);
  assert.deepEqual(readdirSync(portal).sort(), ['CMakeLists.txt', 'build-lock.sh', 'build.sh', 'native-stamp.sh', 'src']);
  const again = run(['--fetch']);
  assert.equal(again.status, 0, again.stderr);
  assert.equal(calls('sha256sum').length, 6);
  for (const tool of ['curl', 'tar', 'rm']) assert.deepEqual(calls(tool), []);
  const stale = run();
  assert.equal(stale.status, 1);
  assert.match(stale.stderr, /missing path maps .*rerun with --clean/);
  assert.deepEqual(calls('rm'), []);
});

test('shasum fallback rejects bad data before extraction; no verifier stops before curl', opts, (t) => {
  const { bin, run, calls } = fixture(t);
  rmSync(join(bin, 'sha256sum'));
  const bad = run(['--fetch'], { DATA: 'wrong bytes' });
  assert.equal(bad.status, 1);
  assert.match(bad.stderr, /SHA-256 of mgba-.* differs/);
  assert.deepEqual(calls('shasum'), [['-a', '256']]);
  assert.deepEqual(calls('tar'), []);
  const retry = run(['--fetch']);
  assert.equal(retry.status, 0, retry.stderr);
  assert.equal(calls('curl').length, 6);
  assert.equal(calls('shasum').length, 7); // invalid cached archive, then six good downloads
  rmSync(join(bin, 'shasum'));
  const missing = run(['--fetch']);
  assert.equal(missing.status, 1);
  assert.match(missing.stderr, /missing SHA-256 tool/);
  assert.deepEqual(calls('curl'), []);
});

test('hash stdin ignores newlines in paths and a correct digest cannot override a failed command', opts, (t) => {
  const { home, bin, run, calls } = fixture(t);
  const cache = { COOP_PORTAL_CACHE: join(home, 'cache\nwith spaces') };
  for (const tool of ['sha256sum', 'shasum']) {
    const failed = run(['--fetch'], { ...cache, HASH_RC: '7' });
    assert.notEqual(failed.status, 0);
    assert.match(failed.stderr, /cannot calculate SHA-256/);
    assert.equal(calls(tool).length, 1);
    assert.deepEqual(calls('tar'), []);
    assert.equal(calls('curl').length, tool === 'sha256sum' ? 1 : 0);
    if (tool === 'sha256sum') rmSync(join(bin, tool));
  }
  const ok = run(['--fetch'], cache);
  assert.equal(ok.status, 0, ok.stderr);
  assert.equal(calls('shasum').length, 6);
});

test('failed tar and mv attempts clean only their own temporary directory and retain the original status', opts, (t) => {
  const { deps, run, calls } = fixture(t);
  const foreign = 'mgba-0.10.5.tmp.XXXXXX';
  mkdirSync(join(deps, foreign), { recursive: true });
  writeFileSync(join(deps, foreign, 'keep'), 'untouched');
  for (const step of ['tar', 'mv', 'tar', 'mv']) {
    const result = run(['--fetch'], { FAIL: step });
    assert.equal(result.status, step === 'tar' ? 94 : 95, result.stderr);
    assert.deepEqual(calls('rm'), [['-rf', '--', calls('tar')[0][3]]]);
    assert.deepEqual(readdirSync(deps).sort(), ['mgba-0.10.5.tar.gz', foreign]);
    assert.equal(readFileSync(join(deps, foreign, 'keep'), 'utf8'), 'untouched');
  }
  const retry = run(['--fetch']);
  assert.equal(retry.status, 0, retry.stderr);
  assert.deepEqual(calls('rm'), []);
});

test('the default lock never follows a cache root symlink, but parent aliases work', opts, (t) => {
  const { home, run, calls } = fixture(t);
  const target = join(home, 'outside');
  const link = join(home, 'alias');
  symlinkSync(target, link);
  for (const suffix of ['', '/', '/.', '\n']) {
    if (suffix === '/') mkdirSync(target);
    const result = run(['--fetch'], { COOP_PORTAL_CACHE: link + suffix });
    assert.equal(result.status, 1, result.stderr);
    if (suffix === '\n') {
      assert.ok(!existsSync(link + suffix));
      assert.match(result.stderr, /trailing newline/);
    }
    assert.match(result.stderr, /unusable macOS cache directory/);
    assert.deepEqual(calls('curl'), []);
    if (suffix) assert.deepEqual(readdirSync(target), [], 'the symlink target must not receive build.lock');
    else assert.ok(!existsSync(target));
  }
  const valid = run(['--fetch'], { COOP_PORTAL_CACHE: join(link, 'cache') });
  assert.equal(valid.status, 0, valid.stderr);
  assert.ok(existsSync(join(target, 'cache', 'build.lock')));
});

test('macOS refuses symlinked cache trees and archive destinations before writing through them', opts, (t) => {
  const { home, deps, build, run, calls } = fixture(t);
  const outside = join(home, 'unrelated');
  mkdirSync(outside);
  mkdirSync(deps, { recursive: true });
  symlinkSync(outside, build);
  assert.match(run(['--clean']).stderr, /unusable macOS cache directory/);
  assert.deepEqual(calls('rm'), []);
  rmSync(build);
  const archive = join(deps, 'mgba-0.10.5.tar.gz');
  symlinkSync(join(outside, 'file'), archive);
  assert.match(run(['--fetch']).stderr, /refusing symlink/);
  assert.deepEqual(calls('curl'), []);
  rmSync(archive);
  mkdirSync(build);
  symlinkSync(outside, join(build, 'lua'));
  assert.match(run(['--clean']).stderr, /refusing symlink/);
  assert.deepEqual(calls('rm'), []);
  assert.deepEqual(readdirSync(outside), []);
});

test('a custom lock does not hide an unusable clone cache', opts, (t) => {
  const { home, root, run } = fixture(t);
  const lock = join(home, 'custom lock');
  mkdirSync(root, { recursive: true });
  writeFileSync(join(root, 'by-clone'), 'not a directory');
  const result = run(['--clean'], { BUILD_LOCK_FILE: lock });
  assert.equal(result.status, 1, result.stderr);
  assert.match(result.stderr, /unusable macOS cache directory: .*by-clone/);
  assert.ok(existsSync(lock));
  assert.deepEqual(readdirSync(root), ['by-clone']);
});

test('a custom lock cannot hide a dangling by-clone link or a non-directory cache ancestor', opts, (t) => {
  const { home, root, run, calls } = fixture(t);
  const lock = join(home, 'custom lock');
  const file = join(home, 'regular file');
  const missing = join(home, 'missing target');
  mkdirSync(root, { recursive: true });
  symlinkSync(missing, join(root, 'by-clone'));
  writeFileSync(file, '');
  for (const cache of [root, join(file, 'parent', 'cache')]) {
    const result = run([], { BUILD_LOCK_FILE: lock, COOP_PORTAL_CACHE: cache });
    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stderr, /unusable macOS cache directory: /);
    assert.deepEqual(calls('curl'), []);
  }
  assert.ok(!existsSync(missing));
  assert.deepEqual(readdirSync(root), ['by-clone']);
});

test('a missing cache only needs a writable, searchable ancestor and is not created by preflight', opts, (t) => {
  const { home, root, bin, run, calls } = fixture(t);
  const lock = join(home, 'custom lock');
  rmSync(join(bin, 'xcrun'));
  const result = run([], { BUILD_LOCK_FILE: lock });
  assert.match(result.stderr, /missing tool: xcrun/);
  assert.ok(!existsSync(join(home, 'Library')));
  if (process.getuid() !== 0) {
    mkdirSync(join(home, 'Library'), { mode: 0o500 });
    const denied = run([], { BUILD_LOCK_FILE: lock });
    assert.match(denied.stderr, /unusable macOS cache directory: /);
    assert.deepEqual(calls('curl'), []);
    assert.ok(!existsSync(root));
  }
});

test('the physical clone selects the cache tree, even through an alias', opts, (t) => {
  const { home, root, portal, clone, run } = fixture(t);
  const cache = join(home, 'custom cache');
  const alias = join(home, 'alias');
  symlinkSync(portal, alias);
  for (const dir of [portal, alias, clone('portal two')]) {
    const result = run(['--fetch'], { COOP_PORTAL_CACHE: cache }, dir);
    assert.equal(result.status, 0, result.stderr);
    assert.ok(result.stdout.includes(join(treeFor(cache, dir), 'deps')));
  }
  assert.equal(readdirSync(join(cache, 'by-clone')).length, 2);
  assert.ok(existsSync(join(cache, 'build.lock')));
  assert.ok(!existsSync(root));
});

test('missing SDK, invalid Apple executable or missing prerequisite fails the preflight', opts, (t) => {
  const { home, bin, run, calls } = fixture(t);
  assert.match(run([], { TEST_SDK: join(home, 'missing') }).stderr, /cannot find the macOS SDK/);
  rmSync(join(bin, 'ranlib'));
  mkdirSync(join(bin, 'ranlib'));
  assert.match(run().stderr, /cannot find executable ranlib/);
  for (const name of ['curl', 'ninja', 'cmake', 'xcrun', 'python3']) {
    rmSync(join(bin, name));
    const result = run();
    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stderr, new RegExp(`missing tool: ${name}`));
    assert.deepEqual(calls('cmake'), []);
  }
});

test('macOS builds and stamps the arm64 extension with quoted Apple tools, flags and paths', opts, (t) => {
  const { bin, build, deps, sdk, portal, run, calls } = fixture(t);
  rmSync(join(bin, 'sha256sum')); // use shasum for both archives and the real stamp script
  const result = run(['--clean']);
  assert.equal(result.status, 0, result.stderr);
  const lib = join(portal, 'project/bin', dylib);
  assert.ok(result.stdout.includes(lib));
  assert.deepEqual(calls('lipo'), [['-archs', lib]]);
  assert.match(readFileSync(`${lib}.stamp`, 'utf8'), /^[a-f0-9]{64} [a-f0-9]{64}\n$/);
  const manifest = readFileSync(new URL('project/mgba.gdextension', import.meta.url), 'utf8');
  assert.ok(manifest.split('\n').includes(`macos.arm64 = "res://bin/${dylib}"`));
  assert.deepEqual(calls('rm'), ['opus', 'mgba', 'lua', 'ext'].map((d) => ['-rf', join(build, d)]));
  assert.equal(calls('clang').length, 1, 'lua.c and luac.c were excluded');
  const [cc] = calls('clang');
  assert.deepEqual(cc.slice(0, 5), ['-arch', 'arm64', '-isysroot', sdk, '-fPIC']);
  assert.ok(cc.includes(`-ffile-prefix-map=${deps}=deps`));
  assert.ok(cc.includes(`-fdebug-prefix-map=${sdk}=sdk`));
  const obj = join(build, 'lua/test file.o');
  assert.deepEqual(cc.slice(-4), ['-c', join(deps, 'lua-5.4.7/src/test file.c'), '-o', obj]);
  const lua = join(build, 'lua/liblua54.a');
  assert.deepEqual(calls('ar'), [['rcs', lua, obj]]);
  const cmake = calls('cmake');
  assert.equal(cmake.length, 6, 'configure and build Opus, mGBA and the extension');
  for (const [i, name] of ['opus', 'mgba', 'ext'].entries()) {
    const config = cmake[2 * i];
    assert.deepEqual(cmake[2 * i + 1], ['--build', join(build, name), '--target', name === 'ext' ? 'mgba_godot' : name]);
    assert.equal(config[config.indexOf('-B') + 1], join(build, name));
    assert.equal(config[config.indexOf('-G') + 1], 'Ninja');
    for (const [key, exe] of Object.entries({ C_COMPILER: 'clang', CXX_COMPILER: 'clang++', AR: 'ar', RANLIB: 'ranlib' })) {
      assert.ok(config.includes(`-DCMAKE_${key}=${bin}/${exe}`));
    }
    assert.ok(config.includes('-DCMAKE_OSX_ARCHITECTURES=arm64'));
    assert.ok(config.includes(`-DCMAKE_OSX_SYSROOT=${sdk}`));
    for (const lang of ['C', 'CXX']) {
      const flags = config.find((arg) => arg.startsWith(`-DCMAKE_${lang}_FLAGS=`));
      assert.ok(flags.includes(`-ffile-prefix-map=${deps.replaceAll(' ', '\\ ')}=deps`));
    }
  }
  assert.ok(cmake[2].includes(`-DLUA_LIBRARY=${lua}`));
  assert.ok(cmake[2].includes('-DUSE_LUA=ON'));
  assert.equal(cmake[4][cmake[4].indexOf('-S') + 1], portal);
  assert.ok(cmake[4].includes('-DGODOTCPP_TARGET=template_release'));
  assert.ok(cmake[4].includes(`-DLUA_LIB=${lua}`));
  assert.ok(cmake[4].includes(`-DOPUS_LIB=${join(build, 'opus/libopus.a')}`));
  assert.ok(cmake[4].includes(`-DMGBA_BUILD=${join(build, 'mgba')}`));
  assert.ok(cmake[4].includes('-DCMAKE_SHARED_LINKER_FLAGS='));
  assert.doesNotMatch(cmake.flat().join(' '), /--build-id/);
  assert.ok(!calls('sed').some(([flag]) => flag === '-i'));
  assert.equal(readFileSync(join(deps, 'mgba-0.10.5/CMakeLists.txt'), 'utf8'), 'original\n');
  writeFileSync(join(build, 'ext/CMakeCache.txt'), 'CMAKE_C_FLAGS:STRING=-ffile-prefix-map=old=home\n');
  const stale = run();
  assert.equal(stale.status, 1);
  assert.match(stale.stderr, /missing OPUS_LIB .*rerun with --clean/);
  assert.deepEqual(calls('rm'), []);
});

test('a no-op build cannot bless an unproven replacement even with a newer mtime and arm64 architecture', opts, (t) => {
  const { portal, run, calls } = fixture(t);
  const lib = join(portal, 'project/bin', dylib);
  const stamp = `${lib}.stamp`;
  const noLink = { OMIT: 'mgba_godot', LIB_ARCH: 'arm64' };
  assert.equal(run().status, 0);
  const first = readFileSync(stamp, 'utf8');
  writeFileSync(join(portal, 'build.sh'), `${script}\n# comment only\n`);
  assert.equal(run([], noLink).status, 0);
  const updated = readFileSync(stamp, 'utf8');
  assert.notEqual(updated, first);
  assert.equal(updated.split(' ')[1], first.split(' ')[1]);
  writeFileSync(join(portal, 'src/core.cpp'), 'updated source');
  assert.equal(run([], { LINK_BYTES: 'rebuilt' }).status, 0);
  const good = readFileSync(stamp, 'utf8');
  assert.ok(good.endsWith(` ${createHash('sha256').update('rebuilt\n').digest('hex')}\n`));
  writeFileSync(lib, 'older arm64 library');
  const future = new Date(Date.now() + 60000);
  utimesSync(lib, future, future);
  for (const proof of [good, 'invalid\n', null]) {
    if (proof === null) rmSync(stamp);
    else writeFileSync(stamp, proof);
    const result = run([], noLink);
    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stderr, /move .*aside.*rebuild/i);
    assert.ok(!calls('cmake').some((args) => args.includes('mgba_godot')));
    assert.equal(readFileSync(lib, 'utf8'), 'older arm64 library');
    assert.equal(existsSync(stamp) ? readFileSync(stamp, 'utf8') : null, proof);
  }
  rmSync(lib);
  assert.equal(run().status, 0, 'moving the unknown library aside allows a new link');
});

test('macOS refuses linked outputs before invoking the linker', opts, (t) => {
  const { home, portal, run, calls } = fixture(t);
  const bin = join(portal, 'project/bin');
  const lib = join(bin, dylib);
  const outside = join(home, 'outside');
  mkdirSync(join(portal, 'project'));
  mkdirSync(outside);
  for (const path of [bin, lib, `${lib}.stamp`]) {
    symlinkSync(path === bin ? outside : join(outside, 'missing'), path);
    const result = run();
    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stderr, /symlink/);
    assert.ok(!calls('cmake').some((args) => args.includes('mgba_godot')));
    assert.deepEqual(readdirSync(outside), []);
    rmSync(path);
    if (path === bin) mkdirSync(bin);
  }
});

test('a failed build, missing library, wrong architecture or missing USE_LUA never produces a stamp', opts, (t) => {
  const { portal, run, calls } = fixture(t);
  for (const [extra, expected] of [
    [{ OMIT: 'lua' }, /missing or empty .*liblua54\.a/],
    [{ FAIL: 'opus' }, /failed opus/],
    [{ OMIT: 'opus' }, /missing or empty .*libopus\.a/],
    [{ OMIT: 'mgba' }, /missing or empty .*libmgba\.a/],
    [{ FLAGS: '#undef USE_LUA' }, /configured without Lua/],
    [{ FLAGS: '#define USE_LUA 0' }, /configured without Lua/],
    [{ FAIL: 'mgba_godot' }, /failed mgba_godot/],
    [{ OMIT: 'mgba_godot' }, /missing or invalid arm64 dylib/],
    [{ LIB_ARCH: 'x86_64 arm64' }, /missing or invalid arm64 dylib/],
    [{ LIPO_RC: '7' }, /missing or invalid arm64 dylib/]
  ]) {
    const result = run([], extra);
    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stdout + result.stderr, expected);
    assert.ok(!existsSync(join(portal, 'project/bin', `${dylib}.stamp`)));
    if (extra.LIB_ARCH || extra.LIPO_RC) {
      assert.equal(calls('lipo').length, 1);
      rmSync(join(portal, 'project/bin', dylib));
    }
    if (!extra.LIB_ARCH && !extra.LIPO_RC && extra.OMIT !== 'mgba_godot' && extra.FAIL !== 'mgba_godot') {
      assert.ok(!calls('cmake').some((args) => args.includes('mgba_godot')));
    }
  }
});

test('Linux host: only Windows patches epoxy and only Linux/Android disable ELF build IDs', opts, (t) => {
  const { home, bin, run, calls } = fixture(t);
  symlinkSync(bin, join(home, 'llvm'));
  const ndk = join(home, 'ndk/toolchains/llvm/prebuilt/linux-x86_64');
  mkdirSync(ndk, { recursive: true });
  symlinkSync(bin, join(ndk, 'bin'));
  const host = { HOST_TEST: 'Linux', LLVM_BIN: 'llvm', ANDROID_NDK: 'ndk' };
  for (const target of ['linux', 'android', 'windows']) {
    const result = run([`--${target}`], host);
    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stdout, /extension configure probe/, result.stderr);
    assert.equal(calls('sed').filter(([flag]) => flag === '-i').length, target === 'windows' ? 1 : 0);
    const config = calls('cmake').at(-1);
    assert.ok(config.includes(`-DCMAKE_SHARED_LINKER_FLAGS=${target === 'windows' ? '' : '-Wl,--build-id=none'}`));
  }
  rmSync(join(bin, 'sha256sum'));
  const fallback = run([], host);
  assert.equal(fallback.status, 1);
  assert.match(fallback.stdout, /extension configure probe/, fallback.stderr);
  assert.deepEqual(calls('curl'), []);
  assert.equal(calls('shasum').length, 6);
  const fetch = run(['--fetch'], host);
  assert.equal(fetch.status, 0, fetch.stderr);
  assert.equal(calls('shasum').length, 6);
});
