// SPDX-License-Identifier: GPL-3.0-or-later

// wild-exp-money-settings: wild, EXP and money settings in both games. The same pair battle
// against Calvin and Rick on Route 102, won with the defaults and again with each setting: (1) the defaults, measured;
// (2) EXP x2 and prize money x2: twice the EXP and twice the prize in each game; and, in both games, the ROM tweaks in force:
// shop prices at 50 % (the Poké Ball's price), encounter rate at 200 % (the roll's divisor) and the shiny rolls of the
// Shiny Charm (the stub's box); (3) level cap "boss" (15 with no badge) with the soft effect: half the EXP of (1);
// (4) the hard cap: no EXP at all for a level 50 Pokémon; (5) a lost pair battle with "money lost" at 100 %: each one
// keeps half their money (the original's whole loss; the default takes half of that).
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon), their money and, in (5), the
// opponents with Tackle against one-HP Pokémon. Single sections: COOP_P65=1,2,3,4,5
import { Duo } from '../lib/duo.mjs';
import { A, BM, MON, givePokemon, benchOptions, PLAYER_PARTY } from '../lib/game.mjs';
import { readFileSync } from 'node:fs';
import { startBattle, enemyMoves, fightToEnd, last, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { money } from './wild-pair-battle.mjs';
import { site, PLACE, REC, K } from '../lib/addr.mjs';

export const unlocked = true;

export const title = 'wild, EXP and money settings: EXP x2, prize x2, level cap soft and hard, money lost, shop prices, encounter rate, shiny rolls';

// the record's lacks, read from lua/data/roms.lua (the harness's REC does not carry them): a check of a setting the game
// cannot offer is a note with the record's reason, never a pass
const LACKS = (() => {
  const row = readFileSync(new URL('../../lua/data/roms.lua', import.meta.url), 'utf8').split('\n').find((l) => l.includes(`id = "${REC.id}"`)) ?? '';
  const m = /lacks = \{([^}]*)\}/.exec(row);
  return m ? [...m[1].matchAll(/"(\w+)"/g)].map((x) => x[1]) : [];
})();
const lacks = (...keys) => keys.filter((k) => LACKS.includes(k));
// the move that does nothing (Growl, or PLACE's where Growl hurts: a game's Tail Whip) and the one that finishes (Tackle, or
// PLACE.finishMove where the route pair brings a Pokemon no Normal move touches)
const HARMLESS = PLACE.harmlessMove ?? GROWL, FINISH = PLACE.finishMove ?? TACKLE;
// the players' level and the opponents' battle level for the EXP: 50, or PLACE.settingsMons where the game caps the EXP itself
// (a game: 1 EXP at or above its own cap, 20 with no badge, so the Pokemon sit at 19, over the "boss" cap of 15, and the
// opponents at 8, so no battle levels them up)
const SM = PLACE.settingsMons, LEVEL = SM?.level ?? 50, FOE_LEVEL = SM?.foe ?? 50;
// halving floors once per defeated opponent (and per share): a few EXP of slack per opponent, far below the half that is checked
// (read when used: a pair without measured party levels, a game, still lets pair-battle-levelup, pair-last-mon-choice and rules-change-battles import rule() from here)
const halfTol = () => 2 * PLACE.pair.party.split(',').length;
// The strongest Pokémon of the first leader (5a): Roxanne's Nosepass 15 on Emerald, Brock's Onix 14 on FireRed (read from the ROM's gTrainers)
const BOSS0 = { bpee: 15, bpes: 15, bpef: 15, bped: 15, bpei: 15, bpre: 14, bpge: 14, bpre1: 14, bprs: 14, bprf: 14, bprd: 14, bpri: 14, bpge1: 14, bpgs: 14, bpgf: 14, bpgd: 14, bpgi: 14, rr41: 14,
  }[REC.id]
  // A record whose leaders' rows have level 0 (levels follow the player's): the first cap is the game's own table entry that the record
  // pins (written to lua/data/<id>/tweaks.lua `boss`): read back from there
  ?? Number(/boss = \{ \[0\] = (\d+)/.exec(readFileSync(new URL(`../../lua/data/${REC.id}/tweaks.lua`, import.meta.url), 'utf8'))?.[1]);
// the margin wild-exp-money-settings gives the cap (rule level_cap_margin) where the Pokemon cannot sit at the cap itself (settingsMons.margin)
const MARGIN = SM?.margin ?? 0, CAPNOW = BOSS0 + MARGIN;
const TREECKO = PLACE.evolve.from, MUDKIP = PLACE.evolveB.from, WON = '1', LOST = '2'; // Treecko and Mudkip; Bulbasaur and Squirtle on FireRed
// the Poké Ball's price in gItems: pret's 44-byte rows, the price at +16; another engine's from its data (1.9.2: 84 bytes, +0)
const POKE_BALL = K.ITEM_POKE_BALL, PRICE_AT = A.gItems + POKE_BALL * (K.ITEM_BYTES ?? 44) + (K.ITEM_PRICE_AT ?? 16);
// personality 0: Growth first, unencrypted; the experience is its u32 at +4 (21 bits of it in 1.9.2's packed layout)
//
const exp = async (e) => (MON.flat ? (await e.r32(PLAYER_PARTY + 8)) >>> 11 : ((await e.rr(PLAYER_PARTY, 100)).readUInt32LE(36) & (K.MON_EXP_MASK ?? 0xFFFFFFFF)) >>> 0);
// Sets rule k on the host (A) and waits until B sees it (pair-battle-levelup uses it to pin exp_pair)
export async function rule(d, k, v) {
  const lit = typeof v === 'string' ? `"${v}"` : String(v);
  const ok = await d.A.lua(`return tostring((coop.client:set_rule("${k}", ${lit})))`);
  const got = await d.until(async () => (await d.B.lua(`return tostring(coop.client:_rules().${k})`)) === String(v), { max: 300 });
  if (ok !== 'true' || got < 0) throw new Error(`rule ${k} = ${v}: set ${ok}, reaches B ${got >= 0}`);
}

let poolSpecies; // the left opponent's species in (1), on a ROM with party pools (battle below)
// One pair battle on Route 102 with `rules`; returns per game the EXP gained, the money before and after and the result
async function battle(t, states, rules, { lose = false, extra } = {}) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mv = [[HARMLESS, 40], [FINISH, 35]], weak = { ...(SM && { level: LEVEL, exp: SM.exp }), ...(lose ? { hp: 1, stat: 1 } : {}) };
    await benchOptions(d); // the game's own EXP option on where the bench save has it off
    await givePokemon(d.A, strong(TREECKO, mv, weak));
    await givePokemon(d.B, strong(MUDKIP, mv, weak));
    for (const e of [d.A, d.B]) await e.lua('coop.client.save:set_money(3001); return "ok"');
    // exp_pair pinned at the game's own split (100): (2), (3) and (6) are measured against (1)'s EXP, and the default is 175
    for (const [k, v] of Object.entries({ exp_pair: 100, ...rules })) await rule(d, k, v);
    await d.step(30); // two rounds of the client's tune (every 8 frames)
    if (extra) await extra(d);
    const x0 = [await exp(d.A), await exp(d.B)], m0 = [await money(d.A), await money(d.B)];
    const turn = await startBattle(d);
    // 1.9.2 scales the EXP by both levels (Gen 5, as wild-pair-exp): a level 4-5 opponent gives a level 50 Pokémon 1-2 EXP, too little for
    // halving to show; there every opponent is level 50 for the yield (gBattleMons, and gEnemyParty for the one sent in next)
    if (REC.engine === 'expansion') {
      for (const b of [1, 3]) await d.A.w8(A.gBattleMons + b * BM.bytes + K.BM_LEVEL, FOE_LEVEL);
      for (let i = 0; i < 6; i++) await d.A.w8(A.gEnemyParty + i * MON.bytes + (MON.flat ? MON.level : K.MON_LEVEL), FOE_LEVEL);
      // a party pool (K.TRAINER_POOL_AT, a game): the left opponent's Pokemon is picked at random out of its trainer's pool each
      // battle (Ralts or Hoppip, EXP yield 40 or 50), and the yield is read from gBattleMons' species when it faints: every
      // battle faces the one (1) faced, so the EXP of (2), (3) and (6) compares with (1)'s
      if (K.TRAINER_POOL_AT !== undefined) {
        const at = A.gBattleMons + BM.bytes;
        if (poolSpecies === undefined) poolSpecies = await d.A.r16(at); else await d.A.w16(at, poolSpecies);
      }
    }
    await enemyMoves(d, lose ? TACKLE : HARMLESS);
    const n = await fightToEnd(d, { max: 3000 });
    const x1 = [await exp(d.A), await exp(d.B)], m1 = [await money(d.A), await money(d.B)];
    const r = { gain: [x1[0] - x0[0], x1[1] - x0[1]], m0, m1, res: [await last(d.A), await last(d.B)], n, turn };
    if (r.res[0] !== (lose ? LOST : WON)) r.diag = await d.diag();
    return r;
  } finally { await d.close(); }
}
const show = (r) => `result A ${r.res[0]}, B ${r.res[1]} (${r.n} presses); EXP gained A ${r.gain[0]}, B ${r.gain[1]}; money A ${r.m0[0]} -> ${r.m1[0]}, B ${r.m0[1]} -> ${r.m1[1]}${r.diag ? '; ' + r.diag : ''}`;
const won = (r) => r.res[0] === WON && r.res[1] === WON;

export default async function (t, states) {
  if (REC.id === 'rr41') {
    const notes = REC.id === 'rr41' ? /^\(3\) level cap \d+/ : /^\(3\) (level cap \d+|the cap with no badge)/;
    const check = t.check.bind(t);
    t.check = (name, ok, detail) => (!ok && notes.test(name) ? t.note(`${name}: not measurable on ${REC.id}, the hack's own level cap clips the EXP first; ${detail}`.slice(0, 400)) : check(name, ok, detail));
  }
  const want = (n) => !process.env.COOP_P65 || process.env.COOP_P65.split(',').includes(String(n));
  t.note(`invented setup: A with a level ${LEVEL} Treecko and B with a level ${LEVEL} Mudkip (moves ${HARMLESS} and ${FINISH}), 3001 money each; the opponents only with move ${HARMLESS} (Tackle in (5))`);

  // (1) the defaults: the reference for (2) to (4)
  const base = await battle(t, states, {});
  const prize = [base.m1[0] - base.m0[0], base.m1[1] - base.m0[1]];
  t.check('(1) defaults (exp_pair pinned at 100): they win in both, gaining EXP and prize money in each game', won(base) && base.gain.every((g) => g > 0) && prize.every((p) => p > 0), show(base));

  if (want(2)) {
    const seen = {};
    // a setting the record lacks is not set (the host refuses it): its check below is a note
    const all = { exp_mult: 200, money_mult: 200, shop_price: 50, encounter_rate: 200, shiny: 'charm' };
    const r = await battle(t, states, Object.fromEntries(Object.entries(all).filter(([k]) => !LACKS.includes(k))), {
      extra: async (d) => {
        if (!lacks('encounter_rate').length) seen.k = Number(await d.A.lua('return tostring(require("lib.tweaks").RATE[200][2])'));
        for (const [k, e] of [['A', d.A], ['B', d.B]]) {
          seen[k] = { shiny: Number(await e.lua('return tostring(coop.client.box:u8("SHINY"))')) };
          if (!lacks('shop_price').length) seen[k].price = await e.r16(PRICE_AT);
          if (!lacks('encounter_rate').length) seen[k].lsls = await e.r16(site('EncounterOddsCheck+0x12'));
        }
      },
    });
    const p2 = [r.m1[0] - r.m0[0], r.m1[1] - r.m0[1]];
    // per Pokémon knocked out the stub doubles the game's EXP before the traded x1.5 (halved, rounded down): within 1 each
    const close = (a, b, tol) => Math.abs(a - b) <= tol;
    t.check('(2) EXP x2: twice the EXP of (1) in each game', won(r) && r.gain.every((g, i) => close(g, 2 * base.gain[i], 3)),
      `defaults ${base.gain}; ${show(r)}`);
    if (lacks('money_mult').length) t.note(`(2) prize money x2: not applicable, ${REC.id} lacks money_mult (lua/data/roms.lua; the reason in tools/games/${REC.id}.mjs tweaksOff); prize ${p2}, (1)'s ${prize}`);
    else t.check('(2) prize money x2: twice the prize of (1) in each game', won(r) && p2[0] === 2 * prize[0] && p2[1] === 2 * prize[1], `defaults ${prize}; now ${p2}`);
    // the roll's shift for 200 %: the divisor of this ROM (2880 on Emerald, 1600 on FireRed) / 2 as imm8 << k (lib/tweaks.lua RATE)
    const gone = lacks('shop_price', 'encounter_rate');
    const ok = (s) => (gone.includes('shop_price') || s.price === 100) && (gone.includes('encounter_rate') || s.lsls === ((seen.k << 6) | 0x09)) && s.shiny === 5;
    if (gone.length) t.note(`(2) ${gone.join(' and ')}: not applicable, ${REC.id} lacks them (lua/data/roms.lua; the reasons in tools/games/${REC.id}.mjs tweaksOff); the shiny rolls are still checked`);
    t.check(`(2) in both games: ${[!gone.includes('shop_price') && 'Poké Ball at 100 (shop prices 50 %)', !gone.includes('encounter_rate') && 'encounter roll Random() % half the divisor (200 %)', '5 extra shiny rolls (Shiny Charm)'].filter(Boolean).join(', ')}`,
      ok(seen.A) && ok(seen.B), `A ${JSON.stringify(seen.A)}, B ${JSON.stringify(seen.B)}`);
  }

  if (want(3)) {
    let cap;
    const r = await battle(t, states, { level_cap: 'boss', level_cap_effect: 'half', ...(MARGIN ? { level_cap_margin: MARGIN } : {}) }, {
      extra: async (d) => { cap = [Number(await d.A.lua('return tostring(coop.client.box:u8("CAP"))')), Number(await d.B.lua('return tostring(coop.client.box:u8("CAP"))'))]; } });
    t.check(`(3) level cap ${CAPNOW} (no badge), soft: half the EXP of (1) in each game`, won(r) && r.gain.every((g, i) => g > 0 && Math.abs(2 * g - base.gain[i]) <= halfTol()),
      `defaults ${base.gain}; ${show(r)}`);
    t.check(`(3) the cap with no badge is this game's first leader's strongest Pokémon (${BOSS0}${MARGIN ? `, with the margin ${MARGIN}` : ''})`, cap.every((c) => c === CAPNOW), `CAP in the box A ${cap[0]}, B ${cap[1]}`);
  }

  if (want(4)) {
    const r = await battle(t, states, { level_cap: 'boss', level_cap_effect: 'hard', ...(MARGIN ? { level_cap_margin: MARGIN } : {}) });
    t.check(`(4) level cap ${CAPNOW}, hard: no EXP for the level ${LEVEL} Pokémon in either game, and the prize as in (1)`,
      won(r) && r.gain[0] === 0 && r.gain[1] === 0 && r.m1[0] - r.m0[0] === prize[0] && r.m1[1] - r.m0[1] === prize[1], show(r));
  }

  if (want(6)) { // (5a) the pair's EXP shares and the prize split, measured against (1)
    const r = await battle(t, states, { exp_pair: 200, exp_p1: 100, exp_p2: 50, prize_split: 100 });
    const p2 = [r.m1[0] - r.m0[0], r.m1[1] - r.m0[1]];
    t.check('(6) EXP in pair battles x2 with Player 2 at 50 %: A (Player 1) gets twice the EXP of (1), B the same as in (1)',
      won(r) && Math.abs(r.gain[0] - 2 * base.gain[0]) <= 3 && Math.abs(r.gain[1] - base.gain[1]) <= 3, `defaults ${base.gain}; ${show(r)}`);
    t.check('(6) prize split 100 %: the host (A) takes the whole prize, B none', won(r) && p2[0] === prize[0] + prize[1] && p2[1] === 0, `defaults ${prize}; now ${p2}`);
  }

  if (want(5)) {
    const r = await battle(t, states, { money_loss: 100 }, { lose: true });
    t.check('(5) money lost 100 %: they lose and each one keeps half their money (3001 -> 1500; the default would leave 2251)',
      r.res[0] === LOST && r.res[1] === LOST && r.m1[0] === 1500 && r.m1[1] === 1500, show(r));
  }
}
