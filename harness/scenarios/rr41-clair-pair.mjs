// SPDX-License-Identifier: GPL-3.0-or-later

// rr41-clair-pair: Radical Red's eighth gym leader is Clair (trainer 74), not FireRed's Giovanni. A and B fight her as a pair: she
// comes alone with her full party, like the other seven (not beside her own one-Pokemon row 38, which a later event fights), and
// winning gives the eighth badge in both games, marks her beaten, and completes the eight leaders of both run records.
// Invented memory setup (it does not exist in the game): a test warp into Viridian City's gym, one level 100 Pokemon per player
// (only Swift), the seven earlier leaders already written as beaten as a pair in both run records, and during the battle her
// Pokemon on the field held at 1 HP and the players' at full HP, so that it ends quickly.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, MON, pos, posStr, inOverworld, giveOwn, warpVia, flag, flagSet } from '../lib/game.mjs';
import { K, REC } from '../lib/addr.mjs';

export const title = 'Radical Red: the pair battle against Clair is a gym leader\'s, and counts as the eighth';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Pokémon Radical Red 4.1 only (COOP_BENCH_UNLOCK=rr41); the active ROM is ${REC.id}`;
  return undefined;
}

const CLAIR = 74, MATE = 38, GYM = { group: 5, map: 1, a: [17, 11], b: [17, 12] };
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
const last = (e) => e.lua('local r = coop.client.last_pair; return r and tostring(r.outcome) or "nil"');
const marks = (e) => e.lua('local L = require("lib.achieve").ledger(coop.client.env.mem); return L and tostring(L.leaders)');
const eighth = (e) => e.lua('return tostring(coop.client:_x_names():leader_name(8))');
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
    const strong = { level: 100, exp: 1000000, hp: 999, stat: 999, moves: [[129, 20]] }; // Swift: hits both foes, never misses
    await giveOwn(d.A, { ...strong, species: 3 });
    await giveOwn(d.B, { ...strong, species: 9 });
    await warpVia(d.B, GYM.group, GYM.map, GYM.b[0], GYM.b[1], { adv: (n) => d.step(n) });
    await warpVia(d.A, GYM.group, GYM.map, GYM.a[0], GYM.a[1], { adv: (n) => d.step(n) });
    await d.step(120);
    for (const e of [d.A, d.B]) await e.lua('local R = require("lib.runrec"); for i = 0, 6 do R.set_leaders(coop.client.save, i) end; return "ok"');
    const before = [await marks(d.A), await marks(d.B)];
    t.check('setup: seven leaders written as beaten as a pair, the eighth not', before.join() === '127,127', `run records ${before}`);
    t.check('the eighth gym leader\'s name the mod shows is Clair\'s', (await eighth(d.A)) === 'Clair', `${await eighth(d.A)}`);

    const fromA = d.A.logs.length;
    const facing = async () => (await d.A.r8(A.gObjectEvents + (await d.A.r8(A.gPlayerAvatar + 5)) * 0x24 + 0x18)) & 15;
    for (let i = 0; i < 10; i++) { await d.A.press(KEY.UP, 4, 4); await d.step(20); if ((await facing()) === 2) break; }
    for (let i = 0; i < 90 && !d.A.hasLog(/trainer battle \d+: pair/, fromA); i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    t.check('Clair battles the two alone, with her full party', d.A.hasLog(new RegExp(`trainer battle ${CLAIR}: pair battle with 0 \\(alone\\)`), fromA),
      `${posStr(await pos(d.A))} ${d.A.logs.slice(fromA).filter((l) => /trainer battle/.test(l)).join(' | ') || 'no log'}`);
    await d.until(async () => (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', { max: 1200 });
    const party = async () => { const b = await d.A.rr(A.gEnemyParty, 6 * MON.bytes); return [0, 1, 2, 3, 4, 5].map((i) => b[i * MON.bytes + MON.level]); };
    await d.until(async () => (await party()).every((l) => l > 0), { max: 1200 });
    const levels = await party();
    t.check('her six Pokemon are in the battle, at her levels (80 and 81)', levels.every((l) => l === 80 || l === 81), levels.join(' '));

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
    const r = [await last(d.A), await last(d.B)];
    t.check('they win and Clair ends up defeated in both games', r.join() === '1,1' && (await flag(d.A, K.TRAINER_FLAGS_START + CLAIR)) === 1 &&
      (await flagSet(d, d.B, K.TRAINER_FLAGS_START + CLAIR)) === 1, `outcomes ${r} after ${n} presses${r.join() === '1,1' ? '' : '; ' + await d.diag()}`);
    t.check('the eighth badge is in both games', (await flag(d.A, K.BADGE1_FLAG + 7)) === 1 && (await d.until(async () => (await flag(d.B, K.BADGE1_FLAG + 7)) === 1, { max: 300 })) >= 0);
    const mate = [await flag(d.A, K.TRAINER_FLAGS_START + MATE), await flag(d.B, K.TRAINER_FLAGS_START + MATE)];
    t.check('her later event\'s row (38) is not marked', mate.join() === '0,0', `${mate}`);
    const after = [await marks(d.A), await marks(d.B)];
    t.check('all eight leaders are marked as beaten together in both run records', after.join() === '255,255', `run records ${after}`);
  } finally { await d.close(); }
}
