// SPDX-License-Identifier: GPL-3.0-or-later
// The engine's has_method() answers false for every Java method of an Android plugin (JNISingleton), so the app asks through
// android_plugin.gd. Up to 0.1.0-alpha.4 it did not, and on a phone no update could be installed from the app. Run: node --test portal/android-plugin.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { join, dirname, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const PROJECT = join(HERE, 'project');
const JAVA = join(HERE, 'android/local_hotspot/src/com/tetherwalk/localhotspot/LocalHotspot.java');

const javaMethods = [...readFileSync(JAVA, 'utf8').matchAll(/@UsedByGodot\s+public\s+(?:synchronized\s+)?\w+\s+(\w+)\(/g)].map(m => m[1]);
const scripts = readdirSync(PROJECT, { recursive: true }).map(String)
  .filter(f => f.endsWith('.gd') && !/^(tests|addons)[\\/]/.test(f) && f !== 'android_plugin.gd');

test('the plugin\'s methods are read from its source', () => {
  for (const m of ['install_apk', 'share_file', 'share_text', 'wifi_links', 'open_settings', 'exit_reasons', 'stop'])
    assert.ok(javaMethods.includes(m), m);
});

test('no script asks has_method() about a Java method of the plugin', () => {
  const bad = [];
  for (const f of scripts) {
    for (const m of readFileSync(join(PROJECT, f), 'utf8').matchAll(/has_method\(&?"(\w+)"\)/g))
      if (javaMethods.includes(m[1])) bad.push(`${relative(HERE, join(PROJECT, f))}: ${m[1]}`);
  }
  assert.deepEqual(bad, []);
});

test('every method asked for through android_plugin.gd exists in the plugin', () => {
  let asked = 0;
  for (const f of scripts)
    for (const m of readFileSync(join(PROJECT, f), 'utf8').matchAll(/AndroidPlugin\.has\([^,()]+, "(\w+)"\)/g)) {
      asked++;
      assert.ok(javaMethods.includes(m[1]), `${f}: ${m[1]}`);
    }
  assert.ok(asked >= 8, `only ${asked} found`);
});
