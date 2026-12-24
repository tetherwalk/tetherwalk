// SPDX-License-Identifier: GPL-3.0-or-later

// individual-story-reunite: story mode "individual" keeps two stories, and the Reunite makes them one again. Both in the Cutter's house in Rustboro City, side by side: A gets HM01 from the Cutter alone (no shared
// scene, nothing delivered) and B does not; the flags stay apart while together; the host's switch back to "together" is refused
// while the stories differ; a Reunite where they pick different stories changes nothing; both pick A's story: B gets A's flags and
// vars plus HM01 (the story assumes it), nobody moves, and "together" is accepted after it.
// Invented memory setup (it does not exist in the game): both appear in the Cutter's house with the test notice from Littleroot
// Town.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { pos, posStr, warpVia, bagCount, runScript, flag, setFlag } from '../lib/game.mjs';
import { talk, drive, last, step, UI } from './pair-trade.mjs';
import { lua, tap } from './joint-save.mjs';
import { SCENE_GIFT } from './shared-hm-tm-key-items.mjs';
import { msg } from '../lib/msg.mjs';

export const title = 'story mode individual: two stories apart, together waits for a reunite, both must pick the same story';
export const unlocked = true;

const G = SCENE_GIFT, HM01 = G?.item, CUT = G?.got; // HM01 from shared-hm-tm-key-items's story NPC (the Cutter; the SS Anne captain; a game's fisherman) and its received flag
export const skip = () => (G?.got ? undefined : 'this game has no story NPC gift with its received flag (harness/lib/addr.mjs PLACE.gifts)');
const REUNITE = 3;           // "Reunite": the fourth entry of the menu (no Final Duel here)
const individual = async (e) => (await lua(e, 'require("lib.flagpolicy").individual')) === 'true';
const differ = async (e) => (await lua(e, 'coop.client:stories_differ()')) === 'true';
const both = async (d, f) => (await f(d.A)) && (await f(d.B));

// A talks to B's avatar (left) and the menu is played with the keys
async function reunite(d, plans) {
  const started = await talk(d, d.A, 'LEFT');
  await d.until(async () => (await step(d.A))?.ui === UI.MENU, { max: 120 });
  const entries = await lua(d.A, 'coop.client.trade.s and coop.client.trade.s.y and coop.client.trade.s.y.arg');
  const frames = await drive(d, plans);
  return { started, entries, frames };
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await d.step(60);
    await d.A.lua('coop.client:set_rule("free_mode", true)');
    const on = await d.until(() => both(d, individual), { max: 300 });
    t.check('the host plays "individual": both games stop syncing the story', on >= 0, `${on} frames`);
    await warpVia(d.A, G.group, G.map, G.a[0], G.a[1], { adv: (n) => d.step(n) }); // in front of the giver
    await warpVia(d.B, G.group, G.map, G.a[0] - 1, G.a[1], { adv: (n) => d.step(n) }); // next to A, on its left
    await d.step(60);
    const pa = await pos(d.A), pb = await pos(d.B);
    t.note(`invented setup: both in the Cutter's house, A ${posStr(pa)}, B ${posStr(pb)}`);

    // ---- (1) A gets HM01 from the Cutter alone
    const fromA = d.A.logs.length, fromB = d.B.logs.length;
    await tap(d, d.A, KEY[G.face]);
    const presses = await runScript(d, d.A);
    await d.step(120);
    t.check('(1) the Cutter gives A HM01 in A\'s story; nothing is delivered to B',
      (await bagCount(d.A, HM01)) === 1 && (await flag(d.A, CUT)) === 1
        // an ordinary item (G.plain, a game's Plain Gift Item) is each player's own and never offered for a delivery: no line at all
        && (G.plain ? !d.A.hasLog(/delivery/, fromA) : d.A.hasLog(new RegExp(`not delivered \\(each player gets their own\\): type 1, ${HM01}\\b`), fromA)),
      `script ${presses} presses; HM01 A ${await bagCount(d.A, HM01)}, flag ${await flag(d.A, CUT)}`);
    t.check('(1) B\'s story does not move: no HM01, no flag, no shared scene', (await bagCount(d.B, HM01)) === 0 && (await flag(d.B, CUT)) === 0 &&
      !d.B.hasLog(/starts in both games/, fromB), `HM01 B ${await bagCount(d.B, HM01)}, flag ${await flag(d.B, CUT)}`);
    const seen = await d.until(() => both(d, differ), { max: 300 });
    t.check('(1) both games see that the stories differ', seen >= 0, `${seen} frames`);

    // ---- (2) the host's switch back to "together" waits for a reunite
    const off = await d.A.lua('local ok, why = coop.client:set_rule("free_mode", false); return tostring(ok) .. " " .. tostring(why)');
    await d.step(120);
    t.check('(2) A switches to "together" while the stories differ: refused, both still play individual',
      off === `false ${msg('note.reunite_first')}` && (await both(d, individual)), off);
    t.check('(2) together side by side, the flags stay apart', (await flag(d.B, CUT)) === 0 && (await flag(d.A, CUT)) === 1);

    // ---- (3) a Reunite where they pick different stories
    let r = await reunite(d, new Map([[d.A, { menu: [REUNITE, 0] }], [d.B, { menu: [1] }]]));
    await d.step(60);
    t.check('(3) the menu offers Reunite (5 entries); A picks its own story, B picks its own: nothing changes',
      r.started && r.entries === '5' && r.frames >= 0 && (await last(d.A)).startsWith('I reunite differ') && (await last(d.B)).startsWith('P reunite differ') &&
      (await flag(d.B, CUT)) === 0 && (await bagCount(d.B, HM01)) === 0 && (await both(d, differ)),
      `entries ${r.entries}; A ${await last(d.A)}; B ${await last(d.B)}`);

    // ---- (4) both pick A's story
    const fromB4 = d.B.logs.length;
    // FireRed's family: A's story also says the Poke Flute, the Bicycle and the Silph Scope were handed over (flags set by hand: none of
    // their scenes is near). The scope counts only with the hideout won: its hide flag is set from the new game on.
    const named = async (n) => Number(await lua(d.A, `require("lib.flagpolicy").named.${n} or -1`));
    const keyItems = [];
    for (const [item, ...names] of [[350, 'FLAG_GOT_POKE_FLUTE'], [360, 'FLAG_GOT_BICYCLE'], [359, 'FLAG_HIDE_SILPH_SCOPE', 'FLAG_HIDE_CELADON_ROCKETS']]) {
      const ids = await Promise.all(names.map(named));
      if (ids.some((id) => id < 0)) continue;
      for (const id of ids) await setFlag(d.A, id);
      keyItems.push(item);
    }
    r = await reunite(d, new Map([[d.A, { menu: [REUNITE, 0] }], [d.B, { menu: [0] }]]));
    // G.plain: the story assumes no ordinary item, so the reunite gives the flags only (lua/lib/reunite.lua gifts: key items and HMs)
    const got = G.plain ? 0 : await d.until(async () => (await bagCount(d.B, HM01)) === 1, { max: 600 });
    await d.step(60);
    t.check('(4) both pick Player 1\'s story: B continues it (A\'s flags) and gets HM01, which that story assumes',
      r.started && r.frames >= 0 && (await last(d.A)).startsWith('I reunite given') && (await last(d.B)).startsWith('P reunite adopted') &&
      (await flag(d.B, CUT)) === 1
      && (G.plain ? (await bagCount(d.B, HM01)) === 0 : got >= 0 && d.B.hasLog(new RegExp(`story item: ${HM01} -> 0`), fromB4)),
      `A ${await last(d.A)}; B ${await last(d.B)}; flag ${await flag(d.B, CUT)}, HM01 ${await bagCount(d.B, HM01)}; ${d.B.logs.slice(fromB4).filter((l) => /reunite|story item/.test(l)).join(' / ')}`);
    if (keyItems.length) {
      const counts = async () => Promise.all(keyItems.map((i) => bagCount(d.B, i)));
      const had = await d.until(async () => (await counts()).every((n) => n === 1), { max: 1800 });
      t.check('(4) B also gets the Poke Flute, the Bicycle and the Silph Scope that story says were given, one of each', had >= 0,
        `items ${keyItems.join(', ')}: ${(await counts()).join(', ')} after ${had} frames`);
    }
    const settled = await d.until(async () => !(await differ(d.A)) && !(await differ(d.B)), { max: 300 });
    const qa = await pos(d.A), qb = await pos(d.B);
    t.check('(4) one story again, and both stay where they were', settled >= 0 && (await bagCount(d.A, HM01)) === 1 &&
      qa.x === pa.x && qa.y === pa.y && qb.x === pb.x && qb.y === pb.y, `A ${posStr(qa)}, B ${posStr(qb)}`);

    // ---- (5) now "together" is accepted
    const on2 = await d.A.lua('return tostring((coop.client:set_rule("free_mode", false)))');
    const back = await d.until(async () => !(await individual(d.A)) && !(await individual(d.B)), { max: 300 });
    t.check('(5) after the reunite the host\'s switch to "together" is accepted in both games', on2 === 'true' && back >= 0, `${on2}, ${back} frames`);
  } finally { await d.close(); }
}
