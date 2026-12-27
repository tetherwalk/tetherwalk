// SPDX-License-Identifier: GPL-3.0-or-later

// run-record-challenge: the challenge picked in the app reaches the run record "RUN1" of the real save (+0x0D, read raw from the
// game's memory) and earns its achievement at the game clear, for each player their own.
//   (1) a new game holds no challenge; the one picked before the first battle is written, picking another or none before it too;
//   (2) from the first real battle on, picking another one does not move it;
//   (3) at the game clear each player unlocks the achievement of the challenge their own run began with, and no other challenge's.
// Invented setup: as run-record-hard-badge (the record made again as a new game's, strong Pokémon, the game clear flag set by the bench).
// The call is the one the app sends (Portal.preset_call).
//   COOP_ROM=<base> [COOP_PATCH=<hack>] COOP_BENCH_UNLOCK=<id> COOP_LOCAL=.local-<id> node harness/run.mjs run-record-challenge
import { Duo } from '../lib/duo.mjs';
import { homeBase, inOverworld } from '../lib/game.mjs';
import { startBattle, fightToEnd } from './pair-battle-switches.mjs';
import { ledger, reset, clear, strongOnes } from './run-record-hard-badge.mjs';

export const title = 'the challenge picked in the app is written into the run record of the save and earns its achievement at the game clear';
export const unlocked = true;

const RECORD = 0xC0, PRESET = 0x0D; // lua/lib/runrec.lua
const [NONE, NUZLOCKE, SOUL_LINK, MONOLOCKE] = [0, 1, 3, 6]; // the places in achieve.PRESETS (append-only)
const pick = (e, id) => e.lua(`coop.client:set_preset("${id}") return "ok"`);
const byte = async (e) => e.r8((await homeBase(e)) + RECORD + PRESET);
const bytes = async (d) => [await byte(d.A), await byte(d.B)];
const same = (a, b) => a[0] === b[0] && a[1] === b[1];
const challenges = async (e) => JSON.parse(await e.lua(`local v = coop.client.x.ach and coop.client.x.ach:view()
  local l = {} for _, u in ipairs(v and v.ev or {}) do if u.id:match("^chal_") then l[#l + 1] = u.id end end
  return #l == 0 and "[]" or require("lib.json").encode(l)`));

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    for (const e of [d.A, d.B]) await e.lua('coop.extras({ ac = true }); return "ok"');
    await d.step(60);
    await reset(d);
    await d.step(30);
    t.check('(1) a new game holds no challenge', same(await bytes(d), [NONE, NONE]), `${await bytes(d)}`);
    for (const [a, b, want, what] of [
      ['nuzlocke', '', [NUZLOCKE, NONE], 'only the player who picked one holds it'],
      ['', 'monolocke', [NONE, MONOLOCKE], 'dropping it before the first battle clears it'],
      ['soul_link', 'monolocke', [SOUL_LINK, MONOLOCKE], 'another one picked before the first battle takes its place'],
    ]) {
      await pick(d.A, a); await pick(d.B, b);
      const n = await d.until(async () => same(await bytes(d), want), { max: 120 });
      t.check(`(1) ${what}`, n >= 0, `${n} frames; bytes ${await bytes(d)}, expected ${want}`);
    }

    await strongOnes(d);
    const turn = await startBattle(d);
    const first = await d.until(async () => (await ledger(d.A)).first_battle === true && (await ledger(d.B)).first_battle === true, { max: 600 });
    await pick(d.A, 'nuzlocke'); await pick(d.B, '');
    await fightToEnd(d, { max: 1500 });
    const out = await d.until(async () => (await inOverworld(d.A)) && (await inOverworld(d.B)), { max: 900 });
    await d.step(120);
    t.check('(2) after the first battle, picking another one or none does not move it', turn && first >= 0 && out >= 0 && same(await bytes(d), [SOUL_LINK, MONOLOCKE]),
      `turn ${turn}; first battle ${first}, back ${out} frames; bytes ${await bytes(d)}`);
    t.check('(3) no challenge achievement before the game clear', (await challenges(d.A)).length + (await challenges(d.B)).length === 0);
    await clear(d.A); await clear(d.B);
    const got = await d.until(async () => (await challenges(d.A)).length > 0 && (await challenges(d.B)).length > 0, { max: 900 });
    await d.step(120);
    const [a, b] = [await challenges(d.A), await challenges(d.B)];
    t.check("(3) at the game clear each player earns their own challenge's achievement and no other", got >= 0 && `${a}` === 'chal_soul_link' && `${b}` === 'chal_monolocke',
      `${got} frames; A ${JSON.stringify(a)}, B ${JSON.stringify(b)}; error ${await d.A.lua('return tostring(coop.client.x.ach_err)')}`);
  } finally { await d.close(); }
}
