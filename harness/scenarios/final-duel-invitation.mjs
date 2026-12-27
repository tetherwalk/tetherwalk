// SPDX-License-Identifier: GPL-3.0-or-later

// final-duel-invitation: the Final Duel's invitation, played with the keys. Talking to the partner in Littleroot Town: (0) before the
// end of the game the menu is the trade one; (1) two champions: "Final Duel" is on it, the partner accepts and, as the first
// duel, it is a double nobody chooses (A wins); (2) a rematch can be declined; (3) different picks (single and double) are no
// duel; (4) B invites, both pick a single, A wins again; each one's private record is in their own save (A won 2 of 2, B 0 of
// 2) and (5) it survives the 6a joint save and the return to it.
// Invented memory setup (it does not exist in the game): FLAG_SYS_GAME_CLEAR and both parties through memory.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A as SYM, flag, setFlag, varGet, givePokemon, inOverworld, pos, posStr } from '../lib/game.mjs';
import { talk, drive, last, step, UI } from './pair-trade.mjs';
import { synced, lua, tap, saveFromMenu, joint } from './joint-save.mjs';
import { bounce } from './cheat-mode-activation.mjs';
import { K, PLACE } from '../lib/addr.mjs';
import { FLAG_SYS_GAME_CLEAR, STRONG, WEAK, snap, duelRuns, onlyFirst, noHint } from './final-duel-link-battle.mjs';

export const title = 'the Final Duel invitation: champions only, forced first double, decline, different picks, private record kept';
export const unlocked = true;

// the game's own unused vars (generated). An image with no two free vars skips the record checks
const HAS_RECORD = !!K.VAR_COOP_DUELS, PACKED = HAS_RECORD && !K.VAR_COOP_DUEL_WINS; // PACKED: one var, played low byte, won high byte
const DUELS_VAR = HAS_RECORD ? K.VAR_COOP_DUELS - 0x4000 : 0, WINS_VAR = HAS_RECORD && !PACKED ? K.VAR_COOP_DUEL_WINS - 0x4000 : 0;
const DUEL = 3;                          // "Final Duel", the fourth entry of the menu
const record = async (e) => {
  if (!HAS_RECORD) return 'no record on this image';
  if (PACKED) { const v = await varGet(e, DUELS_VAR); return `${v >> 8}/${v & 0xFF}`; }
  return `${(await varGet(e, WINS_VAR)) & 0x1FFF}/${await varGet(e, DUELS_VAR)}`;
};
const recIs = async (e, want) => !HAS_RECORD || (await record(e)) === want;
const battling = async (d) => !(await inOverworld(d.A)) || !(await inOverworld(d.B)) ||
  (await lua(d.A, 'coop.client.pair:busy()')) === 'true' || (await lua(d.B, 'coop.client.pair:busy()')) === 'true';

// One invitation played with the keys; returns { started, frames }
async function invite(d, from, plans) {
  const started = await talk(d, from, from === d.A ? 'RIGHT' : 'LEFT');
  const frames = await drive(d, plans, { stop: () => battling(d) });
  return { started, frames };
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await givePokemon(d.A, { ...STRONG, species: PLACE.duel.strongA[0], slot: 0 });
    await givePokemon(d.A, { ...STRONG, species: PLACE.duel.strongA[1], slot: 1 });
    await givePokemon(d.B, { ...WEAK, species: PLACE.duel.weakB[0], slot: 0 });
    await givePokemon(d.B, { ...WEAK, species: PLACE.duel.weakB[1], slot: 1 });
    await d.connect();
    await d.walk(d.B, 'RIGHT', 1); // side by side in Littleroot Town: B one tile to A's right
    await d.until(() => synced(d), { max: 600 });
    t.note('invented setup: both in Littleroot Town side by side; A Treecko and Grovyle level 50, B Mudkip and Wurmple level 5');

    // ---- (0) not champions yet: the trade menu only
    let ok = await talk(d, d.A, 'RIGHT');
    await d.until(async () => (await step(d.A))?.ui === UI.MENU, { max: 120 });
    const arg0 = await lua(d.A, 'coop.client.trade.s and coop.client.trade.s.y and coop.client.trade.s.y.arg');
    await tap(d, d.A, KEY.B);
    await drive(d, new Map());
    t.check('(0) before the end of the game the menu has no Final Duel (4 entries)', ok && arg0 === '4', `menu entries ${arg0}`);

    // ---- (1) champions: the first duel, a forced double
    for (const e of [d.A, d.B]) await noHint(e);
    await setFlag(d.A, FLAG_SYS_GAME_CLEAR);
    await d.until(async () => (await flag(d.B, FLAG_SYS_GAME_CLEAR)) === 1, { max: 300 });
    let before = { A: await snap(d.A), B: await snap(d.B) };
    ok = await talk(d, d.A, 'RIGHT');
    await d.until(async () => (await step(d.A))?.ui === UI.MENU, { max: 120 });
    const arg1 = await lua(d.A, 'coop.client.trade.s and coop.client.trade.s.y and coop.client.trade.s.y.arg');
    const f1 = await drive(d, new Map([[d.A, { menu: [DUEL] }], [d.B, { ask: [true] }]]), { stop: () => battling(d) });
    t.check('(1) two champions in Littleroot Town: "Final Duel" is on the menu (5 entries); B accepts and nobody picks a format',
      ok && arg1 === '5' && f1 >= 0, `entries ${arg1}; A ${await last(d.A)}; B ${await last(d.B)}`);
    await duelRuns(t, d, { format: 2, a: 1, b: 2, label: '(1) first duel' }, before);
    t.check('(1) the private record: A won 1 of 1, B 0 of 1', (await recIs(d.A, '1/1')) && (await recIs(d.B, '0/1')),
      `A ${await record(d.A)}, B ${await record(d.B)}`);

    // ---- (2) a rematch declined
    let r = await invite(d, d.A, new Map([[d.A, { menu: [DUEL] }], [d.B, { ask: [false] }]]));
    await d.step(120);
    t.check('(2) B declines the rematch: no battle, the records do not move', r.started && r.frames >= 0 && !(await battling(d)) &&
      (await recIs(d.A, '1/1')) && (await recIs(d.B, '0/1')), `A ${await last(d.A)}; B ${await last(d.B)}`);

    if (!HAS_RECORD) {
      // An image with no record counts every duel as a first one, so
      // lib/duel.lua forces a double each time and nobody picks a format: (3) and (4) check that instead of the picks.
      // Each invitation waits until both games give the controls back after the duel before it (measured: B's field controls were
      // still locked for some 16 frames when (4) began, so B's turn toward A was lost and the talk never opened the menu)
      const free = () => d.until(async () => (await d.A.r8(SYM.sLockFieldControls)) === 0 && (await d.B.r8(SYM.sLockFieldControls)) === 0, { max: 300 });
      await free();
      before = { A: await snap(d.A), B: await snap(d.B) };
      r = await invite(d, d.A, new Map([[d.A, { menu: [DUEL] }], [d.B, { ask: [true] }]]));
      t.check('(3) no record on this image: the rematch is a forced double again, nobody picks a format', r.started && r.frames >= 0,
        `A ${await last(d.A)}; B ${await last(d.B)}`);
      await duelRuns(t, d, { format: 2, a: 1, b: 2, label: '(3) forced rematch' }, before);
      await free();
      before = { A: await snap(d.A), B: await snap(d.B) };
      r = await invite(d, d.B, new Map([[d.B, { menu: [DUEL] }], [d.A, { ask: [true] }]]));
      t.check('(4) B invites: the duel starts, a forced double again', r.started && r.frames >= 0 &&
        (await d.until(() => battling(d), { max: 300 })) >= 0, `B ${await last(d.B)}; A ${await last(d.A)}`);
      await duelRuns(t, d, { format: 2, a: 1, b: 2, label: '(4) rematch' }, before);
    } else {
      // ---- (3) different picks
      r = await invite(d, d.A, new Map([[d.A, { menu: [DUEL, 0] }], [d.B, { ask: [true], menu: [1] }]]));
      await d.step(120);
      t.note(`(3) battling parts: ovA ${await inOverworld(d.A)} ovB ${await inOverworld(d.B)} busyA ${await lua(d.A, 'coop.client.pair:busy()')} busyB ${await lua(d.B, 'coop.client.pair:busy()')}`);
      t.note(`(3) invite: started ${r.started}, frames ${r.frames}; A ui ${JSON.stringify(await step(d.A))}, B ui ${JSON.stringify(await step(d.B))}; A ${posStr(await pos(d.A))} B ${posStr(await pos(d.B))}`);
      t.check('(3) A picks a single, B a double: no duel, both told so', r.started && r.frames >= 0 && !(await battling(d)) &&
        (await last(d.A)).startsWith('I duel differ') && (await last(d.B)).startsWith('P duel differ'), `A ${await last(d.A)}; B ${await last(d.B)}`);

      // ---- (4) B invites, both pick a single (B brings only its Mudkip)
      await onlyFirst(d.B);
      before = { A: await snap(d.A), B: await snap(d.B) };
      r = await invite(d, d.B, new Map([[d.B, { menu: [DUEL, 0] }], [d.A, { ask: [true], menu: [0] }]]));
      t.check('(4) B invites and both pick a single: the duel starts', r.started && r.frames >= 0 &&
        (await d.until(() => battling(d), { max: 300 })) >= 0, `B ${await last(d.B)}; A ${await last(d.A)}`);
      await duelRuns(t, d, { format: 1, a: 1, b: 2, label: '(4) rematch' }, before);
    }
    t.check('(4) each record is private, in its own save: A won 2 of 2, B 0 of 2',
      (await recIs(d.A, '2/2')) && (await recIs(d.B, '0/2')), `A ${await record(d.A)}, B ${await record(d.B)}`);

    // ---- (5) the joint save keeps it, and the return to it too
    const s = await saveFromMenu(d, d.A);
    t.check('(5) joint save 1 with both records in it', s.frames >= 0 && (await joint(d.A)) === 1 && (await joint(d.B)) === 1, `${s.frames} frames`);
    const b = await bounce(d, d.B);
    t.check('(5) B resets without saving, both go back to joint save 1: the records are still A 2 of 2, B 0 of 2',
      b.ok && (await recIs(d.A, '2/2')) && (await recIs(d.B, '0/2')), `${b.text}; A ${await record(d.A)}, B ${await record(d.B)}; A ${posStr(await pos(d.A))}`);
  } finally { await d.close(); }
}
