// SPDX-License-Identifier: GPL-3.0-or-later

// permadeath-pair-whiteout: permadeath and lives, both lose a pair trainer battle with every Pokémon that fought down. The rule is
// the same in both games: the fallen are marked and boxed (one stays in a party that would be empty; both on Radical Red, whose PC is not written), the lives notice comes in
// both, and a Pokémon that did not faint is not buried. (1) two weak Pokémon each, 2 lives; (2) as (1) and a third one each that
// is strong and never loses HP: it is not part of the loss. Invented memory setup: each Pokémon gets its own personality and id.
import { Duo } from '../lib/duo.mjs';
import { givePokemon, inOverworld, flag, A as SYM, MON, PLAYER_PARTY } from '../lib/game.mjs';
import { PLACE, sym, fn } from '../lib/addr.mjs';
import { KEY } from '../lib/emu.mjs';

export const title = 'permadeath: both lose a pair battle: the same rule in both games, no living Pokémon is buried';
export const unlocked = true;

// the host's change of a rule, accepted by the partner when asked, until both games hold it
export async function rule(d, k, v) {
  await d.A.lua(`coop.client:set_rule("${k}", ${v}) return "ok"`);
  const got = await d.until(async () => {
    await d.B.lua('local r = coop.client.reqs[1] if r then coop.client:answer_request(r.id, true) end return "ok"');
    for (const e of [d.A, d.B]) if ((await e.lua(`return tostring(coop.client:_rules().${k})`)) !== String(v)) return false;
    return true;
  }, { max: 900 });
  if (got < 0) throw new Error(`rule ${k} = ${v} does not reach both games`);
}

const WEAK = { level: 2, exp: 8, hp: 1, stat: 1, moves: [[45, 40]] };
const PARTY_CB2 = fn('CB2_UpdatePartyMenu'), PARTY_MENU = sym('gPartyMenu'); // bench only: the cursor's slot at +9
// Both press A until both are back; on the party screen (the next one after a faint) the cursor walks to the next slot first
async function fight(d, max = 900) {
  const tries = new Map();
  for (let i = 0; i < max; i++) {
    const back = [];
    for (const e of d.all) back.push(await inOverworld(e));
    if (back.every(Boolean) && i > 30) return true;
    for (const [k, e] of d.all.entries()) {
      if (back[k]) continue;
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
    if ((process.env.PERMA_CASE ?? '1') !== String(n)) continue; // (2), with a spare, is opt-in: unfinished (its driver does not send the spare out)
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      const { A, B } = d;
      const count = spare ? 3 : 2;
      for (const [e, base] of [[A, 10], [B, 20]]) {
        for (let slot = 0; slot < 2; slot++) { await givePokemon(e, { ...WEAK, slot, count }); await own(e, slot, base + slot); }
        // the third one: an egg-less bystander that the pair battle cannot use up (it is never sent out: the two weak lead, and it is last)
        if (spare) { await givePokemon(e, { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[33, 35]], slot: 2, count }); await own(e, 2, base + 2); }
      }
      await rule(d, 'permadeath', true);
      await rule(d, 'lives', 2);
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
            x.fallen === 2 && x.party.length === 1 && alive.length === 1 && alive[0] === base + 2 && x.party[0].hp > 0 && x.lives === 0 && x.said, fmt(x));
        }
      }
    } finally { await d.close(); }
  }
}
