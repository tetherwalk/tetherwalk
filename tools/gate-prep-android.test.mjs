// SPDX-License-Identifier: GPL-3.0-or-later

// gate-prep must ignore portal/project/android (export.sh's generated Gradle template, Godot's own test scripts with class_names):
// a class_name there is never in the project's class cache, and used to make every gate-prep drop .godot and import again.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, copyFileSync, chmodSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { stampBuilt } from './gate-prep-fixture.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const gatePrep = join(here, 'gate-prep.sh');

function tree({ withAndroid }) {
  const root = mkdtempSync(join(tmpdir(), 'gp-android-'));
  const proj = join(root, 'portal/project');
  mkdirSync(join(root, 'portal/src'), { recursive: true });
  writeFileSync(join(root, 'portal/build.sh'), '');
  mkdirSync(join(proj, '.godot/imported'), { recursive: true });
  writeFileSync(join(proj, '.godot/extension_list.cfg'), '');
  writeFileSync(join(proj, '.godot/global_script_class_cache.cfg'), 'list=[{"class": &"Known"}]\n');
  mkdirSync(join(proj, 'bin'), { recursive: true });
  writeFileSync(join(proj, 'bin/libmgba_godot.linux.template_release.x86_64.so'), '');
  mkdirSync(join(root, '.local/bin'), { recursive: true });
  writeFileSync(join(root, '.local/bin/coophost'), '');
  writeFileSync(join(proj, 'known.gd'), 'class_name Known\nextends Node\n');
  if (withAndroid) {
    const d = join(proj, 'android/build/src/instrumented/assets/test/javaclasswrapper');
    mkdirSync(d, { recursive: true });
    writeFileSync(join(d, 'java_class_wrapper_tests.gd'), 'class_name JavaClassWrapperTests\nextends Node\n');
  }
  // a fake engine that records every import it is asked to do
  const log = join(root, 'engine.log');
  const engine = join(root, 'fake-godot');
  writeFileSync(engine, `#!/bin/sh\necho import >> "${log}"\nexit 0\n`);
  chmodSync(engine, 0o755);
  return { root, log, engine };
}

// the script derives ROOT from its own path when run standalone, so run a copy placed inside the fixture tree
function runIn(t) {
  mkdirSync(join(t.root, 'tools'), { recursive: true });
  const copy = join(t.root, 'tools/gate-prep.sh');
  copyFileSync(gatePrep, copy);
  stampBuilt(copy, t.root);
  return spawnSync('sh', [copy], {
    env: { ...process.env, GODOT: t.engine, GATE_PREP_LOCK_FILE: join(t.root, 'lock'), GATE_PREP_LOCK_WAIT: '5' },
    encoding: 'utf8',
  });
}

test('a class_name under portal/project/android does not trigger an import', () => {
  const t = tree({ withAndroid: true });
  const r = runIn(t);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.doesNotMatch(r.stdout, /importing/, r.stdout);
});

test('a class_name missing from the cache outside android still triggers an import', () => {
  const t = tree({ withAndroid: true });
  writeFileSync(join(t.root, 'portal', 'project', 'new.gd'), 'class_name BrandNew\nextends Node\n');
  const r = runIn(t);
  assert.match(r.stdout, /class_name BrandNew is not in the class cache/);
});
