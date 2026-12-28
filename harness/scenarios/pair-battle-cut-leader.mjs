// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-cut-leader: the first Gym Leader's pair battle is won and B's connection dies as the battle closes: B is back in the
// world, the end of the cable never reaches A, and A's battle is cut. Nobody has the badge, so in no game may the Leader stay beaten,
// not after both are together again either; and the Leader, battled again, gives the badge to both.
// Invented memory setup: both warped into the gym, one strong Pokemon each (givePokemon).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, givePokemon, inOverworld, warpVia, flag } from '../lib/game.mjs';
import { K, PLACE, flagId } from '../lib/addr.mjs';

export const title = 'a Leader battle cut as it ends leaves nobody with the Leader beaten and no badge';
export const unlocked = true;

const G = PLACE.gym, CLOSE = /"ff5f/; // the cable's closing command in a "vl" message: its first two bytes, in hex
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
const last = (e) => e.lua('local r = coop.client.last_pair; return r and string.format("%s %s", tostring(r.outcome), tostring(r.aborted)) or "nil"');

export default async function (t, states) {
  if (!G) { t.note(`not on this game yet: ${PLACE.gymWhy}`); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const MARK = K.TRAINER_FLAGS_START + G.leader, BADGE = flagId('FLAG_BADGE01_GET');
  const has = async () => {
    const o = [];
    for (const e of [d.A, d.B]) o.push(`${await flag(e, MARK)}/${await flag(e, BADGE)}`);
    return o.join(' ');
  };
  const idle = async (e) => (await pairState(e)) === 'nil' && (await inOverworld(e));
  const quiet = async (e) => (await idle(e)) && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
  const press = async (who) => { for (const e of who) await e.keys(KEY.A); await d.step(4); for (const e of who) await e.keys(0); };
  const talk = async () => {
    await d.A.press(KEY[G.face ?? 'UP'], 4, 10);
    for (let i = 0; i < 120 && (await pairState(d.A)) === 'nil'; i++) { await press([d.A]); await d.step(14); }
    return (await d.until(async () => (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', { max: 1800 })) >= 0;
  };
  try {
    await d.connect();
    const [S1, , S3] = G.species ?? [277, 280, 283];
    const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]], slot: 0, count: 1 };
    await givePokemon(d.A, { ...strong, species: S1 });
    await givePokemon(d.B, { ...strong, species: S3 });
    await warpVia(d.A, G.group, G.map, G.a[0], G.a[1], { adv: (n) => d.step(n) });
    await warpVia(d.B, G.group, G.map, G.b[0], G.b[1], { adv: (n) => d.step(n) });
    await d.step(60);
    t.check('the pair battle against the Leader begins', await talk(), await d.diag());

    let armed = false, back = false;
    for (let i = 0; i < 6000 && !back; i++) {
      if (!armed && (await pairState(d.B)) === 'battle' && (await d.B.r8(A.gBattleOutcome)) === 1) { d.net.trap(d.B, 'up', CLOSE); armed = true; }
      back = armed && (await inOverworld(d.B));
      if (!back) { await press([d.A, d.B]); await d.step(4); }
    }
    t.check('won: B is back in the world and A is still in the battle', back && !(await inOverworld(d.A)),
      `outcome in B seen ${armed}; A ${await pairState(d.A)}, B ${await pairState(d.B)}; ${await d.diag()}`);
    d.net.cut(d.B);
    const out = await d.until(async () => (await idle(d.A)) && (await idle(d.B)), { max: 1800 });
    t.check("A's battle is cut, B's was won", out >= 0 && !(await last(d.A)).startsWith('1 ') && (await last(d.B)).startsWith('1 '), `A ${await last(d.A)} | B ${await last(d.B)}`);
    t.check('apart: nobody has the Leader beaten', (await has()) === '0/0 0/0', `Leader/badge A, B: ${await has()}`);
    const together = await d.until(() => d.A.lua('return tostring(coop.client.partner_present)').then((x) => x === 'true'), { max: 3600 });
    await d.step(300);
    t.check('together again: neither has', together >= 0 && (await has()) === '0/0 0/0', `Leader/badge A, B: ${await has()}`);

    t.check('the Leader can be battled again', await talk(), await d.diag());
    for (let i = 0; i < 6000 && !((await quiet(d.A)) && (await idle(d.B))); i++) {
      const who = [];
      if (!(await quiet(d.A))) who.push(d.A);
      if (!(await idle(d.B))) who.push(d.B);
      await press(who); await d.step(8);
    }
    await d.step(180);
    t.check('and gives the badge to both', (await has()) === '1/1 1/1', `Leader/badge A, B: ${await has()}`);
  } finally { await d.close(); }
}
