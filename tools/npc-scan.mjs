#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Inventory of the NPCs of one ROM for the NPC sync.
//
//   node tools/npc-scan.mjs <id> [--objects] [--maps] [--json] [--rom <file>]
//
// <id>       bpee | bpes | bpre | bpge (a record of lua/data/roms.lua)
// default    prints the class table (objects per movement class, trainers, flag policy) and the movers per map
// --objects  also prints one line per object that the sync would drive (map, local id, tile, movement type, class)
// --maps     also prints the movers of every map, busiest first
// --json     prints the whole inventory as JSON instead (what the tests and.md quote)
//
// It reads the ROM bytes (found by SHA-1, as tools/story-scan.mjs does: never copied, never written) and the generated data of lua/data/
// (map groups, flag policy, lua/data/[<id>/]npc.lua for the class of each movement type). No pret, no emulator.
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { loadGame, policyOfFlag, root, STD } from './story-lib.mjs';
import { CLASSES, SYNCED } from './npc-classes.mjs';

// ObjectEventTemplate (include/global.fieldmap.h): 24 bytes, the same in Emerald and FireRed
export const TEMPLATE_SIZE = 24;
export const T = { localId: 0, gfx: 1, kind: 2, x: 4, y: 6, elev: 8, move: 9, range: 10, trainer: 12, sight: 14, script: 16, flag: 20 };

// lua/data/[<dir>/]npc.lua -> Map movement type -> class name (the text is generated, one `0xNN, -- NAME` line per type)
export function parseClasses(text) {
  const byType = new Map();
  for (const c of CLASSES) {
    const i = text.indexOf(`${c} = {`);
    if (i < 0) throw new Error(`npc.lua has no class "${c}"`);
    const j = text.indexOf('}', i);
    for (const m of text.slice(i, j).matchAll(/0x([0-9A-Fa-f]+),/g)) byType.set(parseInt(m[1], 16), c);
  }
  return byType;
}
export function loadClasses(rec) {
  const own = join(root, 'lua/data', rec.dir ?? '', 'npc.lua');
  const base = join(root, 'lua/data/npc.lua');
  const p = existsSync(own) ? own : base;
  if (!existsSync(p)) throw new Error('lua/data/npc.lua is missing: node tools/gen-tables.mjs <pret-master> <pret-symbols>');
  return parseClasses(readFileSync(p, 'utf8'));
}

// An item ball runs `finditem` = (setvar VAR_0x8004, item) + callstd STD_FIND_ITEM as its first commands
export function isItemBall(g, script) {
  let a = script;
  for (let n = 0; n < 4 && g.ok(a); n++) {
    const c = g.data.cmds[g.r8(a)];
    if (!c || c.len == null) return false;
    if (c.name === 'callstd') return g.r8(a + 1) === STD.FIND_ITEM;
    if (c.name !== 'setvar' && c.name !== 'copyvar' && c.name !== 'setorcopyvar') return false;
    a += c.len;
  }
  return false;
}

// Every object event of every map: [{ map, name, lid, x, y, move, cls, trainer, ball, flag, policy, script }]
// cls is the class of the movement type ('static' when it has none); a type this game's npc.lua does not list is static too.
export function readObjects(g, classes) {
  const out = [];
  for (const map of g.maps) {
    const ev = map.events;
    if (!g.ok(ev)) continue;
    const n = g.r8(ev), p = g.r32(ev + 4);
    if (!n || !g.ok(p)) continue;
    for (let i = 0; i < n; i++) {
      const a = p + i * TEMPLATE_SIZE;
      if (!g.ok(a + TEMPLATE_SIZE - 1)) break;
      const move = g.r8(a + T.move), script = g.r32(a + T.script), flag = g.r16(a + T.flag), trainer = g.r16(a + T.trainer);
      out.push({
        map: map.key, name: map.name, idx: i, lid: g.r8(a + T.localId), x: g.s16(a + T.x), y: g.s16(a + T.y), move,
        cls: classes.get(move) ?? 'static', trainer: trainer === 1 || trainer === 2, script,
        ball: g.ok(script) && isItemBall(g, script), flag, policy: flag ? policyOfFlag(g, flag) : -1,
      });
    }
  }
  return out;
}

// The classes whose objects change tile by themselves (rotate and look only turn)
export const CHANGES_TILE = ['wander', 'shuttle', 'sequence', 'copy'];

// The inventory of design section 2 from the object list; mapCount: every map of the ROM (the doc's 'on 518 maps')
export function inventory(objects, mapCount = 0) {
  const by = {};
  for (const c of ['static', ...CLASSES]) by[c] = { objects: 0, trainers: 0 };
  let balls = 0;
  const policy = { none: 0, 0: 0, 1: 0, 2: 0 };
  const walkerPolicy = { none: 0, 0: 0, 1: 0, 2: 0 };
  const perMap = new Map();
  const mapsAll = new Set();
  for (const o of objects) {
    mapsAll.add(o.map);
    if (o.ball) { balls++; continue; }
    by[o.cls].objects++;
    if (o.trainer) by[o.cls].trainers++;
    const pk = o.flag ? o.policy : 'none';
    policy[pk]++;
    if (o.cls === 'wander') walkerPolicy[pk]++;
    if (CHANGES_TILE.includes(o.cls)) {
      const m = perMap.get(o.map) ?? { map: o.map, name: o.name, n: 0, byClass: {} };
      m.n++; m.byClass[o.cls] = (m.byClass[o.cls] ?? 0) + 1;
      perMap.set(o.map, m);
    }
  }
  const moverMaps = [...perMap.values()].sort((a, b) => b.n - a.n || a.map.localeCompare(b.map, undefined, { numeric: true }));
  const hist = { '1': 0, '2': 0, '3': 0, '4-5': 0, '6-10': 0, '11+': 0 };
  for (const m of moverMaps) hist[m.n <= 3 ? String(m.n) : m.n <= 5 ? '4-5' : m.n <= 10 ? '6-10' : '11+']++;
  return { total: objects.length, maps: mapCount, mapsWithObjects: mapsAll.size, balls, classes: by, policy, walkerPolicy, moverMaps, hist };
}

// ---------------------------------------------------------------- output
function table(inv) {
  const c = inv.classes;
  const pacing = c.rotate.objects + c.shuttle.objects + c.sequence.objects;
  const L = [];
  L.push('| Class | Objects | Trainers |', '|---|---|---|');
  L.push(`| static | ${c.static.objects} | ${c.static.trainers} |`);
  L.push(`| look | ${c.look.objects} | ${c.look.trainers} |`);
  L.push(`| wander | ${c.wander.objects} | ${c.wander.trainers} |`);
  L.push(`| pacing (rotate + shuttle + sequence) | ${c.rotate.objects} + ${c.shuttle.objects} + ${c.sequence.objects} = ${pacing} | ${c.rotate.trainers + c.shuttle.trainers + c.sequence.trainers} |`);
  L.push(`| copy player | ${c.copy.objects} | ${c.copy.trainers} |`);
  L.push(`| item balls (apart) | ${inv.balls} | |`);
  L.push(`| all objects | ${inv.total} on ${inv.maps} maps (${inv.mapsWithObjects} hold objects) | |`);
  return L.join('\n');
}

function report(g, inv, o) {
  const L = [`NPC inventory of ${g.rec.title} (${g.id})`, '', table(inv), ''];
  const movers = inv.moverMaps;
  L.push(`Maps with objects that change tile by themselves (wander, shuttle, sequence, copy): ${movers.length}`);
  L.push(`  movers per map: ${Object.entries(inv.hist).filter(([, v]) => v).map(([k, v]) => `${k} on ${v}`).join(', ')}`);
  L.push(`  busiest: ${movers.slice(0, 6).map((m) => `${m.name} ${m.n}`).join(', ')}`);
  const p = inv.policy, w = inv.walkerPolicy;
  L.push('', `Objects hidden by a flag (item balls left out): no flag ${p.none}; policy 0 (per player) ${p[0]}; policy 1 ${p[1]}; policy 2 ${p[2]}`);
  L.push(`Walkers (wander): shared flag ${w[1] + w[2]}, per-player flag ${w[0]}, no flag ${w.none}`);
  if (o.maps) { L.push('', 'Movers per map:'); for (const m of movers) L.push(`  ${m.map} ${m.name}: ${m.n} ${JSON.stringify(m.byClass)}`); }
  return L.join('\n');
}

function main() {
  const argv = process.argv.slice(2);
  const o = { objects: false, maps: false, json: false, rom: null };
  const rest = [];
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--objects') o.objects = true;
    else if (a === '--maps') o.maps = true;
    else if (a === '--json') o.json = true;
    else if (a === '--rom') o.rom = argv[++i];
    else rest.push(a);
  }
  const id = rest[0];
  if (!id) { console.error('usage: node tools/npc-scan.mjs <bpee|bpes|bpre|bpge> [--objects] [--maps] [--json] [--rom <file>]'); process.exit(2); }
  const g = loadGame(id, { romPath: o.rom ?? undefined });
  const objects = readObjects(g, loadClasses(g.rec));
  const inv = inventory(objects, g.maps.length);
  if (o.json) { console.log(JSON.stringify(inv, null, 1)); return; }
  console.log(report(g, inv, o));
  if (o.objects) {
    console.log('', 'map\tlocal id\ttile\ttype\tclass\ttrainer\tflag policy');
    for (const x of objects) if (!x.ball && SYNCED.includes(x.cls)) console.log([x.name, x.lid, `${x.x},${x.y}`, `0x${x.move.toString(16)}`, x.cls, x.trainer ? 'trainer' : '', x.flag ? x.policy : '-'].join('\t'));
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) main();
