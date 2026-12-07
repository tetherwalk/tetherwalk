// SPDX-License-Identifier: GPL-3.0-or-later

// The credits chain's pure parts: the checkpoint table, the stuck detector, the summary.
// No emulator in here, so the check runs them in a fraction of a second (harness/test-chain.mjs).
import { appendFileSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

// One entry per stretch, in story order. `row` is the story-sweep row the stretch plays: its script label, or `<addr>@<group.map>` for a row with none (the sweep's own names, tools/story-scan.mjs). `badge` is the flag the stretch must leave set (FLAG_BADGE01_GET is
// 0x820 on FireRed and on Radical Red: harness/lib/addr.mjs obeyBadges). `end` marks the stretch whose success is the credits.
// A checkpoint is a story gate the bench plays the same way every time, never an optional wild battle: the bench's lead is disobeyed in
// a wild legendary's battle (CFRU), so such a row ends on luck (`--rows` flags one).
// To add a checkpoint: insert a row here (its row from `node harness/credits-chain.mjs --rows`), nothing else.
export const CHAIN_RR41 = [
  { id: 'brock', title: 'Pewter gym: Brock', row: '0x09050f55@6.2', badge: 0x820 },
  { id: 'misty', title: 'Cerulean gym: Misty', row: '0x09046aa9@7.5', badge: 0x821 },
  { id: 'surge', title: 'Vermilion gym: Lt. Surge', row: '0x0905a39b@9.6', badge: 0x822 },
  { id: 'erika', title: 'Celadon gym: Erika', row: '0x09045ef1@10.16', badge: 0x823 },
  { id: 'koga', title: 'Fuchsia gym: Koga', row: '0x0904a597@11.3', badge: 0x824 },
  { id: 'sabrina', title: 'Saffron gym: Sabrina', row: '0x09054f62@14.3', badge: 0x825 },
  { id: 'blaine', title: 'Cinnabar gym: Blaine', row: '0x09047d00@12.0', badge: 0x826 },
  { id: 'giovanni', title: 'Viridian gym: Giovanni', row: '0x0905b19b@5.1', badge: 0x827 },
  // the gate into Victory Road: Route 23's last guard checks the Earth Badge (checkflag 0x827) and lets the pair through. Not the
  // Suicune on Victory Road 2F (0x0905ab5f@1.40), the stretch's former row: an optional wild legendary the bench's lead is
  // disobeyed in, so its outcome was a coin flip in every state
  { id: 'victory-road', title: 'Route 23: the Earth Badge gate to Victory Road', row: '0x09053a4a@3.42' },
  { id: 'lorelei', title: 'Elite Four: Lorelei', row: 'PokemonLeague_LoreleisRoom_EventScript_Lorelei' },
  { id: 'bruno', title: 'Elite Four: Bruno', row: 'PokemonLeague_BrunosRoom_EventScript_Bruno' },
  { id: 'agatha', title: 'Elite Four: Agatha', row: 'PokemonLeague_AgathasRoom_EventScript_Agatha' },
  { id: 'lance', title: 'Elite Four: Lance', row: 'PokemonLeague_LancesRoom_EventScript_Lance' },
  { id: 'champion', title: 'Champion', row: 'PokemonLeague_ChampionsRoom_EventScript_EnterRoom' },
  { id: 'hof', title: 'Hall of Fame and credits', row: 'PokemonLeague_HallOfFame_EventScript_EnterRoom', end: true },
];

// The other three games. Same shape; `badge` is the flag's name (FLAG_BADGEnn_GET), resolved
// per game from lua/data/<dir>/flags.lua by `flagId` (Emerald's badges are 0x867+, FireRed's and LeafGreen's 0x820+: no literal id here).
// FireRed and LeafGreen share every row label (pret's script names; Radical Red's gym leaders have none, hence its addresses above).
const badge = (n) => `FLAG_BADGE0${n}_GET`;
const kanto = [
  { id: 'brock', title: 'Pewter gym: Brock', row: 'PewterCity_Gym_EventScript_Brock', badge: badge(1) },
  { id: 'misty', title: 'Cerulean gym: Misty', row: 'CeruleanCity_Gym_EventScript_Misty', badge: badge(2) },
  { id: 'surge', title: 'Vermilion gym: Lt. Surge', row: 'VermilionCity_Gym_EventScript_LtSurge', badge: badge(3) },
  { id: 'erika', title: 'Celadon gym: Erika', row: 'CeladonCity_Gym_EventScript_Erika', badge: badge(4) },
  { id: 'koga', title: 'Fuchsia gym: Koga', row: 'FuchsiaCity_Gym_EventScript_Koga', badge: badge(5) },
  { id: 'sabrina', title: 'Saffron gym: Sabrina', row: 'SaffronCity_Gym_EventScript_Sabrina', badge: badge(6) },
  { id: 'blaine', title: 'Cinnabar gym: Blaine', row: 'CinnabarIsland_Gym_EventScript_Blaine', badge: badge(7) },
  { id: 'giovanni', title: 'Viridian gym: Giovanni', row: 'ViridianCity_Gym_EventScript_Giovanni', badge: badge(8) },
  // the same gate Radical Red's chain plays: Route 23's last guard checks the Earth Badge
  { id: 'victory-road', title: 'Route 23: the Earth Badge gate to Victory Road', row: 'Route23_EventScript_EarthBadgeGuard' },
  { id: 'lorelei', title: 'Elite Four: Lorelei', row: 'PokemonLeague_LoreleisRoom_EventScript_Lorelei' },
  { id: 'bruno', title: 'Elite Four: Bruno', row: 'PokemonLeague_BrunosRoom_EventScript_Bruno' },
  { id: 'agatha', title: 'Elite Four: Agatha', row: 'PokemonLeague_AgathasRoom_EventScript_Agatha' },
  { id: 'lance', title: 'Elite Four: Lance', row: 'PokemonLeague_LancesRoom_EventScript_Lance' },
  { id: 'champion', title: 'Champion', row: 'PokemonLeague_ChampionsRoom_EventScript_EnterRoom' },
  { id: 'hof', title: 'Hall of Fame and credits', row: 'PokemonLeague_HallOfFame_EventScript_EnterRoom', end: true },
];
export const CHAIN_BPRE = kanto;
export const CHAIN_BPGE = kanto;
export const CHAIN_BPEE = [
  { id: 'roxanne', title: 'Rustboro gym: Roxanne', row: 'RustboroCity_Gym_EventScript_Roxanne', badge: badge(1) },
  { id: 'brawly', title: 'Dewford gym: Brawly', row: 'DewfordTown_Gym_EventScript_Brawly', badge: badge(2) },
  { id: 'wattson', title: 'Mauville gym: Wattson', row: 'MauvilleCity_Gym_EventScript_Wattson', badge: badge(3) },
  { id: 'flannery', title: 'Lavaridge gym: Flannery', row: 'LavaridgeTown_Gym_1F_EventScript_Flannery', badge: badge(4) },
  { id: 'norman', title: 'Petalburg gym: Norman', row: 'PetalburgCity_Gym_EventScript_Norman', badge: badge(5) },
  { id: 'winona', title: 'Fortree gym: Winona', row: 'FortreeCity_Gym_EventScript_Winona', badge: badge(6) },
  { id: 'tate-liza', title: 'Mossdeep gym: Tate and Liza', row: 'MossdeepCity_Gym_EventScript_TateAndLiza', badge: badge(7) },
  { id: 'juan', title: 'Sootopolis gym: Juan', row: 'SootopolisCity_Gym_1F_EventScript_Juan', badge: badge(8) },
  // the Pokemon League's door guard checks the eight badges (the gate Radical Red's VR1 stretch has on Route 23)
  { id: 'victory-road', title: 'Ever Grande: the League door guard (eight badges)', row: 'EverGrandeCity_PokemonLeague_1F_EventScript_DoorGuard' },
  { id: 'sidney', title: 'Elite Four: Sidney', row: 'EverGrandeCity_SidneysRoom_EventScript_Sidney' },
  { id: 'phoebe', title: 'Elite Four: Phoebe', row: 'EverGrandeCity_PhoebesRoom_EventScript_Phoebe' },
  { id: 'glacia', title: 'Elite Four: Glacia', row: 'EverGrandeCity_GlaciasRoom_EventScript_Glacia' },
  { id: 'drake', title: 'Elite Four: Drake', row: 'EverGrandeCity_DrakesRoom_EventScript_Drake' },
  { id: 'champion', title: 'Champion: Wallace', row: 'EverGrandeCity_ChampionsRoom_EventScript_EnterRoom' },
  { id: 'hof', title: 'Hall of Fame and credits', row: 'EverGrandeCity_HallOfFame_EventScript_EnterHallOfFame', end: true },
];

// A flag's id from the game's own generated flags.lua (lua/data/<dir>/flags.lua, or lua/data/flags.lua when the game has no folder).
// A stretch's `badge` is a number (Radical Red's table) or a name.
export function flagId(game, name) {
  if (typeof name === 'number') return name;
  const root = join(dirname(fileURLToPath(import.meta.url)), '..', '..', 'lua', 'data');
  const own = game.rec.dir ? join(root, game.rec.dir, 'flags.lua') : null;
  const file = own && existsSync(own) ? own : join(root, 'flags.lua');
  const m = readFileSync(file, 'utf8').match(new RegExp(`\\b${name}\\s*=\\s*(0x[0-9A-Fa-f]+)`));
  if (!m) throw new Error(`${name} is not in ${file}`);
  return Number(m[1]);
}

// The stuck detector (the design's softlock rule): feed it one sample per tick of game time; it says "stuck" when nothing in the
// sample changed for `limit` frames. A sample is any string (callback2, map, position, a hash of the flags and vars, whether the
// player has control); the detector does not know what is in it. `progress` is false for a sample the caller knows is a long scene
// that legitimately sits still (a cry, a fade), which resets the clock.
export class StuckDetector {
  constructor(limit) { this.limit = limit; this.last = null; this.since = 0; this.frame = 0; }
  tick(sample, frames, progress = false) {
    this.frame += frames;
    if (sample !== this.last || progress) { this.last = sample; this.since = this.frame; return null; }
    return this.frame - this.since >= this.limit ? { frames: this.frame - this.since, sample } : null;
  }
}

// The summary: one Markdown file, a verdict line first. results: [{ id, title, status: 'green'|'red'|'skipped', secs, where, code }]
export function verdict(results, { startedAt, endedAt } = {}) {
  const red = results.find((r) => r.status === 'red');
  const green = results.filter((r) => r.status === 'green').length;
  const last = results[results.length - 1];
  const mins = startedAt && endedAt ? ` in ${((endedAt - startedAt) / 60000).toFixed(1)} min` : '';
  if (red) return `RED: ${green}/${results.length} stretches green${mins}; first red: ${red.id} (${red.where || red.code || 'no detail'})`;
  if (last?.end && last.status === 'green') return `GREEN: the pair reached the credits, ${green}/${results.length} stretches${mins}`;
  return `INCOMPLETE: ${green}/${results.length} stretches green, the chain did not reach the credits${mins}`;
}

export function summaryMarkdown(results, meta = {}) {
  const fmt = (s) => (s >= 60 ? `${Math.floor(s / 60)}m${String(Math.round(s % 60)).padStart(2, '0')}s` : `${Math.round(s)}s`);
  const mark = { green: 'GREEN', red: 'RED', skipped: 'SKIPPED' };
  const lines = [`# Credits chain ${meta.game ?? ''} ${meta.date ?? ''}`.trim(), '', `**${verdict(results, meta)}**`, '',
    '| # | Stretch | Result | Time | Where it stopped |', '|---|---|---|---|---|'];
  results.forEach((r, i) => lines.push(`| ${i + 1} | ${r.title} | ${mark[r.status] ?? r.status} | ${fmt(r.secs ?? 0)} | ${(r.status === 'green' ? '' : `${r.code ?? ''} ${r.where ?? ''}`).trim().replaceAll('|', '/')} |`));
  if (meta.notes?.length) lines.push('', ...meta.notes.map((n) => `- ${n}`));
  lines.push('');
  return lines.join('\n');
}

// One result per line (JSON) in <dir>/results.jsonl, so each stretch is its own process and the summary joins them afterwards
export const resultsFile = (dir) => join(dir, 'results.jsonl');
export function appendResult(dir, r) { mkdirSync(dir, { recursive: true }); appendFileSync(resultsFile(dir), `${JSON.stringify(r)}\n`); }
export function readResults(dir) {
  const f = resultsFile(dir);
  return existsSync(f) ? readFileSync(f, 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l)) : [];
}
export function writeSummary(dir, results, meta) {
  mkdirSync(dir, { recursive: true });
  const md = summaryMarkdown(results, meta);
  writeFileSync(join(dir, 'summary.md'), md);
  return md;
}

// The stretch to start the next one from: the state of the last green stretch before `index`, or null (a new game)
// The end stretch already played by the one before it: Emerald's champion row plays on through the Hall of Fame and the
// credits (the story lock-step follows the scene to GameClear), so FLAG_SYS_GAME_CLEAR is set when the end stretch starts. `clear` is
// the flag in both games at a stretch's end (its savestates). The end stretch counts as reached when the stretch before it is green
// with the flag set in both games and the one before that read it unset in at least one: the flag went up during real play in this
// chain, never in a stale state. Returns that stretch's id, else null (the end row is played as usual).
export function clearedBy(results, index) {
  const set = (r) => Array.isArray(r?.clear) && r.clear.length === 2 && r.clear.every((f) => f === 1);
  const prev = results[index - 1], before = results[index - 2];
  if (prev?.status !== 'green' || !prev.state || !set(prev) || !Array.isArray(before?.clear) || set(before)) return null;
  return prev.id;
}
export function startStateFor(results, index) {
  for (let i = index - 1; i >= 0; i--) if (results[i]?.status === 'green' && results[i].state) return results[i].state;
  return null;
}
