// SPDX-License-Identifier: GPL-3.0-or-later

import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot } from '../harness/lib/platform.mjs';
import { findBase, hackRecords, findPatch } from '../tools/report-load.mjs';
import { readConf } from '../tools/local-paths.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const haveExt = existsSync(join(PROJECT, 'bin', 'libmgba_godot.linux.template_release.x86_64.so')) || existsSync(join(PROJECT, 'bin', 'libmgba_godot.windows.template_release.x86_64.dll'))
  || ['arm64', 'x86_64'].some((a) => existsSync(join(PROJECT, 'bin', `libmgba_godot.macos.template_release.${a}.dylib`)));
const skip = !process.env.COOP_PATCH ? 'no COOP_PATCH: run it in the bench environment of one hack' : !existsSync(GODOT) ? 'no Godot' : !haveExt ? 'the portal extension is not built' : false;
const tmp = mkdtempSync(join(tmpdir(), 'bt6a-d40-'));
test.after(() => rmSync(tmp, { recursive: true, force: true }));

test('D40 on the real hack: the next version carries the saved game and boots it to the overworld', { skip, timeout: 580000 }, async () => {
  const { REC, A } = await import('../harness/lib/addr.mjs');
  const { ensureStates, STATES } = await import('../harness/lib/boot.mjs');
  await ensureStates();
  const rec = hackRecords().find((h) => h.id === REC.id);
  assert.ok(rec?.patch_sha1, `${REC.id} is a hack record of the portal`);
  const base = findBase(rec.base, readConf());
  const patch = findPatch(rec.patch_sha1);
  assert.ok(base && patch, 'the base dump and the patch are on this machine');
  const data = join(tmp, 'data'), roms = join(tmp, 'roms');
  mkdirSync(data, { recursive: true }); mkdirSync(roms, { recursive: true });
  const env = { ...process.env, XDG_DATA_HOME: data, APPDATA: data, COOP_PORTAL_CFG: join(tmp, 'portal.cfg'), COOP_PORTAL_ROMS: roms, COOP_PORTAL_LANG: 'en' };
  delete env.COOP_PATCH; delete env.COOP_ROM;
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_hack_update.gd', '--', `--base=${base}`, `--patch=${patch}`, `--id=${rec.id}`,
    `--sav=${join(STATES, 'littleroot.sav')}`, `--out=${join(tmp, 'out')}`, `--main=${A.gMain}`, `--cb2=${A.CB2_Overworld}`],
  { encoding: 'utf8', timeout: 500_000, windowsHide: true, env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('D40 '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2500));
  assert.equal(r.status, 0, lines.join('\n') + '\n' + text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('D40 carried_save_boots_to_the_overworld=ok')), lines.join('\n'));
  console.log(lines.join('\n'));
});
