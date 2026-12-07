// SPDX-License-Identifier: GPL-3.0-or-later

// Runs ONE bench scenario in this process and takes a picture of both games every N frames the scenario steps (a Duo.step wrapper),
// dropping a picture identical to the previous one of the same game. It changes nothing in the scenario: same checks, same result.
// Usage: COOP_ROM=<FireRed> COOP_PATCH=<hack patch> COOP_LOCAL=.local-<id> node harness/probes/scenario-shots.mjs <pNN> <out dir> [every=240]
// The pictures are the 240x160 emulator frames (ROM-derived: never committed; the folder is outside the repo).
import { createHash } from 'node:crypto';
import { mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { Checks } from '../lib/check.mjs';

const [name, out, every = '240'] = process.argv.slice(2);
if (!name || !out) { console.error('usage: scenario-shots.mjs <pNN> <out dir> [every]'); process.exit(2); }
mkdirSync(out, { recursive: true });
const { acquireSlots } = await import('../lib/benchlock.mjs');
const release = await acquireSlots(2, { log: (m) => console.error(m) });
const step = Duo.prototype.step;
let total = 0, last = -1e9, n = 0, busy = false;
const prev = new Map();
Duo.prototype.step = async function (k) {
  await step.call(this, k);
  total += k;
  if (busy || total - last < Number(every)) return;
  busy = true; last = total; n++;
  try {
    for (const e of [this.A, this.B]) {
      const f = join(out, `${name}-${String(n).padStart(4, '0')}-f${String(total).padStart(6, '0')}-${e.name}.png`);
      await e.shot(f);
      const h = createHash('sha1').update(readFileSync(f)).digest('hex');
      if (prev.get(e.name) === h) rmSync(f); else prev.set(e.name, h);
    }
  } catch (x) { console.log(`  (shot failed: ${x.message})`); }
  busy = false;
};
const { REC } = await import('../lib/addr.mjs');
const states = await (await import('../lib/boot.mjs')).ensureStates();
const mod = await import(`../scenarios/${name}.mjs`);
const why = mod.skip?.();
if (why) { console.log(`SKIP ${name}: ${why}`); release(); process.exit(0); }
console.log(`== ${name.toUpperCase()} on ${REC.id}: ${mod.title}`);
const t = new Checks(name);
try { await mod.default(t, states); } catch (x) { t.check('the scenario ends without error', false, x.stack ?? x.message); }
release();
console.log(`${t.failed === 0 ? 'PASS' : 'FAIL'} ${name} (${t.items.filter((i) => !i.note).length - t.failed}/${t.items.filter((i) => !i.note).length}); ${n} picture moments, ${total} frames stepped`);
process.exit(t.failed ? 1 : 0);
