// SPDX-License-Identifier: GPL-3.0-or-later

// trio-battle-reset: three players, a trio pair battle under way. (1) a fighter (B) resets its game and picks CONTINUE; (2) the
// same with the reserve (C); (3) the reserve resets while a beaten fighter waits for its choice. The pair's rule for a reset
// without saving: the other two go back to the last joint save, in (2) and (3) once their battle is over (they play it out).
// Nobody stays locked, nothing lent stays out, and a second trio battle starts and ends. Setup: trio-reserve-replaces-fighter.
// TRIO_RESET_CASE=1, 2 or 3 runs one of them.
import { A as SYM, givePokemon, inOverworld, pos, posStr, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { PLACE, sym } from '../lib/addr.mjs';
import { lua, pairState, box, present, TANK, STRONG, start, toBattle, fight, settle, WEAK, request, reservePlayer } from './trio-reserve-replaces-fighter.mjs';
import { saveFromMenu, synced } from './joint-save.mjs';
import { goBack, walks } from './duel-reset.mjs';
import { continueGame } from './reset-without-saving.mjs';

export const title = 'a reset in the middle of a trio battle (a fighter, then the reserve): nobody stays locked, a new battle starts';
export const unlocked = true;

const lock = (e) => e.r8(SYM.sLockFieldControls);
const state = async (e) => `${e.name} ow ${await inOverworld(e)} pair ${await pairState(e)} lock ${await lock(e)} n ${await e.r8(PLAYER_PARTY_COUNT)}`
  + ` lend ${await lua(e, 'coop.client.lend and coop.client.lend.state')} rc ${await lua(e, 'coop.client.rc_req and coop.client.rc_req.kind')} xf ${await box(e, 'XFLAGS')} reload ${await lua(e, 'coop.client.must_reload')}`;

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  for (const [n, name, a, b] of [[1, 'B', TANK, TANK], [2, 'C', STRONG, STRONG], [3, 'C', WEAK, TANK]]) {
    if (process.env.TRIO_RESET_CASE && process.env.TRIO_RESET_CASE !== String(n)) continue;
    const who = name === 'B' ? 'the fighter B' : 'the reserve C';
    const d = await start(states, { a, b, c: STRONG });
    try {
      const { A, B, C } = d;
      const gone = d[name], others = d.all.filter((e) => e !== gone);
      await d.until(() => synced(d), { max: 600 });
      const saved = await saveFromMenu(d, A);
      if (process.env.TRIO_SHOT) await A.shot(`${process.env.TRIO_SHOT}-first.png`);
      t.check(`(${n}) joint save before the battle`, saved.frames >= 0, `${saved.frames} frames`);
      await d.step(120);
      if ((await toBattle(t, d, n)) < 0) return;
      const turn = sym('HandleTurnActionSelectionState'), main = sym('gBattleMainFunc');
      const at = await d.until(async () => ((await A.r32(main)) & ~1) === turn, { max: 9000 });
      await d.step(60);
      t.check(`(${n}) the battle is at its first turn`, at >= 0, `${at} frames`);
      const reserve = reservePlayer(C);
      if (n === 3) { // the fighters play until a beaten one asks the reserve; its choice is left waiting
        await fight(d, [A, B], async () => ((await request(C)) ? 'stop' : null));
        t.check(`(${n}) a beaten fighter waits for the reserve's choice`, (await request(C)) !== null, JSON.stringify(await request(C)));
      }
      await gone.reset();
      const on = await continueGame(d, gone);
      await d.step(600);
      t.check(`(${n}) ${who} resets and picks CONTINUE: in the world, no battle left`, on >= 0 && (await pairState(gone)) === 'nil', `${on} frames; ${await state(gone)}`);
      if (n > 1) { // the two fighters are still in their battle: they play it to its end, the reserve answering what it is asked
        const over = await fight(d, [A, B], async () => { await reserve.serve(); });
        t.check(`(${n}) the fighters play their battle to its end`, over, `asked ${reserve.log.length}; ${await state(A)}; ${await state(B)}`);
      }
      for (const e of others) {
        const went = await goBack(d, e);
        t.check(`(${n}) ${e.name} goes back to the joint save`, went && (await inOverworld(e)), `went ${went}; ${await state(e)}`);
      }
      for (let i = 0; i < 12; i++) { for (const e of d.all) if ((await lock(e)) !== 0) await e.press(2, 4, 4); await d.step(30); } // B: FireRed's recap
      const tog = await d.until(async () => (await synced(d)) && (await present(B, 2)) === 'true' && (await present(C, 1)) === 'true', { max: 2400 });
      t.check(`(${n}) the three are together again`, tog >= 0, `${tog} frames`);
      await d.step(300);
      for (const e of d.all) {
        const s = await state(e);
        t.check(`(${n}) ${e.name} is free: world, no lock, its own two, nothing lent or asked`, (await inOverworld(e)) && (await lock(e)) === 0
          && (await pairState(e)) === 'nil' && (await e.r8(PLAYER_PARTY_COUNT)) === 2 && (await lua(e, 'coop.client.lend')) === 'nil'
          && (await lua(e, 'coop.client.rc_req')) === 'nil' && ((await box(e, 'XFLAGS')) & 48) === 0, s);
      }
      await d.step(120);
      for (const e of [B, C]) {
        t.check(`(${n}) ${e.name} walks`, await walks(d, e), await state(e));
        // out of A's row: a partner's sprite on the tile to A's left stops A, who would then talk to it
        // (PLACE.trainer.aside: the steps, where another trainer watches one of the two sides)
        const steps = PLACE.trainer.aside?.[e.name];
        // on a slow network the partner's figure may still be drawn on the tile it has just left: press again, as a player does
        if (steps) for (const dir of steps) for (let i = 0, was = posStr(await pos(e)); i < 8 && posStr(await d.walk(e, dir, 1)) === was; i++) await d.step(30);
        else for (const dir of ['DOWN', 'UP', 'DOWN', 'UP']) if ((await pos(e)).y === PLACE.trainer.y) await d.walk(e, dir, 1);
      }
      await d.step(120);
      for (const e of [B, C]) t.check(`(${n}) ${e.name} is still free where it waits, out of the trainer's row (no other trainer saw it)`, (await lock(e)) === 0 && (await pos(e)).y !== PLACE.trainer.y, `${posStr(await pos(e))} ${await state(e)}`);
      // the second battle is played to its end, so the fighters get a move that deals damage
      for (const e of [A, B]) for (const slot of [0, 1]) await givePokemon(e, { ...STRONG, slot, count: 2 });
      t.note(`before the second battle: ${(await Promise.all(d.all.map(async (e) => `${e.name} ${posStr(await pos(e))}`))).join('; ')}`);
      if (process.env.TRIO_SHOT) await A.shot(`${process.env.TRIO_SHOT}-second.png`);
      try { if ((await toBattle(t, d, `${n}, second battle`)) < 0) return; } catch (x) {
        if (process.env.TRIO_SHOT) for (const e of d.all) await e.shot(`${process.env.TRIO_SHOT}-${e.name}.png`);
        t.note(`second battle: ${(await Promise.all(d.all.map(async (e) => `${await state(e)} ${posStr(await pos(e))}`))).join('; ')}`);
        t.note(d.all.map((e) => `${e.name}: ${e.logs.filter((l) => !/__EVAL__|@@coop/.test(l)).slice(-8).join(' | ')}`).join(' || '));
        throw x;
      }
      const won = await fight(d, [A, B], null);
      const rounds = won ? await settle(d, [A, B]) : -1;
      await d.step(600);
      t.check(`(${n}, second battle) it ends and the three are free: world, no lock, its own two, nothing lent or asked`, won && rounds >= 0
        && (await Promise.all(d.all.map(async (e) => (await inOverworld(e)) && (await lock(e)) === 0 && (await pairState(e)) === 'nil'
          && (await e.r8(PLAYER_PARTY_COUNT)) === 2 && (await lua(e, 'coop.client.lend')) === 'nil' && (await lua(e, 'coop.client.rc_req')) === 'nil'))).every(Boolean),
        `won ${won}; settle ${rounds}; ${(await Promise.all(d.all.map(state))).join('; ')}`);
    } finally { await d.close(); }
  }
}
