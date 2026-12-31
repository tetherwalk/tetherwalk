// SPDX-License-Identifier: GPL-3.0-or-later

// The invitation link of an online room, headless: portal/project/tests/check_invite_link.gd runs in Godot (no ROM, no scene)
// and prints "INV name=ok|FAIL" lines. Skips without Godot. The website's address is pinned to the one the web project keeps.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const scratch = scratchEnv('inv');
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';
const WEB = join(ROOT, 'web', 'src', 'site', 'paths.js');
const LINKS = join(ROOT, 'web', 'assetlinks.json');
const RELEASE = join(ROOT, 'portal', 'release.sh');

test('invite link: the site address is the website\'s own', { skip: existsSync(WEB) ? false : 'no web project in this tree' }, () => {
  const site = /const SITE := "([^"]+)"/.exec(readFileSync(join(PROJECT, 'invite_link.gd'), 'utf8'))[1];
  assert.ok(readFileSync(WEB, 'utf8').includes(`'${site}'`), `${site} is not in web/src/site/paths.js`);
});

// Android App Links: an https invitation opens the app when the APK asks for the site's /join and the site names the app and the
// certificate that signs it. A site that names another certificate, or none, only opens the page in the browser.
test('invite link: the APK asks Android for the invitation page, and only for it', () => {
  const site = /const SITE := "https:\/\/([^"]+)"/.exec(readFileSync(join(PROJECT, 'invite_link.gd'), 'utf8'))[1];
  const plugin = readFileSync(join(PROJECT, 'addons', 'local_hotspot', 'plugin.gd'), 'utf8');
  const filters = [...plugin.matchAll(/<intent-filter([^>]*)>([\s\S]*?)<\/intent-filter>/g)].filter((m) => m[2].includes('android:scheme="https"'));
  assert.equal(filters.length, 1);
  const [, attrs, body] = filters[0];
  assert.match(attrs, /android:autoVerify="true"/);
  for (const need of ['action.VIEW', 'category.DEFAULT', 'category.BROWSABLE']) assert.ok(body.includes(need), need);
  assert.deepEqual([...body.matchAll(/android:host="([^"]+)"/g)].map((m) => m[1]), [site]);
  assert.deepEqual([...body.matchAll(/android:(path\w*)="([^"]+)"/g)].map((m) => `${m[1]}=${m[2]}`), ['path=/join', 'path=/join/']);
});

test('invite link: the website names the app that may open its invitations', { skip: existsSync(LINKS) ? false : 'no web project in this tree' }, () => {
  const id = /^package\/unique_name="([^"]+)"/m.exec(readFileSync(join(PROJECT, 'export_presets.cfg'), 'utf8'))[1];
  const [entry, ...more] = JSON.parse(readFileSync(LINKS, 'utf8'));
  assert.equal(more.length, 0);
  assert.deepEqual(entry.relation, ['delegate_permission/common.handle_all_urls']);
  assert.equal(entry.target.namespace, 'android_app');
  assert.equal(entry.target.package_name, id);
  for (const f of entry.target.sha256_cert_fingerprints) assert.match(f, /^([0-9A-F]{2}:){31}[0-9A-F]{2}$/);
});

// One key signs every published APK: the release script keeps its digest as apksigner prints it, the website in Android's form.
test('invite link: the website names the certificate the published APKs are signed with', { skip: existsSync(LINKS) && existsSync(RELEASE) ? false : 'no web project or release script in this tree' }, () => {
  const digest = /^PUBLISHED_CERT=([0-9a-f]{64})$/m.exec(readFileSync(RELEASE, 'utf8'))[1];
  const [entry] = JSON.parse(readFileSync(LINKS, 'utf8'));
  assert.deepEqual(entry.target.sha256_cert_fingerprints, [digest.toUpperCase().match(/../g).join(':')]);
});

test('invite link: round trip, relays, hostile texts, missing game, command line', { skip, timeout: 120000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_invite_link.gd'], { encoding: 'utf8', timeout: 100000, windowsHide: true, env: scratch.env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('INV '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2000));
  assert.ok(lines.length > 20, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-1500));
  assert.equal(r.status, 0, text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('INV done (0 failed)')), lines.slice(-3).join('\n'));
});
