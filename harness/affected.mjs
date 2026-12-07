#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Which bench scenarios does a change affect? The per-phase regression gate.
//
//   node harness/affected.mjs [base]     scenarios for `git diff base...HEAD` plus the working tree (base default: main), one line
//   node harness/affected.mjs --files a b c    the same for a given list of changed files
//   options: --why (reasons per file), --json, --write-map (regenerate harness/affected-map.json), --check (map is current, exit 1 if not)
//
// The map (harness/affected-map.json, generated, committed) says, per scenario, which harness files it imports (transitively) and which
// Lua modules (lua/lib/*.lua) its code or the helpers it imports mention. A coverage run showed that
// nearly every module's code runs in nearly every scenario (the client ticks all of them), so "which modules does a scenario run" cannot
// select anything; the mentions say which scenarios EXERCISE a module on purpose. Therefore a change to a Lua module runs the mentions of
// that module plus CANARY (smoke and a few fast, broad scenarios that show a broken tick path). Two hand lists decide the rest:
//   EVERYTHING  files that every scenario runs through (the stub, the Lua core, the emulator host, the harness core): any change runs all
//   IGNORED     files no scenario runs (docs, tools, portal, server tests, Lua unit tests, the story-sweep driver)
// Any file under lua/, harness/, patches/ or server/ that is in neither list and not in the map is treated as EVERYTHING: a new,
// unknown file never hides a regression. The scenario list of a change is a floor for the phase's gate; the whole bench still runs once
// before a merge request.
import { readFileSync, writeFileSync, readdirSync, existsSync } from 'node:fs';
import { join, dirname, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { execFileSync } from 'node:child_process';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const MAP_FILE = join(ROOT, 'harness', 'affected-map.json');
const posix = (p) => p.split('\\').join('/');

// ---- the hand lists
export const EVERYTHING = [
  /^patches\//,                                   // the stub: coop.c, headers, linker script, build
  /^lua\/coop_main\.lua$/, /^lua\/lib\/(coop|coop\/[a-z_]+|loader|mailbox|framing|json|names|romselect|pair|save|flagsync|flagpolicy)\.lua$/, // the core
  /^lua\/data\//,                                 // per-ROM addresses and tables
  /^harness\/host\//, /^harness\/build\.sh$/,     // the emulator host
  /^harness\/run\.mjs$/, /^harness\/lib\/(emu|duo|boot|game|check|netsim|addr|benchlock|platform)\.mjs$/, // the harness core
  /^server\/(server|room|protocol)[^/]*\.mjs$/,   // the relay every pair talks through
  /^check\.sh$/,
];
// Run for every change to a Lua module, on top of the scenarios that mention it: the idle tick path of every module runs everywhere
export const CANARY = ['smoke', 'partner-avatar-follows', 'story-flags-shared', 'patch-memory-only', 'save-block-pointers', 'pair-battle-items'];
export const IGNORED = [
  /^docs\//, /^private\//, /^README\.md$/, /^CLAUDE\.md$/, /^\.gitignore$/,
  /^tools\//,                                     // generators and their tests (node --test tools/*.test.mjs)
  /^portal\//,                                    // the portal has its own check (node portal/check.mjs)
  /^server\/.*\.test\.mjs$/,                      // the relay's own tests
  /^lua\/test\//,                                 // Lua unit tests (lua lua/test/run.lua)
  /^harness\/(story-sweep|perf|prof_run|profile|affected)\.mjs$/, /^harness\/affected-map\.json$/, /^harness\/lib\/(story-case|prof\.lua)/, // sweeps and profilers
];
// Extra words that show a scenario exercises a Lua module besides `require("lib.X")` (the module's own name always counts)
const ALIASES = {
  checkpoint: ['checkpoints', 'cp_pair', 'cp_expect'], follow: ['together'], screen: ['adv'],
  solo: ['rejoin'], invite: ['invite_answer'], randomizer: ['random'], gamerules: ['rules'],
  challenge: ['duel'], tweaks: ['tweak'], cheats: ['cheat'], gifts: ['gift'], art: ['sprite', 'palette'], partner: ['partner_present'],
};

const walk = (dir, ext) => readdirSync(join(ROOT, dir), { withFileTypes: true })
  .flatMap((d) => d.isDirectory() ? walk(posix(join(dir, d.name)), ext) : d.name.endsWith(ext) ? [posix(join(dir, d.name))] : []);
const luaMods = () => readdirSync(join(ROOT, 'lua', 'lib')).filter((f) => f.endsWith('.lua')).map((f) => f.slice(0, -4));

// harness files a harness file imports (relative `from '...'` specifiers)
function imports(file) {
  const src = readFileSync(join(ROOT, file), 'utf8');
  const out = [];
  for (const m of src.matchAll(/(?:from|import\()\s*['"](\.[^'"]+)['"]/g)) {
    const p = posix(relative(ROOT, resolve(ROOT, dirname(file), m[1])));
    if (existsSync(join(ROOT, p))) out.push(p);
  }
  return out;
}
function closure(file) {
  const seen = new Set(), todo = [file];
  while (todo.length) { const f = todo.pop(); if (seen.has(f)) continue; seen.add(f); todo.push(...imports(f)); }
  return [...seen].sort();
}
const stripComments = (s) => s.replace(/\/\*[\s\S]*?\*\//g, '').replace(/^\s*\/\/.*$/gm, '');

export function buildMap() {
  const mods = luaMods();
  const scen = {};
  for (const f of walk('harness/scenarios', '.mjs')) {
    const name = f.split('/').pop().slice(0, -4);
    if (name === 'install') continue;
    const files = closure(f).filter((x) => !EVERYTHING.some((r) => r.test(x)));
    const text = stripComments(files.map((x) => readFileSync(join(ROOT, x), 'utf8')).join('\n'));
    const words = (m) => [m, ...(ALIASES[m] ?? [])].map((w) => `\\b${w}\\b`).join('|');
    const used = mods.filter((m) => new RegExp(words(m)).test(text));
    scen[name] = { files, lua: used };
  }
  const order = Object.keys(scen).sort((a, b) => (a === 'smoke' ? -1 : b === 'smoke' ? 1 : a.localeCompare(b)));
  return { note: 'generated by node harness/affected.mjs --write-map; do not edit', modules: mods, scenarios: Object.fromEntries(order.map((k) => [k, scen[k]])) };
}

// ---- which scenarios for these files
export function affected(files, map) {
  const names = Object.keys(map.scenarios);
  const why = new Map();   // file -> reason
  const hit = new Set();
  let all = false;
  for (const f of files.map(posix)) {
    if (EVERYTHING.some((r) => r.test(f))) { all = true; why.set(f, 'everything: the stub, the core or the harness every scenario runs through'); continue; }
    if (IGNORED.some((r) => r.test(f))) { why.set(f, 'no scenario runs it'); continue; }
    let m;
    if ((m = f.match(/^lua\/lib\/(\w+)\.lua$/))) {
      if (!map.modules.includes(m[1])) { all = true; why.set(f, 'everything: a Lua module the map does not know (regenerate the map)'); continue; }
      const s = names.filter((n) => map.scenarios[n].lua.includes(m[1]) || CANARY.includes(n));
      s.forEach((n) => hit.add(n));
      why.set(f, `${s.length} scenarios: the canaries and those that mention the module ${m[1]}`);
      continue;
    }
    if (/^harness\/scenarios\/|^harness\/lib\//.test(f)) {
      const s = names.filter((n) => map.scenarios[n].files.includes(f));
      if (!s.length && !/^harness\/scenarios\//.test(f)) { all = true; why.set(f, 'everything: harness file the map does not know (regenerate the map)'); continue; }
      s.forEach((n) => hit.add(n));
      why.set(f, `${s.length} scenarios import it`);
      continue;
    }
    if (/^(lua|harness|patches|server)\//.test(f)) { all = true; why.set(f, 'everything: unknown file in a bench area (fail safe)'); continue; }
    why.set(f, 'no scenario runs it');
  }
  const list = all ? names : names.filter((n) => hit.has(n));
  return { list, all, why };
}

function changedFiles(base) {
  const git = (...a) => execFileSync('git', a, { cwd: ROOT, encoding: 'utf8' }).split('\n').filter(Boolean);
  const set = new Set([...git('diff', '--name-only', `${base}...HEAD`), ...git('diff', '--name-only', 'HEAD'), ...git('ls-files', '--others', '--exclude-standard')]);
  return [...set];
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const argv = process.argv.slice(2);
  const flag = (n) => argv.includes(n);
  if (flag('--write-map')) { writeFileSync(MAP_FILE, `${JSON.stringify(buildMap(), null, 1)}\n`); console.error(`wrote ${relative(ROOT, MAP_FILE)}`); process.exit(0); }
  if (flag('--check')) {
    const cur = existsSync(MAP_FILE) ? readFileSync(MAP_FILE, 'utf8') : '';
    if (cur !== `${JSON.stringify(buildMap(), null, 1)}\n`) { console.error('FAIL: harness/affected-map.json is out of date (node harness/affected.mjs --write-map)'); process.exit(1); }
    process.exit(0);
  }
  const map = JSON.parse(readFileSync(MAP_FILE, 'utf8'));
  const fi = argv.indexOf('--files');
  const files = fi >= 0 ? argv.slice(fi + 1).filter((a) => !a.startsWith('--')) : changedFiles(argv.find((a) => !a.startsWith('--')) ?? 'main');
  const r = affected(files, map);
  if (flag('--why')) for (const [f, w] of r.why) console.error(`  ${f}: ${w}`);
  if (flag('--json')) console.log(JSON.stringify({ all: r.all, scenarios: r.list }));
  else console.log(r.list.join(' '));
}
