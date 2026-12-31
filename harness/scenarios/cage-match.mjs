// SPDX-License-Identifier: GPL-3.0-or-later

// cage-match: the rule cage_match (lua/lib/coop/cage.lua). Both have one badge and two Pokémon at level 20. (1) With the rule off nothing
// is asked. (2) With it on, the host's game asks its player, then the partner; the host says no: nothing starts and both walk.
// (3) Offered again and accepted: one Pokémon a side at level 50; B's connection is cut in the middle: both parties are byte for byte
// what they were, nobody is dead, the match is still owed. (4) B comes back, the match is fought to its end: B's Pokémon wins, A's
// goes to the box of the fallen, B's party is what it was, each save counts one match and the Final Duel's record is untouched.
// Invented memory setup (it does not exist in the game): the badge flag and both parties.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, MON, pos, inOverworld, givePokemon, setFlag, PLAYER_PARTY, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { flagId, sym, PLACE } from '../lib/addr.mjs';
import { snap, noHint } from './final-duel-link-battle.mjs';
import { rule, state, fmt } from './soul-link-pair-catch.mjs';
import { step, UI } from './pair-trade.mjs';
import { tap, free, lua } from './joint-save.mjs';

export const title = 'the cage match: offered after a badge, one against one at level 50, and only a finished one kills';
export const unlocked = true;

const BADGE = flagId('FLAG_BADGE01_GET');
const MAIN = sym('gBattleMainFunc'), TURN = sym('HandleTurnActionSelectionState');
const own = (s) => s.party.slice(0, s.n * MON.bytes * 2); // the party's own slots
const busy = async (e) => (await lua(e, 'coop.client.pair:busy()')) === 'true';
const asked = async (e) => (await step(e))?.ui === UI.ASK;
const soon = (e) => e.lua('coop.client.challenge.cage_from = 0 return "ok"'); // the wait before the next offer is over
const cage = (e) => e.lua('local c, s = require("lib.cage"), coop.client.save return c.fought(s) .. " fought, " .. c.owed(s) .. " owed"');
const last = (e) => e.lua(`local l, p = coop.client.challenge.cage_last, coop.client.challenge.cage_peer
  return string.format("own %s done %s, partner's %s", tostring(l and l.o), tostring(l and l.done), tostring(p and p.o))`);
const together = async (d) => (await lua(d.A, 'coop.client.partner_present')) === 'true' && (await lua(d.B, 'coop.client.partner_present')) === 'true';

// Two Pokémon with a personality each: givePokemon's are all 0, and the fallen are known by it
async function team(e, species, move) {
  await givePokemon(e, { species, level: 20, exp: 8000, hp: 60, stat: 40, moves: [[move, 20]], slot: 0 });
  await givePokemon(e, { species: PLACE.duel.weakB[1], level: 20, exp: 8000, hp: 50, stat: 30, moves: [[move, 20]], slot: 1, count: 2 });
  await e.lua(`local m, mon, A = coop.client.env.mem, require("lib.mon"), require("data.symbols").addr
    for i = 0, 1 do
      local at = A.gPlayerParty + i * mon.BYTES
      local raw = m.readRange(at, mon.BYTES)
      require("lib.pair").write_party_at(m, at, mon.pack(raw, 0x1003 + i, 0x51, mon.subs(raw)))
    end return "ok"`);
}

// Answers the box of `e`: either key turns the first page; on the question A is yes and B is no
async function answer(d, e, yes) {
  for (let i = 0; i < 60; i++) {
    if (!(await asked(e))) return true;
    await tap(d, e, yes ? KEY.A : KEY.B, 4, 20);
  }
  return false;
}

// The host's player is asked, then the partner; both say yes; the two games enter the battle and reach the first turn
async function start(t, d, label) {
  for (const e of d.all) await e.w32(MAIN, 0); // it keeps the last battle's value: a second battle would look started at once
  await soon(d.A);
  const host = await d.until(() => asked(d.A), { max: 1800 });
  t.check(`${label}: the host's player is asked`, host >= 0, `${host} frames; ${await d.diag()}`);
  await answer(d, d.A, true);
  const guest = await d.until(() => asked(d.B), { max: 900 });
  t.check(`${label}: then the partner`, guest >= 0, `${guest} frames`);
  await answer(d, d.B, true);
  const turn = await d.until(async () => !(await inOverworld(d.A)) && !(await inOverworld(d.B)) && ((await d.A.r32(MAIN)) & ~1) === TURN, { max: 9000 });
  await d.step(60);
  t.check(`${label}: both reach the first turn`, turn >= 0, `${turn} frames; ${await d.diag()}`);
  return turn >= 0;
}

export default async function (t, states) {
  if (!PLACE.duel) { t.note('not on this game yet: no duel place'); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const code = await lua(d.A, 'coop.client.room');
    for (const e of d.all) await noHint(e);
    for (const e of d.all) await setFlag(e, BADGE);
    await team(d.A, PLACE.duel.weakA, 150); // Splash: it cannot win
    await team(d.B, PLACE.duel.strongB, 163); // Slash
    t.note('invented setup: one badge each; two Pokémon each at level 20, A\'s with Splash, B\'s with Slash');
    await d.step(900);
    t.check('rule off: nobody is asked and nothing is owed to the partner', !(await step(d.A)) && !(await step(d.B)) &&
      (await lua(d.A, 'coop.client.challenge.cage_sent')) === 'nil' && (await lua(d.B, 'coop.client.challenge.cage_sent')) === 'nil');

    await rule(d, 'cage_match', true);
    const before = { A: await snap(d.A), B: await snap(d.B) };
    const same = async (label) => {
      for (const [k, e] of [['A', d.A], ['B', d.B]]) {
        const s = await snap(e), b = before[k];
        t.check(`${label}: ${k}'s party is what it was, byte for byte`, s.n === b.n && own(s) === own(b) && s.money === b.money && s.bag === b.bag, `count ${b.n} -> ${s.n}`);
      }
    };
    const first = await d.until(() => asked(d.A), { max: 1800 });
    t.check('rule on: the host\'s player is asked, the partner is not yet', first >= 0 && !(await asked(d.B)), `${first} frames; ${await d.diag()}`);
    await answer(d, d.A, false);
    await d.step(900);
    t.check('a no: no battle, nobody held, not asked again at once', !(await busy(d.A)) && (await free(d.A)) && (await free(d.B)) && !(await step(d.A)) && !(await step(d.B)),
      `${await cage(d.A)}; next offer in ${await lua(d.A, 'coop.client.challenge.cage_from - coop.client.frame')} frames`);
    await same('after the no');

    // ---- cut in the middle
    if (!(await start(t, d, 'cut match'))) return;
    for (const [k, e] of [['A', d.A], ['B', d.B]]) {
      const lv = await e.r8(PLAYER_PARTY + MON.level), n = await e.r8(PLAYER_PARTY_COUNT);
      const foe = await e.r8(A.gEnemyParty + MON.level), hp = await e.r16(PLAYER_PARTY + MON.hp), foes = await e.r8(A.gEnemyParty + MON.bytes + MON.level);
      t.check(`${k}: one Pokémon at level 50 against one at level 50`, n === 1 && lv === 50 && foe === 50 && foes === 0, `count ${n}, level ${lv}, HP ${hp}, foe's level ${foe}, behind it ${foes}`);
    }
    // the game's own numbers: its level and stats from the copy's experience, base stats, IVs and EVs
    const calc = await d.B.lua(`local m, A = coop.client.env.mem, require("data.symbols").addr
      local o = {} for i = 84, 98, 2 do o[#o + 1] = m.read16(A.gPlayerParty + i) end return table.concat(o, " ")`);
    t.note(`B's copy: level word, HP, max HP, attack, defense, speed, special attack, special defense: ${calc}`);
    d.net.cut(d.B);
    await d.B.lua('coop.client.link = nil');
    const home = await d.until(async () => {
      for (const e of d.all) if (!(await inOverworld(e))) await e.press(KEY.A, 4, 4);
      return !(await busy(d.A)) && !(await busy(d.B)) && (await inOverworld(d.A)) && (await inOverworld(d.B));
    }, { max: 6000 });
    await d.step(300);
    t.check('cut: both games are back in the world', home >= 0, `${home} frames; ${await d.diag()}`);
    await same('after the cut');
    t.check('after the cut: nothing counted', (await cage(d.A)) === '0 fought, 1 owed' && (await cage(d.B)) === '0 fought, 1 owed', `A ${await cage(d.A)}; B ${await cage(d.B)}`);

    // ---- B comes back: fought to the end
    await d.B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(d.B)})`);
    const back = await d.until(() => together(d), { max: 1800 });
    await d.until(async () => (await free(d.A)) && (await free(d.B)), { max: 1200 });
    await d.step(300);
    t.check('B comes back', back >= 0, `${back} frames`);
    if (!(await start(t, d, 'second match'))) return;
    let over = false;
    for (let i = 0; i < 1500 && !over; i++) {
      over = (await inOverworld(d.A)) && (await inOverworld(d.B));
      for (const e of d.all) await e.keys((await inOverworld(e)) ? 0 : KEY.A);
      await d.step(4);
      for (const e of d.all) await e.keys(0);
      await d.step(14);
    }
    await d.until(async () => (await cage(d.A)).startsWith('1') && (await cage(d.B)).startsWith('1') && Number(await lua(d.A, 'coop.client.challenge:fallen_count()')) > 0, { max: 900 });
    await d.step(120);
    t.check('both games count one match and owe none', (await cage(d.A)) === '1 fought, 0 owed' && (await cage(d.B)) === '1 fought, 0 owed',
      `A ${await cage(d.A)} (${await last(d.A)}); B ${await cage(d.B)} (${await last(d.B)})`);
    const a = await snap(d.A), b = await snap(d.B);
    // where the PC is packed the fallen stay in the party at 0 HP (docs/settings.md, Permadeath)
    const packed = (await lua(d.A, 'require("lib.challenge").PACKED_PC')) === 'true', st = await state(d.A), second = own(before.A).slice(MON.bytes * 2);
    t.check('the loser\'s Pokémon is out of play, the other one is as it was', packed ? a.n === 2 && st[0].hp === 0 && own(a).slice(MON.bytes * 2) === second
      : a.n === 1 && own(a) === second, `count ${before.A.n} -> ${a.n}; ${fmt(st)}`);
    const fallen = await lua(d.A, 'coop.client.challenge:fallen_count()'), none = await lua(d.B, 'coop.client.challenge:fallen_count()');
    t.check('one fallen in A, none in B', fallen === '1' && none === '0', `A ${fallen}, B ${none}`);
    t.check('the winner\'s party is what it was, byte for byte', b.n === before.B.n && own(b) === own(before.B), `count ${before.B.n} -> ${b.n}`);
    const rec = async (e) => e.lua('local p, w = require("lib.duel").read(coop.client.save) return p .. " " .. w');
    t.check('nothing of the Final Duel is written', (await rec(d.A)) === '0 0' && (await rec(d.B)) === '0 0', `A ${await rec(d.A)}, B ${await rec(d.B)}`);
    await d.step(900);
    t.check('nothing more is asked and both are free', !(await step(d.A)) && !(await step(d.B)) && (await free(d.A)) && (await free(d.B)), JSON.stringify([await pos(d.A), await pos(d.B)]));
  } finally { await d.close(); }
}
