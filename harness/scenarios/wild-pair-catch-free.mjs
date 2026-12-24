// SPDX-License-Identifier: GPL-3.0-or-later

// wild-pair-catch-free: "free" capture (setting `capture`, the default) and the exact caught Pokémon. With both wild Pokémon standing,
// either one throws at either one and chooses the target as with a move (cursor on the opponent, the
// d-pad switches, A throws). The caught one goes to the thrower, who becomes its trainer (public id, name, gender), and everything
// else stays exact: personality (nature, gender), IVs and ability, moves, and its shininess never changes.
// (1) A's encounter; B aims at the left wild Pokémon (changes the target), which is forced shiny with A's id: B catches it
// shiny. (2) B's encounter; A aims at the right one (changes the target), shiny with B's id: A catches it shiny.
// (3) A's encounter; B throws at the target the game offers (the right one), forced normal with A's id but which would be
// shiny with B's: it stays normal. In each one, the "captures" statistic goes up only in the thrower's game.
// Invented memory setup (it does not exist in the game): B as another trainer (name and id: both saves come from the
// same state), each player's Pokémon (givePokemon), 1 Master Ball in the thrower's bag, 999 HP for both
// wild Pokémon and the chosen wild Pokémon's personality (in the game that runs the battle, A, with the game's own encoding).
// Single sections: COOP_P20=1,2,3
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, MON, givePokemon, PLAYER_PARTY, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { K, PLACE, SPECIES } from '../lib/addr.mjs';
import { chooseMove, waitTurn, tap, pairState, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter, last, slotOf, CAUGHT } from './wild-pair-battle.mjs';
import { balls, throwBall, setHp, nickAndFinish, menuOf, enc, armBall, SHORT } from './wild-pair-catch-one-rule.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'free capture: each one chooses which wild Pokémon to throw at; the caught one, the thrower\'s and exact (shiny included)';
export const unlocked = true;

const { TREECKO, MUDKIP } = SPECIES;
export const ballT = async (e) => Number(await e.lua('return tostring(coop.client.box:u8("BALL_T"))'));
// `e`'s Ball (battler b) at opponent `target` (1 left, 3 right): the cursor starts on the one in front; the d-pad
// switches it. Returns the first one the game offered and the chosen one.
export async function throwAt(d, e, b, target) {
  const ok = await throwBall(d, e, b);
  // A game's R shortcut (PLACE.ball) has no target cursor: the Ball goes to the thrower's front opponent (b ^ 1)
  if (SHORT) return { ok, first: b ^ 1, chosen: b ^ 1 };
  const sel = await d.until(async () => (await ballT(e)) !== 0, { max: 600 });
  const first = await ballT(e);
  if (first !== target) await tap(d, e, KEY.RIGHT, 30);
  const chosen = await ballT(e);
  await tap(d, e, KEY.A, 60);
  return { ok: ok && sel >= 0, first, chosen };
}
export const stat = async (e, id) => Number(await e.lua(`return tostring(coop.client.save:stat(${id}))`));
export async function trainer(e) {
  const sb2 = await e.r32(A.gSaveBlock2Ptr);
  return { id: (await e.rr(sb2 + 0x0a, 4)).readUInt32LE(0), name: (await e.rr(sb2, 7)).toString('hex'), gender: await e.r8(sb2 + 8) };
}
// Both saves come from the same saved state: B becomes another trainer (name BETA, girl, id 0x1234ABCD) in their
// SaveBlock2. The id is at +0x0a, not 4-aligned: it is written byte by byte (a 32-bit write would land at +0x08)
export async function otherTrainer(e) {
  const sb2 = await e.r32(A.gSaveBlock2Ptr), name = enc('BETA');
  for (let i = 0; i < 8; i++) await e.w8(sb2 + i, i < name.length ? name[i] : 0xff);
  await e.w8(sb2 + 8, 1);
  for (let i = 0; i < 4; i++) await e.w8(sb2 + 0x0a + i, (0x1234abcd >>> (8 * i)) & 0xff);
}
// A Pokémon from memory, decrypted with the client's code (lib/pair.lua): personality, OT id, shiny value, and what
// must not change when catching it (G, E, M without the Ball or the OT's gender, the 4 moves), OT name and gender.
export async function monInfo(e, at) {
  if (MON.flat) return flatInfo(e, at);
  const s = await e.lua(`local pair = require("lib.pair"); local mon = coop.client.env.mem.readRange(${at}, 100)
    local pid, otid = string.unpack("<I4I4", mon); local s = pair.mon_subs(mon); local o = string.unpack("<I2", s.M, 3)
    return table.concat({ string.format("%08x", pid), string.format("%08x", otid), pair.shiny_value(pid, otid), pair.hex(s.G),
      pair.hex(s.E), pair.hex(s.M:sub(1, 2) .. string.pack("<I2", o & 0x07FF) .. s.M:sub(5)), pair.hex(s.A:sub(1, 8)),
      pair.hex(mon:sub(21, 27)), tostring(o >> 15) }, " ")`);
  const [pid, otid, sv, g0, ev, m, moves, otName, otGender] = s.split(' ');
  // 1.9.2's packed Growth (K.MON_PACKED) holds what the capture writes, as pret's Misc holds the Ball (masked above): the Ball
  // (pokeball:6 of +10) and the nickname's 11th and 12th letters (bits 21-28 of +4, bits 6-13 of +10); they are left out
  const gb = Buffer.from(g0, 'hex');
  if (K.MON_PACKED) { gb.writeUInt32LE((gb.readUInt32LE(4) & K.MON_EXP_MASK) >>> 0, 4); gb.writeUInt16LE(gb.readUInt16LE(10) & 0xC000, 10); }
  const ball = gb[10];
  if (K.MON_PLAIN) gb[10] = 0; // CFRU keeps the Ball in the clear at Growth +10 (struct Pokemon +0x2A): the thrown one; checked apart below
  // ... and drops the held item of the wild one on the catch (measured on Radical Red 4.1: a wild Potion gone, Growth +2): left out too
  if (K.MON_PLAIN) gb.writeUInt16LE(0, 2);
  const g = gb.toString('hex');
  return { pid, ball, otid: parseInt(otid, 16), sv: Number(sv), same: [pid, g, ev, m, moves].join(' '), otName, otGender: Number(otGender) };
}
// A game's flat struct (MON.flat): nothing is encrypted and there are no IVs. What the catch may change is left out:
// the OT id (+4), its name (+31) and the nickname (+38), the Ball and the OT gender (+50: pokeball:5, bit 6); speedDown and
// attackDown (bits 5 and 7 of +50) stay. The shininess is the stored isShiny (bits 26-27 of +20), so `sv` is 0 shiny, 8 not.
async function flatInfo(e, at) {
  const b = Buffer.from(await e.rr(at, MON.bytes));
  const w20 = b.readUInt32LE(20), shiny = ((w20 >>> 26) & 3) !== 0;
  const same = [b.subarray(0, 4), b.subarray(8, 31), Buffer.from([b[50] & 0xA0, b[51]])].map((x) => Buffer.from(x).toString('hex'));
  return { pid: b.readUInt32LE(0).toString(16).padStart(8, '0'), ball: b[50] & 0x1F, otid: b.readUInt32LE(4), sv: shiny ? 0 : 8,
    same: same.join(' '), otName: b.subarray(31, 38).toString('hex'), otGender: (b[50] >> 6) & 1 };
}
// In the game that runs the battle: new personality for the wild Pokémon in slot `slot` (battler b), with the low part that gives
// shiny value 0 with id `ref` (high part fixed). It is re-encoded like the game (substructure order, key, checksum).
export async function forcePid(e, slot, b, ref, shiny = false) {
  if (MON.flat) { // the stored isShiny decides: the personality is the same high part, and the bits say shiny or not
    const at = A.gEnemyParty + slot * MON.bytes, hi = 0x5A3C, pid = ((hi << 16) | ((ref & 0xFFFF) ^ (ref >>> 16) ^ hi)) >>> 0;
    await e.w32(at, pid);
    await e.w32(at + 20, (((await e.r32(at + 20)) & ~(3 << 26)) | ((shiny ? 1 : 0) << 26)) >>> 0);
    await e.w32(A.gBattleMons + b * BM.bytes + (K.BM_PERSONALITY ?? 0x48), pid);
    return pid;
  }
  const at = A.gEnemyParty + slot * 100;
  return Number(await e.lua(`local pair = require("lib.pair"); local m = coop.client.env.mem
    local mon = m.readRange(${at}, 100); local _, otid = string.unpack("<I4I4", mon); local hi = 0x5A3C
    local pid = (hi << 16) | ((${ref} & 0xFFFF) ~ (${ref} >> 16) ~ hi)
    local new = pair.mon_pack(mon, pid, otid, pair.mon_subs(mon))
    for i = 0, 96, 4 do m.write32(${at} + i, (string.unpack("<I4", new, i + 1))) end
    m.write32(${A.gBattleMons + b * BM.bytes + (K.BM_PERSONALITY ?? 0x48)}, pid)
    return tostring(pid)`));
}

export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; } // the wild pair
  if (PLACE.freeCatchWhy) { t.note(`not on this game yet: ${PLACE.freeCatchWhy}`); return; } // the "free" capture (Radical Red)
  const want = (n) => !process.env.COOP_P20 || process.env.COOP_P20.split(',').includes(String(n));
  const mv = [[GROWL, 40], [TACKLE, 35]];
  // [section, who encounters, who throws, target battler, forced shiny with whose id?]
  // A game (PLACE.ball): no aim, each throws at the one in front (B at 3, A at 1)
  const cases = SHORT ? [[1, 'A', 'B', 3, 'A'], [2, 'B', 'A', 1, 'B'], [3, 'A', 'B', 3, 'B']]
    : [[1, 'A', 'B', 1, 'A'], [2, 'B', 'A', 3, 'B'], [3, 'A', 'B', 3, 'B']];
  for (const [n, enc, thr, target, ref] of cases) {
    if (!want(n)) continue;
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      const E = { A: d.A, B: d.B }, e = E[thr], o = thr === 'A' ? d.B : d.A, b = thr === 'A' ? 0 : 2;
      await otherTrainer(d.B);
      await givePokemon(d.A, strong(TREECKO, mv));
      await givePokemon(d.B, strong(MUDKIP, mv));
      await balls(e, 1);
      await armBall(d);
      t.note(`invented setup: A with a Treecko and B with a Mudkip, level 50 (Growl and Tackle); 1 Master Ball in ${thr}'s bag; 999 HP for both wild Pokémon; personality of the ${target === 1 ? 'left' : 'right'} wild Pokémon shiny with ${ref}'s id`);
      await bothToRoute101(d, E[enc]);
      const legs = await encounter(d, E[enc]);
      const turn = await waitTurn(d, { max: 3 * 3600 });
      t.check(`(${n}) ${enc}'s encounter: wild pair battle`, legs >= 0 && turn && (await pairState(d.B)) === 'battle', turn ? '' : await d.diag());
      await setHp(d.A, 1, 999); await setHp(d.A, 3, 999);
      const tr = { A: await trainer(d.A), B: await trainer(d.B) }, slot = await slotOf(d.A, target);
      const pid = await forcePid(d.A, slot, target, tr[ref].id, ref === enc);
      const before = await monInfo(d.A, A.gEnemyParty + slot * MON.bytes);
      const caps0 = [await stat(d.A, 11), await stat(d.B, 11)];
      let th;
      if (thr === 'B') {
        await chooseMove(d, d.A, 0, 0);
        await d.until(() => menuOf(d.B, 2), { max: 3 * 3600 });
        th = await throwAt(d, d.B, 2, target);
      } else {
        th = await throwAt(d, d.A, 0, target);
        await d.until(() => menuOf(d.B, 2), { max: 3 * 3600 });
        await chooseMove(d, d.B, 2, 0);
      }
      const dflt = b ^ 1;
      t.check(SHORT ? `(${n}) with both wild Pokémon standing, ${thr}'s R shortcut throws at the one in front (${dflt})`
        : `(${n}) with both wild Pokémon standing, ${thr}'s Ball asks for a target: the one in front (${dflt}) appears and they choose ${target}`,
        th.ok && th.first === dflt && th.chosen === target, JSON.stringify(th));
      const fin = await nickAndFinish(d, e);
      const r = [await last(d.A), await last(d.B)], q = await balls(e), nE = await e.r8(PLAYER_PARTY_COUNT);
      const after = await monInfo(e, PLAYER_PARTY + (nE - 1) * MON.bytes);
      await d.step(120);
      const said = msgRe('note.partner_caught');
      t.check(`(${n}) ${thr === 'A' ? 'B' : 'A'} is told what ${thr} caught, once; ${thr} is not`,
        o.logs.filter((l) => said.test(l)).length === 1 && !e.hasLog(said), o.logs.find((l) => said.test(l)) ?? 'no notice');
      // A game gives the Ball back on a wild catch (PLACE.ball.free): the bag ends as it began (null: no bag read)
      const spent = PLACE.ball?.free ? q === null || q === 1 : q === 0;
      t.check(`(${n}) ${thr} catches it (both "caught"), ${PLACE.ball?.free ? 'their bag ends as it began' : 'the Ball leaves their bag'} and it goes to their team; the other does not have it`,
        r[0] === CAUGHT && r[1] === CAUGHT && spent && nE === 2 && (await o.r8(PLAYER_PARTY_COUNT)) === 1 && fin.naming,
        `result A ${r[0]}, B ${r[1]}; Master Ball ${q}; ${thr}'s team ${nE}; ${JSON.stringify(fin)}${r[0] === CAUGHT ? '' : '; script A ' + (await d.A.r32(A.gBattlescriptCurrInstr)).toString(16) + ', B ' + (await d.B.r32(A.gBattlescriptCurrInstr)).toString(16) + '; bpi ' + (await d.A.rr(A.gBattlerPartyIndexes, 8)).toString('hex') + '; ' + await d.diag()}`);
      t.check(`(${n}) exact: personality, IVs, ability, moves and origin data the same as in the battle`,
        after.pid === pid.toString(16).padStart(8, '0') && after.same === before.same, `before ${before.same}\nafter ${after.same}`);
      if (K.MON_PLAIN) t.check(`(${n}) the caught one carries the thrown Ball (CFRU's byte at Growth +10 changed from the wild one's)`,
        after.ball !== before.ball, `Ball byte ${before.ball} -> ${after.ball}`);
      const wantShiny = ref === enc; // forced shiny with the id of whoever found it (their real one)
      const me = tr[thr];
      t.check(`(${n}) the thrower's: their public id, their name and their gender; ${wantShiny ? 'still shiny' : 'still normal (with ' + thr + '\'s full id it would be shiny)'}`,
        (after.otid & 0xffff) === (me.id & 0xffff) && after.otName === me.name && after.otGender === me.gender
          && (after.sv < 8) === wantShiny && (after.sv < 8) === (before.sv < 8),
        `id ${after.otid.toString(16)} (of ${thr} ${me.id.toString(16)}); shiny value ${before.sv} -> ${after.sv}; name ${after.otName} (${me.name}); gender ${after.otGender} (${me.gender})`);
      const caps1 = [await stat(d.A, 11), await stat(d.B, 11)], up = thr === 'A' ? [1, 0] : [0, 1];
      t.check(`(${n}) "captures" statistic: +1 only in ${thr}'s game`, caps1[0] - caps0[0] === up[0] && caps1[1] - caps0[1] === up[1],
        `A ${caps0[0]} -> ${caps1[0]}, B ${caps0[1]} -> ${caps1[1]}`);
    } finally { await d.close(); }
  }
}
