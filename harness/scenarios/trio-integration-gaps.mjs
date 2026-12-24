// SPDX-License-Identifier: GPL-3.0-or-later

// trio-integration-gaps: the trio's integration gaps that trio-peers-core to trio-reserve-replaces-fighter leave open. Three emulator hosts in one
// trio room (seats 0, 1, 2); the helpers are trio-trainer-battle-fighters's (the pick) and trio-wild-double-battle's (the wild double), imported, not copied. Runs:
//   (1) the three pick orders trio-trainer-battle-fighters does not run (B, A, C; C, A, B; C, B, A): the first two to press fight (the queue keeps the order),
//       the third is the reserve, the fighters win and the challenged A takes the result whether it fought or sat out
//   (2) the story gate with one in a battle: C is marked busy (`bb`, invented), the trainer does not see A; the mark goes: he sees A
//   (3) the story gate with one away: C's connection drops, the gate is shut and the trainer does not see A; C rejoins: the gate opens
//   (4) a drop mid-pick with a rejoin: A has pressed, C drops, the pick is cancelled; C rejoins and a new pick runs to its battle
//   (5) the double wild for three, the third's turn: A with B in a double wild, C finds on the grass meanwhile: the original 1 v 1
//       for C (both others are busy), C's trainers wait (its gate is shut), and A and B's double is not disturbed
// Self-contained as far as the hosts go: it builds them through trio-trainer-battle-fighters's and trio-wild-double-battle's `start` (Duo and Emu).
export const unlocked = true;
import { A as SYM, pos, posStr, givePokemon, flag, inOverworld, BATTLERS_COUNT } from '../lib/game.mjs';
import { KEY } from '../lib/emu.mjs';
import { PLACE, SPECIES, sym } from '../lib/addr.mjs';
import { msgAny } from '../lib/msg.mjs';
import { start as startPick, openCard, pressAll, pairState, hasPick, queue, lua, running, route, STRONG, fight } from './trio-trainer-battle-fighters.mjs';
import { start as startWild, toGrass, settle, pairOf, mv } from './trio-wild-double-battle.mjs';
import { chooseMove, waitTurn, strong } from './pair-battle-switches.mjs';
import { encounter, runBy, RAN, DOUBLE } from './wild-pair-battle.mjs';
import { armBall, menuOf } from './wild-pair-catch-one-rule.mjs';
import { last } from './wild-pair-battle.mjs';

export const title = 'Three hosts, the integration gaps: the other pick orders, the gate with one busy or away, a drop mid-pick with a rejoin, the third\'s 1 v 1 during a double wild';

const T = PLACE.trainer;
const OPP = { LEFT: 'RIGHT', RIGHT: 'LEFT', UP: 'DOWN', DOWN: 'UP' };
const AWAY = T.sight.map(([dir, n]) => [OPP[dir], n]).reverse();
const only = (n) => !process.env.COOP_P382 || process.env.COOP_P382.split(',').includes(String(n));
const boxb = async (e, n) => Number(await e.lua(`return coop.client.box:u8("${n}")`));
const box = async (e, n) => Number(await e.lua(`return coop.client.box:u32("${n}")`));
const present = (e, s) => lua(e, `coop.client.peers[${s}].present`);
const synced = async (es) => { for (const e of es) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };
const snap = async (e) => `${posStr(await pos(e))} gate=${await boxb(e, 'GATE_CLOSED')} blocks=${await box(e, 'BLOCKED_COUNT')} kind=${await boxb(e, 'BLOCKED_KIND')} script=${(await running(e)) ? 'on' : 'off'}`;
const drop = async (d, C) => {
  await C.lua('coop.client._may_reconnect = function() return false end; return "ok"');
  d.net.cut(C);
  return d.until(async () => (await present(d.A, 2)) === 'false' && (await present(d.B, 2)) === 'false', { max: 600 });
};
const rejoin = async (d, C) => {
  await C.lua('coop.client._may_reconnect = nil; return "ok"');
  return d.until(async () => (await present(d.A, 2)) === 'true' && (await synced(d.all)), { max: 1800 });
};

// the card in the three games again: when the gate opens with A standing in the trainer's sight he sees A at once; otherwise A steps out and in
const reopen = async (d) => {
  const up = () => d.until(async () => (await hasPick(d.A)) && (await hasPick(d.B)) && (await hasPick(d.C)) && (await lua(d.A, '#coop.client:pick_view().hold')) === '3', { max: 900 });
  const r = await up();
  if (r >= 0) return r;
  await route(d, d.A, T.sight.slice(-1));
  for (let i = 0; i < 80 && !(await hasPick(d.A)); i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
  const r2 = await up();
  if (r2 >= 0) return r2;
  await route(d, d.A, AWAY); await d.step(30);
  return openCard(d);
};

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const seat = (d, e) => ['A', 'B', 'C'][d.all.indexOf(e)];

  // ---- (1) the pick orders left over: who presses first fights, A takes the result either way
  if (only(1)) for (const [n, pick] of [[1, [1, 0, 2]], [2, [2, 0, 1]], [3, [2, 1, 0]]]) {
    const d = await startPick(states, STRONG);
    try {
      const es = [d.A, d.B, d.C];
      const order = pick.map((i) => es[i]);
      const [f1, f2, res] = order;
      const open = await openCard(d);
      t.check(`(1.${n}) order ${order.map((e) => seat(d, e)).join(',')}: the card is open in the three games`, open >= 0, `${open} frames`);
      await pressAll(d, order.slice(0, 2));
      t.check(`(1.${n}) two presses start nothing: no pair battle, the queue holds ${seat(d, f1)}, ${seat(d, f2)}`,
        (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil' && (await queue(d.A)) === pick.slice(0, 2).join(','),
        `A ${await pairState(d.A)} B ${await pairState(d.B)} queue ${await queue(d.A)}`);
      await pressAll(d, [res]);
      const began = await d.until(async () => (await pairState(f1)) === 'battle' && (await pairState(f2)) === 'battle', { max: 1500 });
      t.check(`(1.${n}) the third press: ${seat(d, f1)} and ${seat(d, f2)} fight, ${seat(d, res)} is the reserve`,
        began >= 0 && (await pairState(res)) === 'nil' && (await queue(f1)) === pick.join(','), `${began} frames; reserve pair ${await pairState(res)}; queue ${await queue(f1)}`);
      const back = await fight(d, [f1, f2]);
      const got = await d.until(async () => (await flag(d.A, T.flag)) === 1, { max: 600 });
      t.check(`(1.${n}) the fighters win and are back in the world; A (${d.A === res ? 'the reserve, a stand-in' : 'a fighter'}) has the trainer defeated`, back && got >= 0, `back ${back}; flag ${await flag(d.A, T.flag)}`);
    } finally { await d.close(); }
  }

  // ---- (2) the gate with one in a battle (invented `bb`)
  if (only(2)) {
    const d = await startPick(states, STRONG);
    try {
      const { A, C } = d;
      await A.lua('coop.client:_handle({ t = "bb", on = true, with = 1, from = 2 }); return "ok"');
      await d.step(30);
      t.check('(2) C in a battle: the story gate is shut in A', (await boxb(A, 'GATE_CLOSED')) === 1, await snap(A));
      const from = A.logs.length;
      await route(d, A, T.sight); await d.step(60);
      t.check(`(2) ${T.name} does not see A (blocked, kind trainer), no pick card`, !(await running(A)) && (await boxb(A, 'BLOCKED_KIND')) === 1
        && (await box(A, 'BLOCKED_COUNT')) > 0 && !(await hasPick(A)) && A.hasLog(msgAny(['note.trainer_together', 'note.trainer_at']), from), await snap(A));
      await route(d, A, AWAY); await d.step(30);
      await A.lua('coop.client:_handle({ t = "bb", on = false, from = 2 }); return "ok"');
      await d.step(30);
      t.check('(2) the busy mark gone: the gate opens', (await boxb(A, 'GATE_CLOSED')) === 0, await snap(A));
      const open = await openCard(d);
      t.check(`(2) ${T.name} sees A again: the pick card opens in the three games`, open >= 0, `${open} frames; ${await snap(A)}; C pick ${await hasPick(C)}`);
    } finally { await d.close(); }
  }

  // ---- (3) the gate with one away (a real drop)
  if (only(3)) {
    const d = await startPick(states, STRONG);
    try {
      const { A, B, C } = d;
      const gone = await drop(d, C);
      await d.step(30);
      t.check('(3) C drops: A and B see seat 2 away and the story gate is shut', gone >= 0 && (await boxb(A, 'GATE_CLOSED')) === 1 && (await boxb(B, 'GATE_CLOSED')) === 1, `${gone} frames; ${await snap(A)}`);
      const from = A.logs.length;
      await route(d, A, T.sight); await d.step(60);
      t.check(`(3) ${T.name} does not see A (blocked, kind trainer)`, !(await running(A)) && (await boxb(A, 'BLOCKED_KIND')) === 1 && !(await hasPick(A))
        && A.hasLog(msgAny(['note.trainer_together', 'note.trainer_at']), from), await snap(A));
      await route(d, A, AWAY); await d.step(30);
      const back = await rejoin(d, C);
      await d.step(60);
      t.check('(3) C rejoins: the gate opens in all three', back >= 0 && (await boxb(A, 'GATE_CLOSED')) === 0 && (await boxb(C, 'GATE_CLOSED')) === 0, `${back} frames; ${await snap(A)}; C ${await snap(C)}`);
      const open = await reopen(d);
      t.check(`(3) ${T.name} sees A: the pick card opens in the three games`, open >= 0, `${open} frames`);
    } finally { await d.close(); }
  }

  // ---- (4) a drop mid-pick with a rejoin: cancelled, then a new pick runs
  if (only(4)) {
    const d = await startPick(states, STRONG);
    try {
      const { A, B, C } = d;
      const open = await openCard(d);
      t.check('(4) A is challenged: the card is open in the three games', open >= 0, `${open} frames`);
      await pressAll(d, [A]);
      const gone = await drop(d, C);
      const cancelled = await d.until(async () => !(await hasPick(A)) && !(await hasPick(B)), { max: 900 });
      await d.step(120);
      t.check('(4) C drops after one press: the pick is cancelled in A and B, no pair battle, the trainer undefeated',
        gone >= 0 && cancelled >= 0 && (await pairState(A)) === 'nil' && (await pairState(B)) === 'nil' && (await flag(A, T.flag)) === 0,
        `${gone}/${cancelled} frames; A ${await pairState(A)} B ${await pairState(B)} flag ${await flag(A, T.flag)}`);
      const back = await rejoin(d, C);
      await d.step(120);
      t.check('(4) C rejoins: together again, the gate open', back >= 0 && (await boxb(A, 'GATE_CLOSED')) === 0, `${back} frames; ${await snap(A)}`);
      const open2 = await reopen(d);
      t.check('(4) the trainer sees A again: a new card opens in the three games', open2 >= 0, `${open2} frames`);
      await pressAll(d, [A, B, C]);
      const began = await d.until(async () => (await pairState(A)) === 'battle' && (await pairState(B)) === 'battle', { max: 1500 });
      t.check('(4) the three press: A and B fight, C is the reserve', began >= 0 && (await pairState(C)) === 'nil', `${began} frames; C ${await pairState(C)}`);
    } finally { await d.close(); }
  }

  // ---- (5) the double wild for three, the third's turn: C's own 1 v 1 while A and B fight a double
  if (only(5)) {
    if (PLACE.wildWhy) { t.note(`(5) not on this game yet: ${PLACE.wildWhy}`); return; }
    const d = await startWild(states.littleroot);
    try {
      const { A, B, C } = d;
      const { TREECKO, MUDKIP, } = SPECIES;
      await givePokemon(A, strong(TREECKO, mv)); await givePokemon(B, strong(MUDKIP, mv)); await givePokemon(C, strong(TREECKO, mv));
      await armBall(d);
      await toGrass(d, B, -1); await toGrass(d, A, 0);
      await settle(d);
      const duo = pairOf(d, A, B);
      const legs = await encounter(duo, A);
      const turn = await waitTurn(duo, { max: 3 * 3600 });
      t.check('(5) A finds with B near: the double wild battle A with B', legs >= 0 && turn && (await pairState(A)) === 'battle' && (await pairState(B)) === 'battle',
        `legs ${legs}${turn ? '' : '; ' + await d.diag()}`);
      // C walks onto the grass next to them: its partners are in a battle, so its encounter is the original 1 v 1
      await toGrass(d, C, 1);
      await d.step(120);
      const gate0 = await boxb(C, 'GATE_CLOSED');
      const legs3 = await encounter(d, C);
      await d.step(120);
      const flags = await C.r32(SYM.gBattleTypeFlags), nb = await C.r8(BATTLERS_COUNT);
      t.check('(5) C finds meanwhile: the original 1 v 1 (one wild Pokémon, no pair battle for C), A and B still in their double',
        legs3 >= 0 && !(await inOverworld(C)) && !(flags & DOUBLE) && nb === 2 && (await pairState(C)) === 'nil'
        && (await pairState(A)) === 'battle' && (await pairState(B)) === 'battle' && !(await inOverworld(A)),
        `legs ${legs3}; flags ${flags.toString(16)}; battlers ${nb}; pair ${await pairState(A)}/${await pairState(B)}/${await pairState(C)}`);
      t.check('(5) C\'s trainers wait: its story gate is shut while the others are in their battle', gate0 === 1 && (await boxb(C, 'GATE_CLOSED')) === 1, `gate ${gate0}/${await boxb(C, 'GATE_CLOSED')}`);
      for (let i = 0; i < 40 && !(await inOverworld(C)); i++) { // RUN: a wild Pokémon of level 2-5 never stops a level 50
        if (await menuOf(C, 0)) await C.w8(sym('gActionSelectionCursor'), 3);
        await C.keys(KEY.A); await d.step(4); await C.keys(0); await d.step(30);
      }
      await d.step(120);
      t.check('(5) C runs and is back in the world; A and B are still in their battle', await inOverworld(C) && (await pairState(A)) === 'battle', `C world ${await inOverworld(C)}`);
      const out = await runBy(duo, B, 2);
      t.check('(5) B runs and A and B are back in the world', out >= 0 && (await last(A)) === RAN && (await inOverworld(A)) && (await inOverworld(B)), `rounds ${out}`);
    } finally { await d.close(); }
  }
}
