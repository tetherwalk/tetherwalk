// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-party-reorder: the party reordered right after a battle together, before the partner's copy of it has arrived.
// A and B win a trainer battle; each game's "pm" message is held back; both swap their first Pokémon with a fainted one that did
// not fight; the message is let through. Every Pokémon (personality and trainer id) is still in its party exactly once, and the experience the partner's game
// sends goes to the one that fought.
// Invented memory setup (it does not exist in the game): each player's three Pokémon, the third fainted (givePokemon), each with its own trainer id.
// The swap is written straight to the party (what the party menu does); the message is held by the bench in the Lua client.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { MON, inOverworld, givePokemon, PLAYER_PARTY, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { startBattle, strong, pairState, ACTION_CURSOR, MOVE_CURSOR, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { PLACE, SPECIES, K } from '../lib/addr.mjs';

export const title = 'the party reordered before the partner\'s copy arrives: no Pokemon lost or doubled';
export const unlocked = true;

const { TREECKO, GROVYLE, MUDKIP, MARSHTOMP } = SPECIES;
const HOLD = 'HELD_PM = nil; coop.client.pair.on_pm = function(_, msg) HELD_PM = msg end; return "ok"';
const RELEASE = 'local p = coop.client.pair; p.on_pm = nil; p:on_pm(HELD_PM); return "ok"';
const held = (e) => e.lua('return tostring(HELD_PM ~= nil)');
const at = (i) => PLAYER_PARTY + i * MON.bytes;
// pret's struct with personality 0 (givePokemon): the key of the encrypted words is the trainer id
async function ownTrainer(e, i, otid) {
  const m = Buffer.from(await e.rr(at(i), 100));
  for (let o = 32; o < 80; o += 4) m.writeUInt32LE((m.readUInt32LE(o) ^ otid) >>> 0, o);
  m.writeUInt32LE(otid, 4);
  for (let o = 0; o < 100; o += 4) await e.w32(at(i) + o, m.readUInt32LE(o));
}
// the party as { id (personality:trainer id), exp }
async function mons(e) {
  const out = [];
  for (let i = 0, n = await e.r8(PLAYER_PARTY_COUNT); i < n; i++) {
    const m = Buffer.from(await e.rr(at(i), 100));
    const pid = m.readUInt32LE(0), otid = m.readUInt32LE(4);
    out.push({ id: `${pid.toString(16)}:${otid.toString(16)}`, exp: (m.readUInt32LE(36) ^ pid ^ otid) >>> 0 });
  }
  return out;
}
const ids = (list) => list.map((m) => m.id).join(',');
const sorted = (list) => list.map((m) => m.id).sort().join(',');
async function swapFirstAndThird(e) {
  const a = Buffer.from(await e.rr(at(0), 100)), b = Buffer.from(await e.rr(at(2), 100));
  for (let o = 0; o < 100; o += 4) { await e.w32(at(0) + o, b.readUInt32LE(o)); await e.w32(at(2) + o, a.readUInt32LE(o)); }
}

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  if (MON.flat || PLACE.monPlain || K.MON_PLAIN) { t.note('not on this game: the setup writes pret\'s encrypted party struct'); return; }
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mv = [[GROWL, 40], [TACKLE, 35]];
    const teams = [[d.A, TREECKO, GROVYLE, 0x1111], [d.B, MUDKIP, MARSHTOMP, 0x2222]];
    for (const [e, first, second, otid] of teams) {
      await givePokemon(e, strong(first, mv, { slot: 0, count: 3 }));
      await givePokemon(e, strong(second, mv, { slot: 1, count: 3 }));
      await givePokemon(e, strong(second, mv, { slot: 2, count: 3, hp: 0 }));
      await ownTrainer(e, 0, otid);
      await ownTrainer(e, 1, otid + 1);
      await ownTrainer(e, 2, otid + 2);
    }
    t.note('invented setup: two level 50 Pokemon each and a fainted third, with their own trainer ids; each game\'s "pm" is held until the parties are reordered');
    const before = [await mons(d.A), await mons(d.B)];
    for (const e of [d.A, d.B]) await e.lua(HOLD);
    t.check('the battle together starts', await startBattle(d));
    // fight with Tackle until both are on the map and both messages are in hand
    let ready = false;
    for (let n = 0; n < 1500 && !ready; n++) {
      const ow = [await inOverworld(d.A), await inOverworld(d.B)];
      if (ow[0] && ow[1] && (await held(d.A)) === 'true' && (await held(d.B)) === 'true') { ready = true; break; }
      for (const [k, e] of [d.A, d.B].entries()) {
        if (ow[k]) continue;
        for (const b of [0, 2]) { await e.w8(ACTION_CURSOR + b, 0); await e.w8(MOVE_CURSOR + b, 1); }
        await e.keys(KEY.A);
      }
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    const waiting = [await pairState(d.A), await pairState(d.B)];
    t.check('the battle is over in both and each still waits for the other\'s copy', ready && waiting.every((s) => s === 'merge'), `ready ${ready}, states ${waiting}`);
    if (!ready) return;
    for (const e of [d.A, d.B]) await swapFirstAndThird(e);
    const moved = [await mons(d.A), await mons(d.B)];
    for (const e of [d.A, d.B]) await e.lua(RELEASE);
    const done = async () => (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil';
    for (let n = 0; n < 200 && !(await done()); n++) { await d.A.keys(KEY.A); await d.step(4); await d.A.keys(0); await d.step(14); }
    await d.step(60);
    t.check('the battle together ends in both', await done(), `${await pairState(d.A)} / ${await pairState(d.B)}`);
    const taken = [];
    for (const e of [d.A, d.B]) taken.push(Number(await e.lua('return tostring(coop.client.last_pair and coop.client.last_pair.taken)')));
    t.check('the partner\'s copy had something to bring (B\'s Pokemon gain experience in A\'s game)', taken[1] > 0, `taken A ${taken[0]}, B ${taken[1]}`);
    const after = [await mons(d.A), await mons(d.B)];
    for (const [k, name] of ['A', 'B'].entries()) {
      t.check(`${name}: every Pokemon is still there exactly once`, sorted(after[k]) === sorted(before[k]) && after[k].length === 3,
        `before ${ids(before[k])}; reordered ${ids(moved[k])}; after ${ids(after[k])}`);
      const fought = before[k][0];
      t.check(`${name}: the one that fought has its experience, where it was moved to`, after[k][2].id === fought.id && after[k][2].exp > fought.exp,
        `${fought.id} ${fought.exp} -> slot 3 ${after[k][2].id} ${after[k][2].exp}`);
    }
  } finally { await d.close(); }
}
