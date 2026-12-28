// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-merged-trainers: the trainers of a won 2 vs 2 are not battled a second time in the partner's game. Only the game of the
// player who talked marks them, and its word reaches the partner's with the story write; until it comes (a slow network) nothing is
// marked there (that game cannot know the battle ended well in the other), and a trainer who sees that player waits for the word.
// Here A's story writes are held back, as a slow network would, while B walks the way A walked into the first trainer's sight.
// Invented memory setup: each player's Pokemon (givePokemon), both put back where they stood, a longer wait than the game's 10 s.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, givePokemon, inOverworld, pos } from '../lib/game.mjs';
import { K, PLACE } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = 'the trainers of a won 2 vs 2 wait for the story write in the partner\'s game, and are not battled twice';
export const unlocked = true;

const SIGHT = PLACE.pair.sight?.walk ?? PLACE.trainer.sight;
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
const beaten = async (e, ids) => (await e.lua(`local s = coop.client.save
  return ${ids.map((id) => `s:flag(${K.TRAINER_FLAGS_START + id})`).join(' .. "/" .. ')}`));

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    if (PLACE.pair.sight) { await teleport(d, d.B, ...PLACE.pair.sight.b); await teleport(d, d.A, ...PLACE.pair.sight.at); }
    const [S1, , S3] = PLACE.gym?.species ?? [277, 280, 283];
    const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]], slot: 0, count: 1, ...PLACE.pair.strong };
    await givePokemon(d.A, { ...strong, species: S1 });
    await givePokemon(d.B, { ...strong, species: S3 });
    await d.step(30);
    await d.A.lua(`local c = coop.client; local send = c.send; _G.HELD = {}
      c.send = function(self, m, ...) if HELD and m.t == "flags" then HELD[#HELD + 1] = m return true end return send(self, m, ...) end
      _G.LET_GO = function() local h = HELD; HELD = nil; for _, m in ipairs(h) do send(c, m) end return #h end
      return "ok"`);
    const ids = [PLACE.pair.a, PLACE.pair.b], before = await beaten(d.B, ids);
    const from = [await pos(d.A), await pos(d.B)];
    for (const [dir, n] of SIGHT) await d.walk(d.A, dir, n);
    for (let i = 0; i < 60 && (await pairState(d.A)) === 'nil'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    const free = async (e) => (await pairState(e)) === 'nil' && (await inOverworld(e));
    for (let i = 0; i < (PLACE.pair.rounds ?? 900) && !((await free(d.A)) && (await free(d.B))); i++) {
      for (const e of [d.A, d.B]) if (!(await free(e))) await e.keys(KEY.A);
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    const at = await d.B.lua('local r = coop.client.last_pair; return tostring(r and r.outcome)');
    t.check('the 2 vs 2 was won and both are back in the world', at === '1' && (await free(d.A)) && (await free(d.B)), `result ${at}; ${await d.diag()}`);
    // Emerald writes its story a few frames after the map is back: wait for that write to be held, so the marks below cannot be its work
    const writes = () => d.A.lua('return tostring(#HELD)');
    for (let i = 0; i < 40 && (await writes()) === '0'; i++) await d.step(5);
    const here = [await beaten(d.A, ids), await beaten(d.B, ids)], held = await writes();
    t.check('beaten in the game of the player who talked; nothing marked in the other with the story write held back',
      before === '0/0' && here[0] === '1/1' && here[1] === '0/0' && Number(held) > 0,
      `before B ${before}; after A ${here[0]}, B ${here[1]}; writes held ${held}`);

    const at0 = (p) => [p.group, p.map, p.x, p.y];
    await teleport(d, d.A, ...at0(from[1])); await teleport(d, d.B, ...at0(from[0]));
    await d.B.lua('local c = coop.client; if c.won_wait then c.won_wait.till = c.frame + 3600 end return "ok"');
    const logs = d.B.logs.length;
    for (const [dir, n] of SIGHT) await d.walk(d.B, dir, n);
    const asked = async () => (await d.B.lua('return tostring(coop.client.box:u8("PB_REQ"))')) === '1';
    let waits = false;
    for (let i = 0; i < 80 && !(waits = await asked()) && (await pairState(d.B)) === 'nil'; i++) { await d.B.press(KEY.A, 4, 4); await d.step(14); }
    await d.step(120);
    const battles = () => d.B.logs.slice(logs).filter((l) => /trainer battle \d+: (pair battle|the original)/.test(l));
    t.check('the trainer sees B, and waits for the word of A\'s game', waits && (await asked()) && (await free(d.B)) && !battles().length,
      `asked ${waits}, state ${await pairState(d.B)}; ${battles().join(' | ')}; ${await d.diag()}`);

    await d.A.lua('return tostring(LET_GO())');
    const quiet = async () => (await free(d.B)) && (await d.B.r8(A.sGlobalScriptContextStatus)) === 2 && (await d.B.r8(A.sLockFieldControls)) === 0;
    const ended = await d.until(quiet, { max: 600 });
    await d.step(60);
    t.check('the word comes: both beaten in both games, B walks on and no second battle was fought',
      ended >= 0 && (await quiet()) && !battles().length && (await beaten(d.A, ids)) === '1/1' && (await beaten(d.B, ids)) === '1/1',
      `B free after ${ended}; A ${await beaten(d.A, ids)}, B ${await beaten(d.B, ids)}; ${battles().join(' | ')}`);
  } finally { await d.close(); }
}
