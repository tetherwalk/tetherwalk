// SPDX-License-Identifier: GPL-3.0-or-later

// link-multi-battle: a native link multi battle between the two games over the virtual cable. A and B, on
// Route 102, request a battle against Calvin and Rick together: two humans against two computer trainers. Both see the
// same battle, each one commands their own Pokémon, the turns come out equal, it ends cleanly and both return to the world.
// Memory setup (invented, it does not exist in the game): a strong Pokémon in each team (A's Treecko,
// B's Mudkip, level 50, with Pound and high stats) so the battle lasts few turns.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, inOverworld, givePokemon, PLAYER_PARTY, PLAYER_PARTY_COUNT, MON } from '../lib/game.mjs';
import { sym, MAILBOX, K, PLACE, SPECIES } from '../lib/addr.mjs';

export const title = 'pair battle: a link multi battle between the two games over the virtual cable';
// runs on a record that is not playable yet too, under the bench-only unlock (harness/run.mjs)
export const unlocked = true;

const CALVIN_1 = PLACE.pair?.a, RICK = PLACE.pair?.b;  // the route pair of the "route102" state (Emerald Calvin + Rick, FireRed Ben + Colton)
const TOWER = K.BT_TOWER_LINK_MULTI !== undefined;
const BT = { DOUBLE: K.BT_DOUBLE, LINK: K.BT_LINK, TRAINER: K.BT_TRAINER, MULTI: K.BT_MULTI, BATTLE_TOWER: TOWER ? K.BT_BATTLE_TOWER : 0,
  TOWER_LINK_MULTI: TOWER ? K.BT_TOWER_LINK_MULTI : 0 };
// pret (bench only): controller functions, gBattlerControllerFuncs, gBattleMainFunc and the turn selection
const MENU = sym('HandleInputChooseAction#1'); // HandleInputChooseAction of the player controller
const CTRL = { [sym('PlayerBufferRunCommand')]: 'player', [MENU]: 'player', [sym('OpponentBufferRunCommand')]: 'AI', [sym('LinkOpponentBufferRunCommand')]: 'link opponent', [sym('LinkPartnerBufferRunCommand')]: 'link partner' };
const CTRL_FUNCS = sym('gBattlerControllerFuncs'), MAIN_FUNC = sym('gBattleMainFunc'), TURN_SELECT = sym('HandleTurnActionSelectionState');
const MAGIC = 0x504F4F43;
// species of slot i (hex of gPlayerParty): the first substructure word, or the flat struct's species (MON)
const MB = MON.bytes, romIdentity = 6 * MB;
const species = (h, i) => h.slice((i * MB + MON.species) * 2, (i * MB + MON.species) * 2 + 4);
const hex = (n) => `0x${(n >>> 0).toString(16)}`;

const vl = (e) => e.lua('local b = coop.client.box; return string.format("%d %d %d %d", b:u8("VL_ACTIVE"), b:u32("VL_SENT"), b:u32("VL_RECV"), b:u8("VL_OVERFLOW"))');

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const installed = (e) => e.lua('return tostring(require("lib.loader").installed(coop.client.env))');
    await d.until(async () => (await installed(d.A)) === 'true' && (await installed(d.B)) === 'true', { max: 300 });
    t.check('both have the patch installed (with the virtual cable hooks)', (await installed(d.A)) === 'true' && (await installed(d.B)) === 'true');

    // exactly level 50 (medium-slow): no level-up, so no evolution after the battle (FireRed's pair, five Pokémon of levels 10-11,
    // gives enough experience to level up from 125000; a level-up of the partner's Pokémon shows only in the master until the merge)
    const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[1, 35]], ...PLACE.pair.strong }; // Pound (PLACE.pair.strong: a stronger pair's own)
    await givePokemon(d.A, { ...strong, species: SPECIES.TREECKO });
    await givePokemon(d.B, { ...strong, species: SPECIES.MUDKIP });
    const partyA0 = (await d.A.rr(PLAYER_PARTY, romIdentity)).toString('hex'), partyB0 = (await d.B.rr(PLAYER_PARTY, romIdentity)).toString('hex');
    t.note(`memory setup (invented): A has a Treecko and B a Mudkip, level 50, HP 200, stats 300, only Pound`);

    const r = await d.A.lua(`return tostring(coop.pair_battle(${CALVIN_1}, ${RICK}))`);
    t.check('A requests the pair battle against Calvin and Rick', r === 'true', r);

    // Until both leave the world
    const left = await d.until(async () => !(await inOverworld(d.A)) && !(await inOverworld(d.B)), { max: 600 });
    t.check('both games enter the battle', left >= 0, `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);

    // In a link battle only the master (A) runs the battle engine; the slave (B) receives its orders and shows them.
    // What each screen shows is read from the teams: level and HP of the 6 player Pokémon and the 6 opponents.
    const view = async (e) => {
      const out = [];
      for (const base of [PLAYER_PARTY, A.gEnemyParty]) {
        const b = await e.rr(base, romIdentity);
        for (let i = 0; i < 6; i++) if (b[i * MB + MON.level]) out.push(`${b[i * MB + MON.level]}:${b.readUInt16LE(i * MB + MON.hp)}`);
        out.push('|');
      }
      return out.join(' ');
    };
    const ctrls = async (e) => (await Promise.all([0, 1, 2, 3].map(async (i) => CTRL[(await e.r32(CTRL_FUNCS + 4 * i)) & ~1] ?? '?'))).join(', ');
    const atSelect = async () => ((await d.A.r32(MAIN_FUNC)) & ~1) === TURN_SELECT;

    // Untouched, the battle reaches the first turn selection (in a link battle the texts advance by themselves)
    const f0 = d.A.frame;
    const sel = await d.until(atSelect, { max: 3600 });
    // with a very slow network we keep waiting, only to measure how long it takes (the check counts 60 s at most)
    if (sel < 0) await d.until(atSelect, { max: 6000 });
    const secs = (f) => (f / 60).toFixed(1);
    const intro = secs(d.A.frame - f0);
    const flagsA = await d.A.r32(A.gBattleTypeFlags), flagsB = await d.B.r32(A.gBattleTypeFlags);
    const want = BT.DOUBLE | BT.LINK | BT.TRAINER | BT.MULTI | BT.BATTLE_TOWER | BT.TOWER_LINK_MULTI;
    t.check('both run a link multi battle (DOUBLE|LINK|TRAINER|MULTI|BATTLE_TOWER|TOWER_LINK_MULTI)',
      sel >= 0 && (flagsA & want) === want && (flagsB & want) === want, `A ${hex(flagsA)}, B ${hex(flagsB)}`);
    // A reaches the selection first or last depending on the network; give B up to 5 s of game to have the same team in memory
    const sameTeam = async () => (await d.A.rr(A.gEnemyParty, romIdentity)).equals(await d.B.rr(A.gEnemyParty, romIdentity));
    await d.until(sameTeam, { max: 300 });
    const enemyA = (await d.A.rr(A.gEnemyParty, romIdentity)).toString('hex'), enemyB = (await d.B.rr(A.gEnemyParty, romIdentity)).toString('hex');
    t.check('both see the same opposing team (identical gEnemyParty: Calvin\'s in 0-2 and Rick\'s in 3-5)',
      enemyA === enemyB && enemyA.slice(0, 8) !== '00000000', `A ${await view(d.A)} / B ${await view(d.B)}`);
    const mineA = (await d.A.rr(PLAYER_PARTY, romIdentity)).toString('hex'), mineB = (await d.B.rr(PLAYER_PARTY, romIdentity)).toString('hex');
    t.check('both have the same six player Pokémon (A\'s in 0-2, B\'s in 3-5)', mineA === mineB &&
      species(mineA, 0) === species(partyA0, 0) && species(mineA, 3) === species(partyB0, 0),
      `species ${[0, 1, 2, 3, 4, 5].map((i) => parseInt(species(mineA, i).match(/../g).reverse().join(''), 16)).join(' ')}`);
    // .5: B runs behind A (it shows at its own pace what A already finished): look when B has its turn menu
    const cA = await ctrls(d.A);
    await d.until(async () => ((await d.B.r32(CTRL_FUNCS + 8)) & ~1) === MENU, { max: 1200 });
    const cB = await ctrls(d.B);
    t.check('each one commands their own slot: in A battler 0 is "player" and 2 "link partner"; in B the opposite; the opponents, AI in A',
      cA === 'player, AI, link partner, AI' && cB === 'link partner, link opponent, player, link opponent',
      `A: ${cA} | B: ${cB}`);

    // Only A presses: the turn is not resolved until B chooses
    const v0 = await view(d.A);
    for (let i = 0; i < 20; i++) { await d.A.keys(KEY.A); await d.step(4); await d.A.keys(0); await d.step(14); }
    t.check('if only A chooses, the turn waits for B (still at the selection and nobody takes damage)', (await atSelect()) && (await view(d.A)) === v0, v0);

    // Both press A until back in the world, noting what each screen shows
    const seq = { A: [v0], B: [await view(d.B)] };
    const turns = []; let tSel = d.A.frame, wasSel = true;
    const back = { A: false, B: false };
    const pend = { A: null, B: null }, dropped = [];
    for (let i = 0; i < (PLACE.pair.rounds ?? 700) && !(back.A && back.B); i++) {
      for (const [k, e] of [['A', d.A], ['B', d.B]]) {
        back[k] = await inOverworld(e);
        await e.keys(back[k] ? 0 : KEY.A);
      }
      await d.step(4);
      await d.A.keys(0); await d.B.keys(0);
      await d.step(14);
      const nowSel = !back.A && (await atSelect());
      if (nowSel && !wasSel) { turns.push(secs(d.A.frame - tSel)); tSel = d.A.frame; }
      if (!nowSel && wasSel) tSel = d.A.frame;
      wasSel = nowSel;
      // A screen state counts once two samples in a row (18 frames apart) agree. On FireRed/LeafGreen, A's AI switch and mon choice run
      // inside own_half_only (patches/games/frlg.c), which zeroes the HP of the other half of gEnemyParty for the length of the call; a
      // frame boundary inside that call let one sample read the zeroes.
      for (const [k, e] of [['A', d.A], ['B', d.B]]) {
        if (await inOverworld(e)) {
          if (pend[k] !== null) { seq[k].push(pend[k]); pend[k] = null; }
          continue;
        }
        const s = await view(e);
        if (s === seq[k].at(-1)) { if (pend[k] !== null) { dropped.push(`${k} ${pend[k]}`); pend[k] = null; } continue; }
        if (s === pend[k]) { seq[k].push(s); pend[k] = null; continue; }
        if (pend[k] !== null) dropped.push(`${k} ${pend[k]}`);
        pend[k] = s;
      }
    }
    for (const k of ['A', 'B']) if (pend[k] !== null) seq[k].push(pend[k]);
    if (dropped.length) t.note(`samples seen once and dropped (a mid-call read): ${dropped.join(' ; ')}`);
    t.check('the turns come out equal in both (same level:HP sequence on both screens)',
      seq.A.length >= 3 && seq.A.join(' / ') === seq.B.join(' / '), `A: ${seq.A.join(' / ')}\n      B: ${seq.B.join(' / ')}`);
    const last = seq.A.at(-1).split('|')[1].trim().split(' ').map((x) => Number(x.split(':')[1]));
    t.check('the battle ends with all opponents fainted', last.length > 0 && last.every((hp) => hp === 0), seq.A.at(-1));

    t.note(`game time: from entry to the first selection ${intro} s; each turn (from choosing to choosing again) ${turns.join(', ')} s`);
    t.check('both return to the world', back.A && back.B, `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
    await d.step(60);
    const outA = await d.A.r8(A.gBattleOutcome), outB = await d.B.r8(A.gBattleOutcome);
    t.check('both win (gBattleOutcome = 1 in both)', outA === 1 && outB === 1, `A ${outA}, B ${outB}`);
    const pa = await pos(d.A), pb = await pos(d.B);
    const T = PLACE.trainer, here = (p) => p?.group === T.group && p?.map === T.map;
    t.check('both are still on the route with the world running', here(pa) && here(pb) && (await inOverworld(d.A)) && (await inOverworld(d.B)),
      `A ${posStr(pa)}, B ${posStr(pb)}`);
    const vA = await vl(d.A), vB = await vl(d.B);
    const [actA, sentA, recvA, ovA] = vA.split(' ').map(Number), [actB, sentB, recvB, ovB] = vB.split(' ').map(Number);
    t.check('the virtual cable shuts down and no command was lost (what one sent = what the other received, no overflows)',
      actA === 0 && actB === 0 && ovA === 0 && ovB === 0 && sentA === recvB && sentB === recvA && sentA > 0,
      `A active/sent/received/overflows ${vA}, B ${vB}`);
    t.check('the mailbox is still intact after the battle (signature)', (await d.A.r32(MAILBOX)) === MAGIC && (await d.B.r32(MAILBOX)) === MAGIC);
    const partyA1 = (await d.A.rr(PLAYER_PARTY, romIdentity)).toString('hex'), partyB1 = (await d.B.rr(PLAYER_PARTY, romIdentity)).toString('hex');
    t.check('each one recovers their own team (A their Treecko, B their Mudkip, and nothing of the other)',
      species(partyA1, 0) === species(partyA0, 0) && species(partyB1, 0) === species(partyB0, 0) &&
      (await d.A.r8(PLAYER_PARTY_COUNT)) === 1 && (await d.B.r8(PLAYER_PARTY_COUNT)) === 1 &&
      partyA1.slice(MB * 2) === partyA0.slice(MB * 2) && partyB1.slice(MB * 2) === partyB0.slice(MB * 2),
      `A count ${await d.A.r8(PLAYER_PARTY_COUNT)}, B count ${await d.B.r8(PLAYER_PARTY_COUNT)}`);
    const lp = await d.A.lua('local r = coop.client.last_pair; return r and string.format("%d %d %d", r.outcome, r.sent, r.recv) or "nil"');
    t.check('the client records the finished battle (coop.client.last_pair)', lp.startsWith('1 '), lp);
  } finally { await d.close(); }
}
