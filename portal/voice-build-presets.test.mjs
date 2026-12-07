// SPDX-License-Identifier: GPL-3.0-or-later

// The release Android preset carries no RECORD_AUDIO, the voice-test preset does, and the shipped scope stays as it was.
// Static checks on the export presets and on export.sh; the built APKs are checked by export.sh itself (aapt permissions).
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const proj = (f) => readFileSync(fileURLToPath(new URL(`./project/${f}`, import.meta.url)), 'utf8');
const exportSh = readFileSync(fileURLToPath(new URL('./export.sh', import.meta.url)), 'utf8');

// the presets as { name, options{} }
function presets() {
  const out = [];
  let cur = null;
  let inOptions = false;
  for (const line of proj('export_presets.cfg').split('\n')) {
    if (/^\[preset\.\d+\]$/.test(line)) { cur = { opts: {} }; out.push(cur); inOptions = false; continue; }
    if (/^\[preset\.\d+\.options\]$/.test(line)) { inOptions = true; continue; }
    const m = line.match(/^([\w/-]+)=(.*)$/);
    if (!m || !cur) continue;
    if (inOptions) cur.opts[m[1]] = m[2]; else cur[m[1]] = m[2];
  }
  return out;
}
const byName = (n) => presets().find((p) => p.name === `"${n}"`);

test('the release Android preset has no RECORD_AUDIO and the voice-test preset has it', () => {
  const shipped = byName('Android');
  const voiceTest = byName('Android voice test');
  assert.ok(shipped && voiceTest, 'both presets exist');
  assert.equal(shipped.opts['permissions/record_audio'], 'false');
  assert.equal(voiceTest.opts['permissions/record_audio'], 'true');
  // the voice-test build is the same app as the shipped one (same package and label), so Android installs it as an update and keeps the data
  assert.equal(voiceTest.opts['package/unique_name'], shipped.opts['package/unique_name'], 'same package id');
  assert.equal(voiceTest.opts['package/name'], shipped.opts['package/name'], 'same label');
  // only the output path stays separate
  assert.notEqual(voiceTest.export_path, shipped.export_path);
  // the network permissions the voice and the rooms need are the same in both
  for (const k of ['permissions/internet', 'permissions/access_network_state', 'permissions/access_wifi_state']) {
    assert.equal(voiceTest.opts[k], 'true');
    assert.equal(shipped.opts[k], 'true');
  }
  assert.equal(voiceTest.opts['architectures/arm64-v8a'], 'true');
  assert.equal(voiceTest.exclude_filter, shipped.exclude_filter);
  assert.equal(voiceTest.include_filter, shipped.include_filter);
});

test('no other preset asks for the microphone', () => {
  for (const p of presets()) {
    if (p.name === '"Android voice test"') continue;
    assert.notEqual(p.opts['permissions/record_audio'], 'true', p.name);
  }
});

test('the voice_mic feature goes with RECORD_AUDIO: the app shows voice only in an APK that can record', () => {
  assert.match(proj('voice_perm.gd'), /^const FEATURE := "voice_mic"/m);
  for (const p of presets().filter((q) => q.platform === '"Android"')) {
    const tagged = p.custom_features.replaceAll('"', '').split(',').includes('voice_mic');
    assert.equal(tagged, p.opts['permissions/record_audio'] === 'true', p.name);
  }
});

test('the shipped scope is unchanged: online rooms stay off in the source tree', () => {
  assert.match(proj('beta_scope.gd'), /^const ONLINE_ROOMS_OFFERED := false/m);
  assert.match(proj('portal.gd'), /^const DEFAULT_SERVER := "127\.0\.0\.1:7777"/m);
});

test('export.sh switches voice on only for --voice-test, and restores what it edits', () => {
  assert.match(exportSh, /"\$\{2:-\}" != "--voice-test"/);
  assert.match(exportSh, /if \[ "\$VOICE_TEST" = 1 \]; then\n\s+RELAY=/);
  assert.match(exportSh, /ONLINE_ROOMS_OFFERED := true/);
  assert.match(exportSh, /beta_scope\.gd\.bak" \] \|\| mv/); // the trap puts the files back
  assert.match(exportSh, /the release APK must not hold RECORD_AUDIO/);
  assert.match(exportSh, /the voice test APK lacks RECORD_AUDIO/);
});
