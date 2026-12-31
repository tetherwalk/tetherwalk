// SPDX-License-Identifier: GPL-3.0-or-later

// Drivers of the side-content walk (harness/walk-side.mjs): a pair resumed from a whole run's states, both players put beside
// a thing (invented setup), then keys only; and what each game holds, read before and after.
import { KEY } from './emu.mjs';
import { Duo } from './duo.mjs';
import { A, pos, posStr, bagAll, bagAt, bagSlots, partyMon, flag, clearFlag, giveItem, PLAYER_PARTY, PLAYER_PARTY_COUNT } from './game.mjs';
import { sym, REC } from './addr.mjs';
import { teleport } from './story-case.mjs';
import { talkSpots } from './nav.mjs';
import { luaErrors } from './invariants.mjs';
import { sharedStory } from './continue-bench.mjs';

export const TICK = 12;
export const BOX_MON = REC.id === 'rr41' ? 58 : 80; // Radical Red's engine packs the boxes (CFRU's CompressedPokemon)
const BALLS_POCKET = 2, MENU_TICKS = 100;
const ACTION = sym('HandleInputChooseAction#1') | 1;

export async function held(e) {
  const party = [];
  for (let i = 0, n = await e.r8(PLAYER_PARTY_COUNT); i < n; i++) party.push((await partyMon(e, i)).species);
  const storage = await e.r32(sym('gPokemonStoragePtr')), boxes = await e.rr(storage + 4, 14 * 30 * BOX_MON);
  let boxed = 0;
  for (let at = 0; at < boxes.length; at += BOX_MON) if (boxes.readUInt32LE(at) || boxes.readUInt32LE(at + 4)) boxed++;
  return {
    party, boxed, bag: (await bagAll(e)).map((x) => x.join(':')),
    money: Number(await e.lua('return tostring(coop.client.save:money())')),
    story: (await sharedStory(e)).split(',').filter(Boolean), pos: posStr(await pos(e)),
  };
}
export const free = async (e) => (await e.r32(A.gMain + 4)) === (A.CB2_Overworld | 1) &&
  (await e.r8(A.sLockFieldControls)) === 0 && (await e.r8(A.sGlobalScriptContextStatus)) === 2;
// is the map object `lid` on this game's screen
export async function shown(e, lid) {
  const b = await e.rr(A.gObjectEvents, 16 * 0x24);
  for (let i = 0; i < 16; i++) if (b[i * 0x24] & 1 && b[i * 0x24 + 8] === lid) return true;
  return false;
}
export const CURSOR = sym('gActionSelectionCursor');
export async function actionBattler(e) {
  for (let b = 0; b < 4; b++) if (((await e.r32(sym('gBattlerControllerFuncs') + 4 * b)) | 1) === ACTION) return b;
  return -1;
}
// invented setup: the lead alone, with no strength, so that the next battle is lost
export async function weaken(e) {
  const n = await e.r8(PLAYER_PARTY_COUNT);
  for (let i = 0; i < n; i++) {
    await e.w16(PLAYER_PARTY + 100 * i + 86, i ? 0 : 1);
    for (const at of [90, 94, 96]) await e.w16(PLAYER_PARTY + 100 * i + at, 1);
  }
}

// A pair from `from`-A/B.ss0, both warped beside the thing on map `m` (spots: one per player), then connected.
export async function open({ from, world, m, target, cleared = [], give = [], spots, setup = null }) {
  const d = await Duo.start({ apart: true, stateA: `${from}-A.ss0`, stateB: `${from}-B.ss0` });
  const [group, map] = m.key.split('.').map(Number);
  const places = spots ?? talkSpots(world, m, target.x, target.y);
  if (!places.length) throw new Error(`no tile to talk from on ${m.name}`);
  const at = [places[0], places[1] ?? places[0]];
  for (const [k, e] of d.all.entries()) {
    for (const f of cleared) await clearFlag(e, f);
    if (give.length) { // the balls' pocket holds only what is given, so the first ball is known
      const balls = await bagAt(e, 'balls');
      for (let i = 0; i < bagSlots('balls'); i++) await e.w16(balls + 4 * i, 0);
    }
    for (const [item, count] of give) await giveItem(e, item, count);
    await setup?.(e, k, d);
    await teleport(d, e, group, map, at[k].x, at[k].y);
  }
  await d.connect();
  await d.step(300);
  return { d, at };
}

// The key of one tick for a player whose screen is not the free field: a text, a yes/no, a battle played to `p.outcome`
export async function busyKey(e, p, s, t, answer) {
  const screen = await e.r32(A.gMain + 4);
  if (s.bag !== undefined && screen !== s.battleScreen) { // the battle's bag: the balls' pocket, the first ball, USE
    const n = s.bag++;
    if (n < 8 || n % 3) return 0;
    const pocket = await e.r16(sym('gBagMenuState') + 6);
    if (pocket !== BALLS_POCKET) return pocket < BALLS_POCKET ? KEY.RIGHT : KEY.LEFT;
    s.threw = true;
    return KEY.A;
  }
  const b = await actionBattler(e);
  if (b >= 0) {
    s.battled = true; s.bag = undefined; s.battleScreen = screen;
    if (p.outcome !== 'run' && p.outcome !== 'catch') return t % 2 ? KEY.A : 0;
    if (!(t % 2)) return 0;
    const cur = await e.r8(sym('gActionSelectionCursor') + b);
    if (p.outcome === 'run') return !(cur & 1) ? KEY.RIGHT : !(cur & 2) ? KEY.DOWN : KEY.A;
    if (cur !== 1) return cur > 1 ? KEY.UP : KEY.RIGHT;
    s.bag = 0;
    return KEY.A;
  }
  // the lead fell: the cursor goes down to one that stands. Pressing A alone asks for the fallen one for ever
  if (s.battled && screen === ((sym('CB2_UpdatePartyMenu') | 1) >>> 0)) {
    const at = await e.r8(sym('gPartyMenu') + 9);
    if (at < 6 && !(await e.r16(PLAYER_PARTY + 100 * at + 86))) return t % 4 === 1 ? KEY.DOWN : 0;
  }
  return t % 2 ? (s.threw || answer === 'no' ? KEY.B : KEY.A) : 0;
}

// Plays both screens until both are free and nothing is left to start.
// plan[k]: { start: null (never of its own) | tick | 'after' (the other is through), dir, outcome: 'catch' | 'run' | 'beat' |
// 'lose' (also for a battle the partner's scene brings), menu: the start menu is open for MENU_TICKS while the other goes }
// shownFor(e): is the thing still there to be started by this player
export async function play(d, plan, { max = 2500, answer = null, shownFor = null } = {}) {
  const st = [{}, {}];
  let quiet = 0;
  for (let t = 0; t < max; t++) {
    const isFree = [await free(d.A), await free(d.B)];
    for (const [k, e] of d.all.entries()) {
      const p = plan[k], s = st[k], other = st[1 - k];
      const through = other.done || plan[1 - k].start === null;
      if (p.menu && !s.menuDone) {
        if (!s.menu) { if (isFree[k] && t >= 1) { await e.press(KEY.START, 4, 4); s.menu = t; } continue; }
        if (t - s.menu < MENU_TICKS && !through) { await e.keys(0); continue; }
        if (!isFree[k]) { await e.keys(t % 2 ? KEY.B : 0); if (t - s.menu > MENU_TICKS + 12) s.menuDone = true; continue; }
        s.menuDone = true;
      }
      // turn, let go, then A: a press during the turn is not read
      if (s.started !== undefined && !s.busy && t - s.started < 4 && isFree[k]) { await e.keys(t - s.started === 2 ? KEY.A : 0); continue; }
      let key = 0;
      if (!isFree[k]) {
        if (s.started !== undefined) s.busy = true; else s.pulled = true;
        s.free = 0;
        key = await busyKey(e, p, s, t, answer);
      } else {
        s.free = (s.free ?? 0) + 1;
        if (p.start !== null && !s.done) {
          if (s.started === undefined) {
            // a press that did nothing is tried again only once the partner is free
            const due = p.start === 'after' || s.tries ? through && (other.free ?? 0) > 10 && s.free > 10 : t >= p.start;
            if (due && shownFor && !(await shownFor(e))) { s.done = true; s.gone = true; }
            else if (due) { s.started = t; key = KEY[p.dir]; }
          } else if (s.busy && s.free > 8) s.done = true;
          else if (!s.busy && s.free > 8) { s.tries = (s.tries ?? 0) + 1; if (s.tries < 3) s.started = undefined; else { s.done = true; s.nothing = true; } }
        }
      }
      await e.keys(key);
    }
    await d.step(TICK);
    const all = plan.every((p, k) => (p.start === null || st[k].done) && (!p.menu || st[k].menuDone));
    quiet = all && isFree[0] && isFree[1] ? quiet + 1 : 0;
    if (quiet > 25) return { ok: true, ticks: t, st };
  }
  return { ok: false, why: 'not both free in time', ticks: max, st };
}
export const errors = (d) => d.all.flatMap((e) => luaErrors(e).map((l) => `${e.name}: ${l.slice(0, 160)}`));
export { flag, KEY };
