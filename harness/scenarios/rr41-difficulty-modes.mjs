// SPDX-License-Identifier: GPL-3.0-or-later

// rr41-difficulty-modes: Radical Red's difficulty modes in the pair battle. Radical Red decides a
// trainer's party at build time from flags of CFRU's own flag array (Min Grinding, Easy, Hardcore, Restricted, the restricted player's
// flag; K.RR_FLAG_*). Design A builds both trainers' parties in the master (A), so one mode per run, set the same on both hosts as the
// shared mode chosen at pairing would be: the opposing team must be byte for byte the same on both hosts, the battle must end the same
// on both (a loss counts: Hardcore's team can beat the bench's pair) and both must be free on the overworld after it.
// Invented memory setup: each run sets the mode's flags in CFRU's flag array (PLACE.extFlags) of both hosts after connecting, and
// gives each player one level 50 Pokémon with Pound.
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<"Radical Red v4.1.ups"> COOP_BENCH_UNLOCK=rr41 COOP_LOCAL=.local-rr41 node harness/run.mjs rr41-difficulty-modes
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, inOverworld, givePokemon } from '../lib/game.mjs';
import { rrFlag } from '../lib/boot.mjs';
import { REC, K, PLACE } from '../lib/addr.mjs';

export const title = 'Radical Red: one pair battle per difficulty mode, the same opposing team and outcome on both hosts';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Pokémon Radical Red 4.1 only (COOP_BENCH_UNLOCK=rr41); the active ROM is ${REC.id}`;
  return undefined;
}

// the modes as Radical Red's new-game questions set them
const MODES = [
  ['Normal', []],
  ['Min Grinding', ['RR_FLAG_MIN_GRINDING']],
  ['Easy', ['RR_FLAG_EASY']],
  ['Restricted', ['RR_FLAG_RESTRICTED', 'RR_FLAG_RESTRICT_PLAYER']],
  ['Restrict player only', ['RR_FLAG_RESTRICT_PLAYER']],
  ['Hardcore', ['RR_FLAG_HARDCORE', 'RR_FLAG_MIN_GRINDING', 'RR_FLAG_RESTRICT_PLAYER']],
];
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
const last = (e) => e.lua('local r = coop.client.last_pair; return r and string.format("%d", r.outcome) or "nil"');
const setFlag = async (e, id) => { const at = PLACE.extFlags + ((id - 0x900) >> 3); await e.w8(at, (await e.r8(at)) | (1 << (id & 7))); };
const levels = (b) => [0, 1, 2, 3, 4, 5].map((i) => b[i * 100 + 84]).join(' ');
const species = (b) => [0, 1, 2, 3, 4, 5].map((i) => b.readUInt16LE(i * 100 + 32)).join(' ');

export default async function (t, states) {
  const P = PLACE.pair;
  const seen = [];
  for (const [mode, names] of MODES) {
    const ids = names.map((n) => K[n]);
    if (ids.some((x) => typeof x !== 'number')) { t.check(`${mode}: the mode's flags are known (${names.join(', ')})`, false, ids.join(', ')); continue; }
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      for (const e of [d.A, d.B]) for (const id of ids) await setFlag(e, id);
      const on = async (e) => (await Promise.all(ids.map((id) => rrFlag(e, id)))).every((v) => v === 1);
      const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[1, 35]], ...P.strong };
      await givePokemon(d.A, { ...strong, species: 3 });
      await givePokemon(d.B, { ...strong, species: 6 });
      const r = await d.A.lua(`return tostring(coop.pair_battle(${P.a}, ${P.b}))`);
      const left = await d.until(async () => !(await inOverworld(d.A)) && !(await inOverworld(d.B)), { max: 600 });
      const same = async () => (await d.A.rr(A.gEnemyParty, 600)).equals(await d.B.rr(A.gEnemyParty, 600));
      await d.until(async () => (await d.A.r8(A.gEnemyParty + 84)) > 0 && (await same()), { max: 1200 });
      const eA = await d.A.rr(A.gEnemyParty, 600), eB = await d.B.rr(A.gEnemyParty, 600);
      t.check(`${mode}: the flags are set on both, the pair battle starts and both see the same opposing team`,
        (await on(d.A)) && (await on(d.B)) && r === 'true' && left >= 0 && eA.equals(eB) && eA[84] > 0,
        `request ${r}; species ${species(eA)} / ${species(eB)}; levels ${levels(eA)} / ${levels(eB)}`);
      seen.push(`${mode}: ${species(eA)} L ${levels(eA)}`);
      const free = async (x) => (await inOverworld(x)) && (await x.r8(A.sGlobalScriptContextStatus)) === 2 && (await x.r8(A.sLockFieldControls)) === 0;
      let n = 0;
      for (; n < 2500; n++) {
        const fa = await free(d.A), fb = await free(d.B);
        if (fa && fb && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') break;
        if (!fa) await d.A.keys(KEY.A);
        if (!fb) await d.B.keys(KEY.A);
        await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
      }
      await d.step(60);
      const oA = await last(d.A), oB = await last(d.B), pa = await pos(d.A), pb = await pos(d.B);
      t.check(`${mode}: the battle ends the same on both and both are free on the overworld`,
        oA !== 'nil' && oA === oB && (await free(d.A)) && (await free(d.B)) && pa.group === pb.group && pa.map === pb.map,
        `outcome A ${oA}, B ${oB} (${n} presses); A ${posStr(pa)}, B ${posStr(pb)}`);
    } finally { await d.close(); }
  }
  t.note(`the opposing teams per mode (species, levels): ${seen.join('; ')}`);
}
