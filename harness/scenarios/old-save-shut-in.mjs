// SPDX-License-Identifier: GPL-3.0-or-later

// old-save-shut-in: a pair on an older version (COOP_LUA_OLD = its coop_main.lua, up to 0.1.0-alpha.4) beats the Cinnabar gym's room 3
// trainer, who takes the room 4 one along, and saves. Only that .sav goes on, in this build, and it joins a game that never was there:
// the room 4 trainer fights again and the fourth door opens in both games. Then the same mark comes back while the other player reads
// a text: nothing moves until the text is over.
// Invented memory setup: both warped inside with the first two doors open and their trainers beaten, one strong Pokemon each.
import { join } from 'node:path';
import { mkdirSync, rmSync } from 'node:fs';
import { Duo, savedOnDisk } from '../lib/duo.mjs';
import { KEY, LOCAL } from '../lib/emu.mjs';
import { A, giveOwn, setFlag, clearFlag, inOverworld, flag, pos, posStr } from '../lib/game.mjs';
import { K, REC } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { continueAndSettle } from '../lib/continue-bench.mjs';
import { saveFromMenu } from './joint-save.mjs';

export const title = 'A save an older version left shut in the Cinnabar gym goes on in this one, beside a game that was not';
export const unlocked = true;
export const skip = () => (!/^(bp[rg]|rr41)/.test(REC.id) ? `Kanto only: the active ROM is ${REC.id}`
  : process.env.COOP_LUA_OLD ? undefined : 'an older version: set COOP_LUA_OLD to its coop_main.lua');

const GYM = [12, 0], DOOR3 = 0x268, DOOR4 = 0x269, RAMON = 214, DEREK = 179;
const EARLIER = [213, 177, 178].map((id) => K.TRAINER_FLAGS_START + id).concat(0x265, 0x267); // the first rooms' trainers and doors
const BADGES = [0, 1, 2, 3, 4, 5, 7].map((i) => 0x820 + i); // all but this gym's
const mark = (id) => K.TRAINER_FLAGS_START + id;
const strong = { level: 100, exp: 1250000, hp: 999, stat: 999, moves: [[57, 15], [58, 10], [89, 10]], slot: 0, count: 1 };

const quiet = async (e) => (await inOverworld(e)) && (await e.lua('return tostring(coop.client.pair.state)')) === 'nil'
  && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;

export default async function (t, states) {
  const dir = join(LOCAL, 'old-save-shut-in');
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
  const savA = join(dir, 'A.sav'), savB = join(dir, 'B.sav');
  const press = async (d, list) => { for (const e of list) await e.keys(KEY.A); await d.step(4); for (const e of list) await e.keys(0); };
  const both = async (d, id) => `${await flag(d.A, id)} ${await flag(d.B, id)}`;
  // `who` talks to whoever stands above, and both play on until they are free
  const talk = async (d, who) => {
    await giveOwn(d.A, { ...strong, species: 9 }); await giveOwn(d.B, { ...strong, species: 131 });
    await who.press(KEY.UP, 4, 4);
    await d.step(30);
    await press(d, [who]);
    let fought = false;
    for (let i = 0, calm = 0; i < 6000 && calm < 8; i++) {
      const busy = [];
      for (const e of [d.A, d.B]) {
        fought ||= (await e.lua('return tostring(coop.client.pair.state)')) === 'battle';
        if (!(await quiet(e))) busy.push(e);
      }
      calm = busy.length ? 0 : calm + 1;
      await press(d, busy); await d.step(6);
    }
    return { fought, over: (await quiet(d.A)) && (await quiet(d.B)) };
  };

  const keep = [process.env.COOP_LUA_A, process.env.COOP_LUA_B];
  process.env.COOP_LUA_A = process.env.COOP_LUA_B = process.env.COOP_LUA_OLD;
  let d;
  try {
    d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, savA, savB });
    await d.connect();
    for (const e of [d.A, d.B]) for (const f of [...BADGES, ...EARLIER]) await setFlag(e, f);
    await d.step(120);
    await teleport(d, d.B, ...GYM, 15, 12);
    await teleport(d, d.A, ...GYM, 16, 12);
    const r = await talk(d, d.A);
    await d.step(300);
    t.check('the older version: the room 4 trainer is beaten along and his door stays shut', r.fought && r.over && (await both(d, DOOR3)) === '1 1'
      && (await both(d, mark(DEREK))) === '1 1' && (await both(d, DOOR4)) === '0 0', `${JSON.stringify(r)}, beaten ${await both(d, mark(DEREK))}, 0x269 ${await both(d, DOOR4)}`);
    const s = await saveFromMenu(d, d.A);
    await d.step(400);
    t.check('it is saved', savedOnDisk(savA), JSON.stringify(s));
  } finally {
    await d?.close();
    for (const [i, k] of ['COOP_LUA_A', 'COOP_LUA_B'].entries()) { if (keep[i] === undefined) delete process.env[k]; else process.env[k] = keep[i]; }
  }

  d = await Duo.start({ savA, stateB: states.littleroot, checkpoints: 'keep' });
  try {
    const at = await continueAndSettle(d, d.A);
    t.check('this version: the save goes on where it was, in the gym', at >= 0 && posStr(await pos(d.A)).startsWith('12:0 '), `${at} frames, ${posStr(await pos(d.A))}`);
    t.note(`before joining: the room 4 trainer beaten ${await both(d, mark(DEREK))}`);
    await d.connect();
    await d.step(600);
    t.check('joined with a game that was never there: he fights again in both', (await both(d, mark(DEREK))) === '0 0' && (await both(d, DOOR4)) === '0 0',
      `beaten ${await both(d, mark(DEREK))}, 0x269 ${await both(d, DOOR4)}`);

    // the mark comes back while B reads what the room 3 trainer says after his defeat
    await teleport(d, d.B, ...GYM, 16, 12);
    await d.B.press(KEY.UP, 4, 4);
    await d.step(30);
    await press(d, [d.B]);
    await d.step(60);
    const reads = !(await quiet(d.B));
    for (const e of [d.A, d.B]) await setFlag(e, mark(DEREK));
    await d.step(900);
    const during = await both(d, mark(DEREK));
    for (let i = 0; i < 40 && !(await quiet(d.B)); i++) { await press(d, [d.B]); await d.step(20); }
    await d.step(400);
    t.check('while the partner reads a text nothing moves; after it he fights again', reads && during === '1 1' && (await both(d, mark(DEREK))) === '0 0',
      `reads ${reads}, beaten ${during}, then ${await both(d, mark(DEREK))}`);

    await teleport(d, d.B, ...GYM, 15, 19);
    await teleport(d, d.A, ...GYM, 16, 19);
    const r = await talk(d, d.A);
    await d.step(600);
    t.check('he battles, and his door opens in both games for good', r.fought && r.over && (await both(d, mark(DEREK))) === '1 1' && (await both(d, DOOR4)) === '1 1',
      `${JSON.stringify(r)}, beaten ${await both(d, mark(DEREK))}, 0x269 ${await both(d, DOOR4)}`);
  } finally { await d.close(); }
}
