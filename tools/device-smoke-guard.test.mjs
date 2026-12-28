// SPDX-License-Identifier: GPL-3.0-or-later

// The device-smoke scripts uninstall the app and clear its data, so they act on an emulator only. Made-up adb, emulator, aapt and node:
// no device and no emulator is touched.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmodSync, existsSync, mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const dsDir = join(dirname(fileURLToPath(import.meta.url)), 'device-smoke');
const skip = process.platform !== 'linux' && 'the device scripts run on Linux';
const PHONE = 'R58M12ABCDE';

// `devices`: serials adb lists. `qemu`: those that answer ro.boot.qemu = 1. `boots`: the made-up emulator shows up once started.
// The log holds one "<serial the call reached>|<arguments>" line per adb call.
function run(script, { devices = [], qemu = [], boots = false, env = {} } = {}) {
  const d = mkdtempSync(join(tmpdir(), 'ds-guard-'));
  const put = (path, text) => {
    mkdirSync(dirname(join(d, path)), { recursive: true });
    writeFileSync(join(d, path), text);
    chmodSync(join(d, path), 0o755);
  };
  try {
    put('devices', devices.map((s) => `${s}\tdevice\n`).join(''));
    put('qemu', qemu.map((s) => `${s}\n`).join(''));
    put('sdk/platform-tools/adb', `#!/bin/sh
if [ "$1" = -s ]; then to="$2"; shift 2; else to="\${ANDROID_SERIAL:-$(head -n 1 "${d}/devices" | cut -f1)}"; fi
if [ "$1" = devices ]; then echo "List of devices attached"; cat "${d}/devices"; exit 0; fi
echo "$to|$*" >>"${d}/adb.log"
n=0
until grep -q "^$to	" "${d}/devices"; do
  [ "$1" = wait-for-device ] && [ $n -lt 10 ] || exit 1
  n=$((n + 1)); command sleep 0.2
done
case "$*" in
  get-state) echo device ;;
  "shell getprop sys.boot_completed") echo 1 ;;
  "shell getprop ro.boot.qemu") grep -q "^$to\\$" "${d}/qemu" && echo 1 ;;
  "shell getprop"*) ;;
  install*) case "$to" in emulator-*) echo Success ;; *) exit 1 ;; esac ;;
  "shell dumpsys package"*) echo "    versionName=0.2.0" ;;
esac
exit 0
`);
    put('sdk/emulator/emulator', `#!/bin/sh
echo "$*" >>"${d}/emulator.log"
while [ $# -gt 0 ]; do [ "$1" = -port ] && port="$2"; shift; done
[ "${boots ? 1 : 0}" = 1 ] || exit 0
printf 'emulator-%s\\tdevice\\n' "$port" >>"${d}/devices"
echo "emulator-$port" >>"${d}/qemu"
`);
    // checkpoint, save and mygames convert a bench state before they look at the device
    put('sdk/platform-tools/node', '#!/bin/sh\nexit 0\n');
    put('sdk/build-tools/35.0.1/aapt', `#!/bin/sh
echo "package: name='com.tetherwalk' versionCode='7' versionName='0.2.0'"
echo "application-label:'Tetherwalk'"
`);
    put('sdk/build-tools/35.0.1/apksigner', '#!/bin/sh\necho "Signer #1 certificate SHA-256 digest: 00"\n');
    put('app.apk', 'apk');
    const job = typeof script === 'string' ? [join(dsDir, script)] : [join(d, 'job.sh')];
    if (typeof script !== 'string') put('job.sh', `. "${dsDir}/android-common.sh"\n${script.join('\n')}\n`);
    const apk = join(d, 'app.apk');
    const r = spawnSync('sh', [...job, apk, apk, apk], {
      encoding: 'utf8',
      timeout: 60000,
      env: { ...process.env, ANDROID_SERIAL: '', ANDROID_SDK_ROOT: join(d, 'sdk'), SMOKE_SCRATCH: join(d, 'scratch'), DS_DIR: dsDir, ...env },
    });
    const read = (f) => (existsSync(join(d, f)) ? readFileSync(join(d, f), 'utf8').split('\n').filter(Boolean) : []);
    return { status: r.status, out: r.stdout + r.stderr, calls: read('adb.log'), emulator: read('emulator.log') };
  } finally {
    rmSync(d, { recursive: true, force: true });
  }
}

const reads = /\|(get-state|wait-for-device|shell getprop .*)$/;
const writes = (calls) => calls.filter((c) => !reads.test(c));
const SCRIPTS = ['android-install.sh', 'android-pair.sh', 'android-checkpoint.sh', 'android-save.sh', 'android-mygames.sh', 'android-stop.sh'];

test('with only a phone connected no script sends it anything', { skip, timeout: 120000 }, () => {
  for (const script of SCRIPTS) {
    const r = run(script, { devices: [PHONE] });
    assert.deepEqual(r.calls.filter((c) => c.startsWith(PHONE)), [], `${script}: ${r.out}`);
    assert.deepEqual(writes(r.calls), [], `${script}: ${r.out}`);
  }
});

test('beside a phone, the emulator it starts is the only target of every call', { skip }, () => {
  const r = run(['emu_start || exit 1', `fresh_install "$1" || exit 1`, 'launch', 'own_files /data/x', 'adb install -r "$1"', 'emu_stop'], {
    devices: [PHONE], boots: true,
  });
  assert.match(r.emulator.join('\n'), /-port 5554 /, r.out);
  assert.deepEqual(r.calls.filter((c) => !c.startsWith('emulator-5554|')), [], r.out);
  assert.ok(r.calls.includes('emulator-5554|uninstall com.tetherwalk') && r.calls.includes('emulator-5554|emu kill'), r.calls.join('\n'));
});

test('a running emulator is reused and pinned, the phone listed first', { skip }, () => {
  const r = run(['emu_start || exit 1', 'adb shell pm clear $PKG'], { devices: [PHONE, 'emulator-5560'], qemu: ['emulator-5560'] });
  assert.equal(r.status, 0, r.out);
  assert.deepEqual(r.emulator, []);
  assert.deepEqual(writes(r.calls), ['emulator-5560|shell pm clear com.tetherwalk'], r.out);
});

test('a phone named in ANDROID_SERIAL is refused', { skip }, () => {
  for (const script of [['emu_start || exit 3', 'adb uninstall $PKG'], ['fresh_install "$1" || exit 3'], ['emu_stop']]) {
    const r = run(script, { devices: [PHONE, 'emulator-5554'], qemu: ['emulator-5554'], env: { ANDROID_SERIAL: PHONE } });
    assert.deepEqual(r.calls, [], r.out);
    if (script[0] !== 'emu_stop') assert.equal(r.status, 3, r.out);
  }
});

test('an emulator serial without the QEMU property is refused before any write', { skip }, () => {
  for (const script of [['emu_start || exit 3', 'adb uninstall $PKG'], ['fresh_install "$1" || exit 3']]) {
    const r = run(script, { devices: ['emulator-5554'] });
    assert.equal(r.status, 3, r.out);
    assert.deepEqual(writes(r.calls), [], r.out);
    assert.match(r.out, /FAIL +emulator-5554 \(no QEMU property\) is not an emulator/);
  }
});

test('the voice scripts check their own emulator before the first write', { skip }, () => {
  for (const [script, serial] of [['android-voice-perm.sh', 'emulator-5588'], ['android-voice-update.sh', 'emulator-5586']]) {
    const r = run(script, { devices: [PHONE, serial] });
    assert.equal(r.status, 2, `${script}: ${r.out}`);
    assert.deepEqual(writes(r.calls).filter((c) => c !== `${serial}|emu kill`), [], `${script}: ${r.out}`);
  }
});
