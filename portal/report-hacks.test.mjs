// SPDX-License-Identifier: GPL-3.0-or-later

// The report round trip on a CFRU hack (Radical Red 4.1). A bench state of the hack
// becomes a current-format bundle through the portal's own builder (portal/project/tests/check_bundle_hack.gd, headless); tools/report-load.mjs
// opens it (base found by base_sha1, patch by patch_sha1, the newest checkpoint loaded at the same map and position), and
// harness/run.mjs --boot-state boots a scenario from it. It runs only inside a bench environment of one hack:
//   COOP_ROM=<FireRed dump> COOP_PATCH=<hack patch> COOP_LOCAL=.local-rr41 node --test portal/report-hacks.test.mjs
// Without COOP_PATCH, Godot, the host or the dumps it skips.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot } from '../harness/lib/platform.mjs';
import { readBundle, checkpointEntries, sha1, run, findBase, hackRecords, findPatch } from '../tools/report-load.mjs';
import { readConf } from '../tools/local-paths.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const haveHost = [join(ROOT, '.local', 'bin', 'coophost'), join(ROOT, '.local', 'bin', 'coophost.exe')].some(existsSync);
const patchEnv = process.env.COOP_PATCH;
const skip = !patchEnv ? 'no COOP_PATCH: run it in the bench environment of one hack' : !existsSync(GODOT) ? 'no Godot' : !haveHost ? 'the bench host is not built' : false;
const tmp = mkdtempSync(join(tmpdir(), 'bt6a-report-'));
test.after(() => rmSync(tmp, { recursive: true, force: true }));

test('a hack bundle the portal writes opens on the real hack: base, patch, checkpoint position, and the bench boots from it', { skip, timeout: 580000 }, async () => {
  const { REC } = await import('../harness/lib/addr.mjs');
  const { Emu, LUA_MAIN } = await import('../harness/lib/emu.mjs');
  const g = await import('../harness/lib/game.mjs');
  const { ensureStates, STATES } = await import('../harness/lib/boot.mjs');
  const rec = hackRecords().find((h) => h.id === REC.id);
  assert.ok(rec?.patch_sha1, `${REC.id} is a hack record of the portal`);
  const conf = readConf();
  assert.ok(findBase(rec.base, conf), `the base dump ${rec.base} is under paths.conf`);
  assert.ok(findPatch(rec.patch_sha1), 'the patch is in the hacks folder');
  const states = await ensureStates();
  const sav = readFileSync(join(STATES, 'littleroot.sav'));
  assert.ok(sav.some((x) => x !== 0xff), 'the bench left a battery save');

  // the stuck point: the hack's start, two tiles on, taken with the mod running
  const src = join(tmp, 'src'); mkdirSync(src, { recursive: true });
  const a = await Emu.start({ name: 'mk', scripts: [LUA_MAIN] });
  let want;
  try {
    await a.load(states.littleroot); await a.frames(30);
    await g.walk(a, 'LEFT', 2); await a.frames(30);
    want = await g.pos(a);
    await a.save(join(src, 'solo-1.ss'));
  } finally { await a.close(); }
  writeFileSync(join(src, 'sav.bin'), sav);
  writeFileSync(join(src, 'index.json'), JSON.stringify({ v: 1, pairs: {}, solo: [{ id: 'solo-1', t: 1790000000, zone: 'start', n: 1 }] }));

  // the portal builds the bundle
  const data = join(tmp, 'data'); mkdirSync(data, { recursive: true });
  const out = join(tmp, 'report.zip');
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_bundle_hack.gd', '--', `--src=${src}`, `--sha=${rec.sha1}`, `--id=${rec.id}`,
    `--base=${rec.base}`, `--patch=${rec.patch_sha1}`, `--out=${out}`], { encoding: 'utf8', timeout: 120_000, windowsHide: true, env: { ...process.env, XDG_DATA_HOME: data, APPDATA: data } });
  assert.equal(r.status, 0, `${r.stdout}\n${r.stderr}`);
  assert.ok(!/SCRIPT ERROR/.test(r.stdout + r.stderr), r.stdout + r.stderr);

  const b = readBundle(out);
  assert.deepEqual(b.problems, []); assert.deepEqual(b.extras, []);
  const m = b.manifest;
  assert.equal(m.format, 3); // report_bundle.gd FORMAT: six slots with their records
  assert.deepEqual([m.rom.id, m.rom.hack, m.rom.sha1, m.rom.base_sha1, m.rom.patch_sha1], [rec.id, rec.id, rec.sha1, rec.base, rec.patch_sha1]);
  assert.equal(checkpointEntries(b).length, 1);
  assert.ok(![...b.files.keys()].some((k) => /\.(gba|ips|ups|bps)$/i.test(k)), 'never a ROM or a patch');

  // report-load opens it: base by base_sha1, patch by patch_sha1, the checkpoint at the same map and position
  const outDir = join(tmp, 'states'), lines = [];
  const prevLocal = process.env.COOP_LOCAL;
  process.env.COOP_LOCAL = join(tmp, 'local');
  let res;
  try { res = await run([out, '--scenario', 'tester', '--out', outDir], (l) => lines.push(l)); } finally { if (prevLocal === undefined) delete process.env.COOP_LOCAL; else process.env.COOP_LOCAL = prevLocal; }
  const text = lines.join('\n');
  assert.match(text, new RegExp(`base dump: .*`), text);
  assert.match(text, /patch: /, text);
  assert.match(text, /checkpoint solo-1/, text);
  assert.equal(res.players[0].map, `${want.group}:${want.map}`, text);
  assert.equal(res.players[0].x, want.x); assert.equal(res.players[0].y, want.y);
  assert.ok(existsSync(join(outDir, 'tester.ss0')), 'the boot state was written');
  // --sav opens the battery save instead: the game starts from the title and reaches a map (or says it has none), never an error
  const sl = [];
  process.env.COOP_LOCAL = join(tmp, 'local2');
  let rs;
  try { rs = await run([out, '--sav'], (l) => sl.push(l)); } finally { if (prevLocal === undefined) delete process.env.COOP_LOCAL; else process.env.COOP_LOCAL = prevLocal; }
  assert.equal(rs.players.length, 1, sl.join('\n'));
  assert.match(sl.join('\n'), /battery save/);

  // the bench boots from it (the hack's own bench environment: this process's COOP_ROM, COOP_PATCH, COOP_LOCAL)
  const h = spawnSync(process.execPath, [join(ROOT, 'harness', 'run.mjs'), '--boot-state', join(outDir, 'tester.ss0'), 'smoke'],
    { encoding: 'utf8', timeout: 300_000, windowsHide: true, env: process.env });
  assert.equal(h.status, 0, `${h.stdout}\n${h.stderr}`.slice(-1500));
  assert.match(h.stdout, /PASS +SMOKE/);
});
