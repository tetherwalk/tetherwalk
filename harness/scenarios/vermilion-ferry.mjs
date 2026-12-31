// SPDX-License-Identifier: GPL-3.0-or-later

// vermilion-ferry: story mode "together", the S.S. Anne has left and Vermilion's pier only sails to the Sevii Islands. Each player
// takes the Seagallop on their own, by the sailor or by walking down the pier (the ticket tiles): with the partner on an island
// (the destination list comes at once and only the one who asked sails), and with both in Vermilion at once, to two islands or to
// the same one. No scene of the two starts anywhere.
// Invented setup: the city's and Celio's scene variables, the Sevii map flag, the Tri-Pass and the teleports. The talk, the walk
// down the pier, the list and the crossing are keys.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { giveItem, setFlag, setVar, pos, posStr } from '../lib/game.mjs';
import { teleport } from '../lib/story-case.mjs';
import { screen, menuCursor } from '../lib/side-act.mjs';
import { luaErrors } from '../lib/invariants.mjs';
import { REC } from '../lib/addr.mjs';

export const title = 'together: the Vermilion ferry takes each player on their own';
export const skip = () => (['bpre', 'rr41'].includes(REC.id) ? undefined : `the maps and vars are FireRed (USA) and Radical Red's; the active ROM is ${REC.id}`);

const CITY = [3, 5], SEVII_MAP = 0x845, TRI_PASS = 367;
const VAR_CITY = 0x407E - 0x4000, VAR_CELIO = 0x4076 - 0x4000; // setVar takes the index of the var
// the Tri-Pass list from Vermilion, in its order
const PORTS = [{ name: 'One Island', at: [32, 4] }, { name: 'Two Island', at: [33, 4] }, { name: 'Three Island', at: [38, 0] }];
// the two ways to the list: beside the sailor, or walking down the pier onto a ticket tile
const WAYS = { sailor: { at: [24, 32] }, pier: { at: [23, 31] }, pier2: { at: [22, 31] } };
// "played alone" is the stub handing a script back to its own player: everything else is a scene of the two
const SCENE = /story lock-step(?!: 0x[0-9A-F]+ played alone)|story step|story invitation/;
const TICK = 5, LIMIT = 500;

const on = (p, map) => p?.group === map[0] && p.map === map[1];

// one tick of one player's crossing: the key to hold
async function key(e, job, t) {
  const s = await screen(e), p = await pos(e);
  if (s.multi) {
    job.listed ??= t;
    if (t % 2) return 0;
    const cur = await menuCursor(e);
    return cur === job.to ? KEY.A : cur < job.to ? KEY.DOWN : KEY.UP;
  }
  if (s.free && on(p, PORTS[job.to].at)) { job.done = true; return 0; }
  if (!s.free) return t % 3 ? 0 : KEY.A;
  if (job.listed !== undefined || !on(p, CITY)) return 0;
  if (job.way === 'sailor') return t % 8 === 0 ? KEY.DOWN : t % 8 === 4 ? KEY.A : 0; // face the sailor, then talk
  return p.y < 33 ? KEY.DOWN : 0;
}

async function cross(d, jobs) {
  for (const j of jobs) { j.listed = undefined; j.done = false; await teleport(d, j.e, ...CITY, ...WAYS[j.way].at); }
  await d.step(100);
  const before = d.all.map((e) => e.logs.length);
  for (let t = 1; t <= LIMIT && jobs.some((j) => !j.done); t++) {
    for (const j of jobs) await j.e.keys(j.done ? 0 : await key(j.e, j, t));
    await d.step(TICK);
  }
  for (const j of jobs) await j.e.keys(0);
  await d.step(200);
  return d.all.flatMap((e, i) => e.logs.slice(before[i]).filter((l) => SCENE.test(l)).map((l) => `${'AB'[i]}: ${l}`));
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const { A: a, B: b } = d;
  const where = async () => `A ${posStr(await pos(a))}, B ${posStr(await pos(b))}`;
  const name = (e) => (e === a ? 'A' : 'B');
  const run = async (label, jobs) => {
    const still = d.all.filter((e) => !jobs.some((j) => j.e === e));
    const was = await Promise.all(still.map((e) => pos(e)));
    const scenes = await cross(d, jobs);
    const said = async () => `${jobs.map((j) => `${name(j.e)} by the ${j.way} to ${PORTS[j.to].name}: list at tick ${j.listed ?? 'never'}, ${j.done ? 'landed' : 'not there'}`).join('; ')}; ${await where()}`;
    t.check(`${label}: each gets the list and lands where they chose`, jobs.every((j) => j.done), await said());
    for (const [i, e] of still.entries()) t.check(`${label}: ${name(e)} stays`, on(await pos(e), [was[i].group, was[i].map]), await where());
    t.check(`${label}: no scene of the two`, scenes.length === 0, scenes.slice(0, 3).join(' | '));
  };
  try {
    await d.connect();
    for (const e of d.all) {
      await setVar(e, VAR_CITY, 3);
      await setVar(e, VAR_CELIO, 3);
      await setFlag(e, SEVII_MAP);
      await giveItem(e, TRI_PASS, 1, 'key');
    }
    await d.step(120);
    await teleport(d, b, ...PORTS[0].at, 8, 6);
    await run('partner on an island, the sailor', [{ e: a, way: 'sailor', to: 1 }]);
    await run('partner on an island, the pier', [{ e: a, way: 'pier', to: 2 }]);
    await teleport(d, b, ...CITY, 24, 28);
    await run('partner in Vermilion, A alone on the pier', [{ e: a, way: 'pier', to: 0 }]);
    await run('both in Vermilion, two islands', [{ e: a, way: 'sailor', to: 0 }, { e: b, way: 'pier', to: 1 }]);
    await run('both in Vermilion, the same island', [{ e: a, way: 'pier', to: 2 }, { e: b, way: 'sailor', to: 2 }]);
    await run('both down the pier, side by side', [{ e: a, way: 'pier2', to: 0 }, { e: b, way: 'pier', to: 1 }]);
    const errs = [...luaErrors(a), ...luaErrors(b)];
    t.check('no Lua error', errs.length === 0, errs.slice(0, 2).join(' | '));
  } finally { await d.close(); }
}
