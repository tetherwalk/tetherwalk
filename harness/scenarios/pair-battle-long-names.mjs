// SPDX-License-Identifier: GPL-3.0-or-later

// Pair battle against two trainers whose names have more than 7 letters: every battle line on both screens says each name
// whole. The pair battle is a link battle, whose lines take the opponents' names from gLinkPlayers[].name, 7 letters long.
// Invented setup (it does not exist in the game): every shorter trainer name in the loaded ROM image (in memory, the .gba
// is not touched) is padded to 10 letters, so that the two trainers the battle meets have long ones on any game.
import { Duo } from '../lib/duo.mjs';
import { A, BM, givePokemon } from '../lib/game.mjs';
import { PLACE, SPECIES, K, sym } from '../lib/addr.mjs';
import { startBattle, waitTurn, chooseMove, enemyMoves, fightToEnd, strong, GROWL } from './pair-battle-switches.mjs';

export const title = 'pair battle: trainer names of more than 7 letters come out whole in every line';
export const unlocked = true;

const S = (name) => { try { return sym(name); } catch { return 0; } };
const TRAINERS = S('gTrainers'), TEXT = S('gDisplayedStringBattle');
const TRAINER_BYTES = K.TRAINER_SIZE ?? 0x28, NAME = 4, CUT = 7;
const SWIFT = 129;
// letters, digits and space are all a name here needs. MARK is the byte the patch puts in place of a name while a line is
// buffered (the text of a mark left in a line)
const MARK = '#';
const text = (b) => {
  let o = '';
  for (const c of b) {
    if (c === 0xff) break;
    o += c >= 0xbb && c <= 0xd4 ? String.fromCharCode(65 + c - 0xbb) : c >= 0xd5 && c <= 0xee ? String.fromCharCode(97 + c - 0xd5)
      : c >= 0xa1 && c <= 0xaa ? String(c - 0xa1) : c === 0xf7 ? MARK : ' ';
  }
  return o.replace(/ +/g, ' ').trim();
};
// ids 1..700: every game has at least that many trainer records
const lengthen = (e) => e.lua(`local cart = emu.memory.cart0
for id = 1, 700 do
  local at = ${TRAINERS - 0x08000000} + id * ${TRAINER_BYTES} + ${NAME}
  local n = 0
  while n < 10 and cart:read8(at + n) ~= 0xff do n = n + 1 end
  if n > 0 and n <= ${CUT} then
    for i = n, 9 do cart:write8(at + i, 0xbb + (id + i * 3) % 26) end
    cart:write8(at + 10, 0xff)
  end
end
return "ok"`);

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    for (const e of [d.A, d.B]) await lengthen(e);
    const mv = [[GROWL, 40], [SWIFT, 20]];
    await givePokemon(d.A, strong(SPECIES.TREECKO, mv, { slot: 0 }));
    await givePokemon(d.B, strong(SPECIES.MUDKIP, mv, { slot: 0 }));
    const said = { A: new Set(), B: new Set() };
    const step = d.step.bind(d);
    d.step = async (frames) => {
      for (let left = frames; left > 0; left -= 20) {
        await step(Math.min(left, 20));
        for (const [n, e] of [['A', d.A], ['B', d.B]]) said[n].add(text(await e.rr(TEXT, 0x12c)));
      }
    };
    t.check('both are in the battle', await startBattle(d), '');

    const names = [];
    for (const key of ['PB_SHOW_A', 'PB_SHOW_B']) {
      const id = Number(await d.A.lua(`return tostring(coop.client.box:u16("${key}"))`));
      names.push(text(await d.A.rr(TRAINERS + id * TRAINER_BYTES + NAME, 12)));
    }
    t.note(`trainers: ${names.join(', ')}`);
    t.check('both names are longer than 7 letters', names.every((n) => n.length > CUT), names.join(', '));

    // both opponents at 1 HP and one Swift: the replacements are announced; then to the end, for the closing line
    // only a Pokemon still standing: a fainted one given HP again would not leave the battle
    const oneHp = async () => {
      for (const b of [1, 3]) { const hp = A.gBattleMons + b * BM.bytes + BM.hp; if ((await d.A.r16(hp)) > 1) await d.A.w16(hp, 1); }
    };
    await enemyMoves(d, GROWL);
    await oneHp();
    await chooseMove(d, d.A, 0, 1);
    await chooseMove(d, d.B, 2, 0);
    t.check('the next turn comes', await waitTurn(d, { fresh: true, max: 3 * 3600 }), '');
    t.check('the battle ends', (await fightToEnd(d, { each: oneHp })) < 1500, '');

    for (const n of ['A', 'B']) {
      const lines = [...said[n]];
      // every place where the first 7 letters of a name stand must hold the whole name (a line is read while it is whole)
      const cut = lines.filter((line) => names.some((name) => line.split(name.slice(0, CUT)).slice(1)
        .some((rest) => !rest.startsWith(name.slice(CUT)))));
      t.check(`${n}: no line cuts a name`, cut.length === 0, JSON.stringify(cut));
      const marked = lines.filter((line) => line.includes(MARK));
      t.check(`${n}: no line keeps the mark of a name`, marked.length === 0, JSON.stringify(marked));
      // the challenge, the first send-out and the closing line name both trainers
      const both = lines.filter((line) => names.every((name) => line.includes(name.slice(0, CUT))));
      t.check(`${n}: the challenge, the send-out and the closing line name both`, both.length >= 3, JSON.stringify(both));
      t.note(`${n}: ${JSON.stringify(lines.filter((line) => names.some((name) => line.includes(name.slice(0, CUT)))))}`);
    }
  } finally {
    await d.close();
  }
}
