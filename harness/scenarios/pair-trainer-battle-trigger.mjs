// SPDX-License-Identifier: GPL-3.0-or-later

// pair-trainer-battle-trigger: when a trainer battle goes as a pair battle and how. (1) With no partner in the room, Calvin battles as in the
// original. (2) With the partner nearby, Calvin sees A and battles together with Rick (his route pair) against both; if the
// partner is busy (menu open) they are asked again until they can. (3) A loose one-Pokémon trainer (Josh) battles
// together with another trainer of his map even if far away: 2 against 2, not 2 against 1. (4) If they lose: both to the Pokémon Center, healed, and each loses half of
// what the original would take.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon) and, in (3), the test warning
// to the Rustboro City gym.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, MON, cb2, pos, posStr, inOverworld, givePokemon, giveOwn, warpVia, flag, flagSet, PLAYER_PARTY, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { sym, pairText, TEXTS, K, PLACE, SPECIES } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = 'when and how a trainer battle goes as a pair battle (alone, route pair, loose trainer, defeat)';
// runs on a record that is not playable yet too, under the bench-only unlock (harness/run.mjs)
export const unlocked = true;

// the route pair of the "route102" state (PLACE.pair; FireRed: Ben + Colton) and a loose one-Pokémon trainer (PLACE.loose,
// Emerald only: FireRed's are in later maps); the text below names Emerald's
const T = PLACE.trainer, PAIR = PLACE.pair, L = PLACE.loose;
const CALVIN = PAIR?.a, RICK = PAIR?.b, TFLAG = K.TRAINER_FLAGS_START;
const [NAME_A, NAME_B] = (PAIR?.names ?? ' + ').split(' + ');
const BT = { LINK: K.BT_LINK, MULTI: K.BT_MULTI };
// PAIR.sight: where the route pair's first trainer is not the bench's PLACE.trainer, both
// are teleported (invented setup): B to `b`, within the together rule's reach (lib/together.lua), and A to `at`, from where `walk`
// takes A into that trainer's line of sight
const toSight = async (d) => { if (PAIR?.sight) { await teleport(d, d.B, ...PAIR.sight.b); await teleport(d, d.A, ...PAIR.sight.at); } };
const walkIn = async (d) => { for (const [dir, n] of PAIR?.sight?.walk ?? T.sight) await d.walk(d.A, dir, n); };
const hex = (n) => `0x${(n >>> 0).toString(16)}`;
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
const money = (e) => e.lua('return tostring(coop.client.save:money())').then(Number);
const last = (e) => e.lua('local r = coop.client.last_pair; return r and string.format("%d %s", r.outcome, tostring(r.share)) or "nil"');
const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]], ...PAIR?.strong }; // PLACE.pair.strong: a stronger pair's own
// the enemy party's levels (pret's 100-byte mon, level +84; a game's flat 76-byte one, level +60: lib/game.mjs MON)
const lvAt = (b, i) => b[i * MON.bytes + MON.level];
const levels = (b) => [0, 1, 2, 3, 4, 5].map((i) => lvAt(b, i)).join(' ');
// Game text (Gen 3 character set) to string: just enough to read names and phrases on screen
const GLINK_PLAYERS = sym('gLinkPlayers'); export const GDISPLAYED_STRING_BATTLE = sym('gDisplayedStringBattle'); const CALVIN_DEFEAT_TEXT = PAIR && pairText(CALVIN); // the pair's (lua/data/pairs.lua)
export function text(b) {
  let s = '';
  for (let i = 0; i < b.length; i++) {
    const c = b[i];
    if (c === 0xff) break;
    if (c === 0xfc || c === 0xfd) { i++; continue; }
    s += c === 0 || c >= 0xfa ? ' ' : c >= 0xbb && c <= 0xd4 ? String.fromCharCode(65 + c - 0xbb) : c >= 0xd5 && c <= 0xee ? String.fromCharCode(97 + c - 0xd5)
      : c >= 0xa1 && c <= 0xaa ? String(c - 0xa1) : ({ 0xab: '!', 0xac: '?', 0xad: '.', 0xae: '-', 0xb4: "'", 0xb8: ',' })[c] ?? '·';
  }
  return s.replace(/\s+/g, ' ').trim();
}
const linkName = async (e, i) => text(await e.rr(GLINK_PLAYERS + i * 0x1c + 8, 8));

// Presses A in both (only in whoever is not free in the world) until the battle and the scripts end; returns the presses
async function fight(d, { max = 900, watch } = {}) {
  let n = 0;
  for (; n < max; n++) {
    const free = async (e) => (await inOverworld(e)) && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
    const fa = await free(d.A), fb = await free(d.B);
    if (fa && fb && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') break;
    if (watch) await watch();
    if (!fa) await d.A.keys(KEY.A);
    if (!fb) await d.B.keys(KEY.A);
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  await d.step(60);
  return n;
}

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  // ---- (1) no room (A leaves it): the original battle
  let d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    await toSight(d);
    await giveOwn(d.A, strong);
    await d.A.lua('coop.leave()');
    await d.step(30);
    const from = d.A.logs.length;
    await walkIn(d);
    for (let i = 0; i < 60 && (await inOverworld(d.A)); i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    await d.step(200);
    const f = await d.A.r32(A.gBattleTypeFlags);
    t.check(`with no room, ${NAME_A} battles as in the original (no link or multi; the client does not even notice)`, !(await inOverworld(d.A)) && (f & (BT.LINK | BT.MULTI)) === 0 && (f & K.BT_TRAINER) === K.BT_TRAINER &&
      !d.A.hasLog(/trainer battle/, from), `flags ${hex(f)}; PB_ENABLED ${await d.A.lua('return coop.client.box:u8("PB_ENABLED")')}`);
  } finally { await d.close(); }

  // ---- (1b) with a partner but a trainer that is not in the table: the original battle, through the TRAINER_BATTLE command
  d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    await toSight(d);
    // a game that checks obedience for the player's own Pokémon too (PLACE.obeyLevel) gets a lead at that level
    await giveOwn(d.A, PLACE.obeyLevel ? { ...strong, level: PLACE.obeyLevel } : strong);
    await d.A.lua(`require("data.pairs")[${CALVIN}] = nil`);
    t.note(`invented setup: in the client of A, ${NAME_A} is removed from the pairings table (like a trainer that is not in it: rival, rematch)`);
    const from = d.A.logs.length;
    await walkIn(d);
    for (let i = 0; i < 60 && (await inOverworld(d.A)); i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    await d.step(200);
    const f = await d.A.r32(A.gBattleTypeFlags);
    t.check('with a partner, a trainer outside the table battles as in the original and B stays in the world', !(await inOverworld(d.A)) && (await inOverworld(d.B)) &&
      (f & (BT.LINK | BT.MULTI)) === 0 && d.A.hasLog(new RegExp(`trainer battle ${CALVIN}: the original \\(trainer not in the table\\)`), from),
      `flags ${hex(f)}; ${d.A.logs.slice(from).filter((l) => /trainer battle/.test(l)).join(' | ')}`);
    for (let i = 0; i < 400 && !(await inOverworld(d.A)); i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    await d.step(120);
    t.check(`the original battle is won and it returns to the world with ${NAME_A} defeated (in both, through the shared story)`, (await inOverworld(d.A)) &&
      (await d.A.r8(A.gBattleOutcome)) === 1 && (await flag(d.A, TFLAG + CALVIN)) === 1 && (await flagSet(d, d.B, TFLAG + CALVIN)) === 1 && (await flag(d.A, TFLAG + RICK)) === 0,
      `result ${await d.A.r8(A.gBattleOutcome)}, ${posStr(await pos(d.A))}`);
  } finally { await d.close(); }

  // ---- (2) route pair: Calvin sees A; B has the menu open and accepts when it closes
  d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    await toSight(d);
    await givePokemon(d.A, { ...strong, species: SPECIES.TREECKO });
    await givePokemon(d.B, { ...strong, species: SPECIES.MUDKIP });
    await d.step(30);
    // room under the money cap where the bench save sits near it (PLACE.moneyRoom: a game's holds 999900)
    if (PLACE.moneyRoom) for (const e of [d.A, d.B]) await e.lua(`coop.client.save:set_money(${PLACE.moneyRoom})`);
    await d.B.press(KEY.START, 4, 30); await d.step(30);  // B opens the start menu: busy
    const m0 = [await money(d.A), await money(d.B)];
    const fromA = d.A.logs.length, fromB = d.B.logs.length;
    await walkIn(d);                                       // in the route trainer's line of sight
    // Calvin's text goes by with A; while B has the menu open the battle waits
    for (let i = 0; i < 60 && !d.A.hasLog(/pair battle with/, fromA); i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    await d.step(200);
    const busy = (await d.B.r8(A.sLockFieldControls)) !== 0 && (await pairState(d.B)) === 'nil' && (await pairState(d.A)) === 'nil';
    t.check(`${NAME_A} sees A and the client turns it into a pair battle with ${NAME_B}, the route pair`, d.A.hasLog(new RegExp(`trainer battle ${CALVIN}: pair battle with ${RICK}`), fromA),
      d.A.logs.slice(fromA).filter((l) => /trainer battle/.test(l)).join(' | '));
    // PLACE.startMenuScreen: a game whose start menu is a screen of its own takes B out of the overworld while it is
    // open, so there "nobody enters" is B not in a battle
    const bWaits = PLACE.startMenuScreen ? (await cb2(d.B)) !== (A.BattleMainCB2 | 1) : await inOverworld(d.B);
    t.check('with B busy (menu open) the battle waits: nobody enters yet', busy && (await inOverworld(d.A)) && bWaits, `B locked ${await d.B.r8(A.sLockFieldControls)}; pair A ${await pairState(d.A)}, B ${await pairState(d.B)}; overworld A ${await inOverworld(d.A)}, B ${await inOverworld(d.B)}`);
    await d.B.press(KEY.B, 4, 30);                         // B closes the menu
    const went = await d.until(async () => (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', { max: 1200 });
    t.check('when B closes the menu, the next retry goes in: both battle', went >= 0, `A ${await pairState(d.A)}, B ${await pairState(d.B)}`);
    // the battle texts are watched from the start: FireRed's intro is gone from the buffer by the first turn selection
    const seen = { A: new Set(), B: new Set() };
    const watch = async () => { for (const k of ['A', 'B']) seen[k].add(text(await d[k].rr(GDISPLAYED_STRING_BATTLE, 0x12c))); };
    await d.until(async () => { await watch(); return ((await d.A.r32(sym('gBattleMainFunc'))) & ~1) === sym('HandleTurnActionSelectionState'); }, { max: 3600 });
    const e = await d.A.rr(A.gEnemyParty, 6 * MON.bytes);
    t.check(`opponents: ${NAME_A} in 0-2 and ${NAME_B} in 3-5 (link multi battle)`, lvAt(e, 0) === PAIR.levels[0] && lvAt(e, 3) === PAIR.levels[1] && ((await d.A.r32(A.gBattleTypeFlags)) & BT.MULTI) !== 0, `levels ${levels(e)}`);
    const names = async (x) => `${await linkName(x, 2)}/${await linkName(x, 3)}`;
    t.check(`on screen, the real opponents (not the Tower ones): ${PAIR.names} in both games`, (await names(d.A)) === TEXTS.calvinRick && (await names(d.B)) === TEXTS.calvinRick,
      `A ${await names(d.A)}, B ${await names(d.B)}`);
    await fight(d, { watch });
    const defeat = text(await d.A.rr(CALVIN_DEFEAT_TEXT, 120)).slice(0, 24);
    const said = (k, re) => [...seen[k]].find((l) => re.test(l));
    const intro = TEXTS.calvinRickIntro, lose = TEXTS.calvinRickLose ?? new RegExp(defeat.replace(/[.?!]/g, '.'));
    t.check(`the introduction and the defeat text are those of ${PAIR.names}, with their class, in both`, said('A', intro) && said('B', intro) && said('A', lose) && said('B', lose),
      `introduction A "${said('A', intro) ?? [...seen.A][0]}"; defeat (${TEXTS.calvinRickLose ?? defeat}) A ${said('A', lose) ?? false} B ${said('B', lose) ?? false}`);
    t.check('both win', (await last(d.A)).startsWith('1 ') && (await last(d.B)).startsWith('1 '), `A ${await last(d.A)}, B ${await last(d.B)}`);
    const fl = async (x) => `${await flagSet(d, x, TFLAG + CALVIN)}${await flagSet(d, x, TFLAG + RICK)}`;
    t.check(`${PAIR.names} end up defeated in both games`, (await fl(d.A)) === '11' && (await fl(d.B)) === '11', `A ${await fl(d.A)}, B ${await fl(d.B)}`);
    const m1 = [await money(d.A), await money(d.B)];
    t.check(`prize: ${PAIR.prize} for each`, m1[0] - m0[0] === PAIR.share && m1[1] - m0[1] === PAIR.share, `A ${m0[0]} -> ${m1[0]}, B ${m0[1]} -> ${m1[1]}`);
    t.check('the battle is not requested twice from the partner (B only saw one accepted request)', d.B.logs.slice(fromB).filter((l) => /pair battle finished/.test(l)).length === 1);
  } finally { await d.close(); }

  // ---- (3) loose one-Pokémon trainer: Josh (1 Geodude) with Tommy, who is far away
  if (!L) t.note(`(3) the loose one-Pokémon trainer: ${PLACE.looseWhy ? `not applicable: ${PLACE.looseWhy}` : 'not on this game\'s bench (no PLACE.loose)'}`);
  else {
  d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    const JOSH = L.id, TOMMY = L.partner;
    await d.connect();
    await givePokemon(d.A, { ...strong, species: SPECIES.TREECKO });
    await givePokemon(d.B, { ...strong, species: SPECIES.MUDKIP });
    await warpVia(d.B, L.group, L.map, L.b[0], L.b[1], { adv: (n) => d.step(n) });
    const fromA = d.A.logs.length;
    await warpVia(d.A, L.group, L.map, L.a[0], L.a[1], { adv: (n) => d.step(n) });
    const m0 = [await money(d.A), await money(d.B)];
    t.note('invented setup: test warning to the Rustboro City gym (A at (5,10), B at (4,10)); A walks towards Josh');
    for (let i = 0; i < 3 && !d.A.hasLog(/trainer battle/, fromA); i++) await d.walk(d.A, 'DOWN', 1);
    for (let i = 0; i < 60 && !d.A.hasLog(/trainer battle/, fromA); i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    t.check('Josh (1 Pokémon) battles as a pair together with Tommy, from his same gym', d.A.hasLog(/trainer battle 320: pair battle with 321/, fromA),
      `${posStr(await pos(d.A))} ${d.A.logs.slice(fromA).filter((l) => /trainer battle/.test(l)).join(' | ')}`);
    await d.until(async () => (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', { max: 1200 });
    await d.until(async () => ((await d.A.r32(sym('gBattleMainFunc'))) & ~1) === sym('HandleTurnActionSelectionState'), { max: 3600 });
    const e = await d.A.rr(A.gEnemyParty, 6 * MON.bytes), f = await d.A.r32(A.gBattleTypeFlags);
    t.check('Josh\'s Geodude in slot 0 and Tommy\'s from 3: 2 against 2', lvAt(e, 0) > 0 && lvAt(e, 3) > 0 && [1, 2].every((i) => lvAt(e, i) === 0) && (f & BT.MULTI) !== 0,
      `levels ${levels(e)}, flags ${hex(f)}`);
    await fight(d);
    t.check('both win; Josh and Tommy defeated in both', (await last(d.A)).startsWith('1 ') && (await last(d.B)).startsWith('1 ') &&
(await flag(d.A, TFLAG + JOSH)) === 1 && (await flagSet(d, d.B, TFLAG + JOSH)) === 1 &&
      (await flag(d.A, TFLAG + TOMMY)) === 1 && (await flagSet(d, d.B, TFLAG + TOMMY)) === 1, `A ${await last(d.A)}, B ${await last(d.B)}`);
    const m1 = [await money(d.A), await money(d.B)];
    t.check('prize: (160 from Josh + 128 from Tommy) / 2 = 144 for each', m1[0] - m0[0] === 144 && m1[1] - m0[1] === 144, `A ${m0[0]} -> ${m1[0]}, B ${m0[1]} -> ${m1[1]}`);
  } finally { await d.close(); }
  }

  // ---- (4) defeat: weak Pokémon against Calvin and Rick. On FireRed this is an open design question: FR's whiteout charge
  // (4 x top level x a badge multiplier, overworld.c DoWhiteOut) is undone and our rule from docs/settings.md applies
  d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    await toSight(d);
    const weak = { level: 5, exp: 135, hp: 1, stat: 1, moves: [[45, 40]] }; // Growl: does no damage
    await givePokemon(d.A, { ...weak, species: SPECIES.TREECKO });
    await givePokemon(d.B, { ...weak, species: SPECIES.MUDKIP });
    t.note('invented setup: a level 5 Pokémon with 1 HP and only Growl per player');
    const m0 = [await money(d.A), await money(d.B)];
    await walkIn(d);
    const n = await fight(d, { max: 1200 });
    const rA = await last(d.A), rB = await last(d.B);
    const logs = (e) => e.logs.filter((l) => !/__EVAL__/.test(l)).slice(-6).join(' / ');
    t.check('both lose (gBattleOutcome 2)', rA.startsWith('2 ') && rB.startsWith('2 '),
      `A ${rA}, B ${rB}${rA.startsWith('2 ') ? '' : `; ${n} presses; ${await d.diag()} | A: ${logs(d.A)} | B: ${logs(d.B)}`}`);
    const pa = await pos(d.A), pb = await pos(d.B);
    const away = (p) => p && (p.group !== T.group || p.map !== T.map);
    t.check('both go back to their last healing point (off the route)', away(pa) && away(pb), `A ${posStr(pa)}, B ${posStr(pb)}`);
    const m1 = [await money(d.A), await money(d.B)];
    t.check('each loses half of what the original would take: 3000 -> 2250 (the original leaves 1500)',
      m1[0] === m0[0] - Math.floor((m0[0] - Math.floor(m0[0] / 2)) / 2) && m1[1] === m0[1] - Math.floor((m0[1] - Math.floor(m0[1] / 2)) / 2), `A ${m0[0]} -> ${m1[0]}, B ${m0[1]} -> ${m1[1]}`);
    const hp = async (e) => { const b = await e.rr(PLAYER_PARTY, MON.bytes); return `${b.readUInt16LE(MON.hp)}/${b.readUInt16LE(MON.hp + 2)}`; };
    const hA = await hp(d.A), hB = await hp(d.B);
    t.check('both have their Pokémon healed and in place', hA.split('/')[0] === hA.split('/')[1] && Number(hA.split('/')[0]) > 0 && hB.split('/')[0] === hB.split('/')[1] &&
      (await d.A.r8(PLAYER_PARTY_COUNT)) === 1 && (await d.B.r8(PLAYER_PARTY_COUNT)) === 1, `A ${hA}, B ${hB}`);
    t.check(`${PAIR.names} are still undefeated`, (await flag(d.A, TFLAG + CALVIN)) === 0 && (await flag(d.A, TFLAG + RICK)) === 0 && (await flag(d.B, TFLAG + CALVIN)) === 0);
  } finally { await d.close(); }
}
