// SPDX-License-Identifier: GPL-3.0-or-later

// leader-alone-vs-pair: a leader with 4 or more Pokémon battles alone against the two, with their full team,
// two at a time (Wattson, 4 Pokémon, in the Mauville City gym). Their team is split between the two opponent slots
// (0,2 -> opponent 1 in 0-1; 1,3 -> opponent 2 in 3-4), they win, he ends up defeated in both games and each one gets half
// of his prize.
// Invented memory setup (it does not exist in the game): one level 50 Pokémon per player and the test warp to the
// gym (A in front of Wattson, B next to him).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, MON, pos, posStr, inOverworld, givePokemon, giveOwn, warpVia, flag, flagSet } from '../lib/game.mjs';
import { text, GDISPLAYED_STRING_BATTLE } from './pair-trainer-battle-trigger.mjs';
import { sym, TEXTS, PLACE } from '../lib/addr.mjs';

export const title = 'leader with 4 or more Pokémon: alone against the two, with his full team';

// a game whose 4-Pokémon leader is not located yet has no PLACE.big
const BIG = PLACE.big ?? {}, WATTSON = BIG.id, TFLAG = 0x500, PRIZE = BIG.prize, BT_MULTI = 64; // lua/data/pairs.lua: { 0, 4, <prize>, 4, ... }
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
const money = (e) => e.lua('return tostring(coop.client.save:money())').then(Number);
const last = (e) => e.lua('local r = coop.client.last_pair; return r and string.format("%d %s", r.outcome, tostring(r.share)) or "nil"');
// the party through MON
const levels = (b) => [0, 1, 2, 3, 4, 5].map((i) => b[i * MON.bytes + MON.level]).join(' ');
// his team, split even/odd: opponent 1 takes the first half rounded up in slots 0-2, opponent 2 the rest in slots 3-5 (4: 0-1 and 3-4)
const N = BIG.mons, FILLED = [...Array(Math.ceil(N / 2)).keys(), ...[...Array(Math.floor(N / 2)).keys()].map((i) => i + 3)];
const EMPTY = [0, 1, 2, 3, 4, 5].filter((i) => !FILLED.includes(i));

export default async function (t, states) {
  if (PLACE.bigWhy) { t.note(`not on this game yet: ${PLACE.bigWhy}`); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    // Tackle, or the game's own move when its leader has a Ghost type (PLACE.big.moves: a game's third leader leads with Pumpkaboo)
    // PLACE.big.strong: where the leader's team is the players' level, the record's stats.
    // PLACE.big.mon: a stronger Pokémon, the players' own, where the leader outlevels them and the hack recomputes the stats in battle
    // (a game's Leader T, levels 54-56 at the bench's difficulty)
    const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: BIG.moves ?? [[33, 35]], ...BIG.strong }, give = BIG.mon ? giveOwn : givePokemon;
    await give(d.A, { ...strong, species: 277, ...BIG.mon });
    await give(d.B, { ...strong, species: 283, ...BIG.mon });
    await warpVia(d.B, BIG.group, BIG.map, BIG.b[0], BIG.b[1], { adv: (n) => d.step(n) });
    const fromA = d.A.logs.length;
    await warpVia(d.A, BIG.group, BIG.map, BIG.a[0], BIG.a[1], { adv: (n) => d.step(n) });
    t.note(`invented setup: one level 50 Pokémon per player; test warp to the gym of ${BIG.name} (A at (${BIG.a}), in front of him; B at (${BIG.b}))`);
    // room under the money cap where the bench save sits near it (PLACE.moneyRoom: a game's holds 999900)
    if (PLACE.moneyRoom) for (const e of [d.A, d.B]) await e.lua(`coop.client.save:set_money(${PLACE.moneyRoom})`);
    const m0 = [await money(d.A), await money(d.B)];
    // a turn pressed while the warp's fade-in still runs is lost: UP again until A faces the leader (facing 2)
    const facing = async () => (await d.A.r8(A.gObjectEvents + (await d.A.r8(A.gPlayerAvatar + 5)) * 0x24 + 0x18)) & 15;
    for (let i = 0; i < 10; i++) { await d.A.press(KEY.UP, 4, 4); await d.step(20); if ((await facing()) === 2) break; }
    // a leader whose script is a shared story scene (PLACE.big.lockStep, a game's Leader T) runs in both games, so B reads
    // and answers its own lines too and its game asks for the same pair battle (lib/coop.lua's crossing: the host's counts)
    const both = async () => { if (BIG.lockStep && (await pairState(d.B)) === 'nil') await d.B.press(KEY.A, 4, 4); };
    for (let i = 0; i < 60 && !d.A.hasLog(/trainer battle/, fromA); i++) { await d.A.press(KEY.A, 4, 4); await both(); await d.step(14); }
    t.check(`${BIG.name} (leader, ${N} Pokémon) battles as a pair, alone`, d.A.hasLog(new RegExp(`trainer battle ${WATTSON}: pair battle with 0 \\(alone\\)`), fromA),
      `${posStr(await pos(d.A))} ${d.A.logs.slice(fromA).filter((l) => /trainer battle/.test(l)).join(' | ')}`);
    await d.until(async () => { await both(); return (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle'; }, { max: 1200 });
    // the introduction: a lone trainer comes out once, as in a normal double battle against a trainer
    const seen = { A: new Set(), B: new Set() };
    await d.until(async () => {
      for (const k of ['A', 'B']) seen[k].add(text(await d[k].rr(GDISPLAYED_STRING_BATTLE, 0x12c)));
      return ((await d.A.r32(sym('gBattleMainFunc'))) & ~1) === sym('HandleTurnActionSelectionState');
    }, { max: 3600 });
    const said = (k, re) => [...seen[k]].find((l) => re.test(l));
    const intro = TEXTS.wattsonIntro, out = TEXTS.wattsonOut, twice = TEXTS.wattsonTwice;
    t.check(`introduction: "${BIG.name} would like to battle" and "${BIG.name} sent out X and Y", only once, in both`, ['A', 'B'].every((k) => said(k, intro) && said(k, out) && !said(k, twice)),
      `A "${said('A', intro)}" / "${said('A', out)}"${said('A', twice) ? ` / twice: "${said('A', twice)}"` : ''}; B "${said('B', intro)}" / "${said('B', out)}"`);
    const e = await d.A.rr(A.gEnemyParty, 6 * MON.bytes), f = await d.A.r32(A.gBattleTypeFlags);
    t.check(`his ${N} Pokémon, split: ${Math.ceil(N / 2)} on opponent 1 (slots 0-${Math.ceil(N / 2) - 1}) and ${Math.floor(N / 2)} on opponent 2 (slots 3-${2 + Math.floor(N / 2)}); multi battle`,
      FILLED.every((i) => e[i * MON.bytes + MON.level] > 0) && EMPTY.every((i) => e[i * MON.bytes + MON.level] === 0) && (f & BT_MULTI) !== 0, `levels ${levels(e)}, flags 0x${(f >>> 0).toString(16)}`);
    let n = 0;
    for (; n < (BIG.rounds ?? 1500); n++) {
      const free = async (x) => (await inOverworld(x)) && (await x.r8(A.sGlobalScriptContextStatus)) === 2 && (await x.r8(A.sLockFieldControls)) === 0;
      const fa = await free(d.A), fb = await free(d.B);
      if (fa && fb && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') break;
      if (!fa) await d.A.keys(KEY.A);
      if (!fb) await d.B.keys(KEY.A);
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    await d.step(60);
    const rA = await last(d.A), rB = await last(d.B);
    t.check(`they win and ${BIG.name} ends up defeated in both games`, rA.startsWith('1 ') && rB.startsWith('1 ') && (await flag(d.A, TFLAG + WATTSON)) === 1 && (await flagSet(d, d.B, TFLAG + WATTSON)) === 1,
      `A ${rA}, B ${rB} (${n} presses)${rA.startsWith('1 ') ? '' : '; ' + await d.diag()}`);
    const m1 = [await money(d.A), await money(d.B)];
    t.check(`prize: ${PRIZE} / 2 = ${PRIZE / 2} for each`, m1[0] - m0[0] === PRIZE / 2 && m1[1] - m0[1] === PRIZE / 2, `A ${m0[0]} -> ${m1[0]}, B ${m0[1]} -> ${m1[1]}`);
  } finally { await d.close(); }
}
