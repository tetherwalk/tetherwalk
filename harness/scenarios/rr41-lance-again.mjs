// SPDX-License-Identifier: GPL-3.0-or-later

// rr41-lance-again: in Radical Red, Lance's room fights one of two trainer rows (86 or 87, drawn at random) with a battle that
// never looks at the trainer's mark. In the second League both rows are already marked, and Lance has to be fought all the same:
// by both players, against him alone, not skipped as "beaten together with his pair".
// Invented memory setup (it does not exist in the game): a test warp in front of Lance, the two rows' marks written as set, one
// level 100 Pokemon per player (only Swift), and during the battle his Pokemon on the field held at 1 HP and the players' at full HP,
// so that it ends quickly.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, MON, pos, posStr, inOverworld, giveOwn, warpVia, flag, setFlag, setVar } from '../lib/game.mjs';
import { K, REC } from '../lib/addr.mjs';

export const title = 'Radical Red: Lance is fought by the pair again in the second League, with his marks already set';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Pokémon Radical Red 4.1 only (COOP_BENCH_UNLOCK=rr41); the active ROM is ${REC.id}`;
  return undefined;
}

const LANCE = [86, 87], ROOM = { group: 1, map: 78, a: [6, 9], b: [7, 9] };
const SCENE_VAR = 0x68, SCENE = 4; // the League's progress, as far as Lance's room
const BEATEN = 0x4BB; // the story flag his script sets after the battle
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
const last = (e) => e.lua('local r = coop.client.last_pair; return r and tostring(r.outcome) or "nil"');
// the field's four battlers: ours 0 and 2 back to full HP, his 1 and 3 at 1 HP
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
    for (const e of [d.A, d.B]) {
      await setVar(e, SCENE_VAR, SCENE);
      for (const id of LANCE) await setFlag(e, K.TRAINER_FLAGS_START + id);
    }
    await warpVia(d.B, ROOM.group, ROOM.map, ROOM.b[0], ROOM.b[1], { adv: (n) => d.step(n) });
    await warpVia(d.A, ROOM.group, ROOM.map, ROOM.a[0], ROOM.a[1], { adv: (n) => d.step(n) });
    await d.step(200);

    const fromA = d.A.logs.length;
    for (let i = 0; i < 120 && !d.A.hasLog(/trainer battle \d+/, fromA); i++) {
      if (i < 3) await d.A.press(KEY.UP, 4, 4);
      await d.A.press(KEY.A, 4, 4);
      await d.step(14);
    }
    t.check('with his marks set, Lance is battled by the pair, alone with his party',
      d.A.hasLog(new RegExp(`trainer battle (${LANCE.join('|')}): pair battle with 0 \\(alone\\)`), fromA),
      `${posStr(await pos(d.A))} ${d.A.logs.slice(fromA).filter((l) => /trainer battle/.test(l)).join(' | ') || 'no log'}`);
    await d.until(async () => (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', { max: 1200 });
    const both = [await pairState(d.A), await pairState(d.B)];
    t.check('both games are in the battle', both.join() === 'battle,battle', `${both}`);
    if (both.join() !== 'battle,battle') return;
    const party = async () => { const b = await d.A.rr(A.gEnemyParty, 6 * MON.bytes); return [0, 1, 2, 3, 4, 5].map((i) => b[i * MON.bytes + MON.level]); };
    await d.until(async () => (await party()).every((l) => l > 0), { max: 1200 });
    const levels = await party();
    t.check('his six Pokemon are in the battle', levels.every((l) => l > 0), levels.join(' '));

    let n = 0;
    for (; n < 2500; n++) {
      const fa = await free(d.A), fb = await free(d.B);
      if ((await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil' && (await flag(d.A, BEATEN)) === 1) break;
      for (const e of [d.A, d.B]) if ((await pairState(e)) === 'battle') await rig(e);
      if (!fa) await d.A.keys(KEY.A);
      if (!fb) await d.B.keys(KEY.A);
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    const r = [await last(d.A), await last(d.B)];
    t.check('they win and his script goes on past the battle', r.join() === '1,1' && (await flag(d.A, BEATEN)) === 1,
      `outcomes ${r}, flag ${await flag(d.A, BEATEN)} after ${n} presses${r.join() === '1,1' ? '' : '; ' + await d.diag()}`);
  } finally { await d.close(); }
}
