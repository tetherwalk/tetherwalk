#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Generates the trainer pairing table from a pret checkout (used only as a reference).
//
//   node tools/gen-pairs.mjs [--game <id>] [--check] <pret-master> <pret-symbols>
//
// --game <id>  which game and revision (tools/games/<id>.mjs); default bpee
// --check      generates in memory and fails if a committed file differs (nothing is written)
//
// Outputs (committed; the paths come from the game's config):
//   lua/data/pairs.lua        table used by the client: trainer -> { partner, kind, prize, number of Pokémon, defeat
//                             text (address in the ROM, from the .sym file; 0 if not found) }
//  .md  the same table in readable form, with the rule
//
// Only DATA (ids, positions, levels, classes). No trainer or party is invented: everything comes from data/maps,
// src/data/trainers.h, src/data/trainer_parties.h, include/constants/opponents.h and gTrainerMoneyTable (src/battle_main.c).
//
// Rule (deterministic; the same input always gives the same table):
//  1. Trainers: every trainerbattle in a map script (single, no_intro, continue_script and double). Excluded:
//     rematches, and Pyramid and Hill (other modes). Position: that of the object (or the event tile) whose script leads to the
//     battle; if there is none, no position.
//  2. Gyms (maps *_Gym*): the leader (class LEADER) with 4 Pokémon or more battles alone with their full party, two at
//     once (6 against 6 with the 3+3). With 3 or fewer they go with the nearest trainer of their gym (same map first;
//     Manhattan distance; tie, lower id), who also battles alone when met.
//  3. Other maps (except the story bosses, BOSS): trainers of the same map at DISTANCE_MAX or less are paired, two by two, by
//     increasing distance (tie: lower id). Those that are already double battles (trainerbattle_double) are not paired.
//  4. A loner with a single Pokémon is paired with another trainer of their same map even if far away: first the nearest
//     loner (both end up paired); if none is left, the nearest even if already paired (only in this
//     direction: that one stays with theirs). Bosses, leaders and double battles do not take part.
//     In rules 3 and 4 the second trainer of a pair is beaten without their own script ever running, so it must not do
//     anything the first one's does not (a door, a story flag or var, an item): see GIVES below. Two who both end up
//     paired must therefore change the same things.
//  5. Those left over battle alone: they send out two Pokémon at once.
//  6. The rival (TRAINER_MAY_*, TRAINER_BRENDAN_*) is never paired: their party is split in order with the small rival.
//  Prize of each trainer: the original's (4 × level of the last Pokémon × value of its class; ×2 if its original
//  battle is a double). In a pair the total prize is the sum of the two and each player receives half.
import { readFileSync, readdirSync, existsSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs, commit, writer, GAMES } from './games/index.mjs';
import { hasMaintainerData, maintainerPath } from './maintainer-data.mjs';
import { classify, catsLua, pretRematch, pretWho } from './trainer-cats.mjs';

export const DISTANCE_MAX = 10;
export const KIND = { LEADER: 1, PAIR: 2, ALONE: 3, LEADER_ALONE: 4, RIVAL: 5 };
export const LEADER_FULL_TEAM = 4; // a leader with at least this many Pokémon battles alone with their full party
// Per-game data (files read, story-boss classes, rival, prose) is G.pairs in tools/games/<id>.mjs

// ---------------------------------------------------------------- reading pret
function readPret(pret, P) {
  const ids = new Map();
  for (const m of readFileSync(join(pret, P.files.opponents), 'utf8').matchAll(/^#define (TRAINER_\w+)\s+(\d+)\s*$/gm)) {
    ids.set(m[1], Number(m[2]));
  }
  const money = new Map();
  const mt = readFileSync(join(pret, P.files.money), 'utf8').match(/gTrainerMoneyTable\[\] =\s*\{([\s\S]*?)\};/)[1];
  let moneyDefault = null;
  for (const m of mt.matchAll(/\{\s*(TRAINER_CLASS_\w+|0xFF)\s*,\s*(\d+)\s*\}/g)) {
    if (m[1] === '0xFF') moneyDefault = Number(m[2]); else money.set(m[1], Number(m[2]));
  }
  const parties = new Map();
  for (const m of readFileSync(join(pret, P.files.parties), 'utf8').matchAll(/(sParty_\w+)\[\] = \{([^;]*)\};/g)) {
    const lv = [...m[2].matchAll(/\.lvl = (\d+)/g)].map((x) => Number(x[1]));
    parties.set(m[1], lv);
  }
  const trainers = new Map();
  const th = readFileSync(join(pret, P.files.trainers), 'utf8');
  for (const m of th.matchAll(/\[(TRAINER_\w+)\] =\s*\{([\s\S]*?)\n    \},/g)) {
    const cls = m[2].match(/\.trainerClass = (\w+)/)?.[1];
    const party = m[2].match(/\.party = \w+\((sParty_\w+)\)/)?.[1];
    const name = m[2].match(/\.trainerName = _\("([^"]*)"\)/)?.[1] ?? '';
    const dbl = /\.doubleBattle = TRUE/.test(m[2]);
    if (!ids.has(m[1])) continue;
    const lv = party ? parties.get(party) : null;
    trainers.set(m[1], { id: ids.get(m[1]), cls, name, double: dbl, levels: lv ?? [] });
  }
  return { ids, money, moneyDefault, trainers };
}

// Labels of each map's scripts (and of data/scripts, to follow goto/call)
function readLabels(pret) {
  const labels = new Map();
  const mapOf = new Map();
  const next = new Map(); // label -> the one written after it in its file
  const read = (file, map) => {
    let cur = null, before = null;
    for (const raw of readFileSync(file, 'utf8').split('\n')) {
      const line = raw.replace(/@.*$/, '').trim();
      const m = line.match(/^(\w+)::?$/);
      if (m) { cur = []; labels.set(m[1], cur); if (map) mapOf.set(m[1], map); if (before) next.set(before, m[1]); before = m[1]; continue; }
      if (cur && line) cur.push(line);
    }
  };
  const mapsDir = join(pret, 'data', 'maps');
  for (const d of readdirSync(mapsDir).sort()) {
    const f = join(mapsDir, d, 'scripts.inc');
    if (existsSync(f)) read(f, d);
  }
  for (const f of readdirSync(join(pret, 'data', 'scripts')).sort()) if (f.endsWith('.inc')) read(join(pret, 'data', 'scripts', f), null);
  return { labels, mapOf, next };
}

// Battles a script reaches: [{ trainer, double, lose }] (lose: label of the defeat text)
// GIVES: what the script after a won battle (a continuation script) changes for good. It runs only then: talking to a
// beaten trainer goes on after the trainerbattle command, so a trainer beaten as somebody's second never runs it. Flags and
// saved variables (temporary and scratch ones are not kept), objects, other trainers' marks, items and the like. Not a map block
// (setmetatile): it lasts until the map is loaded again, and what is drawn then is the map's own load script's doing, from a flag, a
// variable (both counted here) or the trainer's mark, which the second trainer of a pair gets too (Petalburg's gym rooms).
const KEPT_VAR = /^VAR_(?!TEMP_|0x8|RESULT\b|SPECIAL|OBJ_GFX)/;
const ONCE_RE = /^(finditem|giveitem\w*|additem|removeitem|givemon|giveegg|givedecoration|adddecoration|addmoney|removemoney|addcoins|removecoins|givecoins|warp\w*)\b/;
const ENDS_RE = /^(end|return|goto|gotostd|returnram|endram)\b/;
function continueLabel(line) {
  const args = line.replace(/^\w+\s+/, '').split(',').map((a) => a.trim());
  let i = -1;
  if (/^trainerbattle_single\b/.test(line)) i = 3;
  else if (/^trainerbattle_double\b/.test(line)) i = 4;
  else if (/^trainerbattle\s+TRAINER_BATTLE_CONTINUE_SCRIPT_DOUBLE/.test(line)) i = 6;
  else if (/^trainerbattle\s+TRAINER_BATTLE_CONTINUE_SCRIPT/.test(line)) i = 5;
  return i >= 0 && args[i] && args[i] !== 'FALSE' ? args[i] : null;
}
export function givesOf({ labels, next }, start) {
  const out = new Set(), seen = new Set(), stack = [start];
  while (stack.length) {
    const l = stack.pop();
    if (seen.has(l) || !labels.has(l)) continue;
    seen.add(l);
    const lines = labels.get(l);
    lines.forEach((line, i) => {
      const [op, ...rest] = line.split(/[\s,]+/);
      if (/^(set|clear)flag$/.test(op)) { if (!rest[0].startsWith('FLAG_TEMP_')) out.add(`flag ${rest[0]}`); }
      else if (/^(setvar|addvar|subvar|copyvar|setorcopyvar)$/.test(op)) { if (KEPT_VAR.test(rest[0])) out.add(`var ${rest[0]}`); }
      else if (/^(setmaplayoutindex|setworldmapflag|settrainerflag|cleartrainerflag)$/.test(op)) out.add(line.replace(/\s+/g, ' '));
      else if (/^(add|remove)object(at)?$/.test(op)) out.add(`${op} ${/^VAR_/.test(rest[0]) ? `${l}:${i}` : rest.join(' ')}`);
      else if (ONCE_RE.test(line)) out.add(`${op} ${l}:${i}`); // each one gives its own: only the same command is the same
      if (/^(goto|call|case|trainerbattle)/.test(op)) for (const a of rest) if (labels.has(a)) stack.push(a);
    });
    if (next.has(l) && !ENDS_RE.test(lines.at(-1) ?? '')) stack.push(next.get(l)); // the script runs on into the next label
  }
  return out;
}

const BATTLE_RE = /^trainerbattle_(single|no_intro|double)\s+(TRAINER_\w+)|^trainerbattle\s+TRAINER_BATTLE_(SINGLE|CONTINUE_SCRIPT|CONTINUE_SCRIPT_NO_MUSIC|SINGLE_NO_INTRO_TEXT|DOUBLE|CONTINUE_SCRIPT_DOUBLE|CONTINUE_SCRIPT_DOUBLE_NO_MUSIC)\s*,\s*(TRAINER_\w+)/;
// Macro arguments (asm/macros/event.inc): _single/_double trainer, intro, lose; _no_intro trainer, lose;
// trainerbattle type, trainer, local_id, pointer1 (lose if SINGLE_NO_INTRO_TEXT), pointer2 (lose otherwise).
function loseText(line, how) {
  const args = line.replace(/^\w+\s+/, '').split(',').map((a) => a.trim());
  const i = how === 'no_intro' ? 1 : how === 'single' || how === 'double' ? 2 : how === 'SINGLE_NO_INTRO_TEXT' ? 3 : 4;
  return args[i] ?? null;
}
function battlesOf(labels, label) {
  const out = [];
  const seen = new Set();
  const walk = (l, depth) => {
    if (seen.has(l) || depth > 4 || !labels.has(l)) return;
    seen.add(l);
    for (const line of labels.get(l)) {
      const m = line.match(BATTLE_RE);
      if (m) {
        const how = m[1] ?? m[3];
        out.push({ trainer: m[2] ?? m[4], double: /DOUBLE|double/.test(how), lose: loseText(line, how) });
        continue;
      }
      const g = line.match(/^(?:goto|call)(?:_if_\w+)?\s+(?:[^,]+,\s*){0,2}?(\w+)\s*$/);
      if (g) walk(g[1], depth + 1);
    }
  };
  walk(label, 0);
  return out;
}

// ---------------------------------------------------------------- the rule
export function build(pret, P = GAMES.bpee.pairs) {
  const { money, moneyDefault, trainers } = readPret(pret, P);
  const { labels, mapOf, next } = readLabels(pret);
  const rivalRe = new RegExp(P.rival);
  const rival = (t) => rivalRe.test(t);
  const found = new Map(); // name -> { map, x, y, double }
  const mapsDir = join(pret, 'data', 'maps');
  for (const d of readdirSync(mapsDir).sort()) {
    const f = join(mapsDir, d, 'map.json');
    if (!existsSync(f)) continue;
    const map = JSON.parse(readFileSync(f, 'utf8'));
    const events = [...(map.object_events || []), ...(map.coord_events || [])];
    for (const e of events) {
      if (!e.script || !/^\w+$/.test(e.script)) continue;
      for (const b of battlesOf(labels, e.script)) {
        if (!trainers.has(b.trainer) || found.has(b.trainer)) continue;
        found.set(b.trainer, { map: d, x: e.x, y: e.y, double: b.double, lose: b.lose });
      }
    }
  }
  // battles in the map's scripts that no object or tile leads to (scenes): no position
  for (const [label, lines] of labels) {
    const map = mapOf.get(label);
    if (!map) continue;
    for (const line of lines) {
      const m = line.match(BATTLE_RE);
      if (!m) continue;
      const t = m[2] ?? m[4];
      if (!trainers.has(t) || found.has(t)) continue;
      found.set(t, { map, x: null, y: null, double: /DOUBLE|double/.test(m[1] ?? m[3]), lose: loseText(line, m[1] ?? m[3]) });
    }
  }

  const gives = new Map(); // trainer name -> what any of their continuation scripts changes
  for (const lines of labels.values()) {
    for (const line of lines) {
      const m = line.match(BATTLE_RE), to = m && continueLabel(line);
      if (!to) continue;
      const t = m[2] ?? m[4];
      gives.set(t, new Set([...(gives.get(t) ?? []), ...givesOf({ labels, next }, to)]));
    }
  }

  const rows = [...found].map(([name, f]) => {
    const t = trainers.get(name);
    const value = money.get(t.cls) ?? moneyDefault;
    const last = t.levels.at(-1) ?? 0;
    const double = f.double || t.double;
    return { name, id: t.id, tname: t.name, cls: t.cls, ...f, double, n: t.levels.length, gives: gives.get(name),
      prize: 4 * last * value * (double ? 2 : 1), partner: 0, kind: rival(name) ? KIND.RIVAL : KIND.ALONE };
  }).sort((a, b) => a.id - b.id);
  // every trainer of pret's table, for tools/trainer-cats.mjs
  const all = [...trainers].map(([name, t]) => ({ id: t.id, cls: t.cls, name, who: name })).sort((x, y) => x.id - y.id);
  return { ...pairUp(rows, P), all };
}

// Rules 2-4 over the rows of every trainer (shared with other generators): each row { name, id, cls (class
// name), map (map name), x, y (null: no position), double, n, kind (ALONE or RIVAL), partner 0 }; sets kind, partner, far, oneway.
// P.leaderIds: gym leaders whose class is not the leaders' (rule 2 takes them too). P.solo: ids that are never paired.
// A row may carry what its scripts say (a private generator): scripts (the set of those that fight it; two rows that share one
// are never paired), again (its battle can be offered after its mark: never paired) and gives (what their script changes once
// beaten: a second trainer gives nothing the first one does not)
export function pairUp(rows, P) {
  const BOSS = P.boss;
  const byName = new Map(rows.map((r) => [r.name, r]));
  const dist = (a, b) => (a.x === null || b.x === null ? Infinity : Math.abs(a.x - b.x) + Math.abs(a.y - b.y));
  const gymOf = (map) => map.match(/^(\w+?_Gym)/)?.[1] ?? null;

  const listed = new Set(P.leaderIds ?? []), solo = new Set([...listed, ...(P.solo ?? []), ...rows.filter((r) => r.again).map((r) => r.id)]);
  const oneScript = (a, b) => !!a.scripts && !!b.scripts && [...a.scripts].some((k) => b.scripts.has(k));
  const isLeader = (r) => r.cls === P.leaderClass || listed.has(r.id);
  const covers = (a, b) => [...(b.gives ?? [])].every((k) => a.gives?.has(k)); // a's script does all that b's does
  const alike = (a, b) => covers(a, b) && covers(b, a); // two who are each other's second
  // 2. gyms
  for (const leader of rows.filter((r) => isLeader(r) && gymOf(r.map))) {
    const gym = gymOf(leader.map);
    const cands = rows.filter((r) => r !== leader && gymOf(r.map) === gym && !isLeader(r) && !solo.has(r.id) && !oneScript(r, leader))
      .sort((a, b) => (a.map === leader.map ? 0 : 1) - (b.map === leader.map ? 0 : 1) || dist(a, leader) - dist(b, leader) || a.id - b.id);
    if (leader.n >= LEADER_FULL_TEAM) leader.kind = KIND.LEADER_ALONE;
    else if (cands.length) { leader.partner = cands[0].id; leader.kind = KIND.LEADER; }
  }
  // 2b. a game whose gyms are not named maps nor have a leader class (a hack with renamed maps) lists them: P.gyms = [{ leaders: [ids],
  // trainers: [ids] }]. Each leader takes the lowest-id trainer of its gym that the scan reached (a full-team leader goes alone);
  // gym members never pair in rules 3 and 4
  const inGym = new Set();
  for (const gym of P.gyms ?? []) {
    const mates = gym.trainers.filter((id) => rows.some((r) => r.id === id));
    for (const id of [...gym.leaders, ...gym.trainers]) inGym.add(id);
    for (const leader of rows.filter((r) => gym.leaders.includes(r.id))) {
      if (leader.n >= LEADER_FULL_TEAM) leader.kind = KIND.LEADER_ALONE;
      else {
        const free = mates.filter((id) => !solo.has(id) && !oneScript(rows.find((r) => r.id === id), leader));
        if (free.length) { leader.partner = Math.min(...free); leader.kind = KIND.LEADER; }
      }
    }
  }
  // 3. routes and other maps
  const free = rows.filter((r) => !gymOf(r.map) && !inGym.has(r.id) && !solo.has(r.id) && !r.double && r.x !== null && !BOSS.includes(r.cls));
  const cand = [];
  for (let i = 0; i < free.length; i++) {
    for (let j = i + 1; j < free.length; j++) {
      const a = free[i], b = free[j];
      if (a.map !== b.map || oneScript(a, b) || !alike(a, b)) continue;
      const d = dist(a, b);
      if (d <= DISTANCE_MAX) cand.push([d, Math.min(a.id, b.id), Math.max(a.id, b.id), a, b]);
    }
  }
  cand.sort((p, q) => p[0] - q[0] || p[1] - q[1] || p[2] - q[2]);
  for (const [, , , a, b] of cand) {
    if (a.kind !== KIND.ALONE || b.kind !== KIND.ALONE) continue;
    a.partner = b.id; b.partner = a.id; a.kind = b.kind = KIND.PAIR;
  }
  // 4. loners with a single Pokémon: with another of the same map, even if far away
  const pairable = (r) => !r.double && !BOSS.includes(r.cls) && !inGym.has(r.id) && !solo.has(r.id);
  const near = (a) => (p, q) => dist(p, a) - dist(q, a) || p.id - q.id;
  for (const a of rows.filter((r) => r.kind === KIND.ALONE && r.n === 1 && pairable(r))) {
    if (a.kind !== KIND.ALONE) continue; // already paired by another loner
    const same = rows.filter((r) => r !== a && r.map === a.map && pairable(r) && !oneScript(a, r));
    const freeOne = same.filter((r) => r.kind === KIND.ALONE && alike(a, r)).sort(near(a))[0];
    if (freeOne) { a.partner = freeOne.id; freeOne.partner = a.id; a.kind = freeOne.kind = KIND.PAIR; a.far = freeOne.far = true; continue; }
    const any = same.filter((r) => r.kind === KIND.PAIR && covers(a, r)).sort(near(a))[0];
    if (any) { a.partner = any.id; a.kind = KIND.PAIR; a.far = true; a.oneway = true; }
  }
  return { rows, byName };
}

// ---------------------------------------------------------------- output
function main() {
  const opts = parseArgs(process.argv.slice(2));
  const G = opts.game;
  const P = G.pairs;
  const [pret, symDir] = opts.args;
  if (!pret || !symDir) { console.error('usage: node tools/gen-pairs.mjs [--game <id>] [--check] <pret-master> <pret-symbols>'); process.exit(2); }
  // local labels included: the map texts are local ("0829457c l 00000000 Route102_Text_CalvinDefeated")
  const addr = new Map();
  for (const l of readFileSync(join(symDir, G.pret.sym), 'utf8').split(/\r?\n/)) {
    const m = l.match(/^([0-9a-f]{8}) [lg] [0-9a-f]+ (\w+)$/);
    if (m && !addr.has(m[2])) addr.set(m[2], parseInt(m[1], 16));
  }
  const textOf = (r) => (r.lose && addr.get(r.lose)) || 0;
  const { rows, all } = build(pret, P);
  const src = `pret/${G.pret.name} master ${commit(pret)}, symbols ${commit(symDir)}`;
  const out = writer(opts.check);
  const noText = rows.filter((r) => !textOf(r)).map((r) => r.name);
  if (noText.length) console.error(`no defeat text (the generic one will show): ${noText.join(', ')}`);
  const byId = new Map(rows.map((r) => [r.id, r]));
  const count = (k) => rows.filter((r) => r.kind === k).length;
  const sym = rows.filter((r) => r.kind === KIND.PAIR && !r.oneway).length / 2;
  const oneway = rows.filter((r) => r.oneway).length;
  const lone1 = rows.filter((r) => r.kind === KIND.ALONE && r.n === 1).length;
  const summary = `${rows.length} trainers: ${count(KIND.LEADER)} leaders with a trainer from their gym, ${count(KIND.LEADER_ALONE)} leaders alone with their full party, ${sym} pairs (${rows.filter((r) => r.far && !r.oneway).length / 2} of them through a single-Pokémon loner), ${oneway} single-Pokémon loners with a trainer who already had a partner, ${count(KIND.ALONE)} alone (${lone1} of them with a single Pokémon), ${count(KIND.RIVAL)} ${P.doc.rivalSummary}`;

  let lua = `-- Trainer pairings: trainer id -> { partner (0 = alone), kind, prize, number of Pokémon }\n`;
  lua += `-- kind: 1 = leader with a trainer from their gym, 2 = trainer pair, 3 = alone (sends out two at once),\n`;
  lua += `--       4 = leader alone with their full party (two at once), 5 = ${P.doc.rivalLua}\n`;
  lua += `-- prize: that of the original battle. GENERATED by tools/gen-pairs.mjs; do not edit by hand.\n`;
  lua += `-- Source (reference only): ${src}. Target ROM: ${G.target}.\n`;
  lua += `-- ${summary}.\n`;
  lua += `return {\n`;
  for (const r of rows) {
    lua += `  [${r.id}] = { ${r.partner}, ${r.kind}, ${r.prize}, ${r.n}, 0x${textOf(r).toString(16).padStart(8, '0')} }, -- ${r.name}${r.partner ? ' + ' + byId.get(r.partner).name : ''} (${r.map})\n`;
  }
  lua += `}\n`;
  out.write(`${G.out.dir}/pairs.lua`, lua);

  // the trainer categories of the Custom difficulty mode (tools/trainer-cats.mjs), from pret's classes, names and rematch tables
  const C = G.cats;
  const ids = new Map(all.map((t) => [t.name, t.id]));
  const rematch = new Set([...pretRematch(pret, C.rematch)].filter((n) => ids.has(n)).map((n) => ids.get(n)));
  const strip = new RegExp(C.personStrip);
  const trainers = all.map((t) => ({ ...t, who: pretWho(t.name, strip) }));
  const res = classify({ trainers, rows, rematch, cfg: C, fail: (m) => { console.error(`gen-pairs: ${m}`); process.exit(1); } });
  out.write(`${G.out.dir}/trainer_cats.lua`, catsLua({ G, tool: `tools/gen-pairs.mjs${G.cli} (tools/trainer-cats.mjs)`, trainers, result: res,
    source: `pret/${G.pret.name} master ${commit(pret)} (trainers.h classes and names, ${C.rematch.file} rematch table; reference only)` }));
  console.log(`cats: ${Object.entries(res.counts).map(([k, v]) => `${v} ${k}`).join(', ')}; ${res.people.leader} leaders, ${res.people.elite} Elite Four, ${res.people.champion} Champion`);

  const kindName = { [KIND.LEADER]: 'leader + gym', [KIND.PAIR]: 'pair', [KIND.ALONE]: 'alone (two at once)', [KIND.LEADER_ALONE]: 'leader alone (full party)',
    [KIND.RIVAL]: P.doc.rivalKind };
  const kindOf = (r) => kindName[r.kind] + (r.oneway ? ' (far; that one keeps theirs)' : r.far ? ' (far)' : '');
  let md = `# ${P.doc.title}\n\n`;
  md += `Table GENERATED by \`node tools/gen-pairs.mjs${G.cli} <${G.pret.name}-master> <${G.pret.name}-symbols>\` from ${src} (reference only; no code is copied). `;
  md += `The client uses it as \`${G.out.dir}/pairs.lua\`. Do not edit by hand: change the rule in the generator and generate it again.\n\n`;
  md += P.doc.draft;
  md += `## Rule\n\n`;
  md += `1. **Which trainers.** Every \`trainerbattle\` in a map script: single, no intro, with a continuation script and double. `;
  md += `Excluded are rematches (not one-time)${P.doc.excluded} `;
  md += `Their position is that of the object (or the tile) whose script leads to the battle.\n`;
  md += `2. **Gyms** (maps \`*_Gym*\`). A leader with ${LEADER_FULL_TEAM} Pokémon or more battles alone with their full official party, sending out two at once (6 against 6 with the 3+3). With 3 or fewer, the leader battles alongside the trainer of their gym nearest to them (first those on their same map; Manhattan distance; tie, the lower id). `;
  md += `That trainer also battles alone if the player meets them first (they appear twice, the second time next to their leader); the pair battle does not mark them as defeated, but when the leader is beaten the gym script marks all its trainers (\`${P.doc.gymScript}\`), as in the original. The other trainers of the gym battle alone.\n`;
  md += `3. **Routes and other maps.** Trainers of the same map within ${DISTANCE_MAX} tiles or less (Manhattan) are paired, two by two and by increasing distance (tie: the lower id). `;
  md += `Trainers whose original battle is a double are not paired (they already send out two).\n`;
  md += `4. **Single-Pokémon loners.** They are paired with another trainer on their same map even if far away (official characters, nothing invented): first with the nearest loner, and both end up paired; if no loner is left, with the nearest one even if already paired, only in that direction (that one keeps theirs, and is left defeated on a win). Bosses, leaders and double battles do not take part. It applies on any map, gyms included.\n`;
  md += `In rules 3 and 4 the second trainer of a pair is beaten without their own after-battle script ever running (talking to them later does not run it), so they are not taken as a second when that script changes something the first one's does not: a door, a story flag or variable, an item. Two who both end up paired change the same things.\n`;
  md += `5. **Loners.** The rest battle alone and send out two Pokémon at once (the format of double rematches). A single-Pokémon loner with nobody else on their map sends out that one: 2 against 1.\n`;
  md += P.doc.rival;
  md += `7. **Prize.** Each trainer's in their original battle: 4 × level of their last Pokémon × value of their class (\`gTrainerMoneyTable\`), ×2 if their original battle is a double. `;
  md += `In a pair battle the total prize is the sum of the two trainers and each player receives half (rounded down).\n\n`;
  md += `If the route partner is already defeated when it comes to the battle, the trainer battles alone. Two trainers who see the player at the same time (native double) battle together whatever the table says.\n\n`;
  md += `## Summary\n\n${summary}.\n\n`;
  md += `## Table\n\n| Map | Trainer | id | Pokémon | Kind | With | Prize |\n|---|---|---:|---:|---|---|---:|\n`;
  for (const r of [...rows].sort((a, b) => a.map.localeCompare(b.map) || a.id - b.id)) {
    const p = r.partner ? byId.get(r.partner) : null;
    md += `| ${r.map} | ${r.tname} (\`${r.name}\`) | ${r.id} | ${r.n} | ${kindOf(r)} | ${p ? `${p.tname} (${p.id})` : '—'} | ${r.prize} |\n`;
  }
  // the readable table is maintainer data: written only where that folder exists
  if (hasMaintainerData()) out.write(maintainerPath('docs', G.out.pairsDoc), md);
  console.log(summary);
  process.exit(out.done(`gen-pairs ${G.id}`));
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) main();
