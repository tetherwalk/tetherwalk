// SPDX-License-Identifier: GPL-3.0-or-later

// trio-peers-core: the Lua peers core with three emulator hosts in one trio room. (1) The three
// join (seats 0, 1, 2) and see each other, synced; (2) A saves from its start menu: B and C follow, joint save 1 in all three;
// (3) C's connection drops (its client is held away); (4) A and B save without C: joint save 2 in both, C still at 1;
// (5) C's client comes back by itself into seat 2: the three are together again and nobody is sent back to a save; (6) C, a guest,
// saves from its start menu: the next joint save (3) is past both numbers, in all three.
// Self-contained: it builds its third host from Duo and Emu, so it imports nothing the public export leaves out.
export const unlocked = true;
import { Emu, KEY, LUA_MAIN } from '../lib/emu.mjs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { tap, free, lua, joint, START_ACTIONS, START_COUNT, START_CURSOR, MENU_ACTION_SAVE } from './joint-save.mjs';
import { step, UI } from './pair-trade.mjs';
import { msgAny } from '../lib/msg.mjs';

export const title = 'Three hosts join a trio room, save together, save with two while one is away, and the third rejoins';

const tail = (e) => e.logs.filter((l) => !l.startsWith('@@')).slice(-10).join(' / ');
const synced = async (es) => { for (const e of es) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };
const present = (e, s) => lua(e, `coop.client.peers and coop.client.peers[${s}].present`);
const facts = (e) => e.lua(`local c = coop.client
  local p = {}
  for s = 0, 2 do local x = c.peers and c.peers[s]; p[#p + 1] = s == c.seat and "me" or tostring(x and x.present) end
  return string.format("seat %s, peers %s, synced %s, reload %s, joint %s", tostring(c.seat), table.concat(p, "/"), tostring(c:_synced()),
    tostring(c.must_reload), tostring(c:_n()))`);

// The three emulators on one relay (as Duo.start, plus C)
async function start(states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  d.C = await Emu.start({ name: 'C', scripts: [LUA_MAIN] });
  d.ports.set(d.C, await d.net.portFor(d.C));
  await d.C.load(states.route102);
  await checkpointsOn(d.C);
  await d.C.lua('coop.client:set_rule("dialogue", "either")');
  await d.C.lua('require("lib.partner").APART = false; return "ok"');
  await d.C.lua('require("lib.coop").FOURTH_CARD = false; return "ok"'); // A bench state with no starter, not about the starter
  await d.step(30);
  return d;
}

// `e` saves from its start menu (joint-save's saveFromMenu, with every other present game following: each gets A on its texts) until all
// are free again. Returns { asked, frames }.
async function saveFromMenu(d, e, others, { max = 3000 } = {}) {
  const from = e.logs.length;
  if ((await d.until(() => free(e), { max: 600 })) < 0) return { asked: false, frames: -1 };
  await tap(d, e, KEY.START, 4, 30);
  if (START_CURSOR) {
    const n = await e.r8(START_COUNT);
    const want = [...(await e.rr(START_ACTIONS, 9))].slice(0, n).indexOf(MENU_ACTION_SAVE);
    if (want < 0) return { asked: false, frames: -1 };
    for (let i = 0; i < 9 && (await e.r8(START_CURSOR)) !== want; i++) await tap(d, e, KEY.DOWN, 4, 10);
    await tap(d, e, KEY.A, 4, 60);
  } else { await d.step(40); await tap(d, e, KEY.START, 8, 60); }
  const started = async () => (await lua(e, 'coop.client.box:u8("SV_STATE") ~= 0 or coop.client.native_save ~= nil')) === 'true' ||
    e.hasLog(msgAny(['note.save_partner_cant'], ['joint save']), from);
  let asked = false;
  for (let i = 0; i < 8 && !(asked = await started()); i++) await tap(d, e, KEY.A, 4, 50);
  const said = new Map(others.map((o) => [o, -100]));
  for (let f = 0; f <= max; f += 10) {
    let busy = false, tapped = false;
    for (const o of others) {
      const st = await step(o);
      if (st) busy = true;
      if (st && st.ui === UI.SAY && f - said.get(o) >= 20) { said.set(o, f); await tap(d, o, KEY.A); tapped = true; }
    }
    if (tapped) continue;
    if (!busy && (await lua(e, 'coop.client.native_save == nil and coop.client.box:u8("SV_STATE") == 0')) === 'true' &&
      (await free(e)) && (await Promise.all(others.map(free))).every(Boolean)) return { asked: asked || e.hasLog(/^joint save/, from), frames: f };
    await d.step(10);
  }
  return { asked, frames: -1 };
}

export default async function (t, states) {
  const d = await start(states);
  try {
    const { A, B, C } = d;
    // (1) A makes a trio room (create n:3), B and C join
    await A.lua(`coop.host("127.0.0.1", ${d.ports.get(A)}, 3)`);
    if ((await d.until(async () => (await lua(A, 'coop.client.room')) !== 'nil', { max: 300 })) < 0) throw new Error('A gets no trio room code');
    const code = await lua(A, 'coop.client.room');
    await B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(B)})`);
    await d.step(60);
    await C.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(C)})`);
    const met = await d.until(() => synced(d.all), { max: 1200 });
    const seats = await Promise.all(d.all.map((e) => lua(e, 'coop.client.seat')));
    t.check('(1) three hosts join one trio room in seats 0, 1 and 2, and all three are together (synced)',
      met >= 0 && seats.join() === '0,1,2' && (await lua(A, 'coop.client.trio')) === 'true' && (await joint(A)) === 0,
      `${met} frames; seats ${seats}; ${(await Promise.all(d.all.map(facts))).join(' | ')}`);

    // (2) the joint save with three: A coordinates, B and C follow
    let from = d.all.map((e) => e.logs.length);
    let r = await saveFromMenu(d, A, [B, C]);
    let logs = d.all.every((e, i) => e.hasLog(/^joint save 1$/, from[i]));
    const room = d.srv.rooms.get(code);
    t.check('(2) A saves from its start menu: B and C follow and all three save as joint save 1',
      r.asked && r.frames >= 0 && logs && (await joint(A)) === 1 && (await joint(B)) === 1 && (await joint(C)) === 1,
      `${r.frames} frames, asked ${r.asked}, logs ${logs}; joint ${await joint(A)}/${await joint(B)}/${await joint(C)}; A: ${tail(A)}; B: ${tail(B)}; C: ${tail(C)}`);
    t.check('(2) the relay keeps joint save 1 for the three seats', !!room && room.saved.every((x) => x === 1), JSON.stringify(room?.saved));

    // (3) C's connection drops; its client is held away until (5)
    await C.lua('coop.client._may_reconnect = function() return false end; return "ok"');
    d.net.cut(C);
    const gone = await d.until(async () => (await present(A, 2)) === 'false' && (await present(B, 2)) === 'false', { max: 600 });
    t.check('(3) C drops: A and B see seat 2 away and stay together', gone >= 0 && (await synced([A, B])),
      `${gone} frames; ${(await Promise.all(d.all.map(facts))).join(' | ')}`);

    from = d.all.map((e) => e.logs.length);
    r = await saveFromMenu(d, A, [B]);
    logs = A.hasLog(/^joint save 2$/, from[0]) && B.hasLog(/^joint save 2$/, from[1]);
    t.check('(4) with C away A and B save as joint save 2; C\'s game is still at 1',
      r.asked && r.frames >= 0 && logs && (await joint(A)) === 2 && (await joint(B)) === 2 && (await joint(C)) === 1,
      `${r.frames} frames, asked ${r.asked}, logs ${logs}; joint ${await joint(A)}/${await joint(B)}/${await joint(C)}; A: ${tail(A)}; B: ${tail(B)}`);

    // (5) C's client comes back by itself (every RECONNECT_EVERY frames) into its seat
    await C.lua('coop.client._may_reconnect = nil; return "ok"');
    const back = await d.until(async () => (await present(A, 2)) === 'true' && (await synced(d.all)), { max: 1800 });
    const reload = await Promise.all(d.all.map((e) => lua(e, 'coop.client.must_reload')));
    t.check('(5) C rejoins seat 2 by itself: the three are together again and nobody goes back to a save',
      back >= 0 && (await lua(C, 'coop.client.seat')) === '2' && reload.every((x) => x === 'false' || x === 'nil'),
      `${back} frames; reload ${reload}; ${(await Promise.all(d.all.map(facts))).join(' | ')}; C: ${tail(C)}`);

    // (6) C, a guest, coordinates the next joint save: 3, past A's and B's 2 and its own 1
    from = d.all.map((e) => e.logs.length);
    r = await saveFromMenu(d, C, [A, B]);
    logs = d.all.every((e, i) => e.hasLog(/^joint save 3$/, from[i]));
    t.check('(6) C saves from its start menu: A and B follow and all three save as joint save 3',
      r.asked && r.frames >= 0 && logs && (await joint(A)) === 3 && (await joint(B)) === 3 && (await joint(C)) === 3,
      `${r.frames} frames, asked ${r.asked}, logs ${logs}; joint ${await joint(A)}/${await joint(B)}/${await joint(C)}; A: ${tail(A)}; B: ${tail(B)}; C: ${tail(C)}`);
  } finally { await d.close(); }
}
