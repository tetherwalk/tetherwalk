#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// The gyms of a game whose maps carry no gym name and whose trainers carry no leader class (a hack with renamed maps).
//
//   node tools/story-gyms.mjs <id> [--check]
//
// A gym leader is the trainer whose object script reaches a trainerbattle and, in its continue script, gives one of the game's leader
// TMs (tools/games/<id>.mjs gifts.leaderTm: setorcopyvar/setvar of the item id); the gym is that map, and its trainers are the other
// trainerbattles of the map's objects. The result is the `pairs.gyms` table of the game's config ([{ leaders, trainers }] in badge
// order), which tools/gen-pairs.mjs (pairUp, rule 2b) pairs; --check fails when the config differs from the image.
import { join, dirname } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { loadGame, mapRoots, analyse } from './story-lib.mjs';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');

export function gymsOf(g, tms) {
  const TMS = new Set(tms);
  const nm = (a) => g.data.cmds[g.r8(a)]?.name;
  const out = [];
  for (const m of g.maps) {
    if (/^(\w+?_Gym)/.test(m.name)) continue; // the maps still named *_Gym are pairUp's rule 2 (Emerald's Rustboro and Mossdeep gyms keep their rows)
    const leaders = new Set(), all = new Set();
    let tm = null;
    for (const r of mapRoots(g, m)) {
      if (r.src !== 'npc') continue;
      const f = analyse(g, r.addr, 6);
      const ids = [], items = [];
      for (const a of f.seen) {
        if (nm(a) === 'trainerbattle') {
          ids.push(g.r16(a + 2));
          if (g.r8(a + 1) === 13) ids.push(g.r16(a + 2 + 2 + 4 + 4)); // the double form with a second trainer (extraTrainerTypes)
        }
        if (nm(a) === 'setorcopyvar' || nm(a) === 'setvar') { const it = g.r16(a + 3); if (TMS.has(it)) items.push(it); }
      }
      for (const id of ids) all.add(id);
      if (ids.length && items.length) { for (const id of ids) leaders.add(id); tm = items[0]; }
    }
    if (leaders.size && tm !== null) out.push({ map: m.key, tm, leaders: [...leaders].sort((a, b) => a - b), trainers: [...all].filter((x) => !leaders.has(x)).sort((a, b) => a - b) });
  }
  const order = (e) => tms.indexOf(e.tm);
  return out.filter((e) => order(e) >= 0).sort((a, b) => order(a) - order(b));
}

async function main() {
  const argv = process.argv.slice(2);
  const id = argv.find((a) => !a.startsWith('--'));
  if (!id) { console.error('usage: node tools/story-gyms.mjs <id> [--check]'); process.exit(2); }
  const cfg = (await import(pathToFileURL(join(root, 'tools', 'games', `${id}.mjs`)).href)).default;
  const tms = cfg.gifts?.leaderTm;
  if (!tms) { console.error(`tools/games/${id}.mjs has no gifts.leaderTm`); process.exit(2); }
  const found = gymsOf(loadGame(id), tms);
  const norm = (a) => JSON.stringify(a.map((e) => ({ leaders: e.leaders, trainers: e.trainers })));
  for (const e of found) console.log(`gym ${e.map} (TM ${e.tm}): leaders ${e.leaders.join(' ')}; trainers ${e.trainers.join(' ')}`);
  if (argv.includes('--check')) {
    const want = cfg.pairs?.gyms ?? [];
    if (norm(found) !== norm(want)) { console.error(`tools/games/${id}.mjs pairs.gyms differs from the image:\n  image  ${norm(found)}\n  config ${norm(want)}`); process.exit(1); }
    console.error(`story-gyms ${id}: ${found.length} gyms, the config matches the image`);
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) await main();
