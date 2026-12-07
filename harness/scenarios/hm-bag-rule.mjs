// SPDX-License-Identifier: GPL-3.0-or-later

import { Duo } from '../lib/duo.mjs';
import { A, setRule, giveItem, bagAt, bagSlots, givePokemon, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { K, REC, sym } from '../lib/addr.mjs';

export const unlocked = true;
export const title = 'hm_bag: the field-move check (Cut, Strength, Rock Smash, Waterfall) finds the HM in the bag only with the rule on';

const CTX = A.sGlobalScriptContext, STATUS = A.sGlobalScriptContextStatus, RESULT = A.gSpecialVar_Result;
const BUF = sym('gStringVar4'); // the game's text buffer: free while no message is printed, and the script prints none
const LOCKALL = 0x69, RELEASEALL = 0x6b, END = 0x02, CHECKPARTYMOVE = 0x7c; // pret's script command numbers (lua/data/<rom>/scriptops.lua has checkpartymove)
// the four moves with their HM (ITEM_HM01 + n): Cut 15, Strength 70, Rock Smash 249, Waterfall 127
const FIELD = [{ name: 'Cut', move: 15, hm: 0 }, { name: 'Strength', move: 70, hm: 3 }, { name: 'Rock Smash', move: 249, hm: 5 }, { name: 'Waterfall', move: 127, hm: 6 }];
const PARTY_SIZE = 6;

// runs `lockall; checkpartymove <move>; releaseall; end` and returns VAR_RESULT, or -1 if the script did not end
async function check(d, e, move) {
  const script = [LOCKALL, CHECKPARTYMOVE, move & 255, move >> 8, RELEASEALL, END];
  for (let i = 0; i < script.length; i++) await e.w8(BUF + i, script[i]);
  await e.w16(RESULT, 0xffff);
  await e.w8(CTX, 0); await e.w8(CTX + 1, 1); await e.w32(CTX + 8, BUF); await e.w8(A.sLockFieldControls, 1); await e.w8(STATUS, 0);
  // read it the frame the script stops: the game clears VAR_RESULT within a few frames of the end (measured: 6 at the stop, 0 two frames later)
  let r = -1;
  for (let i = 0; i < 120 && r < 0; i++) { await d.step(1); if ((await e.r8(STATUS)) === 2) r = await e.r16(RESULT); }
  await e.w8(A.sLockFieldControls, 0);
  await d.step(10);
  return r;
}
async function removeHms(e) {
  const base = await bagAt(e, 'tms');
  for (let i = 0; i < bagSlots('tms'); i++) {
    const id = await e.r16(base + i * 4);
    if (id >= K.ITEM_HM01 && id <= K.ITEM_HM01 + 7) { await e.w16(base + i * 4, 0); await e.w16(base + i * 4 + 2, 0); }
  }
}
const row = async (d, e) => { const o = {}; for (const f of FIELD) o[f.name] = await check(d, e, f.move); return o; };
const all = (o, v) => Object.values(o).every((x) => x === v);

export default async function (t, states) {
  t.note('invented setup: the script bytes in a free buffer and the HMs written into the bag');
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(60);
    const e = d.A;
    // a party of one (Scratch and Growl): with an empty party (Radical Red's bench save) the check has nobody to ask and says 6 whatever the rule
    await givePokemon(e); await givePokemon(d.B);
    await d.step(10);
    t.check(`${REC.id} the lead Pokémon is in the party (the check has someone to ask)`, (await e.r8(PLAYER_PARTY_COUNT)) >= 1, `party ${await e.r8(PLAYER_PARTY_COUNT)}`);
    await removeHms(e);
    await setRule(d, 'hm_bag', false); await d.step(30);
    const offNone = await row(d, e);
    await setRule(d, 'hm_bag', true); await d.step(30);
    const onNone = await row(d, e);
    t.check(`(1) ${REC.id} no HM in the bag: the lead Pokémon knows none of the four moves, with the rule off and on (VAR_RESULT ${PARTY_SIZE})`,
      all(offNone, PARTY_SIZE) && all(onNone, PARTY_SIZE), `off ${JSON.stringify(offNone)} on ${JSON.stringify(onNone)}`);

    let given = 0;
    for (const f of FIELD) if (await giveItem(e, K.ITEM_HM01 + f.hm, 1, 'tms')) given++;
    t.check(`(2) the four HMs are in the bag (HM01, HM04, HM06, HM07)`, given === FIELD.length, `${given} given`);
    await setRule(d, 'hm_bag', false); await d.step(30);
    const offHm = await row(d, e);
    t.check(`(2) ${REC.id} hm_bag off: with the HMs in the bag the check still says no for every move`, all(offHm, PARTY_SIZE), JSON.stringify(offHm));
    await setRule(d, 'hm_bag', true); await d.step(30);
    const onHm = await row(d, e);
    t.check(`(2) ${REC.id} hm_bag on: the check says yes for Cut, Strength, Rock Smash and Waterfall (the first Pokémon, slot 0)`, all(onHm, 0), JSON.stringify(onHm));
    await setRule(d, 'hm_bag', false); await d.step(30);
    const offAgain = await row(d, e);
    await setRule(d, 'hm_bag', true); await d.step(30);
    const onAgain = await row(d, e);
    t.check(`(2) ${REC.id} the switch works both ways: off again answers no, on again yes`, all(offAgain, PARTY_SIZE) && all(onAgain, 0),
      `off ${JSON.stringify(offAgain)} on ${JSON.stringify(onAgain)}`);
    // one HM only: the others stay no (each move reads its own HM, not "any HM")
    await removeHms(e); await giveItem(e, K.ITEM_HM01 + FIELD[0].hm, 1, 'tms');
    const onlyCut = await row(d, e);
    t.check(`(2) ${REC.id} only HM01 in the bag: Cut says yes and the other three still say no`,
      onlyCut.Cut === 0 && FIELD.slice(1).every((f) => onlyCut[f.name] === PARTY_SIZE), JSON.stringify(onlyCut));
  } finally { await d.close(); }
}
