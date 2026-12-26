// SPDX-License-Identifier: GPL-3.0-or-later

import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const project = mkdtempSync(join(tmpdir(), 'extension-host-'));
test.after(() => rmSync(project, { recursive: true, force: true }));

// platform.mjs reads the default ROM path on import. Never consult the machine's paths.conf.
const paths = process.env.COOP_PATHS;
process.env.COOP_PATHS = join(project, 'paths.conf');
const { godotHome, portalExtensionProblem, scratchEnv } = await import('../harness/lib/platform.mjs');
if (paths === undefined) delete process.env.COOP_PATHS;
else process.env.COOP_PATHS = paths;

test('only the host library from mgba.gdextension enables desktop checks', () => {
  const manifest = readFileSync(new URL('project/mgba.gdextension', import.meta.url), 'utf8');
  const bin = join(project, 'bin');
  mkdirSync(bin);
  writeFileSync(join(bin, 'libmgba_godot.android.template_release.arm64.so'), 'android');
  writeFileSync(join(bin, 'libmgba_godot.macos.template_release.arm64.dylib.stamp'), 'stamp');
  for (const [platform, arch, target] of [
    ['linux', 'x64', 'linux.x86_64'], ['win32', 'x64', 'windows.x86_64'], ['darwin', 'arm64', 'macos.arm64'],
  ]) {
    const line = manifest.split('\n').find((s) => s.startsWith(`${target} = `));
    const name = line.match(/"res:\/\/bin\/([^"]+)"/)[1];
    assert.match(portalExtensionProblem(project, platform, arch), /missing extension/);
    writeFileSync(join(bin, name), target);
    assert.equal(portalExtensionProblem(project, platform, arch), false);
  }
  for (const [platform, arch] of [['darwin', 'x64'], ['linux', 'arm64'], ['win32', 'arm64'], ['freebsd', 'x64']]) {
    assert.match(portalExtensionProblem(project, platform, arch), /unsupported/);
  }
});

test('macOS Godot children get separate homes without redirecting the harness', (t) => {
  const parent = [process.env.HOME, process.env.CFFIXED_USER_HOME];
  const a = scratchEnv('first', 'darwin'), b = scratchEnv('second', 'darwin');
  t.after(a.cleanup);
  t.after(b.cleanup);
  assert.notEqual(a.env.HOME, b.env.HOME);
  for (const { env } of [a, b]) {
    assert.equal(env.HOME, env.XDG_DATA_HOME);
    assert.equal(env.CFFIXED_USER_HOME, env.HOME);
    assert.ok(existsSync(join(env.HOME, 'Library', 'Application Support')));
  }
  assert.deepEqual([process.env.HOME, process.env.CFFIXED_USER_HOME], parent);
  for (const platform of ['linux', 'win32']) assert.deepEqual(godotHome(project, platform), {});
});
