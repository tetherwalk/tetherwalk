// SPDX-License-Identifier: GPL-3.0-or-later

// Wiring check. The portal's own code turns every live I/J row (non-default value,
// through a cfg, Settings.load_from, for_client, Portal.rules_call: portal/project/tests/check_rules_wiring_dump.gd) into the Lua line a game start
// runs (`coop.client.pair.rules = {...}`); that line is run in a real client (real mGBA + Lua) and `coop.client:_rules()` must hold
// exactly each value. Also: a row the record hides is not on the settings pages of rr41.
// Usage: node harness/probes/settings-wiring-probe.mjs [I,J]      (COOP_ROM / COOP_PATCH name the record the client runs)
import { spawnSync } from 'node:child_process';
import { readFileSync, mkdtempSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { Duo } from '../lib/duo.mjs';
import { ROOT } from '../lib/emu.mjs';
import { REC } from '../lib/addr.mjs';
import { ensureStates } from '../lib/boot.mjs';
import { findGodot } from '../lib/platform.mjs';

const secs = process.argv[2] ?? 'I,J';
const dir = mkdtempSync(join(tmpdir(), 'aud-wiring-'));
const outFile = join(dir, 'wiring.json');
const g = spawnSync(findGodot(), ['--headless', '--path', join(ROOT, 'portal', 'project'), '--script', 'res://tests/check_rules_wiring_dump.gd', '--', `--sections=${secs}`, `--out=${outFile}`], { encoding: 'utf8', windowsHide: true, timeout: 120_000, env: { ...process.env, COOP_PORTAL_CFG: join(dir, 'portal.cfg') } });
const dump = JSON.parse(readFileSync(outFile, 'utf8'));
const states = await ensureStates();
const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
let bad = 0, good = 0;
try {
  const ok = await d.A.lua(`${dump.all_lua}; return "ok"`);
  await d.A.step?.(0);
  await d.step(30);
  for (const [id, row] of Object.entries(dump.rows)) {
    const have = await d.A.lua(`local v = coop.client:_rules().${id}; return tostring(v)`);
    const dflt = await d.A.lua(`return tostring(require("lib.rules").defaults.${id})`);
    // A row the record hides is forced back to its default by the client (the record cannot do it): that is the wanted outcome.
    const hid = (dump.hidden[REC.id] ?? []).includes(id) && have === dflt; // any hidden row of any record (rr41's rnd_*, safari_*, own_autorun would otherwise count as bad)
    if (hid) { good++; continue; }
    const want = String(row.want);
    const match = have === want || (typeof row.want === 'number' && Number(have) === row.want);
    if (match && dflt !== want) good++;
    else { bad++; console.log(`WIRING ${REC.id} ${id}: want ${want}, client has ${have} (Lua default ${dflt}) lua: ${row.lua}`); }
  }
  console.log(`WIRING ${REC.id} rows ${good}/${good + bad} reach the client exactly (call ran: ${ok})`);
  const lacks = dump.hidden[REC.id] ?? [];
  const shown = new Set(dump.page[REC.id] ?? []);
  const leaked = lacks.filter((k) => shown.has(k));
  const inRows = Object.keys(dump.rows).filter((k) => lacks.includes(k));
  console.log(`WIRING ${REC.id} hidden by the record: ${lacks.length} ids, ${leaked.length} still on a settings page${leaked.length ? ' ' + leaked.join(',') : ''}; of the ${secs} rows hidden: ${inRows.join(',') || '-'}`);
  if (leaked.length) bad++;
} finally { await d.close(); }
process.exit(bad ? 1 : 0);
