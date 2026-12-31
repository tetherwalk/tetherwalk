#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Finds the shared story vars that only say on which side of a guard, a gate or a counter this player stands: trigger tiles alone, or
// tiles and a map's arrival script, take the var round in a circle (one sets it, another puts it back). Shared, such a var holds a lone
// player at the tile and moves the partner's.
//
//   node tools/latch-scan.mjs <id> [--all]      exits 1 when one is found
//
// Reads the ROM (found as tools/story-scan.mjs finds it) and the policy of lua/data/[<id>/]flags.lua. The fix is a line in
// tools/games/<id>.mjs (vars.notShared, and vars.onceShared when a published version shared it). What it finds is read by hand before
// it is changed. A script that does not wait on the var itself (the pier's way out of the ticket guard waits on a temp var; an arrival
// waits on nothing) puts it back whatever its value is ("any"). Such a tile counts only when it writes nothing else of the shared
// story: the rest are scenes. A value that comes from arithmetic (addvar, copyvar) is counted, not followed. --all: every script of the maps.
import { loadGame, mapRoots, analyse, policyOfFlag, policyOfVar } from './story-lib.mjs';

const all = process.argv.includes('--all');
const g = loadGame(process.argv[2]);
const hex = (v) => `0x${v.toString(16).toUpperCase()}`;
const tiles = new Map(); // var -> [{ key, from, to }]
let seen = 0, arith = 0;
for (const map of g.maps) {
  for (const r of mapRoots(g, map)) {
    if (r.src !== 'trigger' && !(r.key.endsWith(':s3')) && !all) continue;
    seen++;
    const f = analyse(g, r.addr);
    const scene = r.src !== 'arrival' && ([...f.wVars].filter((v) => policyOfVar(g, v)).length > 1 || [...f.wFlags].some((x) => policyOfFlag(g, x)));
    for (const a of f.seen) {
      const name = g.data.cmds[g.r8(a)]?.name, v = g.r16(a + 1);
      const from = v === r.var ? r.val : null; // null: any
      if (!/var$/.test(name ?? '') || !policyOfVar(g, v) || (from === null && scene)) continue;
      if (/^(addvar|subvar|copyvar)$/.test(name)) arith++;
      if (name !== 'setvar' || g.r16(a + 3) === from) continue;
      if (!tiles.has(v)) tiles.set(v, []);
      tiles.get(v).push({ key: r.key, from, to: g.r16(a + 3) });
    }
  }
}
// is there a way back to `start` by tiles alone?
function circles(edges, start) {
  const done = new Set(), next = [start];
  while (next.length) {
    const at = next.pop();
    for (const e of edges) {
      if ((e.from !== at && e.from !== null) || e.to === at || done.has(e.to)) continue;
      if (e.to === start) return true;
      done.add(e.to); next.push(e.to);
    }
  }
  return false;
}
const found = [...tiles].filter(([, edges]) => edges.some((e) => e.from !== null && circles(edges, e.from)));
for (const [v, edges] of found) console.log(`${hex(v)} ${g.data.vars?.[v] ?? ''}: ${edges.map((e) => `${e.key} ${e.from ?? 'any'}->${e.to}`).join(', ')}`);
console.log(`${process.argv[2]}: ${g.maps.length} maps, ${seen} ${all ? 'scripts' : 'trigger tiles and arrivals'}, ${tiles.size} shared vars set there, ${arith} by arithmetic; ${found.length} only a side`);
process.exitCode = found.length ? 1 : 0;
