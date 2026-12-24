// SPDX-License-Identifier: GPL-3.0-or-later

// The Linux arm64 package: its preset, the library names that build.sh, the extension file, export.sh and the stamp agree on, and that
// a release neither takes nor asks for it. Static checks on the files; nothing is built.
import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const path = (f) => fileURLToPath(new URL(`./${f}`, import.meta.url));
const read = (f) => readFileSync(path(f), 'utf8');
const SO = 'libmgba_godot.linux.template_release.arm64.so';

// one preset's text by name, header lines included
const preset = (name) => read('project/export_presets.cfg').split(/^(?=\[preset\.\d+\]$)/m).find((p) => p.includes(`\nname="${name}"\n`));

test('the arm64 preset exports arm64 and leaves the x86_64 one as it was', () => {
  const arm = preset('Linux arm64');
  assert.ok(arm, 'preset "Linux arm64"');
  assert.match(arm, /^platform="Linux"$/m);
  assert.match(arm, /^binary_format\/architecture="arm64"$/m);
  assert.match(arm, /^texture_format\/etc2_astc=true$/m);
  const x86 = preset('Linux');
  assert.match(x86, /^binary_format\/architecture="x86_64"$/m);
  const filters = (p) => p.match(/^(include|exclude)_filter=.*$/gm);
  assert.deepEqual(filters(arm), filters(x86), 'the same files go into both');
});

test('the extension file names the arm64 library that the build writes', () => {
  const ext = read('project/mgba.gdextension');
  for (const tag of ['linux.release.arm64', 'linux.debug.arm64']) assert.ok(ext.includes(`${tag} = "res://bin/${SO}"`), tag);
  assert.ok(ext.includes('linux.x86_64 = "res://bin/libmgba_godot.linux.template_release.x86_64.so"'));
  assert.match(read('build.sh'), /--linux-arm64\) TARGET=linux-arm64/);
  assert.match(read('build.sh'), /-DCMAKE_SYSTEM_PROCESSOR=aarch64/); // godot-cpp names the file after it
  assert.ok(read('native-stamp.sh').includes(`linux-arm64) echo ${SO}`));
  assert.match(read('export.sh'), /--linux-arm64/);
  assert.match(read('build-linux-portable.sh'), /--arm64\) TARGET=--linux-arm64/);
});

test('NEON is switched on for Linux on aarch64, not only on Android', () => {
  assert.match(read('CMakeLists.txt'), /if\(AEC3_CPU MATCHES "aarch64\|arm64"\)[^\n]*\n\s*target_compile_definitions\(aec3 PUBLIC WEBRTC_ARCH_ARM64 WEBRTC_HAS_NEON\)/);
});

test('a release does not build, require or pack the arm64 package', (t) => {
  assert.match(read('native-stamp.sh'), /for t in linux windows android; do/);
  if (!existsSync(path('release.sh'))) return t.skip('this tree has no release script');
  assert.doesNotMatch(read('release.sh'), /arm64/);
});
