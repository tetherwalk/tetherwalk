// SPDX-License-Identifier: GPL-3.0-or-later

// rr41-gym-second-team: in Radical Red, Misty's second team (trainer row 48) is the optional battle after her badge. Meeting the
// Cerulean gym's Diana (150) as a pair must not bring that row in: its mark would be set and the optional battle would be gone.
// Invented memory setup (it does not exist in the game): a test warp beside Diana, one level 100 Pokemon per player (only Swift),
// and during the battle the foes on the field held at 1 HP and the players' at full HP, so that it ends quickly.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, pos, posStr, inOverworld, giveOwn, warpVia, flag, flagSet } from '../lib/game.mjs';
import { K, REC } from '../lib/addr.mjs';

export const title = 'Radical Red: meeting a gym trainer as a pair leaves the leader\'s second team to be fought';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Pokémon Radical Red 4.1 only (COOP_BENCH_UNLOCK=rr41); the active ROM is ${REC.id}`;
  return undefined;
}

const DIANA = 150, LUIS = 234, SECOND = 48, GYM = { group: 7, map: 5, a: [5, 7], b: [8, 8] };
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
// the field's four battlers: ours 0 and 2 back to full HP, hers 1 and 3 at 1 HP
const rig = async (e) => {
  for (let b = 0; b < 4; b++) {
    const at = A.gBattleMons + b * BM.bytes, hp = await e.r16(at + BM.hp), max = await e.r16(at + BM.maxHp);
    const want = b % 2 ? 1 : max;
    if (hp > 0 && max > 0 && hp !== want) await e.w16(at + BM.hp, want);
  }
};
const free = async (e) => (await inOverworld(e)) && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const strong = { level: 100, exp: 1000000, hp: 999, stat: 999, moves: [[129, 20]] };
    await giveOwn(d.A, { ...strong, species: 3 });
    await giveOwn(d.B, { ...strong, species: 9 });
    await warpVia(d.B, GYM.group, GYM.map, GYM.b[0], GYM.b[1], { adv: (n) => d.step(n) });
    await warpVia(d.A, GYM.group, GYM.map, GYM.a[0], GYM.a[1], { adv: (n) => d.step(n) });
    await d.step(120);
    const fromA = d.A.logs.length;
    for (let i = 0; i < 90 && !d.A.hasLog(/trainer battle \d+: pair/, fromA); i++) {
      if (i % 3 === 0) await d.A.press(KEY.LEFT, 4, 4);
      await d.A.press(KEY.A, 4, 4); await d.step(14);
    }
    t.check('Diana battles the two beside the gym\'s other trainer, not beside Misty\'s second team', d.A.hasLog(new RegExp(`trainer battle ${DIANA}: pair battle with ${LUIS}`), fromA),
      `${posStr(await pos(d.A))} ${d.A.logs.slice(fromA).filter((l) => /trainer battle/.test(l)).join(' | ') || 'no log'}`);
    let n = 0;
    for (; n < 2500; n++) {
      const fa = await free(d.A), fb = await free(d.B);
      if (fa && fb && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') break;
      for (const e of [d.A, d.B]) if ((await pairState(e)) === 'battle') await rig(e);
      if (!fa) await d.A.keys(KEY.A);
      if (!fb) await d.B.keys(KEY.A);
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    await d.step(120);
    t.check('they win and Diana ends up defeated in both games', (await flag(d.A, K.TRAINER_FLAGS_START + DIANA)) === 1 &&
      (await flagSet(d, d.B, K.TRAINER_FLAGS_START + DIANA)) === 1, `after ${n} presses`);
    const second = [await flag(d.A, K.TRAINER_FLAGS_START + SECOND), await flag(d.B, K.TRAINER_FLAGS_START + SECOND)];
    t.check('Misty\'s second team is not marked in either game', second.join() === '0,0', `${second}`);
  } finally { await d.close(); }
}
