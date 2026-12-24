// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-drop-after-end: B drops once a pair battle is over in A, while A, back in the field, still waits for the party B
// fought with. The result stands, so A is not told that the battle was cancelled. B's party message is trapped on its way out
// so that the wait stays open. Invented memory setup: each player's Pokemon (givePokemon).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { givePokemon, flag, inOverworld } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { msgAny } from '../lib/msg.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = 'a partner who drops after the pair battle ended cancels nothing';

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
    d.net.trap(d.B, 'up', /"pm"/);
    for (let i = 0; i < 60 && (await pairState(d.A)) === 'nil'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    let waiting = false;
    for (let i = 0; i < (PLACE.pair.rounds ?? 900) && !waiting; i++) {
      waiting = (await pairState(d.A)) === 'merge';
      if (waiting) break;
      // A is left alone once it is back in the field: it would talk to the trainer again
      for (const e of [d.A, d.B]) if ((await pairState(e)) !== 'nil' || !(await inOverworld(e))) await e.keys(KEY.A);
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    t.check("A is out of the battle and waits for B's party", waiting, `A ${await pairState(d.A)}, B ${await pairState(d.B)}; ${await d.diag()}`);
    const from = d.A.logs.length;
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
