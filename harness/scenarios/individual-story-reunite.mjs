// SPDX-License-Identifier: GPL-3.0-or-later

// individual-story-reunite: story mode "individual" keeps two stories, and the Reunite makes them one again. Both in the Cutter's house in Rustboro City, side by side: A gets HM01 from the Cutter alone (no shared
// scene, nothing delivered) and B does not; the flags stay apart while together; the host's switch back to "together" is refused
// while the stories differ; a Reunite where they pick different stories changes nothing; both pick A's story: B gets A's flags and
// vars plus HM01 (the story assumes it), nobody moves, and "together" is accepted after it, with no mark of a gift gone in without the gift.
// Invented memory setup (it does not exist in the game): both have a Pokémon and the Pokédex, and appear in the Cutter's house with the test notice from Littleroot
// Town.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { pos, posStr, warpVia, bagCount, runScript, flag, setFlag, setVar, givePokemon } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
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

// Radical Red (PLACE.extFlags) has a table of its own, with no scene or fossil: one mark of each class of it, and what a Reunite from A's
// story must leave in B, written out by hand so that a mark changing class is seen here (lua/data/rr41/giftmarks.lua).
//   a, b: whether A and B have the mark before; after: B's mark after it; item, gain: what B's bag must gain
const CLOSED_MARKS = [
  { what: 'each their own, A has it', mark: 0x230, a: 1, b: 0, after: 0 },
  { what: 'each their own, B has it', mark: 0x203, a: 0, b: 1, after: 1 },
  // the Bike Voucher is each player's own until the Bicycle: A's story has it (set below), so the voucher is behind both
  { what: 'their own until the story passes it, and A\'s has', mark: 0x241, a: 1, b: 0, after: 1 },
  { what: 'bound to the story, item and mark together', mark: 0x2FC, a: 1, b: 0, after: 1, item: 588, gain: 1 },
  { what: 'the Tea, of no use with the gates open', mark: 0x2A6, a: 1, b: 0, after: 1, item: 369, gain: 0 },
  { what: 'its giver gives a Pokémon: copied', mark: 0x107B, a: 1, b: 0, after: 1 },
  { what: 'not decided: copied', mark: 0x958, a: 1, b: 0, after: 1 },
];
const GATES = 0x62; // the var that says the guards were given a drink: set in A's story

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
    // a Reunite is only for a game under way (lua/lib/coop/own.lua, _story_early): the test state is from before the first Pokémon
    const offered = async (e) => (await lua(e, 'coop.client:_story_early(coop.client.save:flags_raw())')) !== 'true';
    const early = [await offered(d.A), await offered(d.B)];
    const dex = Number(await lua(d.A, '(require("lib.coop.continue_marks").of() or {}).dex or -1'));
    for (const e of [d.A, d.B]) {
      await givePokemon(e);
      if (dex >= 0) await setFlag(e, dex);
    }
    t.check('a game with no Pokémon is too early for a Reunite; with one, and the Pokédex, it is not',
      early.every((x) => !x) && (await offered(d.A)) && (await offered(d.B)), `before ${early}, then ${await offered(d.A)}, ${await offered(d.B)}`);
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
    // the three trades, Reunite and Cancel; with "Continue my game" in between where the game has it (lua/lib/coop/continue_marks.lua)
    const entries = (await lua(d.A, 'require("lib.coop.continue_marks").continues() ~= nil')) === 'true' ? 6 : 5;
    let r = await reunite(d, new Map([[d.A, { menu: [REUNITE, 0] }], [d.B, { menu: [1] }]]));
    await d.step(60);
    t.check(`(3) the menu offers Reunite (${entries} entries); A picks its own story, B picks its own: nothing changes`,
      r.started && r.entries === String(entries) && r.frames >= 0 && (await last(d.A)).startsWith('I reunite differ') && (await last(d.B)).startsWith('P reunite differ') &&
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
    // What a Reunite does with the marks of gifts (lua/lib/coop/continue_marks.lua, M.adopt), one of each kind from the game's own table and set by
    // hand like the above: a gift whose giver is gone, one whose giver is still there, a scene's gift with no mark, and a house switch
    const marks = JSON.parse(await d.A.lua(`local M = require("lib.coop.continue_marks"); local t = M.of(); if not (t and t.scenes[1]) then return "null" end -- a closed build reads no scene or fossil
      local g, s = t.give[1], t.scenes[1]
      return string.format('{"hide":[%s],"fossil":%d,"revived":%d,"mark":%d,"item":%d,"left":%d,"own":%d,"idx":%d,"value":%d,"scene":%d,"houses":[%s]}', table.concat(g.hide, ","), t.fossils[1][2], t.fossils[1][3], g[1], g[2], t.left[1], t.left[2], s[1], s[2], s[3], t == M.EMERALD and "735,736,758,759,761,762,784,785,817,818" or "")`));
    const closed = PLACE.extFlags ? CLOSED_MARKS : null;
    const closedFlags = async (e) => (await Promise.all(closed.map((m) => flag(e, m.mark)))).join('');
    const closedBag = () => Promise.all(closed.map((m) => (m.item ? bagCount(d.B, m.item) : 0)));
    let bagBefore;
    if (closed) {
      for (const m of closed) {
        if (m.a) await setFlag(d.A, m.mark);
        if (m.b) await setFlag(d.B, m.mark);
      }
      await setVar(d.A, GATES, 1);
      bagBefore = await closedBag();
    }
    let before;
    const houses = async (e) => (await Promise.all(marks.houses.map((id) => flag(e, id)))).join('');
    if (marks) {
      for (const id of [marks.mark, marks.left, ...marks.houses]) await setFlag(d.A, id); // all ten: some of them B's game does not have
      await setFlag(d.B, marks.own); // and one that B got from a giver who is still there
      await d.A.lua(`coop.client.save:write_var(${marks.idx}, ${marks.value})`);
      before = { item: await bagCount(d.B, marks.item), scene: await bagCount(d.B, marks.scene), houses: await houses(d.B) };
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
    if (marks) {
      const gained = async () => [(await bagCount(d.B, marks.item)) - before.item, (await bagCount(d.B, marks.scene)) - before.scene];
      const had = await d.until(async () => (await gained()).every((n) => n === 1), { max: 1800 });
      const [mark, left, house] = [await flag(d.B, marks.mark), await flag(d.B, marks.left), await houses(d.B)];
      t.check('(4) the gift of a giver who is gone and the scene\'s come to B, one of each; the giver who is still there keeps B\'s, and B\'s house stays B\'s',
        had >= 0 && mark === 1 && left === 0 && house === before.houses && (!house || house.includes('0')),
        `items ${marks.item}, ${marks.scene}: +${(await gained()).join(', +')} after ${had} frames; marks ${mark}, ${left}; houses A ${await houses(d.A)}, B ${before.houses} then ${house}`);
    }
    const gains = async () => (await closedBag()).map((n, i) => n - bagBefore[i]);
    const wantFlags = closed?.map((m) => m.after).join(''), wantGains = closed?.map((m) => m.gain ?? 0).join();
    const seenClosed = async () => `marks ${await closedFlags(d.B)} (want ${wantFlags}), items +${(await gains()).join()} (want ${wantGains}); ${closed.map((m) => m.what).join(' | ')}`;
    if (closed) {
      const had = await d.until(async () => (await gains()).join() === wantGains, { max: 1800 });
      await d.step(120);
      t.check('(4) a mark of each class: B keeps its own, gets the item of a mark bound to the story, and the rest is copied',
        had >= 0 && (await closedFlags(d.B)) === wantFlags && (await gains()).join() === wantGains, await seenClosed());
    }
    const settled = await d.until(async () => !(await differ(d.A)) && !(await differ(d.B)), { max: 300 });
    const qa = await pos(d.A), qb = await pos(d.B);
    t.check('(4) one story again, and both stay where they were', settled >= 0 && (await bagCount(d.A, HM01)) === 1 &&
      qa.x === pa.x && qa.y === pa.y && qb.x === pb.x && qb.y === pb.y, `A ${posStr(qa)}, B ${posStr(qb)}`);

    // ---- (5) now "together" is accepted
    const on2 = await d.A.lua('return tostring((coop.client:set_rule("free_mode", false)))');
    const back = await d.until(async () => !(await individual(d.A)) && !(await individual(d.B)), { max: 300 });
    t.check('(5) after the reunite the host\'s switch to "together" is accepted in both games', on2 === 'true' && back >= 0, `${on2}, ${back} frames`);
    if (closed) {
      await d.step(600);
      const wantA = closed.map((m) => m.a).join('');
      t.check('(5) and the merge that comes with it changes none of them: each keeps their own, nothing comes twice',
        (await closedFlags(d.A)) === wantA && (await closedFlags(d.B)) === wantFlags && (await gains()).join() === wantGains,
        `A ${await closedFlags(d.A)} (want ${wantA}); B ${await seenClosed()}`);
    }
    if (marks) { // the merge of the two whole stories that comes with it (lua/lib/coop/continue_marks.lua, M.apart and M.met)
      await d.step(600);
      const story = (e) => lua(e, 'require("lib.reunite").digest(coop.client.save:flags_raw(), coop.client.save:vars_raw())');
      const own = async (e) => `${await flag(e, marks.left)}${await flag(e, marks.own)}`;
      const gained = [(await bagCount(d.B, marks.item)) - before.item, (await bagCount(d.B, marks.scene)) - before.scene];
      t.check('(5) and the merge that comes with it brings no mark without its item: what each got from a giver who is still there stays theirs, nothing comes twice',
        (await own(d.A)) === '10' && (await own(d.B)) === '01' && (await houses(d.B)) === before.houses && gained.every((n) => n === 1) &&
        (await story(d.A)) === (await story(d.B)),
        `own marks A ${await own(d.A)}, B ${await own(d.B)}; houses B ${await houses(d.B)}; items +${gained.join(', +')}; stories ${await story(d.A)}, ${await story(d.B)}`);
      // That giver does not read the mark: only a switch hides them, and the mark was set here by hand without it (M.gone)
      const hidden = async (e) => (await Promise.all(marks.hide.map((id) => flag(e, id)))).join('');
      const gone = await d.until(async () => !((await hidden(d.A)) + (await hidden(d.B))).includes('0'), { max: 180 });
      t.check('(5) and the giver who is gone stands there in neither game', gone >= 0, `switches ${marks.hide.join(', ')}: A ${await hidden(d.A)}, B ${await hidden(d.B)}`);
      // A partner's fossil Pokemon: refused only once this player revived theirs, told by the mark and the game's own Pokedex (M.had)
      const had = (e) => lua(e, `tostring(coop.client:_gift_had({ k = require("lib.mailbox").GIFT.MON, i = ${marks.fossil} }))`);
      const seen = [await had(d.A)];
      await setFlag(d.A, marks.revived);
      seen.push(await had(d.A));
      const n = (marks.fossil === 388 ? 345 : 138) - 1; // national numbers of Lileep and Omanyte
      await d.A.lua(`local c, K = coop.client, require("data.symbols").const; local a = c.save:dex_block() + K.SB2_DEX_OWNED + ${n >> 3}
        c.env.mem.write8(a, c.env.mem.read8(a) | ${1 << (n & 7)})`);
      seen.push(await had(d.A), await had(d.B));
      t.check('(5) a second fossil Pokémon is refused by who revived theirs, not by who has only the mark', seen.join() === 'false,false,true,false',
        `A ${seen.slice(0, 3).join(', ')}; B ${seen[3]}`);
    }
  } finally { await d.close(); }
}
