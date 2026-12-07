// SPDX-License-Identifier: GPL-3.0-or-later

// rules-change-battles (rules as settings): the host's shared rules change real battles. (1) Friendly fire: A's Earthquake in the pair
// battle against Calvin and Rick hits B's Pokémon with the setting on (the game's own) and misses it with it off; the
// opponents are hit both times. (2) Pokémon per player 2 and fleeing "both" in a wild pair battle: the first 2 standing of
// each one battle; A alone choosing RUN does not escape, both choosing it do. Then per player 3 again: the first 3.
// (3) Together radius and Pokédex "seen" shared: with B on Route 101 but more than 6 tiles away, A's encounter is the game's
// 1v1, and B's Pokédex gets the species "seen" from A's game; with the radius 0 ("same map") the same distance gives the 2v2.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon), Route 101's opening scene
// marked as done and the test warp (warpVia)
// and, in (1), the opponents only with Growl. Single sections: COOP_P63=1,2,3
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, nationalOf, dexBase, DEX_BYTES, inOverworld, givePokemon, warpVia, pos, posStr, battleMons, BATTLE_MONS, BATTLE_MON_BYTES, BATTLERS_COUNT } from '../lib/game.mjs';
import { startBattle, enemyMoves, chooseMove, waitTurn, turnSelect, fightToEnd, actionMenu, pairState, tap, strong, ACTION_CURSOR, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { PLACE, K, SPECIES, REC } from '../lib/addr.mjs';
import { confirmMove } from './pair-battle-levelup.mjs';
import { bothToRoute101, route101Done, encounter, runBy, six, last, RAN, RUN_AT, DOUBLE } from './wild-pair-battle.mjs'; // RUN_AT: the action menu's RUN (PLACE.actionMenu: 2 where the menu differs)

export const title = 'rules as settings: friendly fire off, Pokémon per player, fleeing "both", together radius and shared "seen"';

const EARTHQUAKE = 89;
const { TREECKO, TORCHIC, MUDKIP, GROVYLE, COMBUSKEN, MARSHTOMP } = SPECIES; // 277... on Emerald, 252... on pokeemerald-expansion
const hp = (e, b) => e.rr(BATTLE_MONS + b * BATTLE_MON_BYTES + BM.hp, 2).then((x) => x.readUInt16LE(0)); // per ROM: 0x28 on pret, 0x2A on 1.9.2
// The host (A) sets a rule; waits until the guest's live rules carry it
async function rule(d, k, v) {
  const lit = typeof v === 'string' ? `"${v}"` : String(v);
  const ok = await d.A.lua(`return tostring((coop.client:set_rule("${k}", ${lit})))`);
  const got = await d.until(async () => (await d.B.lua(`return tostring(coop.client:_rules().${k})`)) === String(v), { max: 300 });
  if (ok !== 'true' || got < 0) throw new Error(`rule ${k} = ${v}: set ${ok}, reaches B ${got >= 0}`);
}
// Pokédex "seen" of national number `nat` in a game's three copies (per-ROM offsets from the symbols: SaveBlock2 SB2_DEX_SEEN, SaveBlock1 SB1_SEEN1 and SB1_SEEN2)
async function seenCopies(e, nat) {
  const p2 = await dexBase(e), p1 = await e.r32(A.gSaveBlock1Ptr), at = (nat - 1) >> 3, bit = 1 << ((nat - 1) & 7);
  return [await e.r8(p2 + K.SB2_DEX_SEEN + at), await e.r8(p1 + K.SB1_SEEN1 + at), await e.r8(p1 + K.SB1_SEEN2 + at)].map((x) => ((x & bit) ? 1 : 0));
}

export default async function (t, states) {
  const want = (n) => !process.env.COOP_P63 || process.env.COOP_P63.split(',').includes(String(n));
  // the players' and the opponents' Growl must do nothing: a game's Growl is a 60-power spread move (PLACE.harmlessMove), which
  // knocked out both wild Pokemon on the turn A alone chose RUN, so the battle ended as won
  const HARMLESS = PLACE.harmlessMove ?? GROWL;
  const mv = [[HARMLESS, 40], [TACKLE, 35]];

  // ---- (1) friendly fire on and off
  if (want(1)) {
    for (const ff of [true, false]) {
      const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
      try {
        await d.connect();
        // a game whose record lacks the setting (data/roms.lua: the portal does not offer it) has no "off" to check (Radical Red, phase
        // CFRU walks a spread move's targets in its own commands, which the stub's ff_first/ff_next do not reach)
        if (!ff && (await d.A.lua('for _, k in ipairs((require("lib.romselect").current or {}).lacks or {}) do if k == "friendly_fire" then return "1" end end return "0"')) === '1') {
          t.note(`(1) friendly fire off: not offered on ${REC.id} (its record lacks friendly_fire), not checked`);
          continue;
        }
        // a weak Earthquake (attack 10): it cannot knock out B's Mudkip (200 HP, defence 300)
        await givePokemon(d.A, { species: TREECKO, level: 50, exp: 117360, hp: 200, stat: 10, moves: [[EARTHQUAKE, 10], [TACKLE, 35]] });
        await givePokemon(d.B, strong(MUDKIP, mv));
        if (!ff) await rule(d, 'friendly_fire', false);
        t.note(`invented setup (1, friendly fire ${ff ? 'on' : 'off'}): A with a level 50 Treecko with Earthquake and attack 10; B with a level 50 Mudkip (200 HP); the opponents only with Growl`);
        await startBattle(d);
        await enemyMoves(d, HARMLESS);
        // An expansion hack's Route 102 pair fields a Flying opponent (Hoothoot), which Earthquake cannot touch: on that engine the
        // opponents are made Normal in the master (1.9.2's types[3] at +0x22) so the check sees whom the move reaches
        if (REC.engine === 'expansion') for (const b of [1, 3]) for (let i = 0; i < 3; i++) await d.A.w8(A.gBattleMons + b * BM.bytes + 0x22 + i, 0);
        const h0 = [await hp(d.A, 1), await hp(d.A, 2), await hp(d.A, 3)];
        await chooseMove(d, d.A, 0, 0); await confirmMove(d, d.A, 0);
        await chooseMove(d, d.B, 2, 0); await confirmMove(d, d.B, 2);
        // the lowest HP seen during the turn (Earthquake may knock out both opponents and end the battle)
        const lo = [...h0];
        await d.until(async () => !(await turnSelect(d)), { max: 3600 });
        await d.until(async () => {
          for (const [i, b] of [1, 2, 3].entries()) lo[i] = Math.min(lo[i], await hp(d.A, b));
          return (await turnSelect(d)) || (await inOverworld(d.A));
        }, { max: 3 * 3600 });
        const hitB = lo[1] < h0[1], hitFoes = lo[0] < h0[0] && lo[2] < h0[2];
        t.check(`(1) friendly fire ${ff ? 'on: A\'s Earthquake hits B\'s Mudkip' : 'off: A\'s Earthquake misses B\'s Mudkip'} and hits both opponents`,
          hitB === ff && hitFoes, `HP before (opp, B, opp) ${h0}; lowest in the turn ${lo}; battlers ${await battleMons(d.A)}`);
        // PLACE.fightMax: a game whose fight to the end takes longer (CFRU; a game's route pair, six level 58-60 Pokémon)
        const n = await fightToEnd(d, { max: PLACE.fightMax ?? 1500 });
        const r = [await last(d.A), await last(d.B)];
        t.check(`(1) friendly fire ${ff ? 'on' : 'off'}: they win in both`, r[0] === '1' && r[1] === '1', `${n} presses; result A ${r[0]}, B ${r[1]}`);
      } finally { await d.close(); }
    }
  }

  // ---- (2) Pokémon per player 2, fleeing "both"; then per player 3
  if (want(2)) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      for (const [i, sp] of [TREECKO, TORCHIC, MUDKIP].entries()) await givePokemon(d.A, strong(sp, mv, { slot: i, count: 3 }));
      for (const [i, sp] of [GROVYLE, COMBUSKEN, MARSHTOMP].entries()) await givePokemon(d.B, strong(sp, mv, { slot: i, count: 3 }));
      t.note('invented setup (2): A with Treecko, Torchic and Mudkip; B with Grovyle, Combusken and Marshtomp; level 50, Growl and Tackle');
      await rule(d, 'per_player', 2);
      await rule(d, 'pair_flee', 'both');
      await bothToRoute101(d);
      let legs = await encounter(d, d.A);
      let turn = await waitTurn(d, { max: 3 * 3600 });
      const slots = async (e) => (await six(e)).split(',').map(Number);
      let sA = await slots(d.A), sB = await slots(d.B);
      const two = (s) => s[0] === TREECKO && s[1] === TORCHIC && s[3] === GROVYLE && s[4] === COMBUSKEN && !s.includes(MUDKIP) && !s.includes(MARSHTOMP);
      t.check('(2) per player 2: the wild 2v2 takes the first 2 standing of each one, in both games (the third ones stay out)',
        legs >= 0 && turn && two(sA) && two(sB), `legs ${legs}; slots A ${sA}; B ${sB}${turn ? '' : '; ' + await d.diag()}`);
      // turn 1: A chooses RUN, B Growl. With "both" the run fails and the battle goes on
      await d.until(() => actionMenu(d.A, 0), { max: 3600 });
      await d.A.w8(ACTION_CURSOR, RUN_AT); await tap(d, d.A, KEY.A, 40);
      await chooseMove(d, d.B, 2, 0); await confirmMove(d, d.B, 2);
      const again = await waitTurn(d, { fresh: true, max: 3 * 3600 });
      const st = [await pairState(d.A), await pairState(d.B)];
      t.check('(2) fleeing "both": A alone chooses RUN and does not escape; the next turn comes in both',
        again && st[0] === 'battle' && st[1] === 'battle' && !(await inOverworld(d.A)), `turn ${again}; pair A ${st[0]}, B ${st[1]}${again ? '' : '; ' + await d.diag()}`);
      // both choose RUN: they escape
      let rounds = -1;
      for (let n = 0; n < 1500; n++) {
        const owA = await inOverworld(d.A), owB = await inOverworld(d.B);
        if (owA && owB && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') { rounds = n; break; }
        if (!owA) { await d.A.w8(ACTION_CURSOR, RUN_AT); await d.A.keys(KEY.A); }
        if (!owB) { await d.B.w8(ACTION_CURSOR + 2, RUN_AT); await d.B.keys(KEY.A); }
        await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
      }
      await d.step(60);
      const r = [await last(d.A), await last(d.B)];
      t.check('(2) fleeing "both": both choose RUN and the battle ends in both ("ran")', rounds >= 0 && r[0] === RAN && r[1] === RAN,
        `rounds ${rounds}; result A ${r[0]}, B ${r[1]}`);
      await rule(d, 'per_player', 3);
      await rule(d, 'pair_flee', 'anyone');
      // the 4-tile legs of the search must stay inside the together radius (6): the run ended wherever A stood, which varies with
      // the network, so A first comes back to within 1 tile of B (a pair battle on the way is the encounter)
      const gap = (await pos(d.A)).x - (await pos(d.B)).x;
      if (Math.abs(gap) > 1) await d.walk(d.A, gap > 0 ? 'LEFT' : 'RIGHT', Math.abs(gap) - 1);
      legs = await encounter(d, d.A);
      turn = await waitTurn(d, { max: 3 * 3600 });
      sA = await slots(d.A); sB = await slots(d.B);
      const want6 = `${TREECKO},${TORCHIC},${MUDKIP},${GROVYLE},${COMBUSKEN},${MARSHTOMP}`;
      t.check('(2) per player 3 again: the first 3 of each one, in both games', legs >= 0 && turn && sA.join(',') === want6 && sB.join(',') === want6,
        `legs ${legs}; slots A ${sA}; B ${sB}`);
      rounds = await runBy(d, d.A, 0);
      t.check('(2) fleeing "anyone": A alone runs and both return', rounds >= 0 && (await last(d.A)) === RAN, `rounds ${rounds}`);
    } finally { await d.close(); }
  }

  // ---- (3) together radius and shared "seen"
  if (want(3)) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      const G = PLACE.grass;
      await givePokemon(d.A, strong(TREECKO, mv));
      await givePokemon(d.B, strong(MUDKIP, mv));
      await rule(d, 'seen', 'shared');
      await route101Done(d.A); await route101Done(d.B);
      await warpVia(d.A, G.group, G.map, G.x, G.y, { adv: (n) => d.step(n) });
      // a floor tile of the route at least 8 tiles away from any tile A walks on (the grass spot's x to x + 4, its row), from A's map layout
      const far = await d.A.lua(`local f = require("lib.follow"); local m = coop.client.env.mem
        local w, h = m.read32(f.BACKUP_LAYOUT) - 2 * f.MAP_OFFSET, m.read32(f.BACKUP_LAYOUT + 4) - 2 * f.MAP_OFFSET
        for y = 0, h - 1 do for x = 0, w - 1 do
          if math.max(math.abs(x - ${G.x + 2}) - 2, math.abs(y - ${G.y})) >= 8 and f.walkable(m, x, y) then return x .. "," .. y end
        end end
        return "none"`);
      if (far === 'none') throw new Error('no floor tile far enough on the same route');
      const [fx, fy] = far.split(',').map(Number);
      await warpVia(d.B, G.group, G.map, fx, fy, { adv: (n) => d.step(n) });
      await d.step(60);
      const pb = await pos(d.B);
      t.note(`invented setup (3): A with a Treecko and B with a Mudkip, level 50; A at ${posStr(await pos(d.A))} by the grass, B at ${posStr(pb)} on the same route`);
      const p2B = await dexBase(d.B), before = await d.B.rr(p2B + K.SB2_DEX_SEEN, DEX_BYTES);
      let legs = await encounter(d, d.A);
      await d.step(200);
      const wild = Number((await battleMons(d.A)).split(' ')[1]?.split(':')[0]);
      const flags = await d.A.r32(A.gBattleTypeFlags), n = await d.A.r8(BATTLERS_COUNT);
      t.check('(3) radius 6 (default), B on the same route but further: A\'s encounter is the game\'s 1v1 and B stays in the world',
        legs >= 0 && !(flags & DOUBLE) && n === 2 && (await pairState(d.B)) === 'nil' && (await inOverworld(d.B)),
        `legs ${legs}; A ${posStr(await pos(d.A))}, B ${posStr(pb)}; type 0x${flags.toString(16)}; battlers ${n}`);
      let k = 0;
      for (; k < 200 && !(await inOverworld(d.A)); k++) {
        await d.A.w8(ACTION_CURSOR, RUN_AT); await d.A.keys(KEY.A); await d.step(4); await d.A.keys(0); await d.step(20);
      }
      await d.step(3 * 20 + 60); // more than two rounds of the sync (SYNC_EVERY = 20)
      // national = internal - the route's offset (Emerald's Hoenn species are shifted); where the data give INFO_NATDEX, the
      // game's own gSpeciesInfo row (an expansion hack's Pokédex keeps its own order: Zigzagoon 263 is not its flag 262)
      // ... and where the internal numbers are not the national ones (PLACE.natTable: CFRU, as wild-pair-battle) the game's own table
      const nat = K.INFO_NATDEX !== undefined || PLACE.natTable ? await nationalOf(d.A, wild) : wild - G.nat[2];
      const was = (before[(nat - 1) >> 3] >> ((nat - 1) & 7)) & 1, now = await seenCopies(d.B, nat);
      t.check('(3) "seen" shared: B\'s Pokédex gets the wild Pokémon A saw, in its three copies', was === 0 && now.every((x) => x === 1),
        `wild ${wild}: seen in B before ${was}, after (SaveBlock2, SaveBlock1 x2) ${now}`);
      await rule(d, 'together_tiles', 0);
      legs = await encounter(d, d.A);
      const turn = await waitTurn(d, { max: 3 * 3600 });
      const st = [await pairState(d.A), await pairState(d.B)];
      t.check('(3) radius 0 ("same map"): at the same distance A\'s encounter is the 2v2 in both games',
        legs >= 0 && turn && st[0] === 'battle' && st[1] === 'battle' && ((await d.A.r32(A.gBattleTypeFlags)) & DOUBLE) !== 0,
        `legs ${legs}; pair A ${st[0]}, B ${st[1]}; A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}${turn ? '' : '; ' + await d.diag()}`);
      const rounds = await runBy(d, d.A, 0);
      t.check('(3) A runs and both return', rounds >= 0 && (await last(d.A)) === RAN, `rounds ${rounds}`);
    } finally { await d.close(); }
  }
}
