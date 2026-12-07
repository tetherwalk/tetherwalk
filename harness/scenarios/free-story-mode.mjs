// SPDX-License-Identifier: GPL-3.0-or-later

// free-story-mode: free mode, story mode "individual" (docs/settings.md, "Who decides"). It is a shared setting
// and the host's (A) value counts: B's own setting or a request B has not been answered changes nothing, Calvin (Route 102) still
// does not see A while B is in another town (as in together-rule-trainer-sight); once A accepts B's request, the story stops waiting for the partner: Calvin
// sees A, the battle is the original one against him alone (no pair battle, not linked) and A gets the whole prize (4 x 5 x 4 = 80).
// Free mode is not a cheat: the save is not flagged. The host switching it off is refused while the two stories differ
//.
// Invented memory setup (it does not exist in the game): A gets a level 50 Pokémon (stats 300, only Surf) through memory.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, cb2, givePokemon, giveOwn, varGet, inOverworld, flag, MON, BM } from '../lib/game.mjs';
import { lua, tap } from './joint-save.mjs';
import { fn, PLACE, K } from '../lib/addr.mjs';
import { msg } from '../lib/msg.mjs';

export const title = 'story mode individual: the host decides (the guest asks); then a trainer battle alone gives the full prize and the save is not flagged';
export const unlocked = true;

const OVERWORLD_CB2 = fn('CB2_Overworld');
const BT = { DOUBLE: 1, LINK: 2, TRAINER: 8 };
const CHEAT_VAR = K.VAR_COOP_CHEAT ? K.VAR_COOP_CHEAT - 0x4000 : null; // VAR_COOP_CHEAT (0x40F7 on Emerald, per ROM: modVars); null where cheat mode is off
const cheatVar = async (e) => (CHEAT_VAR === null ? 0 : varGet(e, CHEAT_VAR));

const gate = async (e) => Number(await e.lua('return coop.client.box:u8("GATE_CLOSED")'));
const real = async (e) => Number(await e.lua('return coop.client.real_gate'));
const scriptRunning = async (e) => (await e.r32(A.sGlobalScriptContextStatus)) !== 2;
const money = (e) => lua(e, 'coop.client.save:money()').then(Number);

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(60);
    t.check('co-op rule: B in another town, the gate is closed in A', (await gate(d.A)) === 1 && (await real(d.A)) === 1, `gate ${await gate(d.A)}, real ${await real(d.A)}`);

    // ---- only B has it on (its own preference) and asks the host; nothing is answered yet
    await d.B.lua('coop.client:set_rule("free_mode", true)');
    await d.B.lua('coop.client:request_rule("free_mode", true)');
    await d.step(90);
    for (const [dir, n] of PLACE.trainer.sight) await d.walk(d.A, dir, n); // into the trainer's line of sight
    await d.step(60);
    t.check('only B asked and A (the host) has not answered: nothing changes (the gate stays closed, Calvin does not see A)',
      (await gate(d.A)) === 1 && !(await scriptRunning(d.A)) && (await cb2(d.A)) === OVERWORLD_CB2, `gate ${await gate(d.A)}, script ${await scriptRunning(d.A)}`);
    for (const [dir, n] of PLACE.trainer.sight) await d.walk(d.A, dir === 'LEFT' ? 'RIGHT' : 'LEFT', n); await d.step(30);

    // ---- the host accepts
    const reqId = Number(await lua(d.A, '#coop.client.reqs == 1 and coop.client.reqs[1].id or -1'));
    t.check('the request reached the host and waits', reqId > 0, `request id ${reqId}`);
    await d.A.lua(`coop.client:answer_request(${reqId}, true)`);
    await d.until(async () => (await gate(d.A)) === 0 && (await gate(d.B)) === 0, { max: 300 }); // B hears the answer one network leg later
    t.check('accepted: the mailbox gate opens in both games, but the real distance is still known (wild 2v2 and trades need it)',
      (await gate(d.A)) === 0 && (await gate(d.B)) === 0 && (await real(d.A)) === 1, `gate A ${await gate(d.A)}, B ${await gate(d.B)}, real ${await real(d.A)}`);
    t.check('free mode is not a cheat: the save is not flagged', (await cheatVar(d.A)) === 0 && (await cheatVar(d.B)) === 0,
      `A ${await cheatVar(d.A)}, B ${await cheatVar(d.B)}`);

    // a game that checks obedience for the player's own Pokémon too (PLACE.obeyLevel: Radical Red) gets a lead at that level
    await giveOwn(d.A, { species: 277, level: PLACE.obeyLevel ?? 50, exp: 125000, hp: 300, stat: 300, moves: [[57, 15]] });
    // a game whose lone trainer is past a level 50 Pokémon (PLACE.trainer.lead: a game's Trainer S, levels 58-60) gets that lead
    if (PLACE.trainer.lead) await giveOwn(d.A, { species: 277, moves: [[57, 15]], ...PLACE.trainer.lead });
    if (PLACE.moneyRoom) await d.A.lua(`coop.client.save:set_money(${PLACE.moneyRoom})`); // room under the 999999 cap
    const m0 = await money(d.A);
    for (const [dir, n] of PLACE.trainer.sight) await d.walk(d.A, dir, n);
    let started = false;
    // Calvin's text box waits for A (as in together-rule-trainer-sight his script only starts); the battle begins after it
    for (let i = 0; i < 60 && !started; i++) { await tap(d, d.A, KEY.A, 4, 20); started = (await cb2(d.A)) !== OVERWORLD_CB2; }
    await d.step(120);
    const flags = await d.A.r32(A.gBattleTypeFlags);
    const busy = await lua(d.A, 'coop.client.pair:busy()');
    t.check('Calvin sees A and the battle is the original one against him alone (a trainer battle, not linked, no pair battle)',
      started && (flags & BT.TRAINER) !== 0 && (flags & (BT.LINK | BT.DOUBLE)) === 0 && busy === 'false', `started ${started}, flags 0x${flags.toString(16)}, pair busy ${busy}`);

    // invented setup (PLACE.trainer.weaken, a game): his Pokémon come at the player's level, so before each press any of them
    // above 1 HP (in his party and his battler) is left 1 HP; the game builds his party after the battle's start, so once is not enough
    const weaken = async () => {
      if (!PLACE.trainer.weaken) return;
      for (let i = 0; i < 6; i++) {
        const at = A.gEnemyParty + i * MON.bytes;
        if ((await d.A.r16(at + MON.species)) !== 0 && (await d.A.r16(at + MON.hp)) > 1) await d.A.w16(at + MON.hp, 1);
      }
      if ((await d.A.r16(A.gBattleMons + BM.bytes + BM.hp)) > 1) await d.A.w16(A.gBattleMons + BM.bytes + BM.hp, 1);
    };
    if (PLACE.trainer.weaken) t.note('invented setup: every Pokémon of the trainer left with 1 HP during the battle (PLACE.trainer.weaken)');
    // FIGHT, first move, until it is over
    for (let i = 0; i < 80 && !(await inOverworld(d.A)); i++) {
      await weaken();
      await d.A.press(KEY.A, 4, 40);
    }
    let guard = 0;
    while ((!(await inOverworld(d.A)) || (await scriptRunning(d.A)) || (await d.A.r8(A.sLockFieldControls)) !== 0) && guard++ < 80) await d.A.press(KEY.A, 4, 40);
    await d.step(120);
    const m1 = await money(d.A);
    t.check(`A won and got the whole prize alone (${PLACE.trainer.prize}), not the pair's half`, m1 - m0 === PLACE.trainer.prize,
      `money ${m0} -> ${m1}; outcome ${await d.A.r8(A.gBattleOutcome)}, overworld ${await inOverworld(d.A)}, Calvin beaten ${await flag(d.A, PLACE.trainer.flag)}`);
    t.check('and B was not touched (no money, still in Littleroot Town)', (await pos(d.B)).map === PLACE.home.map, posStr(await pos(d.B)));

    // ---- the host changes its mind: Calvin is beaten in A's story only, so "together" waits for a reunite (individual-story-reunite)
    await d.step(60); // the story digests ("rd") travel
    const off = await d.A.lua('local ok, why = coop.client:set_rule("free_mode", false); return tostring(ok) .. " " .. tostring(why)');
    await d.step(60);
    t.check('A switches it off while the stories differ: refused ("Reunite first"), individual stays in both games',
      off === `false ${msg('note.reunite_first')}` && (await gate(d.A)) === 0 && (await gate(d.B)) === 0, `${off}; gate A ${await gate(d.A)}, B ${await gate(d.B)}`);
  } finally { await d.close(); }
}
