#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Readings of the Very Easy candidates and of the Easy placement, stored in the evidence of
// the per-game tune file under evidence.<mode>.t2b.readings. One reading is the one in (harness/scenarios/difficulty-ladder.mjs, DIFFICULTY_LADDER_TUNE) in a child
// process, so a reading already cached costs no emulator time; seeds are 3401 and up for a probe, 3501 and up for a confirmation.
//   COOP_ROM=<ROM> COOP_LOCAL=.local-<id> node tools/tune-easy-readings.mjs --id bpee --mode singles --lo very_easy+d1 --hi original --seeds 3401 --tag cand-d
// The share stored is the higher seat's (`--hi`), over the decided battles of both orientations; `lo`/`hi` are seats of
// harness/scenarios/difficulty-ladder-keys.mjs (`<level>[+<s|h|q|d|m><value>]`: d = least expected damage, m = half damage half random, both gate rates).
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { readSeats, rowsFile } from './tune-step.mjs';
import { parseSeat } from '../harness/scenarios/difficulty-ladder-keys.mjs';

const round4 = (x) => Math.round(x * 1e4) / 1e4;

// the reading as it is stored (a lower seat's share is one minus the higher seat's, the interval flipped with it)
export function slimReading({ tag, lo, hi, seeds, share, ci, d }, at = new Date().toISOString()) {
  return { tag, lo, hi, seeds, share: round4(share), ci: ci.map(round4), d, at };
}
// the spec with one reading added under evidence.<mode>.t2b.readings (replacing the one with the same tag and seeds)
export function addReading(spec, mode, reading) {
  const out = JSON.parse(JSON.stringify(spec));
  out.evidence = out.evidence ?? {};
  out.evidence[mode] = out.evidence[mode] ?? {};
  const t = (out.evidence[mode].t2b = out.evidence[mode].t2b ?? { readings: [] });
  t.readings = t.readings.filter((r) => !(r.tag === reading.tag && r.seeds.join() === reading.seeds.join()));
  t.readings.push(reading);
  return out;
}

function args(argv) {
  const o = {};
  for (let i = 0; i < argv.length; i++) {
    if (!argv[i].startsWith('--')) throw new Error(`unexpected argument ${argv[i]}`);
    o[argv[i].slice(2)] = argv[++i];
  }
  return o;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const o = args(process.argv.slice(2));
  if (!o.id || !['singles', 'doubles'].includes(o.mode) || !o.lo || !o.hi || !o.seeds || !o.tag) {
    console.error('usage: node tools/tune-easy-readings.mjs --id <bpee|bpre> --mode <singles|doubles> --lo <seat> --hi <seat> --seeds <a,b,c> --tag <name>');
    process.exit(2);
  }
  parseSeat(o.lo); parseSeat(o.hi);
  const seeds = o.seeds.split(',').map(Number);
  const r = await readSeats({ id: o.id, mode: o.mode, lo: o.lo, hi: o.hi, seeds });
  const reading = slimReading({ tag: o.tag, lo: o.lo, hi: o.hi, seeds, ...r });
  // read the file again: chains of other games or modes store their readings while this one ran
  const file = rowsFile(o.id);
  if (!existsSync(file)) { console.error(`tune-t2b: no calibration rows for ${o.id}; they are maintainer data, absent in the public repository`); process.exit(2); }
  writeFileSync(file, JSON.stringify(addReading(JSON.parse(readFileSync(file, 'utf8')), o.mode, reading), null, 2) + '\n');
  console.log(`${o.id} ${o.mode} ${o.tag}: ${o.hi} over ${o.lo} ${(100 * r.share).toFixed(1)} % [${(100 * r.ci[0]).toFixed(1)}, ${(100 * r.ci[1]).toFixed(1)}] over ${r.d} decided battles, seeds ${seeds.join(',')}`);
}
