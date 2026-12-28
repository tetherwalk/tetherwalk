// SPDX-License-Identifier: GPL-3.0-or-later

// frlg-quest-log-recap-continue: FireRed's Quest Log recap after CONTINUE, with the partner joining. Both save together, B resets and picks CONTINUE.
// Both windows continue the same joint save (which carries a Quest Log). Round 1: A picks CONTINUE and B follows by screen sync
// (the follower's injected presses), nobody presses anything: both recaps play to their natural end (~690 frames). Round 2: both pick
// CONTINUE at once and, 150 frames into the recap, the screen sync tries to inject A on each side (the follower's retry or a
// shared box landing late): the recap must not be cut (no injected key while Trade:replaying()).
// In both rounds no game draws its partner's sprite inside the recap: the recap replays a past scene (the two recaps end at
// different frames, so one game still replays while the other already tells where it stands). A scene loads with the copy of the
// sprite the save holds: it is gone within a few frames (GONE_WITHIN).
import { KEY } from '../lib/emu.mjs';
import { A as SYM, inOverworld } from '../lib/game.mjs';
import { synced, lua, tap, saveFromMenu } from './joint-save.mjs';
import { cb2 } from '../lib/game.mjs';
import { titleCb2 } from '../lib/addr.mjs';
import { talk, drive, step, UI } from './pair-trade.mjs';
import { flag, setFlag, givePokemon } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { FLAG_SYS_GAME_CLEAR, STRONG, WEAK, snap, duelRuns } from './final-duel-link-battle.mjs';
import { bounce } from './cheat-mode-activation.mjs';
import { Duo } from '../lib/duo.mjs';

export const title = 'FireRed Quest Log recap: both continue the joint save with no press, it plays to its natural end';
export const unlocked = true;
export const skip = () => (SYM.gQuestLogState ? undefined : 'this game has no Quest Log');

// partner sprites in this game's object table (the mod's own local ids, lib/mailbox.lua)
const PARTNER_OBJECTS = `(function() local S = require("data.symbols").addr local M = require("lib.mailbox") local m, n = coop.client.env.mem, 0
  for i = 0, 15 do local o = S.gObjectEvents + i * 0x24 if m.read8(o) & 1 == 1 and M.is_ghost(m.read8(o + 8)) then n = n + 1 end end
  return n end)()`;

const GONE_WITHIN = 30;
const NATURAL = 400; // the vanilla recap of this save plays ~520 frames then ~170 of the last scene; far above any skip

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await givePokemon(d.A, { ...STRONG, species: PLACE.duel.strongA[0], slot: 0 });
    await givePokemon(d.A, { ...STRONG, species: PLACE.duel.strongA[1], slot: 1 });
    await givePokemon(d.B, { ...WEAK, species: PLACE.duel.weakB[0], slot: 0 });
    await givePokemon(d.B, { ...WEAK, species: PLACE.duel.weakB[1], slot: 1 });
    await d.connect();
    await d.walk(d.B, 'RIGHT', 1);
    await d.until(() => synced(d), { max: 600 });
    await setFlag(d.A, FLAG_SYS_GAME_CLEAR);
    await d.until(async () => (await flag(d.B, FLAG_SYS_GAME_CLEAR)) === 1, { max: 300 });
    const battling = async () => !(await inOverworld(d.A)) || !(await inOverworld(d.B)) ||
      (await lua(d.A, 'coop.client.pair:busy()')) === 'true' || (await lua(d.B, 'coop.client.pair:busy()')) === 'true';
    let ok = await talk(d, d.A, 'RIGHT');
    await d.until(async () => (await step(d.A))?.ui === UI.MENU, { max: 120 });
    await tap(d, d.A, KEY.B); await drive(d, new Map());
    await setFlag(d.A, FLAG_SYS_GAME_CLEAR);
    await d.until(async () => (await flag(d.B, FLAG_SYS_GAME_CLEAR)) === 1, { max: 300 });
    const before = { A: await snap(d.A), B: await snap(d.B) };
    await talk(d, d.A, 'RIGHT');
    await d.until(async () => (await step(d.A))?.ui === UI.MENU, { max: 120 });
    await drive(d, new Map([[d.A, { menu: [3] }], [d.B, { ask: [true] }]]), { stop: battling });
    await duelRuns(t, d, { format: 2, a: 1, b: 2, label: '(1) duel' }, before);
    await talk(d, d.A, 'RIGHT');
    await d.until(async () => (await step(d.A))?.ui === UI.MENU, { max: 120 });
    await drive(d, new Map([[d.A, { menu: [3] }], [d.B, { ask: [false] }]]), { stop: battling });
    await d.step(120);
    const saved = await saveFromMenu(d, process.env.QL_SAVER === 'B' ? d.B : d.A);
    t.note(`joint save ${saved.frames}`);
    const NAT = 600; // B's natural recap in this save is ~693 frames, A's ~864 (it waits for B)
    const round = async (label, mode, inject) => {
      const log = []; let frame = 0; const GM = SYM.gMain; const prev = { A: '', B: '' };
      const rec = { A: { n: 0, seen: false, done: false, run: 0, longest: 0 }, B: { n: 0, seen: false, done: false, run: 0, longest: 0 } };
      const orig = d.step.bind(d);
      d.step = async (k = 1) => {
        for (let i = 0; i < k; i++) {
          await orig(1); frame++;
          for (const [nm, e] of [['A', d.A], ['B', d.B]]) {
            const q = await e.r8(SYM.gQuestLogState), held = await e.r16(GM + 0x2C), r = rec[nm];
            if (q >= 2) { r.seen = true; r.n++; if (r.n % 2 === 0) { r.run = Number(await lua(e, PARTNER_OBJECTS)) > 0 ? r.run + 2 : 0; r.longest = Math.max(r.longest, r.run); } if (inject && r.n === 150) { log.push(`f${frame} ${nm} injects A (n=${r.n})`); await lua(e, '(function() coop.client.screen:_press(1, 0); return 1 end)()'); } } else if (r.seen) r.done = true;
            const key = `${q}/${held}`;
            if (key !== prev[nm] && q >= 2 && held) log.push(`f${frame} ${nm} ql=${q} held=${held.toString(16)} n=${r.n}`);
            prev[nm] = key;
          }
        }
      };
      await d.A.reset(); await d.B.reset();
      await d.until(async () => (await cb2(d.A)) === titleCb2 && (await cb2(d.B)) === titleCb2, { max: 6000 });
      await d.step(120);
      // the bench presses A only until the game is loaded (a late press would land in the recap and skip it)
      const loaded = async (e) => (await inOverworld(e)) || (await e.r8(SYM.gQuestLogState)) > 0;
      const pair = mode === 'lead' ? [d.A] : [d.A, d.B];
      for (const e of pair) await tap(d, e, KEY.START, 4, mode === 'lead' ? 60 : 10);
      await d.step(60);
      for (let i = 0; i < 6; i++) {
        for (const e of pair) if (!(await loaded(e))) await tap(d, e, KEY.A, 4, 5);
        await d.step(100);
        let all = true; for (const e of pair) if (!(await loaded(e))) all = false;
        if (all) break;
      }
      for (let i = 0; i < 80 && !(rec.A.done && rec.B.done); i++) await d.step(50);
      d.step = orig;
      for (const l of log.slice(0, 40)) t.note(`${label}: ${l}`);
      t.note(`${label}: A recap ${rec.A.seen} ${rec.A.n} frames ended ${rec.A.done}; B recap ${rec.B.seen} ${rec.B.n} frames ended ${rec.B.done}; longest stretch with a partner sprite A ${rec.A.longest}, B ${rec.B.longest} frames`);
      return rec;
    };
    await saveFromMenu(d, d.A);
    const r1 = await round('(1) B follows A, no press', 'lead', false);
    t.check('(1) the save carries a Quest Log for both', r1.A.seen && r1.B.seen, 'the recap plays in both games');
    t.check('(1) nothing pressed: both recaps play to their natural end', r1.A.n >= NAT && r1.B.n >= NAT && r1.A.done && r1.B.done, `A ${r1.A.n}, B ${r1.B.n} frames`);
    t.check('(1) no partner sprite stays inside either recap', r1.A.longest <= GONE_WITHIN && r1.B.longest <= GONE_WITHIN, `A ${r1.A.longest}, B ${r1.B.longest} frames at most`);
    const r2 = await round('(2) both continue, screen sync injects A mid-recap', 'same', true);
    t.check('(2) an injected A does not skip it: both recaps play to their natural end', r2.A.n >= NAT && r2.B.n >= NAT && r2.A.done && r2.B.done, `A ${r2.A.n}, B ${r2.B.n} frames`);
    t.check('(2) no partner sprite stays inside either recap', r2.A.longest <= GONE_WITHIN && r2.B.longest <= GONE_WITHIN, `A ${r2.A.longest}, B ${r2.B.longest} frames at most`);
  } finally { await d.close(); }
}
