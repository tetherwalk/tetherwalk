// SPDX-License-Identifier: GPL-3.0-or-later

// nuzlocke-lesson: the first-encounter rule on, the catching lesson (Emerald: Wally's, from Norman in the Petalburg Gym;
// FireRed: the old man of Viridian City). The lesson is not this player's encounter: the area it happens in is not spent, the
// ball switch stays off, and the party and boxes are as before. One player plays it, free mode on (the partner is elsewhere). Invented setup: the rule set by the client,
// a Master Ball, a Pokémon in the party, the scene's var (FireRed) and a warp to the scene.
import { Duo } from '../lib/duo.mjs';
import { A as SYM, givePokemon, inOverworld, warpVia, setVar, varGet, walk, PLAYER_PARTY, PLAYER_PARTY_COUNT, MON } from '../lib/game.mjs';
import { PLACE, FAMILY, REC } from '../lib/addr.mjs';
import { balls } from './wild-pair-catch-one-rule.mjs';

export const title = 'first encounter rule: the catching lesson spends no area and catches nothing';
export const unlocked = true;

const FR = FAMILY === 'frlg';
// pret: VAR_MAP_SCENE_VIRIDIAN_CITY_OLD_MAN (0x4051: 1 = the lesson waits, 2 = given), VAR_PETALBURG_GYM_STATE (0x4085: 0 = Norman
// not met, 2 = back from the lesson); setVar takes the index from 0x4000
const VAR = FR ? 0x51 : 0x85, DONE = 2;
// where the lesson starts: the tile under the trigger (20,8) in Viridian City; under Norman (moved to (4,107) on entry)
const AT = FR ? { group: 3, map: 1, x: 20, y: 9 } : { group: 8, map: 1, x: 4, y: 108 };

export default async function (t, states) {
  if (REC.id === 'rr41' || !['emerald', 'frlg'].includes(FAMILY)) { t.note(`not applicable: the lesson's scene is not staged on ${REC.id}`); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    const { A } = d;
    await givePokemon(A, { species: FR ? 1 : 277, level: 20, exp: 8000, hp: 60, stat: 40, moves: [[33, 35]] });
    await balls(A, 1);
    await A.lua('coop.client:set_rule("first_encounter", true) coop.client:set_rule("dupes_clause", true) coop.client:set_rule("free_mode", true) return "ok"');
    await setVar(A, VAR, FR ? 1 : 0);
    await warpVia(A, AT.group, AT.map, AT.x, AT.y, { adv: (n) => d.step(n) });
    await d.connect(); // the rules run in a room
    await d.step(300); // the join notices close
    await d.step(60);
    const rule = await A.lua('return tostring(coop.client:_rules().first_encounter)');
    const party = async () => `${await A.r8(PLAYER_PARTY_COUNT)} ${(await A.rr(PLAYER_PARTY, MON.bytes)).toString('hex')}`;
    const before = await party();
    const marks = () => A.lua(`local c, M = coop.client.challenge, require("lib.challenge")
      local n = 0 for s = 0, 255 do if M.area_seen(c.save, s) then n = n + 1 end end return tostring(n)`);
    const seen0 = await marks(), count0 = await balls(A);
    // the lesson's battle, as each frame sees it: its type, its area, and whether the ball switch was ever on
    await A.lua(`local c, S = coop.client, require("data.symbols").addr
      _lesson = { flags = 0, sec = -1, nc = false }
      callbacks:add("frame", function()
        local m = c.env.mem
        if m.read32(S.gMain + 4) == (S.BattleMainCB2 | 1) then
          _lesson.flags, _lesson.sec = m.read32(S.gBattleTypeFlags), m.read8(S.gMapHeader + 0x14)
          if c.challenge.no_catch then _lesson.nc = true end
        end
      end) return "ok"`);
    if (FR) await walk(A, 'UP', 1); else { await A.keys(64); await d.step(4); await A.keys(0); await d.step(16); await A.press(1, 4, 20); }
    for (let i = 0; i < 1500 && !((await varGet(A, VAR)) === DONE && (await inOverworld(A)) && (await A.r8(SYM.sLockFieldControls)) === 0); i++) {
      await A.press(i % 2 ? 2 : 1, 4, 4); await d.step(14);
    }
    await d.step(120);
    if (process.env.LESSON_SHOT) {
      for (const e of d.all) await e.shot(`${process.env.LESSON_SHOT}-${e.name}.png`);
      const { posStr, pos } = await import('../lib/game.mjs');
      t.note(`A ${posStr(await pos(A))} lock ${await A.r8(SYM.sLockFieldControls)}; B ${posStr(await pos(d.B))}`);
      t.note(d.all.map((e) => `${e.name}: ${e.logs.filter((l) => !/__EVAL__|@@coop/.test(l)).slice(-10).join(' | ')}`).join(' || '));
    }
    const s = JSON.parse(await A.lua('return require("lib.json").encode(_lesson)'));
    t.check('the rule is on and the lesson runs to its end', rule === 'true' && (await varGet(A, VAR)) === DONE && (s.flags & 0x200) !== 0,
      `rule ${rule}; var ${await varGet(A, VAR)}; battle flags 0x${s.flags.toString(16)}, area ${s.sec}`);
    t.check('the lesson spends no area', (await marks()) === seen0, `areas used ${seen0} -> ${await marks()}`);
    t.check('the ball switch never goes on and no catch is counted: same party, same balls', !s.nc && (await party()) === before && (await balls(A)) === count0,
      `no_catch ${s.nc}; party unchanged ${(await party()) === before}; balls ${count0} -> ${await balls(A)}`);
  } finally { await d.close(); }
}
