// SPDX-License-Identifier: GPL-3.0-or-later

// mixed-cut-gift: the guest (B) is the sender and its connection, or the host's, drops in the middle. Two menu gifts (a Pokemon,
// an item) cut at the commit, then a gym leader's TM (a delivery) cut on the way up from B and on the way down to A. Whatever was
// given is in exactly one game, or in both for the TM, never twice. Known: with a 0.1.0-alpha.1 relay (no `ga`) the TM that was on
// its way up when B dropped never reaches A, with either build as B. Meant for two builds (COOP_SERVER, COOP_LUA_A / COOP_LUA_B).
import { bagCount, runScript } from '../lib/game.mjs';
import { KEY } from '../lib/emu.mjs';
import { PLACE } from '../lib/addr.mjs';
import { bothAt, SENT_GIFT, giftSetup } from './shared-hm-tm-key-items.mjs';
import { synced, lua, tap } from './joint-save.mjs';
import { ITEM, SHINY, ZIG, FILLER, PARTY_COUNT, readMon, talk, drive, last, settled, setPocket, tradeDuo, refusesTrades } from './pair-trade.mjs';

export const title = 'the guest sends and a connection drops: a gift and a delivery arrive once or not at all';
export const unlocked = true;
export const skip = () => (process.env.COOP_LUA_A || process.env.COOP_LUA_B || process.env.COOP_MIXED ? undefined
  : 'two builds: set COOP_LUA_A / COOP_LUA_B (or COOP_MIXED=1 to run it with one build)');

const together = (d) => d.until(async () => (await lua(d.A, 'coop.client:_partner_ok()')) === 'true' &&
  (await lua(d.B, 'coop.client:_partner_ok()')) === 'true' && (await lua(d.B, 'coop.client.obj_id')) !== 'nil', { max: 1800 });
const has = async (e, mon) => { let n = 0; for (let i = 0; i < await e.r8(PARTY_COUNT); i++) if ((await readMon(e, i)).pid === mon.pid) n++; return n; };

export default async function (t, states) {
  let d = await tradeDuo(states, [FILLER(1)], [SHINY, ZIG], async (x) => { await setPocket(x.B, [[ITEM.POTION, 3]]); await setPocket(x.A, []); });
  try {
    await d.until(() => synced(d), { max: 600 });
    await d.step(300);
    const zig = await readMon(d.B, 1);
    const refused = await refusesTrades(d);
    if (refused) t.note('two versions of the app: the two menu gifts are refused (trade-other-build), so there is nothing to cut');
    for (const c of refused ? [] : [{ what: 'the Pokemon, B cut as it commits', menu: { menu: 1, party: [1] }, who: 'B', dir: 'up' },
      { what: 'the item, A cut with the commit on its way', menu: { menu: 2 }, who: 'A', dir: 'down' }]) {
      const ready = await together(d);
      const trap = d.net.trap(d[c.who], c.dir, /"t":"tc"/);
      let cut = false;
      const started = await talk(d, d.B, 'LEFT');
      const used = await drive(d, new Map([[d.B, { ...c.menu }], [d.A, { ask: [true] }]]),
        { max: 9000, each: async () => { if (trap.hit && !cut) { d.net.cut(d[c.who]); cut = true; } } });
      const back = await together(d);
      await d.step(900);
      const open = await settled(d);
      const n = c.menu.menu === 1 ? [await has(d.A, zig), await has(d.B, zig)] : [await bagCount(d.A, ITEM.POTION), await bagCount(d.B, ITEM.POTION)];
      const once = c.menu.menu === 1 ? n[0] + n[1] === 1 : n[0] + n[1] === 3;
      t.check(`${c.what}: it is in exactly one game (nothing lost or doubled)`, cut && once && back >= 0,
        `ready ${ready}, start ${started}, ${used} frames, together ${back}; A ${n[0]} B ${n[1]}; journals ${open}; A ${await last(d.A)}; B ${await last(d.B)}`);
    }
  } finally { await d.close(); }

  const g = SENT_GIFT;
  if (!g) { t.note('no delivery gift on this game'); return; }
  for (const c of [{ what: 'B cut as it sends the TM', who: 'B', dir: 'up' }, { what: 'A cut with the TM on its way', who: 'A', dir: 'down' }]) {
    d = await bothAt(states, g.group, g.map, g.b, g.a, giftSetup(g));
    try {
      await d.until(() => synced(d), { max: 600 });
      const fromA = d.A.logs.length, fromB = d.B.logs.length;
      const trap = d.net.trap(d[c.who], c.dir, /"t":"gf"/);
      await tap(d, d.B, KEY[g.face]);
      let cut = false;
      const drop = async () => { if (trap.hit && !cut) { d.net.cut(d[c.who]); cut = true; } };
      await runScript(d, d.B, { key: async () => { await drop(); return KEY.A; } });
      await d.until(async () => { await drop(); return cut; }, { max: 600 });
      await d.until(async () => (await synced(d)) && (await bagCount(d.A, g.item)) === 1, { max: 1800 });
      await d.step(600);
      const n = [await bagCount(d.A, g.item), await bagCount(d.B, g.item)];
      const said = [...d.B.logs.slice(fromB), ...d.A.logs.slice(fromA)].filter((l) => !/@@coop-status/.test(l) && /deliver|dropped|gift/i.test(l));
      t.check(`${c.what}: the partner gets it exactly once`, cut && n[0] === 1 && n[1] === 1, `A ${n[0]} B (giver) ${n[1]}; ${said.join(' | ').slice(0, 400) || 'no log'}`);
    } finally { await d.close(); }
  }
}
