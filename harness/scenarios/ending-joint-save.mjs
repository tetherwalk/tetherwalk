// SPDX-License-Identifier: GPL-3.0-or-later

// ending-joint-save: the end of the story with the joint save on (story-end-hall-of-fame runs with it off), for two and for three players.
// The Hall of Fame's `special GameClear` saves each game by itself, rolls the credits and resets. A joint save first; then the scene in every
// game, the credits, the title and CONTINUE, with a fault in the last player's seat. Afterwards everybody has finished the game, each goes
// back to its save at most twice, they are together and free on one joint save, and the next save is joint.
// COOP_END=<fault>: none; scene (the network lost while the scene runs, back 900 frames later); screen (lost in the Hall of Fame, back 900
// frames later); long (lost there, back once the others are at home); credits (the player resets with the keys in the credits); fame (the
// same on the Hall of Fame's first frames); host (as `fame`, the host); edge (the network dies with the partner's "go on" on its way: the
// others are in the Hall of Fame and this player still waits at its door; back 1500 frames later); door (the others
// wait at the door and this player, still in the scene, loses the network for as long); left (there, this player resets instead: nobody
// goes in alone, all are back at the save with the scene still to play). COOP_END_TRIO=1: three players.
import { Duo } from '../lib/duo.mjs';
import { KEY, LOCAL } from '../lib/emu.mjs';
import { join } from 'node:path';
import { pos, posStr, giveOwn, flag, setVar, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { REC, PLACE, sym, flagId } from '../lib/addr.mjs';
import { Bot, look, TICK } from '../lib/bot.mjs';
import { luaErrors } from '../lib/invariants.mjs';
import { teleport, applyPre, FAR, STRONG } from '../lib/story-case.mjs';
import { loadGame } from '../../tools/story-lib.mjs';
import { scan } from '../../tools/story-scan.mjs';
import { planRow } from '../../tools/story-pre.mjs';
import { lua, joint, free, saveFromMenu } from './joint-save.mjs';
import { gate, trioRoom, playOn } from './trio-save-cut-reset.mjs';

export const title = 'the end of the story with the joint save on: everybody finishes it, together again on one save';
export const unlocked = true;

const FIRERED = /^BP[RG]/.test(REC.gameCode) || REC.id.startsWith('rr');
const LABEL = FIRERED ? 'PokemonLeague_HallOfFame_EventScript_EnterRoom' : 'EverGrandeCity_HallOfFame_EventScript_EnterHallOfFame';
const GAME_CLEAR = flagId('FLAG_SYS_GAME_CLEAR');
const COMBO = KEY.A | KEY.B | KEY.START | KEY.SELECT;
// where the joint save before the ending is made: a tile this game has (Pewter City, a free tile)
const HOME = FIRERED ? { group: 3, map: 2, x: 6, y: 16 } : FAR[1];
const known = (...names) => new Set(names.flatMap((n) => { try { return [sym(n) | 1]; } catch { return []; } }));
const HOF = known('CB2_DoHallOfFameScreen', 'CB2_HallOfFame');
const CREDITS = known('CB2_StartCreditsSequence', 'CB2_Credits');
const BACK = 900, END_MAX = FIRERED ? 27000 : 24000;

export default async function (t, states) {
  if (PLACE.ending) { t.note('this game ends in another scene'); return; }
  const trio = !!process.env.COOP_END_TRIO, fault = process.env.COOP_END ?? 'none';
  const g = loadGame(REC.id), row = scan(g).rows.find((r) => r.label === LABEL);
  const [grp, mp] = row.mapKey.split('.').map(Number), plan = planRow(g, row);
  const d = trio ? await trioRoom(states) : await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    if (!trio) await d.connect();
    const all = d.all, last = fault === 'host' ? d.A : all.at(-1), from = all.map((e) => e.logs.length);
    for (const e of all) { await applyPre(e, plan); await setVar(e, FIRERED ? 0x68 : 0x9C, 4); await giveOwn(e, STRONG); } // past the four members, as a League won
    for (const e of [...all].reverse()) await teleport(d, e, HOME.group, HOME.map, HOME.x, HOME.y);
    await d.until(async () => (await Promise.all(all.map(free))).every(Boolean), { max: 1200 });
    const first = await saveFromMenu(d, d.A), n0 = await joint(d.A), size = await Promise.all(all.map((e) => e.r8(PLAYER_PARTY_COUNT)));
    t.check('a joint save before the ending (precondition)', first.frames >= 0 && (await Promise.all(all.map((e) => flag(e, GAME_CLEAR)))).every((c) => c === 0), `${first.frames} frames; joint ${n0}`);
    for (const e of all) await teleport(d, e, grp, mp, 0, 0, { door: 0 });

    const bots = new Map(all.map((e) => [e, new Bot(e)])), seen = new Map(all.map((e) => [e, new Set()])), home = new Map(), dark = new Map(all.map((e) => [e, 0]));
    const started = (e) => e.logs.slice(from[all.indexOf(e)]).some((l) => /story lock-step: 0x[0-9A-F]{8} starts/.test(l));
    const resets = fault === 'fame' || fault === 'host'; // reset before its own save there: its story catches up, its save number with the next one
    const parked = (e) => e.logs.slice(from[all.indexOf(e)]).some((l) => /story step 1 of scene \d+: both in before/.test(l)), late = fault === 'door' || fault === 'left';
    const trap = fault === 'edge' ? d.net.trap(last, 'down', /"t":"zu"/) : null;
    let cutAt = -1, healAt = -1, combo = 0, f = 0;
    for (; f < END_MAX && home.size < all.length; f += TICK) {
      const keys = [];
      for (const e of all) {
        const s = await look(e), was = seen.get(e);
        if (HOF.has(s.cb2)) was.add('fame'); else if (CREDITS.has(s.cb2)) was.add('credits'); else if (was.has('credits') && !s.overworld) { dark.set(e, dark.get(e) + 1); if (dark.get(e) >= 14) was.add('title'); } // the intro and the title
        if (s.overworld || CREDITS.has(s.cb2)) dark.set(e, 0);
        if ((was.has('title') || ((e === last || fault === 'left') && combo >= 60)) && s.free && !home.has(e)) home.set(e, f);
        const k = e === last && late && healAt < 0 && !combo ? 0 : e === last && combo > 0 && combo < 60 ? COMBO
          : was.has('title') && !s.overworld ? (f % (2 * TICK) ? 0 : KEY.A) // CONTINUE only: a DOWN of the bot's picks NEW GAME, and the menu's pick is everybody's
            : bots.get(e).next(s);
        if (e === last && combo > 0 && combo < 60) combo += 1;
        if (k) keys.push([e, k]);
      }
      const at = seen.get(last);
      if (cutAt < 0 && !combo) {
        if (fault === 'scene' ? all.every(started) : fault === 'edge' ? trap.hit : fault === 'door' ? parked(d.A) && f > 0 : ['screen', 'long'].includes(fault) && all.every((e) => seen.get(e).has('fame'))) { cutAt = f; await gate(last, true); d.net.cut(last); }
        if ((fault === 'left' && parked(d.A)) || ((fault === 'fame' || fault === 'host') && at.has('fame')) || (fault === 'credits' && at.has('credits'))) combo = 1;
      }
      if (cutAt >= 0 && healAt < 0 && (fault === 'long' ? all.every((e) => e === last || home.has(e)) || (FIRERED && f - cutAt >= 4000) : f - cutAt >= (['edge', 'door'].includes(fault) ? 1500 : BACK))) { healAt = f; await gate(last, false); }
      await Promise.all(keys.map(([e, k]) => e.keys(k)));
      await d.step(4);
      await Promise.all(keys.map(([e]) => e.keys(0)));
      await d.step(TICK - 4);
    }
    const state = async () => (await Promise.all(all.map(async (e) => `${e.name} ${[...seen.get(e)].join('>')} home ${home.get(e)} at ${posStr(await pos(e))} clear ${await flag(e, GAME_CLEAR)} joint ${await joint(e)} free ${await free(e)}`))).join('; ');
    t.check(`(${fault}) the fault falls where it should (precondition)`, fault === 'none' || combo > 0 || cutAt >= 0, `cut ${cutAt}, back ${healAt}, reset ${combo > 0}; ${f} frames; ${await state()}`);
    const { ok, times } = await playOn(d, last, async () => true);
    const clear = await Promise.all(all.map((e) => flag(e, GAME_CLEAR))), nums = await Promise.all(all.map(joint));
    if (!ok) for (const e of all) await e.shot(join(LOCAL, 'shots', `ending-joint-save-${e.name}.png`)).catch(() => {});
    t.check(`(${fault}) everybody is together and free again, back to the save at most twice`, ok && times.every((k) => k <= 2), `returns ${times.join('/')}; ${await state()}`);
    t.check(`(${fault}) everybody has finished the game (left: nobody has), on one joint save, with its party`, clear.every((c) => c === (fault === 'left' ? 0 : 1)) && nums.every((n) => (resets || n === nums[0]) && n >= n0) && (await Promise.all(all.map((e) => e.r8(PLAYER_PARTY_COUNT)))).join() === size.join(),
      `clear ${clear}; joint ${n0} -> ${nums}`);
    if (FIRERED && resets) { // the one who finished waits in Pallet Town, at a scene of the story outside the League: the other one comes
      const there = await pos(all.find((e) => e !== last));
      await teleport(d, last, there.group, there.map, there.x + 1, there.y);
      const met = await playOn(d, last, async () => true);
      t.check(`(${fault}) the one who reset comes to where the story waits for both`, met.ok, await state());
    }
    const next = await saveFromMenu(d, d.A), then = await Promise.all(all.map(joint));
    t.check(`(${fault}) the next save is joint`, next.frames >= 0 && then[0] > nums[0] && then.every((n) => n === then[0]), `${next.frames} frames; joint ${then}`);
    if (next.frames < 0) for (const e of all) await e.shot(join(LOCAL, 'shots', `ending-joint-save-next-${e.name}.png`)).catch(() => {});
    const errs = all.flatMap((e, i) => luaErrors(e, from[i]));
    t.check(`(${fault}) no Lua error`, errs.length === 0, errs[0] ?? '');
    t.note(all.map((e, i) => `${e.name}: ${[...new Set(e.logs.slice(from[i]).filter((l) => !/^(@@|__EVAL)|flag|var /.test(l)))].slice(-16).join(' | ')}`).join('\n').slice(0, 3000));
  } finally { await d.close(); }
}
