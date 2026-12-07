// SPDX-License-Identifier: GPL-3.0-or-later

// cheat-mode-activation: cheat mode activation and the flag inside the save. (1) A wrong text or an unaccepted warning does nothing;
// (2) the exact text plus the accepted warning flags A's save and B's, and each keeps a log of what was used and when; (3) the
// flag is inside the save, so it goes with the 6a return to the last joint save: enabled after joint save 1, B resets without
// saving and both go back to joint save 1, unflagged (it never happened in that save); (4) enabled again and saved jointly
// (joint save 2), B resets and picks CONTINUE: both come back flagged, with the log.
// Invented memory setup (it does not exist in the game): as in reset-without-saving, both in the Cutter's house.
import { KEY } from '../lib/emu.mjs';
import { varGet, cb2, inOverworld, A } from '../lib/game.mjs';
import { bothAt } from './shared-hm-tm-key-items.mjs';
import { step, UI } from './pair-trade.mjs';
import { synced, joint, lua, tap, saveFromMenu } from './joint-save.mjs';
import { fn, titleCb2, K, PLACE } from '../lib/addr.mjs';

export const title = 'cheat mode: exact confirmation, both saves flagged, the flag survives reloads and the return to the last joint save';
export const unlocked = true;

const CHEAT_VAR = K.VAR_COOP_CHEAT - 0x4000; // VAR_COOP_CHEAT (0x40F7 on Emerald, per ROM: modVars)
const TITLE_CB2 = titleCb2; // the title screen (per ROM: lua/data/<id>/intro.lua)

// From a reset: the title screen, START, then A on CONTINUE, until the overworld (as in reset-without-saving)
async function continueGame(d, e) {
  const at = await d.until(async () => (await cb2(e)) === TITLE_CB2, { max: 6000 });
  if (at < 0) return -1;
  await d.step(120);
  await tap(d, e, KEY.START, 4, 60);
  for (let i = 0; i < 5; i++) {
    await tap(d, e, KEY.A, 4, 120);
    const ok = await d.until(() => inOverworld(e), { max: 600 });
    if (ok >= 0) { await d.step(600); return at + ok; } // FireRed is in the overworld before the loaded position is: let it settle
  }
  return -1;
}

// `who` resets without saving and continues; its partner's game says it goes back too and does it. Returns whether both are
// together again at the joint save.
export async function bounce(d, who) {
  const other = who === d.A ? d.B : d.A;
  await who.reset();
  const back = await continueGame(d, who);
  const told = await d.until(async () => (await step(other))?.ui === UI.SAY && (await lua(other, 'coop.client.must_reload')) === 'true', { max: 1200 });
  for (let i = 0; i < 30 && (await inOverworld(other)); i++) {
    if ((await step(other))?.ui === UI.SAY) await tap(d, other, KEY.A);
    await d.step(20);
  }
  const otherBack = await continueGame(d, other);
  // The keys that got the game loaded can reach the field when the players stand face to face (after a duel): the partner's trade menu
  // opens (an initiator session with no kind yet) and the return never settles. B closes it.
  for (const e of [d.A, d.B]) {
    for (let i = 0; i < 6 && (await lua(e, 'tostring(coop.client.trade.s and coop.client.trade.s.role == "I" and coop.client.trade.s.kind == nil)')) === 'true'; i++) { await tap(d, e, KEY.B); await d.step(60); }
  }
  const both = await d.until(async () => (await synced(d)) && (await lua(d.A, 'coop.client.trade.s')) === 'nil' &&
    (await lua(d.B, 'coop.client.trade.s')) === 'nil', { max: 1800 });
  await d.until(async () => (await joint(d.A)) > 0 && (await joint(d.A)) === (await joint(d.B)) && (await synced(d)) &&
    (await d.A.r8(A.sLockFieldControls)) === 0 && (await d.B.r8(A.sLockFieldControls)) === 0, { max: 1800 }); // FireRed: the partner's own load can still be running
  await d.step(120);
  return { ok: back >= 0 && told >= 0 && otherBack >= 0 && both >= 0, text: `${who.name} back ${back}, ${other.name} told ${told} and back ${otherBack}, together ${both}` };
}

const status = (e) => lua(e, 'table.concat(coop.client:cheat_status().used, ",") .. "|" .. #coop.client:cheat_status().log');
const on = (e) => lua(e, 'coop.client:cheat_status().on');
const logWhat = (e) => lua(e, 'coop.client:cheat_status().log[1] and coop.client:cheat_status().log[1].what');
// A game whose data give the log no ring keeps the mask
// of kinds used in the save instead: "where it came from" is then the kind in that mask
const RING = !!K.VAR_COOP_CHEAT_LOG;
const logged = async (e, what) => (RING ? (await logWhat(e)) === what : (await status(e)).split('|')[0].split(',').includes(what));

export default async function (t, states) {
  // the Cutter's house; a game with no such house uses two tiles of the open row of its home town
  const [g, m, pa, pb] = PLACE.homeWay ? [PLACE.home.group, PLACE.home.map, PLACE.homeWay[0], PLACE.homeWay[1]] : [11, 11, [7, 6], [3, 6]];
  const d = await bothAt(states, g, m, pa, pb);
  try {
    await d.until(() => synced(d), { max: 600 });

    // ---- (1) refusals
    const a1 = await lua(d.A, 'coop.client:enable_cheat_mode("enable cheat mode", false)');
    const a2 = await lua(d.A, 'coop.client:enable_cheat_mode("Enable cheat mode", true)');
    const a3 = await lua(d.A, 'coop.client:enable_cheat_mode("", true)');
    await d.step(60);
    t.check('(1) without accepting the warning, or with another text, nothing happens',
      a1 === 'false' && a2 === 'false' && a3 === 'false' && (await varGet(d.A, CHEAT_VAR)) === 0 && (await varGet(d.B, CHEAT_VAR)) === 0,
      `${a1}/${a2}/${a3}; variable A ${await varGet(d.A, CHEAT_VAR)}, B ${await varGet(d.B, CHEAT_VAR)}`);
    const refused = await lua(d.A, 'tostring(coop.client:set_rule("cheat_flee", true))');
    const refusedItem = await lua(d.A, 'tostring(coop.client:cheat_give_item(68, 1))');
    t.check('(1) and before enabling, no cheat setting or action works', refused === 'false' && refusedItem === 'false', `${refused}/${refusedItem}`);

    // joint save 1 (clean)
    const s1 = await saveFromMenu(d, d.B);
    t.check('joint save 1, before any cheat', s1.frames >= 0 && (await joint(d.A)) === 1 && (await joint(d.B)) === 1, `${s1.frames} frames`);

    // ---- (2) activation
    const en = await lua(d.A, 'coop.client:enable_cheat_mode("enable cheat mode", true)');
    await d.until(async () => (await on(d.B)) === 'true', { max: 600 });
    await d.step(30);
    const [sa, sb] = [await status(d.A), await status(d.B)];
    t.check('(2) the exact text with the warning accepted flags A\'s save and, through the room, B\'s',
      en === 'true' && (await on(d.A)) === 'true' && (await on(d.B)) === 'true' &&
      ((await varGet(d.A, CHEAT_VAR)) & 0x8000) !== 0 && ((await varGet(d.B, CHEAT_VAR)) & 0x8000) !== 0,
      `variable A 0x${(await varGet(d.A, CHEAT_VAR)).toString(16)}, B 0x${(await varGet(d.B, CHEAT_VAR)).toString(16)}`);
    t.check('(2) each has a log: A "enable", B "partner" (where it came from)', (await logged(d.A, 'enable')) && (await logged(d.B, 'partner')), `A ${sa}, B ${sb}`);
    await lua(d.A, 'coop.client:cheat_money(1234)');
    const sa2 = await status(d.A);
    t.check('(2) using a cheat is logged and marks the kind', /money/.test(sa2) && sa2.endsWith(RING ? '|2' : '|0'), `A ${sa2}`);

    // ---- (3) the flag is in the save: B resets without saving, both go back to joint save 1, unflagged
    const r3 = await bounce(d, d.B);
    t.check('(3) B resets and continues; both come back together at joint save 1',
      r3.ok && (await joint(d.A)) === 1 && (await joint(d.B)) === 1, `${r3.text}; joint save A ${await joint(d.A)}, B ${await joint(d.B)}`);
    t.check('(3) the cheat never reached a save, so neither game is flagged now',
      (await varGet(d.A, CHEAT_VAR)) === 0 && (await varGet(d.B, CHEAT_VAR)) === 0 && (await on(d.A)) === 'false' && (await on(d.B)) === 'false',
      `variable A ${await varGet(d.A, CHEAT_VAR)}, B ${await varGet(d.B, CHEAT_VAR)}; A ${await on(d.A)}, B ${await on(d.B)}`);

    // ---- (4) enabled again, joint save 2, reset: the flag and the log come back from the save
    const en2 = await lua(d.A, 'coop.client:enable_cheat_mode("enable cheat mode", true)');
    await d.until(async () => (await on(d.B)) === 'true', { max: 600 });
    const s2 = await saveFromMenu(d, d.A);
    t.check('(4) enabled again and saved as joint save 2 with both flagged',
      en2 === 'true' && s2.frames >= 0 && (await joint(d.A)) === 2 && (await joint(d.B)) === 2 && (await on(d.B)) === 'true', `${s2.frames} frames`);
    const r4 = await bounce(d, d.B);
    t.check('(4) B resets and picks CONTINUE: both together again at joint save 2', r4.ok && (await joint(d.A)) === 2 && (await joint(d.B)) === 2, r4.text);
    t.check('(4) both saves come back flagged, with their logs',
      (await on(d.A)) === 'true' && (await on(d.B)) === 'true' && (await logged(d.A, 'enable')) && (await logged(d.B, 'partner')),
      `variable A 0x${(await varGet(d.A, CHEAT_VAR)).toString(16)}, B 0x${(await varGet(d.B, CHEAT_VAR)).toString(16)}; A ${await status(d.A)}, B ${await status(d.B)}`);
  } finally { await d.close(); }
}
