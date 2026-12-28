// SPDX-License-Identifier: GPL-3.0-or-later

// warehouse-admins: the Five Island warehouse, Together. Beating the first admin must not beat the second one along: his own script sends
// the Rockets away and writes the story (flag 0x2D5). Then the save an earlier version left with him beaten and the Rockets still there:
// he counts as not beaten again, so talking to him battles and the Rockets leave in both games.
// Invented memory setup: both warped inside, one strong Pokemon each.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, giveOwn, setFlag, inOverworld, flag, varGet } from '../lib/game.mjs';
import { K, REC } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = 'Five Island warehouse: the second admin is fought for himself and the Rockets leave in both games';
export const unlocked = true;
export const skip = () => (/^(bp[rg]|rr41)/.test(REC.id) ? undefined : `Kanto only: the active ROM is ${REC.id}`);

const MAP = [1, 114], FIRST = 543, SECOND = 544;
const GONE = 0x2D5, HIDE = 0x88, SCENE = 0x88; // the Rockets are beaten; their objects are hidden; the map's scene
const BADGES = [0, 1, 2, 3, 4, 5, 6, 7].map((i) => 0x820 + i);

const quiet = async (e) => (await inOverworld(e)) && (await e.lua('return tostring(coop.client.pair.state)')) === 'nil'
  && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
const free = async (e, x, y) => (await e.lua(`local f = require("lib.follow"); local m = coop.client.env.mem
  local w, p = m.read32(f.BACKUP_LAYOUT), m.read32(f.BACKUP_LAYOUT + 8)
  return tostring((m.read16(p + ((${y} + 7) * w + ${x} + 7) * 2) & 0x0C00) == 0)`)) === 'true';

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const both = async (fn) => `${await fn(d.A)} ${await fn(d.B)}`;
  const beaten = (id) => both((e) => flag(e, K.TRAINER_FLAGS_START + id));
  const press = async (list) => { for (const e of list) await e.keys(KEY.A); await d.step(4); for (const e of list) await e.keys(0); };
  const strong = { level: 100, exp: 1250000, hp: 999, stat: 999, moves: [[57, 15], [58, 10], [89, 10]], slot: 0, count: 1 };
  // A talks to whoever stands above; says whether a battle ran, and plays on until both are free
  const talk = async () => {
    await giveOwn(d.A, { ...strong, species: 9 }); await giveOwn(d.B, { ...strong, species: 131 });
    await d.A.press(KEY.UP, 4, 4);
    await d.step(30);
    await press([d.A]);
    let fought = false;
    for (let i = 0, calm = 0; i < 6000 && calm < 8; i++) {
      const busy = [];
      for (const e of [d.A, d.B]) if (!(await quiet(e))) busy.push(e);
      fought ||= (await d.A.lua('return tostring(coop.client.pair.state)')) === 'battle';
      calm = busy.length ? 0 : calm + 1;
      await press(busy); await d.step(6);
    }
    return { fought, over: (await quiet(d.A)) && (await quiet(d.B)) };
  };
  try {
    await d.connect();
    for (const e of [d.A, d.B]) for (const f of BADGES) await setFlag(e, f);
    await d.step(120);

    await teleport(d, d.B, ...MAP, 26, 18);
    await teleport(d, d.A, ...MAP, 27, 17); // the first admin stands at (27,16)
    const one = await talk();
    await d.step(120);
    t.check('the first admin is beaten, and the second one is not along with him', one.fought && one.over && (await beaten(FIRST)) === '1 1' && (await beaten(SECOND)) === '0 0',
      `${JSON.stringify(one)}, first ${await beaten(FIRST)}, second ${await beaten(SECOND)}`);

    // the save of an earlier version: the second admin beaten, the Rockets still there
    for (const e of [d.A, d.B]) await setFlag(e, K.TRAINER_FLAGS_START + SECOND);
    await teleport(d, d.B, ...MAP, 25, 13);
    t.note(`below the second admin: ${await free(d.B, 25, 12)}`);
    await teleport(d, d.A, ...MAP, 25, 12); // he stands at (25,11)
    await d.step(600);
    t.check('a save with him beaten and the Rockets there: he counts as not beaten again', (await beaten(SECOND)) === '0 0' && (await both((e) => flag(e, GONE))) === '0 0',
      `beaten ${await beaten(SECOND)}, 0x2D5 ${await both((e) => flag(e, GONE))}`);
    const two = await talk();
    await d.step(900);
    const now = `0x2D5 ${await both((e) => flag(e, GONE))}, hidden ${await both((e) => flag(e, HIDE))}, scene ${await both((e) => varGet(e, SCENE))}, beaten ${await beaten(SECOND)}`;
    t.check('he battles, and the Rockets leave in both games for good', two.fought && two.over && now === '0x2D5 1 1, hidden 1 1, scene 1 1, beaten 1 1', `${JSON.stringify(two)}, ${now}`);
  } finally { await d.close(); }
}
