// SPDX-License-Identifier: GPL-3.0-or-later

// The story rows whose scene uses a self-moving object: rows of the static scan whose script
// moves, turns or `faceplayer`s an object whose template walks (class wander, rotate, shuttle or sequence of lua/data/[<id>/]npc.lua).
// The story sweep (harness/story-sweep.mjs --only walkers) plays them and checks NPC_DIFF on them.
//
//   walkerRows(g, rows) -> Map(rowKey -> lids)   rowKey = row.label ?? "0xADDR@g.m", the sweep's own case label
import { readFileSync } from 'node:fs';
import { dataPath } from './story-lib.mjs';

const MOVER_CLASSES = ['wander', 'rotate', 'shuttle', 'sequence'];

// movement-type ids of the mover classes, read from the generated npc.lua (the same file the game reads)
export function moverTypes(rec) {
  let text;
  try { text = readFileSync(dataPath(rec, 'npc'), 'utf8'); } catch { text = readFileSync(dataPath({ ...rec, dir: null }, 'npc'), 'utf8'); }
  const out = new Set();
  for (const c of MOVER_CLASSES) {
    const m = text.match(new RegExp('(^|[ ])' + c + ' = [{]([^}]*)[}]'));
    for (const h of (m?.[2] ?? '').matchAll(/0x([0-9A-Fa-f]+),/g)) out.add(parseInt(h[1], 16));
  }
  return out;
}

// local ids the script of `root` moves, turns or faces ('sel' = the talked object), following goto / call to depth 8
function targets(g, root) {
  const out = new Set(), seen = new Set(), stack = [[root, 0]];
  while (stack.length) {
    const [s, d] = stack.pop();
    if (d > 8) continue;
    let a = s;
    for (let k = 0; k < 4000; k++) {
      if (seen.has(a) || !g.ok(a)) break;
      seen.add(a);
      const c = g.data.cmds[g.r8(a)];
      if (!c) break;
      let len = c.len, end = false;
      const name = c.name;
      if (name === 'trainerbattle') {
        const t = g.data.tb[g.r8(a + 1)];
        if (!t) break;
        len = 6 + 4 * t.n;
        if (t.script >= 0) stack.push([g.r32(a + 6 + 4 * t.script), d + 1]);
      } else if (name === 'goto' || name === 'call') {
        stack.push([g.r32(a + 1), d + 1]);
        if (name === 'goto') end = true;
      } else if (name === 'goto_if' || name === 'call_if') stack.push([g.r32(a + 2), d + 1]);
      else if (name === 'applymovement' || name === 'applywaitmovement' || name === 'turnobject') out.add(g.r16(a + 1));
      else if (name === 'faceplayer') out.add('sel');
      else if (name === 'end' || name === 'return' || name === 'releaseall_end') end = true;
      if (end) break;
      a += len;
    }
  }
  return out;
}

export function walkerRows(g, rows) {
  const movers = moverTypes(g.rec);
  const tmpl = new Map(); // mapKey -> Map(local id -> movement type)
  for (const m of g.maps) {
    const ev = m.events;
    if (!g.ok(ev)) continue;
    const n = g.r8(ev), p = g.r32(ev + 4), t = new Map();
    for (let i = 0; i < n && g.ok(p); i++) t.set(g.r8(p + i * 24), g.r8(p + i * 24 + 9));
    tmpl.set(m.key, t);
  }
  const out = new Map();
  for (const r of rows) {
    const t = tmpl.get(r.mapKey) ?? new Map(), lids = [];
    for (const l of targets(g, r.addr)) {
      const lid = l === 'sel' ? r.lid : l;
      if (lid === undefined || lid === 255 || !movers.has(t.get(lid))) continue;
      if (!lids.includes(lid)) lids.push(lid);
    }
    if (r.src === 'npc' && movers.has(t.get(r.lid)) && !lids.includes(r.lid)) lids.push(r.lid);
    if (lids.length) out.set(r.label ?? `0x${r.addr.toString(16).padStart(8, '0')}@${r.mapKey}`, lids.sort((a, b) => a - b));
  }
  return out;
}
