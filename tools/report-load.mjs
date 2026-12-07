#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Opens a tester's report bundle on this machine at the point where they got stuck.
//
//   node tools/report-load.mjs <bundle.zip> [--cp <id>] [--sav] [--slot 1-6] [--pair <second.zip>] [--scenario [name]] [--out <states folder>] [--force] [--keep] [--json]
//
// What it does: reads the zip (a minimal reader over node:zlib), checks the manifest and every file's sha1, finds the base dump by
// SHA-1 in this machine's paths.conf, finds the hack's patch by SHA-1 in the hacks folder (paths.conf `hacks=`, or COOP_HACKS) and applies it into a temporary
// image (outside git, removed on exit), then starts the windowless bench emulator on that game, loads the newest checkpoint (or --cp,
// or the battery save with --sav) and prints the map, position, party, money and badges. --slot n picks one of the six game slots of a
// format 3 bundle (1 and 2 keep meaning together and alone; a format 1 or 2 bundle only has those two); the bundle's slots are listed first. --scenario also writes the state as a boot
// state for the scenario runner (default folder .local-report/states): `node harness/run.mjs --boot-state <file> pNN`.
// It never writes into the ROM folder or the hacks folder. Nothing of the bundle is printed from portal.cfg but its size.
import { createHash } from 'node:crypto';
import { deflateRawSync, inflateRawSync, crc32 } from 'node:zlib';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync, copyFileSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { basename, dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { spawnSync } from 'node:child_process';
import { readConf, romsDir, configPath } from './local-paths.mjs';
import { apply } from '../harness/lib/patch.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = resolve(HERE, '..');
export const KNOWN_FORMAT = 3; // 3 carries all six game slots and the slot sidecar; 2 added the second slot; format 1 (one slot) is still read as slot 1
export const MAX_SLOTS = 6;
export const OLDEST_FORMAT = 1;
export const sha1 = (b) => createHash('sha1').update(b).digest('hex');

// ---- zip: a minimal reader and writer (stored or deflate; the writer is for the tests and for tools that make a bundle)
const MAX_ENTRY = 256 * 1024 * 1024;
export function readZip(buf) {
  let eocd = -1;
  for (let i = buf.length - 22; i >= Math.max(0, buf.length - 22 - 65535); i--) if (buf.readUInt32LE(i) === 0x06054b50) { eocd = i; break; }
  if (eocd < 0) throw new Error('not a zip file (no end-of-directory record)');
  const count = buf.readUInt16LE(eocd + 10);
  let p = buf.readUInt32LE(eocd + 16);
  const out = new Map();
  for (let n = 0; n < count; n++) {
    if (p + 46 > buf.length || buf.readUInt32LE(p) !== 0x02014b50) throw new Error('damaged zip directory');
    const flags = buf.readUInt16LE(p + 8), method = buf.readUInt16LE(p + 10), csize = buf.readUInt32LE(p + 20), usize = buf.readUInt32LE(p + 24);
    const nlen = buf.readUInt16LE(p + 28), xlen = buf.readUInt16LE(p + 30), clen = buf.readUInt16LE(p + 32), lho = buf.readUInt32LE(p + 42);
    const name = buf.toString('utf8', p + 46, p + 46 + nlen);
    p += 46 + nlen + xlen + clen;
    if (name.endsWith('/')) continue;
    if (flags & 1) throw new Error(`${name}: encrypted entries are not supported`);
    if (/^\/|\\|(^|\/)\.\.(\/|$)|^[A-Za-z]:/.test(name)) throw new Error(`refused entry path: ${name}`);
    if (usize > MAX_ENTRY) throw new Error(`${name}: entry too large`);
    if (lho + 30 > buf.length || buf.readUInt32LE(lho) !== 0x04034b50) throw new Error(`${name}: damaged local header`);
    const start = lho + 30 + buf.readUInt16LE(lho + 26) + buf.readUInt16LE(lho + 28);
    const raw = buf.subarray(start, start + csize);
    if (raw.length !== csize) throw new Error(`${name}: cut short`);
    let data;
    if (method === 0) data = raw;
    else if (method === 8) data = inflateRawSync(raw, { maxOutputLength: MAX_ENTRY });
    else throw new Error(`${name}: unsupported compression method ${method}`);
    if (data.length !== usize) throw new Error(`${name}: size does not match its directory entry`);
    if (crc32(data) !== buf.readUInt32LE(p - nlen - xlen - clen - 46 + 16)) throw new Error(`${name}: crc32 mismatch`);
    out.set(name, Buffer.from(data));
  }
  return out;
}

// entries: Map or object of path -> Buffer|string. Deflates what it shrinks.
export function writeZip(entries) {
  const files = [], dir = [];
  let off = 0;
  for (const [name, v] of entries instanceof Map ? entries : Object.entries(entries)) {
    const data = Buffer.isBuffer(v) ? v : Buffer.from(v), def = deflateRawSync(data), useDef = def.length < data.length;
    const body = useDef ? def : data, nm = Buffer.from(name), crc = crc32(data);
    const lh = Buffer.alloc(30);
    lh.writeUInt32LE(0x04034b50, 0); lh.writeUInt16LE(20, 4); lh.writeUInt16LE(useDef ? 8 : 0, 8);
    lh.writeUInt32LE(crc, 14); lh.writeUInt32LE(body.length, 18); lh.writeUInt32LE(data.length, 22); lh.writeUInt16LE(nm.length, 26);
    const ch = Buffer.alloc(46);
    ch.writeUInt32LE(0x02014b50, 0); ch.writeUInt16LE(20, 4); ch.writeUInt16LE(20, 6); ch.writeUInt16LE(useDef ? 8 : 0, 10);
    ch.writeUInt32LE(crc, 16); ch.writeUInt32LE(body.length, 20); ch.writeUInt32LE(data.length, 24); ch.writeUInt16LE(nm.length, 28);
    ch.writeUInt32LE(off, 42);
    files.push(lh, nm, body); dir.push(ch, nm);
    off += 30 + nm.length + body.length;
  }
  const cd = Buffer.concat(dir), end = Buffer.alloc(22);
  end.writeUInt32LE(0x06054b50, 0); end.writeUInt16LE(dir.length / 2, 8); end.writeUInt16LE(dir.length / 2, 10);
  end.writeUInt32LE(cd.length, 12); end.writeUInt32LE(off, 16);
  return Buffer.concat([...files, cd, end]);
}

// ---- the bundle
// -> { manifest, files: Map, problems: [string], extras: [string] }. Throws only when there is no usable manifest.
export function readBundle(path) {
  const files = readZip(readFileSync(path));
  const mb = files.get('manifest.json');
  if (!mb) throw new Error('the bundle has no manifest.json');
  let manifest;
  try { manifest = JSON.parse(mb.toString('utf8')); } catch (x) { throw new Error(`manifest.json is not valid JSON (${x.message})`); }
  if (!manifest || typeof manifest !== 'object') throw new Error('manifest.json is not an object');
  if (manifest.format > KNOWN_FORMAT) throw new Error(`the bundle is format ${manifest.format}; this tool reads up to ${KNOWN_FORMAT} (update the tool)`);
  if (!Number.isInteger(manifest.format) || manifest.format < OLDEST_FORMAT) throw new Error(`manifest.json says format ${JSON.stringify(manifest.format)}, expected ${OLDEST_FORMAT} to ${KNOWN_FORMAT}`);
  if (!manifest.rom || typeof manifest.rom !== 'object') throw new Error('manifest.json has no "rom" record');
  const problems = [], listed = new Set(['manifest.json']);
  for (const f of Array.isArray(manifest.files) ? manifest.files : []) {
    listed.add(f.path);
    const d = files.get(f.path);
    if (!d) problems.push(`${f.path}: listed in the manifest but missing from the zip`);
    else if (d.length !== f.bytes) problems.push(`${f.path}: ${d.length} bytes, the manifest says ${f.bytes}`);
    else if (sha1(d) !== f.sha1) problems.push(`${f.path}: sha1 does not match the manifest`);
  }
  return { manifest, files, problems, extras: [...files.keys()].filter((k) => !listed.has(k)) };
}

// The file-name tag of a game slot, as portal/project/rom_library.gd slot_tag: "" (1), ".solo" (2), ".s3" ... ".s6"
export const slotTag = (n) => (n === 1 ? '' : n === 2 ? '.solo' : `.s${n}`);

// Which game slot a path in the bundle belongs to: 2 for the "alone" files (saves/<sha1>.solo.sav, checkpoints/<sha1>.solo/), 3 to 6 for
// the ".sN" ones, 1 for the plain ones; 0 for a path that is no one slot's (the sidecar saves/<sha1>.slots.json, portal.cfg, crash.txt).
export function slotOfPath(path) {
  const m = /^(?:saves\/([^/]+)\.sav|checkpoints\/([^/]+)\/.*)$/.exec(path);
  if (!m) return 0;
  const t = /^[0-9a-f]{40}(\.solo|\.s([3-6]))?$/.exec(m[1] ?? m[2]);
  if (!t) return 1; // a name this reader does not know: slot 1, as before
  return t[1] === undefined ? 1 : t[1] === '.solo' ? 2 : Number(t[2]);
}

// The sidecar of the bundle's game (saves/<sha1>.slots.json) as an object, null when there is none or it is not readable
export function sidecarOf(bundle) {
  const f = bundle.files.get(`saves/${bundle.manifest.rom.sha1}.slots.json`);
  if (!f) return null;
  try { const j = JSON.parse(f.toString('utf8')); return j && typeof j === 'object' && j.slots && typeof j.slots === 'object' ? j : null; } catch { return null; }
}

// What the bundle holds per game slot of its game: [{ slot, kind, save (bytes of the battery file, 0 = none), checkpoints (.ss count), record }],
// slot order. `kind` comes from the sidecar record, else the old rule (2 = alone, any other = together).
export function bundleSlots(bundle) {
  const sha = bundle.manifest.rom.sha1, side = sidecarOf(bundle), out = [];
  for (let n = 1; n <= MAX_SLOTS; n++) {
    const save = bundle.files.get(`saves/${sha}${slotTag(n)}.sav`)?.length ?? 0;
    let checkpoints = 0;
    for (const k of bundle.files.keys()) if (k.startsWith(`checkpoints/${sha}${slotTag(n)}/`) && k.endsWith('.ss')) checkpoints++;
    const rec = side?.slots?.[String(n)];
    if (!save && !checkpoints && !rec) continue;
    out.push({ slot: n, kind: rec?.kind ?? (n === 2 ? 'alone' : 'together'), save, checkpoints, record: !!rec });
  }
  return out;
}

// The slot a bundle opens when --slot is not given: the slot its player was in last (format 3: 1 to 6; format 2: 1 or 2). A pair is together-kind:
// the player's slot if it is, else slot 1.
export function defaultSlot(bundle, pair = false) {
  const last = Number.isInteger(bundle.manifest.slot) && bundle.manifest.slot >= 1 && bundle.manifest.slot <= MAX_SLOTS ? bundle.manifest.slot : 1;
  if (bundle.manifest.format < 3 && last > 2) return 1;
  if (!pair) return last;
  return (bundleSlots(bundle).find((s) => s.slot === last)?.kind ?? (last === 2 ? 'alone' : 'together')) === 'together' ? last : 1;
}

// The checkpoint entries of a store (checkpoints/<sha1>/index.json) that have their .ss in the bundle, newest first.
export function checkpointEntries(bundle, slot = 0) { // slot 0: every slot, 1 to 6: only that one
  const out = [];
  for (const [path, data] of bundle.files) {
    const m = /^checkpoints\/([^/]+)\/index\.json$/.exec(path);
    if (!m) continue;
    if (slot && slotOfPath(path) !== slot) continue;
    let idx; try { idx = JSON.parse(data.toString('utf8')); } catch { continue; }
    const add = (e, where) => {
      if (e && typeof e.id === 'string' && bundle.files.has(`checkpoints/${m[1]}/${e.id}.ss`)) out.push({ ...e, slot: slotOfPath(path), store: m[1], where, file: `checkpoints/${m[1]}/${e.id}.ss`, t: Number(e.t) || 0 });
    };
    for (const [pair, d] of Object.entries(idx.pairs ?? {})) {
      (d.auto ?? []).forEach((e, i) => add(e, `pair ${pair} autosave ${i + 1}`));
      for (const [k, e] of Object.entries(d.slots ?? {})) add(e, `pair ${pair} slot ${k}`);
    }
    (idx.solo ?? []).forEach((e) => add(e, 'solo'));
  }
  return out.sort((a, b) => b.t - a.t);
}

// ---- finding the files on this machine
function* walk(dir, depth = 0) {
  let ents; try { ents = readdirSync(dir, { withFileTypes: true }); } catch { return; }
  for (const e of ents) {
    const p = join(dir, e.name);
    if (e.isDirectory()) { if (depth < 6) yield* walk(p, depth + 1); } else if (e.isFile()) yield p;
  }
}
const MAX_IMAGE = 32 * 1024 * 1024;
export function findBySha1(want, roots, exts, direct = []) {
  want = want.toLowerCase();
  const tried = new Set();
  const hit = (p) => { if (tried.has(p)) return false; tried.add(p); try { return statSync(p).size <= MAX_IMAGE && sha1(readFileSync(p)) === want; } catch { return false; } };
  for (const p of direct) if (p && existsSync(p) && hit(p)) return p;
  for (const r of roots) for (const p of walk(r)) if (exts.test(p) && hit(p)) return p;
  return null;
}
export const findBase = (want, conf = readConf()) => findBySha1(want, [romsDir(conf)], /\.gba$/i, [process.env.COOP_ROM, conf.rom]);
// Where this machine keeps the hacks' patch files: COOP_HACKS, else the `hacks=<folder>` line of paths.conf (beside rom= and roms=; the
// repository names no personal folder), else ~/tetherwalk-hacks. Read-only.
export function hacksDir(confPath = configPath()) {
  if (process.env.COOP_HACKS) return process.env.COOP_HACKS;
  try { const m = /^\s*hacks\s*=\s*(.+?)\s*$/m.exec(readFileSync(confPath, 'utf8')); if (m) return m[1]; } catch { /* no conf */ }
  return join(homedir(), 'tetherwalk-hacks');
}
export const findPatch = (want) => findBySha1(want, [hacksDir()], /\.(ups|ips|bps)$/i);

// The portal's hack records (portal/project/rom_hacks.gd), read as text
export function hackRecords(root = ROOT) {
  const text = readFileSync(join(root, 'portal', 'project', 'rom_hacks.gd'), 'utf8');
  return [...text.matchAll(/\{"id": "(\w+)",[^{}]*?"sha1": "(\w+)",\s*"base": "(\w+)",\s*"format": "(\w+)"(?:,\s*"patch_sha1": "(\w+)")?/g)]
    .map((m) => ({ id: m[1], sha1: m[2], base: m[3], format: m[4], patch_sha1: m[5] ?? null }));
}

// Resolves everything the bundle names on this machine -> { base, patch, image (Buffer), notes: [string], errors: [string] }
export function resolveGame(manifest, { conf = readConf() } = {}) {
  const r = manifest.rom, res = { base: null, patch: null, image: null, notes: [], errors: [] };
  if (!r.base_sha1) { res.errors.push('the manifest has no rom.base_sha1'); return res; }
  res.base = findBase(r.base_sha1, conf);
  if (!res.base) { res.errors.push(`base dump ${r.base_sha1} was not found (paths.conf rom= / roms=, or COOP_ROMS)`); return res; }
  if (!r.hack) {
    if (r.sha1 && r.sha1 !== r.base_sha1) res.notes.push('warning: no hack named but rom.sha1 differs from base_sha1');
    res.image = readFileSync(res.base);
    return res;
  }
  const rec = hackRecords().find((h) => h.id === r.hack || (r.patch_sha1 && h.patch_sha1 === r.patch_sha1));
  if (!rec) res.notes.push(`warning: hack "${r.hack}" is not in portal/project/rom_hacks.gd (a build this tree does not know)`);
  else if (rec.id !== r.hack) res.notes.push(`warning: patch_sha1 belongs to ${rec.id}, the manifest says ${r.hack}`);
  const want = r.patch_sha1 ?? rec?.patch_sha1;
  if (!want) { res.errors.push(`hack ${r.hack}: no patch_sha1 in the manifest and none in the records`); return res; }
  res.patch = findPatch(want);
  if (!res.patch) { res.errors.push(`patch ${want} for hack ${r.hack} was not found under ${hacksDir()}`); return res; }
  try { res.image = apply(readFileSync(res.base), readFileSync(res.patch)).data; } catch (x) { res.errors.push(`applying ${basename(res.patch)}: ${x.message}`); return res; }
  if (r.sha1 && sha1(res.image) !== r.sha1) { res.errors.push(`the patched image is ${sha1(res.image)}, the bundle ran ${r.sha1}`); res.image = null; }
  return res;
}

// ---- hook point: the fingerprint rules of a bundle built by an older ROM stub. (a checkpoint carries its stub's fingerprint)
// is not in main yet; when it lands, replace the body with its check. Today it only compares the builds and warns.
export function fingerprintNotes(manifest, ownBuild = null) {
  const notes = [];
  if (ownBuild != null && manifest.build !== ownBuild) notes.push(`warning: the bundle is build ${manifest.build} (${manifest.build_hash}), this tree is build ${ownBuild}: a state taken by another ROM stub may reset the game on load (BT1's fingerprint rules are not in this tree)`);
  else notes.push(`bundle build ${manifest.build} (${manifest.build_hash}); BT1's fingerprint rules are not in this tree, so a state from a build with another ROM stub is not detected`);
  return notes;
}

// Which state a bundle opens for `slot` (1 to 6): { slot, entry (the checkpoint or null), savPath (the battery file or undefined) }. Throws a plain message
// when the slot is not in the bundle, or --cp names a checkpoint it does not have. Pure: the emulator is not involved.
export function pickState(bundle, slot, { cp = null, sav = false } = {}) {
  const list = checkpointEntries(bundle, slot);
  const want = `saves/${bundle.manifest.rom.sha1}${slotTag(slot)}.sav`;
  const savPath = bundle.files.has(want) ? want : [...bundle.files.keys()].find((k) => /^saves\/.*\.sav$/.test(k) && slotOfPath(k) === slot);
  if (!list.length && !savPath) {
    const where = bundleSlots(bundle).filter((x) => x.save || x.checkpoints).map((x) => x.slot).join(', ') || 'none';
    throw new Error(`slot ${slot} holds no save and no checkpoint in this format ${bundle.manifest.format} bundle (slots with files: ${where})`);
  }
  const entry = sav ? null : cp ? list.find((x) => x.id === cp) : list[0];
  if (!sav && cp && !entry) throw new Error(`checkpoint ${cp} is not in slot ${slot} of the bundle (has: ${list.map((x) => x.id).join(', ') || 'none'})`);
  return { slot, entry: entry ?? null, savPath };
}

// ---- the emulator part runs in a child process: the bench reads COOP_ROM / COOP_PATCH once, at import
async function child(spec) {
  const { Emu, LUA_MAIN, KEY } = await import('../harness/lib/emu.mjs');
  const g = await import('../harness/lib/game.mjs');
  const { A, K, PLAYER_PARTY, PLAYER_PARTY_COUNT } = { ...(await import('../harness/lib/addr.mjs')), PLAYER_PARTY: g.PLAYER_PARTY, PLAYER_PARTY_COUNT: g.PLAYER_PARTY_COUNT };
  const out = { players: [] };
  for (const pl of spec.players) {
    const e = await Emu.start({ name: pl.name, scripts: [LUA_MAIN], sav: pl.sav });
    try {
      if (pl.state) { await e.load(pl.state); await e.frames(4); }
      else {
        // battery save only: past the title and the Continue menu to the overworld
        await e.frames(120);
        for (let i = 0; i < 200 && !(await g.inOverworld(e)); i++) await e.press(i % 2 ? KEY.START : KEY.A, 4, 26);
        await e.frames(30);
      }
      const p = await g.pos(e), res = { name: pl.name, from: pl.from, overworld: await g.inOverworld(e) };
      if (p) {
        res.map = `${p.group}:${p.map}`; res.x = p.x; res.y = p.y;
        const sb1 = await e.r32(A.gSaveBlock1Ptr), sb2 = await e.r32(A.gSaveBlock2Ptr);
        res.money = K.SB1_MONEY != null ? (((await e.r32(sb1 + K.SB1_MONEY)) ^ (await e.r32(sb2 + K.SB2_KEY))) >>> 0) : null;
        res.player = await g.playerName(e);
        let badges = 0;
        if (K.BADGE1_FLAG != null) for (let i = 0; i < 8; i++) badges += await g.flag(e, K.BADGE1_FLAG + i);
        res.badges = K.BADGE1_FLAG != null ? badges : null;
        const n = Math.min(6, await e.r8(PLAYER_PARTY_COUNT)); res.party = [];
        for (let i = 0; i < n; i++) { const m = await g.partyMon(e, i, PLAYER_PARTY); res.party.push({ species: m.species, level: m.level }); }
      }
      if (pl.scenario) { mkdirSync(dirname(pl.scenario), { recursive: true }); await e.save(pl.scenario); res.scenario = pl.scenario; }
      out.players.push(res);
    } finally { await e.close(); }
  }
  process.stdout.write(`@@report-load ${JSON.stringify(out)}\n`);
}

// ---- the command
function parseArgs(argv) {
  const o = { bundles: [], cp: null, sav: false, pair: false, scenario: null, force: false, keep: false, json: false, out: null };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--cp') o.cp = argv[++i];
    else if (a === '--sav') o.sav = true;
    else if (a === '--slot') { o.slot = Number(argv[++i]); if (!Number.isInteger(o.slot) || o.slot < 1 || o.slot > MAX_SLOTS) throw new Error(`--slot is a game slot, 1 to ${MAX_SLOTS} (1 together and 2 alone in a format 1 or 2 bundle)`); }
    else if (a === '--pair') o.pair = true;
    else if (a === '--scenario') { o.scenario = argv[i + 1] && !argv[i + 1].startsWith('-') && !/\.zip$/i.test(argv[i + 1]) ? argv[++i] : 'report'; }
    else if (a === '--force') o.force = true;
    else if (a === '--keep') o.keep = true;
    else if (a === '--json') o.json = true;
    else if (a === '--out') o.out = argv[++i];
    else if (a.startsWith('-')) throw new Error(`unknown option ${a}`);
    else o.bundles.push(a);
  }
  return o;
}

export async function run(argv, log = console.log) {
  const o = parseArgs(argv);
  if (!o.bundles.length) throw new Error('usage: node tools/report-load.mjs <bundle.zip> [<second.zip> --pair] [--cp <id>] [--sav] [--slot 1-6] [--scenario [name]] [--out <folder>] [--force] [--keep]');
  if (o.bundles.length > 2) throw new Error('at most two bundles (the two players of a pair)');
  const tmp = mkdtempSync(join(tmpdir(), 'report-load-'));
  const cleanup = () => { if (!o.keep) rmSync(tmp, { recursive: true, force: true }); };
  try {
    const bundles = o.bundles.map((p) => ({ path: p, ...readBundle(p) }));
    const main = bundles[0], m = main.manifest;
    for (const b of bundles) {
      log(`bundle ${basename(b.path)}: build ${b.manifest.build} (${b.manifest.build_hash}), ${b.manifest.platform}, ${b.manifest.lang}, ${b.manifest.time}`);
      log(`  game ${b.manifest.rom.id}${b.manifest.rom.hack ? ` (hack ${b.manifest.rom.hack})` : ''}, partner build ${b.manifest.partner?.build ?? 'unknown'}`);
      const cfg = b.files.get('portal.cfg');
      if (cfg) log(`  portal.cfg: ${cfg.length} bytes (not printed)${/^\[personal\]\s*$/m.test(cfg.toString('utf8')) ? ', with a [personal] section' : ''}`);
      log(`  format ${b.manifest.format}, slot played last: ${b.manifest.slot ?? 'unknown'}; game slots: ${bundleSlots(b).map((x) => `${x.slot} ${x.kind} (${x.save ? 'save' : 'no save'}, ${x.checkpoints} checkpoints${x.record ? '' : ', no record'})`).join('; ') || 'none'}`);
      const crash = b.files.get('crash.txt'); if (crash) log(`  crash.txt: ${crash.toString('utf8').split('\n').length} lines; first: ${crash.toString('utf8').split('\n')[0].slice(0, 160)}`);
      for (const p of b.problems) log(`  PROBLEM ${p}`);
      for (const x of b.extras) log(`  extra file not in the manifest (ignored): ${x}`);
      for (const n of fingerprintNotes(b.manifest)) log(`  ${n}`);
    }
    if (main.problems.length && !o.force) throw new Error('the bundle does not match its manifest (use --force to go on)');
    if (o.pair && bundles.length === 2 && m.rom.sha1 !== bundles[1].manifest.rom.sha1) throw new Error('the two bundles ran different games');

    const game = resolveGame(m);
    for (const n of game.notes) log(`  ${n}`);
    if (game.errors.length) throw new Error(game.errors.join('; '));
    log(`base dump: ${game.base}`);
    if (game.patch) log(`patch: ${game.patch}`);
    const image = join(tmp, `${m.rom.hack ?? m.rom.id}.gba`);
    writeFileSync(image, game.image);
    log(`image ${sha1(game.image)} (temporary, outside git)`);

    // which state each player opens
    const players = [];
    const pickFor = (b, idx, want) => {
      const slot = o.slot ?? defaultSlot(b, o.pair); // a pair is together-kind; a single bundle opens the slot its player was in
      const { entry: e, savPath } = pickState(b, slot, { cp: want, sav: o.sav });
      const dir = join(tmp, `p${idx}`); mkdirSync(dir, { recursive: true });
      let sav; if (savPath) { sav = join(dir, 'game.sav'); writeFileSync(sav, b.files.get(savPath)); }
      let state = null;
      if (e) { state = join(dir, `${e.id}.ss`); writeFileSync(state, b.files.get(e.file)); }
      else if (!sav) throw new Error('the bundle has neither a checkpoint nor a battery save');
      return { name: `P${idx + 1}`, sav, state, from: e ? `slot ${slot}, checkpoint ${e.id} (${e.where}, zone "${e.zone ?? ''}", ${new Date(e.t * 1000).toISOString()})` : `slot ${slot}, battery save ${savPath}`, id: e?.id };
    };
    if (o.pair) {
      let want = o.cp;
      if (bundles.length === 2) {
        const a = checkpointEntries(bundles[0], o.slot ?? defaultSlot(bundles[0], true)), b = checkpointEntries(bundles[1], o.slot ?? defaultSlot(bundles[1], true));
        const common = a.find((x) => b.some((y) => y.id === x.id));
        if (!want && common && !o.sav) want = common.id;
        if (!want && !o.sav) log('  no checkpoint id in common: each player opens its own newest');
      } else log('  --pair with one bundle: only this player\'s side is opened (the partner\'s states are on the partner\'s phone)');
      bundles.forEach((b, i) => players.push(pickFor(b, i, bundles.length === 2 ? want : o.cp)));
    } else players.push(pickFor(main, 0, o.cp));
    if (o.scenario) {
      const states = o.out ?? join(ROOT, '.local-report', 'states'); // never in a ROM's own states folder (one folder per ROM)
      players.forEach((p, i) => { p.scenario = join(states, `${o.scenario}${players.length > 1 ? '-' + 'AB'[i] : ''}.ss0`); });
    }

    // the emulator, in a child with the bench's own variables
    const spec = { players: players.map((p) => ({ name: p.name, sav: p.sav, state: p.state, from: p.from, scenario: p.scenario })) };
    const specFile = join(tmp, 'spec.json'); writeFileSync(specFile, JSON.stringify(spec));
    const env = { ...process.env, COOP_ROM: game.base, COOP_LOCAL: process.env.COOP_LOCAL ?? join(tmp, 'local') };
    if (game.patch) env.COOP_PATCH = game.patch; else env.COOP_ROM = image;
    delete env.COOP_JOB;
    if (!existsSync(join(env.COOP_LOCAL, 'bin')) && !existsSync(join(ROOT, '.local', 'bin'))) throw new Error('the bench host is not built (sh harness/build.sh)');
    const r = spawnSync(process.execPath, [fileURLToPath(import.meta.url), '--child', specFile], { env, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024, windowsHide: true, timeout: 600000 });
    const line = (r.stdout ?? '').split('\n').find((l) => l.startsWith('@@report-load '));
    if (!line) throw new Error(`the emulator child failed (code ${r.status}): ${((r.stderr ?? '') + (r.stdout ?? '')).trim().split('\n').slice(-6).join(' | ')}`);
    const res = JSON.parse(line.slice('@@report-load '.length));
    if (o.json) log(JSON.stringify(res));
    for (const p of res.players) {
      log(`${p.name}: from ${p.from}`);
      if (!p.map) { log('  no game state could be read'); continue; }
      log(`  map ${p.map}, position (${p.x}, ${p.y})${p.overworld ? '' : ' (not in the overworld: a menu, battle or scene)'}`);
      log(`  player "${p.player}", money ${p.money ?? 'n/a'}, badges ${p.badges ?? 'n/a'}`);
      log(`  party ${p.party.length}: ${p.party.map((x) => `#${x.species} L${x.level}`).join(', ') || 'empty'}`);
      if (p.scenario) log(`  boot state written: ${p.scenario}`);
    }
    if (o.scenario) {
      const envLine = `${game.patch ? `COOP_ROM="${game.base}" COOP_PATCH="${game.patch}"` : `COOP_ROM="${game.base}"`} COOP_LOCAL=.local-${m.rom.hack ?? String(m.rom.id).toLowerCase()}`;
      log(`run a scenario from it:  ${envLine} node harness/run.mjs --boot-state "${res.players[0].scenario}" <pNN>`);
    }
    return res;
  } finally { cleanup(); }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  if (process.argv[2] === '--child') {
    child(JSON.parse(readFileSync(process.argv[3], 'utf8'))).then(() => process.exit(0), (x) => { console.error(x.stack ?? x.message); process.exit(1); });
  } else {
    run(process.argv.slice(2)).then(() => process.exit(0), (x) => { console.error(`report-load: ${x.message}`); process.exit(1); });
  }
}
