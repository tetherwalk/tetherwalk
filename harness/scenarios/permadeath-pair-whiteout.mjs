// SPDX-License-Identifier: GPL-3.0-or-later

// permadeath-pair-whiteout: permadeath and lives, both lose a pair trainer battle with every Pokémon that fought down. The rule is
// the same in both games: the fallen are marked and boxed (one stays in a party that would be empty; both on Radical Red, whose PC is
// not written), the lives notice comes in both, and a Pokémon that did not faint is not buried. (1) two weak Pokémon each, 2 lives;
// (2) as (1) with 3 lives, two per player in the battle and a third one each that is strong and stays out of it: not buried, and one
// life is left. Invented memory setup: each Pokémon gets its own personality and id.
import { Duo } from '../lib/duo.mjs';
import { givePokemon, inOverworld, flag, A as SYM, MON, PLAYER_PARTY } from '../lib/game.mjs';
import { PLACE, sym, fn } from '../lib/addr.mjs';
import { KEY } from '../lib/emu.mjs';
import { rule } from './soul-link-pair-catch.mjs';

export const title = 'permadeath: both lose a pair battle: the same rule in both games, no living Pokémon is buried';
export const unlocked = true;

const WEAK = { level: 2, exp: 8, hp: 1, stat: 1, moves: [[45, 40]] };
const PARTY_CB2 = fn('CB2_UpdatePartyMenu'), PARTY_MENU = sym('gPartyMenu'); // bench only: the cursor's slot at +9
const ORDER = sym('gSelectedOrderFromParty'); // bench only: the slots marked on the choice screen, in order
// Both press A until both are back; on the party screen (the next one after a faint) the cursor walks to the next slot first
// (max: Emerald's two opponents may spend forty turns on moves that do no damage)
async function fight(d, max = 2400) {
  const tries = new Map(), chosen = new Set();
  for (let i = 0; i < max; i++) {
    const back = [];
    for (const e of d.all) back.push(await inOverworld(e));
    if (back.every(Boolean) && i > 30) return true;
    for (const [k, e] of d.all.entries()) {
      if (back[k]) continue;
      // two per player and three in the party: the choice screen opens. All three are picked in order (A: menu, A: ENTER), so the cursor
      // goes to CONFIRM by itself, and only the first two fight
      if ((await e.lua('return tostring(coop.client.pair.state)')) === 'menu_in') {
        if (chosen.has(e) || (await e.r32(SYM.gMain + 4)) !== PARTY_CB2) continue;
        chosen.add(e);
        await d.step(90);
        // by what the game has marked, not by a fixed row of keys: a press meant for the speech before may already have opened a menu
        const tap = async (key, wait) => { await e.keys(key); await d.step(4); await e.keys(0); await d.step(wait); };
        const marked = async () => [...await e.rr(ORDER, 3)].filter(Boolean).length;
        for (let want = 1; want <= 3; want++) {
          for (let j = 0; j < 6 && (await marked()) < want; j++) await tap(KEY.A, 24);
          if (want < 3) await tap(KEY.DOWN, 16);
        }
        for (let j = 0; j < 6 && (await e.r32(SYM.gMain + 4)) === PARTY_CB2; j++) await tap(KEY.A, 30);
        continue;
      }
      if ((await e.r32(SYM.gMain + 4)) === PARTY_CB2) {
        const n = (tries.get(e) ?? 0) + 1;
        tries.set(e, n);
        if (n % 4 === 1) { await e.w8(PARTY_MENU + 9, 2); await d.step(4); } // multi layout: the cursor on the own reserve (slot 2)
        if (n % 4 === 0) await e.keys(KEY.B); else await e.keys(KEY.A);
      } else await e.keys(KEY.A);
    }
    await d.step(4);
    for (const e of d.all) await e.keys(0);
    await d.step(14);
  }
  return false;
}
// one personality (= trainer id, so the data stays unencrypted) per Pokémon, a multiple of 24 (same substructure order)
const own = async (e, slot, id) => { for (const off of [0, 4]) await e.w32(PLAYER_PARTY + slot * MON.bytes + off, id * 24); };
const tally = async (e) => JSON.parse(await e.lua(`local c = coop.client.challenge
  local party = {}
  for _, p in ipairs(c:_party() or {}) do party[#party + 1] = { pid = p.pid, hp = p.hp, marked = p.marked and true or false } end
  return require("lib.json").encode({ party = party, fallen = c:fallen_count(), lives = c.lives, said = c.zero_said and true or false })`));
const fmt = (s) => `party ${s.party.map((p) => `${p.pid / 24}${p.marked ? ' marked' : ''} hp${p.hp}`).join(', ')}; fallen ${s.fallen}, lives ${s.lives}, said ${s.said}`;

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  for (const [n, spare] of [[1, false], [2, true]]) {
    if ((process.env.PERMA_CASE ?? '1') !== String(n)) continue; // (2), with a spare, is opt-in until it has passed in a real game
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      const { A, B } = d;
      const count = spare ? 3 : 2;
      for (const [e, base] of [[A, 10], [B, 20]]) {
        for (let slot = 0; slot < 2; slot++) { await givePokemon(e, { ...WEAK, slot, count }); await own(e, slot, base + slot); }
        // the third one: a living Pokémon the battle does not take (two per player)
        if (spare) { await givePokemon(e, { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[33, 35]], slot: 2, count }); await own(e, 2, base + 2); }
      }
      await rule(d, 'permadeath', true);
      await rule(d, 'lives', spare ? 3 : 2);
      if (spare) await rule(d, 'per_player', 2);
      await d.step(300);
      for (const [dir, k] of PLACE.trainer.sight) await d.walk(A, dir, k);
      for (let i = 0; i < 60 && (await A.lua('return tostring(coop.client.pair.state)')) !== 'battle'; i++) { await A.press(1, 4, 4); await d.step(14); }
      const over = await fight(d);
      // the whiteout's own scene: press A until both are free
      const free = async (e) => (await inOverworld(e)) && (await e.r8(SYM.sLockFieldControls)) === 0 && (await e.r8(SYM.sGlobalScriptContextStatus)) === 2;
      for (let i = 0; i < 250; i++) {
        const busy = [];
        for (const e of d.all) if (!(await free(e))) busy.push(e);
        if (!busy.length && i > 30) break;
        for (const e of busy) await e.keys(1);
        await d.step(4);
        for (const e of busy) await e.keys(0);
        await d.step(16);
      }
      await d.step(900);
      if (!over) for (const e of d.all) t.note(`stuck ${e.name}: cb2 ${(await e.r32(SYM.gMain + 4)).toString(16)} (party ${PARTY_CB2.toString(16)}) slot ${await e.r8(PARTY_MENU + 9)}; ${e.logs.filter((l) => !/__EVAL__|@@coop/.test(l)).slice(-6).join(' | ')}`);
      if (!over && process.env.PERMA_SHOT) for (const e of d.all) await e.shot(`${process.env.PERMA_SHOT}-${n}-${e.name}.png`);
      const s = { A: await tally(A), B: await tally(B) };
      const lost = (await flag(A, PLACE.trainer.flag)) === 0 && (await flag(B, PLACE.trainer.flag)) === 0;
      t.check(`(${n}) the pair loses the battle and both are back in the world`, over && lost && (await free(A)) && (await free(B)),
        `over ${over}, lost ${lost}; A ${fmt(s.A)}; B ${fmt(s.B)}`);
      for (const [name, x, base] of [['A', s.A, 10], ['B', s.B, 20]]) {
        const alive = x.party.filter((p) => !p.marked).map((p) => p.pid / 24);
        if (!spare) {
          // a packed PC (Radical Red) takes no Pokémon: the other one stays too, at 0 HP
          const kept = PLACE.pc ? x.party.length === 2 && x.party.every((p) => p.marked) && x.party.filter((p) => p.hp > 0).length === 1
            : x.party.length === 1 && x.party[0].marked;
          t.check(`(${n}) ${name}: both fallen, ${PLACE.pc ? 'both' : 'one'} kept in the party (marked), 0 lives and the notice`,
            x.fallen === 2 && kept && x.lives === 0 && x.said, fmt(x));
        } else {
          t.check(`(${n}) ${name}: the two that fainted are fallen and the third is not buried (in the party, unmarked)`,
            x.fallen === 2 && x.party.length === 1 && alive.length === 1 && alive[0] === base + 2 && x.party[0].hp > 0 && x.lives === 1 && !x.said, fmt(x));
        }
      }
    } finally { await d.close(); }
  }
}
