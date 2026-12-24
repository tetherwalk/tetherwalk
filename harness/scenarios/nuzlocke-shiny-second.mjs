// SPDX-License-Identifier: GPL-3.0-or-later

// nuzlocke-shiny-second: the first-encounter rule on, one game, no room. The first wild Pokémon of the area is run from (the area is
// spent), the second cannot be caught, the third is a shiny and can: a Master Ball catches it. Invented setup: the shiny is made
// by giving the wild Pokémon, as it is created, an OT id equal to its personality (its data stays the same, now unencrypted).
import { Duo } from '../lib/duo.mjs';
import { A as SYM, givePokemon, inOverworld, walkIntoBattle, runFromBattle, warpVia, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { PLACE, FAMILY } from '../lib/addr.mjs';
import { route101Done } from './wild-pair-battle.mjs';
import { balls, armBall, menuOf, throwBall } from './wild-pair-catch-one-rule.mjs';

export const title = 'first encounter rule: a shiny in a used area can be caught';
export const unlocked = true;

const SHINY = `local c, S, mon = coop.client, require("data.symbols").addr, require("lib.mon")
  _shiny = false
  callbacks:add("frame", function()
    local m = c.env.mem
    if not _shiny or m.read32(S.gMain + 4) == (S.BattleMainCB2 | 1) then return end
    local raw = m.readRange(S.gEnemyParty, mon.BYTES or 100)
    if not mon.valid(raw) then return end
    local pid, ot = m.read32(S.gEnemyParty), m.read32(S.gEnemyParty + 4)
    if pid == ot then return end
    if (require("data.symbols").const.MON_PLAIN or 0) == 0 then -- CFRU keeps the data unencrypted
      for k = 32, 76, 4 do m.write32(S.gEnemyParty + k, m.read32(S.gEnemyParty + k) ~ (pid ~ ot)) end
    end
    m.write32(S.gEnemyParty + 4, pid)
  end) return "ok"`;

export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    const { A } = d;
    await d.connect(); // the rules run in a room; B stays in Littleroot, so A's wild battles are its own
    await givePokemon(A, { species: FAMILY === 'frlg' ? 1 : 277, level: 100, exp: 1059860, hp: 300, stat: 300, moves: [[45, 40]] });
    await balls(A, 1);
    await armBall(d);
    await A.lua('coop.client:set_rule("first_encounter", true) coop.client:set_rule("shiny_clause", true) return "ok"');
    for (const e of d.all) await route101Done(e);
    await warpVia(A, PLACE.grass.group, PLACE.grass.map, PLACE.grass.x, PLACE.grass.y, { adv: (n) => d.step(n) });
    await d.step(60);
    await A.lua(SHINY);
    const look = async () => JSON.parse(await A.lua(`local c, S, mon = coop.client, require("data.symbols").addr, require("lib.mon")
      local raw = c.env.mem.readRange(S.gEnemyParty, mon.BYTES or 100)
      return require("lib.json").encode({ shiny = mon.shiny(raw) and true or false, nc = c.challenge.no_catch and true or false, fe = c:_rules().first_encounter, ball = c.challenge:_has_ball(), flags = c.env.mem.read32(S.gBattleTypeFlags),
        seen = require("lib.challenge").area_seen(c.challenge.save, c.env.mem.read8(S.gMapHeader + 0x14)), battle = c.challenge.battle == true, cb2 = c.env.mem.read32(S.gMain + 4) == (S.BattleMainCB2 | 1), ingame = c.ingame == true, wait = c.challenge.wait, off = require("lib.challenge").OFF, ow = c.save:overworld(), sec = c.env.mem.read8(S.gMapHeader + 0x14) })`));
    const wild = async () => {
      const ok = await walkIntoBattle(A);
      // the menu function of the battle before is still in memory: wait for this battle's own screen, then for its menu
      await d.until(async () => ((await A.r32(SYM.gMain + 4)) & ~1) === SYM.BattleMainCB2, { max: 3600 });
      await d.step(600);
      await d.until(() => menuOf(A, 0), { max: 3600 });
      await d.step(30);
      return { ok, ...(await look()) };
    };
    const one = await wild();
    t.check('the first wild Pokémon of the area: not shiny, can be caught', one.ok && !one.shiny && !one.nc, JSON.stringify(one));
    await runFromBattle(A);
    await d.step(60);
    const two = await wild();
    t.check('the second one cannot be caught: the area is used', two.ok && !two.shiny && two.nc, JSON.stringify(two));
    await runFromBattle(A);
    await d.step(60);
    await A.lua('_shiny = true return "ok"');
    const three = await wild();
    t.check('a shiny one can be caught', three.ok && three.shiny && !three.nc, JSON.stringify(three));
    const have = await A.r8(PLAYER_PARTY_COUNT);
    // one key right and one A before the throw: without them the throw never opened the bag here (cause not proved)
    await A.press(16, 4, 4); await d.step(30);
    await A.press(1, 4, 4); await d.step(60);
    const threw = await throwBall(d, A, 0);
    // B: passes the texts and the Pokédex page, and answers "no" to the nickname
    let i = 0;
    for (; i < 600 && !((await inOverworld(A)) && (await A.r8(SYM.sLockFieldControls)) === 0); i++) { await A.press(2, 4, 4); await d.step(14); }
    await d.step(60);
    const now = await A.r8(PLAYER_PARTY_COUNT);
    t.check('the Master Ball catches it: it is in the party', threw && now === have + 1, `threw ${threw}; party ${have} -> ${now}; balls ${await balls(A)}; presses ${i}; outcome ${await A.r8(SYM.gBattleOutcome)}`);
  } finally { await d.close(); }
}
