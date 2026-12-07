// SPDX-License-Identifier: GPL-3.0-or-later

// tools/sign-manifest.mjs: the signature round trip with a throwaway key generated here (no real key anywhere), tampering, and the CLI.
import test from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { mkdtempSync, writeFileSync, readFileSync, rmSync, symlinkSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { signManifest, verifyManifest, publicKeyHex, signedMessage, appPublicKey } from './sign-manifest.mjs';

const TOOL = fileURLToPath(new URL('./sign-manifest.mjs', import.meta.url));
const manifest = { version: 2410, name: 'b', files: { android: { url: 'a.apk', sha256: 'a'.repeat(64), size: 3 }, windows: { url: 'w.zip', sha256: 'B'.repeat(64) } } };

test('sign and verify with a throwaway key; any change breaks it', () => {
  const seed = randomBytes(32).toString('hex');
  const pub = publicKeyHex(seed);
  const sig = signManifest(manifest, seed);
  assert.equal(sig.length, 128);
  assert.ok(verifyManifest(manifest, sig, pub));
  assert.ok(!verifyManifest({ ...manifest, version: 2411 }, sig, pub));
  assert.ok(!verifyManifest({ ...manifest, files: { ...manifest.files, android: { ...manifest.files.android, sha256: 'c'.repeat(64) } } }, sig, pub));
  assert.ok(!verifyManifest(manifest, sig, publicKeyHex(randomBytes(32).toString('hex'))));
});

test('the signed text is the one update_check.gd builds', () => {
  assert.equal(signedMessage(manifest).toString(), `tetherwalk-manifest-v1\nversion=2410\nandroid=${'a'.repeat(64)}:3\nwindows=${'b'.repeat(64)}:0\n`);
});

test('the CLI reads the key from a file or a variable and refuses a bad one', () => {
  const dir = mkdtempSync(join(tmpdir(), 'signm-'));
  try {
    const seed = randomBytes(32).toString('hex');
    writeFileSync(join(dir, 'm.json'), JSON.stringify(manifest));
    writeFileSync(join(dir, 'k'), seed + '\n');
    let r = spawnSync('node', [TOOL, join(dir, 'm.json'), '--key-file', join(dir, 'k'), '--out', join(dir, 's.json')], { encoding: 'utf8' });
    assert.equal(r.status, 0, r.stderr);
    const signed = JSON.parse(readFileSync(join(dir, 's.json'), 'utf8'));
    assert.ok(verifyManifest(manifest, signed.signature, publicKeyHex(seed)));
    r = spawnSync('node', [TOOL, join(dir, 'm.json'), '--key-env', 'SIGN_KEY', '--notes-line'], { encoding: 'utf8', env: { ...process.env, SIGN_KEY: seed } });
    assert.equal(r.status, 0, r.stderr);
    assert.match(r.stdout, /^signature: [0-9a-f]{128}\n$/);
    r = spawnSync('node', [TOOL, join(dir, 'm.json'), '--key-env', 'SIGN_KEY'], { encoding: 'utf8', env: { ...process.env, SIGN_KEY: 'nothex' } });
    assert.notEqual(r.status, 0);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('--app-key and --check-key accept only the key whose public half the app embeds', () => {
  const dir = mkdtempSync(join(tmpdir(), 'signm-'));
  try {
    const seed = randomBytes(32).toString('hex');
    const other = randomBytes(32).toString('hex');
    const gd = join(dir, 'update_check.gd');
    const embed = (hex) => writeFileSync(gd, `extends RefCounted\nconst PUBLIC_KEY_HEX := "${hex}"\n`);
    writeFileSync(join(dir, 'm.json'), JSON.stringify(manifest));
    const run = (key, ...args) => spawnSync('node', [TOOL, ...args, '--key-env', 'SIGN_KEY', '--app-key', gd], { encoding: 'utf8', env: { ...process.env, SIGN_KEY: key } });
    embed(publicKeyHex(seed));
    assert.equal(run(seed, '--check-key').status, 0);
    assert.equal(run(seed, join(dir, 'm.json'), '--notes-line').stdout, `signature: ${signManifest(manifest, seed)}\n`);
    for (const r of [run(other, '--check-key'), run(other, join(dir, 'm.json'), '--notes-line')]) {
      assert.equal(r.status, 1);
      assert.equal(r.stdout, '');
      assert.match(r.stderr, /does not verify against the public key the app embeds/);
      assert.ok(!r.stderr.includes(other));
    }
    embed('0'.repeat(64));
    assert.equal(run(seed, '--check-key').status, 1);
    writeFileSync(gd, 'extends RefCounted\n');
    assert.equal(run(seed, '--check-key').status, 1);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('the app file holds a public key the tool can read', () => {
  assert.match(appPublicKey(fileURLToPath(new URL('../portal/project/update_check.gd', import.meta.url))), /^[0-9a-f]{64}$/);
});

test('run through a symlinked folder, the tool still signs', { skip: process.platform === 'win32' }, () => {
  const dir = mkdtempSync(join(tmpdir(), 'signm-'));
  try {
    symlinkSync(dirname(TOOL), join(dir, 'link'));
    writeFileSync(join(dir, 'm.json'), JSON.stringify(manifest));
    const r = spawnSync('node', [join(dir, 'link', 'sign-manifest.mjs'), join(dir, 'm.json'), '--key-env', 'SIGN_KEY', '--notes-line'],
      { encoding: 'utf8', env: { ...process.env, SIGN_KEY: randomBytes(32).toString('hex') } });
    assert.match(r.stdout, /^signature: [0-9a-f]{128}\n$/);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});
