// SPDX-License-Identifier: GPL-3.0-or-later

// shared-scene-warp: a shared scene that moves the players to another map. Both arrive on the same map and neither stays locked;
// then the same with one player's network gone for 200 frames in the middle.
// (1), (2) invented setup: a script written into free RAM and started in both games (as screen-sync-shared-scene): one box, then a
// warp into the home house. (2) cuts B's line at the box, A reads on alone and leaves first.
// (3), (4) a real one, FireRed's family only: Oak stops the player at Pallet Town's north exit, walks them to the lab and warps
// there; the lab's own arrival scene goes on. The story is put back to before it through memory.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, setVar, varGet, inOverworld } from '../lib/game.mjs';
import { FAMILY, PLACE } from '../lib/addr.mjs';
import { clearFlag } from './starters-in-parallel.mjs';
import { writeScene, startScene, where, SCENE_AT, TEXT_AT } from './screen-sync-shared-scene.mjs';
import { free, key } from './shared-scene-after-battle.mjs';
import { travel, freeNow } from './leash-radius-stop.mjs';
import { same } from './leash-doors.mjs';
import { msgAny } from '../lib/msg.mjs';

export const unlocked = true;
export const title = 'a shared scene that warps: both players arrive on the same map, free, also with a short network cut';

const str = (e, x) => e.lua(`return tostring(${x})`);
const present = async (e) => (await str(e, 'coop.client.partner_present')) === 'true';
const tap = async (d, e, k, after = 40) => { await e.keys(KEY[k]); await d.step(4); await e.keys(0); await d.step(after); };
const back = (d) => d.until(async () => (await str(d.A, 'coop.client.partner_present and coop.client.synced')) === 'true'
  && (await str(d.B, 'coop.client.partner_present and coop.client.synced')) === 'true', { max: 2700 });
const p32 = (v) => [v & 255, (v >> 8) & 255, (v >> 16) & 255, (v >>> 24) & 255];

// the map behind the home house's door: { g, m }
async function house(e) {
  const r = await e.lua(`local follow = require("lib.follow"); local c = coop.client; local mem = c.env.mem; local p = c.save:position()
    local h = follow.header(mem, p.group, p.map); local d = follow.warp_at(mem, h, ${PLACE.door[0]}, ${PLACE.door[1] - 1}, c.save:sb1())
    return d and (d.g .. "," .. d.m) or "-"`);
  const [g, m] = r.split(',').map(Number);
  return r === '-' ? null : { group: g, map: m };
}
// lockall; message; waitmessage; waitbuttonpress; closemessage; warp to warp 0 of `to`; waitstate; releaseall; end
async function writeWarpScene(e, to) {
  await writeScene(e);
  for (const [i, b] of [...'HELLO'].map((c) => 0xbb + c.charCodeAt(0) - 65).concat(0xff).entries()) await e.w8(TEXT_AT + i, b); // one box, no page break
  const s = [0x69, 0x67, ...p32(TEXT_AT), 0x66, 0x6d, 0x68, 0x39, to.group, to.map, 0, 0, 0, 0, 0, 0x27, 0x6b, 0x02];
  for (let i = 0; i < s.length; i++) await e.w8(SCENE_AT + i, s[i]);
}

async function ends(t, d, label, to, seen) {
  await d.step(120);
  const [p, q] = [await pos(d.A), await pos(d.B)];
  t.check(`(${label}) both arrive on the scene's map`, same(p, { group: to.group, map: to.map }) && same(p, q),
    `want ${to.group}:${to.map}; A ${posStr(p)}, B ${posStr(q)}; ${seen}`);
  const lock = [await d.A.r8(A.sLockFieldControls), await d.B.r8(A.sLockFieldControls)];
  t.check(`(${label}) neither player stays locked`, !lock[0] && !lock[1] && (await freeNow(d.A)) && (await freeNow(d.B)), `locks ${lock}`);
  const walked = [];
  for (const e of [d.A, d.B]) {
    const p0 = await pos(e);
    let ok = false;
    for (const dir of ['UP', 'LEFT', 'RIGHT', 'DOWN']) {
      const n = await d.walk(e, dir, 1);
      if (n.x !== p0.x || n.y !== p0.y) { ok = true; break; }
    }
    walked.push(ok);
  }
  t.check(`(${label}) both walk after it`, walked[0] && walked[1], `${walked}`);
}

async function written(t, states, label, cut) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(30);
    await d.A.lua('coop.client:set_rule("dialogue", "both")'); await d.step(60);
    const to = await house(d.A);
    if (!t.check(`(${label}) the home house is found`, to, JSON.stringify(to))) return;
    await writeWarpScene(d.A, to); await writeWarpScene(d.B, to);
    await Promise.all([startScene(d.A), startScene(d.B)]);
    const at = await d.until(async () => (await where(d.A)) === 'button' && (await where(d.B)) === 'button', { max: 600 });
    await d.step(30);
    t.check(`(${label}) both games at the box before the warp`, at >= 0, `A ${await where(d.A)}, B ${await where(d.B)}`);
    if (cut) {
      d.net.down(d.B);
      const from = d.A.frame;
      await d.step(30);
      const here = await present(d.A);
      for (let i = 0; i < 3 && (await where(d.A)) === 'button'; i++) await tap(d, d.A, 'A', 30);
      t.note(`(${label}) 30 frames after the cut A ${here ? 'still sees' : 'lost'} B; after A's presses A ${await where(d.A)} at ${posStr(await pos(d.A))}, B ${await where(d.B)}`);
      while (d.A.frame - from < cut) await d.step(6);
      d.net.up(d.B);
      t.check(`(${label}) B comes back`, (await back(d)) >= 0);
      await d.step(60);
    } else await tap(d, d.A, 'A', 30);
    const seen = [];
    for (let n = 0; n < 12; n++) {
      const w = [await where(d.A), await where(d.B)];
      const maps = [await pos(d.A), await pos(d.B)];
      if (maps.every((p) => same(p, { group: to.group, map: to.map }))) break;
      seen.push(w.join('/'));
      for (const [i, e] of [d.A, d.B].entries()) if (!same(maps[i], { group: to.group, map: to.map }) && w[i] === 'button') await tap(d, e, 'A', 10);
      await d.step(60);
    }
    await ends(t, d, label, to, `steps ${seen.join(' ')}`);
  } finally { await d.close(); }
}

const OAK = { trigger: [12, 1], lab: { group: 4, map: 3 }, mapScene: 0x50, hide: 0x2C };
async function oak(t, states, label, cut) {
  if (FAMILY !== 'frlg') { t.note(`(${label}) the real scene is FireRed's (family ${FAMILY})`); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(30);
    for (const e of [d.A, d.B]) { await setVar(e, OAK.mapScene, 0); await clearFlag(e, OAK.hide); }
    await d.step(60);
    const [x, y] = OAK.trigger;
    const near = (await travel(d, d.B, x + 1, y + 2, { max: 80 })) || (await travel(d, d.B, x, y + 2, { max: 40 }));
    const at = near && (await travel(d, d.A, x, y + 1, { max: 80 }));
    if (!t.check(`(${label}) both below Pallet Town's north exit`, at, `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`)) return;
    const la = d.A.logs.length, lb = d.B.logs.length;
    await d.walk(d.A, 'UP', 1);
    const first = await d.until(async () => { const k = await key(d.A); return k !== '' && k === (await key(d.B)); }, { max: 1500 });
    t.check(`(${label}) Oak's scene runs in both games`, first >= 0, `box ${(await key(d.A)) || '-'} / ${(await key(d.B)) || '-'}; B: ${d.B.logs.slice(lb).filter((l) => /story|lock-step/.test(l)).join(' | ')}`);
    if (cut) {
      d.net.down(d.B);
      const from = d.A.frame;
      await d.step(30);
      await tap(d, d.A, 'A', 30);
      while (d.A.frame - from < cut) await d.step(6);
      d.net.up(d.B);
      t.check(`(${label}) B comes back`, (await back(d)) >= 0);
      t.check(`(${label}) the scene was not taken back`, !d.A.logs.slice(la).some((l) => msgAny(['note.scene_back', 'note.scene_back_fail']).test(l)));
    }
    const inLab = async (e) => same(await pos(e), OAK.lab);
    const games = [d.A, d.B], quiet = [0, 0];
    for (let n = 0; n < 1500 && !(quiet[0] > 15 && quiet[1] > 15); n++) {
      for (let i = 0; i < 2; i++) {
        const e = games[i];
        const k = await key(e);
        quiet[i] = (await inLab(e)) && (await free(e)) && k === '' && (await inOverworld(e)) ? quiet[i] + 1 : 0;
        if (k !== '') await e.keys(KEY.A);
      }
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    const trail = (e, from) => e.logs.slice(from).filter((l) => /story|lock-step|back to before/.test(l)).join(' | ').slice(0, 900);
    await ends(t, d, label, OAK.lab, `A: ${trail(d.A, la)}; B: ${trail(d.B, lb)}`);
    const v = [await varGet(d.A, OAK.mapScene), await varGet(d.B, OAK.mapScene)];
    t.check(`(${label}) both games hold the scene as done`, v[0] === 1 && v[1] === 1, `var ${v}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  await written(t, states, 1, 0);
  await written(t, states, 2, 200);
  await oak(t, states, 3, 0);
  await oak(t, states, 4, 200);
}
