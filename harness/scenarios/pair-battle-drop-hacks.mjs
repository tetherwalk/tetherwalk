// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-drop-hacks: a drop in the middle of a pair battle on the games pair-battle-drop does not run on
// (pair-battle-drop checks Emerald's CB2_HandleStartMultiPartnerBattle at import; a CFRU game has none). pair-battle-drop (2)'s moment with
// drop-while-walking's method: the pair battle reaches its second turn, B's connection drops there (netsim.cut) and B's client is left to come
// back by itself, as a tester's phone would. Checks: the battle is cancelled in both games and both return to the world; each game
// is as it was before the battle (team, money, the pair undefeated); A waits for B in the pause box; B's client goes back to the room
// by itself and both play on (A walks, the partner is seen again).
// Invented memory setup (it does not exist in the game): one strong Pokemon per player (pair-battle-drop's), only Surf.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, MON, pos, posStr, inOverworld, givePokemon, flag, PLAYER_PARTY, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { sym, PLACE, REC, FAMILY } from '../lib/addr.mjs';
import { msgRe, msgAny } from '../lib/msg.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = 'a drop in turn 2 of a pair battle: cancelled in both, nothing changed, B comes back by itself and both play on';
export const unlocked = true;

export function skip() {
  // On English Emerald the second turn's menu never opens for this scenario's key presses (the battle starts; B's menu reads -1 after 227 presses), while pair-battle-drop (2) runs the same moment there with the game's own menu handling and passes 32/32
  if (FAMILY === 'emerald') return 'Emerald has pair-battle-drop (2) for this moment; this scenario\'s menu presses do not reach the native multi-partner turn menu (B1 triage)';
  if (PLACE.pairWhy) return `no pair battle on this game yet: ${PLACE.pairWhy}`;
  return undefined;
}

const TFLAG = 0x500, PA = PLACE.pair.a, PB = PLACE.pair.b;
const SIGHT = PLACE.pair.sight?.walk ?? PLACE.trainer.sight;
const TURN_SELECT = sym('HandleTurnActionSelectionState'), MAIN_FUNC = sym('gBattleMainFunc'), ACTION_CURSOR = sym('gActionSelectionCursor');
const CHOOSE_ACTION = sym('HandleInputChooseAction#1'), CTRL_FUNCS = sym('gBattlerControllerFuncs');
const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]], ...PLACE.pair.strong };
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
const last = (e) => e.lua('local r = coop.client.last_pair; return r and string.format("%d %s %s", r.outcome, tostring(r.aborted), tostring(r.at)) or "nil"');
const atTurn = async (e) => ((await e.r32(MAIN_FUNC)) & ~1) === TURN_SELECT;
const inMain = async (e) => (await e.r32(A.gMain + 4)) === (A.BattleMainCB2 | 1);
const menuB = async (d) => ((await d.B.r32(CTRL_FUNCS + 8)) & ~1) === CHOOSE_ACTION;
const hexb = (b) => b.toString('hex');
const money = (e) => e.lua('return tostring(coop.client.save:money())').then(Number);
async function snapshot(e) {
  return { party: hexb(await e.rr(PLAYER_PARTY, 6 * MON.bytes)), count: await e.r8(PLAYER_PARTY_COUNT), money: await money(e),
    pa: await flag(e, TFLAG + PA), pb: await flag(e, TFLAG + PB) };
}
const same = (a, b) => Object.keys(a).every((k) => a[k] === b[k]);
const sdiff = (a, b) => Object.keys(a).filter((k) => a[k] !== b[k]).map((k) => (k === 'party' ? 'team' : `${k} ${a[k]}->${b[k]}`)).join(', ') || 'same';
const free = async (e) => (await inOverworld(e)) && (await e.r8(A.sGlobalScriptContextStatus)) !== 0 && (await e.r8(A.sLockFieldControls)) === 0;
const role = (e) => e.lua('return tostring(coop.client.trade.s and coop.client.trade.s.role)');
const paused = async (e) => (await role(e)) === 'W';
const settled = async (d) => (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil' &&
  ((await free(d.A)) || (await paused(d.A))) && ((await free(d.B)) || (await paused(d.B)));
const notice = (e, from) => e.logs.slice(from).find((l) => msgAny(['note.pair_cancelled', 'note.pair_cancelled_lost', 'note.pair_cancelled_silent']).test(l));

// one press per tick on whoever is in the battle: FIGHT and the first move (the cursor kept on FIGHT), texts passed
async function pressTurn(d) {
  for (const e of [d.A, d.B]) if (!(await inOverworld(e))) {
    const cur = await e.r8(ACTION_CURSOR + (e === d.A ? 0 : 2));
    await e.keys((await inMain(e)) && cur === 1 ? KEY.LEFT : KEY.A);
  }
  await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
}

export default async function (t, states) {
  t.note("invented setup: one level 50 Pokémon per player (HP 200, stats 300, only Surf); A walks into the route pair's sight");
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    if (PLACE.pair.sight) { await teleport(d, d.B, ...PLACE.pair.sight.b); await teleport(d, d.A, ...PLACE.pair.sight.at); }
    const [S1, S2] = PLACE.gym?.species ?? [277, 280];
    await givePokemon(d.A, { ...strong, species: S1, slot: 0, count: 1 });
    await givePokemon(d.B, { ...strong, species: S2, slot: 0, count: 1 });
    await d.step(30);
    const s0 = [await snapshot(d.A), await snapshot(d.B)];
    for (const [dir, n] of SIGHT) await d.walk(d.A, dir, n);
    for (let i = 0; i < 60 && (await pairState(d.A)) !== 'battle'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    const t1 = await d.until(() => atTurn(d.A), { max: 3600 });
    // turn 1: both fight; then the second turn's selection, with B's menu open
    let n = 0;
    for (; n < 400 && (await atTurn(d.A)); n++) await pressTurn(d);
    for (; n < 800 && !(await atTurn(d.A)) && (await pairState(d.A)) === 'battle'; n++) await pressTurn(d);
    const t2 = await d.until(() => menuB(d), { max: 1200 });
    await d.step(20);
    const inBattle = [await pairState(d.A), await pairState(d.B)];
    t.check('in the pair battle, at the second turn with B\'s action menu open', t1 >= 0 && t2 >= 0 && inBattle.join() === 'battle,battle',
      `turn 1 after ${t1}, ${n} presses, B's menu ${t2}; pair ${inBattle}`);

    const fromA = d.A.logs.length, fromB = d.B.logs.length;
    await d.B.lua('collectgarbage("stop"); return "ok"'); // as drop-while-walking: the dropped socket is still uncollected when the new one connects
    d.net.cut(d.B);
    const back0 = await d.until(async () => (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil', { max: 1200 });
    let ok = -1;
    for (let i = 0; i < 600; i++) {
      if (await settled(d)) { ok = i; break; }
      for (const e of [d.A, d.B]) if (!(await inOverworld(e))) await e.keys(KEY.A);
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    const s1 = [await snapshot(d.A), await snapshot(d.B)];
    t.check('B drops in turn 2: the battle is cancelled in both and both return to the world', back0 >= 0 && ok >= 0,
      `${back0} frames, settled ${ok}; A ${await last(d.A)}, B ${await last(d.B)}; ${await d.diag()}`);
    t.check('both as before the battle: team, money, the route pair undefeated', same(s0[0], s1[0]) && same(s0[1], s1[1]),
      `A ${sdiff(s0[0], s1[0])}; B ${sdiff(s0[1], s1[1])}`);
    t.check('notice in the console of A and B', !!notice(d.A, fromA) && !!notice(d.B, fromB), `A: ${notice(d.A, fromA)} | B: ${notice(d.B, fromB)}`);

    // B's client comes back by itself (nobody types anything) and both play on
    const fromB2 = d.B.logs.length;
    const together = async () => (await d.A.lua('return tostring(coop.client.partner_present)')) === 'true' &&
      (await d.B.lua('return tostring(coop.client.in_room)')) === 'true' && (await role(d.A)) === 'nil' && (await role(d.B)) === 'nil';
    const back = await d.until(together, { max: 2400 });
    await d.B.lua('collectgarbage("restart"); collectgarbage("collect"); collectgarbage("collect"); return "ok"');
    await d.step(360);
    const still = await together();
    t.check("B's client goes back to the room by itself, both resume, and the connection holds (360 frames)",
      back >= 0 && still && d.B.hasLog(/room|partner/i, fromB2), `back after ${back}, still ${still}; A role ${await role(d.A)}, B role ${await role(d.B)}`);
    // nobody is stuck: B has control and walks; A stands where the route pair sees it, so (B near, the pair undefeated) their approach
    // starts again as in the game: their lines wait for A's button and the pair battle starts over, the notice's "you can try again"
    const st = async (e) => `status ${await e.r8(A.sGlobalScriptContextStatus)} lock ${await e.r8(A.sLockFieldControls)} world ${await inOverworld(e)} pc 0x${(await e.r32(A.sGlobalScriptContext + 8)).toString(16)}`;
    const fromA3 = d.A.logs.length;
    const freeB = await free(d.B), stA = await st(d.A);
    const pB = await pos(d.B), pB2 = await d.walk(d.B, 'LEFT', 1); // away from the pair (whose sight is east of B on both games)
    await d.walk(d.B, 'RIGHT', 1);
    let presses = 0;
    const fromB3 = d.B.logs.length;
    for (; presses < 80 && !(await free(d.A)) && (await pairState(d.A)) !== 'battle'; presses++) { await d.A.press(KEY.A, 4, 4); await d.step(26); }
    // B follows A into the battle one message later: at 80/30 B still read "ready" (its pick sent, A's not received yet) on the
    // frame A's read "battle", so B gets the time the partner's pick takes to arrive
    if ((await pairState(d.A)) === 'battle') await d.until(async () => (await pairState(d.B)) === 'battle', { max: 600 });
    const pA = await pos(d.A);
    const pA2 = (await free(d.A)) ? await d.walk(d.A, 'DOWN', 1) : pA;
    const again = [await pairState(d.A), await pairState(d.B)].join();
    t.check("nobody is stuck: B walks, and A goes through the pair's lines (the battle starts over) or walks",
      freeB && (pB2.x !== pB.x || pB2.y !== pB.y) && (again === 'battle,battle' || pA2.x !== pA.x || pA2.y !== pA.y),
      `B ${posStr(pB)} -> ${posStr(pB2)}; A ${stA}, then ${presses} A presses: pair ${again}, A ${posStr(pA)} -> ${posStr(pA2)} ${await st(d.A)}; B ${await st(d.B)} B log ${d.B.logs.slice(fromB3).filter((l) => !/^(@@|__EVAL__)/.test(l)).slice(-5).join(' / ')}; A log ${d.A.logs.slice(fromA3).filter((l) => !/^(@@|__EVAL__)/.test(l)).slice(-5).join(' / ')}`);
  } finally { await d.close(); }
}
