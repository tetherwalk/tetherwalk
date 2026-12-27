// SPDX-License-Identifier: GPL-3.0-or-later

// trio-scene-drop: shared-scene-drop with three players. The three read the written scene of screen-sync-shared-scene (page break, wait
// for a button, yes/no, last box) in "both" mode and the network of one or two of them goes away for a few seconds.
// (1) the host's, at the yes/no. (2) the third player's, at the first box. (3) those of the two guests, at the yes/no.
// Pass = whoever is still there reads on, the lost ones come back, the three scripts end, nobody stays locked and the three walk.
// Single sections: COOP_TSD=1,2,3
import { KEY } from '../lib/emu.mjs';
import { A as SYM, pos } from '../lib/game.mjs';
import { writeScene, startScene, where } from './screen-sync-shared-scene.mjs';
import { start } from './trio-wild-double-battle.mjs';

export const unlocked = true;
export const title = 'trio: one or two of the three drop and return in the middle of a shared scene: the three end it and walk';

const str = (e, x) => e.lua(`return tostring(${x})`);
const tap = async (d, e, k, after = 40) => { await e.keys(KEY[k]); await d.step(4); await e.keys(0); await d.step(after); };
const press = async (d, e) => { if ((await where(e)) === 'yesno') await tap(d, e, 'DOWN', 10); await tap(d, e, 'A'); }; // the answer is NO
const all = async (es, f) => (await Promise.all(es.map(f))).every(Boolean);

async function walks(d, e) {
  const p0 = await pos(e);
  for (const dir of ['DOWN', 'LEFT', 'RIGHT', 'UP']) {
    const p = await d.walk(e, dir, 1);
    if (p.x !== p0.x || p.y !== p0.y) return true;
  }
  return false;
}

async function run(t, states, label, at, who) {
  const d = await start(states.littleroot);
  const lost = who.map((n) => d[n]), stay = d.all.filter((e) => !lost.includes(e)), names = who.join(' and ');
  const gone = lost.map((e) => `coop.client.peers[${d.all.indexOf(e)}].present`).join(' or '); // false: the room told that all of them left
  try {
    await d.A.lua('coop.client:set_rule("dialogue", "both")'); await d.step(60);
    for (const e of d.all) await writeScene(e);
    await Promise.all(d.all.map((e) => startScene(e)));
    await d.step(30);
    for (const w of ['page', 'button', 'yesno']) {
      await d.until(() => all(d.all, async (e) => (await where(e)) === w), { max: 600 }); await d.step(30);
      if (w === at) break;
      for (const e of d.all) await tap(d, e, 'A', 20);
    }
    const places = async () => (await Promise.all(d.all.map(where))).join('/');
    t.check(`(${label}) the three at the ${at} (precondition)`, await all(d.all, async (e) => (await where(e)) === at), await places());
    for (const e of lost) d.net.down(e);
    const away = await d.until(() => all(stay, async (e) => (await str(e, gone)) === 'false'), { max: 900 });
    await d.step(60);
    for (let i = 0; i < 2 && !(await all(stay, async (e) => (await where(e)) !== at)); i++) for (const e of stay) if ((await where(e)) === at) await press(d, e);
    t.check(`(${label}) ${names} away: who stays reads on`, away >= 0 && (await all(stay, async (e) => (await where(e)) !== at)), `noticed in ${away} frames; ${await places()}`);
    await d.step(150);
    for (const e of lost) d.net.up(e);
    const back = await d.until(() => all(d.all, async (e) => (await str(e, 'coop.client:_synced()')) === 'true'), { max: 2700 });
    t.check(`(${label}) the three are together again`, back >= 0, `${back} frames after the network`);
    await d.step(60);
    const seen = [];
    for (let n = 0; n < 24 && !(await all(d.all, async (e) => (await where(e)) === 'end')); n++) {
      seen.push(await places());
      for (const e of d.all) if ((await where(e)) !== 'end') await press(d, e);
    }
    await d.step(60);
    const locks = await Promise.all(d.all.map((e) => e.r8(SYM.sLockFieldControls)));
    t.check(`(${label}) the three scripts end and nobody stays locked`, (await all(d.all, async (e) => (await where(e)) === 'end')) && locks.every((x) => !x),
      `${await places()}, locks ${locks}; steps ${seen.join(' ')}`);
    const w = [];
    for (const e of d.all) w.push(await walks(d, e));
    t.check(`(${label}) the three walk after it`, w.every(Boolean), w.join('/'));
  } finally { await d.close(); }
}

export default async function (t, states) {
  const want = (n) => !process.env.COOP_TSD || process.env.COOP_TSD.split(',').includes(String(n));
  if (want(1)) await run(t, states, '1', 'yesno', ['A']);
  if (want(2)) await run(t, states, '2', 'page', ['C']);
  if (want(3)) await run(t, states, '3', 'yesno', ['B', 'C']);
}
