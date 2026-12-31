// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-partner-lent: one player has the partner's Pokémon on the field (a voluntary switch may send out any of the 6) and
// the partner's own one faints. While a player has a Pokémon standing, even the one the partner is using, they are asked for another:
// (1) B's only one left is the one A uses: B is asked, sends out one of A's reserves and chooses for it. A then sends out
//     their own again, A's reserve faints on B's side and B gets their own back.
// (2) B still has another in reserve: B is asked and sends out that one.
// (3) As (1) with the sides swapped: B uses A's last one and A's faints.
// (4) A has a single Pokémon: B sends it out; once it faints too nothing is left to send, B watches and the battle goes on.
// (5) Both on the field faint at once, A using B's last one: A sends out their own; B has nothing standing and watches.
// (6) As (1), and the one A uses goes too in the same turn: a hit takes B's, the poison A's. Each one is asked once, B before it had
//     anything of its own to fall back on. Then the one B commands goes: only now is B told that theirs are all down.
//     (Radical Red asks at the end of the turn, when B has nothing standing: A alone is asked.)
// (7) A's only one ends on B's side and the one A uses faints: nothing for A, who runs the battle; B plays on alone.
// (8) B leaves with Baton Pass (9: U-turn, where the game has it) while A uses its last one: B picks one of A's, and when that one
//     faints B gets its own back, which had only left the field.
// (10) A Revive on B's own fainted one while B commands A's: the next replacement is B's own again.
// (11) What the lent ones earn is their owners': A's reserve, commanded by B, levels up; both keep their experience at home.
// (12) The guest's X Attack on A's Pokémon it commands counts in the battle.
// (13) Roar, not a switch, puts B's last one on A's side: the same rule when B's faints. Level 4, or Roar fails; not fought to the end.
// In all of them both games see the same on the field, they win, and each one goes home with their own Pokémon: the ones that
// fainted with no HP, the others standing.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon); the one to faint gets 1 HP and poison
// in the master's battle; the opponents only with Growl (or PLACE's harmless move).
// Single sections: COOP_LENT=1,3
import { Duo } from '../lib/duo.mjs';
import { A, BM, MON, bagAt, givePokemon, PLAYER_PARTY } from '../lib/game.mjs';
import { startBattle, enemyMoves, chooseMove, chooseSwitch, pickInMenu, fightToEnd, waitTurn, turnSelect, actionMenu, both, strong, tap, inMain, speciesAt, pinTargets, last, PARTY_MENU, CB2_PARTY_MENU, ABSENT, GROWL, TACKLE, BATON_PASS, ROAR } from './pair-battle-switches.mjs';
import { team } from './all-fainted-no-battle.mjs';
import { REVIVE, putItems, openBag, openParty } from './pair-battle-revive.mjs';
import { KEY } from '../lib/emu.mjs';
import { K, PLACE, SPECIES } from '../lib/addr.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'the partner is using my Pokémon and mine faints: I am asked for another and keep playing';
// runs on a record that is not playable yet too, under the bench-only unlock (harness/run.mjs)
export const unlocked = true;

const { TREECKO, GROVYLE, MUDKIP, MARSHTOMP, SWAMPERT, SCEPTILE } = SPECIES;
const HARMLESS = PLACE.harmlessMove ?? GROWL, KO_MOVE = PLACE.finishMove ?? TACKLE, MOVES = [[HARMLESS, 40], [KO_MOVE, 35]];
const POISONED = 8;
const inMenu = async (e) => (await e.r32(A.gMain + 4)) === CB2_PARTY_MENU;
const absent = async (d) => d.A.r8(ABSENT);

// a Pokémon of the list: its species, or [species, what to change in it]
async function give(e, list) {
  for (const [slot, one] of list.entries()) {
    const [sp, extra] = [one].flat();
    await givePokemon(e, strong(sp, MOVES, { slot, count: list.length, ...extra }));
  }
}
// battler b's Pokémon faints at the end of this turn: 1 HP and poison, in the master's battle and in both games' party (a game that
// leaves its party menu tells the other its three). `hit`: 1 HP alone, a hit takes it
async function dying(d, b, hit = false) {
  const bm = A.gBattleMons + b * BM.bytes, mon = PLAYER_PARTY + (await d.A.r16(A.gBattlerPartyIndexes + 2 * b)) * MON.bytes, st = hit ? 0 : POISONED;
  await d.A.w16(bm + BM.hp, 1); await d.A.w32(bm + BM.status1, st);
  for (const e of [d.A, d.B]) { await e.w16(mon + MON.hp, 1); await e.w32(mon + MON.status, st); }
}
// after a faint, until the next turn: who was asked for a Pokémon ({ e, species } answers it when `asks` names that player)
async function afterFaint(d, asks) {
  const out = { A: false, B: false, picks: [] };
  await d.until(async () => !(await turnSelect(d)), { max: 3600 });
  for (let i = 0; i < 600 && !(await turnSelect(d)); i++) {
    for (const who of ['A', 'B']) {
      if (out[who] || !(await inMenu(d[who]))) continue;
      out[who] = true;
      if (asks[who]) out.picks.push(await pickInMenu(d, d[who], asks[who]));
    }
    await d.step(20);
  }
  await d.step(90);
  return out;
}
const same = (f, want) => f[0] === want && f[1] === want;
const say = (r, f, ab) => `asked A ${r.A}, B ${r.B}; picks ${JSON.stringify(r.picks)}; field A ${f[0]}, B ${f[1]}; absent ${ab}`;
const onlyAsked = (r, who) => r[who] && !r[who === 'A' ? 'B' : 'A'] && r.picks.every((p) => p.found);

// they win and each one keeps their own: `a` and `b` are [species (or the ones it may be), stands] in the order of each player's party
async function ending(t, d, tag, a, b) {
  const n = await fightToEnd(d, { max: PLACE.fightMax ?? 1500 });
  const res = [await last(d.A), await last(d.B)], ta = await team(d.A), tb = await team(d.B);
  const like = (got, want) => got.length === want.length && want.every(([sp, up], i) => [sp].flat().includes(got[i].sp) && (up === null || (got[i].hp > 0) === up));
  t.check(`${tag} they win in both and each one goes home with their own Pokémon, fainted or standing as they left the battle`, res[0] === '1' && res[1] === '1' && like(ta, a) && like(tb, b),
    `result A ${res[0]}, B ${res[1]} (${n} presses); A ${JSON.stringify(ta)}, B ${JSON.stringify(tb)}${res[0] === '1' ? '' : '; ' + await d.diag()}`);
}

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const want = (n) => !process.env.COOP_LENT || process.env.COOP_LENT.split(',').includes(String(n));
  const run = async (n, teamA, teamB, body) => {
    if (!want(n)) return;
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await give(d.A, teamA); await give(d.B, teamB);
      if (!(await startBattle(d))) { t.check(`(${n}) the pair battle starts`, false, await d.diag()); return; }
      await enemyMoves(d, HARMLESS);
      await body(d, `(${n})`);
    } finally { await d.close(); }
  };
  // turn 1: `who` (its battler b) switches to the partner's `species`, the partner uses the harmless move
  const lend = async (d, tag, who, species, field) => {
    const s = who === 'A' ? await chooseSwitch(d, d.A, 0, species) : null;
    if (who === 'A') await chooseMove(d, d.B, 2, 0);
    else await chooseMove(d, d.A, 0, 0);
    const s2 = s ?? await chooseSwitch(d, d.B, 2, species);
    await waitTurn(d, { fresh: true });
    const f = await both(d);
    t.check(`${tag} ${who} switches to the partner's Pokémon`, s2.found && same(f, field), `${JSON.stringify(s2)}; field A ${f[0]}, B ${f[1]}`);
    await enemyMoves(d, HARMLESS);
  };
  const harmlessTurn = async (d) => { await chooseMove(d, d.A, 0, 0); await chooseMove(d, d.B, 2, 0); };

  await run(1, [TREECKO, GROVYLE], [MUDKIP, MARSHTOMP], async (d, tag) => {
    await lend(d, tag, 'A', MARSHTOMP, `4:${MARSHTOMP} 3:${MUDKIP}`);
    await dying(d, 2);
    await harmlessTurn(d);
    let r = await afterFaint(d, { B: GROVYLE }), f = await both(d), ab = await absent(d);
    t.check(`${tag} B's Pokémon faints and B's last one is the one A uses: B is asked and sends out one of A's reserves, the same in both`,
      onlyAsked(r, 'B') && same(f, `4:${MARSHTOMP} 1:${GROVYLE}`) && (ab & 5) === 0, say(r, f, ab));
    const menu = (await d.until(() => actionMenu(d.B, 2), { max: 1200 })) >= 0;
    t.check(`${tag} B chooses what it does on the next turn`, menu, `action menu ${menu}; absent ${await absent(d)}`);
    await enemyMoves(d, HARMLESS);
    // A takes their own back while B's (A's reserve) faints: B's own is free again
    const s = await chooseSwitch(d, d.A, 0, TREECKO);
    if (menu) { await dying(d, 2); await chooseMove(d, d.B, 2, 0); }
    r = await afterFaint(d, { B: MARSHTOMP }); f = await both(d); ab = await absent(d);
    t.check(`${tag} A sends out their own again and the one B was using faints: B is asked and gets their own back`,
      s.found && onlyAsked(r, 'B') && same(f, `0:${TREECKO} 4:${MARSHTOMP}`) && (ab & 5) === 0, say(r, f, ab));
    await ending(t, d, tag, [[TREECKO, true], [GROVYLE, false]], [[MUDKIP, false], [MARSHTOMP, true]]);
  });

  await run(2, [TREECKO, GROVYLE], [MUDKIP, MARSHTOMP, SWAMPERT], async (d, tag) => {
    await lend(d, tag, 'A', MARSHTOMP, `4:${MARSHTOMP} 3:${MUDKIP}`);
    await dying(d, 2);
    await harmlessTurn(d);
    const r = await afterFaint(d, { B: SWAMPERT }), f = await both(d), ab = await absent(d);
    t.check(`${tag} B's Pokémon faints with another of their own in reserve: B is asked and sends it out`,
      onlyAsked(r, 'B') && same(f, `4:${MARSHTOMP} 5:${SWAMPERT}`) && (ab & 5) === 0, say(r, f, ab));
    await ending(t, d, tag, [[TREECKO, true], [GROVYLE, true]], [[MUDKIP, false], [MARSHTOMP, true], [SWAMPERT, true]]);
  });

  await run(3, [TREECKO, GROVYLE], [MUDKIP, MARSHTOMP], async (d, tag) => {
    await lend(d, tag, 'B', GROVYLE, `0:${TREECKO} 1:${GROVYLE}`);
    await dying(d, 0);
    await harmlessTurn(d);
    const r = await afterFaint(d, { A: MARSHTOMP }), f = await both(d), ab = await absent(d);
    t.check(`${tag} A's Pokémon faints and A's last one is the one B uses: A is asked and sends out one of B's reserves, the same in both`,
      onlyAsked(r, 'A') && same(f, `4:${MARSHTOMP} 1:${GROVYLE}`) && (ab & 5) === 0, say(r, f, ab));
    await ending(t, d, tag, [[TREECKO, false], [GROVYLE, true]], [[MUDKIP, true], [MARSHTOMP, true]]);
  });

  await run(4, [TREECKO], [MUDKIP, MARSHTOMP], async (d, tag) => {
    await lend(d, tag, 'A', MARSHTOMP, `4:${MARSHTOMP} 3:${MUDKIP}`);
    await dying(d, 2);
    await harmlessTurn(d);
    let r = await afterFaint(d, { B: TREECKO }), f = await both(d), ab = await absent(d);
    t.check(`${tag} A's only Pokémon is in reserve: B is asked and sends it out`, onlyAsked(r, 'B') && same(f, `4:${MARSHTOMP} 0:${TREECKO}`) && (ab & 5) === 0, say(r, f, ab));
    await enemyMoves(d, HARMLESS);
    if (!(ab & 4)) { await dying(d, 2); await chooseMove(d, d.A, 0, 0); await chooseMove(d, d.B, 2, 0); r = await afterFaint(d, {}); }
    ab = await absent(d);
    t.check(`${tag} it faints too and nothing is left to send: nobody is asked, B watches and the battle goes on`, (await turnSelect(d)) && !r.A && !r.B && (ab & 5) === 4, `asked A ${r.A}, B ${r.B}; absent ${ab}; ${await d.diag()}`);
    // A has nothing standing afterwards: the whiteout heals it (all-fainted-no-battle)
    await ending(t, d, tag, [[TREECKO, null]], [[MUDKIP, false], [MARSHTOMP, true]]);
  });

  await run(5, [TREECKO, GROVYLE], [MUDKIP, MARSHTOMP], async (d, tag) => {
    await lend(d, tag, 'A', MARSHTOMP, `4:${MARSHTOMP} 3:${MUDKIP}`);
    await dying(d, 0); await dying(d, 2);
    await harmlessTurn(d);
    const r = await afterFaint(d, { A: GROVYLE }), f = await both(d), ab = await absent(d);
    t.check(`${tag} both faint at once: A is asked for their own and B, with nothing standing, is not`,
      onlyAsked(r, 'A') && f[0].startsWith(`1:${GROVYLE} `) && f[1].startsWith(`1:${GROVYLE} `) && (ab & 5) === 4, say(r, f, ab));
    // B has nothing standing afterwards: the whiteout heals it
    await ending(t, d, tag, [[TREECKO, true], [GROVYLE, true]], [[MUDKIP, null], [MARSHTOMP, null]]);
  });

  const DOWN = msgRe('note.all_down');
  const told = (d) => ['A', 'B'].map((w) => d[w].logs.filter((l) => DOWN.test(l)).length).join('/');
  const reserveFor = async (d, tag, species, field) => { // B's faints and B sends out one of A's
    await dying(d, 2); await harmlessTurn(d);
    const r = await afterFaint(d, { B: species }), f = await both(d), ab = await absent(d);
    t.check(`${tag} B's faints: B sends out one of A's`, onlyAsked(r, 'B') && same(f, field) && (ab & 5) === 0, say(r, f, ab));
    await enemyMoves(d, HARMLESS);
  };

  await run(6, [TREECKO, GROVYLE], [MUDKIP, MARSHTOMP], async (d, tag) => {
    await lend(d, tag, 'A', MARSHTOMP, `4:${MARSHTOMP} 3:${MUDKIP}`);
    await dying(d, 0); await dying(d, 2, true);
    await enemyMoves(d, KO_MOVE);
    await chooseMove(d, d.A, 0, 0);
    await d.until(async () => ((await d.B.r32(A.gBattleControllerExecFlags)) & 0x40) !== 0, { max: 600 });
    const pin = await pinTargets(d, { 1: 2, 3: 2 });
    await chooseMove(d, d.B, 2, 0);
    let r = await afterFaint(d, { A: TREECKO, B: GROVYLE }), f = await both(d), ab = await absent(d);
    if (K.CFRU_PAYDAY_NEWBS) { // Radical Red asks for every replacement at the end of the turn: as (5), B has nothing standing by then
      t.check(`${tag} a hit takes B's and the poison A's in one turn: A is asked for their own, B, with nothing standing, is told once`,
        pin.ok && onlyAsked(r, 'A') && same(f, `0:${TREECKO} 3:${MUDKIP}`) && (ab & 5) === 4 && told(d) === '0/1', `${say(r, f, ab)}; targets ${pin.text}; told A/B ${told(d)}`);
      await ending(t, d, tag, [[TREECKO, true], [GROVYLE, true]], [[MUDKIP, null], [MARSHTOMP, null]]);
      return;
    }
    t.check(`${tag} a hit takes B's and the poison A's in one turn: each is asked once and both stand`,
      pin.ok && r.A && r.B && r.picks.length === 2 && r.picks.every((p) => p.found) && same(f, `0:${TREECKO} 1:${GROVYLE}`) && (ab & 5) === 0, `${say(r, f, ab)}; targets ${pin.text}`);
    t.check(`${tag} B commands A's: nobody is told theirs are all down`, told(d) === '0/0', `told A/B ${told(d)}`);
    await enemyMoves(d, HARMLESS);
    await dying(d, 2); await harmlessTurn(d);
    r = await afterFaint(d, {}); ab = await absent(d);
    t.check(`${tag} that one faints and nothing is left to send: nobody is asked, and now B is told, once`, (await turnSelect(d)) && !r.A && !r.B && (ab & 5) === 4 && told(d) === '0/1', `asked A ${r.A}, B ${r.B}; absent ${ab}; told A/B ${told(d)}`);
    await ending(t, d, tag, [[TREECKO, true], [GROVYLE, false]], [[MUDKIP, null], [MARSHTOMP, null]]);
  });

  await run(7, [TREECKO], [MUDKIP, MARSHTOMP], async (d, tag) => {
    await lend(d, tag, 'A', MARSHTOMP, `4:${MARSHTOMP} 3:${MUDKIP}`);
    await reserveFor(d, tag, TREECKO, `4:${MARSHTOMP} 0:${TREECKO}`);
    await dying(d, 0); await harmlessTurn(d);
    const r = await afterFaint(d, {}), ab = await absent(d);
    t.check(`${tag} the one A uses faints with A's only one on B's side: nobody is asked, the battle goes on with B`, (await turnSelect(d)) && !r.A && !r.B && (ab & 5) === 1 && told(d) === '0/0',
      `asked A ${r.A}, B ${r.B}; absent ${ab}; told A/B ${told(d)}; ${await d.diag()}`);
    await ending(t, d, tag, [[TREECKO, true]], [[MUDKIP, null], [MARSHTOMP, null]]);
  });

  const leaves = (n, name, move) => run(n, [TREECKO, GROVYLE], [[MUDKIP, { moves: [[HARMLESS, 40], [KO_MOVE, 35], [move, 40]] }], MARSHTOMP], async (d, tag) => {
    await lend(d, tag, 'A', MARSHTOMP, `4:${MARSHTOMP} 3:${MUDKIP}`);
    await chooseMove(d, d.A, 0, 0); await chooseMove(d, d.B, 2, 2);
    let r = await afterFaint(d, { B: GROVYLE }), f = await both(d), ab = await absent(d);
    t.check(`${tag} B leaves with ${name} while A uses its last one: B picks one of A's`, onlyAsked(r, 'B') && same(f, `4:${MARSHTOMP} 1:${GROVYLE}`) && (ab & 5) === 0, say(r, f, ab));
    await enemyMoves(d, HARMLESS);
    await dying(d, 2); await harmlessTurn(d);
    r = await afterFaint(d, { B: MUDKIP }); f = await both(d); ab = await absent(d);
    t.check(`${tag} that one faints: B is asked and gets its own back`, onlyAsked(r, 'B') && same(f, `4:${MARSHTOMP} 3:${MUDKIP}`) && (ab & 5) === 0, say(r, f, ab));
    await ending(t, d, tag, [[TREECKO, true], [GROVYLE, false]], [[MUDKIP, true], [MARSHTOMP, true]]);
  });
  await leaves(8, 'Baton Pass', BATON_PASS);
  if (PLACE.uTurn) await leaves(9, 'U-turn', PLACE.uTurn);

  await run(10, [TREECKO, GROVYLE], [MUDKIP, MARSHTOMP], async (d, tag) => {
    await lend(d, tag, 'A', MARSHTOMP, `4:${MARSHTOMP} 3:${MUDKIP}`);
    await reserveFor(d, tag, GROVYLE, `4:${MARSHTOMP} 1:${GROVYLE}`);
    await putItems(d.A, REVIVE, 1);
    const open = (await openBag(d, d.A, 0)) && (await openParty(d, d.A));
    for (let i = 0; i < 8 && (await speciesAt(d.A, await d.A.r8(PARTY_MENU + 9))) !== MUDKIP; i++) await tap(d, d.A, KEY[PLACE.partyNext ?? 'DOWN']);
    await tap(d, d.A, KEY.A, 100);
    for (let i = 0; i < 12 && !(await inMain(d.A)); i++) await tap(d, d.A, KEY.A, 60);
    await dying(d, 2); await chooseMove(d, d.B, 2, 0);
    const r = await afterFaint(d, { B: MUDKIP }), f = await both(d), ab = await absent(d);
    t.check(`${tag} A revives B's own, then the one B uses faints: B is asked and gets its own back`, open && onlyAsked(r, 'B') && same(f, `4:${MARSHTOMP} 3:${MUDKIP}`) && (ab & 5) === 0, `bag and party ${open}; ${say(r, f, ab)}`);
    await ending(t, d, tag, [[TREECKO, true], [GROVYLE, false]], [[MUDKIP, true], [MARSHTOMP, true]]);
  });

  const EXP = 125125, L50 = 117360; // Medium Slow: level 51 is at 125126
  const levelAt = (e, i) => e.r8(PLAYER_PARTY + i * MON.bytes + MON.level);
  await run(11, [TREECKO, [GROVYLE, { exp: EXP }]], [MUDKIP, [MARSHTOMP, { exp: EXP }]], async (d, tag) => {
    await lend(d, tag, 'A', MARSHTOMP, `4:${MARSHTOMP} 3:${MUDKIP}`);
    await reserveFor(d, tag, GROVYLE, `4:${MARSHTOMP} 1:${GROVYLE}`);
    await ending(t, d, tag, [[TREECKO, true], [[GROVYLE, SCEPTILE], true]], [[MUDKIP, false], [[MARSHTOMP, SWAMPERT], true]]); // past their level already: they evolve at home (not on FireRed without the National Dex)
    const lv = [await levelAt(d.A, 0), await levelAt(d.A, 1), await levelAt(d.B, 0), await levelAt(d.B, 1)];
    t.check(`${tag} the two that fought level up at home, the others stay (${L50} is level 50)`, lv.join() === '50,51,50,51', `levels at home A ${lv.slice(0, 2)}, B ${lv.slice(2)}`);
  });

  await run(12, [TREECKO, GROVYLE], [MUDKIP, MARSHTOMP], async (d, tag) => {
    await lend(d, tag, 'A', MARSHTOMP, `4:${MARSHTOMP} 3:${MUDKIP}`);
    await reserveFor(d, tag, GROVYLE, `4:${MARSHTOMP} 1:${GROVYLE}`);
    const attack = () => d.A.r8(A.gBattleMons + 2 * BM.bytes + BM.stages + 1);
    await putItems(d.B, K.ITEM_X_ATTACK ?? 75, 1);
    const before = await attack(), open = await openBag(d, d.B, 2);
    await tap(d, d.B, KEY.A, 40); await tap(d, d.B, KEY.A, 150);
    for (let i = 0; i < 10 && !(await inMain(d.B)); i++) await tap(d, d.B, KEY.A, 60);
    await d.step(60);
    const after = await attack(), left = await d.B.r16(await bagAt(d.B));
    t.check(`${tag} B's X Attack on A's Pokémon goes up where the battle runs`, open && left === 0 && after === before + (PLACE.xStages ?? 1), `bag ${open}, item left ${left}; Attack stage in A ${before} -> ${after}`);
    await chooseMove(d, d.A, 0, 0);
    await ending(t, d, tag, [[TREECKO, true], [GROVYLE, true]], [[MUDKIP, false], [MARSHTOMP, true]]);
  });

  const L4 = { level: 4, exp: 64 };
  await run(13, [[TREECKO, L4]], [[MUDKIP, L4], [MARSHTOMP, L4]], async (d, tag) => {
    await enemyMoves(d, ROAR);
    for (let i = 0; i < 4; i++) await d.A.w16(A.gBattleMons + 3 * BM.bytes + BM.moves + 2 * i, HARMLESS); // one Roar: a second would bring A's back
    await chooseMove(d, d.A, 0, 0);
    await d.until(async () => ((await d.B.r32(A.gBattleControllerExecFlags)) & 0x40) !== 0, { max: 600 });
    const pin = await pinTargets(d, { 1: 0 });
    await chooseMove(d, d.B, 2, 0);
    await waitTurn(d, { fresh: true });
    let f = await both(d);
    t.check(`${tag} Roar sends out B's last one on A's side`, pin.ok && same(f, `4:${MARSHTOMP} 3:${MUDKIP}`), `field A ${f[0]}, B ${f[1]}; target ${pin.text}`);
    await enemyMoves(d, HARMLESS);
    await reserveFor(d, tag, TREECKO, `4:${MARSHTOMP} 0:${TREECKO}`);
  });
}
