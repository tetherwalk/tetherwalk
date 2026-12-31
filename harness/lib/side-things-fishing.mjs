// Fishing with the three rods at the same water of Pallet Town: a bite (then run), a miss, a catch. Used by harness/walk-people.mjs
// (--group fishing). The rod is put on SELECT and in the bag (invented setup); casting, hooking and the battle are done by keys.
import { KEY } from './emu.mjs';
import { A, K } from './addr.mjs';
import { giveItem, bagAt, bagSlots } from './game.mjs';
import { wait, tap, screen, sb1 } from './side-act.mjs';
import { busyKey } from './side-drive.mjs';

const ROD = { old: 262, good: 263, super: 264 }, MASTER_BALL = 1, BALLS = 5;
// Radical Red keeps up to six registered items of its own (one alone is used at once, several open a list)
const RR = !!process.env.COOP_PATCH, RR_REGISTERED = 0x3d24;
const TASKS = 16, TASK = 0x28;
// pret field_player_avatar.c, Task_Fishing: data[0] is the step; 7 takes A at the bite, from 9 on a message waits for A
const BITE = 7, TEXTS = 9;

const active = async (e) => {
  const t = await e.rr(A.gTasks, TASKS * TASK);
  return new Map([...Array(TASKS).keys()].filter((i) => t[i * TASK + 4]).map((i) => [i, t.readUInt32LE(i * TASK)]));
};

// one cast: true when something came to the hook
async function* cast(c, hook) {
  const before = await active(c.e);
  yield* tap(KEY.SELECT, 2);
  let task = null;
  for (let i = 0; i < 12 && !task; i++) {
    if (!(await screen(c.e)).free) task = [...(await active(c.e))].find(([id, f]) => before.get(id) !== f) ?? null;
    if (!task) yield 0;
  }
  if (!task) return null;
  let hooked = false;
  for (let t = 0; t < 700; t++) {
    if ((await active(c.e)).get(task[0]) !== task[1]) return hooked;
    const step = await c.e.r16(A.gTasks + task[0] * TASK + 8);
    if (step === 9 || step === 10) hooked = true;
    const press = (step === BITE && hook) || step >= TEXTS;
    yield press && t % 2 ? KEY.A : 0;
  }
  c.notes.push(`${'AB'[c.k]}: the rod never came back`);
  return hooked;
}

// the battle, if one starts, to the field again
async function* through(c, outcome) {
  const s = {};
  let quiet = 0;
  for (let t = 0; t < 1500; t++) {
    if ((await screen(c.e)).free) { if (++quiet > 24) return !!s.battled; yield 0; continue; }
    quiet = 0;
    // back from the bag: what follows (the Pokédex, the nickname) is no longer the bag's
    if (s.threw && (await c.e.r32(A.gMain + 4)) === s.battleScreen) s.bag = undefined;
    const at = await screen(c.e);
    if (at.is('CB2_NamingScreen') || at.is('CB2_LoadNamingScreen')) { yield* tap(KEY.START, 6); yield* tap(KEY.A, 12); continue; }
    const key = await busyKey(c.e, { outcome: outcome === 'catch' ? 'catch' : 'run' }, s, t, null);
    // after the ball, B would take it back at the choice of which of two wild ones: A, and the naming screen is left above
    yield key === KEY.B && s.threw ? KEY.A : key;
  }
  c.notes.push(`${'AB'[c.k]}: still in the battle at the end`);
  return !!s.battled;
}

const fish = (outcome) => async function* act(c) {
  // a partner brought into this battle plays it too: it attacks where the other throws (a ball goes before any move)
  const own = [null, null];
  c.d.idle = async (k, sc) => {
    if (sc.overworld) return null;
    own[k] ??= { s: {}, t: 0 };
    return busyKey(c.d.all[k], { outcome: outcome === 'catch' ? 'beat' : 'run' }, own[k].s, own[k].t++, null);
  };
  for (let n = 0; n < 12; n++) {
    yield* wait(4);
    const hooked = yield* cast(c, outcome !== 'miss');
    if (hooked === null) { if (!n) c.notes.push(`${'AB'[c.k]}: the rod did not come out`); continue; }
    const battled = yield* through(c, outcome);
    if (outcome === 'miss' || hooked || battled) return;
  }
  c.notes.push(`${'AB'[c.k]}: nothing hooked in 12 casts`);
};

const rodded = (rod, balls) => async ({ e }) => {
  await giveItem(e, ROD[rod], 1, 'key');
  if (balls) { // the balls' pocket holds only these, so the first ball is known
    const at = await bagAt(e, 'balls');
    for (let i = 0; i < bagSlots('balls'); i++) await e.w16(at + 4 * i, 0);
    await giveItem(e, MASTER_BALL, BALLS, 'balls');
  }
  if (RR) for (let i = 0; i < 6; i++) await e.w16((await sb1(e)) + RR_REGISTERED + 2 * i, i ? 0 : ROD[rod]);
  else await e.w16((await sb1(e)) + K.SB1_MONEY + 6, ROD[rod]); // registeredItem
};

const WAYS = {
  old: { bite: ['turns', 'battle'], miss: ['same'], catch: ['late60'] },
  good: { bite: ['same', 'town'], miss: ['cut'], catch: ['turns'] },
  super: { bite: ['menu'], miss: ['late10'], catch: ['same', 'reopen'] },
};

export const THINGS = Object.entries(WAYS).flatMap(([rod, by]) => Object.entries(by).map(([outcome, ways]) => ({
  id: `fish-${rod}-${outcome}`, map: 'PalletTown', at: [7, 17], spots: [{ x: 7, y: 16, dir: 'DOWN' }, { x: 8, y: 16, dir: 'DOWN' }],
  ways, setup: rodded(rod, outcome === 'catch'), act: fish(outcome), cutAt: 4,
  // Radical Red's six leave no room: the catch goes to a box, and the game hands over what it held
  gain: outcome === 'catch' ? { bag: { [MASTER_BALL]: -1 }, ...(RR ? { boxed: 1 } : { party: 1 }) } : {},
  luck: RR && outcome === 'catch' ? (got) => { for (const id of Object.keys(got.bag ?? {})) if (Number(id) !== MASTER_BALL && got.bag[id] === 1) delete got.bag[id]; } : undefined,
})));
