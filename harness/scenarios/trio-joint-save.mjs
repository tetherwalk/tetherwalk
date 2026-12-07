// SPDX-License-Identifier: GPL-3.0-or-later

// trio-joint-save: the trio's joint save when START > SAVE is pressed in several games together.
// Three portal windows on one PC read every controller (`listen_all`), so one press opens the save in every game at once. On
// the trio each crossing ask met a partner that was asking too, and every game was refused. joint-save-start-menu is the same guard for the duo.
// (1) the three games get the same keys on the same frames: all three save, as one joint save (the host's ask leads, seats 1 and 2
// join it); (2) seats 1 and 2 get their keys 20 frames after the host's (the host's ask reaches them in their own save questions):
// all three save; (3) only the host and seat 1 press (two windows on one PC, the third player elsewhere): seat 1 joins the host's
// ask, seat 2 follows from our script, all three save; (4) only seats 1 and 2 press (the host elsewhere): seat 2 joins seat 1's
// ask, the host follows from our script, all three save.
// Self-contained: the three hosts are built from Duo and Emu (as trio-peers-core).
export const unlocked = true;
import { Emu, KEY, LUA_MAIN } from '../lib/emu.mjs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { tap, free, lua, joint, START_ACTIONS, START_COUNT, START_CURSOR, MENU_ACTION_SAVE } from './joint-save.mjs';
import { step, UI } from './pair-trade.mjs';

export const title = 'trio joint save: START > SAVE pressed in two or three games together (one controller, three windows) saves all three';

const synced = async (es) => { for (const e of es) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };
const saving = (e) => lua(e, 'coop.client.box:u8("SV_STATE") ~= 0 or coop.client.native_save ~= nil').then((x) => x === 'true');
const idle = (e) => lua(e, 'coop.client.box:u8("SV_STATE") == 0 and coop.client.native_save == nil').then((x) => x === 'true');
const lines = (e, from) => e.logs.slice(from).filter((l) => /joint save|save asked|not saved|trade S/.test(l)).join(' | ');

async function start(states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  d.C = await Emu.start({ name: 'C', scripts: [LUA_MAIN] });
  d.ports.set(d.C, await d.net.portFor(d.C));
  await d.C.load(states.route102);
  await checkpointsOn(d.C);
  await d.C.lua('coop.client:set_rule("dialogue", "either")');
  await d.C.lua('require("lib.partner").APART = false; return "ok"');
  await d.C.lua('require("lib.coop").FOURTH_CARD = false; return "ok"');
  await d.step(30);
  return d;
}

// Opens the start menu of each game in `who` on the same frames and puts its cursor on SAVE (joint-save-start-menu's toSave, for any games)
async function toSave(d, who) {
  for (const e of who) await e.keys(KEY.START);
  await d.step(4);
  for (const e of who) await e.keys(0);
  await d.step(30);
  for (let i = 0; i < 9; i++) {
    const off = [];
    for (const e of who) {
      const want = [...(await e.rr(START_ACTIONS, 9))].slice(0, await e.r8(START_COUNT)).indexOf(MENU_ACTION_SAVE);
      if (want < 0) return false;
      if ((await e.r8(START_CURSOR)) !== want) off.push(e);
    }
    if (!off.length) return true;
    for (const e of off) await e.keys(KEY.DOWN);
    await d.step(4);
    for (const e of off) await e.keys(0);
    await d.step(10);
  }
  return false;
}

// Each game in `plan` ({ e, at }) gets A every 54 frames from frame `at` until its save message is up (joint-save-start-menu's confirm); a game of
// d.all outside the plan gets A on our script's texts (it follows the save). Done when every game is idle and free. Frames or -1.
async function confirm(d, plan, { max = 2400 } = {}) {
  for (const g of plan) Object.assign(g, { next: g.at, up: -1, n: 0, on: false });
  const rest = d.all.filter((e) => !plan.some((g) => g.e === e));
  const said = new Map(rest.map((e) => [e, -100]));
  for (let f = 0; f < max; f++) {
    for (const g of plan) {
      if (f === g.up) await g.e.keys(0);
      if (!g.on && f === g.next && g.n < 12) { await g.e.keys(KEY.A); g.up = f + 4; g.next = f + 54; g.n++; }
    }
    if (f % 10 === 0) {
      for (const e of rest) {
        const st = await step(e);
        if (st && st.ui === UI.SAY && f - said.get(e) >= 20) { said.set(e, f); await e.keys(KEY.A); }
      }
    } else if (f % 10 === 4) for (const e of rest) await e.keys(0);
    await d.step(1);
    for (const g of plan) if (!g.on) g.on = await saving(g.e);
    if (f % 10 === 9 && plan.every((g) => g.on)) {
      let done = true;
      for (const e of d.all) if (!(await idle(e)) || !(await free(e))) { done = false; break; }
      if (done) return f;
    }
  }
  return -1;
}

// A refused save leaves its game in the start menu: B closes it (A on a text of our script). Presses used, or -1.
async function settle(d, max = 6) {
  for (let i = 0; i < max; i++) {
    const stuck = [];
    for (const e of d.all) if ((await idle(e)) && !(await free(e))) stuck.push(e);
    if (!stuck.length) return i;
    for (const e of stuck) await tap(d, e, (await step(e))?.ui === UI.SAY ? KEY.A : KEY.B, 4, 40);
  }
  return -1;
}

export default async function (t, states) {
  const d = await start(states);
  try {
    const { A, B, C } = d;
    t.note('"one controller" = the same keys sent to the games in the case (the portal windows of one PC each read every pad)');
    await A.lua(`coop.host("127.0.0.1", ${d.ports.get(A)}, 3)`);
    if ((await d.until(async () => (await lua(A, 'coop.client.room')) !== 'nil', { max: 300 })) < 0) throw new Error('A gets no trio room code');
    const code = await lua(A, 'coop.client.room');
    await B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(B)})`);
    await d.step(60);
    await C.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(C)})`);
    const met = await d.until(() => synced(d.all), { max: 1200 });
    const seats = await Promise.all(d.all.map((e) => lua(e, 'coop.client.seat')));
    t.check('the three in one trio room (seats 0, 1, 2), together, no joint save yet',
      met >= 0 && seats.join() === '0,1,2' && (await joint(A)) === 0, `${met} frames; seats ${seats}; joint ${await joint(A)}`);

    const cases = [
      { plan: [[A, 0], [B, 0], [C, 0]], joins: [[B, 'both asked'], [C, 'both asked']],
        what: '(1) the same keys on the same frames in all three games: all three save, as one joint save (the host\'s ask leads)' },
      { plan: [[A, 0], [B, 20], [C, 20]], joins: [[B, 'held'], [C, 'held']],
        what: '(2) seats 1 and 2 get the keys 20 frames after the host (its ask reaches them in their questions): all three save' },
      { plan: [[A, 0], [B, 0]], joins: [[B, 'both asked']], follows: C,
        what: '(3) the host and seat 1 on the same frames, seat 2 free: seat 1 joins the host\'s ask, seat 2 follows, all three save' },
      { plan: [[B, 0], [C, 0]], joins: [[C, 'both asked']], follows: A,
        what: '(4) seats 1 and 2 on the same frames, the host free: seat 2 joins seat 1\'s ask, the host follows, all three save' },
    ];
    for (const c of cases) {
      await settle(d);
      await d.until(async () => (await Promise.all(d.all.map(free))).every(Boolean), { max: 600 });
      const from = d.all.map((e) => e.logs.length), n = (await joint(A)) + 1;
      const at = (e) => from[d.all.indexOf(e)];
      const menu = await toSave(d, c.plan.map(([e]) => e));
      const plan = c.plan.map(([e, a]) => ({ e, at: a }));
      const f = menu ? await confirm(d, plan) : -1;
      const nums = await Promise.all(d.all.map(joint));
      const ok = f >= 0 && nums.every((x) => x === n) && d.all.every((e) => e.hasLog(new RegExp(`^joint save ${n}$`), at(e)))
        && c.joins.every(([e, why]) => e.hasLog(new RegExp(`joins the partner's ask \\(${why}\\)`), at(e)))
        && (!c.follows || c.follows.hasLog(/^trade S save: saved/, at(c.follows)));
      t.check(c.what, ok, `menu ${menu}, ${f} frames; message up / A presses ${plan.map((g) => `${g.e.name} ${g.on}/${g.n}`).join(', ')}; `
        + `net ${d.cfg ? 'simulated' : 'none'}; joint ${nums.join('/')} (want ${n}); `
        + d.all.map((e) => `${e.name}: ${lines(e, at(e))}`).join(' || '));
    }
  } finally { await d.close(); }
}
