// SPDX-License-Identifier: GPL-3.0-or-later

// pair-double-ko: several Pokémon of a pair battle fall on the same turn.
// (1) wild and (2) trainer: each player's only Pokémon and both foes fall together (A's Explosion hits all the others): a draw,
//     which the pair loses. Both games close the battle, run the whiteout, heal their own party and halve their own money; the
//     trainer is not marked defeated.
// (3) wild and (4) trainer: both actives fall on the same turn (poison) with a reserve each: each game opens the party screen for
//     its own reserve, both see the same field, and they win. The partner's reserve is refused there: both choose at once, and
//     could send out the same Pokémon.
// (5) wild and (6) trainer: an ordinary switch with the same parties: each party screen reaches the four Pokémon, and each player's
//     own reserve comes out.
// (7) wild and (8) trainer: both switch to the same Pokémon in one turn, (7) on the same frame, (8) the guest first and the host after:
//     it comes out once, the other player chooses again.
// (9) wild and (10) trainer: three Pokémon in all, one player with a reserve and the other with a single one. (9) both actives fall
//     and only the guest has a reserve; (10) only the host's falls, the guest's single one stands. No empty slot comes before a
//     Pokémon on the party screen (the game counts the party up to the first one), the reserve comes out and they win.
// (3), (4), (7) and (8) end with the joint save and the Continue of both files: each player's own two Pokémon, nothing twice or lost.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon), HP of the foes, poison.
// Single sections: COOP_DKO=1,2,3,4,5,6,7,8,9,10
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, MON, PLAYER_PARTY_COUNT, givePokemon, flag, inOverworld } from '../lib/game.mjs';
import { startBattle, enemyMoves, chooseMove, fightToEnd, waitTurn, pickInMenu, chooseSwitch, speciesAt, tap, both, strong, pairState, last, CB2_PARTY_MENU, PARTY_MENU, ACTION_CURSOR, ABSENT, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter, money } from './wild-pair-battle.mjs';
import { team, healed, settle } from './all-fainted-no-battle.mjs';
import { saveFromMenu } from './joint-save.mjs';
import { continueGame } from './reset-without-saving.mjs';
import { PLACE, SPECIES, K } from '../lib/addr.mjs';

export const title = 'double KO in a pair battle: everyone at once (draw, both white out) and both actives with reserves (each sends their own)';
export const unlocked = true;

const { TREECKO, MUDKIP, GROVYLE, MARSHTOMP } = SPECIES;
const EXPLOSION = 153, HARMLESS = PLACE.harmlessMove ?? GROWL, KO_MOVE = PLACE.finishMove ?? TACKLE;
const DREW = '3', WON = '1';
const bm = (b) => A.gBattleMons + b * BM.bytes;

// into the battle, at the first turn selection
async function enter(d, wild) {
  if (!wild) return startBattle(d);
  await bothToRoute101(d);
  if ((await encounter(d, d.A)) < 0) return false;
  return waitTurn(d);
}
// the opponents: the two on the field stay, the rest of their parties has no HP
async function onlyActiveFoes(d) {
  const x = await d.A.rr(A.gBattlerPartyIndexes, 8), out = [x.readUInt16LE(2), x.readUInt16LE(6)];
  // one party per side or two halves of 3: on a shared party slots differ, on halves they are 0 and 3
  for (let i = 0; i < 6; i++) if (!out.includes(i)) await d.A.w16(A.gEnemyParty + i * MON.bytes + MON.hp, 0);
}

async function allAtOnce(t, states, wild) {
  const tag = wild ? '(1 wild)' : '(2 trainer)';
  const state = wild ? states.littleroot : states.route102;
  const d = await Duo.start({ stateA: state, stateB: state });
  try {
    await d.connect();
    await givePokemon(d.A, strong(TREECKO, [[EXPLOSION, 5], [HARMLESS, 40]]));
    await givePokemon(d.B, strong(MUDKIP, [[HARMLESS, 40], [KO_MOVE, 35]]));
    const m0 = [await money(d.A), await money(d.B)];
    const ok = await enter(d, wild);
    t.check(`${tag} the pair battle starts`, ok && (await pairState(d.A)) === 'battle', `A ${await pairState(d.A)}, B ${await pairState(d.B)}`);
    await enemyMoves(d, HARMLESS);
    if (!wild) await onlyActiveFoes(d);
    for (const b of [1, 2, 3]) await d.A.w16(bm(b) + BM.hp, 1);
    t.note('invented setup: A with a Treecko with Explosion, B with a Mudkip; the two foes and B\'s Mudkip at 1 HP');
    await chooseMove(d, d.A, 0, 0); await chooseMove(d, d.B, 2, 0);
    const n = await fightToEnd(d, { max: 1500 });
    const sa = await settle(d, d.A), sb = await settle(d, d.B);
    await d.step(60);
    const out = [await last(d.A), await last(d.B)];
    t.check(`${tag} both games close the battle as a draw`, n < 1500 && out[0] === DREW && out[1] === DREW, `presses ${n}, outcome A ${out[0]} B ${out[1]}; ${await d.diag()}`);
    const ta = await team(d.A), tb = await team(d.B), m1 = [await money(d.A), await money(d.B)];
    t.check(`${tag} both keep their own Pokémon, healed by the whiteout`, ta.length === 1 && tb.length === 1 && ta[0].sp === TREECKO && tb[0].sp === MUDKIP && healed(ta) && healed(tb),
      `A ${JSON.stringify(ta)}, B ${JSON.stringify(tb)}; settle ${sa.rounds}/${sb.rounds}`);
    // money_loss 50 (the default, lib/rules.lua): half of what the original takes (half the money), so a quarter
    t.check(`${tag} both lose the pair's share of their money`, m0.every((m, i) => m1[i] === m - Math.floor((m - Math.floor(m / 2)) / 2)), `before ${m0}, after ${m1}`);
    t.check(`${tag} both are free in the world with no pair battle`, (await inOverworld(d.A)) && (await inOverworld(d.B)) && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil', await d.diag());
    if (!wild) t.check(`${tag} the trainer is not marked defeated`, !(await flag(d.A, PLACE.trainer.flag)) && !(await flag(d.B, PLACE.trainer.flag)), '');
  } finally { await d.close(); }
}

const inMenu = async (e) => (await e.r32(A.gMain + 4)) === CB2_PARTY_MENU;
const NEXT = KEY[PLACE.partyNext ?? 'DOWN'];
const underCursor = async (e) => { const slot = await e.r8(PARTY_MENU + 9); return slot < 6 ? speciesAt(e, slot) : 0; };
async function cursorTo(d, e, species) {
  for (let k = 0; k < 9 && (await underCursor(e)) !== species; k++) await tap(d, e, NEXT);
  return (await underCursor(e)) === species;
}
// every species the open party screen's cursor stops on in one round
async function reach(d, e) {
  const seen = new Set();
  for (let k = 0; k < 9; k++) { seen.add(await underCursor(e)); await tap(d, e, NEXT); } // six slots, CANCEL and back
  seen.delete(0);
  return sorted([...seen]);
}
const sorted = (l) => l.sort((a, b) => a - b).join(',');
// tries to send out `species` from the open party screen: true if the game refuses it (the screen stays open)
async function refused(d, e, species, presses = 4) {
  if (!(await cursorTo(d, e, species))) return false;
  await tap(d, e, KEY.A, 40); await tap(d, e, KEY.A, 200);
  if (!(await inMenu(e))) return false;
  for (let i = 0; i < presses; i++) await tap(d, e, KEY.B, 40); // the refusal's text
  return inMenu(e);
}
async function openSwitch(d, e, b) {
  const c = await e.r8(ACTION_CURSOR + b);
  if (c & 1) await tap(d, e, KEY.LEFT);
  if (!(c & 2)) await tap(d, e, KEY.DOWN);
  await tap(d, e, KEY.A, 20);
  const open = await d.until(() => inMenu(e), { max: 300 });
  await d.step(120);
  return open >= 0;
}
// A with Treecko and Grovyle, B with Mudkip and Marshtomp; hp: the two leads'
async function twoEach(d, hp) {
  const lead = { level: 50, exp: 117360, stat: 300, moves: [[HARMLESS, 40]], ...PLACE.pair?.strong, hp };
  const reserve = [[HARMLESS, 40], [KO_MOVE, 35]];
  await givePokemon(d.A, { ...lead, species: TREECKO, slot: 0, count: 2 });
  await givePokemon(d.A, strong(GROVYLE, reserve, { slot: 1, count: 2 }));
  await givePokemon(d.B, { ...lead, species: MUDKIP, slot: 0, count: 2 });
  await givePokemon(d.B, strong(MARSHTOMP, reserve, { slot: 1, count: 2 }));
}
const OWN = [[TREECKO, GROVYLE], [MUDKIP, MARSHTOMP]].map((l) => sorted([...l]));
const parties = async (d) => [await team(d.A), await team(d.B)].map((p) => sorted(p.map((m) => m.sp)));

// fn(d, sav) in a pair of games that keep their save files; then the files alone, continued in two fresh games
async function withSaves(t, tag, state, fn) {
  const dir = mkdtempSync(join(tmpdir(), 'dko-')), sav = { savA: join(dir, 'A.sav'), savB: join(dir, 'B.sav') };
  try {
    let d = await Duo.start({ stateA: state, stateB: state, ...sav }), saved;
    try {
      await d.connect();
      await fn(d);
      const p = await parties(d);
      t.check(`${tag} after the battle each party is the player's own two Pokémon`, p.every((x, i) => x === OWN[i]), `A ${p[0]}, B ${p[1]}`);
      saved = await saveFromMenu(d, d.A);
      await d.step(180);
    } finally { await d.close(); }
    d = await Duo.start(sav);
    try {
      const back = [await continueGame(d, d.A), await continueGame(d, d.B)], p = await parties(d);
      t.check(`${tag} both saves continue with each player's own two Pokémon`, saved.frames >= 0 && p.every((x, i) => x === OWN[i]),
        `save ${JSON.stringify(saved)}, continue ${JSON.stringify(back)}; A ${p[0]}, B ${p[1]}`);
    } finally { await d.close(); }
  } finally { rmSync(dir, { recursive: true, force: true }); }
}
async function win(t, tag, d) {
  for (const b of [1, 3]) await d.A.w16(bm(b) + BM.hp, 1);
  for (let i = 0; i < 6; i++) await d.A.w16(A.gEnemyParty + i * MON.bytes + MON.hp, 1);
  const n = await fightToEnd(d, { max: PLACE.fightMax ?? 1500, each: () => enemyMoves(d, HARMLESS) });
  const out = [await last(d.A), await last(d.B)];
  t.check(`${tag} the pair wins and both are back in the world`, n < (PLACE.fightMax ?? 1500) && out[0] === WON && out[1] === WON, `presses ${n}, outcome A ${out[0]} B ${out[1]}; ${await d.diag()}`);
}
async function starts(t, tag, d, wild) {
  const ok = await enter(d, wild);
  t.check(`${tag} the pair battle starts`, ok && (await pairState(d.A)) === 'battle', `A ${await pairState(d.A)}, B ${await pairState(d.B)}`);
}

async function ordinarySwitch(t, states, wild) {
  const tag = wild ? '(5 wild)' : '(6 trainer)', state = wild ? states.littleroot : states.route102;
  const d = await Duo.start({ stateA: state, stateB: state });
  try {
    await d.connect();
    await twoEach(d, 200);
    await starts(t, tag, d, wild);
    await enemyMoves(d, HARMLESS);
    const all = sorted([TREECKO, GROVYLE, MUDKIP, MARSHTOMP]), got = [], s = [];
    for (const [e, b, own] of [[d.A, 0, GROVYLE], [d.B, 2, MARSHTOMP]]) {
      await openSwitch(d, e, b);
      got.push(await reach(d, e));
      s.push(await pickInMenu(d, e, own));
    }
    t.check(`${tag} each party screen reaches the four Pokémon`, got.every((g) => g === all), `A ${got[0]}, B ${got[1]}, expected ${all}`);
    await waitTurn(d, { fresh: true });
    const f = await both(d);
    t.check(`${tag} each player's own reserve comes out, the same in both games`, f[0] === f[1] && f[0].endsWith(`:${MARSHTOMP}`) && f[0].includes(`:${GROVYLE} `),
      `menus ${JSON.stringify(s)}; A ${f[0]}, B ${f[1]}`);
  } finally { await d.close(); }
}

async function sameSwitch(t, states, wild) {
  const tag = wild ? '(7 wild)' : '(8 trainer)';
  await withSaves(t, tag, wild ? states.littleroot : states.route102, async (d) => {
    await twoEach(d, 200);
    await starts(t, tag, d, wild);
    await enemyMoves(d, HARMLESS);
    let again = [];
    if (wild) {
      const ready = [];
      for (const [e, b] of [[d.A, 0], [d.B, 2]]) ready.push((await openSwitch(d, e, b)) && (await cursorTo(d, e, GROVYLE)));
      for (const wait of [40, 300]) { // the Pokémon, then SHIFT, on the same frame in both games
        await d.A.keys(KEY.A); await d.B.keys(KEY.A); await d.step(4);
        await d.A.keys(0); await d.B.keys(0); await d.step(wait);
      }
      // the master's turn selection: whoever is before the party screen's answer is choosing again
      const st = [await d.A.r8(A.gBattleCommunication), await d.A.r8(A.gBattleCommunication + 2)];
      again = [[d.A, 0], [d.B, 2]].filter((_, i) => st[i] < K.STATE_WAIT_ACTION_CONFIRMED_STANDBY - 1);
      t.check(`${tag} of two equal choices on the same frame one stands and the other player chooses again`, ready.every(Boolean) && again.length === 1, `cursors ${ready}, states ${st}`);
      for (const [e, b] of again) await chooseSwitch(d, e, b, MARSHTOMP);
    } else {
      const first = await chooseSwitch(d, d.B, 2, GROVYLE), open = await openSwitch(d, d.A, 0);
      const no = open && await refused(d, d.A, GROVYLE, 1);
      t.check(`${tag} the host cannot switch to the Pokémon the guest has already chosen`, first.found && no, `guest ${JSON.stringify(first)}, host's screen ${open}, refused ${no}`);
      if (await inMenu(d.A)) await pickInMenu(d, d.A, MARSHTOMP);
    }
    await waitTurn(d, { fresh: true });
    const f = await both(d), on = f[0].split(' ').map((x) => x.split(':')[1]);
    t.check(`${tag} two different Pokémon come out, the same in both games`, f[0] === f[1] && sorted(on) === sorted([GROVYLE, MARSHTOMP]), `A ${f[0]}, B ${f[1]}`);
    await win(t, tag, d);
  });
}

async function activesWithReserves(t, states, wild) {
  const tag = wild ? '(3 wild)' : '(4 trainer)';
  await withSaves(t, tag, wild ? states.littleroot : states.route102, async (d) => {
    await twoEach(d, 1);
    t.note('invented setup: A with Treecko and Grovyle, B with Mudkip and Marshtomp; the two leads at 1 HP and poisoned');
    await starts(t, tag, d, wild);
    // poisoned in the battle only: in the party the walk through the grass would faint them first
    for (const b of [0, 2]) { await d.A.w32(bm(b) + (K.BM_STATUS1 ?? 0x4c), 8); await d.A.w16(bm(b) + BM.hp, 1); }
    await enemyMoves(d, HARMLESS);
    await chooseMove(d, d.A, 0, 0); await chooseMove(d, d.B, 2, 0);
    const open = await d.until(async () => (await inMenu(d.A)) && (await inMenu(d.B)), { max: 6000 });
    t.check(`${tag} both actives fall together and each game opens its own party screen`, open >= 0, `A ${await inMenu(d.A)}, B ${await inMenu(d.B)}; ${await d.diag()}`);
    let s = [];
    if (open >= 0) {
      await d.step(120);
      const no = [await refused(d, d.A, MARSHTOMP), await refused(d, d.B, GROVYLE)];
      t.check(`${tag} neither can send out the partner's reserve in place of a fainted one`, no[0] && no[1], `refused: A ${no[0]}, B ${no[1]}`);
      for (const [e, own] of [[d.A, GROVYLE], [d.B, MARSHTOMP]]) s.push((await inMenu(e)) ? await pickInMenu(d, e, own) : { found: false });
      await waitTurn(d);
    }
    const f = await both(d), absent = await d.A.r8(ABSENT);
    t.check(`${tag} both reserves come out, the same in both games`, s.length === 2 && s.every((x) => x.found) && f[0] === f[1] && f[0].endsWith(`:${MARSHTOMP}`) && f[0].includes(`:${GROVYLE} `) && (absent & 5) === 0,
      `menus ${JSON.stringify(s)}; A ${f[0]}, B ${f[1]}; absent ${absent}`);
    await win(t, tag, d);
  });
}

async function threeInAll(t, states, wild) {
  const tag = wild ? '(9 wild)' : '(10 trainer)', state = wild ? states.littleroot : states.route102;
  const d = await Duo.start({ stateA: state, stateB: state });
  try {
    await d.connect();
    await twoEach(d, 200);
    const [e, own, alone, single] = wild ? [d.B, MARSHTOMP, d.A, TREECKO] : [d.A, GROVYLE, d.B, MUDKIP];
    // two moves: fightToEnd puts the move cursor on the second, and on an empty one the game says "no PP left" for ever
    await givePokemon(alone, strong(single, [[HARMLESS, 40], [KO_MOVE, 35]]));
    t.note(`invented setup: ${wild ? 'B' : 'A'} with a reserve, the other player with a single Pokémon`);
    await starts(t, tag, d, wild);
    for (const b of wild ? [0, 2] : [0]) { await d.A.w32(bm(b) + (K.BM_STATUS1 ?? 0x4c), 8); await d.A.w16(bm(b) + BM.hp, 1); }
    await enemyMoves(d, HARMLESS);
    await chooseMove(d, d.A, 0, 0); await chooseMove(d, d.B, 2, 0);
    const open = await d.until(() => inMenu(e), { max: 6000 });
    await d.step(120);
    const shown = [];
    for (let i = 0; i < 6; i++) shown.push(await speciesAt(e, i));
    t.check(`${tag} the party screen opens for the reserve alone, with no empty slot before a Pokémon`,
      open >= 0 && !(await inMenu(alone)) && shown.slice(0, 3).every(Boolean) && !shown.slice(3).some(Boolean), `displays ${shown}, party count ${await e.r8(PLAYER_PARTY_COUNT)}`);
    const s = open >= 0 ? await pickInMenu(d, e, own) : { found: false };
    await waitTurn(d);
    const f = await both(d), absent = await d.A.r8(ABSENT);
    t.check(`${tag} the reserve comes out, the same in both games, and the battle goes on`, s.found && f[0] === f[1] && f[0].includes(`:${own}`) && (absent & 5) === (wild ? 1 : 0),
      `menu ${JSON.stringify(s)}; A ${f[0]}, B ${f[1]}; absent ${absent}`);
    await win(t, tag, d);
  } finally { await d.close(); }
}

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const want = (n) => !process.env.COOP_DKO || process.env.COOP_DKO.split(',').includes(String(n));
  if (want(1) && !PLACE.wildWhy) await allAtOnce(t, states, true);
  if (want(2)) await allAtOnce(t, states, false);
  if (want(3) && !PLACE.wildWhy) await activesWithReserves(t, states, true);
  if (want(4)) await activesWithReserves(t, states, false);
  if (want(5) && !PLACE.wildWhy) await ordinarySwitch(t, states, true);
  if (want(6)) await ordinarySwitch(t, states, false);
  if (want(7) && !PLACE.wildWhy) await sameSwitch(t, states, true);
  if (want(8)) await sameSwitch(t, states, false);
  if (want(9) && !PLACE.wildWhy) await threeInAll(t, states, true);
  if (want(10)) await threeInAll(t, states, false);
}
