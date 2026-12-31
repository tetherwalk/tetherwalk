// SPDX-License-Identifier: GPL-3.0-or-later

// The Continue bench's shared parts: where the credits chain's per-badge savestates are, which
// story points the bench closes the game at, what "the game is as it was" means (a fingerprint of position, badges, money, party,
// shared story and joint save) and the Continue itself on fresh emulators that hold only the .sav the game wrote.
// No ROM or RAM address in here: everything comes from the record's symbols (harness/lib/addr.mjs) and the Lua client's save view.
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { ROOT } from './emu.mjs';
import { REC } from './addr.mjs';
import { A as SYM, pos, trainer, PLAYER_PARTY_COUNT, partyMon, cb2 } from './game.mjs';
import { rrFlag } from './boot.mjs';
import { CHAIN_RR41, CHAIN_BPEE, CHAIN_BPRE, CHAIN_BPGE, flagId } from './chain.mjs';
import { loadGame } from '../../tools/story-lib.mjs';
import { continueGame } from '../scenarios/reset-without-saving.mjs';
import { joint, free, tap, START_ACTIONS, START_COUNT, START_CURSOR, MENU_ACTION_SAVE } from '../scenarios/joint-save.mjs';
import { KEY } from './emu.mjs';
import { titleCb2 } from './addr.mjs';

const CHAINS = { rr41: CHAIN_RR41, bpee: CHAIN_BPEE, bpre: CHAIN_BPRE, bpge: CHAIN_BPGE };
export const chainOf = () => CHAINS[REC.id] ?? null;

// The story points the bench closes the game at: the first badge, a middle one, the gate to the League and the Champion's room (after
// it the game's own respawn point is the player's house). COOP_CONTINUE_POINTS=a,b,c picks others (any stretch name of the chain).
const DEFAULT_POINTS = {
  rr41: ['brock', 'sabrina', 'victory-road', 'champion'],
  bpre: ['brock', 'sabrina', 'victory-road', 'champion'],
  bpge: ['brock', 'sabrina', 'victory-road', 'champion'],
  bpee: ['roxanne', 'tate-liza', 'victory-road', 'champion'],
};
export const pointsOf = () => (process.env.COOP_CONTINUE_POINTS ? process.env.COOP_CONTINUE_POINTS.split(',').filter(Boolean) : DEFAULT_POINTS[REC.id] ?? []);

// The main checkout's root (a git worktree may live below it)
const MAIN = ROOT.includes(`${join('.claude', 'worktrees')}`) ? ROOT.slice(0, ROOT.indexOf(join('.claude', 'worktrees')) - 1) : ROOT;

// The newest credits-chain run of this game in which the stretch was GREEN (results.jsonl) and both savestates are still there: { A, B } or null
// (a red run leaves a state that is not the stretch's end; COOP_NIGHTLY_DIR points at another .local-nightly folder)
export function nightlyStates(name) {
  const roots = [process.env.COOP_NIGHTLY_DIR, join(ROOT, '.local-nightly'), join(MAIN, '.local-nightly')].filter(Boolean);
  const tail = REC.id === 'rr41' ? /^\d{4}-\d\d-\d\d_\d{4}$/ : new RegExp(`^\\d{4}-\\d\\d-\\d\\d_\\d{4}-${REC.id}$`);
  for (const root of roots) {
    if (!existsSync(root)) continue;
    for (const day of readdirSync(root).filter((x) => tail.test(x)).sort().reverse()) {
      const file = join(root, day, 'results.jsonl');
      if (!existsSync(file)) continue;
      const rows = readFileSync(file, 'utf8').split('\n').filter(Boolean).map((l) => { try { return JSON.parse(l); } catch { return null; } }).filter(Boolean);
      const r = rows.filter((x) => x.id === name && x.status === 'green' && x.state).at(-1);
      if (r && existsSync(r.state.A) && existsSync(r.state.B)) return { A: r.state.A, B: r.state.B };
    }
  }
  return null;
}

// The badge flag a stretch ends with, else the latest one before it in the chain
export function badgeFlagAt(name) {
  const chain = chainOf();
  const g = loadGame(REC.id);
  const i = chain.findIndex((c) => c.id === name);
  for (let k = i; k >= 0; k--) if (chain[k].badge) return flagId(g, chain[k].badge);
  return null;
}

// The shared part of the story (policy 1 and 2 flags set, shared vars) as one line, from the Lua client's save view (solo-play-and-rejoin's)
// What a floor puzzle's switches write is each player's own (lib/coop/puzzle.lua), so it is not counted
export const sharedLua = `local policy = require("lib.flagpolicy"); local s = coop.client.save; local t = {}; local live = policy.live_flag or policy.flag
  for id = 0, policy.FLAGS_COUNT - 1 do if live(id) ~= 0 and s:flag(id) == 1 then t[#t + 1] = string.format("%x", id) end end
  for i = 0, policy.VARS_COUNT - 1 do if (policy.live_var or policy.var)(i) and s:var(i) ~= 0 then t[#t + 1] = string.format("v%x=%d", i, s:var(i)) end end
  return table.concat(t, ",")`;
export const sharedStory = async (e) => (await e.lua(sharedLua)).split(',').filter(Boolean).join(',');
export const diffList = (a, b) => { const x = new Set(a.split(',')), y = new Set(b.split(',')); return [...x].filter((k) => !y.has(k)).concat([...y].filter((k) => !x.has(k)).map((k) => `-${k}`)).join(' ') || 'none'; };

// What a saved game is: where it stands, its badges, money, party, trainer, shared story and joint save number
export async function fingerprint(e, badge) {
  const party = [];
  for (let i = 0, n = await e.r8(PLAYER_PARTY_COUNT); i < n; i++) { const m = await partyMon(e, i); party.push(`${m.species}/${m.level}/${m.exp}`); }
  const p = await pos(e);
  const tr = await trainer(e);
  return {
    pos: p ? `${p.group}:${p.map}(${p.x},${p.y})` : 'no game',
    badge: badge == null ? null : await rrFlag(e, badge),
    money: await e.lua('return tostring(coop.client.save:money())'),
    party: party.join(' '),
    trainer: `${tr.id}/${tr.name}`,
    story: await sharedStory(e),
    joint: await joint(e),
  };
}
export const sameFinger = (a, b) => Object.keys(a).filter((k) => a[k] !== b[k]);
export const fingerStr = (f) => `${f.pos} badge ${f.badge} money ${f.money} party [${f.party}] joint ${f.joint} story ${f.story.split(',').length} entries`;
export const fingerDiff = (a, b) => sameFinger(a, b).map((k) => (k === 'story' ? `story ${diffList(a.story, b.story)}` : `${k} ${a[k]} -> ${b[k]}`)).join('; ') || 'equal';

// FireRed and LeafGreen play the Quest Log recap on CONTINUE and put the player back at its end: wait for it, nothing pressed
export const recapOn = async (e) => (SYM.gQuestLogState ? (await e.r8(SYM.gQuestLogState)) !== 0 : false);
// The recap's own scenes alone (states 2 and 3): 1 is the game recording what is played, on for most of a normal walk
export const replaying = async (e) => (SYM.gQuestLogState ? [2, 3].includes(await e.r8(SYM.gQuestLogState)) : false);

// The recap watched for a while, as people do, and then skipped with B, the game's own key for it. It replays idle time too: one after
// the credits lasted over seven minutes. `on` and `press` say whether game k still plays it and press B there; returns the frames
// used, or -1 when it goes on after `max`.
export async function passRecap(step, on, press, { watch = 3600, every = 300, max = 7200 } = {}) {
  for (let used = 0; used <= max; used += 60) {
    const left = [];
    for (const k of [0, 1]) if (await on(k)) left.push(k);
    if (!left.length) return used;
    if (used >= watch && (used - watch) % every === 0) for (const k of left) await press(k);
    await step(60);
  }
  return -1;
}

// A fresh emulator that holds only a .sav: its title, CONTINUE, the recap over, the world settled. Returns the frames it took or -1.
export async function continueAndSettle(d, e) {
  const at = await continueGame(d, e);
  if (at < 0) return -1;
  const r = await d.until(async () => !(await recapOn(e)), { max: 3600 });
  await d.step(300);
  return r < 0 ? -1 : at;
}
export { titleCb2, cb2 };

// The game's own save with no partner and no mod stub (a player who chose "Play alone"): START, the SAVE entry, A through the questions
// (save, overwrite) until the field is free again. Returns the frames used or -1.
export async function saveAlone(d, e, { max = 1500 } = {}) {
  if ((await d.until(() => free(e), { max: 600 })) < 0) return -1;
  await tap(d, e, KEY.START, 4, 30);
  if (START_CURSOR) {
    const n = await e.r8(START_COUNT);
    const want = [...(await e.rr(START_ACTIONS, 9))].slice(0, n).indexOf(MENU_ACTION_SAVE);
    if (want < 0) return -1;
    for (let i = 0; i < 9 && (await e.r8(START_CURSOR)) !== want; i++) await tap(d, e, KEY.DOWN, 4, 10);
  }
  for (let f = 0, taps = 0; f <= max; f += 60, taps++) {
    await tap(d, e, KEY.A, 4, 56);
    if (taps >= 3 && (await free(e))) return f;
  }
  return -1;
}
