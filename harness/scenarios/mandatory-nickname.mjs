// SPDX-License-Identifier: GPL-3.0-or-later

import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, MON, inOverworld, givePokemon, PLAYER_PARTY, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { chooseMove, waitTurn, tap, pairState, strong } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter, last, enemyPid, slotOf, CAUGHT } from './wild-pair-battle.mjs';
import { balls, armBall, throwBall, menuOf, hp, setHp, pinTurnRolls } from './wild-pair-catch-one-rule.mjs';
import { fn, sym, PLACE, SPECIES } from '../lib/addr.mjs';

export const unlocked = true;
export const title = 'nickname rule: a caught Pokémon answered No skips the naming screen with the rule off and opens it with the rule on';
export const skip = () => (PLACE.wildWhy ? `not on this game yet: ${PLACE.wildWhy}` : undefined);

const NAMING = fn('CB2_NamingScreen'), BCOMM = sym('gBattleCommunication');

// Is B's nickname yes/no box open and taking input? B threw, so the prompt is the game's own Cmd_trygivecaughtmonnick run by the stub
// on B's request (lm_run / catch_run in patches/coop.c): the request is the nickname one (LM_KIND = LM.NICK), the stub has started
// it (LM_RUN = 1) and the command is in its input state (gBattleCommunication[0] = 1; state 0 draws the box with the cursor on Yes).
// Returns the cursor (0 = Yes, 1 = No) or null while the box is not up.
let LM = null;
async function nickBox(e) {
  LM ??= (await e.lua('local mb = require("lib.mailbox"); return (mb.ADDR + mb.OFF.LM_KIND) .. "," .. (mb.ADDR + mb.OFF.LM_RUN) .. "," .. mb.LM.NICK')).split(',').map(Number);
  if ((await e.r8(LM[0])) !== LM[2] || (await e.r8(LM[1])) !== 1 || (await e.r8(BCOMM)) !== 1) return null;
  return e.r8(BCOMM + 1);
}
const { TREECKO, MUDKIP } = SPECIES, RAZOR_LEAF = 75, GROWL = 45, TACKLE = 33;

// B's side answers every box until the naming screen opens or B is back in the field: how "a" = the cursor to No then A, "b" = the B button.
// "a" plays as a person looking at the screen: A on the texts before the prompt, and on the prompt DOWN while the cursor is on Yes, A
// once it is on No. A blind DOWN-then-A rhythm (the scenario before the mandatory-nickname follow-up) lost its DOWN whenever it fell on a frame before
// the box was open (the game only reads the cursor keys in the input state, as without the mod) and then pressed A on Yes: the
// naming screen opened because the game was answered Yes.
// With `holdB` (B on the prompt, rule on) it first presses B for 120 rounds and records whether the battle was still waiting, then answers
// with A (Yes). Returns what it saw.
async function answerNo(d, how, holdB) {
  const e = d.B;
  let naming = false, held = null;
  if (holdB) {
    for (let i = 0; i < 120; i++) { if ((await e.r32(A.gMain + 4)) === NAMING) break; await tap(d, e, KEY.B, 4, 14); }
    held = (await e.r32(A.gMain + 4)) !== NAMING && !(await inOverworld(e));
  }
  for (let i = 0; i < 700; i++) {
    if ((await e.r32(A.gMain + 4)) === NAMING) { naming = true; break; }
    if (await inOverworld(e)) break;
    if (holdB) await tap(d, e, KEY.A, 4, 14);
    else if (how === 'b') await tap(d, e, KEY.B, 4, 14);
    else { // the cursor to No, then A on it
      const cursor = await nickBox(e);
      await tap(d, e, cursor === 0 ? KEY.DOWN : KEY.A, 4);
    }
  }
  if (naming) { // accept the name: the keyboard's START (OK), then A
    await d.step(120);
    await tap(d, e, KEY.A, 30); await tap(d, e, KEY.START, 30); await tap(d, e, KEY.A, 60);
  }
  for (let i = 0; i < 400; i++) {
    if ((await inOverworld(d.A)) && (await inOverworld(d.B)) && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') break;
    if (!(await inOverworld(e))) await tap(d, e, KEY.A, 20); else await d.step(20);
  }
  await d.step(60);
  return { naming, held };
}

async function run(t, states, on, how) {
  const tag = `${on ? '(2) nickname on' : '(1) nickname off'}, No by ${how === 'b' ? 'B' : 'A on No'}`;
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await d.A.lua('coop.client.pair.rules = { capture = "one" }'); // the battle rules are the master's
    const rule = await d.A.lua(`local ok, why = coop.client:set_rule("nickname", ${on}, true); return tostring(ok) .. " " .. tostring(why)`);
    await d.step(30);
    const got = [await d.A.lua('return tostring(coop.client:_rules().nickname)'), await d.B.lua('return tostring(coop.client:_rules().nickname)')];
    await givePokemon(d.A, strong(TREECKO, [[RAZOR_LEAF, 25], [GROWL, 40]]));
    await givePokemon(d.B, strong(MUDKIP, [[GROWL, 40], [TACKLE, 35]]));
    await balls(d.B, 2); await armBall(d);
    await bothToRoute101(d);
    const legs = await encounter(d, d.A);
    const turn = await waitTurn(d, { max: 3 * 3600 });
    if (legs < 0 || !turn) { t.check(`${tag}: wild pair battle in both`, false, await d.diag()); return; }
    // turn 1 as wild-pair-catch-one-rule: A's Razor Leaf knocks out the left wild Pokémon (1 HP); the right one (999 HP) stays; B uses Growl
    if (PLACE.grass.sturdy) await d.A.w16(A.gBattleMons + BM.bytes + BM.hp, 1); else await setHp(d.A, 1, 1);
    await setHp(d.A, 3, 999);
    await pinTurnRolls(d);
    await chooseMove(d, d.A, 0, 0);
    await d.until(() => menuOf(d.B, 2), { max: 3 * 3600 });
    await chooseMove(d, d.B, 2, 0);
    await waitTurn(d, { fresh: true, max: 3 * 3600 });
    const ko = (await hp(d.A, 1)) === 0 && (await hp(d.A, 3)) > 0;
    const s3 = await slotOf(d.B, 3), pid = await enemyPid(d.B, s3);
    const nick0 = (await d.B.rr(A.gEnemyParty + s3 * MON.bytes + MON.nick, 10)).toString('hex');
    await chooseMove(d, d.A, 0, 1);
    await throwBall(d);
    const fin = await answerNo(d, how, on && how === 'b');
    const r = [await last(d.A), await last(d.B)];
    const nB = await d.B.r8(PLAYER_PARTY_COUNT), mon = await d.B.rr(PLAYER_PARTY + (nB - 1) * MON.bytes, MON.nick + 10);
    const nick = mon.subarray(MON.nick, MON.nick + 10).toString('hex');
    const named = nick !== nick0;
    t.check(`${tag}: both games have the rule (${on}), the left wild Pokémon fell and B caught the other (result "caught" in both)`,
      rule.startsWith('true') && got[0] === String(on) && got[1] === String(on) && ko && r[0] === CAUGHT && r[1] === CAUGHT && mon.readUInt32LE(0) === pid,
      `set ${rule}; A ${got[0]} B ${got[1]}; ko ${ko}; results A ${r[0]} B ${r[1]}; B's team ${nB}, personality ${mon.readUInt32LE(0).toString(16)} (expected ${pid.toString(16)})`);
    if (on && how === 'b') {
      t.check(`${tag}: B no longer skips the prompt (the battle keeps waiting on it), and answering Yes opens the naming screen and keeps the name`,
        fin.held === true && fin.naming && named, `still waiting after B ${fin.held}; naming screen ${fin.naming}; nickname before ${nick0} after ${nick}`);
    } else {
      t.check(on
        ? `${tag}: answering No on the nickname prompt still opens the naming screen, and the name accepted is kept`
        : `${tag}: answering No on the nickname prompt skips the naming screen and the Pokémon keeps its own name`,
        on ? fin.naming && named : !fin.naming && !named,
        `naming screen ${fin.naming}; nickname before ${nick0} after ${nick}`);
    }
  } finally { await d.close(); }
}

export default async function (t, states) {
  for (const how of (process.env.MANDATORY_NICKNAME_HOW ?? 'a,b').split(',')) {
    await run(t, states, false, how);
    await run(t, states, true, how);
  }
}
