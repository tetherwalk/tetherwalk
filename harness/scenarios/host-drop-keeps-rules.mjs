// SPDX-License-Identifier: GPL-3.0-or-later

// host-drop-keeps-rules: the host's connection dies. The room is still the room: the guest goes on under its rules until the host
// comes back or leaves for good; only then (or when the guest leaves) do the guest's own settings apply again. A room of three
// already behaved like this (docs/protocol.md).
// Pass = two rules the host changed are still in force in the guest's game (also what its pair battles start from) with the host
// gone; the host comes back and a later change still reaches the guest; the host leaves and the guest has its own values again.
import { Duo } from '../lib/duo.mjs';
import { setRule } from '../lib/game.mjs';

export const title = 'the host\'s connection dies: the guest goes on under the room\'s rules, not its own';

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const { A: a, B: b } = d;
    const read = (e) => e.lua('local r = coop.client:_rules(); return r.capture .. "," .. r.money_loss');
    const battle = () => b.lua('local h = coop.client.pair.host_rules; return h and (h.capture .. "," .. h.money_loss) or "-"');
    const present = async (e) => (await e.lua('return tostring(coop.client.partner_present)')) === 'true';
    const own = await read(b);
    await setRule(d, 'capture', 'one');
    await setRule(d, 'money_loss', 0);
    await d.step(60);
    t.check('the guest plays under the host\'s rules', (await read(b)) === 'one,0', `own ${own}, now ${await read(b)}`);
    d.net.down(a);
    const gone = await d.until(async () => !(await present(b)), { max: 1800 });
    await d.step(300);
    t.check('the host\'s connection dies: the room\'s rules stay in force in the guest\'s game and in its pair battles',
      gone >= 0 && (await read(b)) === 'one,0' && (await battle()) === 'one,0', `gone after ${gone} frames; game ${await read(b)}, battle ${await battle()}`);
    d.net.up(a);
    const back = await d.until(async () => (await present(a)) && (await present(b)), { max: 3600 });
    await d.step(120);
    if (back >= 0) await setRule(d, 'money_loss', 100);
    t.check('the host comes back: a later change still reaches the guest', back >= 0 && (await read(b)) === 'one,100', `back ${back}; ${await read(b)}`);
    await a.lua('coop.leave(); return "ok"');
    await d.step(300);
    t.check('the host leaves for good: the guest\'s own settings apply again', (await read(b)) === own && (await battle()) === '-', `${await read(b)}, battle ${await battle()}`);
  } finally { await d.close(); }
}
