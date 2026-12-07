// SPDX-License-Identifier: GPL-3.0-or-later

// Publishes a build into the LOCAL update manifest (self-update). Nothing here leaves the machine:
// it copies the files into a folder, writes manifest.json beside them (relative urls, sha256, size) and can serve that folder over the
// LAN or Tailscale for the portal's `update_source = local`.
//   sh tools/update-local.sh <apk|-> <zip|-> [--version N] [--notes "text"] [--dir D] [--force]
//   sh tools/update-local.sh serve [--port 8099] [--dir D]
// `-` leaves that platform as it was. The version is the build number: --version, else "build<N>" in a file name.
// Folder: --dir, else $COOP_UPDATE_DIR, else ~/.cache/tetherwalk-update.
import { createHash } from 'node:crypto';
import { copyFileSync, createReadStream, existsSync, mkdirSync, readFileSync, renameSync, statSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { networkInterfaces, homedir } from 'node:os';
import { basename, join, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

export const defaultDir = () => process.env.COOP_UPDATE_DIR || join(homedir(), '.cache', 'tetherwalk-update');

export function sha256File(path) {
  return createHash('sha256').update(readFileSync(path)).digest('hex');
}

// The build number from a file name like Tetherwalk-build2410.apk; null when there is none
export function versionFromName(name) {
  const m = /build[-_]?(\d+(?:\.\d+)*)/i.exec(basename(name));
  return m ? m[1] : null;
}

const cmp = (a, b) => {
  const x = a.split('.').map(Number), y = b.split('.').map(Number);
  for (let i = 0; i < Math.max(x.length, y.length); i++) { const d = (x[i] ?? 0) - (y[i] ?? 0); if (d) return Math.sign(d); }
  return 0;
};

// Copies the files into `dir`, merges them into manifest.json and returns the manifest. Throws on a bad input.
export function publish({ apk, zip, version, notes = '', dir = defaultDir(), force = false }) {
  const files = { android: apk && apk !== '-' ? apk : null, windows: zip && zip !== '-' ? zip : null };
  if (!files.android && !files.windows) throw new Error('give an APK, a zip or both');
  if (files.android && !files.android.toLowerCase().endsWith('.apk')) throw new Error(`not an .apk: ${files.android}`);
  if (files.windows && !files.windows.toLowerCase().endsWith('.zip')) throw new Error(`not a .zip: ${files.windows}`);
  for (const f of Object.values(files)) if (f && !existsSync(f)) throw new Error(`missing file: ${f}`);
  const v = version ?? versionFromName(files.android ?? '') ?? versionFromName(files.windows ?? '');
  if (!v || !/^\d+(\.\d+)*$/.test(String(v))) throw new Error('no version: pass --version N or name the files ...build<N>...');
  mkdirSync(dir, { recursive: true });
  const path = join(dir, 'manifest.json');
  const old = existsSync(path) ? JSON.parse(readFileSync(path, 'utf8')) : null;
  if (old && !force && cmp(String(v), String(old.version)) < 0) throw new Error(`version ${v} is older than the published ${old.version} (use --force)`);
  const keep = old && String(old.version) === String(v) ? old.files ?? {} : {}; // the same version may get its second file later
  const out = { version: String(v), name: `build ${v}`, notes, files: { ...keep } };
  for (const [plat, src] of Object.entries(files)) {
    if (!src) continue;
    const name = `Tetherwalk-build${v}${plat === 'android' ? '.apk' : '.zip'}`;
    const dest = join(dir, name);
    copyFileSync(src, dest);
    out.files[plat] = { url: name, sha256: sha256File(dest), size: statSync(dest).size };
  }
  writeFileSync(path + '.tmp', JSON.stringify(out, null, 2) + '\n');
  renameSync(path + '.tmp', path); // a phone reading it never sees half a manifest
  return out;
}

// A static server for the folder (GET only, no listing, no path outside it). Returns the http.Server (not yet listening).
export function serve(dir) {
  const root = resolve(dir);
  return createServer((req, res) => {
    const name = decodeURIComponent((req.url ?? '/').split('?')[0]).replace(/^\/+/, '');
    const file = resolve(root, name);
    if (req.method !== 'GET' || !name || !file.startsWith(root + sep) || !existsSync(file) || !statSync(file).isFile()) {
      res.writeHead(404); res.end('not found'); return;
    }
    res.writeHead(200, { 'content-length': statSync(file).size, 'content-type': file.endsWith('.json') ? 'application/json' : 'application/octet-stream' });
    createReadStream(file).pipe(res);
  });
}

const lanAddresses = () => Object.values(networkInterfaces()).flat().filter((i) => i && i.family === 'IPv4' && !i.internal).map((i) => i.address);

function main(argv) {
  const opt = { dir: defaultDir(), port: 8099, force: false };
  const pos = [];
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--version') opt.version = argv[++i];
    else if (a === '--notes') opt.notes = argv[++i];
    else if (a === '--dir') opt.dir = argv[++i];
    else if (a === '--port') opt.port = Number(argv[++i]);
    else if (a === '--force') opt.force = true;
    else pos.push(a);
  }
  if (pos[0] === 'serve') {
    if (!existsSync(join(opt.dir, 'manifest.json'))) { console.error(`no manifest.json in ${opt.dir}: publish a build first`); return 1; }
    serve(opt.dir).listen(opt.port, '0.0.0.0', () => {
      console.log(`serving ${opt.dir}; set the app's [portal] update_source = local and update_url to one of:`);
      for (const ip of lanAddresses()) console.log(`  http://${ip}:${opt.port}/manifest.json`);
    });
    return null; // keeps running
  }
  if (pos.length < 1 || pos.length > 2) { console.error('usage: update-local.sh <apk|-> <zip|-> [--version N] [--notes text] [--dir D] [--force]  |  update-local.sh serve [--port N] [--dir D]'); return 2; }
  try {
    const m = publish({ apk: pos[0], zip: pos[1], version: opt.version, notes: opt.notes, dir: opt.dir, force: opt.force });
    console.log(`published version ${m.version} in ${opt.dir}: ${Object.keys(m.files).join(', ')}`);
    return 0;
  } catch (e) { console.error(e.message); return 1; }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const code = main(process.argv.slice(2));
  if (code !== null) process.exit(code);
}
