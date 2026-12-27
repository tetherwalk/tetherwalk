// SPDX-License-Identifier: GPL-3.0-or-later

// final-duel-link-battle: the Final Duel. The game's own 2-player link battle (the Cable Club one) between the two games over
// the virtual cable, player against partner, each with their own party. First a double (A wins), then a single (B wins): both reach
// the first turn, the battle runs to the end, both games agree on the winner and nothing changes: party (HP and PP included), count,
// money and bag as before, nobody blacks out and both stay in Littleroot Town.
// Invented memory setup (it does not exist in the game): both saves get FLAG_SYS_GAME_CLEAR and a party through memory.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, MON, pos, posStr, inOverworld, givePokemon, setFlag, PLAYER_PARTY, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { sym, flagId, PLACE } from '../lib/addr.mjs';

export const title = 'the Final Duel: a native 2-player link battle, double then single, same winner, nothing kept';
export const unlocked = true;

export const FLAG_SYS_GAME_CLEAR = flagId('FLAG_SYS_GAME_CLEAR'); // the game's own flag, set by the Hall of Fame
export const BT = { DOUBLE: 1, LINK: 2, TRAINER: 8, MULTI: 64 };
// pret (bench only): controller functions, gBattlerControllerFuncs, gBattleMainFunc and the turn selection
const MENU = sym('HandleInputChooseAction#1'); // HandleInputChooseAction of the player controller
const CTRL = { [sym('PlayerBufferRunCommand')]: 'player', [MENU]: 'player', [sym('OpponentBufferRunCommand')]: 'AI', [sym('LinkOpponentBufferRunCommand')]: 'link opponent', [sym('LinkPartnerBufferRunCommand')]: 'link partner' };
const CTRL_FUNCS = sym('gBattlerControllerFuncs'), MAIN_FUNC = sym('gBattleMainFunc'), TURN_SELECT = sym('HandleTurnActionSelectionState');
const hex = (n) => `0x${(n >>> 0).toString(16)}`;
export const STRONG = { level: 50, exp: 125000, hp: 200, stat: 300, moves: [[1, 35]] }; // Pound
export const WEAK = { level: 5, exp: 135, hp: 20, stat: 5, moves: [[45, 40]] };      // Growl

const party = async (e) => (await e.rr(PLAYER_PARTY, MON.bytes * 6)).toString('hex');
// The bag in hex is 4080 characters on a CFRU hack and the host cuts a script log line at 4096 characters (`__EVAL__ <id> ok ` included, so
// whether the cut bites depends on the eval id's digits): the bag comes in pieces of 1024 characters, each reply far under the limit.
const bagHex = async (e) => {
  const len = Number(await e.lua('local b = coop.client.save:bag_raw(); return b and #b * 2 or -1'));
  if (len < 0) return 'nil';
  let out = '';
  for (let at = 1; at <= len; at += 1024) out += await e.lua(`return require("lib.pair").hex(coop.client.save:bag_raw()):sub(${at}, ${at + 1023})`);
  return out;
};
export const snap = async (e) => ({ party: await party(e), n: await e.r8(PLAYER_PARTY_COUNT),
  money: await e.lua('return tostring(coop.client.save:money())'), bag: await bagHex(e) });
const ctrls = async (e) => (await Promise.all([0, 1, 2, 3].map(async (i) => CTRL[(await e.r32(CTRL_FUNCS + 4 * i)) & ~1] ?? '?'))).join(', ');

// Only slot 0 left: the other slots emptied too (a stale Pokémon in slot 1 would join the battle, the game counts the party)
export async function onlyFirst(e) {
  for (let i = MON.bytes; i < MON.bytes * 6; i += 4) await e.w32(PLAYER_PARTY + i, 0);
  await e.w8(PLAYER_PARTY_COUNT, 1);
}

// The hint after the League opens a box in these setups: marked as already said, so the scenario is about the duel.
export const noHint = (e) => e.lua('require("lib.duel").set_hinted(coop.client.save); return "ok"');

export async function champions(d) {
  for (const e of [d.A, d.B]) await noHint(e);
  for (const e of [d.A, d.B]) await setFlag(e, FLAG_SYS_GAME_CLEAR);
}

// Runs one duel that something already started (the API or the invitation): first turn, the end, the result and the restore.
// want = { format: 1|2, a: outcome in A, b: outcome in B, label }; before = { A: snap, B: snap }
export async function duelRuns(t, d, want, before) {
  const stood = await Promise.all([pos(d.A), pos(d.B)]); // read before the transition starts
  const left = await d.until(async () => !(await inOverworld(d.A)) && !(await inOverworld(d.B)), { max: 600 });
  t.check(`${want.label}: both games enter the battle`, left >= 0, `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
  const atSelect = async () => ((await d.A.r32(MAIN_FUNC)) & ~1) === TURN_SELECT;
  const f0 = d.A.frame;
  let sel = await d.until(atSelect, { max: 3600 });
  if (sel < 0) sel = await d.until(atSelect, { max: 6000 }); // a very slow network: keep waiting only to measure it
  const intro = ((d.A.frame - f0) / 60).toFixed(1);
  const flagsA = await d.A.r32(A.gBattleTypeFlags), flagsB = await d.B.r32(A.gBattleTypeFlags);
  const kind = BT.LINK | BT.TRAINER | (want.format === 2 ? BT.DOUBLE : 0);
  const ok = (f) => (f & (BT.LINK | BT.TRAINER | BT.DOUBLE | BT.MULTI)) === kind;
  t.check(`${want.label}: both run the 2-player link battle (${want.format === 2 ? 'LINK|TRAINER|DOUBLE' : 'LINK|TRAINER'}, not MULTI)`,
    sel >= 0 && ok(flagsA) && ok(flagsB), `A ${hex(flagsA)}, B ${hex(flagsB)}`);
  const n = (s) => s.n * MON.bytes * 2;
  // PLACE.duel.volatile: byte offsets in a Pokemon that the game itself rewrites when a battle starts; they are left out of the comparison
  const same = (x, y) => { const cut = (h) => { const b = Buffer.from(h, 'hex'); for (let m = 0; m < b.length; m += MON.bytes) for (const o of PLACE.duel.volatile ?? []) if (m + o < b.length) b[m + o] = 0; return b.toString('hex'); }; return cut(x) === cut(y); };
  const enemyA = (await d.A.rr(A.gEnemyParty, MON.bytes * 6)).toString('hex'), enemyB = (await d.B.rr(A.gEnemyParty, MON.bytes * 6)).toString('hex');
  t.check(`${want.label}: each one faces the other's real party (A's gEnemyParty is B's party and the other way round)`,
    same(enemyA.slice(0, n(before.B)), before.B.party.slice(0, n(before.B))) && same(enemyB.slice(0, n(before.A)), before.A.party.slice(0, n(before.A))));
  await d.until(async () => ((await d.B.r32(CTRL_FUNCS + 4)) & ~1) === MENU, { max: 1200 });
  const cA = await ctrls(d.A), cB = await ctrls(d.B);
  const wantA = want.format === 2 ? 'player, link opponent, player, link opponent' : 'player, link opponent';
  t.check(`${want.label}: first turn on both screens (A's own battlers are "player", B commands its own: battler 1 at its menu)`,
    cA.startsWith(wantA) && cB.split(', ')[1] === 'player', `A: ${cA} | B: ${cB} | ${intro} s to the first turn`);

  const back = { A: false, B: false };
  for (let i = 0; i < 900 && !(back.A && back.B); i++) {
    for (const [k, e] of [['A', d.A], ['B', d.B]]) {
      back[k] = await inOverworld(e);
      await e.keys(back[k] ? 0 : KEY.A);
    }
    await d.step(4);
    await d.A.keys(0); await d.B.keys(0);
    await d.step(14);
  }
  t.check(`${want.label}: the battle ends and both return to the world`, back.A && back.B, `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
  await d.until(async () => (await d.A.lua('return tostring(coop.client.pair:busy())')) === 'false' &&
    (await d.B.lua('return tostring(coop.client.pair:busy())')) === 'false', { max: 300 });
  const res = async (e) => e.lua('local r = coop.client.last_pair; return r and string.format("%s %d", tostring(r.duel), r.outcome) or "nil"');
  const rA = await res(d.A), rB = await res(d.B);
  t.check(`${want.label}: the same winner in both games (A ${want.a === 1 ? 'won' : 'lost'}, B ${want.b === 1 ? 'won' : 'lost'})`,
    rA === `${want.format} ${want.a}` && rB === `${want.format} ${want.b}`, `A ${rA}, B ${rB} (duel format, outcome)`);
  const after = { A: await snap(d.A), B: await snap(d.B) };
  for (const k of ['A', 'B']) {
    const s0 = before[k], s1 = after[k];
    t.check(`${want.label}: nothing changes in ${k} (party byte for byte with HP and PP, count, money, bag)`,
      s1.party === s0.party && s1.n === s0.n && s1.money === s0.money && s1.bag === s0.bag,
      `count ${s0.n}->${s1.n}, money ${s0.money}->${s1.money}, party ${s1.party === s0.party ? 'same' : 'differs'}, bag ${s1.bag === s0.bag ? 'same' : 'differs'}`);
  }
  const pa = await pos(d.A), pb = await pos(d.B);
  t.check(`${want.label}: each one is back on its own tile (townspeople walking during the transition do not move a player)`,
    [pa, pb].every((q, i) => q?.x === stood[i].x && q?.y === stood[i].y), `before ${stood.map(posStr).join(', ')}; after ${posStr(pa)}, ${posStr(pb)}`);
  t.check(`${want.label}: nobody blacks out (both still in their home town, the world running)`,
    pa?.group === PLACE.home.group && pa?.map === PLACE.home.map && pb?.group === PLACE.home.group && pb?.map === PLACE.home.map, `A ${posStr(pa)}, B ${posStr(pb)}`);
  const vl = async (e) => e.lua('local b = coop.client.box; return string.format("%d %d %d %d %d", b:u8("VL_ACTIVE"), b:u8("PB_DUEL"), b:u32("VL_SENT"), b:u32("VL_RECV"), b:u8("VL_OVERFLOW"))');
  const vA = (await vl(d.A)).split(' ').map(Number), vB = (await vl(d.B)).split(' ').map(Number);
  t.check(`${want.label}: the cable shuts down and the duel flag is cleared; no command lost`,
    vA[0] === 0 && vB[0] === 0 && vA[1] === 0 && vB[1] === 0 && vA[2] === vB[3] && vB[2] === vA[3] && vA[4] === 0 && vB[4] === 0,
    `A active/duel/sent/received/overflows ${vA.join(' ')}, B ${vB.join(' ')}`);
  return { intro };
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const installed = (e) => e.lua('return tostring(require("lib.loader").installed(coop.client.env))');
    await d.until(async () => (await installed(d.A)) === 'true' && (await installed(d.B)) === 'true', { max: 300 });
    await champions(d);
    // ---- the double: A two strong ones, B two weak ones
    await givePokemon(d.A, { ...STRONG, species: PLACE.duel.strongA[0], slot: 0 });
    await givePokemon(d.A, { ...STRONG, species: PLACE.duel.strongA[1], slot: 1 });
    await givePokemon(d.B, { ...WEAK, species: PLACE.duel.weakB[0], slot: 0 });
    await givePokemon(d.B, { ...WEAK, species: PLACE.duel.weakB[1], slot: 1 });
    t.note('memory setup (invented): both champions; A Treecko and Grovyle level 50 (stats 300, Pound), B Mudkip and Wurmple level 5 (stats 5, Growl)');
    let before = { A: await snap(d.A), B: await snap(d.B) };
    await d.B.lua('coop.client:duel_allow(2)'); // the bench skips the invitation (final-duel-invitation): B lets this duel in
    const r = await d.A.lua('return tostring(coop.duel(2))');
    t.check('A asks for the duel, double', r === 'true', r);
    const dbl = await duelRuns(t, d, { format: 2, a: 1, b: 2, label: 'double' }, before);

    // ---- the single, one each, the other way round: B wins
    await givePokemon(d.A, { ...WEAK, species: PLACE.duel.weakA, slot: 0 });
    await givePokemon(d.B, { ...STRONG, species: PLACE.duel.strongB, slot: 0 });
    await onlyFirst(d.A); await onlyFirst(d.B);
    await d.step(60);
    before = { A: await snap(d.A), B: await snap(d.B) };
    await d.A.lua('coop.client:duel_allow(1)');
    const r2 = await d.B.lua('return tostring(coop.duel(1))');
    t.check('B asks for the duel, single', r2 === 'true', r2);
    const sgl = await duelRuns(t, d, { format: 1, a: 2, b: 1, label: 'single' }, before);
    t.note(`game time to the first turn: double ${dbl.intro} s, single ${sgl.intro} s`);
  } finally { await d.close(); }
}
