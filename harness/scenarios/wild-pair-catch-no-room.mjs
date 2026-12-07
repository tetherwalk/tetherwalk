// SPDX-License-Identifier: GPL-3.0-or-later

// wild-pair-catch-no-room: no room, as in the original game, per thrower. B has a full team (6) and all 14 boxes of their
// PC full; A has room. A's encounter, both wild Pokémon standing ("free" capture). Turn 1: B's Ball is refused with the native
// "box full" message of the bag (the game's text, gText_BoxFull) and is not spent; B closes the bag and chooses a
// move. Turn 2: A throws their Ball and catches (the refusal is the thrower's, not the pair's).
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon), B's 420 PC slots
// with copies of their first Pokémon, 1 Master Ball in each one's bag and 999 HP for the wild Pokémon.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, MON, givePokemon, PLAYER_PARTY, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { chooseMove, waitTurn, tap, pairState, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter, last, CAUGHT } from './wild-pair-battle.mjs';
import { balls, throwBall, setHp, nickAndFinish, menuOf, bagOpen, armBall, SHORT, calmWild } from './wild-pair-catch-one-rule.mjs';
import { throwAt } from './wild-pair-catch-free.mjs';
import { sym, K, PLACE, SPECIES } from '../lib/addr.mjs';

export const title = 'no room: the Ball of whoever has a full team and PC is refused with the game\'s "box full"; the other\'s catches';
export const unlocked = true;

const { TREECKO, MUDKIP, TORCHIC } = SPECIES;
const STORAGE_PTR = sym('gPokemonStoragePtr'); // gPokemonStoragePtr (pret, bench only): boxes of struct BoxPokemon (80 bytes) at +4
// The 14 x 30 PC slots with copies of the first 80 bytes of team slot 0 (a valid BoxPokemon)
async function fillPc(e) {
  if (PLACE.pc) { // CFRU's packed storage: a nonzero species in every slot
    const c = PLACE.pc;
    return Number(await e.lua(`local m = coop.client.env.mem
      for b = 0, ${c.boxes - 1} do local base = m.read32(${c.table} + b * 4)
        for i = 0, ${c.slots - 1} do m.write16(base + i * ${c.size} + ${c.speciesAt}, 1) end end
      return tostring(m.read16(m.read32(${c.table} + ${(c.boxes - 1) * 4}) + ${(c.slots - 1) * c.size + c.speciesAt}))`));
  }
  // A game (MON.flat): 26 boxes of 52-byte BoxPokemon, the species at +16 (its symbols.lua PC_* and the flat layout)
  const size = MON.flat ? 52 : 80, sp = MON.flat ? 16 : 32, n = (K.PC_BOXES ?? 14) * (K.PC_BOX_MONS ?? 30), at = K.PC_BOX_AT ?? 4;
  return Number(await e.lua(`local m = coop.client.env.mem; local src = m.readRange(${PLAYER_PARTY}, ${size})
    local base = m.read32(${STORAGE_PTR}) + ${at}
    for i = 0, ${n - 1} do for j = 0, ${size - 4}, 4 do m.write32(base + i * ${size} + j, (string.unpack("<I4", src, j + 1))) end end
    return tostring(m.read16(base + ${(n - 1) * size + sp}))`));
}
// text of gStringVar4 (where the bag writes its notice) equal to the game's
// (1.9.2's bag then writes the Ball's quantity, a short terminated string, over its head: the rest of the notice still counts)
async function sameText(e, at) {
  const want = await e.rr(at, 80), got = await e.rr(A.gStringVar4, 80), n = want.indexOf(0xff);
  const head = got.indexOf(0xff) < n && got.indexOf(0xff) < 8 ? got.indexOf(0xff) + 1 : 0;
  return n > 0 && want.subarray(head, n + 1).equals(got.subarray(head, n + 1)) ? true : got.subarray(0, 24).toString('hex');
}

export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; } // the wild pair
  const mv = [[GROWL, 40], [TACKLE, 35]];
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await givePokemon(d.A, strong(TREECKO, mv));
    for (let s = 0; s < 6; s++) await givePokemon(d.B, strong(s % 2 ? TORCHIC : MUDKIP, mv, { slot: s, count: 6 }));
    const pc = await fillPc(d.B);
    await balls(d.A, 1); await balls(d.B, 1);
    await armBall(d);
    t.note(`invented setup: A with a Treecko; B with 6 Pokémon and a full PC (${(K.PC_BOXES ?? 14) * (K.PC_BOX_MONS ?? 30)} copies); 1 Master Ball in each bag; 999 HP for the wild Pokémon`);
    await bothToRoute101(d);
    const legs = await encounter(d, d.A);
    const turn = await waitTurn(d, { max: 3 * 3600 });
    t.check('wild pair battle, B with a full team and PC', legs >= 0 && turn && (await pairState(d.B)) === 'battle' && pc !== 0,
      turn ? `PC: species ${pc} in the last slot` : await d.diag());
    await setHp(d.A, 1, 999); await setHp(d.A, 3, 999);
    await calmWild(d); // PLACE.calmWild only: a wild Taunt on turn 1 refuses B's Growl on turn 2
    // turn 1: A uses Growl; B tries their Ball
    await chooseMove(d, d.A, 0, 0);
    const open = await throwBall(d, d.B, 2);
    // the notice goes through gStringVar4 when shown; the bag's list reuses it afterwards (the quantity "x1"), so it is
    // checked on every frame
    let text = SHORT ? null : await sameText(d.B, A.gText_BoxFull); // no text on the R shortcut (below)
    for (let i = 0; i < 60 && !SHORT && text !== true; i++) { await d.step(1); text = await sameText(d.B, A.gText_BoxFull); }
    await d.step(30);
    const r1 = { open, inBag: await bagOpen(d.B), q: await balls(d.B), text,
      who: await d.B.lua('return tostring(coop.client.box:u8("BALL_T"))') };
    for (let i = 0; i < 20 && !(await menuOf(d.B, 2)); i++) await tap(d, d.B, KEY.B, 40);
    // A game's R shortcut (PLACE.ball): CanThrowBall's "box full" hides the shortcut and the key does nothing (no
    // text: the game's native refusal); B stays on the action menu and nothing is thrown
    if (SHORT) t.check(`B's Ball is refused: the ${PLACE.ball.key} shortcut does nothing with B's team and PC full (B stays on the action menu)`,
      (await menuOf(d.B, 2)) && r1.who === '0' && (r1.q === null || r1.q === 1), JSON.stringify(r1));
    else if (PLACE.boxFullWhy) t.note(`B's Ball refused with "box full": not on this game yet: ${PLACE.boxFullWhy} (${JSON.stringify(r1)})`);
    else t.check('B\'s Ball is refused: the game\'s "box full" in their bag, no target choice, and the Ball is not spent',
      r1.open && r1.inBag && r1.q === 1 && r1.text === true && r1.who === '0', JSON.stringify(r1));
    await chooseMove(d, d.B, 2, 0);
    await waitTurn(d, { fresh: true, max: 3 * 3600 });
    // turn 2: A throws (has room) at the one in front
    const th = await throwAt(d, d.A, 0, 1);
    await d.until(() => menuOf(d.B, 2), { max: 3 * 3600 });
    await chooseMove(d, d.B, 2, 0);
    const fin = await nickAndFinish(d, d.A);
    const r = [await last(d.A), await last(d.B)];
    t.check('A does throw and catches: it goes to their team; B keeps their 6 and their Ball',
      th.ok && r[0] === CAUGHT && r[1] === CAUGHT && (await d.A.r8(PLAYER_PARTY_COUNT)) === 2 && (await d.B.r8(PLAYER_PARTY_COUNT)) === 6
        && (PLACE.ball?.free ? [await balls(d.A), await balls(d.B)].every((q) => q === null || q === 1) // the game gives the Ball back
          : (await balls(d.A)) === 0 && (await balls(d.B)) === 1) && fin.naming,
      `${JSON.stringify(th)}; result A ${r[0]}, B ${r[1]}; teams ${await d.A.r8(PLAYER_PARTY_COUNT)}, ${await d.B.r8(PLAYER_PARTY_COUNT)}; ${JSON.stringify(fin)}${r[0] === CAUGHT ? '' : '; ' + await d.diag()}`);
  } finally { await d.close(); }
}
