// SPDX-License-Identifier: GPL-3.0-or-later

// first-rival-battle: the first rival battle, on Route 103. The rival has one Pokémon, so they battle alone against the two
// (a pair battle, PB_LONE 1), with the Pokémon of the rival's third starter; both games end with the rival defeated and
// each player gets half of the prize (300 / 2).
// Invented memory setup (it does not exist in the game): one level 50 Pokémon per player, the starters already settled
// (VAR_STARTER_MON 2 and the settled flag: the rival keeps Treecko, trainer MAY_ROUTE_103_MUDKIP), the rival shown on
// Route 103 and the test warp next to her (A below her, B beside A).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, MON, pos, posStr, inOverworld, givePokemon, warpVia, flag, flagSet, setFlag, setVar } from '../lib/game.mjs';
import { K, PLACE, REC, sym } from '../lib/addr.mjs';
import { sendOuts, namesTwo } from '../lib/sendout.mjs';
import { clearFlag, FLAG, VAR, TREECKO, TORCHIC, MUDKIP } from './starters-in-parallel.mjs';

export const unlocked = true;
export const title = 'the first rival battle (Route 103, one Pokémon): the rival alone against the two';

const MAY_103 = 529, TFLAG = 0x500, PRIZE = 300, HIDE_RIVAL_103 = 0x2D3;
// the rival's party here (PLACE.rival103): Emerald's one Treecko and prize 300 by default
const R = { split: false, prize: PRIZE, ...PLACE.rival103 };
export const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
export const money = (e) => e.lua('return tostring(coop.client.save:money())').then(Number);
export const last = (e) => e.lua('local r = coop.client.last_pair; return r and string.format("%d %s", r.outcome, tostring(r.share)) or "nil"');
//
export const levels = (b) => [0, 1, 2, 3, 4, 5].map((i) => b[i * MON.bytes + MON.level]);
// species of slot i of a party read from memory (Growth substructure, decrypted; pret, reference only; K.MON_SPECIES_MASK: lua/lib/mon.lua)
const ORDER = ['GAEM', 'GAME', 'GEAM', 'GEMA', 'GMAE', 'GMEA', 'AGEM', 'AGME', 'AEGM', 'AEMG', 'AMGE', 'AMEG',
  'EGAM', 'EGMA', 'EAGM', 'EAMG', 'EMGA', 'EMAG', 'MGAE', 'MGEA', 'MAGE', 'MAEG', 'MEGA', 'MEAG'];
export function monSpecies(b, i) {
  if (MON.flat) return b.readUInt16LE(i * MON.bytes + MON.species);
  const pid = b.readUInt32LE(i * 100), ot = b.readUInt32LE(i * 100 + 4);
  return ((b.readUInt32LE(i * 100 + 32 + ORDER[pid % 24].indexOf('G') * 12) ^ pid ^ ot) & (K.MON_SPECIES_MASK ?? 0xffff)) >>> 0;
}
const free = async (x) => (await inOverworld(x)) && (await x.r8(A.sGlobalScriptContextStatus)) === 2 && (await x.r8(A.sLockFieldControls)) === 0;

// Both players with a strong Pokémon and the starters settled (the rival keeps Treecko)
export async function rivalDuo(states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  await d.connect();
  const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[33, 35]] };
  await givePokemon(d.A, { ...strong, species: TORCHIC });
  await givePokemon(d.B, { ...strong, species: MUDKIP });
  for (const e of [d.A, d.B]) { await setVar(e, VAR.STARTER, 2); await setFlag(e, FLAG.SETTLED); }
  return d;
}
// Presses A in each game that is not free, until both are free with no pair battle; returns the presses or -1
export async function finish(d, max = 1500) {
  for (let n = 0; n < max; n++) {
    const fa = await free(d.A), fb = await free(d.B);
    if (fa && fb && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') return n;
    if (!fa) await d.A.keys(KEY.A);
    if (!fb) await d.B.keys(KEY.A);
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  return -1;
}

// A trainer with one Pokemon against the pair, from the battle's start to the first turn's menu: the opponents' send-out text
// names one Pokemon, and the empty place (battler 1 or 3, the one whose party slot has no level) never shows its healthbox or
// its sprite. Read every few frames in both games.
const battleText = (b) => { let o = ''; for (const c of b) { if (c === 0xff) break; o += c === 0 ? ' ' : c >= 0xbb && c <= 0xd4 ? String.fromCharCode(65 + c - 0xbb) : c >= 0xd5 && c <= 0xee ? String.fromCharCode(97 + c - 0xd5) : c === 0xab ? '!' : c === 0xfe || c === 0xfa || c === 0xfb ? '/' : '~'; } return o; };
export async function loneFoeCheck(t, d, { frames = 2400, shots = null } = {}) {
  const seen = new Map([d.A, d.B].map((e) => [e, { texts: new Set(), shown: new Set(), empty: 0 }]));
  for (let f = 0; f < frames; f += 4) {
    await d.step(4);
    for (const [e, s] of seen) {
      const idx = await e.rr(sym('gBattlerPartyIndexes'), 8), i = [idx.readUInt16LE(2), idx.readUInt16LE(6)];
      if (!(i[0] + i[1] === 3 && (i[0] === 0 || i[1] === 0))) continue;
      const lv = [await e.r8(A.gEnemyParty + i[0] * MON.bytes + MON.level), await e.r8(A.gEnemyParty + i[1] * MON.bytes + MON.level)];
      const b = !lv[0] && lv[1] ? 1 : !lv[1] && lv[0] ? 3 : 0;
      if (!b) continue;
      s.empty = b;
      const text = battleText(await e.rr(sym('gDisplayedStringBattle'), 120));
      s.nick ||= battleText(await e.rr(A.gEnemyParty + i[b === 1 ? 1 : 0] * MON.bytes + 8, 10));
      if (!s.texts.size && sendOuts([text], s.nick).length) { // the first line that names it: the opponents send out first
        s.texts.add(text);
        if (shots && !s.shot) { s.shot = true; await d.step(20); await e.shot(`${shots}-${e.name}-sentout.png`); }
      }
      const sprite = async (id) => (id < 64 ? await e.rr(sym('gSprites') + id * 0x44, 0x44) : null);
      const visible = (p) => (p[0x3e] & 5) === 1 && p.readInt16LE(0x20) < 272; // in use, not invisible, on the screen
      const box = await sprite(await e.r8(sym('gHealthboxSpriteIds') + b));
      if (box && box.readUInt16LE(0x3a) === b && visible(box)) s.shown.add('healthbox');
      const mon = await sprite(await e.r8(sym('gBattlerSpriteIds') + b));
      if (mon && mon.readUInt16LE(0x2e) === b && mon.readUInt16LE(0x32) === 0 && visible(mon)) s.shown.add('sprite');
    }
  }
  for (const [e, s] of seen) {
    if (e === d.A) {
      const main = await e.r32(sym('gBattleMainFunc'));
      t.check('the intro ends at the first turn\'s menu', (main & ~1) === (sym('HandleTurnActionSelectionState') & ~1), `gBattleMainFunc ${main.toString(16)}`);
    }
    const texts = [...s.texts];
    t.check(`${e.name}: the send-out names one Pokemon`, texts.length > 0 && texts.every((x) => !namesTwo(x, REC.lang)), texts.join(' | ') || 'no send-out text read');
    t.check(`${e.name}: the empty opponent has no healthbox and no sprite`, s.empty > 0 && s.shown.size === 0,
      `empty battler ${s.empty || 'none'}, seen: ${[...s.shown].join(' and ') || 'nothing'}`);
    if (shots) await e.shot(`${shots}-${e.name}-menu.png`);
  }
}

export default async function (t, states) {
  if (PLACE.rivalWhy) { t.note(`this scene does not exist on this game: ${PLACE.rivalWhy}`); return; }
  if (PLACE.startersWhy) { t.note(`this scene does not exist on this game: ${PLACE.startersWhy}`); return; }
  const d = await rivalDuo(states);
  try {
    for (const e of [d.A, d.B]) await clearFlag(e, HIDE_RIVAL_103);
    await warpVia(d.B, 0, 18, 9, 4, { adv: (n) => d.step(n) });
    const fromA = d.A.logs.length;
    await warpVia(d.A, 0, 18, 10, 4, { adv: (n) => d.step(n) });
    t.note('invented setup: one level 50 Pokémon each, starters settled (rival Treecko), the rival shown on Route 103; A at (10,4) below her, B at (9,4)');
    // room under the money cap where the bench save sits near it (PLACE.moneyRoom: a game's holds 999900)
    if (PLACE.moneyRoom) for (const e of [d.A, d.B]) await e.lua(`coop.client.save:set_money(${PLACE.moneyRoom})`);
    const m0 = [await money(d.A), await money(d.B)];
    await d.A.press(KEY.UP, 2, 10); await d.step(10);
    for (let i = 0; i < 60 && !d.A.hasLog(/trainer battle/, fromA); i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    // R.split: a game whose rival has two Pokemon here (PLACE.rival103) splits them 1 + 1 with the small rival, as later-rival-battle does with three
    t.check(`the rival (MAY_ROUTE_103_MUDKIP, the trainer of the third starter) battles as a pair, ${R.split ? 'her two Pokémon split with the small rival' : 'alone'}`,
      d.A.hasLog(new RegExp(`trainer battle ${MAY_103}: pair battle with 0 \\(${R.split ? "the rival's party split" : 'alone\\)'}`), fromA),
      `${posStr(await pos(d.A))} ${d.A.logs.slice(fromA).filter((l) => /trainer battle/.test(l)).join(' | ')}`);
    await d.until(async () => (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', { max: 1200 });
    const e = await d.A.rr(A.gEnemyParty, 600), lv = levels(e);
    const sp = monSpecies(e, 0);
    if (R.split) {
      const sp2 = monSpecies(e, 3);
      t.check(`her Treecko on opponent 1 (slot 0), her second Pokémon (${R.second}) on the small rival (slot 3)`, sp === TREECKO && sp2 === R.second &&
        lv[0] > 0 && lv[3] > 0 && [1, 2, 4, 5].every((i) => lv[i] === 0), `levels ${lv.join(' ')}, species ${sp} / ${sp2}`);
    } else t.check('her one Pokémon (Treecko), on opponent 1 only', sp === TREECKO && lv[0] > 0 && lv.slice(1).every((l) => l === 0), `levels ${lv.join(' ')}, species ${sp}`);
    if (!R.split) await loneFoeCheck(t, d, { shots: process.env.LONER_SHOTS });
    const n = await finish(d);
    await d.step(60);
    const rA = await last(d.A), rB = await last(d.B);
    t.check('they win and the rival ends up defeated in both games', rA.startsWith('1 ') && rB.startsWith('1 ') &&
      (await flag(d.A, TFLAG + MAY_103)) === 1 && (await flagSet(d, d.B, TFLAG + MAY_103)) === 1,
      `A ${rA}, B ${rB} (${n} presses)${rA.startsWith('1 ') ? '' : '; ' + await d.diag()}`);
    const m1 = [await money(d.A), await money(d.B)];
    t.check(`prize: ${R.prize} / 2 = ${R.prize / 2} for each`, m1[0] - m0[0] === R.prize / 2 && m1[1] - m0[1] === R.prize / 2, `A ${m0[0]} -> ${m1[0]}, B ${m0[1]} -> ${m1[1]}`);
  } finally { await d.close(); }
}
