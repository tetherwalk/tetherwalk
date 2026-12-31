// SPDX-License-Identifier: GPL-3.0-or-later

// Pair battle against two trainers: each opponent Pokemon stands on its own trainer's side. The opening pair and the
// replacements after a double faint must come from the party of the trainer drawn and named at that place. Radical Red's
// engine numbers the two halves of the enemy party the other way round from FireRed's, so the two leads came out swapped.
import { Duo } from '../lib/duo.mjs';
import { A, BM, givePokemon } from '../lib/game.mjs';
import { PLACE, SPECIES, K, FAMILY, sym } from '../lib/addr.mjs';
import { startBattle, waitTurn, chooseMove, enemyMoves, strong, GROWL } from './pair-battle-switches.mjs';

export const title = 'pair battle: each opening and replacement Pokemon comes from the trainer it stands with';
export const unlocked = true;

const S = (name) => { try { return sym(name); } catch { return 0; } };
const TRAINERS = S('gTrainers'), INDEXES = S('gBattlerPartyIndexes'), TEXT = S('gDisplayedStringBattle'), ENEMY = A.gEnemyParty;
// struct Trainer (40 bytes): trainerName[12] at +4, partySize at +32; struct BattlePokemon: nickname at +0x30
const TRAINER_BYTES = K.TRAINER_SIZE ?? 0x28, NAME = 4, PARTY_SIZE = 32, NICK = 0x30;
const SWIFT = 129; // never misses and hits both opponents: every opposing Pokemon at 1 HP faints
// the game's own charset: letters, digits and space are all a name here needs
const text = (b) => {
  let o = '';
  for (const c of b) {
    if (c === 0xff) break;
    o += c >= 0xbb && c <= 0xd4 ? String.fromCharCode(65 + c - 0xbb) : c >= 0xd5 && c <= 0xee ? String.fromCharCode(97 + c - 0xd5)
      : c >= 0xa1 && c <= 0xaa ? String(c - 0xa1) : ' ';
  }
  return o.replace(/ +/g, ' ').trim();
};

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mv = [[GROWL, 40], [SWIFT, 20]];
    await givePokemon(d.A, strong(SPECIES.TREECKO, mv, { slot: 0 }));
    await givePokemon(d.B, strong(SPECIES.MUDKIP, mv, { slot: 0 }));
    const said = { A: new Set(), B: new Set() };
    const listen = async () => {
      for (const [n, e] of [['A', d.A], ['B', d.B]]) said[n].add(text(await e.rr(TEXT, 0x12c)));
    };
    const step = d.step.bind(d);
    let listening = true;
    d.step = async (frames) => {
      for (let left = frames; left > 0; left -= 20) { await step(Math.min(left, 20)); if (listening) await listen(); }
    };
    const ok = await startBattle(d);
    t.check('both are in the battle', ok, '');

    const shown = (name) => d.A.lua(`return tostring(coop.client.box:u16("${name}"))`).then(Number);
    // trainer drawn and named at each place: Emerald puts trainer A at battler 1, FireRed's family (and Radical Red) at battler 3
    const [a, b] = [await shown('PB_SHOW_A'), await shown('PB_SHOW_B')];
    const ids = FAMILY === 'emerald' ? { 1: a, 3: b } : { 3: a, 1: b };
    const trainers = {};
    for (const b of [1, 3]) {
      const at = TRAINERS + ids[b] * TRAINER_BYTES;
      trainers[b] = { name: text(await d.A.rr(at + NAME, 12)), size: await d.A.r8(at + PARTY_SIZE) };
    }
    t.note(`battler 1: ${trainers[1].name} (${trainers[1].size}), battler 3: ${trainers[3].name} (${trainers[3].size})`);
    if (trainers[1].size === trainers[3].size) { t.check('the two trainers have parties of different sizes', false, 'the owner of a half cannot be told'); return; }

    const inHalf = async (h) => { let n = 0; for (let s = 0; s < 3; s++) if (await d.A.r8(ENEMY + (h * 3 + s) * 100 + 84)) n++; return n; };
    const sizes = [await inHalf(0), await inHalf(1)];
    const nicks = new Set(); // every Pokemon seen on the opponents' side
    const place = async (tag) => {
      const x = await d.A.rr(INDEXES, 8);
      const out = {};
      for (const b of [1, 3]) {
        const i = x.readUInt16LE(2 * b), nick = text(await d.A.rr(A.gBattleMons + b * BM.bytes + NICK, 10));
        out[b] = { i, nick };
        nicks.add(nick.toLowerCase());
        const half = i < 3 ? 0 : 1;
        t.check(`${tag}: battler ${b}'s Pokemon (${nick}) is from ${trainers[b].name}'s party`, sizes[half] === trainers[b].size,
          `party index ${i}, its half holds ${sizes[half]}, ${trainers[b].name} has ${trainers[b].size}`);
      }
      return out;
    };
    const attributed = (tag, b, nick) => {
      const name = trainers[b].name, other = trainers[4 - b].name;
      // Any language. English names the trainer and then the Pokemon, the translations the Pokemon and then its trainer; both
      // trainers may be on the same text, so the Pokemon has to be on this trainer's side of the other one.
      const sends = (line) => {
        const [s, own, theirs] = [line, name, other].map((x) => x.toLowerCase());
        const at = s.indexOf(own); if (at < 0) return false;
        const firstTrainer = Math.min(...[own, theirs].map((x) => s.indexOf(x)).filter((x) => x >= 0));
        const monFirst = [...nicks].some((x) => s.slice(0, firstTrainer).includes(x));
        const before = s.lastIndexOf(theirs, at), after = s.indexOf(theirs, at + own.length);
        const side = monFirst ? s.slice(before < 0 ? 0 : before + theirs.length, at) : s.slice(at + own.length, after < 0 ? undefined : after);
        return side.includes(nick.toLowerCase());
      };
      for (const n of ['A', 'B']) {
        const lines = [...said[n]].filter((s) => s.includes(trainers[1].name) || s.includes(trainers[3].name));
        t.check(`${tag}, ${n}: the game says that ${name} sent out ${nick}`, lines.some(sends), JSON.stringify(lines));
      }
    };
    const first = await place('opening');
    for (const b of [1, 3]) attributed('opening', b, first[b].nick);

    // both opponents at 1 HP, one Swift: each trainer with another Pokemon sends it out
    for (const n of ['A', 'B']) said[n].clear();
    await enemyMoves(d, GROWL);
    for (const b of [1, 3]) await d.A.w16(A.gBattleMons + b * BM.bytes + BM.hp, 1);
    await chooseMove(d, d.A, 0, 1);
    await chooseMove(d, d.B, 2, 0); // Growl: Gen 3 sends a replacement out at once, so a second Swift would take it down too
    const turn = await waitTurn(d, { fresh: true, max: 3 * 3600 });
    t.check('the next turn comes', turn, turn ? '' : await d.diag());
    listening = false;
    const second = await place('after the faints');
    for (const b of [1, 3]) {
      if (trainers[b].size < 2) continue;
      t.check(`after the faints: battler ${b} has another Pokemon`, second[b].i !== first[b].i, `index ${first[b].i} -> ${second[b].i}`);
      attributed('after the faints', b, second[b].nick);
    }
  } finally {
    await d.close();
  }
}
