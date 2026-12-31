// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-drop-way-back: B drops in the few frames between the end of a pair battle and the map in A, the player who talked to
// the trainer. A's game has marked the trainer as beaten already, so the battle stands: cancelled there, the trainer stayed beaten and
// a gym leader never gave the badge. The loss is told to A's client at that exact frame, as the server's word would.
// Invented memory setup: each player's Pokemon (givePokemon).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A as AD, givePokemon, flag, inOverworld } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { msgAny } from '../lib/msg.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = 'a partner who drops while the won pair battle goes back to the map cancels nothing';

const TFLAG = 0x500, SIGHT = PLACE.pair.sight?.walk ?? PLACE.trainer.sight;
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
const money = (e) => e.lua('return tostring(coop.client.save:money())').then(Number);

export default async function (t, states) {
  t.note('invented setup: level 50 Pokemon (HP 200, stats 300, only Surf) per player; A walks into the first trainer of the route pair');
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    if (PLACE.pair.sight) { await teleport(d, d.B, ...PLACE.pair.sight.b); await teleport(d, d.A, ...PLACE.pair.sight.at); }
    const [S1, , S3] = PLACE.gym?.species ?? [277, 280, 283];
    const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]], slot: 0, count: 1, ...PLACE.pair.strong };
    await givePokemon(d.A, { ...strong, species: S1 });
    await givePokemon(d.B, { ...strong, species: S3 });
    await d.step(30);
    const before = await money(d.A);
    for (const [dir, n] of SIGHT) await d.walk(d.A, dir, n);
    for (let i = 0; i < 60 && (await pairState(d.A)) === 'nil'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    const fought = async () => ((await d.A.r8(AD.gMain + 0x439)) & 2) !== 0; // gMain.inBattle
    let began = false, left = false;
    for (let i = 0; i < (PLACE.pair.rounds ?? 900) && !left; i++) {
      began ||= await fought();
      const over = began && (await d.A.r8(AD.gBattleOutcome)) === 1;
      for (const e of [d.A, d.B]) if ((await pairState(e)) !== 'nil' || !(await inOverworld(e))) await e.keys(KEY.A);
      for (let f = 0; f < 18 && !left; f++) {
        if (f === 4) { await d.A.keys(0); await d.B.keys(0); }
        await d.step(1);
        if (over || (began && f % 6 === 0)) left = !(await fought()) && (await pairState(d.A)) === 'battle' && !(await inOverworld(d.A));
      }
    }
    await d.A.keys(0); await d.B.keys(0);
    t.check('A has left the battle and is not on the map yet', left, `A ${await pairState(d.A)}, B ${await pairState(d.B)}; ${await d.diag()}`);
    const from = d.A.logs.length;
    await d.A.lua('coop.client:_pair_lost("the partner has disconnected")');
    d.net.cut(d.B); await d.B.lua('coop.client.link = nil');
    await d.step(120);
    const done = await d.until(async () => (await pairState(d.A)) === 'nil', { max: 900 });
    const result = await d.A.lua('local r = coop.client.last_pair; return r and string.format("%d %s", r.outcome, tostring(r.aborted)) or "nil"');
    const won = await flag(d.A, TFLAG + PLACE.pair.a), after = await money(d.A);
    t.check('A keeps the won battle (trainer defeated, prize)', done >= 0 && result.startsWith('1 ') && won === 1 && after > before, `A ${result}, flag ${won}, money ${before}->${after}`);
    const said = d.A.logs.slice(from).find((l) => msgAny(['note.pair_cancelled', 'note.pair_cancelled_lost', 'note.pair_cancelled_silent']).test(l) || /pair battle cancelled: /.test(l));
    t.check('and A is not told that the battle was cancelled', !said, `${said}`);
  } finally { await d.close(); }
}
