// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-drop: a player drops in the middle of a pair battle. Five moments, each with its own room: (1) at the
// 3+3 choice, (2) in a battle turn (after using a Potion), (3) just as the battle is decided, (4) in the
// world wait (the partner is busy and is retried) and (5) without dropping: B's network goes mute for 10 s.
// nobody dropping: (6) a stall in what A sends right at the start of the battle (it arrives all at once while B still
// closes the previous exchange; before the fix the first block was lost and the battle waited forever) and (7) a
// stuck battle without a disconnection (the bench makes A wait for B on something B is not running): after 10 s it is cancelled
// in both.
// In all of them: no game is left blocked, the battle is cancelled in both, each game goes back to how it was before the
// battle (team, bag, money; Calvin undefeated), the one who stays sees a notice in the console and, when the other returns,
// the battle can be repeated.
// "Dropping" means abruptly cutting B's connections to the server (netsim.cut: the server warns A with peer_left); in (5)
// nothing is closed, nothing just stops arriving (netsim.blackhole) and then comes back (netsim.heal).
// while B is away, A waits in our pause box ("Waiting for your partner...") instead of walking on alone. B's client
// would come back by itself in ~5 s; here it is kept away (its link cleared) so that window is seen, and rejoins by hand.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon) and 3 Potions.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, MON, pos, posStr, inOverworld, givePokemon, flag, flagSet, bagAt, PLAYER_PARTY, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { readFileSync } from 'node:fs';
import { sym, fn, REC, K, PLACE, dataFile } from '../lib/addr.mjs';
import { msgRe, msgAny } from '../lib/msg.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = 'disconnections: at the choice, in a turn, at the end, in the wait and mute network; nobody blocked and it repeats';

// the route pair of the "route102" state (PLACE.pair: Calvin 318 + Rick 615 on Emerald and an expansion hack; a game's own pair)
// and the walk into the first one's sight (PLACE.trainer.sight: LEFT 3 on Emerald); OUT steps out of the sight line, IN back in
// PLACE.pair.sight: the route pair's first trainer is another one; setup() teleports both beside him and SIGHT is the walk in
const CALVIN = PLACE.pair.a, RICK = PLACE.pair.b, SHARE = PLACE.pair.share, SIGHT = PLACE.pair.sight?.walk ?? PLACE.trainer.sight;
const IN = SIGHT[SIGHT.length - 1][0], OUT = { LEFT: 'RIGHT', RIGHT: 'LEFT', UP: 'DOWN', DOWN: 'UP' }[IN];
const intoSight = async (d) => { for (const [dir, n] of SIGHT) await d.walk(d.A, dir, n); };
// the choose screen as a grid of two columns (PLACE.gym.partyGrid, a game: slots 1,3,5 left, 2,4,6 right) or a list
const GRID = !!PLACE.gym?.partyGrid;
const TFLAG = 0x500, POTION = K.ITEM_POTION ?? 13, SB2_KEY = K.SB2_KEY; // the Potion per ROM (28 on pokeemerald-expansion)
const TURN_SELECT = sym('HandleTurnActionSelectionState'), MAIN_FUNC = sym('gBattleMainFunc'), ACTION_CURSOR = sym('gActionSelectionCursor');
// pret (reference only): CB2_HandleStartMultiBattle, gBattleCommunication, BattleIntroGetMonsData
// A game: its symbols.lua names no DoBattleIntro and pret's step has no counterpart there (pinned.lua), so the address
// comes from the stub's wild_intro hook row, which sits on DoBattleIntro's entry (the hack tool pins.DoBattleIntro)
const introRow = () => { const m = /\{ "wild_intro", "entry", (0x[0-9A-Fa-f]+),/.exec(readFileSync(dataFile('symbols.lua'), 'utf8')); if (!m) throw new Error('no wild_intro row'); return Number(m[1]); };
const CB2_START_MULTI = fn('CB2_HandleStartMultiPartnerBattle'), BATTLE_COMM = sym('gBattleCommunication'), GET_MONS_DATA = REC.engine === 'expansion'
  ? (() => { try { return sym('DoBattleIntro'); } catch { try { return introRow(); } catch { return sym('BattleIntroGetMonsData'); } } })() : sym('BattleIntroGetMonsData'); // the expansion has no such step: DoBattleIntro's first states fetch the data
// PLACE.autoHeal: the game heals the party before every trainer battle and every Pokemon has three PP Ups, so the
// invented Surf carries the PP that heal leaves (15 + 15 * 60 / 100 = 24) and the snapshot before the battle is the healed one
// PLACE.pair.strong: where the route pair outclasses these (a pair of six level-50 Pokemon each, scaled to the player's
// highest) the record's own strong stats, as rr41-items-wild-only takes them, and PLACE.pair.rounds the presses the longer battle needs
const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, PLACE.autoHeal ? 15 + Math.floor(15 * 60 / 100) : 15]], ...PLACE.pair.strong };
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
const last = (e) => e.lua('local r = coop.client.last_pair; return r and string.format("%d %s %s", r.outcome, tostring(r.aborted), tostring(r.at)) or "nil"');
const atTurn = async (e) => ((await e.r32(MAIN_FUNC)) & ~1) === TURN_SELECT;
const inMain = async (e) => (await e.r32(A.gMain + 4)) === (A.BattleMainCB2 | 1);
// gBattlerControllerFuncs[2] in B = HandleInputChooseAction: B's menu accepts keys (pair-battle-items)
const menuB = async (d) => ((await d.B.r32(sym('gBattlerControllerFuncs') + 8)) & ~1) === sym('HandleInputChooseAction#1');
const hexb = (b) => b.toString('hex');

async function tap(d, e, key, wait = 16) { await e.keys(key); await d.step(4); await e.keys(0); await d.step(wait); }
async function choose(d, e, slots) {
  let at = 1;
  for (const s of slots) {
    if (GRID) {
      const [c0, r0, c1, r1] = [(at - 1) % 2, Math.floor((at - 1) / 2), (s - 1) % 2, Math.floor((s - 1) / 2)];
      if (c1 > c0) await tap(d, e, KEY.RIGHT); else if (c1 < c0) await tap(d, e, KEY.LEFT);
      for (let r = r0; r < r1; r++) await tap(d, e, KEY.DOWN);
      for (let r = r0; r > r1; r--) await tap(d, e, KEY.UP);
      at = s;
    }
    while (at < s) { await tap(d, e, KEY.DOWN); at++; }
    while (at > s) { await tap(d, e, KEY.UP); at--; }
    await tap(d, e, KEY.A, 24); await tap(d, e, KEY.A, 24);
  }
  await tap(d, e, KEY.A, 30);
}
async function bagSlot(e, slot, id, qty) {
  const at = (await bagAt(e)) + slot * 4, key = (await e.r32((await e.r32(A.gSaveBlock2Ptr)) + SB2_KEY)) & 0xffff;
  if (id !== undefined) { await e.w16(at, id); await e.w16(at + 2, qty ^ key); }
  return (await e.r16(at + 2)) ^ key;
}
const money = (e) => e.lua('return tostring(coop.client.save:money())').then(Number);
// the party's layout (lib/game.mjs MON: pret's 100-byte mon, HP at +86; a game's flat 76-byte one, HP at +62) and the u16 that
// holds the fallen mark (lib/mon.lua MARK_AT: +30 in pret's; the data's MON_MARK_AT on the flat mon, +50)
const HP = MON.hp, MARK_AT = K.MON_MARK_AT ?? 30;
// Everything the cancelled battle must leave as it was
async function snapshot(e) {
  return { party: hexb(await e.rr(PLAYER_PARTY, 6 * MON.bytes)), count: await e.r8(PLAYER_PARTY_COUNT), potions: await bagSlot(e, 0),
    money: await money(e), calvin: await flag(e, TFLAG + CALVIN), rick: await flag(e, TFLAG + RICK) };
}
const same = (a, b) => a.party === b.party && a.count === b.count && a.potions === b.potions && a.money === b.money && a.calvin === b.calvin && a.rick === b.rick;
const sdiff = (a, b) => Object.keys(a).filter((k) => a[k] !== b[k]).map((k) => (k === 'party' ? 'team' : `${k} ${a[k]}->${b[k]}`)).join(', ') || 'same';
// free in the world: no script running and controls not locked
const free = async (e) => (await inOverworld(e)) && (await e.r8(A.sGlobalScriptContextStatus)) !== 0 && (await e.r8(A.sLockFieldControls)) === 0;
// or waiting for the partner in our pause box
const paused = async (e) => (await e.lua('return tostring(coop.client.trade.s and coop.client.trade.s.role)')) === 'W';
const freeOrPaused = async (e) => (await free(e)) || (await paused(e));
const settled = async (d) => (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil' && (await freeOrPaused(d.A)) && (await freeOrPaused(d.B));
// B's connection drops and its client does not come back by itself (rejoin() brings it back)
const dropB = async (d) => { d.net.cut(d.B); await d.B.lua('coop.client.link = nil'); };

// Presses A on whoever is still out of the world (passes battle texts) until both are free and without a pair battle.
// In the world nothing is pressed: A is still under Calvin and would talk to him again.
async function settle(d, max = 600) {
  for (let i = 0; i < max; i++) {
    if (await settled(d)) return i;
    for (const e of [d.A, d.B]) if (!(await inOverworld(e))) await e.keys(KEY.A);
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  return -1;
}
async function fight(d, max = PLACE.pair.rounds ?? 900) {
  for (let n = 0; n < max; n++) {
    if (await settled(d)) return n;
    for (const e of [d.A, d.B]) if (!(await free(e))) {
      const main = await inMain(e), cur = await e.r8(ACTION_CURSOR + (e === d.A ? 0 : 2));
      await e.keys(main && cur === 1 ? KEY.LEFT : KEY.A);
    }
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  return -1;
}
const STABLE = 360; // a little over RECONNECT_EVERY (300): a dropped rejoin would have come back once by then
let rjDiag = ''; // why the last rejoin failed
async function rejoin(d, code) {
  const fromA = d.A.logs.length, fromB = d.B.logs.length;
  await d.B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(d.B)})`);
  const together = async () => (await d.A.lua('return tostring(coop.client.partner_present)')) === 'true' &&
    (await d.B.lua('return tostring(coop.client.partner_present)')) === 'true' && !(await paused(d.A));
  const n = await d.until(together, { max: 1200 });
  let held = 0;
  if (n >= 0) while (held < STABLE && await together()) { await d.step(30); held += 30; }
  const ok = n >= 0 && held >= STABLE;
  const lines = (e, from) => e.logs.slice(from).filter((l) => !l.startsWith('@@coop-status') && !l.startsWith('__EVAL__') && /partner|room|disconnected|pause/i.test(l)).slice(-8).join(' | ');
  rjDiag = ok ? '' : `; rejoin failed (together after ${n}, held ${held}): A: ${lines(d.A, fromA)}; B: ${lines(d.B, fromB)}`;
  return ok ? n + held : -1;
}
// While B is away A is not blocked in a battle: it waits for B in our pause box
const waits = (d) => d.until(() => paused(d.A), { max: 600 });
let rtDiag = ''; // what both logs say when a retrigger fails
let early = false; // the last retrigger found Calvin's line already in A's log from before the walk (the race this function used to lose)
async function retrigger(d, { walk = true, from = d.A.logs.length } = {}) {
  // Calvin may already have seen A while it rejoined or walked out: then the battle line is in the log and A must not walk or press
  const pairLine = new RegExp(`trainer battle ${CALVIN}: pair battle`);
  early = d.A.hasLog(pairLine, from);
  if (walk && !early) await d.walk(d.A, IN, 1);
  for (let i = 0; i < 60 && !d.A.hasLog(pairLine, from); i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
  const ok = d.A.hasLog(new RegExp(`trainer battle ${CALVIN}: pair battle with ${RICK}`), from);
  const tailOf = (e) => e.logs.slice(from).filter((l) => !l.startsWith('@@') && !l.startsWith('__EVAL__')).slice(-12).join(' | ');
  const bst = await d.B.lua('local c = coop.client; return string.format("in_room %s sock %s link %s joining %s retry at %s (frame %s) peer %s", tostring(c.in_room), tostring(c.sock ~= nil), tostring(c.link ~= nil), tostring(c.joining ~= nil), tostring(c.reconnect_at), tostring(c.frame), tostring(c.partner_present))');
  rtDiag = ok ? '' : `; B client ${bst}; A at ${posStr(await pos(d.A))}, B at ${posStr(await pos(d.B))}; A log: ${tailOf(d.A)}; B log: ${tailOf(d.B)}`;
  return ok;
}
const notice = (e, from) => e.logs.slice(from).find((l) => msgAny(['note.pair_cancelled', 'note.pair_cancelled_lost', 'note.pair_cancelled_silent']).test(l));
// the cause is debug detail now: the client log line "pair battle cancelled: <why>", never a notice
const why = (e, from) => e.logs.slice(from).find((l) => /pair battle cancelled: /.test(l));

// New room with A and B on Route 102; A walks into Calvin's sight. n Pokémon per player (4 = choose screen).
async function setup(t, states, n = 1) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  const code = await d.connect();
  if (PLACE.pair.sight) { await teleport(d, d.B, ...PLACE.pair.sight.b); await teleport(d, d.A, ...PLACE.pair.sight.at); }
  // three species of the game's table (PLACE.gym.species: a game's Treecko and Mudkip rows are empty)
  const [S1, S2, S3] = PLACE.gym?.species ?? [277, 280, 283];
  const SPA = [S1, S2, S3, S1], SPB = [S3, S2, S1, S2];
  for (let i = 0; i < n; i++) {
    await givePokemon(d.A, { ...strong, species: SPA[i], slot: i, count: n });
    await givePokemon(d.B, { ...strong, species: SPB[i], slot: i, count: n });
  }
  await bagSlot(d.A, 0, POTION, 3); await bagSlot(d.B, 0, POTION, 3);
  await d.step(30);
  return { d, code };
}

export default async function (t, states) {
  t.note('invented setup: level 50 Pokémon (HP 200, stats 300, only Surf) and 3 Potions per player; A walks into Calvin\'s sight (Route 102)');

  // COOP_P12=2,5 runs only those sections (to repeat one)
  const want = (n) => !process.env.COOP_P12 || process.env.COOP_P12.split(',').includes(String(n));
  let d, code;

  // ---- (1) at the 3+3 choice: both with the choose screen open and B drops
  if (want(1)) {
  ({ d, code } = await setup(t, states, 4));
  try {
    const s0 = [await snapshot(d.A), await snapshot(d.B)];
    await intoSight(d);
    for (let i = 0; i < 60 && (await pairState(d.A)) === 'nil'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    const menu = await d.until(async () => (await pairState(d.A)) === 'menu_in' && (await pairState(d.B)) === 'menu_in', { max: 600 });
    await d.step(40);
    t.check('(1) both on the choose-3 screen', menu >= 0, `A ${await pairState(d.A)}, B ${await pairState(d.B)}`);
    const fromA = d.A.logs.length, fromB = d.B.logs.length;
    await dropB(d);
    await d.step(60);
    await choose(d, d.A, [1, 2, 3]);
    await choose(d, d.B, [1, 2, 3]);
    const ok = await settle(d);
    const s1 = [await snapshot(d.A), await snapshot(d.B)];
    t.check('(1) when each one closes their screen, the battle is cancelled in both: free in the world, no battle',
      ok >= 0, `A ${await pairState(d.A)} ${await last(d.A)}, B ${await pairState(d.B)} ${await last(d.B)}; ${await d.diag()}`);
    t.check('(1) both as before: team of 4 in their order, bag, money, Calvin and Rick undefeated',
      same(s0[0], s1[0]) && same(s0[1], s1[1]), `A ${sdiff(s0[0], s1[0])}; B ${sdiff(s0[1], s1[1])}`);
    t.check('(1) A (who stays) sees the notice in the console; B too (lost the connection)', !!notice(d.A, fromA) && !!notice(d.B, fromB),
      `A: ${notice(d.A, fromA)} | B: ${notice(d.B, fromB)}`);
    const w1 = await waits(d);
    t.check('(1) A is not blocked in the battle: it waits for B in the pause box', w1 >= 0, `${w1} frames; A at ${posStr(await pos(d.A))}`);
    const fromRej = d.A.logs.length; // count from before the rejoin: Calvin may see A at any frame of it
    const back = await rejoin(d, code);
    if (back >= 0 && !d.A.hasLog(new RegExp(`trainer battle ${CALVIN}: pair battle`), fromRej)) await d.walk(d.A, OUT, 1); // out of Calvin's sight and back in (not if he already saw A)
    const again = back >= 0 && (await retrigger(d, { from: fromRej }));
    const menu2 = await d.until(async () => (await pairState(d.A)) === 'menu_in' && (await pairState(d.B)) === 'menu_in', { max: 600 });
    t.check('(1) B returns to the room and the battle repeats: Calvin sees A and both return to the choose screen', back >= 0 && again && menu2 >= 0,
      `return ${back}${rjDiag}, Calvin ${again}${early ? ' (seen before the walk)' : ''}${rtDiag}, choose ${menu2}; ${await d.diag()}`);
  } finally { await d.close(); }
  }

  // ---- (2) in a turn: B uses a Potion and drops
  if (want(2)) {
  ({ d, code } = await setup(t, states, 1));
  try {
    await d.B.w16(PLAYER_PARTY + HP, 50);
    const s0 = [await snapshot(d.A), await snapshot(d.B)];
    await intoSight(d);
    for (let i = 0; i < 60 && (await pairState(d.A)) !== 'battle'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    const sel = await d.until(() => atTurn(d.A), { max: 3600 });
    // .5: B runs behind A; keys are pressed when its menu already accepts them, not blindly
    await d.until(() => menuB(d), { max: 3600 });
    await d.step(20);
    // B: BAG, the Potion, USE, their Pokémon and back to the battle. PLACE.battleBagWhy (a game: no BAG in the battle's action
    // menu): B's turn action is its move instead (FIGHT, the first move), and its Potions stay at 3
    if (PLACE.battleBagWhy) { await tap(d, d.B, KEY.A, 40); await tap(d, d.B, KEY.A, 150); } else {
      await tap(d, d.B, KEY.RIGHT, 20); await tap(d, d.B, KEY.A, 120); await tap(d, d.B, KEY.A, 40); await tap(d, d.B, KEY.A, 150); await tap(d, d.B, KEY.A, 150);
      for (let i = 0; i < 10 && !(await inMain(d.B)); i++) await tap(d, d.B, KEY.A, 60);
    }
    await d.step(60);
    const used = await bagSlot(d.B, 0);
    if (PLACE.battleBagWhy) t.check(`(2) both in the battle and B chooses its move (no Potion: ${PLACE.battleBagWhy})`, sel >= 0 && used === 3 && !(await menuB(d)) && (await pairState(d.B)) === 'battle', `selection ${sel}, B's Potions ${used}, B's menu still open ${await menuB(d)}`);
    else t.check('(2) both in the battle and B spends a Potion (3 -> 2)', sel >= 0 && used === 2 && (await pairState(d.B)) === 'battle', `selection ${sel}, B's Potions ${used}`);
    const fromA = d.A.logs.length, fromB = d.B.logs.length;
    await dropB(d);
    const back0 = await d.until(async () => (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil', { max: 1200 });
    const ok = await settle(d);
    const s1 = [await snapshot(d.A), await snapshot(d.B)];
    t.check('(2) the battle is cut in both and they return to the world, free', back0 >= 0 && ok >= 0,
      `${back0} frames; A ${await last(d.A)}, B ${await last(d.B)}; ${await d.diag()}`);
    t.check('(2) both as before the battle: B with their 3 Potions and their Pokémon with 50 HP; money; Calvin and Rick undefeated',
      same(s0[0], s1[0]) && same(s0[1], s1[1]), `A ${sdiff(s0[0], s1[0])}; B ${sdiff(s0[1], s1[1])}`);
    t.check('(2) notice in the console of A and B', !!notice(d.A, fromA) && !!notice(d.B, fromB), `A: ${notice(d.A, fromA)} | B: ${notice(d.B, fromB)}`);
    const w2 = await waits(d);
    t.check('(2) A waits for B in the pause box', w2 >= 0, `${w2} frames`);
    const fromRej = d.A.logs.length; // count from before the rejoin: Calvin may see A at any frame of it
    const back = await rejoin(d, code);
    if (back >= 0 && !d.A.hasLog(new RegExp(`trainer battle ${CALVIN}: pair battle`), fromRej)) await d.walk(d.A, OUT, 1); // out of Calvin's sight and back in (not if he already saw A)
    const again = back >= 0 && (await retrigger(d, { from: fromRej }));
    const bt = await d.until(async () => (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', { max: 1200 });
    const nf = bt >= 0 ? await fight(d) : -2, won = nf >= 0;
    await d.step(60);
    const fl = async (x) => `${await flagSet(d, x, TFLAG + CALVIN)}${await flagSet(d, x, TFLAG + RICK)}`;
    t.check('(2) B returns, the battle repeats in full and they win it: Calvin and Rick defeated in both',
      again && won && (await last(d.A)).startsWith('1 ') && (await last(d.B)).startsWith('1 ') && (await fl(d.A)) === '11' && (await fl(d.B)) === '11',
      `return ${back}${rjDiag}, Calvin ${again}${early ? ' (seen before the walk)' : ''}${rtDiag}, battle ${bt}, presses ${nf}; A ${await last(d.A)} ${await fl(d.A)}, B ${await last(d.B)} ${await fl(d.B)}${won ? '' : '; ' + await d.diag()}`);
  } finally { await d.close(); }
  }

  // ---- (3) at the end: B drops as soon as the battle is decided (A, which runs it, already has a result)
  if (want(3)) {
  ({ d, code } = await setup(t, states, 1));
  try {
    const s0 = [await snapshot(d.A), await snapshot(d.B)];
    await intoSight(d);
    for (let i = 0; i < 60 && (await pairState(d.A)) !== 'battle'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    await d.until(() => atTurn(d.A), { max: 3600 });
    let decided = -1;
    for (let i = 0; i < 900 && decided < 0; i++) {
      if ((await d.A.r8(A.gBattleOutcome)) !== 0) { decided = i; break; }
      for (const e of [d.A, d.B]) {
        const main = await inMain(e), cur = await e.r8(ACTION_CURSOR + (e === d.A ? 0 : 2));
        await e.keys(main && cur === 1 ? KEY.LEFT : KEY.A);
      }
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(10);
    }
    const fromA = d.A.logs.length, fromB = d.B.logs.length;
    await dropB(d);
    t.check('(3) the battle is decided (gBattleOutcome in A) and B drops at that moment', decided >= 0, `result ${await d.A.r8(A.gBattleOutcome)}`);
    const ok = await settle(d, 900);
    const rA = await last(d.A), rB = await last(d.B);
    const s1 = [await snapshot(d.A), await snapshot(d.B)];
    t.check('(3) neither is left blocked: both free in the world, no battle', ok >= 0, `A ${rA}, B ${rB}; ${await d.diag()}`);
    // Each game either finished the battle (wins: Calvin and Rick defeated, the prize) or cancelled it (all as before)
    const okSide = (r, a, b) => (r.startsWith('1 ') && b.calvin === 1 && b.rick === 1 && b.money === a.money + SHARE) || (r.startsWith('0 ') && same(a, b));
    t.check(`(3) each game ends up coherent: either it finished the battle (won, Calvin and Rick defeated, prize ${SHARE}) or it cancelled it (all as before)`,
      okSide(rA, s0[0], s1[0]) && okSide(rB, s0[1], s1[1]), `A ${rA}: ${sdiff(s0[0], s1[0])}; B ${rB}: ${sdiff(s0[1], s1[1])}`);
    t.note(`(3) what happened: A ${rA.startsWith('1 ') ? 'finished the battle' : 'cancelled it'}, B ${rB.startsWith('1 ') ? 'finished the battle' : 'cancelled it'}; notice in A: ${notice(d.A, fromA) ?? 'none (their battle had already finished)'}`);
    const fromRej = d.A.logs.length; // count from before the rejoin: Calvin may see A at any frame of it
    const back = await rejoin(d, code);
    await d.step(120);
    const fl = async (x) => `${await flag(x, TFLAG + CALVIN)}${await flag(x, TFLAG + RICK)}`;
    const fa = await fl(d.A), fb = await fl(d.B);
    let again = true;
    if (fa === '00') again = (await retrigger(d, { from: fromRej })) && (await d.until(async () => (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', { max: 1200 })) >= 0;
    t.check('(3) when B returns both agree (the shared story carries the result) and, if it was cancelled, it repeats', back >= 0 && fa === fb && again,
      `return ${back}${rjDiag}; Calvin/Rick A ${fa}, B ${fb}; repeated ${again}${back >= 0 ? '' : `; ${await d.diag()}; script A ${(await d.A.r32(A.sGlobalScriptContext + 8)).toString(16)} B ${(await d.B.r32(A.sGlobalScriptContext + 8)).toString(16)}; B ${await d.B.lua('local c = coop.client; return string.format("in_room %s sock %s link %s joining %s retry at %s (frame %s) trade %s scene %s pb %s", tostring(c.in_room), tostring(c.sock ~= nil), tostring(c.link ~= nil), tostring(c.joining ~= nil), tostring(c.reconnect_at), tostring(c.frame), tostring(c.trade.s and c.trade.s.role), tostring(c.scene and c.scene.state), tostring(c.pb_request ~= nil))')}; B log since the drop: ${d.B.logs.slice(fromB).filter((l) => !l.startsWith('@@') && !l.startsWith('__EVAL__')).slice(-20).join(' | ')}`}`);
  } finally { await d.close(); }
  }

  // ---- (4) in the world wait: B has the menu open (A waits and retries) and B drops
  if (want(4)) {
  ({ d, code } = await setup(t, states, 1));
  try {
    const s0 = [await snapshot(d.A), await snapshot(d.B)];
    await d.B.press(KEY.START, 4, 30); await d.step(30);
    const fromA = d.A.logs.length;
    await intoSight(d);
    for (let i = 0; i < 60 && !d.A.hasLog(/pair battle with/, fromA); i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    await d.step(120);
    const waiting = (await d.A.lua('return tostring(coop.client.pb_request ~= nil)')) === 'true' && (await d.A.r8(A.sLockFieldControls)) !== 0;
    t.check('(4) A talked to Calvin and waits for B (busy): blocked and retrying', waiting, `request ${await d.A.lua('return tostring(coop.client.pb_request ~= nil)')}`);
    await dropB(d);
    await d.step(120);
    await d.B.press(KEY.B, 4, 30);
    const ok = await settle(d);
    const s1 = [await snapshot(d.A), await snapshot(d.B)];
    t.check('(4) the wait is cancelled: A free in the world, no battle (not even the original), Calvin undefeated; B free',
      ok >= 0 && same(s0[0], s1[0]) && same(s0[1], s1[1]) && (await inOverworld(d.A)), `A ${sdiff(s0[0], s1[0])}; B ${sdiff(s0[1], s1[1])}; ${await d.diag()}`);
    t.check('(4) notice in the console of A', !!notice(d.A, fromA), notice(d.A, fromA) ?? d.A.logs.slice(fromA).join(' | '));
    const w4 = await waits(d);
    t.check('(4) A waits for B in the pause box', w4 >= 0, `${w4} frames`);
    const fromRej = d.A.logs.length; // count from before the rejoin: Calvin may see A at any frame of it
    const back = await rejoin(d, code);
    if (back >= 0 && !d.A.hasLog(new RegExp(`trainer battle ${CALVIN}: pair battle`), fromRej)) await d.walk(d.A, OUT, 1); // out of Calvin's sight and back in (not if he already saw A)
    const again = back >= 0 && (await retrigger(d, { from: fromRej }));
    const bt = await d.until(async () => (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', { max: 1200 });
    t.check('(4) B returns and the battle repeats', again && bt >= 0, `return ${back}${rjDiag}, Calvin ${again}${early ? ' (seen before the walk)' : ''}${rtDiag}, battle ${bt}`);
  } finally { await d.close(); }
  }

  // ---- (5) mute network: in a turn, nothing reaches or leaves B for more than 10 s (without closing the connection)
  if (want(5)) {
  ({ d, code } = await setup(t, states, 1));
  try {
    const s0 = [await snapshot(d.A), await snapshot(d.B)];
    await intoSight(d);
    for (let i = 0; i < 60 && (await pairState(d.A)) !== 'battle'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    const sel = await d.until(() => atTurn(d.A), { max: 3600 });
    const fromA = d.A.logs.length, fromB = d.B.logs.length;
    d.net.blackhole(d.B);
    const back0 = await d.until(async () => (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil', { max: 1500 });
    const ok = await settle(d);
    const s1 = [await snapshot(d.A), await snapshot(d.B)];
    t.check('(5) after 10 s with no news the battle is cut in both and they return to the world, free', sel >= 0 && back0 >= 0 && ok >= 0,
      `${back0} frames; A ${await last(d.A)}, B ${await last(d.B)}; ${await d.diag()}`);
    t.check('(5) both as before the battle', same(s0[0], s1[0]) && same(s0[1], s1[1]), `A ${sdiff(s0[0], s1[0])}; B ${sdiff(s0[1], s1[1])}`);
    t.check('(5) notice in the console of both (the friendly one; the cause, the partner not responding, in the log)', !!notice(d.A, fromA) && !!notice(d.B, fromB) && /is not responding/.test(why(d.A, fromA) ?? '') && /is not responding/.test(why(d.B, fromB) ?? ''),
      `A: ${notice(d.A, fromA)} (${why(d.A, fromA)}) | B: ${notice(d.B, fromB)} (${why(d.B, fromB)})`);
    const from5 = d.A.logs.length;
    d.net.heal(d.B);
    await d.step(120);
    const still = (await d.A.lua('return tostring(coop.client.partner_present)')) === 'true' && (await d.B.lua('return tostring(coop.client.partner_present)')) === 'true';
    const backA = d.A.hasLog(msgRe('note.partner_back'), from5);
    // with the partner back, Calvin (who is still next to A) sees them at once: no need to move
    const seen = (await d.A.r8(A.sLockFieldControls)) !== 0;
    const again = await retrigger(d, { walk: !seen, from: from5 });
    const bt = await d.until(async () => (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', { max: 1200 });
    t.check('(5) the network comes back (what was held arrives late and is discarded), A sees "responding again" and the battle repeats in the same room', still && backA && again && bt >= 0,
      `room ${still}, notice ${backA}, Calvin sees them alone ${seen}, Calvin ${again}${early ? ' (seen before the walk)' : ''}${rtDiag}, battle ${bt}; ${await d.diag()}`);
  } finally { await d.close(); }
  }

  // ---- (6) burst at the start: what A sends is held from its last block of the previous exchange
  // (CB2_HandleStartMultiBattle, step 0x0f) until A has sent the three blocks of the battle's first Pokémon
  // (BattleIntroGetMonsData, A only waits for B: 0x10). When released, everything arrives at once in B while it closes the exchange.
  if (want(6)) {
  ({ d, code } = await setup(t, states, 1));
  try {
    await intoSight(d);
    let held = false, released = false;
    for (let i = 0; i < 1500 && !released; i++) {
      const cb2 = await d.A.r32(A.gMain + 4);
      if (!held && cb2 === CB2_START_MULTI && (await d.A.r8(BATTLE_COMM)) === 0x0f) { d.net.blackhole(d.A, 'up'); held = true; }
      if (held && ((await d.A.r32(MAIN_FUNC)) & ~1) === GET_MONS_DATA && (await d.A.r32(A.gBattleControllerExecFlags)) === 0x10) {
        d.net.heal(d.A, 'up'); released = true;
      }
      if (!held) { await d.A.keys(i % 9 === 0 ? KEY.A : 0); }
      await d.step(2);
    }
    if (held && !released) d.net.heal(d.A, 'up');
    const sel = await d.until(() => atTurn(d.A), { max: 3600 });
    t.check('(6) after the burst the battle gets through the introduction and reaches the first turn (before the fix it kept waiting for B)',
      `held ${held}, released ${released}, turn ${sel}; ${await d.diag()}`);
    const n = await fight(d);
    const fl = async (x) => `${await flagSet(d, x, TFLAG + CALVIN)}${await flagSet(d, x, TFLAG + RICK)}`;
    t.check('(6) they win and return to the world: Calvin and Rick defeated in both', n >= 0 && (await last(d.A)).startsWith('1 ') &&
      (await last(d.B)).startsWith('1 ') && (await fl(d.A)) === '11' && (await fl(d.B)) === '11',
      `${n} presses; A ${await last(d.A)} ${await fl(d.A)}, B ${await last(d.B)} ${await fl(d.B)}; ${await d.diag()}`);
  } finally { await d.close(); }
  }

  // ---- (7) stall without a disconnection: the partner is still there (heartbeats) but the battle cannot go on
  if (want(7)) {
  ({ d, code } = await setup(t, states, 1));
  try {
    t.note('(7) invented setup: on the first turn the bench sets bit 7 of gBattleControllerExecFlags in A (A waits for B to finish battler 3, which B\'s game is not running), like the lost block from before the fix');
    const s0 = [await snapshot(d.A), await snapshot(d.B)];
    await intoSight(d);
    for (let i = 0; i < 60 && (await pairState(d.A)) !== 'battle'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    // with A's menu already on screen and the opponents (battlers 1 and 3) already finished in both: nobody else touches bit 7
    const sel = await d.until(async () => (await atTurn(d.A)) && ((await d.A.r32(A.gBattleControllerExecFlags)) & 0xf00000ab) === 1, { max: 3600 });
    const fromA = d.A.logs.length, fromB = d.B.logs.length;
    await d.A.w32(A.gBattleControllerExecFlags, ((await d.A.r32(A.gBattleControllerExecFlags)) | 0x80) >>> 0);
    const back0 = await d.until(async () => (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil', { max: 1500 });
    // both in the world; A may be blocked again right away: Calvin, next to them, sees them again (the partner is still there)
    const ok = await d.until(async () => (await inOverworld(d.A)) && (await free(d.B)), { max: 600 });
    const s1 = [await snapshot(d.A), await snapshot(d.B)];
    t.check('(7) after 10 s the battle is cut in both (no disconnection) and they return to the world', sel >= 0 && back0 >= 0 && ok >= 0,
      `${back0} frames; A ${await last(d.A)}, B ${await last(d.B)}; ${await d.diag()}`);
    t.check('(7) both as before the battle', same(s0[0], s1[0]) && same(s0[1], s1[1]), `A ${sdiff(s0[0], s1[0])}; B ${sdiff(s0[1], s1[1])}`);
    t.check('(7) notice in the console of both (the friendly one); in the log A "got stuck", B "your partner cancelled it"',
      !!notice(d.A, fromA) && !!notice(d.B, fromB) && /got stuck/.test(why(d.A, fromA) ?? '') && /cancelled it/.test(why(d.B, fromB) ?? ''), `A: ${why(d.A, fromA)} | B: ${why(d.B, fromB)}`);
    const seen = (await d.A.r8(A.sLockFieldControls)) !== 0;
    const from7 = d.A.logs.length;
    const again = await retrigger(d, { walk: !seen, from: from7 });
    const bt = await d.until(async () => (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', { max: 1200 });
    t.check('(7) the battle repeats in the same room', again && bt >= 0, `Calvin sees them alone ${seen}, Calvin ${again}${early ? ' (seen before the walk)' : ''}${rtDiag}, battle ${bt}; ${await d.diag()}`);
  } finally { await d.close(); }
  }

  // ---- (8) a disconnection in a battle turn never undoes a death. With lives on (they include
  // permadeath), A's Pokémon falls in the battle (its HP written to 0: invented), B drops, the cancel puts the party from before the
  // battle back (full HP), and still the fallen mark stays and A's lives count it (before the fix the death waited for A to be free,
  // and the rematch with the partner came first).
  if (want(8)) {
  ({ d, code } = await setup(t, states, 1));
  try {
    // with the both players' consent given (invented): on a state past the first Pokemon lives is
    // under the rule-lock and would wait for B's yes; where the lock is not on (Emerald's state) the flag changes nothing
    const lit = (k, v) => `return tostring((coop.client:set_rule("${k}", ${v}, true)))`;
    const set = await d.A.lua(lit('lives', 3));
    const got = await d.until(async () => (await d.B.lua('return tostring(coop.client:_rules().lives)')) === '3', { max: 300 });
    await d.step(120);
    const lives = () => d.A.lua('local c = coop.client.challenge return tostring(c.lives) .. "/" .. tostring(c.lives_max)');
    const l0 = await lives();
    await intoSight(d);
    for (let i = 0; i < 60 && (await pairState(d.A)) !== 'battle'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    const sel = await d.until(() => atTurn(d.A), { max: 3600 });
    await d.A.w16(PLAYER_PARTY + HP, 0);
    await d.step(40);
    const fell = await d.A.lua('local n = 0 for _ in pairs(coop.client.challenge.fell) do n = n + 1 end return tostring(n)');
    await dropB(d);
    const back0 = await d.until(async () => (await pairState(d.A)) === 'nil', { max: 1200 });
    await settle(d);
    const back = await rejoin(d, code);
    // the mark (lib/mon.lua mark16): pret's unused u16 is 0xFA11; 1.9.2's unused bit 15 (the data's MON_MARK_MASK / MON_MARK)
    const MARK_MASK = K.MON_MARK_MASK ?? 0xffff, MARK = K.MON_MARK ?? 0xfa11;
    const mark = await d.until(async () => ((await d.A.r16(PLAYER_PARTY + MARK_AT)) & MARK_MASK) === MARK, { max: 1200 });
    await d.step(150);
    const r = { set, got, l0, sel, fell, back0, back, mark, hp: await d.A.r16(PLAYER_PARTY + HP), m: (await d.A.r16(PLAYER_PARTY + MARK_AT)).toString(16), l1: await lives() };
    t.check('(8) a death in a cancelled battle stays: the party from before the battle comes back, the fallen mark too, A\'s lives 3 -> 2',
      set === 'true' && got >= 0 && l0 === '3/3' && sel >= 0 && fell === '1' && back0 >= 0 && mark >= 0 && r.l1 === '2/3', JSON.stringify(r));
  } finally { await d.close(); }
  }
}
