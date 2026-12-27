// SPDX-License-Identifier: GPL-3.0-or-later

// room-cut-trainer: a pair trainer battle in a room, B's network gone for ten seconds in the middle of it (at a turn). The battle
// is cancelled in both with nobody defeated, team and money as before; B returns by itself, the battle starts again and is won.
// Meant to run with COOP_TLS=1 (the room over TLS, as an online one) at COOP_NET 0, 80/30 and 150/60. pair-battle-drop checks the
// same cut at five moments, on Emerald only; this one runs on every game with a route pair (PLACE.pair).
// Invented memory setup, as pair-battle-drop: one strong Pokemon per player (only Surf); A walks into the first trainer's sight.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, inOverworld, givePokemon, flag, PLAYER_PARTY, PLAYER_PARTY_COUNT, MON } from '../lib/game.mjs';
import { sym, PLACE } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { money } from './wild-pair-battle.mjs';
import { pairState, inMain, ACTION_CURSOR } from './pair-battle-switches.mjs';
import { cut, gone, restore, back, free, freeOrPaused, transport } from '../lib/roomcut.mjs';

export const title = 'room: a pair trainer battle, ten seconds without B in the middle of it, the return and the win';
export const unlocked = true;

const CALVIN = PLACE.pair.a, RICK = PLACE.pair.b, SIGHT = PLACE.pair.sight?.walk ?? PLACE.trainer.sight, IN = SIGHT[SIGHT.length - 1][0];
const TFLAG = 0x500, TURN = sym('HandleTurnActionSelectionState'), MAIN_FUNC = sym('gBattleMainFunc');
const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, PLACE.autoHeal ? 15 + Math.floor(15 * 60 / 100) : 15]], ...PLACE.pair.strong };
const snap = async (e) => ({ party: (await e.rr(PLAYER_PARTY, 6 * MON.bytes)).toString('hex'), count: await e.r8(PLAYER_PARTY_COUNT), money: await money(e),
  first: await flag(e, TFLAG + CALVIN), second: await flag(e, TFLAG + RICK) });
const differs = (a, b) => Object.keys(a).filter((k) => a[k] !== b[k]).join(', ') || 'same';
const atTurn = async (e) => ((await e.r32(MAIN_FUNC)) & ~1) === TURN;
const over = async (d) => (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil' && (await freeOrPaused(d.A)) && (await freeOrPaused(d.B));
// In the world nothing is pressed: A is still under the trainer and would talk to him again.
async function settle(d, max = 600) {
  for (let i = 0; i < max; i++) {
    if (await over(d)) return i;
    for (const e of [d.A, d.B]) if (!(await inOverworld(e))) await e.keys(KEY.A);
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  return -1;
}
async function fight(d, max = PLACE.pair.rounds ?? 900) {
  for (let n = 0; n < max; n++) {
    if (await over(d)) return n;
    for (const e of [d.A, d.B]) if (!(await free(e))) {
      const main = await inMain(e), cur = await e.r8(ACTION_CURSOR + (e === d.A ? 0 : 2));
      await e.keys(main && cur === 1 ? KEY.LEFT : KEY.A);
    }
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  return -1;
}
// A presses until the pair battle's line is in its log after `from`, then both reach the turn choice
async function starts(d, from) {
  const line = new RegExp(`trainer battle ${CALVIN}: pair battle with ${RICK}`);
  for (let i = 0; i < 60 && !d.A.hasLog(line, from); i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
  if (!d.A.hasLog(line, from)) return false;
  for (let i = 0; i < 400; i++) {
    if ((await pairState(d.A)) === 'battle' && (await atTurn(d.A))) { await d.step(90); return (await pairState(d.B)) === 'battle'; }
    for (const e of [d.A, d.B]) if (!(await inOverworld(e))) await e.keys(KEY.A);
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(20);
  }
  return false;
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    transport(t, d);
    await d.connect();
    if (PLACE.pair.sight) { await teleport(d, d.B, ...PLACE.pair.sight.b); await teleport(d, d.A, ...PLACE.pair.sight.at); }
    const [S1, , S3] = PLACE.gym?.species ?? [277, 280, 283];
    await givePokemon(d.A, { ...strong, species: S1 });
    await givePokemon(d.B, { ...strong, species: S3 });
    await d.step(30);
    const s0 = [await snap(d.A), await snap(d.B)];
    let from = d.A.logs.length;
    for (const [dir, n] of SIGHT) await d.walk(d.A, dir, n);
    const up = await starts(d, from);
    t.check('the trainer sees A: a pair battle in both games, at the turn choice', up, up ? '' : await d.diag());

    await cut(d);
    const told = await gone(d);
    await restore(d);
    const ended = await settle(d);
    const s1 = [await snap(d.A), await snap(d.B)];
    t.check('cut: A hears of it and the battle is cancelled in both, both free', told >= 0 && ended >= 0, `A told after ${told} frames; ${ended} rounds; ${ended < 0 ? await d.diag() : ''}`);
    t.check('cut: team, money and both trainers are as before the battle', differs(s0[0], s1[0]) === 'same' && differs(s0[1], s1[1]) === 'same', `A ${differs(s0[0], s1[0])}; B ${differs(s0[1], s1[1])}`);
    const again = await back(d);
    t.check('return: B is back by itself and both stay together', again >= 0, `${again}; handshakes ${d.tls?.stats.handshakes ?? '-'}`);

    // the trainer may have seen A already while B returned: then the battle line is there and A must not walk
    const seen = new RegExp(`trainer battle ${CALVIN}: pair battle with ${RICK}`);
    if (!d.A.hasLog(seen, from = d.A.logs.length) && (await pairState(d.A)) === 'nil') await d.walk(d.A, IN, 1);
    const up2 = await starts(d, from);
    t.check('after the return the battle starts again in both games', up2, up2 ? '' : await d.diag());
    const rounds = await fight(d);
    const s2 = [await snap(d.A), await snap(d.B)];
    t.check('and it is won: both trainers defeated in both games, both free', rounds >= 0 && s2.every((s) => s.first && s.second),
      `${rounds} rounds; A ${s2[0].first}/${s2[0].second} money ${s0[0].money}->${s2[0].money}, B ${s2[1].first}/${s2[1].second} money ${s0[1].money}->${s2[1].money}; ${rounds < 0 ? await d.diag() : ''}`);
  } finally { await d.close(); }
}
