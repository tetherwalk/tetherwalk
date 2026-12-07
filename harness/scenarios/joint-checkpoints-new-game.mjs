// SPDX-License-Identifier: GPL-3.0-or-later

// joint-checkpoints-new-game: a new game with no in-game save yet.
//   (1) A shared story scene (Littleroot Town's trigger, as in shared-story-scenes) ends: both games take a checkpoint under one id.
//   (2) Both go on, then B's app closes (no in-game save exists: a reopened game would be at NEW GAME). B's app opens again at
//       the title screen with the same files and joins the room: both games load that checkpoint by themselves; B is in the
//       game where it was, A goes back to where it was, the same story in both, nobody is sent "back to the last save".
//   (3) A saves both games in slot 1, both walk on, A loads slot 1: both are back at the slot, the newest autosave goes on
//       from it and the game as it was before the load stays in the history.
//   (4) The in-game joint save (START > SAVE, ) still works: joint save 1 in both, and a checkpoint follows it.
// Invented setup (it does not exist in the game): VAR_LITTLEROOT_TOWN_STATE written in both games, as in shared-story-scenes.
// A game with PLACE.sharedScene plays shared-story-scenes's scene there instead (both warped to it, shared-story-scenes's sceneStart);
// on that route B walks on northward (SH.free), since the tiles south of the scene hold its "don't leave" trigger.
// A game with neither (FireRed, Radical Red) takes the pair's first checkpoint for (1)'s and plays (2)-(4) the same.
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { Emu, KEY, LUA_MAIN } from '../lib/emu.mjs';
import { A, pos, posStr, setVar, varGet, inOverworld } from '../lib/game.mjs';
import { VAR_LITTLEROOT_TOWN_STATE } from '../lib/boot.mjs';
import { PLACE, sym } from '../lib/addr.mjs';
import { synced, joint, lua, saveFromMenu } from './joint-save.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'joint checkpoints: an autosave in both games after a shared scene, loaded by both on a rejoin before any in-game save; slots';

const STATUS = A.sGlobalScriptContextStatus;
const tap = async (d, e, key, hold = 4, after = 0) => { await e.keys(KEY[key]); await d.step(hold); await e.keys(0); await d.step(after); };
const idle = async (e) => (await e.r8(STATUS)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
// the label of the slot as the game stores it: the KEY ("slot:1"; lib/checkpoint.lua), shown in the ROM's language only by label_text
const SLOT1 = 'slot:1';
const SH = PLACE.sharedScene; // undefined on Emerald: Littleroot Town's trigger
const LITTLEROOT = (() => { try { sym('LittlerootTown_EventScript_GoSaveBirchTrigger'); return true; } catch { return false; } })();
const SCENE = !!SH || LITTLEROOT;
const sharedStoryScenes = SCENE ? await import('./shared-story-scenes.mjs') : null;
const story = (e) => varGet(e, SH ? SH.var[0] : VAR_LITTLEROOT_TOWN_STATE);
const ON = SH?.free ?? 'DOWN', OFF = ON === 'UP' ? 'DOWN' : 'UP', DY = ON === 'UP' ? -1 : 1; // B's way on after the scene
const same = (p, q) => p && q && p.group === q.group && p.map === q.map && p.x === q.x && p.y === q.y;

// This game's checkpoints of its pair: { pair, auto: [entries, newest first], slots: { "1": entry, ... } }
async function cps(e) {
  const j = await e.lua(`local c = coop.client; local d = c.cp and c.cp_pair and c.cp.idx.pairs[c.cp_pair]
    local slots = {}
    for k = 1, 3 do slots[k] = d and d.slots[tostring(k)] or false end
    return require("lib.json").encode({ pair = c.cp_pair or "", auto = d and d.auto or {}, slots = slots })`);
  const v = JSON.parse(j);
  if (!Array.isArray(v.auto)) v.auto = [];
  return v;
}
const newest = async (e) => (await cps(e)).auto[0]?.id ?? '';
const quiet = async (d) => (await synced(d)) && (await lua(d.A, 'coop.client.cp_expect')) === 'nil' &&
  (await lua(d.B, 'coop.client.cp_expect')) === 'nil' && (await idle(d.A)) && (await idle(d.B));

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    // ---- (1) a shared scene, then a checkpoint in both
    const code = await d.connect();
    await d.until(() => synced(d), { max: 600 });
    const first = await d.until(async () => (await newest(d.A)) !== '' && (await newest(d.A)) === (await newest(d.B)), { max: 900 });
    t.check('a new pair: the first checkpoint is taken in both games once they are together', first >= 0,
      `${first} frames; A ${await newest(d.A) || '-'}, B ${await newest(d.B) || '-'}`);
    const id0 = await newest(d.A);
    if (!SCENE) {
      // no shared scene on this game: the first checkpoint stands for the scene's (the rest is the same)
      await d.until(() => quiet(d), { max: 600 });
    } else if (SH) await sharedStoryScenes.sceneStart(d, true);
    else {
      await setVar(d.A, VAR_LITTLEROOT_TOWN_STATE, 1); await setVar(d.B, VAR_LITTLEROOT_TOWN_STATE, 1);
      await sharedStoryScenes.route(d, d.A, [['DOWN', 1], ['RIGHT', 7], ['UP', 8]]);      // (11,2)
      await sharedStoryScenes.route(d, d.B, [['DOWN', 1], ['RIGHT', 7], ['UP', 5]]);      // (11,5)
    }
    let started = 0, r = { stuck: null, boxes: 0 }, after = 0;
    if (SCENE) {
      await d.step(60);
      await tap(d, d.A, SH?.step ?? 'UP', 18, 0);                        // A steps on the scene's tile ((11,1)): the scene in both
      started = await d.until(async () => !(await idle(d.B)), { max: 120 });
      r = await sharedStoryScenes.playTogether(d);
      after = await d.until(async () => {
        const a = await newest(d.A);
        return a !== id0 && a === (await newest(d.B));
      }, { max: 900 });
    }
    const id1 = await newest(d.A);
    const atA = await pos(d.A), atB = await pos(d.B), st1 = [await story(d.A), await story(d.B)];
    const sa = await cps(d.A), sb = await cps(d.B);
    t.check(SCENE ? 'the scene ends in both games and a checkpoint follows in both, under one id and one pair'
      : 'no shared scene on this game: the first checkpoint is in both games, under one id and one pair',
      started >= 0 && !r.stuck && after >= 0 && sa.pair === sb.pair && sa.pair !== '' && st1[0] === st1[1] && (!SCENE || st1[0] !== 1) && id1 !== '',
      `scene ${started}/${r.boxes} boxes${r.stuck ? ` stuck ${r.stuck}` : ''}; checkpoint ${id1} after ${after} frames; pair A ${sa.pair} B ${sb.pair}; story A ${st1[0]} B ${st1[1]}`);
    t.check('no in-game save yet (a reopened game would be at NEW GAME)', (await joint(d.A)) === 0 && (await joint(d.B)) === 0,
      `joint save A ${await joint(d.A)}, B ${await joint(d.B)}`);

    // ---- (2) both go on; B's app closes and opens again at the title screen
    await d.walk(d.A, 'LEFT', 2);
    await d.walk(d.B, ON, 2);
    const movedA = await pos(d.A), movedB = await pos(d.B);
    const oldB = d.B;
    d.net.cut(oldB); // the app closes: its sockets die at once (a closed emulator's clock stops, so a delayed close would never leave)
    await oldB.close();
    const nb = await Emu.start({ name: 'B', scripts: [LUA_MAIN], sav: oldB.sav });
    d.B = nb;
    await nb.lua('require("lib.partner").APART = false; return "ok"'); // as Duo.start does: the new game of B walks fixed routes
    d.ports.set(nb, await d.net.portFor(nb));
    await d.step(120); // the boot screens
    await checkpointsOn(nb, { keep: true, saved: false });
    const fromA = d.A.logs.length;
    await nb.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(nb)})`);
    const back = await d.until(async () => (await inOverworld(nb)) && (await newest(nb)) === id1 && (await quiet(d)), { max: 2400 });
    await d.step(120);
    const pA = await pos(d.A), pB = await pos(nb), st2 = [await story(d.A), await story(nb)];
    t.check('B joins again from the title screen: both games load the checkpoint by themselves',
      back >= 0 && (await newest(d.A)) === id1 && (await newest(nb)) === id1,
      `${back} frames; newest A ${await newest(d.A)}, B ${await newest(nb)} (want ${id1}); B ${posStr(pB)}`);
    t.check('both are where the checkpoint was (A went back too), with the same story',
      same(pA, atA) && same(pB, atB) && st2[0] === st1[0] && st2[1] === st1[1],
      `A ${posStr(movedA)} -> ${posStr(pA)} (checkpoint ${posStr(atA)}); B ${posStr(movedB)} -> ${posStr(pB)} (checkpoint ${posStr(atB)}); story A ${st2[0]} B ${st2[1]}`);
    t.check('nobody is sent back to a joint save and no pause is left',
      (await lua(d.A, 'coop.client.must_reload')) === 'false' && (await lua(nb, 'coop.client.must_reload')) === 'false' &&
      (await lua(d.A, 'coop.client.trade.s')) === 'nil' && (await lua(nb, 'coop.client.trade.s')) === 'nil' &&
      !d.A.hasLog(msgRe('note.cp_peer_back'), fromA),
      `must_reload A ${await lua(d.A, 'coop.client.must_reload')}, B ${await lua(nb, 'coop.client.must_reload')}; trade A ${await lua(d.A, 'coop.client.trade.s')}`);
    const w = await d.walk(nb, ON, 1);
    t.check('B walks on from there', w.y === pB.y + DY, `${posStr(pB)} -> ${posStr(w)}`);
    await d.walk(nb, OFF, 1);

    // ---- (3) slot 1: save both, walk on, load both
    await d.until(() => quiet(d), { max: 600 });
    const at3A = await pos(d.A), at3B = await pos(nb);
    const ok = await lua(d.A, 'coop.cp_save(1)');
    const slot = await d.until(async () => {
      const a = (await cps(d.A)).slots[0], b = (await cps(nb)).slots[0];
      return a && b && a.id === b.id;
    }, { max: 600 });
    const slotId = (await cps(d.A)).slots[0]?.id;
    t.check('(3) A saves in slot 1: both games have it, with the place', ok === 'true' && slot >= 0 && (await cps(d.A)).slots[0].zone !== '',
      `cp_save ${ok}; ${slot} frames; slot A ${JSON.stringify((await cps(d.A)).slots[0])}, B ${(await cps(nb)).slots[0]?.id}`);
    await d.walk(d.A, 'LEFT', 1);
    await d.walk(nb, ON, 1);
    await d.until(() => quiet(d), { max: 600 });
    const loaded = await lua(d.A, `coop.cp_load("${slotId}")`);
    const done = await d.until(async () => {
      const a = (await cps(d.A)).auto, b = (await cps(nb)).auto;
      return a[0]?.id === slotId && b[0]?.id === slotId && (await quiet(d));
    }, { max: 1200 });
    const ha = (await cps(d.A)).auto, hb = (await cps(nb)).auto;
    t.check('(3) A loads slot 1: both games are back at the slot', loaded === 'true' && done >= 0 && same(await pos(d.A), at3A) && same(await pos(nb), at3B),
      `cp_load ${loaded}; ${done} frames; A ${posStr(await pos(d.A))} (slot ${posStr(at3A)}), B ${posStr(await pos(nb))} (slot ${posStr(at3B)})`);
    t.check('(3) the autosave goes on from the slot, and the game before the load stays in the history (both games)',
      ha[0]?.from === SLOT1 && hb[0]?.from === SLOT1 && ha[1]?.pre === true && hb[1]?.pre === true && ha[1]?.id === hb[1]?.id,
      `A ${ha.map((e) => `${e.id}${e.pre ? ' pre' : ''}${e.from ? ` from ${e.from}` : ''}`).join(', ')} | B ${hb.map((e) => `${e.id}${e.pre ? ' pre' : ''}`).join(', ')}`);

    // ---- (4) the in-game joint save still works, and a checkpoint follows it
    const before4 = await newest(d.A);
    const saved = await saveFromMenu(d, nb);
    const cp4 = await d.until(async () => {
      const a = (await cps(d.A)).auto[0], b = (await cps(nb)).auto[0];
      return a && b && a.id !== before4 && a.id === b.id && a.n === 1 && b.n === 1;
    }, { max: 900 });
    t.check('(4) START > SAVE from B: joint save 1 in both games, then a checkpoint of both at joint save 1',
      saved.frames >= 0 && (await joint(d.A)) === 1 && (await joint(nb)) === 1 && cp4 >= 0 &&
      (await lua(d.A, 'coop.client.must_reload')) === 'false',
      `${saved.frames} frames; joint save A ${await joint(d.A)}, B ${await joint(nb)}; checkpoint ${cp4} (${await newest(d.A)})`);
  } finally { await d.close(); }
}
