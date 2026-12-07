// SPDX-License-Identifier: GPL-3.0-or-later

// Profile of one wild 2v2 turn: where the frames of each controller command go, with and without a simulated network.
//   node harness/profile.mjs                    without a network
//   COOP_NET=80/30 node harness/profile.mjs     with a network (COOP_NET_SEED, COOP_NET_STALL as in the bench)
// The same turn as wild-pair-battle (1), with both wild Pokémon also holding Growl in their 4 slots (on the master): the turn is always the
// same (4 Growls) and can be compared between networks. Every frame, in both games, a counter in Lua
// classifies gBattleControllerExecFlags (bits 28-31: the command has not come back over the cable yet; 0-3/4-7: each
// player's controller) and the cable's input queue. It prints the breakdown and, per command, how long A waited for B's "finished".
import { Duo } from './lib/duo.mjs';
import { A, givePokemon } from './lib/game.mjs';
import { MAILBOX } from './lib/addr.mjs';
import { ensureStates } from './lib/boot.mjs';
import { chooseMove, waitTurn, turnSelect, strong, GROWL, TACKLE } from './scenarios/pair-battle-switches.mjs';
import { bothToRoute101, encounter } from './scenarios/wild-pair-battle.mjs';

const PROF = `
PROF = PROF or {}
local P = PROF
P.on, P.c, P.cmds, P.prev, P.frames = false, {}, {}, 0, 0
local MB, FL = ${MAILBOX}, ${A.gBattleControllerExecFlags}
local function inc(k) P.c[k] = (P.c[k] or 0) + 1 end
if not P.cb then P.cb = callbacks:add("frame", function()
  if not P.on then return end
  local f, prev = emu:read32(FL), P.prev
  P.frames = P.frames + 1
  local me = emu:read8(MB + 0x35) & 1
  for b = 0, 3 do
    if f & (1 << (28 + b)) ~= 0 and prev & (1 << (28 + b)) == 0 then
      P.cmds[#P.cmds + 1] = { b = b, t0 = P.frames, cmd = -1 }
    end
    for i = #P.cmds, 1, -1 do
      local c = P.cmds[i]
      if c.b == b then
        if not c.te and f & (1 << (28 + b)) == 0 then c.te = P.frames; c.cmd = emu:read8(${A.gBattleBufferA} + b * 0x200) end
        if c.te and not c.t1 and f & (1 << b) == 0 then c.t1 = P.frames end
        if c.te and not c.t2 and f & (1 << (b + 4)) == 0 then c.t2 = P.frames end
        break
      end
    end
  end
  P.prev = f
  local own, other = (f >> (4 * me)) & 0xF, (f >> (4 * (1 - me))) & 0xF
  if f & 0xF0000000 ~= 0 then inc("command not back over the cable")
  elseif own ~= 0 then inc("own controller")
  elseif other ~= 0 then inc("waiting for the other game")
  else inc("no command in progress") end
  local ih, it = emu:read8(MB + 0x38), emu:read8(MB + 0x39)
  if ih ~= it then
    inc("input queue not empty")
    if emu:read16(MB + 0x260 + (it % 32) * 16) == 0xBBBB and emu:read8(${A.gBlockReceivedStatus} + 1 - me) ~= 0 then inc("block held back (0xBBBB)") end
  end
  if #coop.client.pair.inbox > 0 then inc("Lua inbox not empty") end
end) end
return "ok"`;

const DUMP = `local P = PROF; local out = {}
for k, v in pairs(P.c) do out[#out + 1] = k .. "=" .. v end
local cs = {}
for _, c in ipairs(P.cmds) do cs[#cs + 1] = string.format("%d:%d:%d:%d:%d:%d", c.b, c.cmd, c.t0, c.te or -1, c.t1 or -1, c.t2 or -1) end
return P.frames .. "|" .. table.concat(out, ";") .. "|" .. table.concat(cs, ",")`;

const TREECKO = 277, TORCHIC = 280, MUDKIP = 283, SWAMPERT = 285, GROVYLE = 278, COMBUSKEN = 281, MARSHTOMP = 284;
const mv = [[GROWL, 40], [TACKLE, 35]];
const states = await ensureStates();
const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
try {
  await d.connect();
  await givePokemon(d.A, strong(TREECKO, mv, { slot: 0, count: 4 }));
  await givePokemon(d.A, strong(TORCHIC, mv, { slot: 1, count: 4, hp: 0 }));
  await givePokemon(d.A, strong(MUDKIP, mv, { slot: 2, count: 4 }));
  await givePokemon(d.A, strong(SWAMPERT, mv, { slot: 3, count: 4 }));
  await givePokemon(d.B, strong(GROVYLE, mv, { slot: 0, count: 3 }));
  await givePokemon(d.B, strong(COMBUSKEN, mv, { slot: 1, count: 3 }));
  await givePokemon(d.B, strong(MARSHTOMP, mv, { slot: 2, count: 3 }));
  await bothToRoute101(d);
  if ((await encounter(d, d.A)) < 0 || !(await waitTurn(d, { max: 3 * 3600 }))) throw new Error('the battle does not start: ' + await d.diag());
  // both wild Pokémon, Growl in the 4 slots (gBattleMons: moves +0x0C, PP +0x24): whatever the AI picks is Growl
  for (const b of [1, 3]) { const bm = A.gBattleMons + b * 0x58; for (const o of [0x0c, 0x10]) await d.A.w32(bm + o, GROWL * 0x10001); await d.A.w32(bm + 0x24, 0x14141414); }
  for (const e of [d.A, d.B]) await e.lua(PROF);
  await chooseMove(d, d.A, 0, 0);
  await d.until(async () => ((await d.B.r32(A.gBattleControllerExecFlags)) & 0x40) !== 0, { max: 3600 });
  await chooseMove(d, d.B, 2, 0);
  await d.until(async () => !(await turnSelect(d)), { max: 3600 });
  const f0 = d.A.frame;
  for (const e of [d.A, d.B]) await e.lua('PROF.on = true')
  const back = await d.until(() => turnSelect(d), { max: 3 * 3600 });
  for (const e of [d.A, d.B]) await e.lua('PROF.on = false');
  const frames = d.A.frame - f0;
  // and until B also has their menu (their battler 2 controller with the action choice): the turn for both
  await d.until(async () => ((await d.B.r32(A.gBattleControllerExecFlags)) & 0x40) !== 0, { max: 3600 });
  const both = d.A.frame - f0;
  console.log(`turn: ${frames} frames = ${(frames / 59.73).toFixed(1)} s of game${back < 0 ? ' (DID NOT FINISH)' : ''}; with B's menu: ${both} = ${(both / 59.73).toFixed(1)} s`);
  for (const e of [d.A, d.B]) {
    const [n, cats, cmds] = (await e.lua(DUMP)).split('|');
    console.log(`${e.name}: ${n} frames: ${cats.split(';').sort().join(', ')}`);
    if (e !== d.A) continue;
    const list = cmds ? cmds.split(',').map((s) => s.split(':').map(Number)) : [];
    let waitB = 0, echo = 0;
    const rows = list.map(([b, cmd, t0, te, t1, t2]) => {
      const own = t1 - te, extra = Math.max(0, t2 - t1);
      waitB += extra; if (te >= 0) echo += te - t0;
      return `${b}/${cmd}: echo ${te - t0}, own ${own}, waiting for B ${extra}`;
    });
    console.log(`A: ${list.length} commands; echo over the cable ${echo} frames in total; waiting for B after finishing its own ${waitB}`);
    if (process.env.COOP_PROFILE_DETAIL) console.log(rows.join('\n'));
  }
} finally { await d.close(); }
