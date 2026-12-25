// SPDX-License-Identifier: GPL-3.0-or-later

// The macOS build from source: build.sh, the extension file and the stamp agree on the library's name, and a release does not ask
// for it. Static checks on the files; nothing is built.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const read = (f) => readFileSync(fileURLToPath(new URL(`./${f}`, import.meta.url)), 'utf8');

test('the extension file names the macOS libraries that the build writes', () => {
  const ext = read('project/mgba.gdextension');
  for (const arch of ['arm64', 'x86_64']) assert.ok(ext.includes(`macos.${arch} = "res://bin/libmgba_godot.macos.template_release.${arch}.dylib"`), arch);
  assert.match(read('build.sh'), /--macos\) TARGET=macos/);
  assert.match(read('build.sh'), /-DCMAKE_OSX_ARCHITECTURES=\$\(uname -m\)/); // godot-cpp names the file after it
  assert.ok(read('native-stamp.sh').includes('macos) echo "libmgba_godot.macos.template_release.$(uname -m).dylib"'));
});

test('a release does not ask for the macOS library', () => {
  assert.match(read('native-stamp.sh'), /for t in linux windows android; do/);
});
