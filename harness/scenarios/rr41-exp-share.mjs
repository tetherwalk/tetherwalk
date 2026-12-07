// SPDX-License-Identifier: GPL-3.0-or-later

// rr41-exp-share: Radical Red's Exp. Share per player in the pair battle. Radical Red's
// share is a key item that toggles flag 0x906 (K.RR_FLAG_EXP_SHARE), and CFRU's getexp gives the share's EXP to the whole party when it
// is on. In the pair battle the master's party holds both players' Pokémon, so the stub's share_flag and share_mon word hooks
// (patches/games/frlg.c) share per player: the partner's flag comes in the "ps" message as XFLAGS bit XF_SHARE_B.
// Invented memory setup: each player gets a level 10 lead with stats 300 and Pound and a level 5 Pokémon in reserve that never
// battles, both under Radical Red's first level cap (15 with no badge); the share flag is set in CFRU's flag array (PLACE.extFlags) of
// one player only, once A's and once B's. Radical Red's level cap holds in every mode (getexp gives a Pokémon at or above it 1 EXP
// per award instead of its share): a third run sets Min Grinding (K.RR_FLAG_MIN_GRINDING)
// and both shares on both hosts with all four Pokémon at level 15, and none gains more than 2 EXP per foe (measured 9 for the route
// pair's five; uncapped, the same battle gives each lead over 1000).
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<"Radical Red v4.1.ups"> COOP_BENCH_UNLOCK=rr41 COOP_LOCAL=.local-rr41 node harness/run.mjs rr41-exp-share
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, inOverworld, givePokemon } from '../lib/game.mjs';
import { rrFlag } from '../lib/boot.mjs';
import { REC, K, PLACE } from '../lib/addr.mjs';

export const title = 'Radical Red: the Exp. Share per player in the pair battle (only the reserve of the player whose share is on gains EXP) and the level cap under Min Grinding';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Pokémon Radical Red 4.1 only (COOP_BENCH_UNLOCK=rr41); the active ROM is ${REC.id}`;
  return undefined;
}

const FOES = 6; // the route pair's two trainers, three Pokémon each at most
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
const last = (e) => e.lua('local r = coop.client.last_pair; return r and string.format("%d", r.outcome) or "nil"');
const setFlag = async (e, id) => { const at = PLACE.extFlags + ((id - 0x900) >> 3); await e.w8(at, (await e.r8(at)) | (1 << (id & 7))); };
// CFRU's struct Pokemon is not encrypted: species at +32, experience at +36
const party = async (e) => { const b = await e.rr(A.gPlayerParty, 200); return [0, 1].map((i) => ({ sp: b.readUInt16LE(i * 100 + 32), exp: b.readUInt32LE(i * 100 + 36) })); };

export default async function (t, states) {
  const P = PLACE.pair, id = K.RR_FLAG_EXP_SHARE;
  if (typeof id !== 'number') { t.check('the Exp. Share flag is known (K.RR_FLAG_EXP_SHARE)', false, String(id)); return; }
  for (const who of ['A', 'B', 'cap', 'lone']) { // 'lone': A holds one Pokémon only and just B's share is on
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      if (who === 'cap') for (const e of [d.A, d.B]) { await setFlag(e, id); await setFlag(e, K.RR_FLAG_MIN_GRINDING); }
      else await setFlag(who === 'A' ? d.A : d.B, id);
      // medium-slow growth (the four species): 560 at level 10, 135 at 5, 2035 at 15
      const capped = who === 'cap';
      const strong = { level: capped ? 15 : 10, exp: capped ? 2035 : 560, hp: 200, stat: 300, moves: [[1, 35]], count: 2 };
      const reserve = { level: capped ? 15 : 5, exp: capped ? 2035 : 135, hp: 60, stat: 40, moves: [[1, 35]], slot: 1, count: 2 };
      const lone = who === 'lone';
      await givePokemon(d.A, { ...strong, species: 3, ...(lone ? { count: 1 } : {}) });
      if (!lone) await givePokemon(d.A, { ...reserve, species: 1 });
      await givePokemon(d.B, { ...strong, species: 6 });
      await givePokemon(d.B, { ...reserve, species: 4 });
      const flags = `${await rrFlag(d.A, id)}/${await rrFlag(d.B, id)}`;
      const before = [await party(d.A), await party(d.B)];
      const r = await d.A.lua(`return tostring(coop.pair_battle(${P.a}, ${P.b}))`);
      const left = await d.until(async () => !(await inOverworld(d.A)) && !(await inOverworld(d.B)), { max: 600 });
      await d.step(120);
      const xf = await d.A.lua('return tostring(coop.client.box:u8("XFLAGS"))'); // the master's XFLAGS in the battle (bit 8: XF_SHARE_B)
      let n = 0;
      for (; n < 2500; n++) {
        const oa = await inOverworld(d.A), ob = await inOverworld(d.B);
        if (oa && ob && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') break;
        if (!oa) await d.A.keys(KEY.A);
        if (!ob) await d.B.keys(KEY.A);
        await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
      }
      await d.step(60);
      const after = [await party(d.A), await party(d.B)];
      const oA = await last(d.A), oB = await last(d.B);
      const gain = (p, i) => after[p][i].exp - before[p][i].exp;
      const desc = `flags A/B ${flags}; A's XFLAGS in the battle ${xf}; request ${r}, left ${left}, outcome ${oA}/${oB} (${n} presses); EXP gained: A lead ${gain(0, 0)}, A reserve ${gain(0, 1)}, B lead ${gain(1, 0)}, B reserve ${gain(1, 1)}`;
      if (who === 'cap') {
        t.check('Min Grinding with both shares on: the pair battle is won and no Pokémon at the level cap (15) gains more than 2 EXP per foe',
          r === 'true' && oA === '1' && oB === '1' && [gain(0, 0), gain(0, 1), gain(1, 0), gain(1, 1)].every((g) => g >= 0 && g <= 2 * FOES), desc);
        continue;
      }
      const mine = who === 'A' ? 0 : 1, other = 1 - mine; // 'lone' counts as B's
      t.check(`share on for ${who === 'lone' ? 'B (A holds one Pokémon)' : who} only: the pair battle is won and both leads gain EXP`,
        r === 'true' && oA === '1' && oB === '1' && gain(0, 0) > 0 && gain(1, 0) > 0, desc);
      t.check(`share on for ${who === 'lone' ? 'B (A holds one Pokémon)' : who} only: that player's reserve gains EXP and the partner's does not`,
        gain(mine, 1) > 0 && gain(other, 1) === 0, desc);
    } finally { await d.close(); }
  }
}
