// SPDX-License-Identifier: GPL-3.0-or-later

// NIGHT-apk: the settings that took the Android APK from about 85 MB to about 30 MB stay in place.
// The Godot editor rewrites export_presets.cfg when a preset is saved, and portal/export.sh owns the Gradle tweak, so both are pinned here;
// the export itself checks the built APK (portal/export.sh step 5: the engine, the extension and classes.dex are deflated).
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');

// the [preset.N.options] section of the preset named `name`, as key -> raw value
function presetOptions(cfg, name) {
  const n = [...cfg.matchAll(/^\[preset\.(\d+)\]\s*\nname="([^"]*)"/gm)].find((m) => m[2] === name)?.[1];
  assert.ok(n !== undefined, `export_presets.cfg has a preset named ${name}`);
  const body = cfg.split(`[preset.${n}.options]`)[1].split(/^\[/m)[0];
  return Object.fromEntries([...body.matchAll(/^([\w/.-]+)=(.*)$/gm)].map((m) => [m[1], m[2]]));
}

test('the Android preset compresses the native libraries (75 MB stored, 25 MB deflated)', () => {
  const o = presetOptions(readFileSync(join(ROOT, 'portal', 'project', 'export_presets.cfg'), 'utf8'), 'Android');
  assert.equal(o['gradle_build/use_gradle_build'], 'true', 'the option only exists for Gradle builds');
  assert.equal(o['gradle_build/compress_native_libraries'], 'true');
  assert.equal(o['architectures/arm64-v8a'], 'true');
});

test('portal/export.sh compresses classes.dex and checks the APK stores nothing big uncompressed', () => {
  const sh = readFileSync(join(ROOT, 'portal', 'export.sh'), 'utf8');
  assert.match(sh, /dex \{ useLegacyPackaging true \}/);
  assert.match(sh, /for want in "lib\/arm64-v8a\/libgodot_android\.so" "lib\/arm64-v8a\/\$SO" classes\.dex; do/);
  assert.match(sh, /grep -q " Defl:"/);
});

test('portal/project/fonts stays under 850 KB and holds the static fonts of the Latin, Cyrillic and Korean letters and their licences', () => {
  const dir = join(ROOT, 'portal', 'project', 'fonts');
  const files = readdirSync(dir).filter((f) => !f.endsWith('.import'));
  const total = files.reduce((n, f) => n + statSync(join(dir, f)).size, 0);
  assert.ok(total < 850 * 1024, `fonts/ is ${total} bytes, the limit is ${850 * 1024}`);
  assert.deepEqual(files.sort(), ['AtkinsonHyperlegibleNext-Bold.ttf', 'AtkinsonHyperlegibleNext-Regular.ttf', 'NotoSansCyrillic-Bold.ttf', 'NotoSansCyrillic-Regular.ttf', 'NotoSansHangul-Bold.otf', 'NotoSansHangul-Regular.otf']);
  for (const f of files) assert.equal(readFileSync(join(dir, f)).subarray(0, 4).toString('latin1'), f.endsWith('.otf') ? 'OTTO' : '\0\x01\0\0', `${f} is a font of its kind`);
  assert.match(readFileSync(join(ROOT, 'portal', 'licenses', 'OFL-AtkinsonHyperlegibleNext.txt'), 'utf8'), /SIL OPEN FONT LICENSE Version 1\.1/);
  assert.match(readFileSync(join(ROOT, 'portal', 'licenses', 'OFL-NotoSans.txt'), 'utf8'), /SIL OPEN FONT LICENSE Version 1\.1/);
  assert.match(readFileSync(join(ROOT, 'portal', 'licenses', 'OFL-NotoSansCJK.txt'), 'utf8'), /SIL Open Font License, Version 1\.1/);
  assert.match(readFileSync(join(ROOT, 'portal', 'NOTICE.txt'), 'utf8'), /Atkinson Hyperlegible Next[\s\S]*OFL-AtkinsonHyperlegibleNext\.txt/);
  assert.match(readFileSync(join(ROOT, 'portal', 'NOTICE.txt'), 'utf8'), /Noto Sans[\s\S]*OFL-NotoSans\.txt/);
  assert.match(readFileSync(join(ROOT, 'portal', 'NOTICE.txt'), 'utf8'), /Noto Sans CJK KR[\s\S]*OFL-NotoSansCJK\.txt/);
});

test('portal/export.sh copies the font licence into the release licenses/ folder and checks it is not empty', () => {
  const sh = readFileSync(join(ROOT, 'portal', 'export.sh'), 'utf8');
  assert.match(sh, /cp "\$P\/licenses\/OFL-AtkinsonHyperlegibleNext\.txt" "\$1\/licenses\/OFL-AtkinsonHyperlegibleNext\.txt"/);
  assert.match(sh, /for f in [^;]*\bOFL-AtkinsonHyperlegibleNext\.txt\b[^;]*; do/);
});
