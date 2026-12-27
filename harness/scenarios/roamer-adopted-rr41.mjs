// SPDX-License-Identifier: GPL-3.0-or-later

// roamer-adopted-rr41: Radical Red's roamers on the real game, for the player who only adopts the story. A releases them with
// the hack's own script (the trigger tiles at Viridian City's west exit); B never runs it and receives var 0x5056.
//  (1) control, B without the fix (lib/roamer.lua as it was: no row for CFRU): B adopts the story and has no roamer at all;
//  (2) the same session with the fix switched back on: a game already under way gets its ten;
//  (3) B's state of (1) loaded by a fresh session: the same, from a save that adopted before the fix;
//  (4) a new B joins A after the release: the story arrives with the join.
// Invented by the bench: the warp to Viridian City and flag 0x827 (the eighth badge) on A, which the script asks for.
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { setFlag, warpVia, pos, posStr } from '../lib/game.mjs';
import { REC } from '../lib/addr.mjs';

export const title = "roamer: Radical Red's roamers also reach the player who adopted the story";
export const unlocked = true;
export const skip = () => (REC.id === 'rr41' ? null : "Radical Red only (the CFRU engine's roamer records); roamer-pair covers the rest");

const LUA = fileURLToPath(new URL('../../lua', import.meta.url)).replaceAll('\\', '/');
// read with dofile: a require here would cache data.roamers and hand the client a module it might not find by itself
const ROW = `${LUA}/data/rr41/roamers.lua`;
const RELEASED = '407,408,694,695,698,747,748,749,750,1370'; // what script 0x0905B3AE passes to InitRoamer, sorted
const VAR = 0x1056, BADGE8 = 0x827; // var 0x5056 (CFRU's extended array) as an index; the trigger's flag
const TRIGGER = { group: 3, map: 1, x: 2, y: 18 }; // two tiles east of the trigger at (0,18)

// gRoamers as the engine keeps it: the used records as { species, level, hp }
const records = async (e) => (await e.lua(`local c = coop.client local g, m = dofile([==[${ROW}]==]), c.env.mem local t = {}
for i = 0, g.count - 1 do local a = g.records + i * g.size local s = m.read16(a + g.species_at)
  if s ~= 0 then t[#t + 1] = s .. ":" .. m.read8(a + 12) .. ":" .. m.read16(a + 10) end end
return table.concat(t, ",")`)).split(',').filter(Boolean).map((r) => r.split(':').map(Number));
const show = (r) => (r.length ? r.map((x) => `${x[0]}/L${x[1]}/hp${x[2]}`).join(' ') : 'no records');
const ten = (r) => r.length === 10 && r.map((x) => x[0]).sort((a, b) => a - b).join() === RELEASED
  && r.every((x) => x[1] === 80 && x[2] > 0);

// mGBA's require looks beside the last script file it loaded. The app loads only coop_main.lua; the bench loads a file for every
// evaluation, from its own folder, and the client's later requires (data.roamers) would miss. This puts lua/ back.
const asApp = (d) => Promise.all([d.A, d.B].map((e) => e.lua(`package.path = [==[${LUA}/?.lua;]==] .. package.path return "ok"`)));

const story = async (e) => Number(await e.lua(`return tostring(coop.client.save:var(${VAR}))`));
const free = async (e) => (await e.lua('return tostring(coop.client:_free_for_pair())')) === 'true';
// how many InitRoamer commands this game's client has sent, and whether it finds its roamer row from its own frame callback
const count = (e) => e.lua(`local c = coop.client local f = c._stub_roamer_command c.roamer_sent = 0
c._stub_roamer_command = function(self)
  self.roamer_row = require("lib.roamer").game(require("data.symbols").const) ~= nil
  local r = f(self) if r then self.roamer_sent = self.roamer_sent + 1 end return r end return "ok"`);
const row = async (e) => (await e.lua('return tostring(coop.client.roamer_row)')) === 'true';
const sent = async (e) => Number(await e.lua('return tostring(coop.client.roamer_sent)'));
// the module as it was before the fix: CFRU has no row, so the client asks for nothing
const unfix = (e) => e.lua(`local r = require("lib.roamer") r.fixed = r.game
r.game = function(K) if K.CFRU_EXT_FLAGS then return nil end return r.fixed(K) end return "ok"`);
const refix = (e) => e.lua('local r = require("lib.roamer") r.game = r.fixed return "ok"');

// The hack's own release: A walks onto the trigger tile and reads the scene to its end
async function release(d) {
  await d.A.keys(KEY.LEFT);
  await d.until(async () => (await pos(d.A)).x === 0, { max: 180 }); // released as the last step starts
  await d.A.keys(0);
  await d.step(30);
  for (let i = 0; i < 300 && !((await story(d.A)) === 1 && (await free(d.A))); i++) {
    await d.A.keys(KEY.A);
    await d.step(6);
    await d.A.keys(0);
    await d.step(18);
  }
}

async function both(t, d, what, ownSent) {
  await d.until(async () => (await records(d.B)).length === 10, { max: 2400 });
  await d.step(180);
  const [a, b] = [await records(d.A), await records(d.B)];
  t.check(`${what}: both games hold their own ten, level 80, with HP`, ten(a) && ten(b), `A ${show(a)} | B ${show(b)}`);
  t.check(`${what}: the running client finds the roamer row`, (await row(d.A)) && (await row(d.B)), `A ${await row(d.A)} B ${await row(d.B)}`);
  const n = [await sent(d.A), await sent(d.B)];
  t.check(`${what}: B's came from its client, A's from the game's script`, n[0] === 0 && n[1] === ownSent, `InitRoamer sent: A ${n[0]}, B ${n[1]}`);
  t.check(`${what}: both are free afterwards`, (await free(d.A)) && (await free(d.B)), `A ${posStr(await pos(d.A))} B ${posStr(await pos(d.B))}`);
}

export default async function (t, states) {
  let d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const saved = {};
  try {
    await asApp(d);
    await warpVia(d.A, TRIGGER.group, TRIGGER.map, TRIGGER.x, TRIGGER.y, { adv: (n) => d.step(n) });
    await setFlag(d.A, BADGE8);
    await Promise.all([count(d.A), count(d.B), unfix(d.B)]);
    const none = [await records(d.A), await records(d.B)];
    t.check('before the release neither has a roamer', none[0].length === 0 && none[1].length === 0 && (await story(d.A)) === 0,
      `A ${show(none[0])} | B ${show(none[1])}`);
    await release(d); // before connecting: with a partner on another map, the lock-step holds A short of the trigger
    const a = await records(d.A);
    t.check("the game's own script released ten in A", (await story(d.A)) === 1 && ten(a), `var ${await story(d.A)}, A ${show(a)}, at ${posStr(await pos(d.A))}`);
    await d.connect();
    await d.step(1500);
    const b = await records(d.B);
    t.check('control, without the fix: B adopted the story and has no roamer', (await story(d.B)) === 1 && b.length === 0,
      `B var ${await story(d.B)}, ${show(b)}`);
    saved.A = join(d.A.dir, 'roamer-released.ss0');
    saved.B = join(d.B.dir, 'roamer-adopted.ss0');
    await d.A.save(saved.A);
    await d.B.save(saved.B);
    await refix(d.B);
    await both(t, d, 'under way, same session', 10);
  } finally { await d.close(); }

  for (const [what, stateB] of [['under way, loaded again', saved.B], ['joining after the release', states.littleroot]]) {
    if (!saved.A) return;
    d = await Duo.start({ stateA: saved.A, stateB });
    try {
      await asApp(d);
      await Promise.all([count(d.A), count(d.B)]);
      const before = await records(d.B);
      t.check(`${what}: B starts with no roamer`, before.length === 0, show(before));
      await d.connect();
      await both(t, d, what, 10);
    } finally { await d.close(); }
  }
}
