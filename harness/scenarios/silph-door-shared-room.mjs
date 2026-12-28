// SPDX-License-Identifier: GPL-3.0-or-later

// silph-door-shared-room: Silph Co. 11F. One player opens the card key door while the partner stands on the same floor; the door opens
// in the partner's game too (the game itself draws it only when the floor is entered). Then the one who opened walks in, meets
// Giovanni, his scene brings the partner in, and afterwards both walk out of the room on foot. Once with each player opening.
// Invented memory setup: both warped to the door with the card key taken and the room's grunts beaten, one strong Pokemon each.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, givePokemon, setFlag, inOverworld, flag, varGet, setVar, pos, posStr } from '../lib/game.mjs';
import { K, REC } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { leashOn } from './leash-radius-stop.mjs';

export const title = 'Silph Co. 11F: the door one player opens is open for the partner too, and both walk out of the room';
export const unlocked = true;
export const skip = () => (/^(bp[rg]|rr41)/.test(REC.id) ? undefined : `Kanto only: the active ROM is ${REC.id}`);

const FLOOR = [1, 57], DOOR = 0x28D, CARD_KEY_TAKEN = 0x192, SCENE = 0x60, GRUNTS = [390, 391];
const solid = (e) => e.lua(`local f = require("lib.follow"); local m = coop.client.env.mem
  local w, p, out = m.read32(f.BACKUP_LAYOUT), m.read32(f.BACKUP_LAYOUT + 8), {}
  for y = 16 + 7, 17 + 7 do for x = 5 + 7, 6 + 7 do out[#out + 1] = (m.read16(p + (y * w + x) * 2) & 0x0C00) ~= 0 and "#" or "." end end
  return table.concat(out)`);
const quiet = async (e) => (await inOverworld(e)) && (await e.lua('return tostring(coop.client.pair.state)')) === 'nil'
  && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
const told = (e, n) => e.logs.slice(n).filter((l) => /lock-step|trainer battle|pair battle|door|rror/i.test(l) && !l.startsWith('@@')).slice(-8).join(' | ');

async function run(t, states, opener) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const first = d[opener], other = opener === 'A' ? d.B : d.A, who = opener === 'A' ? 'B' : 'A';
  const press = async (list) => { for (const e of list) await e.keys(KEY.A); await d.step(4); for (const e of list) await e.keys(0); };
  // presses A in the games that show something until both are free
  const play = async (max) => {
    for (let i = 0, calm = 0; i < max && calm < 8; i++) {
      const busy = [];
      for (const e of [d.A, d.B]) if (!(await quiet(e))) busy.push(e);
      calm = busy.length ? 0 : calm + 1;
      await press(busy); await d.step(6);
    }
    return (await quiet(d.A)) && (await quiet(d.B));
  };
  try {
    await d.connect();
    const strong = { level: 60, exp: 211060, hp: 700, stat: 700, moves: [[57, 15]], slot: 0, count: 1 };
    await givePokemon(d.A, { ...strong, species: 9 });
    await givePokemon(d.B, { ...strong, species: 131 });
    for (const e of [d.A, d.B]) {
      for (const f of [CARD_KEY_TAKEN, ...GRUNTS.map((g) => K.TRAINER_FLAGS_START + g)]) await setFlag(e, f);
      await setVar(e, SCENE, 0);
    }
    await d.step(120);
    await teleport(d, other, ...FLOOR, 6, 18);
    await teleport(d, first, ...FLOOR, 5, 18);
    t.check(`${opener} opens: the door is shut in both games first`, (await solid(first)) === '####' && (await solid(other)) === '####',
      `${await solid(first)} ${await solid(other)}`);

    await first.press(KEY.UP, 4, 4);
    await d.step(20);
    await press([first]);
    await d.step(30);
    await play(200);
    await d.step(240);
    t.check(`${opener} opens the door with the card key, and the flag reaches ${who}`, (await solid(first)) === '....' && (await flag(first, DOOR)) === 1 && (await flag(other, DOOR)) === 1,
      `${await solid(first)}, flags ${await flag(first, DOOR)} ${await flag(other, DOOR)}`);
    t.check(`the door is open in ${who}'s game too, without leaving the floor`, (await solid(other)) === '....' && (await quiet(other)), `${await solid(other)} ${posStr(await pos(other))}`);

    const n = other.logs.length;
    await d.walk(first, 'UP', 3);
    await d.step(60);
    t.check('the pair battle against Giovanni begins', (await (async () => {
      for (let i = 0; i < 300; i++) {
        if ((await first.lua('return tostring(coop.client.pair.state)')) === 'battle' && (await other.lua('return tostring(coop.client.pair.state)')) === 'battle') return true;
        const busy = [];
        for (const e of [d.A, d.B]) if (!(await quiet(e))) busy.push(e);
        await press(busy); await d.step(12);
      }
      return false;
    })()), `${posStr(await pos(first))} ${posStr(await pos(other))}; ${told(other, n)}`);
    const over = await play(6000);
    t.check('the scene ends for both', over && (await varGet(d.A, SCENE)) === 1 && (await varGet(d.B, SCENE)) === 1, `${await varGet(d.A, SCENE)} ${await varGet(d.B, SCENE)}; ${told(other, n)}`);
    t.note(`after the scene: ${opener} ${posStr(await pos(first))}, ${who} ${posStr(await pos(other))}, the door in ${who}'s game ${await solid(other)}`);
    // the one who opened leaves first: the partner's drawing is no wall
    const a = await d.walk(first, 'DOWN', 4);
    t.check(`${opener} walks out of the room`, a.y >= 18, posStr(a));
    const b = await d.walk(other, 'DOWN', 4);
    t.check(`${who} walks out of the room`, b.y >= 18, posStr(b));
    if (b.y < 18) { // shut in: what is left to a person
      await press([other]);
      await d.step(60);
      const says = !(await quiet(other));
      await play(60);
      t.note(`${who} presses A on the door from the inside: ${says ? 'it says something' : 'nothing'}; the door ${await solid(other)}; walks to ${posStr(await d.walk(other, 'DOWN', 4))}`);
      await leashOn(d, 3);
      const ok = await other.lua('return tostring((coop.go_partner()))');
      await d.step(420);
      t.note(`"Go to my partner": ${ok}; ${who} ${posStr(await pos(other))}, ${opener} ${posStr(await pos(first))}, the door ${await solid(other)}`);
    }
  } finally { await d.close(); }
}

export default async function (t, states) {
  for (const o of ['A', 'B']) await run(t, states, o);
}
