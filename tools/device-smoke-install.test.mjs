// SPDX-License-Identifier: GPL-3.0-or-later

// fresh_install of tools/device-smoke/android-common.sh against a made-up adb and aapt: no emulator.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmodSync, mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const dsDir = join(dirname(fileURLToPath(import.meta.url)), 'device-smoke');
const skip = process.platform !== 'linux' && 'the device scripts run on Linux';

// `refused` is what Android says to the new APK; `installed` is the versionName the package manager reports afterwards
function run({ refused = '', installed = '0.2.0', expect = '' } = {}) {
  const d = mkdtempSync(join(tmpdir(), 'ds-install-'));
  const put = (path, text) => {
    mkdirSync(dirname(join(d, path)), { recursive: true });
    writeFileSync(join(d, path), text);
    chmodSync(join(d, path), 0o755);
  };
  try {
    put('sdk/platform-tools/adb', `#!/bin/sh
echo "$*" >>"${d}/adb.log"
case "$1" in
  devices) printf 'List of devices attached\\nemulator-5554\\tdevice\\n' ;;
  -s) case "$*" in *"getprop ro.kernel.qemu"*) echo 1 ;; esac ;;
  install) if [ -n "${refused}" ]; then echo "adb: failed to install x.apk: Failure [${refused}]" >&2; exit 1; fi; echo Success ;;
  shell) echo "    versionCode=7 minSdk=29"; echo "    versionName=${installed}" ;;
esac
`);
    put('sdk/build-tools/35.0.1/aapt', `#!/bin/sh\necho "package: name='com.tetherwalk' versionCode='7' versionName='0.2.0'"\n`);
    put('job.sh', `. "${dsDir}/android-common.sh"\nfresh_install "${d}/new.apk" "${expect}"\n`);
    const r = spawnSync('sh', [join(d, 'job.sh')], {
      encoding: 'utf8', env: { ...process.env, ANDROID_SDK_ROOT: join(d, 'sdk'), SMOKE_SCRATCH: join(d, 'scratch'), DS_DIR: dsDir },
    });
    // without the emulator check made before the first write (device-smoke-guard.test.mjs covers it)
    const calls = readFileSync(join(d, 'adb.log'), 'utf8').split('\n').map((l) => l.split(' ')[0]).filter((c) => c && c !== 'devices' && c !== '-s');
    return { status: r.status, out: r.stdout + r.stderr, calls };
  } finally {
    rmSync(d, { recursive: true, force: true });
  }
}

test('the old build is removed first, and the installed versionName is the one of the APK', { skip }, () => {
  const r = run();
  assert.equal(r.status, 0, r.out);
  assert.deepEqual(r.calls, ['uninstall', 'install', 'shell']);
  assert.match(r.out, /ok +installed new\.apk, versionName 0\.2\.0/);
});

test('a refused install stops it and says what Android answered', { skip }, () => {
  const r = run({ refused: 'INSTALL_FAILED_UPDATE_INCOMPATIBLE', installed: '0.1.0' });
  assert.equal(r.status, 1, r.out);
  assert.match(r.out, /FAIL +install of new\.apk: .*INSTALL_FAILED_UPDATE_INCOMPATIBLE/);
});

test('another versionName than the expected one is a failure', { skip }, () => {
  for (const r of [run({ installed: '0.1.0' }), run({ expect: '0.3.0' })]) {
    assert.equal(r.status, 1, r.out);
    assert.match(r.out, /FAIL +installed versionName is '0\.[12]\.0', expected '0\.[23]\.0'/);
  }
});
