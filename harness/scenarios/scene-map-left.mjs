// SPDX-License-Identifier: GPL-3.0-or-later

// scene-map-left: a map loads under a shared scene that was asked for and has not started yet. The request belongs to the map
// left: it ends in both games. Kept, the asker held still for ever on the new map, and a partner who was ready ran the old map's
// scene there, on a page that waited for a press nobody could give.
// Invented setup: the scene's var written in both games, the map loaded by a script of the test's, and the "go" held back by the test
// (in the game: a slow network while a warp whose script has ended fades out).
import { Duo } from '../lib/duo.mjs';
import { A, pos, posStr, setVar } from '../lib/game.mjs';
import { FAMILY } from '../lib/addr.mjs';
import { VAR_LITTLEROOT_TOWN_STATE } from '../lib/boot.mjs';
import { walks } from './duel-reset.mjs';

export const title = 'a map loaded under a shared scene not started yet: the request ends in both games, both walk';
export const skip = () => (FAMILY === 'frlg' ? 'Littleroot Town\'s one-time trigger is Emerald\'s' : undefined);

const OLDALE = [0, 10, 9, 9];
const route = async (d, who, steps) => { for (const [dir, n] of steps) await d.walk(who, dir, n); };
const running = async (e) => (await e.r8(A.sGlobalScriptContextStatus)) !== 2;
const held = async (e) => (await running(e)) || (await e.r8(A.sLockFieldControls)) !== 0;
const requests = (e) => e.lua('local c = coop.client; return (c.ls_out and "out" or "-") .. " " .. (c.ls_in and (c.ls_in.state or "asked") or "-")');
// a script that ends right after its `warp`, started under the request: the bench lets the controls go for the instant the stub
// takes to start it
async function load(d, e) {
  const [g, m, x, y] = OLDALE;
  await e.lua(`local c, mb = coop.client, require("lib.mailbox"); local base = mb.ADDR + mb.OFF.FOLLOW
    local b = string.pack("<BBBBI2I2B", 0x39, ${g}, ${m}, 0xFF, ${x}, ${y}, 0x02)
    for k = 1, #b do c.env.mem.write8(base + k - 1, b:byte(k)) end
    c._hold_controls = function() end
    c.env.mem.write8(${A.sLockFieldControls}, 0)
    c.box:send({ cmd = mb.CMD.SCENE, go = base }) return "ok"`);
  await d.step(4);
  await e.lua('coop.client._hold_controls = nil return "ok"');
  await d.until(async () => { const p = await pos(e); return p.group === g && p.map === m; }, { max: 400, step: 2 });
}

export default async function (t, states) {
  for (const who of ['asker', 'follower']) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect(); await d.step(30);
      const { A: a, B: b } = d;
      for (const e of [a, b]) await setVar(e, VAR_LITTLEROOT_TOWN_STATE, 1);
      if (who === 'asker') await a.lua('coop.client:set_rule("story_follow", "ask")'); // B is asked and does not answer
      else await a.lua(`local c = coop.client; local send = c.send
        c.send = function(self, m) if m.t == "zg" then HELD_GO = function() c.send = nil; send(c, m) end; return end; return send(self, m) end`);
      await route(d, a, [['DOWN', 1], ['RIGHT', 7], ['UP', 8]]);
      await route(d, b, [['DOWN', 1], ['RIGHT', 7], ['UP', 5]]);
      await d.step(60);
      await d.walk(a, 'UP', 1);
      const want = who === 'asker' ? 'asked' : 'ready';
      const got = await d.until(async () => (await requests(b)).endsWith(want)
        && (who === 'asker' || (await a.lua('return tostring(HELD_GO ~= nil)')) === 'true'), { max: 900, step: 2 });
      t.check(`${who}: the request stands`, got >= 0, `A ${await requests(a)}; B ${await requests(b)}`);
      const e = who === 'asker' ? a : b, from = e.logs.length;
      await load(d, e);
      if (who === 'follower') await a.lua('HELD_GO() return "ok"');
      await d.step(400);
      const p = await pos(e);
      t.check(`${who}: the other map is there, and no request is left`,
        p.group === OLDALE[0] && p.map === OLDALE[1] && (await requests(e)) === '- -', `${posStr(p)}; A ${await requests(a)}; B ${await requests(b)}`);
      const began = e.logs.slice(from).filter((l) => /starts in both games/.test(l));
      t.check(`${who}: the scene of the map left does not start on this one`, began.length === 0, began.join(' / ') || 'none');
      t.check(`${who}: no scene runs and nothing holds the player who left`, !(await held(e)), `held ${await held(e)}`);
      t.check(`${who}: that player walks`, await walks(d, e), posStr(await pos(e)));
    } finally { await d.close(); }
  }
}
