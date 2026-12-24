// SPDX-License-Identifier: GPL-3.0-or-later

// trio-challenge-rules: the Challenge rules in a room of three. (1) the three join and take the host's rules; (2) permadeath:
// each game buries only its own, and Soul Link (two players' areas) stays off in a trio although the host asks for it;
// (3) species clause: C's game refuses a species that only A owns and one that only B owns (what one partner said does not
// replace what the other said); (4) a dropped connection keeps what that player said; a player who leaves no longer counts.
export const unlocked = true;
import { Emu, LUA_MAIN } from '../lib/emu.mjs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { lua } from './joint-save.mjs';
import { strong, party, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { givePokemon, PLAYER_PARTY, MON } from '../lib/game.mjs';
import { SPECIES, FAMILY, PLACE } from '../lib/addr.mjs';

export const title = 'A trio room with Challenge rules: shared fallen over two areas, no duplicate species, a player who leaves';

const FR = FAMILY === 'frlg';
const [S1, S2, S3, NONE] = FR ? [1, 4, 7, 16] : [SPECIES.TREECKO, SPECIES.TORCHIC, SPECIES.MUDKIP, SPECIES.MUDKIP + 13];
const PB = MON.bytes, HPAT = MON.hp;

async function start(states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  d.C = await Emu.start({ name: 'C', scripts: [LUA_MAIN] });
  d.ports.set(d.C, await d.net.portFor(d.C));
  await d.C.load(states.route102);
  await checkpointsOn(d.C);
  await d.C.lua('coop.client:set_rule("dialogue", "either")');
  await d.C.lua('require("lib.partner").APART = false; return "ok"');
  await d.C.lua('require("lib.coop").FOURTH_CARD = false; return "ok"');
  await d.step(30);
  return d;
}

// a party Pokémon met in map section `met` (the met location is byte 1 of Misc; the checksum goes up with it), each slot with a
// personality of its own: the rules know a Pokémon by it, and no two of a real game share one. A multiple of 24 keeps the order of the
// blocks, and the same number as OT id keeps them unencrypted
async function give(e, species, slot, count, met) {
  await givePokemon(e, strong(species, [[GROWL, 40], [TACKLE, 35]], { slot, count }));
  const a = PLAYER_PARTY + slot * PB, pid = 24 * (slot + 1);
  await e.w32(a, pid);
  await e.w32(a + 4, pid);
  if (MON.flat) { await e.w8(a + 30, met); return; }
  await e.w16(a + 28, ((await e.r16(a + 28)) + (met << 8)) & 0xffff);
  await e.w8(a + 69, met);
}

// the host's change of a rule, accepted by whoever is asked, until all three games hold it
async function rule(d, k, v) {
  const asked = await d.A.lua(`local ok, why = coop.client:set_rule("${k}", ${v}) return tostring(ok) .. " " .. tostring(why)`);
  const got = await d.until(async () => {
    for (const e of [d.B, d.C]) await e.lua('local r = coop.client.reqs[1] if r then coop.client:answer_request(r.id, true) end return "ok"');
    for (const e of d.all) if ((await e.lua(`return tostring(coop.client:_rules().${k})`)) !== String(v)) return false;
    return true;
  }, { max: 900 });
  if (got < 0) {
    const seen = [];
    for (const e of d.all) seen.push(await e.lua(`local c = coop.client return tostring(c:_rules().${k}) .. " reqs " .. #c.reqs .. " mine " .. #c.mine`));
    throw new Error(`rule ${k} = ${v} does not reach the three: set ${asked}; ${seen.join(' | ')}`);
  }
}

// the species clause goes by the Pokédex: mark `species` as owned in `e`'s game
async function own(e, species) {
  await e.lua(`local c = coop.client.challenge
    local M, A = require("lib.challenge"), require("data.symbols").addr
    local n = M.NAT_DEX and c.mem.read16(M.NAT_DEX + (${species} - 1) * 2) or c.mem.read16(A.gSpeciesInfo + ${species} * M.INFO_BYTES + M.INFO_NATDEX)
    local at = c.save:dex_block() + M.SB2_OWNED + (n - 1) // 8
    c.mem.write8(at, c.mem.read8(at) | (1 << ((n - 1) % 8)))
    return "ok"`);
}

// would `e` refuse the Ball for a wild Pokémon that is a copy of `from`'s party slot ?
async function refuses(e, bytes) {
  return (await e.lua(`local c = coop.client.challenge
    local E = require("data.symbols").addr.gEnemyParty
    local raw = "${bytes}"
    for i = 0, #raw // 2 - 1 do c.mem.write8(E + i, tonumber(raw:sub(2 * i + 1, 2 * i + 2), 16)) end
    c.mem.write32(require("data.symbols").addr.gBattleTypeFlags, 0)
    c.no_catch = false
    c:_encounter(coop.client:_rules(), false)
    local r = c.no_catch
    c.no_catch = false
    return tostring(r)`)) === 'true';
}
const monHex = async (e, slot) => Buffer.from(await e.rr(PLAYER_PARTY + slot * PB, PB)).toString('hex');
const peerHas = async (e, species) => (await e.lua(`local c = coop.client.challenge return tostring(c.peer_c ~= nil and c:_dex_bit(c.peer_c, ${species}))`)) === 'true';

export default async function (t, states) {
  const d = await start(states);
  try {
    const { A: a, B: b, C: c } = d;
    await a.lua(`coop.host("127.0.0.1", ${d.ports.get(a)}, 3)`);
    if ((await d.until(async () => (await lua(a, 'coop.client.room')) !== 'nil', { max: 300 })) < 0) throw new Error('A gets no trio room code');
    const code = await lua(a, 'coop.client.room');
    await b.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(b)})`);
    await d.step(60);
    await c.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(c)})`);
    const met = await d.until(async () => { for (const e of d.all) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; }, { max: 1200 });

    await give(a, S1, 0, 2, 0x10); await give(a, S2, 1, 2, 0x20);
    await give(b, S3, 0, 2, 0x11); await give(b, S2, 1, 2, 0x21);
    await give(c, S2, 0, 2, 0x10); await give(c, S2, 1, 2, 0x11);
    t.note('invented setup: A with mons met in 0x10 and 0x20, B in 0x11 and 0x21, C in 0x10 and 0x11; level 50');
    await rule(d, 'permadeath', true);
    t.check('(1) three hosts in one trio room take the host\'s permadeath rule', met >= 0, `${met} frames`);
    await a.lua('coop.client:set_rule("soul_link", true); return "ok"');
    await d.step(60);

    await a.w16(PLAYER_PARTY + HPAT, 0);
    // where the PC is packed the fallen stays in the party, marked
    const marks = (e) => e.lua(`local o = {} for _, p in ipairs(coop.client.challenge:_party() or {}) do o[#o + 1] = tostring(p.marked and p.hp == 0) end return table.concat(o, ",")`);
    const fell = PLACE.pc ? async () => (await marks(a)) === 'true,false' : async () => (await party(a)) === `${S2}`;
    const buried = await d.until(fell, { max: 900 });
    await d.step(300);
    const linked = [];
    for (const e of d.all) linked.push(await lua(e, 'coop.client:_rules().soul_link'));
    t.check('(2) permadeath buries only the owner\'s Pokémon; Soul Link stays off in a trio',
      buried >= 0 && (await fell()) && (!PLACE.pc || ((await marks(b)) === 'false,false' && (await marks(c)) === 'false,false')) && (await party(b)) === `${S3},${S2}` && (await party(c)) === `${S2},${S2}` && linked.join() === 'false,false,false',
      `${buried} frames; A ${await party(a)}, B ${await party(b)}, C ${await party(c)}; soul_link ${linked}`);

    await give(a, S1, 0, 1, 0x20);
    await give(b, S3, 0, 1, 0x21);
    await own(a, S1);
    await own(b, S3);
    await rule(d, 'species_clause', true);
    const heard = await d.until(async () => (await peerHas(c, S1)) && (await peerHas(c, S3)), { max: 900 });
    const wildA = await monHex(a, 0), wildB = await monHex(b, 0);
    const r = { a: await refuses(c, wildA), b: await refuses(c, wildB), none: await peerHas(c, NONE) };
    t.check('(3) species clause: C refuses A\'s species and B\'s species, and has nothing against one nobody owns',
      heard >= 0 && r.a && r.b && !r.none, JSON.stringify(r));

    await b.lua('coop.client._may_reconnect = function() return false end; return "ok"');
    d.net.cut(b);
    await d.until(async () => (await lua(c, 'coop.client.peers[1].present')) === 'false', { max: 600 });
    await d.step(120);
    t.check('(4) B\'s connection drops: what B owns still counts in C\'s game', await peerHas(c, S3), await lua(c, 'coop.client.peers[1].present'));
    await a.lua('coop.client:leave(); return "ok"');
    const gone = await d.until(async () => !(await peerHas(c, S1)), { max: 900 });
    t.check('(4) A leaves: what A owned no longer counts, B\'s still does', gone >= 0 && (await peerHas(c, S3)),
      `${gone} frames; A ${await peerHas(c, S1)}, B ${await peerHas(c, S3)}`);
  } finally { await d.close(); }
}
