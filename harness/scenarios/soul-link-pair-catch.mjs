// SPDX-License-Identifier: GPL-3.0-or-later

// soul-link-pair-catch: first encounter per area in a pair wild battle where only one player can catch (public issue 14).
// The thrower's encounter of the area is used; the other player's is still to come, on a later wild Pokémon there, and
// neither area is failed by the catch. Then that second encounter: (1) Soul Link, B caught first: B is refused the Ball, A
// catches, and the two are kept; (2) Soul Link, A caught first: B's encounter ends without a catch and A's caught Pokémon
// falls (no partner for it); (3) no Soul Link (Nuzlocke), B caught first: A still catches theirs.
// Invented memory setup: as wild-pair-catch-one-rule (1 Master Ball each, the left wild Pokémon 1 HP, the right one 999),
// and each one's Pokémon given the route's map section as its met location (another one for the second encounter).
import { Duo } from '../lib/duo.mjs';
import { A, BM, MON, pos, givePokemon, inOverworld, PLAYER_PARTY, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { KEY } from '../lib/emu.mjs';
import { chooseMove, waitTurn, pairState, strong, tap, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter } from './wild-pair-battle.mjs';
import { balls, armBall, throwBall, nickAndFinish, setHp, pinTurnRolls, menuOf } from './wild-pair-catch-one-rule.mjs';
import { PLACE, SPECIES, FAMILY } from '../lib/addr.mjs';

export const title = 'first encounter in a pair catch: the one who did not throw keeps theirs; Soul Link links or buries after it';
export const unlocked = true;

const FR = FAMILY === 'frlg';
const RAZOR_LEAF = 75;
export const SP = FR ? [1, 4, 7, 16] : [SPECIES.TREECKO, SPECIES.TORCHIC, SPECIES.MUDKIP, SPECIES.MUDKIP + 13];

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
// a party Pokémon met in map section `met` (byte 1 of Misc; the checksum goes up with it)
export async function give(e, species, slot, count, met) {
  await givePokemon(e, strong(species, [[GROWL, 40], [TACKLE, 35]], { slot, count }));
  await setMet(e, slot, met);
}
export async function setMet(e, slot, met) {
  const a = PLAYER_PARTY + slot * MON.bytes;
  if (MON.flat) { await e.w8(a + 30, met); return; }
  const old = await e.r8(a + 69);
  await e.w16(a + 28, ((await e.r16(a + 28)) + ((met - old) << 8) + 0x10000) & 0xffff);
  await e.w8(a + 69, met);
}
export const section = (e) => e.r8(A.gMapHeader + 0x14);
// per party slot: species, met section, fallen mark, HP
export const state = async (e) => JSON.parse(await e.lua(`local c = coop.client.challenge
  local mon = require("lib.mon")
  local out = {}
  for _, p in ipairs(c:_party() or {}) do
    local raw = c.mem.readRange(p.a, require("lib.pair").MON_BYTES)
    out[#out + 1] = { sp = mon.species(raw), met = mon.met_area(raw), marked = p.marked and true or false, hp = p.hp }
  end
  return require("lib.json").encode({ party = out })`)).party;
export const fmt = (p) => p.map((m) => `${m.sp}@${m.met}${m.marked ? ' marked' : ''} hp${m.hp}`).join(', ');
export const areas = (e, sec) => e.lua(`local c, M = coop.client.challenge, require("lib.challenge")
  return tostring(M.area_seen(c.save, ${sec})) .. " " .. tostring(M.area_failed(c.save, ${sec}))`);

const noCatch = (e) => e.lua('return tostring(coop.client.challenge.no_catch)');

// a wild pair battle up to the first action menu; `wild` HP of the left and right one
async function meet(d, t, label, wild) {
  // towards the partner first: away from them the walk ends 8 tiles apart, past the rule's 6, where an encounter is each one's own
  const near = (await pos(d.A)).x > (await pos(d.B)).x ? 'LEFT' : 'RIGHT';
  const legs = await encounter(d, d.A, 150, near);
  const turn = await waitTurn(d, { max: 3 * 3600 });
  t.check(`${label} pair wild battle in both`, legs >= 0 && turn && (await pairState(d.B)) === 'battle', turn ? '' : await d.diag());
  if (PLACE.grass.sturdy) await d.A.w16(A.gBattleMons + BM.bytes + BM.hp, 1); else await setHp(d.A, 1, wild[0]);
  await setHp(d.A, 3, wild[1]);
  await pinTurnRolls(d);
}
// `who` throws, the other uses Growl; both back in the overworld, then time for the rules to settle
async function catchBy(d, who) {
  if (who === 'A') { // A's Ball, then B's Growl
    await throwBall(d, d.A, 0);
    await d.until(() => menuOf(d.B, 2), { max: 3 * 3600 });
    await chooseMove(d, d.B, 2, 0);
  } else {
    await chooseMove(d, d.A, 0, 1); // A: Growl, then B's Ball ends the battle
    await d.until(() => menuOf(d.B, 2), { max: 3 * 3600 });
    await throwBall(d);
  }
  await nickAndFinish(d, d[who]);
  await d.step(600);
}
// nobody throws: A's Razor Leaf knocks out both wild Pokémon
async function knockBoth(d) {
  await chooseMove(d, d.A, 0, 0);
  await d.until(() => menuOf(d.B, 2), { max: 3 * 3600 });
  await chooseMove(d, d.B, 2, 0);
  for (let i = 0; i < 300; i++) {
    if ((await inOverworld(d.A)) && (await inOverworld(d.B)) && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') break;
    await tap(d, d.A, KEY.A, 10); await tap(d, d.B, KEY.A, 10);
  }
  await d.step(900);
}

export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; }
  for (const [n, who, soul] of [[1, 'B', true], [2, 'A', true], [3, 'B', false]]) {
    if (process.env.COOP_CASE && process.env.COOP_CASE !== String(n)) continue;
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await givePokemon(d.A, strong(SP[0], [[RAZOR_LEAF, 25], [GROWL, 40]]));
      await givePokemon(d.B, strong(SP[2], [[GROWL, 40], [TACKLE, 35]]));
      for (const e of d.all) await balls(e, 1);
      await armBall(d);
      if (soul) await rule(d, 'soul_link', true); else await rule(d, 'permadeath', true);
      await rule(d, 'first_encounter', true);
      await bothToRoute101(d);
      const sec = await section(d.A);
      await setMet(d.A, 0, sec); await setMet(d.B, 0, sec);
      t.note(`invented setup (${who} catches, ${soul ? 'Soul Link' : 'Nuzlocke'}): A Razor Leaf, B Growl/Tackle, both met in section ${sec} (the route), 1 Master Ball each; wild HP 1 and 999`);
      await meet(d, t, `(${n})`, [1, 999]);
      await chooseMove(d, d.A, 0, 0);
      await d.until(() => menuOf(d.B, 2), { max: 3 * 3600 });
      await chooseMove(d, d.B, 2, 0);
      await waitTurn(d, { fresh: true, max: 3 * 3600 });
      await catchBy(d, who);
      const e = d[who], other = who === 'A' ? 'B' : 'A', o = d[other];
      const s = await state(e), so = await state(o);
      let at = { A: await areas(d.A, sec), B: await areas(d.B, sec) };
      t.check(`(${n}) ${who} holds the caught Pokémon, not buried, and the one from the route too`,
        s.length === 2 && s.every((m) => !m.marked && m.hp > 0), `${who}: ${fmt(s)}`);
      t.check(`(${n}) the partner's Pokémon from that route is not buried`, so.length === 1 && !so[0].marked && so[0].hp > 0, fmt(so));
      t.check(`(${n}) the area is used by ${who} only, ${other}'s encounter is still to come; failed for neither`,
        at[who] === 'true false' && at[other] === 'false false', JSON.stringify(at));

      // the second encounter of the area: the first Pokémon move to another area, so that only the caught ones are at stake
      await setMet(d.A, 0, sec + 1); await setMet(d.B, 0, sec + 1);
      for (const x of d.all) await balls(x, 1);
      const fails = n === 2;
      await d.step(300); // the notices of the first battle go by
      await meet(d, t, `(${n}) second encounter:`, fails ? [1, 1] : [999, 999]);
      await d.step(30);
      const nc = { A: await noCatch(d.A), B: await noCatch(d.B) };
      t.check(`(${n}) second encounter: ${who} is refused the Ball, ${other} is not`, nc[who] === 'true' && nc[other] === 'false', JSON.stringify(nc));
      if (fails) await knockBoth(d); else await catchBy(d, other);
      const c = await state(e), c2 = await state(o);
      at = { A: await areas(d.A, sec), B: await areas(d.B, sec) };
      if (fails) {
        t.check(`(${n}) ${other}'s encounter ended without a catch: ${who}'s caught Pokémon has no partner and falls`,
          c.filter((m) => !m.marked && m.hp > 0 && m.met !== sec).length === 1 && !c.some((m) => m.met === sec && !m.marked),
          `${who}: ${fmt(c)}; ${other}: ${fmt(c2)}`); // (a game whose PC is not written keeps the fallen in the party, at 0 HP)
        // (and that game records a fallen one's area as failed in its own save as well)
        t.check(`(${n}) failed for ${other}`, at[who].startsWith('true') && at[other] === 'true true', JSON.stringify(at));
      } else {
        const caught = (p) => p.filter((m) => m.met === sec && !m.marked && m.hp > 0).length;
        t.check(`(${n}) each holds a Pokémon caught on the route, none buried`, caught(c) === 1 && caught(c2) === 1,
          `${who}: ${fmt(c)}; ${other}: ${fmt(c2)}`);
        t.check(`(${n}) the area is used by both and failed for neither`, at.A === 'true false' && at.B === 'true false', JSON.stringify(at));
      }
    } finally { await d.close(); }
  }
}
