// SPDX-License-Identifier: GPL-3.0-or-later

// toxic-debris-pair-battle: Toxic Debris in a pair battle on Radical Red 4.1. CFRU's battle script command
// 0xB0 (the Toxic Debris handler, 0x090A2358) does `pop {pc}` without advancing and without taking its fail pointer when the
// holder's own side already has 2 layers of Toxic Spikes: the script never moves again and the battle freezes. The Radical Red stub's
// `tryspikes_guard` (patches/games/frlg.c) takes the fail pointer in that case and leaves every other case to the game.
// Checks: (1) a damaging hit lands on an opposing Toxic Debris holder whose side has 2 layers; the script pointer never sits on the
// same 0xB0 command for more than STALL frames; (2) fought to the end, both games are
// back in the overworld with the pair closed.
// COOP_N24_NOGUARD=1 puts the game's original 8 bytes back at the handler's entry in both games (the measurement: red at (1)).
// COOP_N24_LAYERS=4 uses 1 layer instead of 2 (the control: green with or without the guard).
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<"Radical Red v4.1.ups"> COOP_LOCAL=.local-n24-toxic-debris node harness/run.mjs toxic-debris-pair-battle
// Invented memory setup: A's level 50 Mudkip and B's Treecko (Growl, Tackle); the opponents only with Growl and ability 202 (Toxic
// Debris); the opponents' side with Toxic Spikes in its side timers; A uses Tackle, B uses Growl.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, inOverworld, giveOwn } from '../lib/game.mjs';
import { REC, SPECIES } from '../lib/addr.mjs';
import { startBattle, strong, enemyMoves, waitTurn, chooseMove, fightToEnd, last, party, pairState, turnSelect, GROWL, TACKLE } from './pair-battle-switches.mjs';

export const title = 'Toxic Debris with 2 layers of Toxic Spikes on the holder\'s side in a pair battle: the battle script moves on and the battle ends in both games';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return 'needs Radical Red 4.1 (CFRU Toxic Debris command 0xB0)';
  return undefined;
}

const CURR_INSTR = 0x02023D74, SIDE_STATUS = 0x02023DDE, SIDE_TIMERS = 0x02023DE4, ABILITY = 0x20, TOXIC_DEBRIS = 202;
const HANDLER = 0x090A2358, ORIGINAL = [0xf8, 0xb5, 0x93, 0x4d, 0x93, 0x4b, 0x28, 0x78];
const STALL = 1200;
const LAYERS = Number(process.env.COOP_N24_LAYERS ?? 8); // byte 10 of the side's timers: layers in bits 2-3 (8 = 2 layers)
const { MUDKIP, TREECKO } = SPECIES;

const probeLua = () => `
if not p424 then
  p424 = {}
  callbacks:add("frame", function()
    if not p424.on then return end
    local ptr = emu:read32(${CURR_INSTR})
    if ptr == p424.last then p424.run = p424.run + 1 else p424.last, p424.run = ptr, 0 end
    if ptr >= 0x08000000 and emu:read8(ptr) == 0xB0 then
      p424.seen = p424.seen + 1
      if p424.run > p424.max then p424.max = p424.run end
    end
  end)
end
p424.on, p424.last, p424.run, p424.max, p424.seen = false, 0, 0, 0, 0
return "ok"`;

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mv = [[GROWL, 40], [TACKLE, 35]];
    await giveOwn(d.A, strong(MUDKIP, mv));
    await giveOwn(d.B, strong(TREECKO, mv));
    t.note(`invented setup: level 50 Mudkip / Treecko; opponents with Toxic Debris and the Toxic Spikes byte at ${LAYERS.toString(16)}; guard ${process.env.COOP_N24_NOGUARD ? 'OFF' : 'on'}`);
    if (process.env.COOP_N24_NOGUARD)
      for (const e of [d.A, d.B])
        await e.lua(`for i, b in ipairs({${ORIGINAL.join(',')}}) do emu.memory.cart0:write8(${HANDLER - 0x08000000} + i - 1, b) end; return "ok"`);
    await d.A.lua(probeLua());
    await startBattle(d);
    await waitTurn(d);
    await enemyMoves(d, GROWL);
    for (const b of [1, 3]) await d.A.w16(A.gBattleMons + b * BM.bytes + ABILITY, TOXIC_DEBRIS);
    await d.A.w8(SIDE_TIMERS + 11 + 10, LAYERS);
    await d.A.w16(SIDE_STATUS + 2, (await d.A.r16(SIDE_STATUS + 2)) | 0x10);
    await d.A.lua('toxic-debris-pair-battle.on = true; return "ok"');
    await chooseMove(d, d.A, 0, 1); // Tackle
    await chooseMove(d, d.B, 2, 0); // Growl
    const back = await waitTurn(d, { fresh: true, max: 3000 });
    const [max, seen] = (await d.A.lua('return string.format("%d %d", p424.max, p424.seen)')).split(' ').map(Number);
    t.check(`(1) the Toxic Debris command ran (${seen} frames) and the script never sat on it for ${STALL} frames`,
      seen > 0 && max < STALL,
      `command frames ${seen}, longest stay ${max} (the turn is back: ${back}; the strong team may end the battle in one hit)`);
    await d.A.lua('toxic-debris-pair-battle.on = false; return "ok"');
    const n = await fightToEnd(d, { max: 3000 });
    const owA = await inOverworld(d.A), owB = await inOverworld(d.B), sA = await pairState(d.A), sB = await pairState(d.B);
    t.check('(2) both back in the overworld with the pair closed', owA && owB && sA === 'nil' && sB === 'nil',
      `overworld A ${owA}, B ${owB}; pair A ${sA}, B ${sB} (${n} presses)`);
  } finally { await d.close(); }
}
