// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-empty-side: Pokémon that faint in the same turn when one side of the field is already empty from an earlier turn. Whoever
// has a Pokémon left is asked for it once, the empty side stays empty unless a Revive gave it somebody, and both games keep the same
// team with nobody repeated.
// (1) A's only Pokémon fell the turn before; B's lead and an opponent faint together. (2) As (1), with B's Revive on A's Pokémon in that
// same turn: it is back on the field and B sends out its only living reserve. (3) Both use a Revive in the same turn, each on the
// other's fainted reserve, and both leads faint: each sends out the revived one. (4) Three Pokémon each, all of A's fainted: B's Revive on
// A's reserve, and B's lead and an opponent faint in that turn: A comes back in with it. (5) The side already empty is an opponent's.
// (6) As (4) against a wild pair, with a wild Pokémon falling beside B's lead. (7) As (1), and the Pokémon B sends out faints at once on the
// spikes: B is asked again in that same turn. In (6) Radical Red left A's side empty while a wild pair kept its own function.
// Radical Red asked its own "nobody left?" function when a faint is handled, not the shared team's rule (faint_none in
// patches/games/frlg.c): it took A's empty side for one with a replacement, and (1) left B's battler on party slot 29, an empty Pokémon on
// A's side and the guest's team with repeated Pokémon, whose party screen then refused every choice.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon) and Revives; the reserves that must be down
// at 0 HP; in the master, the Pokémon that must faint at 1 HP and poisoned, the opponents only with Growl. Single legs: COOP_EMPTY=1,3
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, givePokemon, BM, MON, PLAYER_PARTY } from '../lib/game.mjs';
import { fn, sym, PLACE, SPECIES } from '../lib/addr.mjs';
import { ABSENT, GROWL, TACKLE, PARTY_MENU, strong, startBattle, waitTurn, enemyMoves, chooseMove, pickInMenu, turnSelect, party, last, fightToEnd, speciesAt, actionMenu, tap, inMain } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter } from './wild-pair-battle.mjs';
import { putItems, openBag, openParty, REVIVE } from './pair-battle-revive.mjs';

export const title = 'Pokémon that faint together with one side already empty: each one left is replaced once, with and without a Revive';
// runs on a record that is not playable yet too, under the bench-only unlock (harness/run.mjs)
export const unlocked = true;

const CB2_PARTY_MENU = fn('CB2_UpdatePartyMenu');
const { TREECKO, GROVYLE, MUDKIP, MARSHTOMP, ZIGZAGOON, WURMPLE } = SPECIES;
const POISON = 8;

async function battlers(d) {
  const x = await d.A.rr(A.gBattlerPartyIndexes, 8), m = await d.A.rr(A.gBattleMons, BM.bytes * 4), absent = await d.A.r8(ABSENT);
  return [0, 1, 2, 3].map((b) => ({ slot: x.readUInt16LE(b * 2), species: m.readUInt16LE(b * BM.bytes + BM.species), hp: m.readUInt16LE(b * BM.bytes + BM.hp), out: (absent & (1 << b)) !== 0 }));
}
const six = async (e) => { const s = []; for (let i = 0; i < 6; i++) s.push(await speciesAt(e, i)); return s; };
const sorted = (l) => l.filter(Boolean).sort((a, b) => a - b).join(',');
async function faint(d, b) {
  await d.A.w16(A.gBattleMons + b * BM.bytes + BM.hp, 1);
  await d.A.w32(A.gBattleMons + b * BM.bytes + BM.status1, POISON);
}
// a wild pair in the original games: "Use next Pokémon?" (yesnobox, 0x67) waits for the master's yes; Radical Red does not ask
async function sayYes(d) {
  const at = await d.A.r32(sym('gBattlescriptCurrInstr'));
  if (at >>> 24 === 8 && (await d.A.r8(at)) === 0x67) await tap(d, d.A, KEY.A);
}
// battler b's player uses a Revive on the Pokémon of that species
async function revive(d, e, b, species) {
  if (!(await openBag(d, e, b)) || !(await openParty(d, e))) return false;
  const at = async () => speciesAt(e, await e.r8(PARTY_MENU + 9));
  for (let i = 0; i < 8 && (await at()) !== species; i++) await tap(d, e, KEY[PLACE.partyNext ?? 'DOWN']);
  if ((await at()) !== species) return false;
  await tap(d, e, KEY.A, 100);
  for (let i = 0; i < 12 && !(await inMain(e)); i++) await tap(d, e, KEY.A, 60);
  return inMain(e);
}

export default async function (t, states) {
  const why = PLACE.pairWhy ?? PLACE.poolWhy;
  if (why) { t.note(`not on this game yet: ${why}`); return; }
  const want = (n) => !process.env.COOP_EMPTY || process.env.COOP_EMPTY.split(',').includes(String(n));

  // teamA, teamB: species, the lead first; dead: reserves already down; gone: the battler emptied the turn before (null: none)
  // items: [battler, species revived] in the turn under test; down: who faints in it; stand: the species on A's and B's side after it
  const leg = async (n, what, { teamA, teamB, dead = [], gone, items = [], down, stand, asked, wild = false, spikes = null }) => {
    if (items.length && PLACE.battleBagWhy) { t.note(`(${n}) not on this game: ${PLACE.battleBagWhy}`); return; }
    const d = await Duo.start(wild ? { stateA: states.littleroot, stateB: states.littleroot } : { stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      const mv = [[GROWL, 40], [TACKLE, 35]];
      for (const [e, team] of [[d.A, teamA], [d.B, teamB]]) {
        for (const [slot, s] of team.entries()) await givePokemon(e, strong(s, mv, { slot, count: team.length }));
        await putItems(e, REVIVE, 2);
      }
      const wantA = await party(d.A), wantB = await party(d.B), all = sorted([...teamA, ...teamB]);
      let began;
      if (wild) { await bothToRoute101(d); began = (await encounter(d, d.A)) >= 0 && (await waitTurn(d, { max: 3 * 3600 })); } else began = await startBattle(d);
      for (const e of [d.A, d.B]) for (let i = 0; i < 6; i++) if (dead.includes(await speciesAt(e, i))) await e.w16(PLAYER_PARTY + i * MON.bytes + MON.hp, 0);
      await enemyMoves(d, GROWL);
      const lead = await battlers(d);
      const half = (b) => (lead[b].slot < 3 ? [0, 1, 2] : [3, 4, 5]);
      let ready = began;
      if (gone !== null) {
        if (gone & 1) for (const i of half(gone)) if (i !== lead[gone].slot) await d.A.w16(A.gEnemyParty + i * MON.bytes + MON.hp, 0);
        await faint(d, gone);
        await chooseMove(d, d.A, 0, 0); await chooseMove(d, d.B, 2, 0);
        if (wild) { await d.until(async () => !(await turnSelect(d)), { max: 3600 }); for (let i = 0; i < 400 && !(await turnSelect(d)); i++) { await sayYes(d); await d.step(20); } }
        ready = ready && (await waitTurn(d, { fresh: !wild, max: 4 * 3600 })) && (await battlers(d))[gone].out;
        await d.step(60); await enemyMoves(d, GROWL);
      }
      if (spikes) { // (gSideTimers comes 6 bytes after gSideStatuses, spikesAmount at +10) three layers on the players' side, and the one sent out onto them at 1 HP
        await d.A.w16(sym('gSideStatuses'), (await d.A.r16(sym('gSideStatuses'))) | 0x10); await d.A.w8(sym('gSideStatuses') + 16, 3);
        for (const e of [d.A, d.B]) for (let i = 0; i < 6; i++) if ((await speciesAt(e, i)) === spikes) await e.w16(PLAYER_PARTY + i * MON.bytes + MON.hp, 1);
      }
      for (const b of down) await faint(d, b);
      for (const [e, b] of [[d.A, 0], [d.B, 2]]) {
        const it = items.find((x) => x[0] === b);
        if (it) ready = (await revive(d, e, b, it[1])) && ready;
        else if (b !== gone && ((await d.until(() => actionMenu(e, b), { max: 1800 })) >= 0)) await chooseMove(d, e, b, 0);
      }

      // until the next turn's selection: each player chooses when its party screen opens
      // (a Revive copies the party's HP back to the field, so whoever has to faint is set again until it does)
      const menus = [0, 0], picks = [], from = (await battlers(d)).map((x) => x.slot); let next = false, left = false;
      for (let i = 0; i < 1500 && !next && Math.max(...menus) < 3; i++) {
        for (const [k, e] of [d.A, d.B].entries()) if ((await e.r32(A.gMain + 4)) === CB2_PARTY_MENU) { menus[k]++; picks.push(JSON.stringify(await pickInMenu(d, e, spikes && menus[k] === 1 ? spikes : stand[k]))); }
        const sel = await turnSelect(d);
        if (!sel) left = true;
        if (!sel) for (const [b, x] of (await battlers(d)).entries()) if (down.includes(b) && x.slot === from[b] && x.hp > 1) await faint(d, b);
        if (wild && !sel) await sayYes(d);
        next = left && sel;
        await d.step(20);
      }
      await d.step(90);
      const f = await battlers(d), pa = await six(d.A), pb = await six(d.B);
      const got = `field ${f.map((x) => (x.out ? 'empty' : `${x.slot}:${x.species}:${x.hp}`)).join(' ')}; screens A ${menus[0]}, B ${menus[1]} ${picks.join(' ')}; party A ${pa}, B ${pb}`;
      t.check(`(${n}) ${what}: the next turn comes`, ready && next, `${ready ? '' : 'SETUP MISSING; '}${got}${next ? '' : `; ${(await d.diag()).slice(0, 700)}`}`);
      t.check(`(${n}) each side has the right Pokémon, chosen once by whoever had to`,
        [0, 2].every((b) => { const x = f[b], s = stand[b / 2]; return s === null ? x.out : !x.out && x.slot < 6 && x.species === s && x.hp > 0 && pa[x.slot] === s; }) && menus.join() === asked.join(),
        `wanted ${stand.join(' and ')}, screens ${asked.join(' and ')}; ${got}`);
      t.check(`(${n}) every opponent with a reserve stands and an empty side stays empty`,
        [1, 3].every((b) => { const x = f[b]; return b === gone || (wild && down.includes(b)) ? x.out : !x.out && x.species > 0 && x.hp > 0 && half(b).includes(x.slot) && (x.slot !== lead[b].slot) === down.includes(b); }), got);
      t.check(`(${n}) both games hold the whole team and nobody twice`, sorted(pa) === all && sorted(pb) === all, `wanted ${all}; ${got}`);
      if (!next) return;
      for (let i = 0; i < 6; i++) if ((await d.A.r16(A.gEnemyParty + i * MON.bytes + MON.hp)) > 0) await d.A.w16(A.gEnemyParty + i * MON.bytes + MON.hp, 1);
      for (const b of [1, 3]) if (!f[b].out && f[b].hp > 0) await d.A.w16(A.gBattleMons + b * BM.bytes + BM.hp, 1);
      const presses = await fightToEnd(d, { max: PLACE.fightMax ?? 1500, each: () => enemyMoves(d, GROWL) });
      const rA = await last(d.A), rB = await last(d.B), endA = await party(d.A), endB = await party(d.B);
      t.check(`(${n}) they win in both and each one goes back with their Pokémon`, rA === '1' && rB === '1' && endA === wantA && endB === wantB,
        `result A ${rA}, B ${rB} (${presses} presses); teams A ${endA}, B ${endB}`);
    } finally { await d.close(); }
  };

  if (want(1)) await leg(1, 'A has nobody left; B\'s lead and an opponent faint together',
    { teamA: [TREECKO], teamB: [MUDKIP, MARSHTOMP], gone: 0, down: [2, 3], stand: [null, MARSHTOMP], asked: [0, 1] });
  if (want(2)) await leg(2, 'B revives A\'s only Pokémon and loses its lead and an opponent in that turn',
    { teamA: [TREECKO], teamB: [MUDKIP, MARSHTOMP], gone: 0, items: [[2, TREECKO]], down: [2, 3], stand: [TREECKO, MARSHTOMP], asked: [0, 1] });
  if (want(3)) await leg(3, 'both revive the other\'s reserve in the same turn and both leads faint',
    { teamA: [TREECKO, GROVYLE], teamB: [MUDKIP, MARSHTOMP], dead: [GROVYLE, MARSHTOMP], gone: null, items: [[0, MARSHTOMP], [2, GROVYLE]], down: [0, 2], stand: [GROVYLE, MARSHTOMP], asked: [1, 1] });
  if (want(4)) await leg(4, 'three each: B revives a reserve of A\'s, who had nobody left, and loses its lead and an opponent in that turn',
    { teamA: [TREECKO, GROVYLE, ZIGZAGOON], teamB: [MUDKIP, MARSHTOMP, WURMPLE], dead: [GROVYLE, ZIGZAGOON, WURMPLE], gone: 0, items: [[2, GROVYLE]], down: [2, 3], stand: [GROVYLE, MARSHTOMP], asked: [1, 1] });
  if (want(5)) await leg(5, 'an opponent has nobody left; B\'s lead and the other opponent faint together',
    { teamA: [TREECKO, GROVYLE], teamB: [MUDKIP, MARSHTOMP], gone: 1, down: [2, 3], stand: [TREECKO, MARSHTOMP], asked: [0, 1] });
  if (want(6)) await leg(6, 'a wild pair, A has nobody left; B revives A\'s reserve and loses its lead with a wild Pokémon in that turn',
    { teamA: [TREECKO, GROVYLE], teamB: [MUDKIP, MARSHTOMP], dead: [GROVYLE], gone: 0, items: [[2, GROVYLE]], down: [1, 2], stand: [GROVYLE, MARSHTOMP], asked: [1, 1], wild: true });
  if (want(7)) await leg(7, 'A has nobody left; B\'s lead and an opponent faint together and the one B sends out falls to the spikes',
    { teamA: [TREECKO], teamB: [MUDKIP, MARSHTOMP, WURMPLE], gone: 0, down: [2, 3], stand: [null, WURMPLE], asked: [0, 2], spikes: MARSHTOMP });
}
