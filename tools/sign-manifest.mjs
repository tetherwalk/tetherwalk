#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Signs a release manifest (portal/project/update_check.gd verifies it;.md has the release step).
//   node tools/sign-manifest.mjs manifest.json [--key-file PATH | --key-env NAME] [--out signed.json] [--notes-line] [--app-key GD]
//   node tools/sign-manifest.mjs --check-key --app-key GD [--key-file PATH | --key-env NAME]
// --app-key takes the app's update_check.gd: nothing is written unless the signature verifies against the public key it embeds.
// --check-key signs no manifest: its exit code says whether this private key belongs to that public key.
// The private key is a 32-byte Ed25519 seed written as 64 hex characters, read at run time from a file or an environment variable. It is
// never stored in this repository. The signature (128 hex chars) goes into the manifest's "signature" field, or with --notes-line it is
// printed as the "signature: <hex>" line a GitHub release needs in its notes.
// The signed text must stay identical to signed_message() in update_check.gd.
import { createPrivateKey, createPublicKey, sign, verify } from 'node:crypto';
import { readFileSync, realpathSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

export const SIGNED_PREFIX = 'tetherwalk-manifest-v1';
const PLATFORMS = ['android', 'windows'];
const PKCS8_ED25519 = Buffer.from('302e020100300506032b657004220420', 'hex');
const SPKI_ED25519 = Buffer.from('302a300506032b6570032100', 'hex');

// Same version text as update_check.gd's version_text (a JSON 2410 and "2410" are the same)
const versionText = (v) => String(v).trim();

export function signedMessage(manifest) {
  let t = `${SIGNED_PREFIX}\nversion=${versionText(manifest.version)}\n`;
  for (const p of PLATFORMS) {
    const f = manifest.files?.[p];
    if (!f) continue;
    const sha = String(f.sha256 ?? '').trim().toLowerCase();
    if (!/^[0-9a-f]{64}$/.test(sha)) throw new Error(`manifest: no valid sha256 for ${p}`);
    t += `${p}=${sha}:${Math.max(0, Math.trunc(Number(f.size ?? 0)) || 0)}\n`;
  }
  return Buffer.from(t, 'utf8');
}

function privateKeyFromSeed(seedHex) {
  const hex = String(seedHex).trim();
  if (!/^[0-9a-fA-F]{64}$/.test(hex)) throw new Error('the private key must be 64 hex characters (a 32-byte Ed25519 seed)');
  return createPrivateKey({ key: Buffer.concat([PKCS8_ED25519, Buffer.from(hex, 'hex')]), format: 'der', type: 'pkcs8' });
}

export function publicKeyHex(seedHex) {
  const der = createPublicKey(privateKeyFromSeed(seedHex)).export({ format: 'der', type: 'spki' });
  return Buffer.from(der).subarray(SPKI_ED25519.length).toString('hex');
}

export function signManifest(manifest, seedHex) {
  return sign(null, signedMessage(manifest), privateKeyFromSeed(seedHex)).toString('hex');
}

export function verifyManifest(manifest, sigHex, pubHex) {
  const pub = createPublicKey({ key: Buffer.concat([SPKI_ED25519, Buffer.from(pubHex, 'hex')]), format: 'der', type: 'spki' });
  return verify(null, signedMessage(manifest), pub, Buffer.from(sigHex, 'hex'));
}

// The public key a build of this update_check.gd accepts; throws when it holds no real one (all zeros means "unsigned")
export function appPublicKey(gdPath) {
  const m = /^const PUBLIC_KEY_HEX\s*:?=\s*"([0-9a-fA-F]{64})"/m.exec(readFileSync(gdPath, 'utf8'));
  if (!m || /^0{64}$/.test(m[1])) throw new Error(`no public key (PUBLIC_KEY_HEX) in ${gdPath}`);
  return m[1].toLowerCase();
}

function main(argv) {
  const args = { _: [] };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--key-file' || a === '--key-env' || a === '--out' || a === '--app-key') args[a.slice(2)] = argv[++i];
    else if (a === '--notes-line') args.notes = true;
    else if (a === '--check-key') args.check = true;
    else args._.push(a);
  }
  if (args._.length !== (args.check ? 0 : 1) || (args.check && !args['app-key']) || (!args['key-file'] === !args['key-env'])) {
    console.error('usage: node tools/sign-manifest.mjs (manifest.json [--out signed.json] [--notes-line] | --check-key) (--key-file PATH | --key-env NAME) [--app-key update_check.gd]');
    return 2;
  }
  const seed = args['key-file'] ? readFileSync(args['key-file'], 'utf8') : process.env[args['key-env']];
  if (!seed) { console.error('no private key found at the given file or variable'); return 2; }
  const manifest = args.check ? { version: 0, files: {} } : JSON.parse(readFileSync(args._[0], 'utf8'));
  delete manifest.signature;
  const sig = signManifest(manifest, seed);
  if (args['app-key'] && !verifyManifest(manifest, sig, appPublicKey(args['app-key']))) {
    console.error(`error: the signature does not verify against the public key the app embeds (${args['app-key']}): wrong private key`);
    return 1;
  }
  if (args.check) return 0;
  if (args.notes){ console.log(`signature: ${sig}`); return 0; }
  const out = JSON.stringify({ ...manifest, signature: sig }, null, 2) + '\n';
  if (args.out) writeFileSync(args.out, out); else process.stdout.write(out);
  console.error(`signed with public key ${publicKeyHex(seed)}`);
  return 0;
}

// realpath: run through a symlinked folder, a plain comparison would skip main() and exit 0 having signed nothing
if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try { process.exitCode = main(process.argv.slice(2)); } catch (e) { console.error(`error: ${e.message}`); process.exitCode = 1; }
}
