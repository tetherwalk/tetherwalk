// SPDX-License-Identifier: GPL-3.0-or-later

// safari-zone-pair: one enters the Safari Zone alone, the other follows; each pays and is in Safari mode on their own; a wild
// encounter with the partner beside stays a single Safari battle; one leaves while the other stays.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { pos, posStr, warpVia, goTo, givePokemon, giveItem, flag, walk, inOverworld } from '../lib/game.mjs';
import { REC, PLACE, SPECIES, A } from '../lib/addr.mjs';

export const title = 'Safari Zone: each pays and leaves on their own, its wild battles stay single';
export const unlocked = true;

const FRLG = /^(bpr|bpg|rr)/.test(REC.id);
// the entrance map, the tile before the counter's trigger and the way onto it, and FLAG_SYS_SAFARI_MODE
const [GROUP, MAP, X, Y, DIR, SAFARI] = FRLG ? [11, 0, 4, 4, 'UP', 0x800] : [23, 0, 7, 4, 'RIGHT', 0x88C];
const TALL_GRASS = 2, BATTLE_SAFARI = 0x80, BATTLE_DOUBLE = 0x1;

const money = async (e) => Number(await e.lua('return tostring(coop.client.save:money())'));
const safari = async (e) => !!(await flag(e, SAFARI));
const free = async (e) => (await inOverworld(e)) && (await e.lua('return tostring(coop.client:_free_for_pair())')) === 'true';
const where = async (e) => `${posStr(await pos(e))} safari=${await safari(e)} money=${await money(e)}`;
async function press(d, e, key, frames = 4, after = 20) { await e.keys(KEY[key]); await d.step(frames); await e.keys(0); await d.step(after); }
/** A on every box and default yes, until done() holds. */
async function answer(d, e, done, max = 80) {
  for (let i = 0; i < max && !(await done()); i++) await press(d, e, 'A', 4, 40);
  return done();
}
async function enter(d, e) {
  await goTo(e, X, Y);
  await press(d, e, DIR, 16, 40);
  return answer(d, e, async () => (await pos(e)).group !== GROUP && (await free(e)));
}
async function retire(d, e) {
  await press(d, e, 'START', 4, 40); // RETIRE is the first entry in Safari mode
  // the entrance's exit script starts a few frames after the warp: free must still hold after a while
  return answer(d, e, async () => (await pos(e)).group === GROUP && (await free(e)) && (await d.step(120), free(e)));
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    for (const e of [d.A, d.B]) {
      await givePokemon(e, { species: SPECIES.TORCHIC ?? 280, level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]] });
      if (!FRLG) await giveItem(e, 273, 1); // the Pokéblock Case the counter asks for
      await e.lua('return tostring(coop.client.save:set_money(3000))');
      await warpVia(e, GROUP, MAP, X, Y, { key: PLACE.doorKey ?? 'UP', adv: (n) => d.step(n) });
      await d.step(90);
    }
    await goTo(d.B, X - 1, Y + (FRLG ? 1 : 0));
    t.check('A pays and enters alone', await enter(d, d.A), await where(d.A));
    t.check('B stays outside, unpaid and out of Safari mode', !(await safari(d.B)) && (await money(d.B)) === 3000 && (await free(d.B)), await where(d.B));
    t.check('B pays and follows', await enter(d, d.B), await where(d.B));
    t.check('each paid once and each is in Safari mode', (await safari(d.A)) && (await safari(d.B))
      && (await money(d.A)) === 2500 && (await money(d.B)) === 2500, `A ${await where(d.A)} | B ${await where(d.B)}`);

    const grass = (await d.A.lua(`
local F = require("lib.follow")
local c = coop.client
local p = c.save:sb1()
local h = F.header(c.env.mem, c.env.mem.read8(p + 4), c.env.mem.read8(p + 5))
local w, ht = F.map_size(c.env.mem, h)
local function g(x, y) return F.behavior(c.env.mem, h, x, y) == ${TALL_GRASS} end
local px, py, best, bd = c.env.mem.read16(p), c.env.mem.read16(p + 2), "", 1e9
for y = 0, ht - 1 do for x = 0, w - 2 do
  local d = math.abs(x - px) + math.abs(y - py)
  if d < bd and g(x, y) and g(x + 1, y) then best, bd = x .. "," .. y, d end
end end
return best`)).split(',').map(Number);
    let battle = false;
    await goTo(d.A, grass[0], grass[1], { maxSteps: 80 }).catch(() => {});
    await goTo(d.B, (await pos(d.A)).x, (await pos(d.A)).y + 1, { maxSteps: 80 }).catch(() => {});
    for (let i = 0; i < 80 && !battle; i++) {
      if (await inOverworld(d.A)) await walk(d.A, i % 2 ? 'LEFT' : 'RIGHT', 1).catch(() => {});
      await d.step(10);
      battle = !(await inOverworld(d.A));
    }
    await d.step(600);
    const type = await d.A.r32(A.gBattleTypeFlags);
    t.check('A meets a wild Pokemon: a Safari battle', battle && (type & BATTLE_SAFARI) !== 0 && (type & BATTLE_DOUBLE) === 0, `battle=${battle} type=0x${type.toString(16)} grass ${grass}`);
    t.check('B is not pulled into it', (await free(d.B)) && (await safari(d.B)), await where(d.B));
    // RUN is the bottom right of the Safari menu
    for (let i = 0; i < 60 && !(await inOverworld(d.A)); i++) {
      await press(d, d.A, 'B'); await press(d, d.A, 'DOWN'); await press(d, d.A, 'RIGHT'); await press(d, d.A, 'A', 4, 60);
    }
    await d.step(120);
    t.check('A is back on the grass', await free(d.A), await where(d.A));

    t.check('A retires to the entrance', await retire(d, d.A), await where(d.A));
    t.check('A is out, B is still in', !(await safari(d.A)) && (await safari(d.B)) && (await free(d.B)), `A ${await where(d.A)} | B ${await where(d.B)}`);
    t.check('B retires too', await retire(d, d.B), await where(d.B));
    t.check('nobody is left in Safari mode or charged twice', !(await safari(d.B)) && (await money(d.A)) === 2500
      && (await money(d.B)) === 2500 && (await free(d.A)) && (await free(d.B)), `free ${await free(d.A)},${await free(d.B)} A ${await where(d.A)} | B ${await where(d.B)}`);
  } finally { await d.close(); }
}
