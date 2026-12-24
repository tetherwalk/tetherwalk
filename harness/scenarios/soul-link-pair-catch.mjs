// SPDX-License-Identifier: GPL-3.0-or-later

// soul-link-pair-catch: Soul Link + first encounter, a pair wild battle where only one player catches. The pair's encounter
// is spent and neither player's area is failed: the caught Pokémon is not buried and neither is the Pokémon each one already
// had from that route. (1) B catches; (2) A catches. Invented memory setup: as wild-pair-catch-one-rule (1 Master Ball each,
// the left wild Pokémon 1 HP, the right one 999), and each one's Pokémon given the route's map section as its met location.
import { Duo } from '../lib/duo.mjs';
import { A, BM, MON, givePokemon, PLAYER_PARTY, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { chooseMove, waitTurn, pairState, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter } from './wild-pair-battle.mjs';
import { balls, armBall, throwBall, nickAndFinish, setHp, pinTurnRolls, menuOf } from './wild-pair-catch-one-rule.mjs';
import { PLACE, SPECIES, FAMILY } from '../lib/addr.mjs';

export const title = 'Soul Link pair catch: only one catches, nobody\'s area is failed and nobody is buried';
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
  await e.w16(a + 28, ((await e.r16(a + 28)) + (met << 8)) & 0xffff);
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
const areas = (e, sec) => e.lua(`local c, M = coop.client.challenge, require("lib.challenge")
  return tostring(M.area_seen(c.save, ${sec})) .. " " .. tostring(M.area_failed(c.save, ${sec}))`);

export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; }
  for (const [n, who] of [[1, 'B'], [2, 'A']]) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await givePokemon(d.A, strong(SP[0], [[RAZOR_LEAF, 25], [GROWL, 40]]));
      await givePokemon(d.B, strong(SP[2], [[GROWL, 40], [TACKLE, 35]]));
      for (const e of d.all) await balls(e, 1);
      await armBall(d);
      await rule(d, 'soul_link', true);
      await rule(d, 'first_encounter', true);
      await bothToRoute101(d);
      const sec = await section(d.A);
      await setMet(d.A, 0, sec); await setMet(d.B, 0, sec);
      t.note(`invented setup (${who} catches): A Razor Leaf, B Growl/Tackle, both met in section ${sec} (the route), 1 Master Ball each; wild HP 1 and 999`);
      const legs = await encounter(d, d.A);
      const turn = await waitTurn(d, { max: 3 * 3600 });
      t.check(`(${n}) pair wild battle in both`, legs >= 0 && turn && (await pairState(d.B)) === 'battle', turn ? '' : await d.diag());
      if (PLACE.grass.sturdy) await d.A.w16(A.gBattleMons + BM.bytes + BM.hp, 1); else await setHp(d.A, 1, 1);
      await setHp(d.A, 3, 999);
      await pinTurnRolls(d);
      await chooseMove(d, d.A, 0, 0);
      const e = d[who], o = who === 'A' ? d.B : d.A;
      await d.until(() => menuOf(d.B, 2), { max: 3 * 3600 });
      await chooseMove(d, d.B, 2, 0);
      await waitTurn(d, { fresh: true, max: 3 * 3600 });
      if (who === 'A') { // A's Ball, then B's Growl
        await throwBall(d, d.A, 0);
        await d.until(() => menuOf(d.B, 2), { max: 3 * 3600 });
        await chooseMove(d, d.B, 2, 0);
      } else {
        await chooseMove(d, d.A, 0, 1); // A: Growl, then B's Ball ends the battle
        await throwBall(d);
      }
      await nickAndFinish(d, e);
      await d.step(600);
      const s = await state(e), so = await state(o);
      const at = { A: await areas(d.A, sec), B: await areas(d.B, sec) };
      t.check(`(${n}) ${who} holds the caught Pokémon, not buried, and the one from the route too`,
        s.length === 2 && s.every((m) => !m.marked && m.hp > 0), `${who}: ${fmt(s)}`);
      t.check(`(${n}) the partner's Pokémon from that route is not buried`, so.length === 1 && !so[0].marked && so[0].hp > 0, fmt(so));
      t.check(`(${n}) the area is spent and failed for neither`, at.A === 'true false' && at.B === 'true false', JSON.stringify(at));
    } finally { await d.close(); }
  }
}
