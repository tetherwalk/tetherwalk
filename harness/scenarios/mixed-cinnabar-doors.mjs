// SPDX-License-Identifier: GPL-3.0-or-later

// mixed-cinnabar-doors: Cinnabar gym, Together, two builds. A version up to 0.1.0-alpha.4 takes the room 4 trainer along as the second
// of room 3's pair, so his own script, which opens the fourth door (flag 0x269), never runs; this build battles room 3 alone. The game
// whose player talks decides who is battled. Each player talks to the room 3 trainer once, and the other one then to the room 4 one:
// one battle for both, the same prize, and the fourth door open in both games whoever talked first.
// Invented memory setup: both warped inside with the first two doors open and their trainers beaten, one strong Pokemon each.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, giveOwn, setFlag, clearFlag, inOverworld, flag } from '../lib/game.mjs';
import { K, REC } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = 'Two versions: the Cinnabar gym doors open whoever talks to the trainers';
export const unlocked = true;
export const skip = () => (!/^(bp[rg]|rr41)/.test(REC.id) ? `Kanto only: the active ROM is ${REC.id}`
  : process.env.COOP_LUA_A || process.env.COOP_LUA_B || process.env.COOP_MIXED ? undefined
    : 'two builds: set COOP_LUA_A / COOP_LUA_B (or COOP_MIXED=1 to run it with one build)');

const GYM = [12, 0], DOOR3 = 0x268, DOOR4 = 0x269, RAMON = 214, DEREK = 179;
const EARLIER = [213, 177, 178].map((id) => K.TRAINER_FLAGS_START + id).concat(0x265, 0x267); // the first rooms' trainers and doors
const BADGES = [0, 1, 2, 3, 4, 5, 7].map((i) => 0x820 + i); // all but this gym's
const mark = (id) => K.TRAINER_FLAGS_START + id;

const quiet = async (e) => (await inOverworld(e)) && (await e.lua('return tostring(coop.client.pair.state)')) === 'nil'
  && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
const money = async (e) => Number(await e.lua('return tostring(coop.client.save:money())'));
const battle = (e) => e.lua('local o = coop.client.pair.o; return o and coop.client.pair.state == "battle" and (o.a .. "+" .. (o.lone and "-" or o.b)) or ""');

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const sides = { A: d.A, B: d.B };
  const press = async (list) => { for (const e of list) await e.keys(KEY.A); await d.step(4); for (const e of list) await e.keys(0); };
  const both = async (fn) => `${await fn(d.A)} ${await fn(d.B)}`;
  const flags = (id) => both((e) => flag(e, id));
  const strong = { level: 100, exp: 1250000, hp: 999, stat: 999, moves: [[57, 15], [58, 10], [89, 10]], slot: 0, count: 1 };
  // `who` talks to the trainer at (x, y); the battles each game ran, and whether both ended free
  const talk = async (who, x, y) => {
    const other = who === d.A ? d.B : d.A;
    await giveOwn(d.A, { ...strong, species: 9 }); await giveOwn(d.B, { ...strong, species: 131 });
    await teleport(d, other, ...GYM, x - 1, y + 1);
    await teleport(d, who, ...GYM, x, y + 1);
    await who.press(KEY.UP, 4, 4);
    await d.step(30);
    const had = [await money(d.A), await money(d.B)];
    await press([who]);
    const ran = [new Set(), new Set()];
    for (let i = 0, calm = 0; i < 6000 && calm < 8; i++) {
      const busy = [];
      for (const [k, e] of [d.A, d.B].entries()) {
        const b = await battle(e);
        if (b) ran[k].add(b);
        if (!(await quiet(e))) busy.push(e);
      }
      calm = busy.length ? 0 : calm + 1;
      await press(busy); await d.step(6);
    }
    return { ran: ran.map((s) => [...s].join(',')), over: (await quiet(d.A)) && (await quiet(d.B)), prize: [(await money(d.A)) - had[0], (await money(d.B)) - had[1]] };
  };
  const same = (r) => r.over && r.ran[0] !== '' && r.ran[0] === r.ran[1] && r.prize[0] > 0 && r.prize[0] === r.prize[1];
  try {
    await d.connect();
    for (const first of ['A', 'B']) {
      const second = first === 'A' ? 'B' : 'A', at = `${first} talks first`;
      for (const e of [d.A, d.B]) {
        for (const f of [...BADGES, ...EARLIER]) await setFlag(e, f);
        for (const f of [DOOR3, DOOR4, 0x826, mark(RAMON), mark(DEREK)]) await clearFlag(e, f);
      }
      await d.step(300);
      const one = await talk(sides[first], 16, 11);
      t.check(`${at}: one battle, the same in both games with the same prize, and both finish`, same(one), JSON.stringify(one));
      const early = await flags(mark(DEREK));
      await d.step(400);
      t.note(`${at}: room 4's trainer beaten ${early} as the battle's texts end, ${await flags(mark(DEREK))} later`);
      t.check(`${at}: room 3's door open in both, room 4's trainer to be battled in both`,
        (await flags(DOOR3)) === '1 1' && (await flags(mark(RAMON))) === '1 1' && (await flags(DOOR4)) === '0 0' && (await flags(mark(DEREK))) === '0 0',
        `0x268 ${await flags(DOOR3)}, 0x269 ${await flags(DOOR4)}, beaten ${await flags(mark(RAMON))} / ${await flags(mark(DEREK))}`);
      const two = await talk(sides[second], 16, 18);
      t.check(`${at}, then ${second} to room 4's: one battle, the same in both games with the same prize, and both finish`, same(two), JSON.stringify(two));
      const now = async () => `0x269 ${await flags(DOOR4)}, beaten ${await flags(mark(DEREK))}`;
      const after = await now();
      await d.step(900);
      t.check(`${at}: the fourth door is open and its trainer beaten in both games, and it stays so`, after === '0x269 1 1, beaten 1 1' && (await now()) === after, `${after}; later ${await now()}`);
    }
  } finally { await d.close(); }
}
