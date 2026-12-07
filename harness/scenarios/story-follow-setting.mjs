// SPDX-License-Identifier: GPL-3.0-or-later

// story-follow-setting: the `story_follow` setting ("Juntos en un momento de historia") on a
// hack's own one-time scene. story-follow/story-lockstep-house drive it on Emerald's Littleroot only; this twin uses the hack's own coordinate trigger
// (PLACE.inviteScene, the row story-invitation-hack-scene uses), so it runs on Radical Red 4.1.
//   (1) "auto" (the default): together on one screen, A steps on the trigger: nobody is asked, the scene starts in both games.
//   (2) "ask": the same step. A is held on the trigger tile ("Waiting for Player 2 to accept..."), B is asked ("Go on?") and the
//       scene starts in NEITHER game while B has not answered. B says Go and the scene starts in both with no new step.
//   (3) "ask", B says Later: A is told B cannot come now, the scene never starts, and nobody is stuck.
// Invented setup (it does not exist in the game): the row's pre-state (story-pre.mjs) written in both games and both players put
// beside the trigger by the bench's teleport (story-case.mjs, as the sweep and story-invitation-hack-scene do).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr } from '../lib/game.mjs';
import { PLACE, REC } from '../lib/addr.mjs';
import { msgRe } from '../lib/msg.mjs';
import { applyPre, teleport, offValue, FAR, varAddr } from '../lib/story-case.mjs';
import { loadGame } from '../../tools/story-lib.mjs';
import { scan } from '../../tools/story-scan.mjs';
import { planRow } from '../../tools/story-pre.mjs';

export const title = 'story_follow on the hack\'s own scene: "auto" starts it in both, "ask" holds A until B says Go (Later keeps it from starting)';

export function skip() {
  if (!PLACE.inviteScene) return `story-follow-setting needs a hack's own trigger scene in its data (PLACE.inviteScene); the active ROM is ${REC.id} (story-follow/story-lockstep-house cover Emerald)`;
  return undefined;
}

const SC = PLACE.inviteScene;
const STATUS = A.sGlobalScriptContextStatus;
const NEIGH = [[0, 1, 'UP'], [0, -1, 'DOWN'], [1, 0, 'LEFT'], [-1, 0, 'RIGHT']]; // from (tx+dx, ty+dy) the key that steps onto the trigger
const tap = async (d, e, key, hold = 4, after = 0) => { await e.keys(KEY[key]); await d.step(hold); await e.keys(0); await d.step(after); };
const running = async (e) => (await e.r8(STATUS)) !== 2;
const free = async (e) => !(await running(e)) && (await e.r8(A.sLockFieldControls)) === 0;
const boxb = async (e, n) => Number(await e.lua(`return coop.client.box:u8("${n}")`));
// the invitation the portal would draw: "in:<text>" for the asked player, "out:<text>" for the one who waits, "-" none
const view = (e) => e.lua(`local i = (coop.client.view or {}).invite
  return i and ((i.out and "out" or "in") .. ":" .. tostring(i.text or i.zone)) or "-"`);

function findRow() {
  const g = loadGame(REC.id), res = scan(g);
  const row = res.rows.find((r) => r.src === 'trigger' && r.mapKey === `${SC.group}.${SC.map}` && r.tx === SC.tile[0] && r.ty === SC.tile[1]);
  if (!row) throw new Error(`no trigger row at ${SC.group}:${SC.map} (${SC.tile}) in the scan`);
  let plan = planRow(g, row);
  const frameVars = {};
  for (const q of res.rows) if (q.src === 'frame' && q.mapKey === row.mapKey) (frameVars[q.var] ??= []).push(q.val);
  for (const [v, vals] of Object.entries(frameVars)) {
    const cur = plan.vars?.[v] ?? 0;
    if (vals.includes(cur)) plan = { ...plan, vars: { ...plan.vars, [v]: offValue({ val: cur, busy: vals }) } };
  }
  return { row, plan };
}

const walkable = (d, x, y) => d.A.lua(`return tostring(require("lib.follow").walkable(coop.client.env.mem, ${x}, ${y}))`);

// A beside the trigger and B near A (both on the trigger's map, on one screen), connected, the rule set through the host
async function start(states, plan, mode) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, checkpoints: false });
  await Promise.all([d.A.lua('coop.client:install()'), d.B.lua('coop.client:install()')]);
  await d.step(30);
  await Promise.all([applyPre(d.A, plan), applyPre(d.B, plan)]);
  const [tx, ty] = SC.tile;
  await teleport(d, d.A, SC.group, SC.map, tx, ty);
  let side = null;
  for (const [dx, dy, key] of NEIGH) {
    if ((await walkable(d, tx + dx, ty + dy)) === 'true') { side = { x: tx + dx, y: ty + dy, key }; break; }
  }
  if (!side) throw new Error(`no walkable tile beside the trigger ${tx},${ty}`);
  for (let r = 2; r <= 4 && !side.near; r++) {
    for (const [dx, dy] of [[0, r], [r, 0], [-r, 0], [0, -r], [r, r], [-r, r], [r, -r], [-r, -r]]) {
      const x = side.x + dx, y = side.y + dy;
      if (x === tx && y === ty) continue;
      if ((await walkable(d, x, y)) === 'true') { side.near = [x, y]; break; }
    }
  }
  if (!side.near) throw new Error('no walkable tile near the trigger for B');
  await teleport(d, d.A, SC.group, SC.map, side.x, side.y);
  const far = FAR.find((f) => !(f.group === SC.group && f.map === SC.map));
  await teleport(d, d.B, far.group, far.map, far.x, far.y);
  await d.connect(); await d.step(60);
  if (mode !== 'auto') { await d.A.lua(`coop.client:set_rule("story_follow", "${mode}")`); await d.step(30); }
  await teleport(d, d.B, SC.group, SC.map, ...side.near);
  await d.step(60);
  return { d, side };
}

// the scene's var(s) written in a game (a scene that only writes its var runs within one frame on Radical Red)
const movedVars = async (e, plan) => {
  const sb1 = await e.r32(A.gSaveBlock1Ptr);
  for (const [id, v] of Object.entries(plan.vars ?? {})) if ((await e.r16(varAddr(sb1, Number(id)))) !== v) return true;
  return false;
};

// A steps onto the trigger, both games watched from the first frame: which ran the scene (or wrote its var)
async function step(d, side, plan, frames = 400, press = true) {
  const ran = { A: false, B: false }, asked = { B: false };
  if (press) await d.A.keys(KEY[side.key]);
  let f = 0;
  await d.until(async () => {
    if (press && (f += 2) === 22) await d.A.keys(0);
    ran.A ||= await running(d.A); ran.B ||= await running(d.B);
    asked.B ||= (await view(d.B)).startsWith('in:');
    return ran.A && ran.B;
  }, { max: frames, step: 2 });
  await d.A.keys(0);
  await d.step(60);
  return { A: ran.A || (await movedVars(d.A, plan)), B: ran.B || (await movedVars(d.B, plan)), asked: asked.B };
}

export default async function (t, states) {
  const { row, plan } = findRow();
  t.note(`the scene: trigger row ${row.label ?? `0x${row.addr.toString(16)}`} at ${SC.group}:${SC.map} (${SC.tile}), pre-state vars ${JSON.stringify(plan.vars)}`);

  // ---- (1) "auto": together on one screen, nobody is asked
  {
    const { d, side } = await start(states, plan, 'auto');
    try {
      const rule = [await d.A.lua('return coop.client:_rules().story_follow'), await d.B.lua('return coop.client:_rules().story_follow')];
      const nearOk = (await boxb(d.A, 'GATE_CLOSED')) === 0;
      const fromA = d.A.logs.length, fromB = d.B.logs.length;
      const r = await step(d, side, plan);
      t.check('(1) "auto": together on one screen, A steps on the trigger: the scene starts in both games and B is never asked',
        rule[0] === 'auto' && rule[1] === 'auto' && nearOk && r.A && r.B && !r.asked
        && (d.A.hasLog(/story lock-step: \S+ starts in both games/, fromA) || d.B.hasLog(/story lock-step: \S+ starts in both games/, fromB)),
        `rule A ${rule[0]} B ${rule[1]}; gate closed ${!nearOk}; ran A ${r.A} B ${r.B}; B asked ${r.asked}; A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}; log ${d.A.logs.slice(fromA).filter((l) => /lock-step|story/.test(l)).slice(0, 3).join(' / ')}`);
    } finally { await d.close(); }
  }

  // ---- (2) and (3) "ask"
  for (const answer of ['go', 'later']) {
    const { d, side } = await start(states, plan, 'ask');
    const tag = answer === 'go' ? '(2)' : '(3)';
    try {
      const rule = await d.B.lua('return coop.client:_rules().story_follow');
      const fromA = d.A.logs.length;
      const r = await step(d, side, plan, 240);
      // the asked player's view must show the question, the asker's the wait
      const va = await view(d.A), vb = await view(d.B);
      const pa = await pos(d.A);
      t.check(`${tag} "ask" (the host's, in force in B): together on one screen, A steps on the trigger: A waits, B is asked, the scene starts in neither game`,
        rule === 'ask' && !r.A && !r.B && /^out:Waiting for Player 2 to accept/.test(va) && /^in:.*Go on\?/.test(vb)
        && pa.x === SC.tile[0] && pa.y === SC.tile[1],
        `B's rule ${rule}; ran A ${r.A} B ${r.B}; A ${posStr(pa)} ${va}; B ${vb}; `);
      const fromA1 = d.A.logs.length;
      if (answer === 'go') {
        await d.B.lua('coop.client:invite_answer(true)');
        await d.step(30);
        const r2 = await step(d, side, plan, 400, false);
        t.check('(2) B says Go: the scene starts in both games with no new step, and the question is cleared',
          r2.A && r2.B && (d.A.hasLog(/story lock-step: \S+ starts in both games/, fromA1) || d.B.hasLog(/story lock-step: \S+ starts in both games/, 0))
          && (await view(d.A)) === '-' && (await view(d.B)) === '-',
          `ran A ${r2.A} B ${r2.B}; A ${await view(d.A)} B ${await view(d.B)}; log ${d.A.logs.slice(fromA1).filter((l) => /lock-step|story|accept/.test(l)).slice(0, 3).join(' / ')}`);
      } else {
        await d.B.lua('coop.client:invite_answer(false)');
        await d.step(40);
        const r2 = { A: await movedVars(d.A, plan), B: await movedVars(d.B, plan) };
        const away = { LEFT: 'RIGHT', RIGHT: 'LEFT', UP: 'DOWN', DOWN: 'UP' }[side.key];
        const a1 = await d.walk(d.A, away, 1);
        const b0 = await pos(d.B);
        const b1 = await d.walk(d.B, away === 'UP' ? 'DOWN' : 'UP', 1);
        t.check('(3) B says Later: A is told Player 2 cannot go on, the scene never starts, both views clear and nobody is stuck',
          d.A.hasLog(msgRe('note.cant_go_on'), fromA1) && !r2.A && !r2.B && (await view(d.A)) === '-' && (await view(d.B)) === '-'
          && (a1.x !== SC.tile[0] || a1.y !== SC.tile[1]) && (b1.x !== b0.x || b1.y !== b0.y) && (await free(d.A)) && (await free(d.B)),
          `told ${d.A.hasLog(msgRe('note.cant_go_on'), fromA1)}; free ${await free(d.A)} ${await free(d.B)}; vars moved A ${r2.A} B ${r2.B}; A ${await view(d.A)} B ${await view(d.B)}; A ${posStr(await pos(d.A))}; B ${posStr(b0)} -> ${posStr(b1)}`);
      }
    } finally { await d.close(); }
  }
}
