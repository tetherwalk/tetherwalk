#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Lists the people of a game's world a side walk may miss: who asks something and is in no side catalogue (--kind asks), who
// gives something without asking (--kind gives) or who gives items after a trainer battle (--kind prizes). Reads the ROM only; --out writes the list harness/side-sweep.mjs plays.
import { readdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { familyOfGame, listLine } from './lib/side-sweep.mjs';

const USAGE = 'node harness/side-askers.mjs --game rr41|bpre|bpee --kind asks|gives|prizes [--out <file>]';
const arg = (name, fallback) => { const i = process.argv.indexOf(`--${name}`); return i > 0 ? process.argv[i + 1] : fallback; };
const game = arg('game', null), kind = arg('kind', null), outFile = arg('out', null);
if (!['rr41', 'bpre', 'bpee'].includes(game) || !['asks', 'gives', 'prizes'].includes(kind)) throw new Error(USAGE);

const here = dirname(fileURLToPath(import.meta.url));
const { readWorld } = await import('./lib/nav.mjs');
const { loadGame, readers } = await import('../tools/story-lib.mjs');
const loaded = loadGame(game);
const { ok, r8, r16, r32 } = readers(loaded.rom);
const { cmds, tb } = loaded.data;
const maps = [...readWorld(loaded, familyOfGame(game)).maps.values()];

// ---------------------------------------------------------------- asks: what a person's script can do
// every command reachable from `address`, jumps and calls followed
function features(address) {
  const seen = new Set(), queue = [[address, 0]], found = new Set();
  while (queue.length) {
    let [at, depth] = queue.pop();
    if (depth > 10 || !ok(at)) continue;
    for (let n = 0; n < 400; n++) {
      if (seen.has(at)) break;
      seen.add(at);
      const cmd = cmds[r8(at)];
      if (!cmd) break;
      let len = cmd.len;
      if (cmd.name === 'trainerbattle') {
        len = 6 + 4 * (tb[r8(at + 1)]?.n ?? 2);
        found.add('battle');
      }
      if (/yesnobox/.test(cmd.name)) found.add('yesno');
      if (cmd.name === 'callstd' && r8(at + 1) === 5) found.add('yesno');
      if (cmd.name === 'callstd' && r8(at + 1) === 0) found.add('hands'); // "obtained the ..."
      if (/multichoice/.test(cmd.name)) found.add('multi');
      if (/^give(item|mon|egg)|additem/.test(cmd.name)) found.add('gives');
      if (/pokemart/.test(cmd.name)) found.add('mart');
      if (/dowildbattle/.test(cmd.name)) found.add('wild');
      if (/^(goto|call)$/.test(cmd.name)) queue.push([r32(at + 1), depth + 1]);
      if (/^(goto|call)_if$/.test(cmd.name)) queue.push([r32(at + 2), depth + 1]);
      at += len;
      if (['end', 'return', 'goto'].includes(cmd.name)) break;
    }
  }
  return found;
}

// 'Map#lid' of everything the side catalogues of this game already play (Emerald has none)
async function catalogued() {
  const done = new Set();
  if (familyOfGame(game) !== 'frlg') return done;
  const { REC } = await import('./lib/addr.mjs');
  if (REC.id !== game) throw new Error(`the catalogues follow the ROM of the environment (${REC.id}), not --game ${game}`);
  const collect = (node, depth) => {
    if (!node || typeof node !== 'object') return;
    if (node.map && node.lid !== undefined) for (const lid of [node.lid].flat()) done.add(`${node.map}#${lid}`);
    for (const child of Object.values(node)) if (depth < 6) collect(child, depth + 1);
  };
  const files = readdirSync(join(here, 'lib'))
    .filter((f) => /^side-(things|points).*\.mjs$/.test(f) && !/test/.test(f))
    .filter((f) => game === 'rr41' || !/^side-things-rr/.test(f));
  for (const file of files) {
    for (const value of Object.values(await import(`./lib/${file}`))) collect(value, 0);
  }
  return done;
}

// ---------------------------------------------------------------- prizes: what follows a won trainer battle
// the ways through a script that give an item after a trainer battle, each as 'T<trainer>/<type> G<item> F<flag>' in order
function prizeWays(address) {
  const out = new Set(), seen = new Set(), queue = [{ at: address, stack: [], events: null, var8000: 0 }];
  const keep = (events) => { if (events?.some((e) => e[0] === 'G')) out.add(events.join(' ')); };
  let n = 0;
  while (queue.length && n < 20000) {
    let { at, stack, events, var8000 } = queue.pop();
    for (;;) {
      n++;
      if (!ok(at) || n > 20000) break;
      const key = `${at}:${stack.join()}:${events ? events.join() : ''}`;
      if (seen.has(key)) break;
      seen.add(key);
      const op = r8(at), cmd = cmds[op];
      if (!cmd) break;
      const { name } = cmd;
      if (name === 'trainerbattle') {
        const type = r8(at + 1), count = tb[type]?.n ?? 2;
        events = [`T${r16(at + 2)}/${type}`];
        const pointers = [];
        for (let i = 0; i < count; i++) pointers.push(r32(at + 6 + 4 * i));
        // the types with a script of their own after the win
        if ([1, 2, 6, 8].includes(type)) {
          const next = pointers[type === 6 || type === 8 ? 3 : 2] ?? pointers.at(-1);
          queue.push({ at: next, stack: [], events: [...events], var8000: 0 });
        }
        at += 6 + 4 * count;
        continue;
      }
      if (events) {
        if (name === 'setorcopyvar' && r16(at + 1) === 0x8000) var8000 = r16(at + 3);
        if (name === 'callstd' && r8(at + 1) <= 1) events = [...events, `G${var8000}`];
        if (name === 'additem') events = [...events, `G${r16(at + 1)}`];
        if (name === 'setflag') events = [...events, `F${r16(at + 1).toString(16)}`];
      }
      if (name === 'end') { keep(events); break; }
      if (name === 'return') {
        if (!stack.length) { keep(events); break; }
        at = stack.at(-1);
        stack = stack.slice(0, -1);
        continue;
      }
      if (name === 'goto') { at = r32(at + 1); continue; }
      if (name === 'call') {
        if (stack.length > 8) break;
        stack = [...stack, at + 5];
        at = r32(at + 1);
        continue;
      }
      if (name === 'goto_if') {
        queue.push({ at: r32(at + 2), stack, events, var8000 });
        at += 6;
        continue;
      }
      if (name === 'call_if') {
        queue.push({ at: r32(at + 2), stack: [...stack, at + 6], events, var8000 });
        at += 6;
        continue;
      }
      at += cmd.len;
    }
  }
  return out;
}

// ---------------------------------------------------------------- the list: one entry per script
const skip = kind !== 'prizes' ? await catalogued() : new Set();
// what a person's script shows in the table, or null when it is not of this kind
function detail(script) {
  if (kind === 'prizes') {
    const ways = prizeWays(script);
    return ways.size ? [...ways].slice(0, 3).join(' || ') : null;
  }
  const found = features(script);
  if (kind === 'gives') return (found.has('hands') || found.has('gives')) && !found.has('yesno') && !found.has('multi') && !found.has('battle') ? [...found].join(',') : null;
  return found.has('yesno') || found.has('multi') ? [...found].join(',') : null;
}
const scripts = new Map();
let people = 0;
for (const m of maps) {
  for (const o of m.objects) {
    if (!o.script) continue;
    const text = detail(o.script);
    if (text === null || skip.has(`${m.name}#${o.lid}`) || skip.has(`${m.key}#${o.lid}`)) continue;
    people++;
    if (!scripts.has(o.script)) scripts.set(o.script, { text, at: [] });
    scripts.get(o.script).at.push({ map: m.name, lid: o.lid, flag: o.flag ?? 0 });
  }
}

for (const [script, { text, at }] of scripts) {
  const shown = at.slice(0, 2).map((p) => `${p.map}#${p.lid}/f${p.flag.toString(16)}`).join(' ');
  console.log(`${script.toString(16)} ${shown}${at.length > 2 ? ` +${at.length - 2}` : ''} | ${text}`);
}
console.log(`${kind} ${game}: ${people} people, ${scripts.size} scripts${kind !== 'prizes' ? `, ${skip.size} catalogued` : ''}`);
if (outFile) writeFileSync(outFile, [...scripts].map(([script, { at }]) => `${listLine(at[0].map, at[0].lid, script)}\n`).join(''));
process.exit(0);
