// SPDX-License-Identifier: GPL-3.0-or-later

// tools/update-local.mjs: publishing a build into the local update manifest, and serving it.
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, writeFileSync, readFileSync, rmSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createHash } from 'node:crypto';
import { publish, serve, versionFromName } from './update-local.mjs';

const tmp = () => mkdtempSync(join(tmpdir(), 'updl-'));
const sha = (b) => createHash('sha256').update(b).digest('hex');

test('the version comes from the file name or --version', () => {
  assert.equal(versionFromName('/x/Tetherwalk-build2410.apk'), '2410');
  assert.equal(versionFromName('Tetherwalk-build2410-DRYRUN-debugkey.apk'), '2410');
  assert.equal(versionFromName('app.apk'), null);
});

test('publish: copies, hashes, writes relative urls; the same version may get its second file later', () => {
  const src = tmp(), dir = tmp();
  try {
    writeFileSync(join(src, 'Tetherwalk-build7.apk'), 'apk bytes');
    writeFileSync(join(src, 'tw.zip'), 'zip bytes');
    let m = publish({ apk: join(src, 'Tetherwalk-build7.apk'), zip: '-', dir, notes: 'hi' });
    assert.equal(m.version, '7');
    assert.deepEqual(m.files.android, { url: 'Tetherwalk-build7.apk', sha256: sha('apk bytes'), size: 9 });
    assert.equal(m.files.windows, undefined);
    m = publish({ apk: '-', zip: join(src, 'tw.zip'), version: '7', dir });
    assert.equal(m.files.windows.sha256, sha('zip bytes'));
    assert.ok(m.files.android, 'the Android entry of the same version is kept');
    assert.deepEqual(JSON.parse(readFileSync(join(dir, 'manifest.json'), 'utf8')), m);
    assert.ok(existsSync(join(dir, 'Tetherwalk-build7.zip')));
  } finally { rmSync(src, { recursive: true, force: true }); rmSync(dir, { recursive: true, force: true }); }
});

test('publish: refuses an older version, a wrong extension, a missing file and no version', () => {
  const src = tmp(), dir = tmp();
  try {
    writeFileSync(join(src, 'a.apk'), 'a');
    writeFileSync(join(src, 'b.txt'), 'b');
    publish({ apk: join(src, 'a.apk'), zip: '-', version: '10', dir });
    assert.throws(() => publish({ apk: join(src, 'a.apk'), zip: '-', version: '9', dir }), /older/);
    assert.equal(publish({ apk: join(src, 'a.apk'), zip: '-', version: '9', dir, force: true }).version, '9');
    assert.throws(() => publish({ apk: join(src, 'b.txt'), zip: '-', version: '11', dir }), /not an \.apk/);
    assert.throws(() => publish({ apk: join(src, 'nope.apk'), zip: '-', version: '11', dir }), /missing/);
    assert.throws(() => publish({ apk: join(src, 'a.apk'), zip: '-', dir: tmp() }), /no version/);
    assert.throws(() => publish({ apk: '-', zip: '-', dir }), /give an APK/);
  } finally { rmSync(src, { recursive: true, force: true }); rmSync(dir, { recursive: true, force: true }); }
});

test('serve: gives the manifest and the files, nothing outside the folder', async () => {
  const src = tmp(), dir = tmp();
  try {
    writeFileSync(join(src, 'Tetherwalk-build3.apk'), 'apk');
    publish({ apk: join(src, 'Tetherwalk-build3.apk'), zip: '-', dir });
    writeFileSync(join(dir, '..', 'outside-updl.txt'), 'secret');
    const server = serve(dir);
    await new Promise((r) => server.listen(0, '127.0.0.1', r));
    const base = `http://127.0.0.1:${server.address().port}`;
    try {
      const m = await (await fetch(`${base}/manifest.json`)).json();
      assert.equal(m.version, '3');
      assert.equal(await (await fetch(`${base}/${m.files.android.url}`)).text(), 'apk');
      assert.equal((await fetch(`${base}/..%2Foutside-updl.txt`)).status, 404);
      assert.equal((await fetch(`${base}/`)).status, 404);
      assert.equal((await fetch(`${base}/manifest.json`, { method: 'POST' })).status, 404);
    } finally { server.close(); rmSync(join(dir, '..', 'outside-updl.txt'), { force: true }); }
  } finally { rmSync(src, { recursive: true, force: true }); rmSync(dir, { recursive: true, force: true }); }
});
