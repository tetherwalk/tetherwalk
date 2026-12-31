// SPDX-License-Identifier: GPL-3.0-or-later

export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { pos, posStr } from '../lib/game.mjs';
import { state } from '../lib/boot.mjs';
import { REC, FAMILY, FAMILY_BASE } from '../lib/addr.mjs';
import { behindLua, behindStats, behindStr } from '../lib/behind.mjs';
import { drawnLua, drawnStats, drawnCheck } from '../lib/drawn.mjs';
import { runCase, ORDERS, NETS } from '../lib/story-case.mjs';
import { loadGame } from '../../tools/story-lib.mjs';
import { scan } from '../../tools/story-scan.mjs';
import { planRow } from '../../tools/story-pre.mjs';

export const title = 'shared scenes: the partner\'s sprite is drawn one tile behind the player, the real position unchanged (the truck and the house, a scripted walk, a warp)';

// Rows whose map is so small that the tile behind the player lies off the map:
// Slateport Harbor 9.9 (24x15, player on the bottom row), Mossdeep Space Center 2F 14.10 (16x10), Seven Island 3.17 (24x20)
const ROWS = {
  bpee: ['PetalburgCity_EventScript_WalkToWallyHouse', 'SlateportCity_Harbor_EventScript_CaptStern', 'MossdeepCity_SpaceCenter_2F_EventScript_Steven'],
  bpre: ['PalletTown_EventScript_OakRatingScene', 'OneIsland_Harbor_EventScript_PlayerEnterHarborFirstTime', 'SevenIsland_EventScript_SwordsDanceTutor'],
};
// COOP_SHOTS=<dir> (the preview, never committed): these rows write one picture of each game mid-scene as <dir>/case-<name>-<tag>-<A|B>.png
const SHOT_ROWS = { SlateportCity_Harbor_EventScript_CaptStern: 'slateport-harbor', MossdeepCity_SpaceCenter_2F_EventScript_Steven: 'mossdeep-space-center',
  SevenIsland_EventScript_SwordsDanceTutor: 'seven-island' };
// the rows played only to their first talk, by the flag that talk sets: Steven's one-time flag comes after a later talk, whose
// choice of three Pokemon and battle this scenario does not play (steven-second-talk does)
const FIRST_TALK = { MossdeepCity_SpaceCenter_2F_EventScript_Steven: 0xCD };
// the rows that must change map while the scene runs (a warp inside it)
const WARPS = { OneIsland_Harbor_EventScript_PlayerEnterHarborFirstTime: 1, PetalburgCity_EventScript_WalkToWallyHouse: 1 };

async function tap(d, e, key, hold = 4, after = 30) { await e.keys(KEY[key]); await d.step(hold); await e.keys(0); await d.step(after); }
const verdict = (b, warps, ends) => b.frames > 200 && b.behind + b.side > 0 && b.other === 0 && b.far === 0 && b.farmax <= 4 && b.maps >= warps && b.after_bad === 0 && b.ends >= ends;

async function truck(t, netKey) {
  const tag = `(1) truck, step-off and the house @${netKey === '0' ? '0 ms' : '80/30'}`;
  const d = await Duo.start({ stateA: state('intro'), stateB: state('intro'), net: NETS[netKey], apart: true });
  try {
    await d.connect();
    await d.A.lua(behindLua); await d.B.lua(behindLua);
    await d.A.lua(drawnLua); await d.B.lua(drawnLua);
    if (process.env.COOP_SHOTS_OLD === '1') await Promise.all([d.A, d.B].map((e) => e.lua('require("lib.partner").SCENE_BEHIND = false; return "ok"')));
    for (let i = 0; i < 12; i++) { await d.step(60); await tap(d, d.A, 'B', 6, 40); await tap(d, d.B, 'B', 6, 0); } // the truck ride
    // the sprite of the partner stands beside the player (both start on one tile, the sprite is a solid object): up first, then along the
    // row that is clear to the truck's door (not the row the sprite stands on)
    for (const [dir, n] of [['UP', 1], ['RIGHT', 2], ['RIGHT', 1]]) await d.walk(d.A, dir, n);
    // the step onto the door tile waits for the partner's game (a shared scene starts): press again until A is out of the truck
    for (let i = 0; i < 20 && (await pos(d.A)).map === 40; i++) { await d.walk(d.A, 'RIGHT', 1); await d.step(30); }
    // StepOffTruck, the warp into the house and Mom's scene: A presses; until both have been in the house for a while
    let inHouse = -1;
    for (let i = 0; i < 160 && inHouse < 0; i++) {
      await tap(d, d.A, 'A', 4, 40);
      const pa = await pos(d.A), pb = await pos(d.B);
      if (pa && pb && pa.group === 1 && pb.group === 1 && i > 20) inHouse = i;
    }
    // COOP_SHOTS=<dir> (the preview, never committed): Mom's scene in the house, once with the drawing of this phase (after) and, with
    // COOP_SHOTS_OLD=1 (the old drawing: lib/partner.lua SCENE_BEHIND false from the start), once as it was (before): the same taps
    if (process.env.COOP_SHOTS) {
      const old = process.env.COOP_SHOTS_OLD === '1';
      for (let i = 0; i < 6; i++) await tap(d, d.A, 'A', 4, 40);
      await d.step(90);
      for (const e of [d.A, d.B]) await e.shot(`${process.env.COOP_SHOTS}/partner-behind-${old ? 'before' : 'after'}-${e.name}.png`);
      t.note('preview pictures written; the verdict checks are skipped on this run');
      return;
    }
    // Mom's scene to its end (control back in both games), then the walk away from it
    const idle = async (e) => (await e.lua('return tostring(coop.client.scene == nil)')) === 'true';
    for (let i = 0; i < 160 && !(i > 25 && (await idle(d.A)) && (await idle(d.B))); i++) await tap(d, d.A, 'A', 4, 40);
    await d.step(300);
    const [a, b] = [await behindStats(d.A), await behindStats(d.B)];
    t.check(`${tag}: A\'s game draws B behind, never on another tile`, verdict(a, 2, 1), behindStr(a));
    t.check(`${tag}: B\'s game draws A behind, never on another tile`, verdict(b, 2, 1), behindStr(b));
    // The drawn tile against the player's tile and the map (lib/drawn.mjs), over the whole run: the truck, the house and its door
    drawnCheck(t, tag, 'A', await drawnStats(d.A));
    drawnCheck(t, tag, 'B', await drawnStats(d.B));
    const pa = await pos(d.A), pb = await pos(d.B);
    const ra = await d.A.lua('local r = coop.client.remote; return r.x .. "," .. r.y'), rb = await d.B.lua('local r = coop.client.remote; return r.x .. "," .. r.y');
    t.check(`${tag}: the real positions are untouched (each game's record of the partner is the partner's own tile)`,
      pa && pb && ra === `${pb.x},${pb.y}` && rb === `${pa.x},${pa.y}`, `A ${posStr(pa)} (B says ${rb}), B ${posStr(pb)} (A says ${ra})`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  if (FAMILY === 'emerald') for (const netKey of ['0', '80']) await truck(t, netKey);
  const labels = process.env.COOP_SHARED_SCENE_GHOST_BEHIND_ROWS ? process.env.COOP_SHARED_SCENE_GHOST_BEHIND_ROWS.split(',') : ROWS[FAMILY_BASE];
  if (!labels) { t.note(`no scripted walk row for ${REC.id} (${FAMILY_BASE})`); return; }
  const g = loadGame(REC.id);
  const rows = scan(g).rows;
  for (const label of labels) {
  const row = rows.find((r) => r.label === label);
  if (!row) throw new Error(`the row ${label} is not in the scan`);
  for (const netKey of ['0', '80']) {
    if (netKey !== '0' && !NETS[netKey]) continue;
    const seen = {};
    const out = await runCase({
      g, row, plan: planRow(g, row, { done: FIRST_TALK[label] }), order: ORDERS[0], netKey, states,
      setup: async (d) => {
        await d.A.lua(behindLua); await d.B.lua(behindLua); await d.A.lua(drawnLua); await d.B.lua(drawnLua);
        if (process.env.COOP_SHOTS && SHOT_ROWS[label] && netKey === '0') {
          // one picture of each game once the scene has run for 700 frames of this client (the old drawing had the sprite off the map then)
          const step = d.step.bind(d);
          let taken = false;
          d.step = async (n) => {
            await step(n);
            if (taken) return;
            const f = Number(await d.A.lua('local c = coop.client; return (c.scene ~= nil or c.ls_out ~= nil or c.ls_in ~= nil) and c.frame or 0'));
            if (f < 700) return;
            taken = true;
            for (const e of [d.A, d.B]) await e.shot(`${process.env.COOP_SHOTS}/case-${SHOT_ROWS[label]}-${process.env.COOP_SHOTS_NAME ?? 'after'}-${e.name}.png`);
          };
        }
      },
      check: async ({ d }) => {
        await d.step(300);
        seen.a = await behindStats(d.A); seen.b = await behindStats(d.B);
        seen.da = await drawnStats(d.A); seen.db = await drawnStats(d.B);
        const pa = await pos(d.A), pb = await pos(d.B);
        seen.pos = [pa, pb];
        seen.rem = [await d.A.lua('local r = coop.client.remote; return r and (r.x .. "," .. r.y) or "-"'), await d.B.lua('local r = coop.client.remote; return r and (r.x .. "," .. r.y) or "-"')];
        return [];
      },
    });
    const tag = `${label.split('_').pop()} @${netKey === '0' ? '0 ms' : '80/30'}`;
    if (!seen.a) { t.check(`${tag}: the case reached the check`, false, `${out.status} ${out.code} ${out.detail}`); continue; }
    // the sweep's start-detection skips a few first-visit scenes at 0 ms (NOT_STARTED, as Lass's in the story sweep) although the scene
    // ran: the recorder's verdict below is the check there
    if (out.status === 'skip' && out.code === 'NOT_STARTED') t.note(`${tag}: the sweep skips the case (${out.code}); the recorder saw ${seen.a.frames} scene frames`);
    else t.check(`${tag}: the sweep case itself passes`, out.status === 'pass', `${out.status} ${out.code} at frame ${out.frames}${out.detail ? ` (${out.detail})` : ''}`);
    t.check(`${tag}: A's game draws B behind, never on another tile`, verdict(seen.a, WARPS[label] ?? 0, 0), behindStr(seen.a));
    t.check(`${tag}: B's game draws A behind, never on another tile`, verdict(seen.b, WARPS[label] ?? 0, 0), behindStr(seen.b));
    drawnCheck(t, tag, 'A', seen.da, { minFrames: 50 });
    drawnCheck(t, tag, 'B', seen.db, { minFrames: 50 });
    const [pa, pb] = seen.pos;
    t.check(`${tag}: the real positions are untouched`, !pa || !pb || (seen.rem[0] === `${pb.x},${pb.y}` && seen.rem[1] === `${pa.x},${pa.y}`),
      `A ${posStr(pa)} (B says ${seen.rem[1]}), B ${posStr(pb)} (A says ${seen.rem[0]})`);
  }
  }
}
