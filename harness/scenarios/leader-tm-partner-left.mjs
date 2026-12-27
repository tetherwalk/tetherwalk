// SPDX-License-Identifier: GPL-3.0-or-later

// leader-tm-partner-left: a gym leader's TM reaches the partner who was with us when the script began, also when they walk off
// or their connection drops while we are still reading. The leader's "defeated" flag and, after the TM, its "got" flag are
// shared, so a partner who is skipped can never get the TM from the leader again.
// Invented memory setup (it does not exist in the game): both warped into the gym from the start with the leader already
// defeated (the script gives the TM without a battle); "walks off" is the partner walking out of the gym.
// Radical Red's leader gives the TM only in the script that runs as the battle ends (talking to a beaten one gives nothing:
// with the badge already set his script only asks for an item and speaks), so there A's game runs that script itself.
import { bothAt, SENT_GIFT, giftSetup } from './shared-hm-tm-key-items.mjs';
import { KEY } from '../lib/emu.mjs';
import { FAMILY, K, PLACE } from '../lib/addr.mjs';
import { A, bagCount, pos, posStr, runScript, setFlag } from '../lib/game.mjs';

export const title = 'a gym leader\'s TM reaches a partner who walks off or drops while the other is still reading';
export const unlocked = true;
// a leader whose TM the talk gives, else one whose own defeat script gives it (g.defeat / g.trainer: names in symbols.lua)
const talked = SENT_GIFT?.who && SENT_GIFT.flag ? SENT_GIFT : undefined;
const beaten = talked ? undefined : PLACE.gifts?.find((g) => g.defeat && Number.isInteger(K[g.defeat]) && Number.isInteger(K[g.trainer]));
const GIFT = talked ?? (beaten && { ...beaten, go: K[beaten.defeat], flag: K.TRAINER_FLAGS_START + K[beaten.trainer] });
export const skip = () => (GIFT ? undefined : 'this game has no gym leader gift written down for the bench: not tested here');

export default async function (t, states) {
  const g = GIFT;
  if (g.go) t.note(`invented setup: A's game runs ${g.who}'s own defeat script, as the battle's end would`);
  const cases = {
    walks: async (d) => { await d.walk(d.B, 'DOWN', 20).catch(() => {}); await d.step(200); },
    drops: async (d) => { d.net.down(d.B); await d.step(400); },
  };
  for (const [name, leave] of Object.entries(cases)) {
    if (process.env.COOP_CASE && process.env.COOP_CASE !== name) continue;
    // the gym's own trainers are beaten too, so the partner can walk out
    const before = async (x) => { await giftSetup(g)(x); for (const e of [x.A, x.B]) for (const id of FAMILY === 'frlg' ? [142] : [320, 321, 571]) await setFlag(e, K.TRAINER_FLAGS_START + id); };
    const d = await bothAt(states, g.group, g.map, g.a, g.b, before);
    try {
      const from = d.A.logs.length;
      if (g.go) {
        await d.A.lua(`local mb = require("lib.mailbox"); coop.client.box:send({ cmd = mb.CMD.SCENE, go = ${g.go} })`);
        await d.step(40);
      } else {
        await d.A.keys(KEY[g.face]); await d.step(4); await d.A.keys(0); await d.step(16);
        await d.A.keys(KEY.A); await d.step(4); await d.A.keys(0); await d.step(40);
      }
      const busy = (await d.A.r8(A.sGlobalScriptContextStatus)) !== 2;
      const before = await bagCount(d.A, g.item);
      await leave(d);
      await runScript(d, d.A);
      if (name === 'drops') { d.net.up(d.B); await d.step(900); }
      for (let i = 0; i < 12; i++) { await d.B.keys(KEY.A); await d.step(4); await d.B.keys(0); await d.step(30); } // notices on the partner's screen
      const got = await d.until(async () => (await bagCount(d.B, g.item)) === 1, { max: 1500 });
      await d.step(120);
      const n = [await bagCount(d.A, g.item), await bagCount(d.B, g.item)];
      // FireRed's leaders speak first and give after; Emerald's give first, so there the partner is still around at the give
      const early = FAMILY === 'frlg' && before !== 0;
      t.check(`(${name}) ${g.who}'s TM is in both bags, once`, busy && !early && n[0] === 1 && n[1] === 1 && got >= 0,
        `talking ${busy}, A had ${before}, B ${posStr(await pos(d.B))}; A ${n[0]} B ${n[1]}; ${d.A.logs.slice(from).filter((l) => /deliver/.test(l)).join(' / ') || 'no delivery line'}`);
    } finally { await d.close(); }
  }
}
