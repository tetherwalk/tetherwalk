// SPDX-License-Identifier: GPL-3.0-or-later

import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr } from '../lib/game.mjs';
import { PLACE, REC } from '../lib/addr.mjs';
import { msgRe } from '../lib/msg.mjs';
import { applyPre, teleport, offValue, FAR, varAddr } from '../lib/story-case.mjs';
import { loadGame } from '../../tools/story-lib.mjs';
import { scan } from '../../tools/story-scan.mjs';
import { planRow } from '../../tools/story-pre.mjs';
import { saveFromMenu } from './joint-save.mjs';

export const title = "story invitation on the hack's own scene: it reaches a busy partner, Later frees both, Go guides and the scene starts in both";

export function skip() {
  if (!PLACE.inviteScene) return `story-invitation-hack-scene needs a hack's own trigger scene in its data (PLACE.inviteScene); the active ROM is ${REC.id} (story-invitation covers Emerald)`;
  return undefined;
}

const SC = PLACE.inviteScene;
const STATUS = A.sGlobalScriptContextStatus;
const NEIGH = [[0, 1, 'UP'], [0, -1, 'DOWN'], [1, 0, 'LEFT'], [-1, 0, 'RIGHT']]; // from (tx+dx, ty+dy) the key that steps onto the trigger
const tap = async (d, e, key, hold = 4, after = 0) => { await e.keys(KEY[key]); await d.step(hold); await e.keys(0); await d.step(after); };
const running = async (e) => (await e.r8(STATUS)) !== 2;
const free = async (e) => !(await running(e)) && (await e.r8(A.sLockFieldControls)) === 0;
const boxb = async (e, n) => Number(await e.lua(`return coop.client.box:u8("${n}")`));
// what the portal would draw (story-invitation's view): "in:Player 1:<zone>:false|-" for the invited player, "out:Player 2..." for the inviter
const view = (e) => e.lua(`local v = coop.client.view or {}; local i, h = v.invite, v.hint
  return (i and ((i.out and "out" or "in") .. ":" .. (i.who or "") .. ":" .. (i.zone or "") .. ":" .. tostring(i.go)) or "-") .. "|" ..
    (h and (h.who .. ":" .. h.zone .. ":" .. tostring(h.dir)) or "-")`);
const menuOpen = async (e) => (await e.r8(A.sLockFieldControls)) !== 0 && !(await running(e)); // the start menu locks the field, no script

function findRow() {
  const g = loadGame(REC.id), res = scan(g);
  const row = res.rows.find((r) => r.src === 'trigger' && r.mapKey === `${SC.group}.${SC.map}` && r.tx === SC.tile[0] && r.ty === SC.tile[1]);
  if (!row) throw new Error(`no trigger row at ${SC.group}:${SC.map} (${SC.tile}) in the scan`);
  let plan = planRow(g, row);
  // as the sweep: a frame var of the map left at a scene's value would start that scene on arrival
  const frameVars = {};
  for (const q of res.rows) if (q.src === 'frame' && q.mapKey === row.mapKey) (frameVars[q.var] ??= []).push(q.val);
  for (const [v, vals] of Object.entries(frameVars)) {
    const cur = plan.vars?.[v] ?? 0;
    if (vals.includes(cur)) plan = { ...plan, vars: { ...plan.vars, [v]: offValue({ val: cur, busy: vals }) } };
  }
  return { row, plan };
}

// A beside the trigger (a walkable neighbour, facing it), B on another map; then both connect
async function start(states, plan) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, checkpoints: false });
  await Promise.all([d.A.lua('coop.client:install()'), d.B.lua('coop.client:install()')]);
  await d.step(30);
  await Promise.all([applyPre(d.A, plan), applyPre(d.B, plan)]);
  const [tx, ty] = SC.tile;
  await teleport(d, d.A, SC.group, SC.map, tx, ty);
  let side = null;
  for (const [dx, dy, key] of NEIGH) {
    const ok = await d.A.lua(`return tostring(require("lib.follow").walkable(coop.client.env.mem, ${tx + dx}, ${ty + dy}))`);
    if (ok === 'true') { side = { x: tx + dx, y: ty + dy, key }; break; }
  }
  if (!side) throw new Error(`no walkable tile beside the trigger ${tx},${ty}`);
  // B's tile when it comes near: walkable, 2-4 tiles from A's, not the trigger (A's game reads its own map)
  for (let r = 2; r <= 4 && !side.near; r++) {
    for (const [dx, dy] of [[0, r], [r, 0], [-r, 0], [0, -r], [r, r], [-r, r], [r, -r], [-r, -r]]) {
      const x = side.x + dx, y = side.y + dy;
      if (x === tx && y === ty) continue;
      if ((await d.A.lua(`return tostring(require("lib.follow").walkable(coop.client.env.mem, ${x}, ${y}))`)) === 'true') { side.near = [x, y]; break; }
    }
  }
  if (!side.near) throw new Error('no walkable tile near the trigger for B');
  await teleport(d, d.A, SC.group, SC.map, side.x, side.y);
  const far = FAR.find((f) => !(f.group === SC.group && f.map === SC.map));
  await teleport(d, d.B, far.group, far.map, far.x, far.y);
  await d.connect(); await d.step(60);
  return { d, side };
}

// A steps onto the trigger alone: blocked (story kind), stepped back, and the invitation reaches B (or -1)
async function invite(d, side) {
  await tap(d, d.A, side.key, 22, 12);
  return d.until(async () => (await view(d.B)).startsWith('in:'), { max: 240 });
}

export default async function (t, states) {
  const { row, plan } = findRow();
  t.note(`the scene: trigger row ${row.label ?? `0x${row.addr.toString(16)}`} at ${SC.group}:${SC.map} (${SC.tile}), pre-state vars ${JSON.stringify(plan.vars)}`);
  const { d, side } = await start(states, plan);
  try {
    t.check('both connected, apart: the together gate is closed on A', (await boxb(d.A, 'GATE_CLOSED')) === 1, `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);

    // ---- (1) B busy in its start menu; A invites; B says Later
    await tap(d, d.B, 'START', 4, 40);
    const bMenu = await menuOpen(d.B);
    const fromA = d.A.logs.length;
    const got = await invite(d, side);
    const vb = await view(d.B);
    // the "together mode is on" box may still be up on A: it closes by itself (A presses nothing)
    const calm = await d.until(async () => !(await running(d.A)), { max: 300 });
    const pa = await pos(d.A), va = await view(d.A);
    t.check('(1) A alone on the trigger: the scene does not start, A is stepped back and waits for Player 2',
      calm >= 0 && pa.x === side.x && pa.y === side.y && (await boxb(d.A, 'BLOCKED_KIND')) === 2
      && d.A.hasLog(/story invitation sent to Player 2/, fromA) && va.startsWith('out:Player 2'), `A ${posStr(pa)} ${va}; kind ${await boxb(d.A, 'BLOCKED_KIND')}; script off after ${calm}; log ${d.A.logs.slice(fromA).filter((l) => /invit|story/.test(l)).slice(0, 3).join(' / ')}`);
    t.check('(1) the invitation reaches B while its start menu is open', bMenu && got >= 0 && /^in:Player 1:[^:]+:false\|-$/.test(vb) && (await menuOpen(d.B)),
      `menu open ${bMenu}; after ${got} frames B ${vb}`);
    const fromA1 = d.A.logs.length;
    await d.B.lua('coop.client:invite_answer(false)'); // the portal's Later
    await d.step(30);
    const later = [await view(d.A), await view(d.B)];
    t.check('(1) B says Later: A is told Player 2 cannot come now, and both views clear',
      d.A.hasLog(msgRe('note.invite_cant'), fromA1) && later[0].startsWith('-|') && later[1] === '-|-', `A ${later[0]}, B ${later[1]}`);
    await tap(d, d.B, 'B', 4, 20); await tap(d, d.B, 'B', 4, 30);
    const away = { LEFT: 'RIGHT', RIGHT: 'LEFT', UP: 'DOWN', DOWN: 'UP' }[side.key];
    const a1 = await d.walk(d.A, away, 1), b0 = await pos(d.B);
    const b1 = await d.walk(d.B, 'LEFT', 1), b2 = (b1.x === b0.x) ? await d.walk(d.B, 'RIGHT', 1) : b1;
    t.check('(1) nobody is stuck: A walks away from the trigger, B closes its menu and walks',
      (a1.x !== side.x || a1.y !== side.y) && (b2.x !== b0.x || b2.y !== b0.y) && (await free(d.A)) && (await free(d.B)),
      `A ${posStr(side)} -> ${posStr(a1)}; B ${posStr(b0)} -> ${posStr(b2)}`);
    await d.walk(d.A, side.key, 1); // back beside the trigger
    await d.step(30);

    // ---- (2) a new invitation; B saves meanwhile; Go; together
    const fromA2 = d.A.logs.length;
    const got2 = await invite(d, side);
    t.check('(2) after Later, a new try sends a new invitation', got2 >= 0 && d.A.hasLog(/story invitation sent to Player 2/, fromA2), `after ${got2} frames B ${await view(d.B)}`);
    const saved = await saveFromMenu(d, d.B);
    await d.step(30);
    const vb2 = await view(d.B);
    t.check('(2) B saves from its start menu while invited: the save ends with both free and the invitation still there',
      saved.frames >= 0 && (await free(d.A)) && (await free(d.B)) && vb2.startsWith('in:Player 1:'), `save ${JSON.stringify(saved)}; B ${vb2}; A ${await view(d.A)}`);
    await d.B.lua('coop.client:invite_answer(true)'); // the portal's Go
    await d.step(10);
    const go = await view(d.B);
    // the arrow: a direction when the maps are connected or both on the region map; the FireRed family has no region map places
    // (invite.lua Geo:section), so across unconnected maps there it is nil and the indicator shows the name and the zone only
    t.check("(2) Go: B's indicator shows Player 1 and the zone (and nobody is moved)", /^in:Player 1:[^:]+:true\|Player 1:[^:]+:(\d+|nil)$/.test(go), `B ${go}`);
    await teleport(d, d.B, SC.group, SC.map, ...side.near);
    await d.step(20);
    const near = await view(d.B);
    t.check('(2) B comes near: A is on the screen and the indicator hides, the invitation stays', /^in:Player 1:[^:]+:true\|-$/.test(near), `B ${posStr(await pos(d.B))} ${near}`);
    const fromB = d.B.logs.length;
    // A steps on the trigger; both games are watched from the first frame (a short scene may start and end within the step)
    const ran = { A: false, B: false };
    await d.A.keys(KEY[side.key]);
    let f = 0;
    const both = await d.until(async () => { if ((f += 2) === 22) await d.A.keys(0); ran.A ||= await running(d.A); ran.B ||= await running(d.B); return ran.A && ran.B; }, { max: 600, step: 2 });
    await d.A.keys(0);
    await d.step(60);
    // a scene that only writes its var runs within one frame (Radical Red's): then the var it writes is the proof, in each game
    const vars = Object.entries(plan.vars ?? {});
    const moved = async (e) => { const sb1 = await e.r32(A.gSaveBlock1Ptr); for (const [id, v] of vars) if ((await e.r16(varAddr(sb1, Number(id)))) !== v) return true; return false; };
    const done = { A: ran.A || (await moved(d.A)), B: ran.B || (await moved(d.B)) };
    t.check('(2) together at the trigger: the scene starts in both games (it runs, or its var is written, in each)', done.A && done.B
      && (d.B.hasLog(/story lock-step: \S+ starts in both games/, fromB) || d.A.hasLog(/story lock-step: \S+ starts in both games/, fromA2)),
      `both after ${both} frames (ran A ${ran.A}, B ${ran.B}; done A ${done.A}, B ${done.B}; A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}); B log ${d.B.logs.slice(fromB).filter((l) => /lock-step|story/.test(l)).slice(0, 3).join(' / ')}; A log ${d.A.logs.slice(fromB > 0 ? fromA2 : 0).filter((l) => !/^(@@|__EVAL__)/.test(l)).slice(-8).join(' / ')}`);
    const end = await d.until(async () => (await view(d.A)) === '-|-' && (await view(d.B)) === '-|-', { max: 300 });
    t.check('(2) the scene started: the invitation is cleared on both sides', end >= 0, `A ${await view(d.A)}, B ${await view(d.B)}`);
  } finally { await d.close(); }
}
