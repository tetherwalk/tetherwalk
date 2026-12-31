// SPDX-License-Identifier: GPL-3.0-or-later

// together-rule-talk: "together" rule, by talking. With the partner on another map, a gym leader and a trainer who is spoken to
// do not start: no battle, no script left running, a notice, and the player can walk away. With the partner beside, the same
// press starts them. The trainer is a Picnicker (FireRed, LeafGreen, Radical Red): that whole class had no "partner nearby" row.
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { LOCAL, KEY } from '../lib/emu.mjs';
import { A, pos, posStr, cb2, givePokemon, warpVia, flag, setVar } from '../lib/game.mjs';
import { fn, K, PLACE, REC, SPECIES } from '../lib/addr.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'together rule by talking (a gym leader and a trainer, partner far and near)';
export const unlocked = true;

const FRLG = /^(bpr|bpg|rr)/.test(REC.id);
// Brock (6,5) faces down; Kelsey of Route 25 (22,8) faces right. Emerald: Roxanne (5,2)
const WHO = FRLG
  ? [{ name: 'Brock', group: 6, map: 2, at: [6, 6], key: 'UP', id: 414, near: [6, 8] },
     { name: 'Picnicker Kelsey', group: 3, map: 44, at: [22, 9], key: 'UP', id: 153, near: [22, 10] },
     // the League's rooms: Radical Red keeps one trainer per difficulty there, so the row's flag is the room's own (0x4B8).
     // `vars`: the League's variable as the room's walk-in leaves it. At 0 with a player inside alone, the story was put back
     // behind them, and the mod brings them out to the partner (follow.put_back)
     ...(REC.id === 'rr41' ? [{ name: 'Lorelei', group: 1, map: 75, at: [6, 6], key: 'UP', id: 410, done: 0x4B8, near: [6, 8], vars: { 0x68: 1 } }] : [])]
  : [{ name: 'Roxanne', group: 11, map: 3, at: [5, 3], key: 'UP', id: 265, near: [5, 5] }];

const boxb = async (e, n) => Number(await e.lua(`return coop.client.box:u8("${n}")`));
const box = async (e, n) => Number(await e.lua(`return coop.client.box:u32("${n}")`));
const running = async (e) => (await e.r32(A.sGlobalScriptContextStatus)) !== 2; // 2 = script context shut down
const NOTICES = ['note.trainer_together', 'note.trainer_at', 'note.together_on', 'note.together_at'].map((k) => msgRe(k));
const snap = async (e) => `${posStr(await pos(e))} gate=${await boxb(e, 'GATE_CLOSED')} blocks=${await box(e, 'BLOCKED_COUNT')} kind=${await boxb(e, 'BLOCKED_KIND')} script=${await running(e)}`;

async function talk(d, w) {
  await d.A.keys(KEY[w.key]); await d.step(4); await d.A.keys(0); await d.step(12);
  await d.A.keys(KEY.A); await d.step(4); await d.A.keys(0);
}

export default async function (t, states) {
  for (const w of WHO) for (const near of [false, true]) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      for (const e of [d.A, d.B]) for (let i = 0; i < 2; i++) await givePokemon(e, { species: SPECIES.TORCHIC ?? 280, level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]], slot: i, count: 2 });
      for (const [k, v] of Object.entries(w.vars ?? {})) for (const e of d.all) await setVar(e, Number(k), v);
      await warpVia(d.A, w.group, w.map, ...w.at, { key: PLACE.doorKey ?? 'UP', adv: (n) => d.step(n) });
      if (near) await warpVia(d.B, w.group, w.map, ...w.near, { key: PLACE.doorKey ?? 'UP', adv: (n) => d.step(n) });
      await d.step(200); // past the pause between two notices (NOTICE_EVERY): standing in another trainer's sight already told one
      const from = d.A.logs.length, label = `${w.name}, partner ${near ? 'near' : 'far'}`;
      t.check(`${label}: the gate is ${near ? 'open' : 'closed'}`, (await boxb(d.A, 'GATE_CLOSED')) === (near ? 0 : 1), await snap(d.A));
      await talk(d, w);
      let started = false;
      for (let i = 0; i < 90 && !started; i++) { await d.step(1); started = await running(d.A); }
      await d.step(60);
      await d.A.shot(join(LOCAL, 'shots', `together-rule-talk-${w.id}-${near ? 'near' : 'far'}.png`));
      if (near) { t.check(`${label}: the talk starts`, started, await snap(d.A)); continue; }
      const on = await running(d.A), said = d.A.logs.slice(from).find((l) => NOTICES.some((r) => r.test(l)));
      t.check(`${label}: nothing starts and A keeps control`, !on && (await cb2(d.A)) === fn('CB2_Overworld'), await snap(d.A));
      t.check(`${label}: the notice says why`, Boolean(said), said ?? 'no notice');
      t.check(`${label}: not defeated`, (await flag(d.A, w.done ?? K.TRAINER_FLAGS_START + w.id)) === 0, await snap(d.A));
    } finally { await d.close(); }
  }
}
