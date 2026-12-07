// SPDX-License-Identifier: GPL-3.0-or-later

// joint-save-start-menu: the joint save when both games press START > SAVE together. Two portal windows on
// one PC must not refuse the save ("Right now it is not possible."): the portal's windows each read
// every controller (Settings > Controller, "listen to every controller", on by default), so one press opened the save in both
// games, and each ask met a partner that was not free (its own save questions) or already asking: both refused, every time.
// (1) both games get the same keys on the same frames: both save, as one joint save (the guest joins the host's ask); (2) the
// guest's keys come 20 frames later (the host's ask arrives during the guest's questions): both save; (3) a partner standing in
// its start menu (not saving) still refuses the ask, as before; (4) a partner that closes its start menu a second after the ask
// (within the hold) gets the usual "your partner is saving" and both save.
// Invented memory setup (it does not exist in the game): as in pair-trade.
import { KEY } from '../lib/emu.mjs';
import { tradeDuo, SHINY, ZIG, FILLER, step, UI } from './pair-trade.mjs';
import { joint, synced, lua, tap, free, START_ACTIONS, START_COUNT, START_CURSOR, MENU_ACTION_SAVE } from './joint-save.mjs';

export const title = 'joint save: START > SAVE pressed in both games together (one controller, two windows) saves both';
export const unlocked = true;

const saving = (e) => lua(e, 'coop.client.box:u8("SV_STATE") ~= 0 or coop.client.native_save ~= nil').then((x) => x === 'true');
const idle = (e) => lua(e, 'coop.client.box:u8("SV_STATE") == 0 and coop.client.native_save == nil').then((x) => x === 'true');
const lines = (e, from) => e.logs.slice(from).filter((l) => /joint save|save asked|not saved|trade S/.test(l)).join(' | ');
const JOIN = ['both asked', 'held']; // how the guest joins the host's ask in (1) and (2) (Coop:_save_join)

// Opens the start menu of each game in `who` on the same frames and puts its cursor on SAVE. False when SAVE is not there.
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

// Each game in `plan` ({ e, at }) gets A every 54 frames from frame `at` (SAVE, yes, overwrite yes; up to 12: the English overwrite
// question prints for ~200 frames) until its save message is up;
// then nothing until no game saves and both are free. each(f) runs every frame (the partner's keys). Returns the frames or -1.
async function confirm(d, plan, { max = 1800, each } = {}) {
  for (const g of plan) Object.assign(g, { next: g.at, up: -1, n: 0, on: false });
  for (let f = 0; f < max; f++) {
    for (const g of plan) {
      if (f === g.up) await g.e.keys(0);
      if (!g.on && f === g.next && g.n < 12) { await g.e.keys(KEY.A); g.up = f + 4; g.next = f + 54; g.n++; }
    }
    if (each) await each(f);
    await d.step(1);
    for (const g of plan) if (!g.on) g.on = await saving(g.e);
    if (f % 10 === 9 && plan.every((g) => g.on) && (await idle(d.A)) && (await idle(d.B)) && (await free(d.A)) && (await free(d.B))) return f;
  }
  return -1;
}

// A refused save leaves its game in the start menu: B closes it (in each game whose save is over but that is not free yet; A on a
// text of our script). Returns the presses used, or -1.
async function settle(d, max = 6) {
  for (let i = 0; i < max; i++) {
    const stuck = [];
    for (const e of [d.A, d.B]) if ((await idle(e)) && !(await free(e))) stuck.push(e);
    if (!stuck.length) return i;
    for (const e of stuck) await tap(d, e, (await step(e))?.ui === UI.SAY ? KEY.A : KEY.B, 4, 40);
  }
  return -1;
}

// Opens the start menu of `e` (a START is lost on a frame the field does not read keys: tried again). False when it never opens.
async function openMenu(d, e) {
  for (let i = 0; i < 5; i++) {
    if ((await d.until(() => free(e), { max: 300 })) < 0) return false;
    await tap(d, e, KEY.START, 4, 30);
    if (!(await free(e))) return true;
  }
  return false;
}

export default async function (t, states) {
  const d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)]);
  try {
    t.note('invented setup: both side by side in the Cutter\'s house (pair-trade); "one controller" = the same keys sent to both games');
    const ok = await d.until(() => synced(d), { max: 900 });
    const host = (await lua(d.A, 'coop.client.is_host')) === 'true' ? d.A : d.B, guest = host === d.A ? d.B : d.A;
    t.check('both games together, no joint save yet', ok >= 0 && (await joint(d.A)) === 0 && (await joint(d.B)) === 0,
      `${ok} frames; host ${host.name}; joint save A ${await joint(d.A)}, B ${await joint(d.B)}`);

    for (const [k, lag] of [[1, 0], [2, 20]]) {
      await settle(d);
      const fa = d.A.logs.length, fb = d.B.logs.length, n = (await joint(d.A)) + 1;
      const menu = await toSave(d, [d.A, d.B]);
      const plan = [{ e: host, at: 0 }, { e: guest, at: lag }];
      const f = menu ? await confirm(d, plan) : -1;
      t.check(k === 1 ? '(1) the same keys on the same frames in both games: both save, as one joint save'
        : '(2) the guest\'s keys 20 frames after the host\'s (its questions still up when the host asks): both save, as one joint save',
      f >= 0 && (await joint(d.A)) === n && (await joint(d.B)) === n && d.A.hasLog(new RegExp(`^joint save ${n}$`), fa) &&
        d.B.hasLog(new RegExp(`^joint save ${n}$`), fb) && guest.hasLog(new RegExp(`joins the partner's ask \\(${JOIN[k - 1]}\\)`), guest === d.A ? fa : fb),
      `menu ${menu}, ${f} frames, message up / A presses ${plan.map((g) => `${g.e.name} ${g.on}/${g.n}`).join(', ')}; net ${d.net ? 'simulated' : 'none'}; joint A ${await joint(d.A)} B ${await joint(d.B)}; A: ${lines(d.A, fa)} || B: ${lines(d.B, fb)}`);
    }

    { // (3) the partner stands in its start menu the whole time: the ask is refused (after the hold), nothing is saved
      await settle(d);
      const fa = host.logs.length, fb = guest.logs.length, n = await joint(d.A);
      const menu = (await openMenu(d, guest)) && (await toSave(d, [host]));
      const f = menu ? await confirm(d, [{ e: host, at: 0 }], { max: 1200 }) : -1; // the message up to ~650 frames, then the hold
      const back = await settle(d);
      t.check('(3) a partner standing in its start menu refuses the ask ("busy"), nothing saved, both free again',
        back >= 0 && (await joint(d.A)) === n && (await joint(d.B)) === n && host.hasLog(/^joint save not possible: the partner said busy/, fa) &&
          guest.hasLog(/^save asked by the partner: busy/, fb),
        `menu ${menu}, presses ${back}; joint A ${await joint(d.A)} B ${await joint(d.B)}; ${host.name}: ${lines(host, fa)} || ${guest.name}: ${lines(guest, fb)}`);
    }

    { // (4) the partner closes its start menu within the hold: the usual joint save from our script
      await settle(d);
      const fa = host.logs.length, fb = guest.logs.length, n = (await joint(d.A)) + 1;
      const menu = (await openMenu(d, guest)) && (await toSave(d, [host]));
      let asked = -1, closed = -1, said = -100;
      const each = async (f) => { // B one second after the host's ask reached the guest (it is held there), then A on our script's texts
        if (closed < 0 && asked < 0 && f > 54 && (await saving(host))) asked = f;
        if (closed < 0 && asked >= 0 && f - asked >= 60) { closed = f; await guest.keys(KEY.B); }
        else if (f === closed + 4) await guest.keys(0);
        else if (closed >= 0 && f % 10 === 0 && f - said >= 20) {
          const st = await step(guest);
          if (st && st.ui === UI.SAY) { said = f; await guest.keys(KEY.A); }
        } else if (f === said + 4) await guest.keys(0);
      };
      const f = menu ? await confirm(d, [{ e: host, at: 0 }], { each }) : -1;
      t.check('(4) a partner who closes its start menu 1 s after the ask (within the hold) gets "your partner is saving": both save',
        f >= 0 && (await joint(d.A)) === n && (await joint(d.B)) === n && guest.hasLog(/^trade S save: saved/, fb),
        `menu ${menu}, asked at ${asked}, menu closed at ${closed}, ${f} frames; joint A ${await joint(d.A)} B ${await joint(d.B)}; ${host.name}: ${lines(host, fa)} || ${guest.name}: ${lines(guest, fb)}`);
    }
  } finally { await d.close(); }
}
