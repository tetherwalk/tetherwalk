// SPDX-License-Identifier: GPL-3.0-or-later

// first-gym-pair: A and B win the first gym together (PLACE.gym: Rustboro City's Roxanne + Marc on Emerald,
// Pewter City's Brock + Liam on FireRed; the text below names Emerald's). A talks to Roxanne; since there is a
// partner in the room, the battle does not start: both choose 3 of their 4 Pokémon on the native screen, see each other's
// choice and battle Roxanne + Marc against both. At the end: badge in
// both, Roxanne defeated and Marc not, half the prize for each, experience in its player's game and each team in
// its place.
// Invented memory setup (it does not exist in the game): both appear inside the gym (test warp from
// Littleroot Town) with 4 level 50 Pokémon (stats 300, only Surf) each, with trainer id 0 (foreign: with 0 badges
// the original game would let them disobey).
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { KEY, LOCAL } from '../lib/emu.mjs';
import { A, pos, posStr, inOverworld, givePokemon, warpVia, flag, flagSet, bagCount, PLAYER_PARTY, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { sym, K, PLACE, FAMILY, flagId } from '../lib/addr.mjs';
import { msgAny } from '../lib/msg.mjs';

// a game whose gym pair is not there yet has no PLACE.gym
const G = PLACE.gym ?? { names: 'the first gym leader + a gym trainer' };
export const title = `pair gym: ${G.names} against A and B, 3 + 3, prize, experience and badge`;
// runs on a record that is not playable yet too, under the bench-only unlock (harness/run.mjs)
export const unlocked = true;

const ROXANNE = G.leader, MARC = G.partner, TFLAG = K.TRAINER_FLAGS_START, BADGE1 = flagId('FLAG_BADGE01_GET');
const GYM = [G.group, G.map];
const [LEADER, GYM_TRAINER] = G.names.split(' + ');
const MULTI_PARTNER = A.gMultiPartnerParty;
// struct MultiPartnerMenuPokemon: 0x20 bytes in pret, 0x24 where the nickname is 12 characters (1.9.2, K.MULTI_PARTNER_SIZE)
const MP_SIZE = K.MULTI_PARTNER_SIZE ?? 0x20;
const SB2_TID = 0x0A;
const hex = (n) => `0x${(n >>> 0).toString(16)}`;
const shot = (e, n) => e.shot(join(LOCAL, 'shots', `first-gym-pair-${n}.png`));

const lua = (e, code) => e.lua(code);
const pairState = (e) => lua(e, 'return tostring(coop.client.pair.state)');
const money = (e) => lua(e, 'return tostring(coop.client.save:money())').then(Number);
// species and experience of the 6 slots (personality and id 0: not encrypted, Growth first)
const party = async (e) => {
  const b = await e.rr(PLAYER_PARTY, 600);
  return [0, 1, 2, 3, 4, 5].map((i) => ({ sp: b.readUInt16LE(i * 100 + 32), exp: b.readUInt32LE(i * 100 + 36), lvl: b[i * 100 + 84], hp: b.readUInt16LE(i * 100 + 86) }));
};
const pstr = (p) => p.map((m) => (m.sp ? `${m.sp}/${m.exp}` : '-')).join(' ');

// Presses a key in one emulator while both advance
async function tap(d, e, key, wait = 16) {
  await e.keys(key); await d.step(4); await e.keys(0); await d.step(wait);
}

// Picks slots `slots` (1-6, in order) on the native screen: cursor to the slot, A (menu), A (ENTER). After the last one the
// cursor jumps to CONFIRM: A. First waits for the screen to accept keys, as Task_HandleChooseMonInput checks:
// setup finished (gMain.callback2 = CB2_UpdatePartyMenu) and no fade (gPaletteFade.active, bit 7 of byte 7). With 40
// fixed frames, in one full run A's first "down" fell earlier and chose 3,1,2 instead of 4,2,3.
const PARTY_RUN = sym('CB2_UpdatePartyMenu'), FADE_ACTIVE = sym('gPaletteFade+0x7');
const partyReady = async (e) => ((await e.r32(A.gMain + 4)) & ~1) === PARTY_RUN && !((await e.r8(FADE_ACTIVE)) & 0x80);
async function choose(d, e, slots) {
  const waited = await d.until(() => partyReady(e), { max: 600 });
  await d.step(60); // the screen takes keys a little after it runs (seen at 80 ms of network delay: the first presses were lost)
  let at = 1;
  for (const s of slots) {
    if (G.partyGrid) {
      // two columns: slots 1,3,5 on the left, 2,4,6 on the right; the cursor keeps its column on UP/DOWN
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
  return waited;
}

export default async function (t, states) {
  if (PLACE.gymWhy) { t.note(`not on this game yet: ${PLACE.gymWhy}`); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]] }; // Surf; 117360 = level 50 (medium-slow)
    const [TRE, TOR, MUD] = G.species ?? [277, 280, 283]; // Treecko, Torchic, Mudkip
    const SPA = [TRE, TOR, MUD, TRE], SPB = [MUD, TOR, TRE, TOR];
    for (let i = 0; i < 4; i++) {
      await givePokemon(d.A, { ...strong, species: SPA[i], slot: i, count: 4 });
      await givePokemon(d.B, { ...strong, species: SPB[i], slot: i, count: 4 });
    }
    t.note(`invented memory setup: 4 level 50 Pokémon per player (species ${SPA} for A, ${SPB} for B), HP 200, stats 300, only Surf, trainer id 0`);
    await warpVia(d.A, GYM[0], GYM[1], G.a[0], G.a[1], { adv: (n) => d.step(n) });
    await warpVia(d.B, GYM[0], GYM[1], G.b[0], G.b[1], { adv: (n) => d.step(n) });
    await d.step(60);
    t.note(`invented setup: test warp to the gym (A at ${posStr(await pos(d.A))} in front of ${LEADER}, B at ${posStr(await pos(d.B))} behind)`);
    const money0 = [await money(d.A), await money(d.B)];
    const party0 = [await party(d.A), await party(d.B)];
    const tidA = await d.A.lua('return tostring(require("lib.pair").trainer_id(coop.client.env.mem))');
    t.check(`setup: both in the gym, 4 Pokémon each, ${LEADER} undefeated and no badge`,
      (await pos(d.A))?.map === GYM[1] && (await pos(d.B))?.map === GYM[1] && (await d.A.r8(PLAYER_PARTY_COUNT)) === 4 &&
      (await flag(d.A, TFLAG + ROXANNE)) === 0 && (await flag(d.A, BADGE1)) === 0 && (await flag(d.B, BADGE1)) === 0,
      `A ${posStr(await pos(d.A))} ${pstr(party0[0])}, B ${posStr(await pos(d.B))} ${pstr(party0[1])}; money ${money0}; tid A ${tidA}`);

    // A talks to Roxanne: the introduction text goes by with A and the battle does not start until both choose (FireRed's Brock
    // talks longer: about 44 presses)
    const fromA = d.A.logs.length;
    await tap(d, d.A, KEY[G.face ?? 'UP'], 10); // G.face: the side A talks from (a game's Leader M: a plant stands below him)
    // G.saveFirst: the leader asks to save before the battle; A's yes is a joint save, which ends in B's game on
    // its "saved" message: B closes it as its player would (the pair battle request is refused while B's save is open)
    const busyB = async () => G.saveFirst && (await d.B.lua('return tostring(coop.client.trade:busy())')) === 'true';
    for (let i = 0; i < 80 && (await pairState(d.A)) === 'nil'; i++) {
      await tap(d, d.A, KEY.A, 20);
      if (await busyB()) await tap(d, d.B, KEY.A, 20);
    }
    t.check(`with a partner in the room ${LEADER}'s battle does not start: the client turns it into a pair battle with ${GYM_TRAINER}`,
      d.A.hasLog(new RegExp(`trainer battle ${ROXANNE}: pair battle with ${MARC}`), fromA), d.A.logs.slice(fromA).filter((l) => /trainer battle/.test(l)).join(' | ') || 'no log');

    // Both see the choose-3 screen (outside the world)
    const menu = await d.until(async () => (await pairState(d.A)) === 'menu_in' && (await pairState(d.B)) === 'menu_in', { max: 300 });
    await d.step(40);
    await shot(d.A, 'choose-A'); await shot(d.B, 'choose-B');
    t.check('both open the native choose screen (4 Pokémon > 3)', menu >= 0, `A ${await pairState(d.A)}, B ${await pairState(d.B)}`);
    const waitA = await choose(d, d.A, [4, 2, 3]);
    const waitB = await choose(d, d.B, [1, 3, 4]);
    const ready = await d.until(async () => !['menu_in', 'menu_out', 'select'].includes(await pairState(d.A)) &&
      !['menu_in', 'menu_out', 'select'].includes(await pairState(d.B)), { max: 600 });
    const selA = await lua(d.A, 'return table.concat(coop.client.pair.sel or {}, ",")');
    const selB = await lua(d.B, 'return table.concat(coop.client.pair.sel or {}, ",")');
    t.check('each one chooses 3 on the native screen (A 4,2,3; B 1,3,4)', ready >= 0 && selA === '4,2,3' && selB === '1,3,4', `A ${selA}, B ${selB}; screen ready after ${waitA} and ${waitB} frames`);

    const inBattle = await d.until(async () => !(await inOverworld(d.A)) && !(await inOverworld(d.B)) &&
      (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', { max: 900 });
    t.check('both enter the battle', inBattle >= 0, `A ${await pairState(d.A)}, B ${await pairState(d.B)}`);
    // the notice names the species from the game's own table; the ids are debug detail in the log
    const names = async (e, ids) => (await e.lua(`local g = require("lib.guide"); local o = {}; for _, id in ipairs({${ids}}) do o[#o + 1] = tostring(g.species_name(coop.client.env.mem, id)) end; return table.concat(o, ", ")`));
    const picks = msgAny(['note.partner_picks', 'note.partner_picked']);
    const seenA = d.A.logs.find((l) => picks.test(l)), seenB = d.B.logs.find((l) => picks.test(l));
    const idsA = d.A.logs.find((l) => /partner picks \(species ids\): /.test(l)), idsB = d.B.logs.find((l) => /partner picks \(species ids\): /.test(l));
    t.check('each one sees what the other chose (notice with the species names, the ids in the log)',
      seenA?.includes(await names(d.A, `${MUD}, ${TRE}, ${TOR}`)) && seenB?.includes(await names(d.B, `${TRE}, ${TOR}, ${MUD}`)) && idsA?.includes(`${MUD}, ${TRE}, ${TOR}`) && idsB?.includes(`${TRE}, ${TOR}, ${MUD}`),
      `A: ${seenA} (${idsA}) | B: ${seenB} (${idsB})`);
    // until the first turn selection
    // both games at the first turn's selection (the slave runs a few frames behind the master): the parties are compared once
    // both are there, not when A alone is; a difference names its bytes (mon+offset)
    const atTurn = async (e) => ((await e.r32(sym('gBattleMainFunc'))) & ~1) === sym('HandleTurnActionSelectionState');
    await d.until(async () => (await atTurn(d.A)) && (await atTurn(d.B)), { max: 3600 });
    await shot(d.A, 'battle-A');
    const flagsA = await d.A.r32(A.gBattleTypeFlags);
    const want = K.BT_DOUBLE | K.BT_LINK | K.BT_TRAINER | K.BT_MULTI | (K.BT_TOWER_LINK_MULTI ?? 0);
    t.check('link multi battle with two opposing trainers', (flagsA & want) === want, hex(flagsA));
    const enemy = await d.A.rr(A.gEnemyParty, 600), enemyB = await d.B.rr(A.gEnemyParty, 600);
    const lv = (b) => [0, 1, 2, 3, 4, 5].map((i) => `${b[i * 100 + 84]}`).join(' ');
    const [na, nb] = G.mons, used = (i) => (i < 3 ? i < na : i - 3 < nb);
    t.check(`opponents: ${LEADER} in 0-2 (${na} Pokémon) and ${GYM_TRAINER} in 3-5 (${nb}), equal in both games`,
      enemy.equals(enemyB) && [0, 1, 2, 3, 4, 5].every((i) => (enemy[i * 100 + 84] > 0) === used(i)), `levels ${lv(enemy)}`
      + (enemy.equals(enemyB) ? '' : `; B differs at ${[...enemy.keys()].filter((i) => enemy[i] !== enemyB[i]).slice(0, 12).map((i) => `${Math.floor(i / 100)}+${i % 100}`).join(' ')} (B levels ${lv(enemyB)})`));
    const mp = async (e) => { const b = await e.rr(MULTI_PARTNER, 3 * MP_SIZE); return [0, 1, 2].map((i) => b.readUInt16LE(i * MP_SIZE)).join(','); };
    const spSel = (p, sel) => sel.split(',').map((s) => p[Number(s) - 1].sp).join(',');
    // Emerald parades both parties only with a partner of an earlier build (pair-battle-entry); FireRed never does
    if (!((process.env.COOP_LUA_A || process.env.COOP_LUA_B) && FAMILY !== 'frlg')) t.note('no parade of both parties (gMultiPartnerParty): the battle party below shows the partner\'s 3');
    else t.check('the game shows each one the partner\'s 3 (gMultiPartnerParty = the other\'s choice)',
      (await mp(d.A)) === spSel(party0[1], selB) && (await mp(d.B)) === spSel(party0[0], selA), `A sees ${await mp(d.A)}, B sees ${await mp(d.B)}`);
    const bp = await party(d.A);
    t.check('in the battle A\'s 3 chosen go in 0-2 and B\'s in 3-5, in their order',
      bp.slice(0, 3).map((m) => m.sp).join(',') === spSel(party0[0], selA) && bp.slice(3).map((m) => m.sp).join(',') === spSel(party0[1], selB), pstr(bp));

    // Both press A until back in the world; A keeps pressing until Roxanne's script (badge, TM) ends
    let turns = 0;
    for (let i = 0; i < 900; i++) {
      const owA = await inOverworld(d.A), owB = await inOverworld(d.B);
      const doneA = owA && (await d.A.r8(A.sGlobalScriptContextStatus)) === 2 && (await d.A.r8(A.sLockFieldControls)) === 0;
      if (doneA && owB && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') break;
      if (!doneA) await d.A.keys(KEY.A);
      if (!owB) await d.B.keys(KEY.A);
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
      turns++;
    }
    await d.step(60);
    await shot(d.A, 'end-A');
    const rA = await lua(d.A, 'local r = coop.client.last_pair; return r and string.format("%d %s %s %s %s", r.outcome, tostring(r.share), tostring(r.taken), tostring(r.pm), table.concat(r.exp, ",")) or "nil"');
    const rB = await lua(d.B, 'local r = coop.client.last_pair; return r and string.format("%d %s %s %s %s", r.outcome, tostring(r.share), tostring(r.taken), tostring(r.pm), table.concat(r.exp, ",")) or "nil"');
    t.check('both win (gBattleOutcome 1) and return to the world', rA.startsWith('1 ') && rB.startsWith('1 ') && (await inOverworld(d.A)) && (await inOverworld(d.B)),
      `A: ${rA} | B: ${rB} | ${posStr(await pos(d.A))} / ${posStr(await pos(d.B))}`);
    t.check(`first badge (FLAG_BADGE01_GET) in both: A through ${LEADER}'s script, B through the shared story`,
      (await flag(d.A, BADGE1)) === 1 && (await d.until(async () => (await flag(d.B, BADGE1)) === 1, { max: 120 })) >= 0);
    // FireRed: the slave ends as a wild battle and sets no trainer flag; the shared story copies the master's
    t.check(`${LEADER} ends up defeated in both (and ${GYM_TRAINER} too: the gym script marks all the gym's trainers, as in the original)`,
      (await flag(d.A, TFLAG + ROXANNE)) === 1 && (await flagSet(d, d.B, TFLAG + ROXANNE)) === 1 && (await flag(d.A, TFLAG + MARC)) === 1 && (await flagSet(d, d.B, TFLAG + MARC)) === 1,
      `${LEADER} A ${await flag(d.A, TFLAG + ROXANNE)} B ${await flag(d.B, TFLAG + ROXANNE)}; ${GYM_TRAINER} A ${await flag(d.A, TFLAG + MARC)} B ${await flag(d.B, TFLAG + MARC)}`);
    // Roxanne's and Brock's TM is the same item (TM39): A's script gives it, B gets the delivery
    await d.until(async () => (await bagCount(d.B, 327)) === 1, { max: 600 });
    t.check(`${LEADER}'s TM is in both bags, once`, (await bagCount(d.A, 327)) === 1 && (await bagCount(d.B, 327)) === 1,
      `A ${await bagCount(d.A, 327)} B ${await bagCount(d.B, 327)}; ${[...d.A.logs, ...d.B.logs].filter((l) => /delivery|shared scene/.test(l)).slice(-6).join(' / ')}`);
    // the run record of each save marks the leader as beaten together (lib/runrec.lua: the achievement of the eight leaders counts them)
    const marks = [];
    for (const e of [d.A, d.B]) marks.push(await lua(e, 'local L = require("lib.achieve").ledger(coop.client.env.mem); return L and tostring(L.leaders)'));
    t.check(`${LEADER} is marked as beaten together in both run records`, marks[0] === '1' && marks[1] === '1', `A ${marks[0]} B ${marks[1]}`);
    const m1 = [await money(d.A), await money(d.B)];
    t.check(`prize: ${G.prize} for each`, m1[0] - money0[0] === G.share && m1[1] - money0[1] === G.share, `A ${money0[0]} -> ${m1[0]}, B ${money0[1]} -> ${m1[1]}`);
    const p1 = [await party(d.A), await party(d.B)];
    // those who battled gain experience: the first one chosen by each goes out to the field; the other two never get to go out
    const own = (p0, p, sel) => {
      const s = sel.split(',').map(Number);
      return [0, 1, 2, 3].every((i) => p[i].sp === p0[i].sp) && p[s[0] - 1].exp > p0[s[0] - 1].exp &&
        [0, 1, 2, 3].every((i) => (s.includes(i + 1) ? p[i].exp >= p0[i].exp : p[i].exp === p0[i].exp));
    };
    t.check('experience in its player\'s game: the one who battled in each team goes up (their first choice), never one not chosen; each team returns to its order (4)',
      own(party0[0], p1[0], selA) && own(party0[1], p1[1], selB) && (await d.A.r8(PLAYER_PARTY_COUNT)) === 4 && (await d.B.r8(PLAYER_PARTY_COUNT)) === 4,
      `A ${pstr(party0[0])} -> ${pstr(p1[0])} | B ${pstr(party0[1])} -> ${pstr(p1[1])}`);
    t.note(`obedience: the 8 Pokémon are level 50, trainer id 0 (foreign to each player's) and none has badges: in a normal battle they could disobey; in the link battle IsMonDisobedient returns FALSE (pret battle_util.c) and the battle is won in ${turns} presses`);
  } finally { await d.close(); }
}
