// SPDX-License-Identifier: GPL-3.0-or-later

// portal/linux-launcher.sh, filled in the way export.sh does it, next to a made-up program, processor, linker cache, table of
// translators and window programs. The launcher's PATH holds only that folder: no real window can open from here.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const skip = process.platform !== 'linux' && 'a Linux launcher';
const ALL = ['libX11.so.6', 'libXcursor.so.1', 'libXinerama.so.1', 'libXrandr.so.2', 'libXi.so.6', 'libGL.so.1'];
const NO_LOADER = '/no/such/loader';
const SCREEN = { DISPLAY: ':99' };
// how a translator registers itself with the kernel: the start of the programs it runs, the processor in bytes 18 and 19
const X86_64 = '7f454c4602010100000000000000000002003e00';
const ARM64 = '7f454c460201010000000000000000000200b700';

// windows: the window programs the desktop has, each with the status it ends with (or a script of its own)
function start({
  libs = ALL, loader = '/bin/sh', args = [], env = {}, arch = 'x86_64', machine = 'x86_64', registered = {}, table = true,
  commands = [], windows = {},
} = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'linux-launcher-test-'));
  const put = (name, text) => {
    writeFileSync(join(dir, name), text);
    chmodSync(join(dir, name), 0o755);
  };
  try {
    const binfmt = join(dir, 'binfmt_misc');
    mkdirSync(binfmt);
    if (table) writeFileSync(join(binfmt, 'register'), '');
    for (const [name, magic] of Object.entries(registered)) {
      writeFileSync(join(binfmt, name), `enabled\ninterpreter /usr/bin/${name}\nflags: \noffset 0\nmagic ${magic}\n`);
    }
    put('Tetherwalk.sh', readFileSync(join(here, 'linux-launcher.sh'), 'utf8')
      .replaceAll('@ARCH@', arch).replaceAll('@LOADER@', loader).replaceAll('@LAUNCH@', '')
      .replaceAll('/proc/sys/fs/binfmt_misc', binfmt));
    for (const tool of ['sh', 'dirname', 'grep', 'sleep']) {
      symlinkSync(execFileSync('sh', ['-c', `command -v ${tool}`], { encoding: 'utf8' }).trim(), join(dir, tool));
    }
    put(`Tetherwalk.${arch}`, '#!/bin/sh\n: >program-ran\necho "started $*"\n');
    put('uname', `#!/bin/sh\necho '${machine}'\n`);
    put('ldconfig', `#!/bin/sh\n${libs.map((l) => `echo '\t${l} (libc6,x86-64) => /usr/lib/${l}'`).join('\n')}\n`);
    for (const c of commands) put(c, '#!/bin/sh\nexit 1\n');
    for (const [name, how] of Object.entries(windows)) {
      put(name, `#!/bin/sh\necho "== ${name} $*" >>windows.log\n${typeof how === 'number' ? `exit ${how}` : how}\n`);
    }
    // the fourth pipe is held by whatever the launcher leaves running, so a window shown beside the start is waited for
    const r = spawnSync(join(dir, 'sh'), [join(dir, 'Tetherwalk.sh'), ...args], {
      encoding: 'utf8', env: { PATH: dir, ...env }, stdio: ['ignore', 'pipe', 'pipe', 'pipe'], timeout: 60000,
    });
    const log = join(dir, 'windows.log');
    const shown = existsSync(log) ? readFileSync(log, 'utf8') : '';
    return { status: r.status, out: r.stdout, err: r.stderr, shown, opened: [...shown.matchAll(/^== (\S+)/gm)].map((m) => m[1]) };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}
const said = ({ status, out, err }) => ({ status, out, err });

test('a system with everything starts in silence, arguments passed on', { skip }, () => {
  assert.deepEqual(said(start({ args: ['--verbose', 'a b'] })), { status: 0, out: 'started --verbose a b\n', err: '' });
});

test('missing libraries are named, and the program is still started', { skip }, () => {
  const r = start({ libs: ['libX11.so.6', 'libXrandr.so.2', 'libXi.so.6', 'libXinerama.so.1'] });
  assert.equal(r.out, 'started \n');
  assert.match(r.err, /seems to lack: libXcursor\.so\.1 libGL\.so\.1\n/);
  assert.match(r.err, /install them/);
});

test('a library found only through LD_LIBRARY_PATH raises no notice', { skip }, () => {
  const extra = mkdtempSync(join(tmpdir(), 'linux-libs '));
  try {
    writeFileSync(join(extra, 'libXcursor.so.1'), '');
    writeFileSync(join(extra, 'libGL.so.1'), '');
    const libs = ['libX11.so.6', 'libXrandr.so.2', 'libXi.so.6', 'libXinerama.so.1'];
    for (const path of [extra, `/no/such/place:${extra}`, `/no/such/place;${extra}`, `::${extra}/`]) {
      assert.equal(start({ libs, env: { LD_LIBRARY_PATH: path } }).err, '', path);
    }
    assert.match(start({ libs, env: { LD_LIBRARY_PATH: '/no/such/place' } }).err, /seems to lack: libXcursor\.so\.1 libGL\.so\.1\n/);
  } finally {
    rmSync(extra, { recursive: true, force: true });
  }
});

test('a window program that cannot open its window is followed by the next one', { skip }, () => {
  const fails = (says) => `echo '${says}' >&2; exit 1`;
  for (const says of ['(zenity:7): Gtk-WARNING **: cannot open display: :99', 'Failed to open display', 'Unable to initialize GTK']) {
    const r = start({ loader: NO_LOADER, env: SCREEN, windows: { zenity: fails(says), kdialog: 0 } });
    assert.deepEqual(r.opened, ['zenity', 'kdialog'], says);
  }
  const both = { zenity: fails('cannot open display: :99'), kdialog: fails('qt.qpa.xcb: could not connect to display :99'), xmessage: 0 };
  assert.deepEqual(start({ loader: NO_LOADER, env: SCREEN, windows: both }).opened, ['zenity', 'kdialog', 'xmessage']);
  // any other message with status 1 is still the player closing the window
  const closed = start({ loader: NO_LOADER, env: SCREEN, windows: { zenity: fails('Gtk-Message: something harmless'), kdialog: 0 } });
  assert.deepEqual(closed.opened, ['zenity']);
});

test('a Wayland session asks for no X11 library', { skip }, () => {
  const r = start({ libs: ['libwayland-client.so.0', 'libEGL.so.1'], env: { WAYLAND_DISPLAY: 'wayland-0' } });
  assert.equal(r.err, '');
});

test('headless needs no graphics library', { skip }, () => {
  assert.equal(start({ libs: ['libc.so.6'], args: ['--headless'] }).err, '');
});

test('without the glibc loader it says so instead of "not found"', { skip }, () => {
  const r = start({ loader: NO_LOADER });
  assert.equal(r.status, 1);
  assert.equal(r.out, '');
  assert.match(r.err, /cannot start: this system has no glibc loader/);
  assert.match(r.err, /musl/);
});

test('an ARM computer with the x86_64 package is told about its processor, not about glibc', { skip }, () => {
  const r = start({ machine: 'aarch64', loader: NO_LOADER, registered: { 'qemu-aarch64': ARM64 } });
  assert.equal(r.status, 1);
  assert.equal(r.out, '');
  assert.match(r.err, /cannot start: this computer's processor is aarch64, and this download is for 64-bit Intel and AMD/);
  assert.match(r.err, /box64, FEX or qemu/);
  assert.doesNotMatch(r.err, /glibc|musl/);
});

test('a translator the kernel knows starts it in silence, with no x86_64 loader and whatever its name', { skip }, () => {
  for (const name of ['box64', 'FEX-x86_64', 'some-other-name']) {
    const r = start({ machine: 'aarch64', loader: NO_LOADER, libs: [], registered: { [name]: X86_64 }, args: ['a'] });
    assert.deepEqual(said(r), { status: 0, out: 'started a\n', err: '' }, name);
  }
});

test('when a translator cannot be ruled out, it says so and starts anyway', { skip }, () => {
  for (const doubt of [{ table: false }, { commands: ['box64'] }, { commands: ['FEXInterpreter'] }, { loader: '/bin/sh' }]) {
    const r = start({ machine: 'aarch64', loader: NO_LOADER, ...doubt });
    assert.equal(r.out, 'started \n', JSON.stringify(doubt));
    assert.match(r.err, /processor is aarch64.*\n.*only if a translator/, JSON.stringify(doubt));
  }
});

test('the ARM package asks for the ARM processor', { skip }, () => {
  const arm = { arch: 'arm64', loader: NO_LOADER, machine: 'x86_64' };
  assert.deepEqual(said(start({ ...arm, registered: { 'qemu-aarch64': ARM64 } })), { status: 0, out: 'started \n', err: '' });
  const r = start({ ...arm, registered: { box64: X86_64 } });
  assert.equal(r.status, 1);
  assert.match(r.err, /processor is x86_64, and this download is for 64-bit ARM processors/);
  assert.deepEqual(said(start({ arch: 'arm64', machine: 'aarch64' })), { status: 0, out: 'started \n', err: '' });
});

test('a double click sees the refusal in a window: the first program the desktop has, and only that one', { skip }, () => {
  const all = { zenity: 0, kdialog: 0, xmessage: 0, 'notify-send': 0 };
  const r = start({ loader: NO_LOADER, env: SCREEN, windows: all });
  assert.equal(r.status, 1);
  assert.deepEqual(r.opened, ['zenity']);
  assert.match(r.shown, /cannot start: this system has no glibc loader[\s\S]*musl/);
  assert.match(r.err, /no glibc loader/); // the terminal still says it
  assert.deepEqual(start({ loader: NO_LOADER, env: { WAYLAND_DISPLAY: 'wayland-0' }, windows: all }).opened, ['zenity']);
});

test('a window program that is absent or fails leaves the next one', { skip }, () => {
  const shown = (windows) => start({ loader: NO_LOADER, env: SCREEN, windows }).opened;
  assert.deepEqual(shown({ zenity: 127, kdialog: 0, xmessage: 0 }), ['zenity', 'kdialog']);
  assert.deepEqual(shown({ kdialog: 134, xmessage: 0, 'notify-send': 0 }), ['kdialog', 'xmessage']);
  assert.deepEqual(shown({ xmessage: 1, 'notify-send': 0 }), ['xmessage', 'notify-send']);
  assert.deepEqual(shown({ 'notify-send': 0 }), ['notify-send']);
  assert.deepEqual(shown({}), []);
});

test('a window the player closes is not opened again by the next program', { skip }, () => {
  assert.deepEqual(start({ loader: NO_LOADER, env: SCREEN, windows: { zenity: 1, kdialog: 0 } }).opened, ['zenity']);
  assert.deepEqual(start({ loader: NO_LOADER, env: SCREEN, windows: { kdialog: 1, xmessage: 0 } }).opened, ['kdialog']);
});

test('no window without a display, nor for a headless start', { skip }, () => {
  const windows = { zenity: 'sleep 30', kdialog: 0 };
  const none = start({ loader: NO_LOADER, windows });
  assert.equal(none.status, 1);
  assert.deepEqual(none.opened, []);
  assert.deepEqual(start({ loader: NO_LOADER, env: SCREEN, args: ['--headless'], windows }).opened, []);
  assert.deepEqual(start({ env: SCREEN, windows }).opened, []); // nothing to say
});

test('a warning is shown beside the start, which does not wait for the window', { skip }, () => {
  // the window stays up until the program has run, and says whether it did
  const wait = 'i=0; while [ ! -e program-ran ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i+1)); done\n'
    + '[ -e program-ran ] && echo "the program ran" >>windows.log';
  const r = start({ libs: ['libc.so.6'], env: SCREEN, windows: { zenity: wait } });
  assert.equal(r.out, 'started \n');
  assert.deepEqual(r.opened, ['zenity']);
  assert.match(r.shown, /seems to lack: libX11\.so\.6/);
  assert.match(r.shown, /the program ran/);
});

test('export.sh fills the launcher in', () => {
  const sh = readFileSync(join(here, 'export.sh'), 'utf8');
  for (const mark of ['@ARCH@', '@LOADER@', '@LAUNCH@']) assert.ok(sh.includes(mark), mark);
  assert.match(sh, /linux-launcher\.sh/);
});
