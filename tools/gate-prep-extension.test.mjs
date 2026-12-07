// SPDX-License-Identifier: GPL-3.0-or-later

// gate-prep rebuilds the portal extension when the .so in place is not the one it built from the current native sources: a .so copied
// from another checkout, or a source change inside a class that already exists, keeps every registered class name in the binary.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, copyFileSync, readFileSync, existsSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const gatePrep = join(dirname(fileURLToPath(import.meta.url)), 'gate-prep.sh');
const SO = 'portal/project/bin/libmgba_godot.linux.template_release.x86_64.so';
const tools = ['gcc', 'g++', 'ar', 'cmake', 'ninja', 'python3', 'curl', 'sha256sum'];
const skip = process.platform !== 'linux' ? 'Linux only'
  : tools.find((t) => spawnSync('sh', ['-c', `command -v ${t}`]).status !== 0) ?? false;

// a tree whose import cache and bench host are in place; its fake build.sh writes a .so that registers Echo and counts its runs
function tree(t) {
  const root = mkdtempSync(join(tmpdir(), 'gp ext-')); // a space, like the real checkout
  t.after(() => rmSync(root, { recursive: true, force: true }));
  for (const d of ['portal/src', 'portal/project/bin', 'portal/project/.godot/imported', '.local/bin', 'tools']) mkdirSync(join(root, d), { recursive: true });
  writeFileSync(join(root, 'portal/src/echo.cpp'), 'GDREGISTER_CLASS(Echo);\nint gain() { return 1; }\n');
  writeFileSync(join(root, 'portal/build.sh'), `echo build >> "${root}/builds"\nprintf 'Echo built %s' "$(wc -l < "${root}/builds")" > "${root}/${SO}"\n`);
  writeFileSync(join(root, 'portal/project/.godot/extension_list.cfg'), '');
  writeFileSync(join(root, 'portal/project/.godot/global_script_class_cache.cfg'), '');
  writeFileSync(join(root, '.local/bin/coophost'), '');
  copyFileSync(gatePrep, join(root, 'tools/gate-prep.sh'));
  const run = () => {
    const r = spawnSync('sh', [join(root, 'tools/gate-prep.sh')], { env: { ...process.env, GODOT: join(root, 'no-godot') }, encoding: 'utf8' });
    return { status: r.status, out: r.stdout + r.stderr };
  };
  const builds = () => (existsSync(join(root, 'builds')) ? readFileSync(join(root, 'builds'), 'utf8').split('\n').length - 1 : 0);
  return { root, run, builds };
}

test('a .so copied in with every class name is rebuilt once, then left alone', { skip }, (t) => {
  const f = tree(t);
  writeFileSync(join(f.root, SO), 'Echo from another checkout');
  let r = f.run();
  assert.equal(r.status, 0, r.out);
  assert.match(r.out, /building the portal extension \(not built here from the current portal\/src\)/);
  assert.equal(f.builds(), 1);
  r = f.run();
  assert.equal(r.status, 0, r.out);
  assert.equal(r.out, '', 'nothing to do the second time');
  assert.equal(f.builds(), 1);
});

test('a change inside an existing class rebuilds; the same sources do not', { skip }, (t) => {
  const f = tree(t);
  f.run();
  assert.equal(f.builds(), 1);
  writeFileSync(join(f.root, 'portal/src/echo.cpp'), 'GDREGISTER_CLASS(Echo);\nint gain() { return 2; }\n');
  assert.equal(f.run().status, 0);
  assert.equal(f.builds(), 2);
  assert.equal(f.run().status, 0);
  assert.equal(f.builds(), 2);
});

test('the .so replaced after a build (same sources) is rebuilt', { skip }, (t) => {
  const f = tree(t);
  f.run();
  writeFileSync(join(f.root, SO), 'Echo older copy');
  assert.equal(f.run().status, 0);
  assert.equal(f.builds(), 2);
  assert.match(readFileSync(join(f.root, SO), 'utf8'), /Echo built 2/);
});
