// SPDX-License-Identifier: GPL-3.0-or-later

// The portal build lock (portal/build-lock.sh): two portal/build.sh runs on one cache wait for each other, and a build.sh called from
// a build.sh does not deadlock. No Godot, no compiler: probe scripts source the real lock helper with a temporary lock file.
import test from 'node:test';
import assert from 'node:assert/strict';
import { closeSync, openSync, mkdtempSync, writeFileSync, readFileSync, rmSync, existsSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawn, spawnSync } from 'node:child_process';

const lockSh = fileURLToPath(new URL('./build-lock.sh', import.meta.url));
const buildSh = readFileSync(fileURLToPath(new URL('./build.sh', import.meta.url)), 'utf8');
const linux = process.platform === 'linux' && spawnSync('flock', ['--version']).status === 0;
const opts = { skip: !linux && 'needs Linux and flock' };

const dir = mkdtempSync(join(tmpdir(), 'build-lock-test-'));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const env = (extra = {}) => ({ ...process.env, BUILD_LOCK_FILE: join(dir, 'build.lock'), BUILD_LOCK_WAIT: '30', ...extra });
const run = (script, args, extra, fd9) => new Promise((resolve) => {
  const stdio = fd9 === undefined ? 'pipe' : ['ignore', 'pipe', 'pipe', ...Array(6).fill('ignore'), fd9];
  const p = spawn('sh', [script, ...args], { env: env(extra), stdio });
  let out = '';
  p.stdout.on('data', (d) => { out += d; });
  p.stderr.on('data', (d) => { out += d; });
  p.on('close', (code) => resolve({ code, out }));
});

// a probe "build": takes the lock like build.sh does, logs start/end with a name, holds for HOLD seconds
const probe = join(dir, 'probe.sh');
writeFileSync(probe, `#!/bin/sh
set -eu
. '${lockSh}'
if [ -n "\${PROBE_HOOK:-}" ]; then
  python3() { { cat "$PROBE_HOOK"; cat; } | command python3 "$@"; }
fi
if [ -n "\${PROBE_FD:-}" ]; then exec 9>>"$PROBE_FD"; fi
build_lock_acquire "$0" "$@"
echo "start $1" >> "$PROBE_LOG"
if [ "\${2:-}" = nested ]; then sh "$0" "$1-inner" >> "$PROBE_LOG.inner" 2>&1; fi
if [ "\${2:-}" = wait ]; then while [ ! -f "$PROBE_LOG.release" ]; do sleep 0.05; done; fi
sleep "\${HOLD:-0}"
echo "end $1" >> "$PROBE_LOG"
`);

test('build.sh takes the lock before any compile step and never the Godot lock', () => {
  assert.match(buildSh, /\. "\$P\/build-lock\.sh"\nbuild_lock_acquire "\$P\/build\.sh" "\$@"/);
  assert.ok(buildSh.indexOf('build_lock_acquire') < buildSh.indexOf('---- sources'), 'before the downloads and builds');
  assert.ok(buildSh.indexOf('build_lock_acquire') < buildSh.indexOf('rm -rf "$EXT_BUILD"'), 'before the cache is dropped');
  assert.doesNotMatch(buildSh.replace(/^#.*$/gm, ''), /tetherwalk-godot\.lock/, 'the gate holds that one around build.sh');
});

test('a second holder waits until the first releases', opts, async () => {
  const log = join(dir, 'serial.log');
  const first = run(probe, ['A'], { PROBE_LOG: log, HOLD: '2' });
  await sleep(700);
  const second = run(probe, ['B'], { PROBE_LOG: log, HOLD: '0' });
  const [a, b] = await Promise.all([first, second]);
  assert.equal(a.code, 0);
  assert.equal(b.code, 0);
  assert.deepEqual(readFileSync(log, 'utf8').trim().split('\n'), ['start A', 'end A', 'start B', 'end B']);
  assert.match(b.out, /another portal build holds .*waiting up to 30 s/);
});

test('an ancestor-held lock does not deadlock', opts, async () => {
  const log = join(dir, 'nested.log');
  const t0 = Date.now();
  const r = await run(probe, ['A', 'nested'], { PROBE_LOG: log, HOLD: '0', BUILD_LOCK_WAIT: '5' });
  assert.equal(r.code, 0, r.out);
  assert.ok(Date.now() - t0 < 4000, 'the inner run did not sit out the wait');
  assert.deepEqual(readFileSync(log, 'utf8').trim().split('\n'), ['start A', 'start A-inner', 'end A-inner', 'end A']);
  assert.match(readFileSync(`${log}.inner`, 'utf8'), /already held by an ancestor/);
});

test('a lock that cannot be taken in time fails with a message and never runs the build', opts, async () => {
  const log = join(dir, 'timeout.log');
  const holder = run(probe, ['A'], { PROBE_LOG: log, HOLD: '3' });
  await sleep(700);
  const waiter = await run(probe, ['B'], { PROBE_LOG: log, BUILD_LOCK_WAIT: '1' });
  assert.equal(waiter.code, 99);
  assert.match(waiter.out, /could not take .* within 1 s/);
  await holder;
  assert.ok(!readFileSync(log, 'utf8').includes('start B'), 'B never ran');
});

test('the lock is released when the build dies', opts, async () => {
  const log = join(dir, 'die.log');
  const crash = join(dir, 'crash.sh');
  writeFileSync(crash, `#!/bin/sh
set -eu
. '${lockSh}'
build_lock_acquire "$0" "$@"
exit 3
`);
  const r = await run(crash, [], { PROBE_LOG: log });
  assert.equal(r.code, 3);
  const next = await run(probe, ['C'], { PROBE_LOG: log, BUILD_LOCK_WAIT: '2' });
  assert.equal(next.code, 0);
});

// Exercise the real Python flock implementation on both Darwin and Linux.
const mac = { skip: process.platform === 'win32' && 'needs POSIX file descriptors' };
const lock = join(dir, 'mac build.lock');
writeFileSync(join(dir, 'uname'), '#!/bin/sh\necho Darwin\n', { mode: 0o755 });
const runMac = (args, extra, fd9) =>
  run(
    probe,
    args,
    {
      PATH: `${dir}:${process.env.PATH}`,
      HOME: dir,
      BUILD_LOCK_FILE: lock,
      BUILD_LOCK_WAIT: '5',
      BUILD_LOCK_QUIET: '',
      BUILD_LOCK_MACOS_HELD: '',
      ...extra
    },
    fd9
  );

test('Darwin serialises builds; a separate open of the same file cannot bypass the lock', mac, async () => {
  const log = join(dir, 'mac-serial.log');
  const first = runMac(['A'], { PROBE_LOG: log, HOLD: '2' });
  for (let i = 0; i < 100 && !existsSync(log); i++) await sleep(30);
  assert.ok(existsSync(log), 'first build took the lock');
  const inode = statSync(lock).ino;
  const [a, b, timeout] = await Promise.all([
    first,
    runMac(['B'], { PROBE_LOG: log, PROBE_FD: join(dir, 'unrelated'), BUILD_LOCK_MACOS_HELD: '1' }),
    runMac(['C'], { PROBE_LOG: log, PROBE_FD: lock, BUILD_LOCK_MACOS_HELD: '1', BUILD_LOCK_WAIT: '0.2', BUILD_LOCK_QUIET: '1' })
  ]);
  assert.equal(a.code, 0, a.out);
  assert.equal(b.code, 0, b.out);
  assert.match(b.out, /another portal build holds .*waiting up to 5 s/);
  assert.equal(timeout.code, 99, timeout.out);
  assert.match(timeout.out, /could not take .* within 0\.2 s/);
  assert.doesNotMatch(timeout.out, /waiting/);
  assert.deepEqual(readFileSync(log, 'utf8').trim().split('\n'), ['start A', 'end A', 'start B', 'end B']);
  assert.equal(statSync(lock).ino, inode);
});

// A plausible token is not enough: the shared parent description has a different offset.
for (const marker of ['', String(2 ** 42 + 17)]) {
  test(`Darwin siblings sharing an unlocked FD 9 stay independent (${marker ? 'forged' : 'no'} marker)`, mac, async () => {
    const log = join(dir, `mac-siblings${marker}.log`);
    const shared = openSync(lock, 'a');
    const extra = { PROBE_LOG: log, BUILD_LOCK_MACOS_HELD: marker, BUILD_LOCK_WAIT: '0' };
    try {
      const first = runMac(['A', 'wait'], extra, shared);
      let second;
      try {
        for (let i = 0; i < 100 && !existsSync(log); i++) await sleep(30);
        assert.ok(existsSync(log), 'first sibling entered');
        second = await runMac(['B'], extra, shared);
      } finally {
        writeFileSync(`${log}.release`, '');
        const result = await first;
        assert.equal(result.code, 0, result.out);
      }
      // The parent still has the original FD open. A fresh contender must not be blocked by it.
      const next = await runMac(['C'], { PROBE_LOG: log, BUILD_LOCK_WAIT: '0' });
      assert.deepEqual([second.code, next.code], [99, 0], second.out + next.out);
      assert.match(second.out, /could not take .* within 0 s/);
      assert.deepEqual(readFileSync(log, 'utf8').trim().split('\n'), ['start A', 'end A', 'start C', 'end C']);
    } finally {
      closeSync(shared);
    }
  });
}

// Instrument only the helper's inheritance check. With the old forged marker, an
// independent holder releases immediately after the shared probe sees contention.
const watchInheritance = join(dir, 'watch-inheritance.py');
writeFileSync(watchInheritance, `
import fcntl, os, sys
if sys.argv[2] == "inherit":
    real_flock = fcntl.flock
    holder = None
    if os.environ["BUILD_LOCK_MACOS_HELD"] == "1":
        holder = open(sys.argv[1], "rb")
        real_flock(holder, fcntl.LOCK_EX | fcntl.LOCK_NB)
        print("held during verification", file=sys.stderr)
    def watch(fd, flags):
        if (fd if isinstance(fd, int) else fd.fileno()) == 9:
            raise AssertionError("flock on inherited FD 9")
        try:
            return real_flock(fd, flags)
        except BlockingIOError:
            if holder:
                holder.close()
            print("contended independent probe", file=sys.stderr)
            raise
    fcntl.flock = watch
`);

test('Darwin never locks a parent descriptor when a competing holder releases during verification', mac, async () => {
  const log = join(dir, 'mac-transition.log');
  const file = join(dir, 'transition.lock');
  const bytes = Buffer.from('keep these bytes\0\n');
  writeFileSync(file, bytes);
  const shared = openSync(file, 'a');
  const extra = { PROBE_LOG: log, BUILD_LOCK_FILE: file, BUILD_LOCK_WAIT: '0' };
  try {
    const child = await runMac(['A'], { ...extra, BUILD_LOCK_MACOS_HELD: '1', PROBE_HOOK: watchInheritance }, shared);
    assert.equal(child.code, 0, child.out);
    assert.match(child.out, /held during verification/);
    assert.doesNotMatch(child.out, /using inherited lock FD/);
    const next = await runMac(['B'], extra);
    assert.equal(next.code, 0, next.out);
    assert.deepEqual(readFileSync(file), bytes);
  } finally {
    closeSync(shared);
  }
});

test('Darwin reuses a locked inherited description even with a zero timeout', mac, async () => {
  const log = join(dir, 'mac-nested.log');
  const result = await runMac(['A', 'nested'], { PROBE_LOG: log, BUILD_LOCK_WAIT: '0', PROBE_HOOK: watchInheritance });
  assert.equal(result.code, 0, result.out);
  const inner = readFileSync(`${log}.inner`, 'utf8');
  assert.match(inner, /contended independent probe/);
  assert.match(inner, /using inherited lock FD/);
  assert.deepEqual(readFileSync(log, 'utf8').trim().split('\n'), ['start A', 'start A-inner', 'end A-inner', 'end A']);
});

test('Darwin fails closed on an unusable lock path', mac, async () => {
  const log = join(dir, 'mac-error.log');
  const result = await runMac(['A'], { PROBE_LOG: log, BUILD_LOCK_FILE: dir });
  assert.equal(result.code, 1, result.out);
  assert.match(result.out, /not a regular lock file/);
  assert.ok(!existsSync(log));
});

test.after(() => { if (existsSync(dir)) rmSync(dir, { recursive: true, force: true }); });
