#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

import { pathToFileURL } from 'node:url';
import { loadGame, mapRoots } from './story-lib.mjs';

const LAST_TALKED = 0x800F;
const REMOVE = new Set(['removeobject', 'removeobjectat', 'hideobjectat']);

// the removal arguments reachable from `root`: [{ lid, at }]
export function removals(g, root, maxDepth = 8) {
  const cmds = g.data.cmds, out = [], seen = new Set(), stack = [[root, 0]];
  while (stack.length) {
    const [start, depth] = stack.pop();
    if (depth > maxDepth) continue;
    let a = start;
    for (let steps = 0; steps < 5000; steps++) {
      if (seen.has(a) || !g.ok(a)) break;
      seen.add(a);
      const c = cmds[g.r8(a)];
      if (!c || c.len === null || c.len === undefined) break;
      const name = c.name;
      let end = false;
      if (REMOVE.has(name)) out.push({ lid: g.r16(a + 1), at: a });
      else if (name === 'goto' || name === 'call') { stack.push([g.r32(a + 1), depth + 1]); end = name === 'goto'; }
      else if (name === 'goto_if' || name === 'call_if') stack.push([g.r32(a + 2), depth + 1]);
      else if (name === 'trainerbattle' || name === 'callnative') break; // variable length: the walk ends here
      else if (/^(end|return|endram|returnram)$/.test(name)) end = true;
      if (end) break;
      a += c.len;
    }
  }
  return out;
}

export function count(g) {
  const res = { npcs: 0, own: [], other: [] };
  for (const map of g.maps) {
    for (const r of mapRoots(g, map)) {
      if (r.src !== 'npc') continue;
      res.npcs++;
      const rem = removals(g, r.addr);
      if (rem.some((x) => x.lid === r.lid || x.lid === LAST_TALKED)) res.own.push({ key: r.key, name: map.name, lid: r.lid, flag: r.hide });
      else if (rem.length) res.other.push({ key: r.key, name: map.name, lid: r.lid });
    }
  }
  return res;
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const id = process.argv[2];
  if (!id) { console.error('usage: node tools/npc-removers.mjs <id> [--list]'); process.exit(2); }
  const r = count(loadGame(id));
  // the object's own flag decides who else sees the removal: 0 = none, below 0x20 = a temporary flag (never synced), above = persistent
  const kind = (x) => (x.flag === 0 ? 'noflag' : x.flag < 0x20 ? 'temp' : 'persistent');
  const by = { noflag: 0, temp: 0, persistent: 0 };
  for (const x of r.own) by[kind(x)]++;
  console.log(`${id}: ${r.npcs} object scripts; ${r.own.length} remove their own NPC (no flag ${by.noflag}, temporary flag ${by.temp}, persistent flag ${by.persistent}); ${r.other.length} more remove another object`);
  if (process.argv.includes('--list')) {
    for (const x of r.own) console.log(`own   ${x.key} ${x.name} lid ${x.lid} flag 0x${x.flag.toString(16)}`);
    for (const x of r.other) console.log(`other ${x.key} ${x.name} lid ${x.lid}`);
  }
}
