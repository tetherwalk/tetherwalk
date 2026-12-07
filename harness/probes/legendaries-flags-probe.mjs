// SPDX-License-Identifier: GPL-3.0-or-later

// Probe: the `legendaries` rule where the record has no legendary the bench can fight (legendaries-rule prints "none here" on some builds):
// the rule's own effect measured on the data's unique-legendary flags (lua/data/<id>/flags.lua `legend`, read through lib.flagpolicy,
// no address here). "each" (default): a legendary flag set in A never reaches B. "thrower" (the host's rule, reaches B): it does.
// Usage: COOP_ROM=.. COOP_PATCH=.. COOP_LOCAL=.. node harness/probes/legendaries-flags-probe.mjs     Prints PASS/FAIL lines, exit 1 on a FAIL.
import { Duo } from '../lib/duo.mjs';
import { ensureStates } from '../lib/boot.mjs';
import { flag, setFlag } from '../lib/game.mjs';
import { REC } from '../lib/addr.mjs';

const states = await ensureStates();
const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
let bad = 0;
const check = (name, ok, detail) => { if (!ok) bad++; console.log(`  ${ok ? 'PASS' : 'FAIL'}  ${name}  -> ${detail}`); };
try {
  await d.connect(); await d.step(60);
  const ids = JSON.parse(await d.A.lua(`local t = {}; for id in pairs(require("lib.flagpolicy").legend) do t[#t + 1] = id end; table.sort(t); return require("lib.json").encode(t)`));
  check(`${REC.id}: the data names unique-legendary flags`, ids.length >= 2, `${ids.length} flags`);
  const [first, second] = ids;
  const rule0 = await d.B.lua('return coop.client:_rules().legendaries');
  await setFlag(d.A, first);
  await d.step(400);
  check('"each" (default): a legendary flag set in A stays out of B', rule0 === 'each' && (await flag(d.A, first)) === 1 && (await flag(d.B, first)) === 0,
    `rule ${rule0}; A ${await flag(d.A, first)} B ${await flag(d.B, first)}`);
  await d.A.lua('coop.client.pair.rules = { legendaries = "thrower" }');
  const got = await d.until(async () => (await d.B.lua('return coop.client:_rules().legendaries')) === 'thrower', { max: 300 });
  check('the host\'s "thrower" rule reaches the guest', got >= 0, await d.B.lua('return coop.client:_rules().legendaries'));
  await setFlag(d.A, second);
  const arrived = await d.until(async () => (await flag(d.B, second)) === 1, { max: 600 });
  check('"thrower": a legendary flag set in A reaches B (whoever beats it closes it for both)', arrived >= 0 && (await flag(d.B, second)) === 1,
    `A ${await flag(d.A, second)} B ${await flag(d.B, second)}`);
} finally { await d.close(); }
process.exit(bad ? 1 : 0);
