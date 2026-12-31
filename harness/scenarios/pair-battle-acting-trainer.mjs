// SPDX-License-Identifier: GPL-3.0-or-later

// Pair battle: the line an opponent's own choice prints ("TRAINER withdrew X!", "TRAINER used Y!") names the trainer of the
// battler that acts, on both screens. The game takes that name from one variable, trainer A's, so trainer B's battler was
// announced as A. Both opponents withdraw in turn (Perish Song about to run out), then each is offered an item at 1 HP.
// Invented setup (it does not exist in the game): the shorter trainer names of the loaded ROM image are padded to 10 letters
// and every trainer record gets a Full Restore (in memory, the .gba is not touched); each opponent's party holds a copy of
// its first Pokémon; the item is written into the AI's battle history, which a battle against link opponents leaves empty.
// Where the game has U-turn (PLACE.uTurn) each of the four battlers also leaves with it: the line that says who called it back
// names that battler's own trainer or player, on both screens (each player then holds two Pokémon, and the two players' names in
// gLinkPlayers are written apart).
// The lines are told apart in any language by what they name, not by their words.
import { Duo } from '../lib/duo.mjs';
import { A, BM, givePokemon } from '../lib/game.mjs';
import { PLACE, SPECIES, K, FAMILY, sym, fn } from '../lib/addr.mjs';
import { startBattle, waitTurn, chooseMove, pickInMenu, enemyMoves, strong, GROWL } from './pair-battle-switches.mjs';

export const title = 'pair battle: withdrawing, U-turn and using an item name the trainer of that battler';
export const unlocked = true;

const S = (name) => { try { return sym(name); } catch { return 0; } };
const TRAINERS = S('gTrainers'), TEXT = S('gDisplayedStringBattle'), PARTY = S('gEnemyParty'),
  STATUSES3 = S('gStatuses3'), DISABLE = S('gDisableStructs'), RESOURCES = S('gBattleResources'), LINK_PLAYERS = S('gLinkPlayers');
const TRAINER_BYTES = K.TRAINER_SIZE ?? 0x28, NAME = 4, ITEMS = 0x10, CUT = 7;
// pret: struct DisableStruct.perishSongTimer and STATUS3_PERISH_SONG; BattleResources.battleHistory and BattleHistory's
// trainerItems[4] and itemsNo (Emerald keeps the used moves of four battlers before them, FireRed of two)
const PERISH_TIMER = 0x0f, DISABLE_BYTES = 0x1c, PERISH = 0x20, HISTORY = 0x18;
const H_ITEMS = FAMILY === 'emerald' ? 0x48 : 0x24, H_COUNT = H_ITEMS + 8;
const FULL_RESTORE = 19, MON = 100;
const UTURN_LINE = /went back/; // the one line told by its words: only Radical Red, an English game, has U-turn
const ATTACK = 2, DEFENSE = 4; // pret: struct BattlePokemon
const CB2_PARTY_MENU = fn('CB2_UpdatePartyMenu'), LINK_PLAYER_BYTES = 0x1c, LINK_NAME = 8; // pret: struct LinkPlayer.name
const text = (b) => {
  let o = '';
  for (const c of b) {
    if (c === 0xff) break;
    o += c >= 0xbb && c <= 0xd4 ? String.fromCharCode(65 + c - 0xbb) : c >= 0xd5 && c <= 0xee ? String.fromCharCode(97 + c - 0xd5)
      : c >= 0xa1 && c <= 0xaa ? String(c - 0xa1) : ' ';
  }
  return o.replace(/ +/g, ' ').trim();
};
const patchTrainers = (e) => e.lua(`local cart = emu.memory.cart0
for id = 1, 700 do
  local rec = ${TRAINERS - 0x08000000} + id * ${TRAINER_BYTES}
  local at, n = rec + ${NAME}, 0
  while n < 10 and cart:read8(at + n) ~= 0xff do n = n + 1 end
  if n > 0 and n <= ${CUT} then
    for i = n, 9 do cart:write8(at + i, 0xbb + (id + i * 3) % 26) end
    cart:write8(at + 10, 0xff)
  end
  if n > 0 then cart:write16(rec + ${ITEMS}, ${FULL_RESTORE}) end
end
return "ok"`);

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    for (const e of [d.A, d.B]) await patchTrainers(e);
    const mv = [[GROWL, 40], [PLACE.uTurn ?? GROWL, 20]], count = PLACE.uTurn ? 2 : 1;
    await givePokemon(d.A, strong(SPECIES.TREECKO, mv, { slot: 0, count }));
    await givePokemon(d.B, strong(SPECIES.MUDKIP, mv, { slot: 0, count }));
    if (PLACE.uTurn) {
      await givePokemon(d.A, strong(SPECIES.GROVYLE, mv, { slot: 1, count }));
      await givePokemon(d.B, strong(SPECIES.MARSHTOMP, mv, { slot: 1, count }));
    }
    const said = { A: [], B: [] };
    const step = d.step.bind(d);
    d.step = async (frames) => {
      for (let left = frames; left > 0; left -= 8) {
        await step(Math.min(left, 8));
        for (const [n, e] of [['A', d.A], ['B', d.B]]) {
          const line = text(await e.rr(TEXT, 0x12c));
          if (said[n].at(-1) !== line) said[n].push(line);
        }
      }
    };
    t.check('both are in the battle', await startBattle(d), '');

    const ofA = FAMILY === 'emerald' ? 1 : 3;
    const name = {};
    for (const [b, key] of [[ofA, 'PB_SHOW_A'], [4 - ofA, 'PB_SHOW_B']]) {
      const id = Number(await d.A.lua(`return tostring(coop.client.box:u16("${key}"))`));
      name[b] = text(await d.A.rr(TRAINERS + id * TRAINER_BYTES + NAME, 12)).slice(0, CUT);
    }
    t.check('the two trainers have different names', name[1] !== name[3], `${name[3]}, ${name[1]}`);
    const whose = (line) => [1, 3].filter((b) => line.includes(name[b]));
    // a spare for each opponent: a trainer may bring a single Pokémon
    for (const e of [d.A, d.B]) for (const slot of [0, 3]) {
      const mon = await e.rr(PARTY + slot * MON, MON);
      for (let i = 0; i < MON; i += 4) await e.w32(PARTY + (slot + 1) * MON + i, mon.readUInt32LE(i));
    }

    const turn = async () => {
      await chooseMove(d, d.A, 0, 0);
      await chooseMove(d, d.B, 2, 0);
      return waitTurn(d, { fresh: true, max: 3 * 3600 });
    };
    const since = () => ({ A: said.A.length, B: said.B.length });
    // the lines of one screen since `mark` that name a trainer, each with whom it names
    const named = (n, mark) => said[n].slice(mark[n]).filter((line) => whose(line).length).map((line) => ({ line, who: whose(line) }));

    await enemyMoves(d, GROWL);
    for (const b of [1, 3]) {
      const mark = since();
      await d.A.w8(DISABLE + b * DISABLE_BYTES + PERISH_TIMER, 1);
      await d.A.w32(STATUSES3 + b * 4, (await d.A.r32(STATUSES3 + b * 4)) | PERISH);
      t.check(`battler ${b}: two turns go by`, (await turn()) && (await turn()), '');
      for (const n of ['A', 'B']) {
        // in order, a couple per switch: the withdrawal and the send-out it leads to, under one name (the other opponent
        // may also switch on its own: a second couple)
        const lines = named(n, mark);
        const good = lines.length >= 2 && lines.length % 2 === 0 && lines.some((x) => x.who.join() === String(b))
          && lines.every((x, i) => x.who.length === 1 && (i % 2 === 0 || x.who[0] === lines[i - 1].who[0]));
        t.check(`${n}: battler ${b} is withdrawn and sent out again under one trainer's name, ${name[b]} among them`, good,
          JSON.stringify(lines.map((x) => x.line)));
      }
      await enemyMoves(d, GROWL);
    }

    if (PLACE.uTurn) {
      // the opponents: one with U-turn only, the other with Growl; as above, the line and the send-out it leads to under one name
      for (const b of [1, 3]) {
        const mark = since(), back = (n) => named(n, mark).filter((x) => UTURN_LINE.test(x.line));
        let ok = true;
        for (let i = 0; i < 4 && ok && !back('A').length; i++) {
          for (let m = 0; m < 4; m++) await d.A.w16(A.gBattleMons + b * BM.bytes + BM.moves + 2 * m, PLACE.uTurn);
          ok = await turn();
        }
        t.check(`battler ${b} leaves with U-turn and the turn ends`, ok && back('A').length === 1, '');
        for (const n of ['A', 'B']) {
          const lines = named(n, mark);
          t.check(`${n}: battler ${b} goes back to its own trainer (${name[b]}), who sends out the next`,
            back(n).length === 1 && back(n)[0].who.join() === String(b) && lines.length % 2 === 0
              && lines.every((x, i) => x.who.length === 1 && (i % 2 === 0 || x.who[0] === lines[i - 1].who[0])),
            JSON.stringify(lines.map((x) => x.line)));
        }
        await enemyMoves(d, GROWL);
      }
    }

    const history = await d.A.r32((await d.A.r32(RESOURCES)) + HISTORY);
    t.note(`items the AI holds by itself: ${await d.A.r8(history + H_COUNT)}`);
    for (const b of [1, 3]) {
      const mark = since();
      await d.A.w16(history + H_ITEMS, FULL_RESTORE);
      await d.A.w8(history + H_COUNT, 1);
      // the other opponent is whole, so that it does not take the item
      const other = A.gBattleMons + (4 - b) * BM.bytes;
      await d.A.w16(other + BM.hp, await d.A.r16(other + BM.maxHp));
      await d.A.w16(A.gBattleMons + b * BM.bytes + BM.hp, 1);
      // the opponents have already chosen when the turn's menu shows: the item is taken on the next choice, used a turn later
      t.check(`item for battler ${b}: two turns go by`, (await turn()) && (await turn()), '');
      if ((await d.A.r16(history + H_ITEMS)) === FULL_RESTORE) {
        t.note(`battler ${b} did not use the item: ${JSON.stringify(named('A', mark).map((x) => x.line))}`);
        continue;
      }
      for (const n of ['A', 'B']) {
        const lines = named(n, mark);
        t.check(`${n}: the item of battler ${b} is used in its own trainer's name (${name[b]})`,
          lines.length > 0 && lines.every((x) => x.who.join() === String(b)), JSON.stringify(lines.map((x) => x.line)));
      }
    }

    if (PLACE.uTurn) {
      // the players: 7 letters each, so that no name is part of another word
      const players = { 0: 'QWALPHA', 2: 'QWBRAVO' };
      for (const e of [d.A, d.B]) for (const b of [0, 2]) for (let i = 0; i < 8; i++) {
        const at = LINK_PLAYERS + (b / 2) * LINK_PLAYER_BYTES + LINK_NAME + i;
        await e.w8(at, i < 7 ? 0xbb + players[b].charCodeAt(i) - 65 : 0xff);
      }
      // the hit must not make anybody faint: the lines of a replacement are not the point
      for (const b of [1, 3]) await d.A.w16(A.gBattleMons + b * BM.bytes + DEFENSE, 999);
      for (const b of [1, 3]) await d.A.w16(A.gBattleMons + b * BM.bytes + BM.hp, await d.A.r16(A.gBattleMons + b * BM.bytes + BM.maxHp));
      for (const b of [0, 2]) await d.A.w16(A.gBattleMons + b * BM.bytes + ATTACK, 1);
      for (const [b, e, species] of [[0, d.A, SPECIES.GROVYLE], [2, d.B, SPECIES.MARSHTOMP]]) {
        const mark = since();
        await chooseMove(d, d.A, 0, b === 0 ? 1 : 0);
        await chooseMove(d, d.B, 2, b === 2 ? 1 : 0);
        const menu = await d.until(async () => (await e.r32(A.gMain + 4)) === CB2_PARTY_MENU, { max: 3600 });
        const pick = menu >= 0 ? await pickInMenu(d, e, species) : null;
        t.check(`U-turn of player ${players[b]}: the party screen opens and the turn ends`, pick?.found && (await waitTurn(d)), JSON.stringify(pick));
        for (const n of ['A', 'B']) {
          const lines = said[n].slice(mark[n]).filter((line) => Object.values(players).some((p) => line.includes(p)));
          t.check(`${n}: the Pokémon of ${players[b]} goes back to ${players[b]}`,
            lines.some((line) => UTURN_LINE.test(line)) && lines.every((line) => line.includes(players[b]) && !line.includes(players[2 - b])),
            JSON.stringify(said[n].slice(mark[n])));
        }
      }
    }
  } finally {
    await d.close();
  }
}
