// SPDX-License-Identifier: GPL-3.0-or-later

// The party icons on Radical Red 4.1. With COOP_ROM (the base
// dump) and COOP_PATCH (one hack's patch) set, the patched image is written to a temporary file and lua/test/icons_cfru_test.lua reads the
// icons of every species through lib/obs.lua over its real bytes (COOP_ICON_IMAGE_<ID>); the image is deleted afterwards. Else skipped.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { GAMES } from './games/index.mjs';
import { gameImage } from '../harness/lib/patch.mjs';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const ready = process.env.COOP_ROM && process.env.COOP_PATCH;

for (const id of ['rr41']) {
  test(`${id}: the reader draws the icon of every species from the real image`, { skip: !ready && 'set COOP_ROM and COOP_PATCH' }, (t) => {
    const img = gameImage(process.env.COOP_ROM, process.env.COOP_PATCH);
    if (createHash('sha1').update(img).digest('hex') !== GAMES[id].rom.sha1) return t.skip(`COOP_PATCH is not ${GAMES[id].target}'s patch`);
    const dir = mkdtempSync(join(tmpdir(), `icons-${id}-`));
    try {
      const file = join(dir, `${id}.gba`);
      writeFileSync(file, img);
      const script = `package.path = "lua/?.lua;" .. package.path; arg = { [0] = "lua/test/run.lua" }
local T = dofile("lua/test/icons_cfru_test.lua")
local ok, err = xpcall(T.${id}_icons_read_the_real_image, debug.traceback)
if not ok then io.stderr:write(tostring(err), "\\n") os.exit(1) end`;
      const r = spawnSync('lua', ['-e', script], { cwd: root, encoding: 'utf8', windowsHide: true, env: { ...process.env, [`COOP_ICON_IMAGE_${id.toUpperCase()}`]: file } });
      assert.equal(r.status, 0, r.stderr + r.stdout);
    } finally { rmSync(dir, { recursive: true, force: true }); }
  });
}
