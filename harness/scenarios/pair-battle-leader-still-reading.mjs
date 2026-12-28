// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-leader-still-reading: a Gym Leader is beaten together and the player who talked stands still, for longer than any limit of
// this mod, on the words that follow the battle (the badge, the TM). The Leader is not battled again by the partner meanwhile: a talk is
// refused with the "is talking to this person" notice, before and after the partner left the gym and came back, no money changes and
// the partner can walk away. Once the first one reads to the end both have the Leader beaten and the badge.
// Invented memory setup: both warped into the gym, one strong Pokemon each.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, givePokemon, giveOwn, inOverworld, warpVia, flag, pos, posStr } from '../lib/game.mjs';
import { K, PLACE, flagId } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = 'a Leader beaten together is not battled again while the partner still reads the words after the battle';
export const unlocked = true;

const G = PLACE.gym ?? PLACE.big;
const LEADER = G && (G.leader ?? G.id), MARK = K.TRAINER_FLAGS_START + LEADER;
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
const money = (e) => e.lua('return tostring(coop.client.save:money())').then(Number);
const facing = async (e) => (await e.r8(A.gObjectEvents + (await e.r8(A.gPlayerAvatar + 5)) * 0x24 + 0x18)) & 15;

export default async function (t, states) {
  if (!G) { t.note(`not on this game yet: ${PLACE.gymWhy}`); return; }
  const BADGE = flagId('FLAG_BADGE01_GET');
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const has = async () => {
    const o = [];
    for (const e of [d.A, d.B]) o.push(`${await flag(e, MARK)}/${await flag(e, BADGE)}`);
    return o.join(' ');
  };
  const idle = async (e) => (await pairState(e)) === 'nil' && (await inOverworld(e));
  const quiet = async (e) => (await idle(e)) && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
  const press = async (who) => { for (const e of who) await e.keys(KEY.A); await d.step(4); for (const e of who) await e.keys(0); };
  const adv = { adv: (n) => d.step(n) };
  const face = async (e, dir, want) => { for (let i = 0; i < 10 && (await facing(e)) !== want; i++) { await e.press(KEY[dir], 2, 2); await d.step(20); } };
  let from = 0;
  const battles = () => d.B.logs.slice(from).filter((l) => /trainer battle \d+: (pair battle|the original)/.test(l));
  const told = (since) => d.B.logs.slice(since).some((l) => /talking to this person/.test(l));
  // B, beside the Leader, talks to them for a while. A battle that begins is left there: nothing is pressed any more
  const talk = async () => {
    const since = d.B.logs.length;
    await face(d.B, 'RIGHT', 4);
    for (let i = 0; i < 40 && !battles().length && (await idle(d.B)); i++) { await press([d.B]); await d.step(16); }
    // the words of the last talk are closed with the B button, which begins no other
    let free = -1;
    for (let i = 0; i < 60 && free < 0 && !battles().length; i++) { if (await quiet(d.B)) free = i; else { await d.B.press(KEY.B, 4, 4); await d.step(16); } }
    return { ok: free >= 0 && !battles().length, told: told(since),
      say: `B free after ${free} presses; ${battles().join(' | ') || 'no battle'}; ${d.B.logs.slice(since).filter((l) => /npc:|trainer battle|talking to/.test(l)).slice(0, 4).join(' | ')}; ${posStr(await pos(d.B))}` };
  };
  try {
    await d.connect();
    const [S1, , S3] = PLACE.gym?.species ?? [277, 280, 283];
    const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: PLACE.gym ? [[57, 15]] : [[33, 35]], ...G.strong };
    const give = PLACE.gym ? givePokemon : giveOwn, one = PLACE.gym ? { slot: 0, count: 1 } : {};
    await give(d.A, { ...strong, ...one, species: S1 });
    await give(d.B, { ...strong, ...one, species: S3 });
    const out = await pos(d.B);
    await warpVia(d.A, G.group, G.map, G.a[0], G.a[1], adv);
    await warpVia(d.B, G.group, G.map, G.b[0], G.b[1], adv);
    await d.step(60);
    await face(d.A, 'UP', 2);
    for (let i = 0; i < 120 && (await pairState(d.A)) === 'nil'; i++) { await press([d.A]); await d.step(14); }
    t.check('the pair battle against the Leader begins',
      (await d.until(async () => (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', { max: 1800 })) >= 0, await d.diag());
    for (let i = 0; i < 6000 && !((await idle(d.A)) && (await idle(d.B))); i++) {
      const who = [];
      for (const e of [d.A, d.B]) if (!(await idle(e))) who.push(e);
      await press(who); await d.step(4);
    }
    const won = await d.B.lua('local r = coop.client.last_pair; return tostring(r and r.outcome)');
    t.check('won, and the words after it are on A\'s screen', won === '1' && !(await quiet(d.A)), `result ${won}; Leader/badge A, B: ${await has()}`);

    // A presses nothing from here on: 50 s, past the 10 s a word may take on the way
    const cash = await money(d.B);
    from = d.B.logs.length;
    await d.step(3000);
    const early = await has();
    t.note(`A still reads; Leader/badge A, B: ${early}`);
    await d.walk(d.B, 'LEFT', 1); await d.walk(d.B, 'UP', 2); // from behind A to the Leader's side
    let at = await pos(d.B);
    if (at.x !== G.a[0] - 1 || at.y !== G.a[1] - 1) at = await teleport(d, d.B, G.group, G.map, G.a[0] - 1, G.a[1] - 1); // rocks in the way (Pewter)
    t.check('B stands beside the Leader', at.x === G.a[0] - 1 && at.y === G.a[1] - 1, posStr(at));
    const first = await talk();
    // where the badge is given before the words (FireRed), B's Leader is already beaten and just speaks
    const knows = (await flag(d.B, MARK)) === 1;
    t.check('B talks to the Leader: no second battle', first.ok && (knows || first.told), first.say);
    if (first.ok) {
      await teleport(d, d.B, out.group, out.map, out.x, out.y);
      await d.step(60);
      await teleport(d, d.B, G.group, G.map, G.a[0] - 1, G.a[1] - 1);
      await d.step(4000); // past the minute a talk told once is held for
      const second = await talk();
      t.check('B left the gym and came back: no second battle either', second.ok && (knows || second.told), second.say);
      const p = await pos(d.B), q = await d.walk(d.B, 'DOWN', 1);
      t.check('B can walk away, and no money changed', (p.x !== q.x || p.y !== q.y) && (await money(d.B)) === cash, `${posStr(p)} -> ${posStr(q)}; ${cash} -> ${await money(d.B)}`);
      for (let i = 0; i < 1500 && !(await quiet(d.A)); i++) { await press([d.A]); await d.step(12); }
      await d.step(240);
      t.check('A reads to the end: both have the Leader beaten and the badge', (await has()) === '1/1 1/1', `Leader/badge A, B: ${await has()}`);
    }
  } finally { await d.close(); }
}
