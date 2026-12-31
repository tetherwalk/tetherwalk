// SPDX-License-Identifier: GPL-3.0-or-later

import { readFileSync } from 'node:fs';
import { join } from 'node:path';

export const CATS = ['route', 'gym', 'leader', 'rival', 'evil', 'elite', 'post'];
const GROUPS = ['leader', 'elite', 'champion']; // the categories with a person behind each id (the Champion is in `elite`)

// The names pret's rematch table lists after the first of each entry (the first is the one-time battle). Emerald's gRematchTable has
// REMATCH(TRAINER_A_1, TRAINER_A_2, ..., MAP_X) rows; FireRed's sRematches have { {TRAINER_A, TRAINER_A_2, SKIP, ...}, MAP(...) }
// rows. Anything else in the row (MAP_*, SKIP) is not a trainer.
export function pretRematch(pret, R) {
  const text = readFileSync(join(pret, R.file), 'utf8');
  const out = new Set();
  let rows = 0;
  for (const m of text.matchAll(new RegExp(R.row, 'g'))) {
    const names = [...m[1].matchAll(/\bTRAINER_\w+/g)].map((x) => x[0]);
    if (!names.length) continue;
    rows++;
    for (const n of names.slice(1)) if (n !== names[0]) out.add(n); // Emerald's Elite Four rows repeat the one id: still the one-time battle
  }
  if (!rows) throw new Error(`trainer-cats: no rematch rows in ${R.file}`);
  return out;
}

// One person's key from a pret trainer constant: TRAINER_ROXANNE_1 -> ROXANNE, TRAINER_CHAMPION_FIRST_SQUIRTLE -> CHAMPION_FIRST
export const pretWho = (name, strip) => name.replace(/^TRAINER_/, '').replace(strip, '').replace(/_\d+$/, '');

// trainers: [{ id, cls (class constant), name (constant, pret only), who (person key) }]; rows: the pairing rows ({ id, map });
// rematch: Set of ids; cfg: G.cats. Returns { cat: Map id -> category, person: Map id -> "leader:3", counts, people }.
export function classify({ trainers, rows, rematch, cfg, fail }) {
  const byName = new Map(trainers.filter((t) => t.name).map((t) => [t.name, t.id]));
  const idOf = (x) => {
    if (typeof x === 'number') return x;
    if (!byName.has(x)) fail(`cats: ${x} is not a trainer of this game`);
    return byName.get(x);
  };
  const forced = new Map();
  for (const [cat, list] of Object.entries(cfg.ids ?? {})) {
    if (!CATS.includes(cat)) fail(`cats.ids: "${cat}" is not a category`);
    for (const x of list) {
      const id = idOf(x);
      if (forced.has(id) && forced.get(id) !== cat) fail(`cats.ids: trainer ${id} is forced to ${forced.get(id)} and ${cat}`);
      forced.set(id, cat);
    }
  }
  const classOf = new Map();
  for (const [what, list] of Object.entries(cfg.classes)) for (const c of list) classOf.set(c, what);
  const rivalOnly = cfg.rivalName ? new RegExp(cfg.rivalName) : null;
  const postName = cfg.postName ? new RegExp(cfg.postName) : null;
  const byClass = (t) => {
    const what = classOf.get(t.cls);
    if (what === 'rival' && rivalOnly && !rivalOnly.test(t.name ?? '')) return null;
    return what ?? null; // leader | elite | champion | rival | evil
  };
  const catOf = new Map(), kindOf = new Map(); // kindOf: leader | elite | champion, for the person key
  const first = (t) => {
    if (forced.has(t.id)) {
      const cat = forced.get(t.id);
      if (GROUPS.includes(cat)) kindOf.set(t.id, cat); // a forced leader or elite is a person too
      return cat;
    }
    if (rematch.has(t.id) || (postName && postName.test(t.name ?? ''))) return 'post';
    const what = byClass(t);
    if (what === 'champion') { kindOf.set(t.id, 'champion'); return 'elite'; }
    if (what === 'elite' || what === 'leader') kindOf.set(t.id, what);
    return what;
  };
  const decided = new Map(trainers.map((t) => [t.id, first(t)]));
  // gym maps: those of the leaders' battles (a pairing row of a leader) and every "_Gym" map
  const gymRe = new RegExp(cfg.gymMap ?? '_Gym');
  const mapOfId = new Map(rows.map((r) => [r.id, r.map]));
  const leaderMaps = new Set(rows.filter((r) => decided.get(r.id) === 'leader').map((r) => r.map));
  for (const t of trainers) {
    let cat = decided.get(t.id);
    if (!cat) {
      const map = mapOfId.get(t.id);
      cat = map !== undefined && (leaderMaps.has(map) || gymRe.test(map)) ? 'gym' : 'route';
    }
    catOf.set(t.id, cat);
  }
  // the person behind each id of a group: numbered in order of the lowest id
  const person = new Map(), people = Object.fromEntries(GROUPS.map((g) => [g, new Map()]));
  for (const t of [...trainers].sort((a, b) => a.id - b.id)) {
    const g = kindOf.get(t.id);
    if (!g || !GROUPS.includes(g) || catOf.get(t.id) !== (g === 'champion' ? 'elite' : g)) continue;
    const m = people[g];
    if (!m.has(t.who)) m.set(t.who, m.size + 1);
    person.set(t.id, `${g}:${m.get(t.who)}`);
  }
  const counts = Object.fromEntries(CATS.map((c) => [c, 0]));
  for (const c of catOf.values()) counts[c]++;
  const n = Object.fromEntries(GROUPS.map((g) => [g, people[g].size]));
  for (const [g, want] of Object.entries(cfg.expect ?? {})) {
    if (n[g] !== want) fail(`cats: ${n[g]} ${g} people, the config expects ${want}`);
  }
  if (!counts.rival) fail('cats: no rival trainer');
  return { cat: catOf, person, counts, people: n };
}

// The Lua file. `label(t)` is the comment after an id (the constant, or the class when the game's constants are not the hack's)
export function catsLua({ G, tool, trainers, result, source }) {
  const byId = new Map(trainers.map((t) => [t.id, t]));
  const ids = [...result.cat].filter(([, c]) => c !== 'route').map(([id]) => id).sort((a, b) => a - b);
  const note = (id) => {
    const t = byId.get(id);
    return t.name ? t.name : t.cls.replace(/^TRAINER_CLASS_/, '');
  };
  const c = result.counts, p = result.people;
  const lines = [
    '-- Trainer categories: trainer id -> category, for the Custom difficulty mode (ai_cat_*).',
    '-- route (an id not listed here), gym, leader, rival, evil (admins and bosses), elite (Elite Four and Champion), post (rematches and post-game).',
    '-- person: the leader / Elite Four member / Champion behind an id ("leader:3"), the same number for every id of one person.',
    `-- GENERATED by ${tool}; do not edit by hand. Rule: tools/trainer-cats.mjs, per-game data: tools/games/${G.id}.mjs cats.`,
    `-- Source: ${source}. Target ROM: ${G.target}.`,
    `-- ${trainers.length} trainers: ${CATS.map((k) => `${c[k]} ${k}`).join(', ')}; ${p.leader} leaders, ${p.elite} Elite Four, ${p.champion} Champion.`,
    'return {',
    '  cat = {',
    ...ids.map((id) => `    [${id}] = "${result.cat.get(id)}", -- ${note(id)}`),
    '  },',
    '  person = {',
    ...[...result.person].sort((a, b) => a[0] - b[0]).map(([id, v]) => `    [${id}] = "${v}",`),
    '  },',
    '}',
    '',
  ];
  return lines.join('\n');
}
