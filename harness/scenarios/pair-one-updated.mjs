// SPDX-License-Identifier: GPL-3.0-or-later

// pair-one-updated: two friends with a joint checkpoint of a released build (one from before pairs had a secret), and only one of them
// updates. The released one can show nothing, so the player of this build is asked who the partner is (lua/lib/coop/pairproof.lua).
// Four times on a fresh pair: the guest or the host updates, and the player says yes or no.
//   Until the answer: no pair in play, a slot save is refused, and the friend's checkpoints are as they were.
//   Yes: it is their pair again. No: it is not, and the checkpoints are still as they were. In both they play on together.
// COOP_OLD_LUA names the coop_main.lua of an unpacked release (<package>/lua/coop_main.lua) without secrets: alpha 4 or before.
import { LUA_MAIN } from '../lib/emu.mjs';
import { pos, posStr } from '../lib/game.mjs';
import { synced, lua } from './joint-save.mjs';
import { pairOn, reopen, newest, same, cps } from './old-checkpoint-loads.mjs';

export const title = 'two friends of a released build and only one updates: the player is asked who the partner is, and no saved game changes before that';
export const unlocked = true;
export function skip() {
  return process.env.COOP_OLD_LUA ? undefined : 'no COOP_OLD_LUA: the coop_main.lua of an unpacked released package';
}

const kept = (e, p) => lua(e, `require("lib.json").encode(coop.client.cp.idx.pairs["${p}"] or {})`);

async function once(t, states, which, yes) {
  const old = process.env.COOP_OLD_LUA, name = `${which === 'A' ? 'host' : 'guest'} updated, ${yes ? 'yes' : 'no'}`;
  const d = await pairOn(states, [old]);
  try {
    await d.connect();
    const first = await d.until(async () => (await newest(d.A)) !== '' && (await newest(d.A)) === (await newest(d.B)), { max: 1200 });
    const id = await newest(d.A), p = (await cps(d.A)).pair;
    for (const w of ['A', 'B']) await reopen(d, w, { state: states.littleroot, scripts: [w === which ? LUA_MAIN : old] });
    await d.step(30);
    const e = d[which];
    const was = await kept(e, p);
    await d.connect();
    const asked = await d.until(async () => (await lua(e, 'coop.client:_pp_who() ~= nil')) === 'true', { max: 900 });
    await d.step(300);
    const refused = await e.lua('return tostring(coop.cp_save(2))');
    t.check(`${name}: the player is asked, and until the answer nothing is saved, loaded or changed`, first >= 0 && asked >= 0 &&
      refused === 'false' && (await lua(e, 'coop.client.cp_pair')) === 'nil' && (await kept(e, p)) === was, `${id}; asked after ${asked} frames`);

    await e.lua(`return tostring(coop.cp_who(${yes}))`);
    await d.step(300);
    const now = await lua(e, 'coop.client.cp_pair');
    t.check(`${name}: ${yes ? 'it is their pair again' : 'it is not their pair'}, and the checkpoints are as they were`,
      (now === p) === yes && (await kept(e, p)) === was && (await lua(e, 'coop.client:_pp_who() == nil')) === 'true', `pair ${p}, now ${now}`);
    const together = await d.until(() => synced(d), { max: 600 });
    const from = await pos(d.B), to = await d.walk(d.B, 'DOWN', 1);
    t.check(`${name}: they play on together`, together >= 0 && !same(from, to), `${posStr(from)} -> ${posStr(to)}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  for (const which of ['B', 'A']) for (const yes of [true, false]) await once(t, states, which, yes);
}
