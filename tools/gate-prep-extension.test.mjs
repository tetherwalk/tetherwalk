// SPDX-License-Identifier: GPL-3.0-or-later

// gate-prep rebuilds the portal extension when the .so in place is not the one it built from the current native sources: a .so copied
// from another checkout, or a source change inside a class that already exists, keeps every registered class name in the binary.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, copyFileSync, readFileSync, existsSync, readdirSync, rmSync, utimesSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const gatePrep = join(dirname(fileURLToPath(import.meta.url)), 'gate-prep.sh');
const SO = 'portal/project/bin/libmgba_godot.linux.template_release.x86_64.so';
const tools = ['gcc', 'g++', 'ar', 'cmake', 'ninja', 'python3', 'curl', 'sha256sum'];
const skip = process.platform !== 'linux' ? 'Linux only'
  : tools.find((t) => spawnSync('sh', ['-c', `command -v ${t}`]).status !== 0) ?? false;

// a tree whose import cache and bench host are in place; its fake build.sh writes a .so that registers Echo and counts its runs
function tree(t, cache) {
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
    const r = spawnSync('sh', [join(root, 'tools/gate-prep.sh')], { env: { ...process.env, GODOT: join(root, 'no-godot'), COOP_PORTAL_CACHE: cache ?? join(root, 'cache') }, encoding: 'utf8' });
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

test('the .so replaced after a build (same sources) is put back from the kept build', { skip }, (t) => {
  const f = tree(t);
  f.run();
  writeFileSync(join(f.root, SO), 'Echo older copy');
  assert.equal(f.run().status, 0);
  assert.equal(f.builds(), 1);
  assert.match(readFileSync(join(f.root, SO), 'utf8'), /Echo built 1/);
});

test('another worktree with the same native sources takes the kept build; one with other sources builds', { skip }, (t) => {
  const a = tree(t);
  const cache = join(a.root, 'cache');
  a.run();
  const b = tree(t, cache);
  copyFileSync(join(a.root, 'portal/build.sh'), join(b.root, 'portal/build.sh')); // the build script is part of the sources' hash
  const r = b.run();
  assert.equal(r.status, 0, r.out);
  assert.equal(r.out, '', 'nothing was built');
  assert.equal(a.builds(), 1);
  assert.match(readFileSync(join(b.root, SO), 'utf8'), /Echo built 1/);
  const c = tree(t, cache);
  writeFileSync(join(c.root, 'portal/src/echo.cpp'), 'GDREGISTER_CLASS(Echo);\nint gain() { return 3; }\n');
  assert.equal(c.run().status, 0);
  assert.equal(c.builds(), 1);
});

test('a kept build that is damaged is not used', { skip }, (t) => {
  const f = tree(t);
  f.run();
  const dir = join(f.root, 'cache/by-source');
  writeFileSync(join(dir, readdirSync(dir).find((n) => n.endsWith('.so'))), 'Echo cut sho');
  rmSync(join(f.root, SO));
  assert.equal(f.run().status, 0);
  assert.equal(f.builds(), 2);
  assert.match(readFileSync(join(f.root, SO), 'utf8'), /Echo built 2/);
});

test('a bench host older than its source is built again; a newer one is left alone', { skip }, (t) => {
  const f = tree(t);
  f.run();
  const host = join(f.root, '.local/bin/coophost');
  mkdirSync(join(f.root, 'harness/host'), { recursive: true });
  writeFileSync(join(f.root, 'harness/host/coophost.c'), 'int main;');
  writeFileSync(join(f.root, 'harness/build.sh'), `printf new > "${host}"\n`);
  utimesSync(host, 1000, 1000);
  assert.equal(f.run().status, 0);
  assert.equal(readFileSync(host, 'utf8'), 'new');
  assert.equal(f.run().out, '', 'nothing to do the second time');
});
