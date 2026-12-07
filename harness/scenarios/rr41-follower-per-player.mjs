// SPDX-License-Identifier: GPL-3.0-or-later

import { Duo, NET_SLACK } from '../lib/duo.mjs';
import { warpVia, setFlag, flag } from '../lib/game.mjs';
import { PLACE, REC } from '../lib/addr.mjs';

export const title = "Radical Red's follower flags are per player: B's follower does not give A a phantom follower";
export const skip = () => (REC.id === 'rr41' ? undefined : 'only Radical Red has the per-player follower flags');

const FOLLOWER_OUT = 0x1055; // RR: "a follower is out"; RR's map-load code rebuilds the follower from it
const state = (e, off) => e.lua(`local s = require("data.cfru").follower_state; return tostring(coop.client.env.mem.read8(s + ${off}))`).then(Number);

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await d.step(60 + NET_SLACK);
    t.check('setup: both games start with no follower out and the flag clear',
      (await state(d.A, 0)) === 0 && (await state(d.B, 0)) === 0 && (await flag(d.A, FOLLOWER_OUT)) === 0 && (await flag(d.B, FOLLOWER_OUT)) === 0);
    await setFlag(d.B, FOLLOWER_OUT);
    await d.step(300 + NET_SLACK * 2); // the shared story reads the flags every 20 frames, plus the network
    t.check('(1) B takes the follower: the flag stays clear in A', (await flag(d.A, FOLLOWER_OUT)) === 0, `A ${await flag(d.A, FOLLOWER_OUT)}`);
    t.check('(3) and B keeps its own', (await flag(d.B, FOLLOWER_OUT)) === 1, `B ${await flag(d.B, FOLLOWER_OUT)}`);
    await warpVia(d.A, PLACE.talk.group, PLACE.talk.map, PLACE.talk.x, PLACE.talk.y + 1, { adv: (n) => d.step(n) });
    await d.step(180 + NET_SLACK);
    const inProgress = await state(d.A, 0);
    t.check('(2) A changes map: no follower in progress (no phantom, nothing blocks the Bike) and the flag is clear',
      inProgress === 0 && (await flag(d.A, FOLLOWER_OUT)) === 0, `A inProgress ${inProgress}, flag ${await flag(d.A, FOLLOWER_OUT)}`);
  } finally { await d.close(); }
}
