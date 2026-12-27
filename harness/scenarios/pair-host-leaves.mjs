// SPDX-License-Identifier: GPL-3.0-or-later

// pair-host-leaves: the host leaves on purpose, so the relay makes the guest the host, and somebody comes in afterwards.
//   (1) A new pair takes its first joint checkpoint, and both devices have the pair's secret.
//   (2) A leaves and comes back with the code, now as the guest: both show that they are of the pair, nobody is asked, the pair and its
//       secret are the same, and a save in a slot works with the new host.
//   (3) A leaves again and an app that was never of the pair comes in: it gets a pair of its own, and B's saves of the first one stay.
// The secret itself is compared here and never printed.
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { Emu, LUA_MAIN } from '../lib/emu.mjs';
import { synced, lua } from './joint-save.mjs';

export const title = 'the host leaves and the guest becomes the host: who comes back is the partner of the saves, and a stranger is not';
export const unlocked = true;

const is = async (e, x) => (await lua(e, x)) === 'true';
const pair = (e) => lua(e, 'coop.client.cp_pair');
const here = (e, yes = true) => is(e, `coop.client.partner_present == ${yes}`);
const proved = async (d) => (await is(d.A, 'coop.client:_pp_proved()')) && (await is(d.B, 'coop.client:_pp_proved()'));
const asked = async (d) => (await is(d.A, 'coop.client:_pp_who() ~= nil')) || (await is(d.B, 'coop.client:_pp_who() ~= nil'));
const secret = (e, p) => lua(e, `(coop.client.cp:keys("${p}"))[1]`);
const saves = (e, p) => lua(e, `table.concat(coop.client.cp:ids("${p}"), " ")`);

const come = (d, e, code) => e.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(e)})`);
const met = (d) => d.until(async () => (await here(d.A)) && (await here(d.B)) && (await proved(d)), { max: 900 });

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  let gone = null;
  try {
    const code = await d.connect();
    await d.until(() => synced(d), { max: 600 });
    await met(d);
    const p = await pair(d.A);
    const first = await d.until(async () => (await saves(d.A, p)) !== '' && (await saves(d.A, p)) === (await saves(d.B, p)), { max: 900 });
    const key = await secret(d.A, p);
    t.check('a new pair: its first checkpoint is in both games, and so is its secret',
      first >= 0 && /^[0-9a-f]{64}$/.test(key) && key === (await secret(d.B, p)) && (await proved(d)), `pair ${p}: ${await saves(d.A, p)}`);

    await d.A.lua('coop.leave()');
    const alone = await d.until(() => is(d.B, 'coop.client.is_host == true and not coop.client.partner_present'), { max: 600 });
    t.check('the host left, and the guest is the host now', alone >= 0);
    await come(d, d.A, code);
    const back = await met(d);
    t.check('who left is back as the guest, and both showed that they are of the pair', back >= 0 && (await is(d.A, 'coop.client.is_host == false')),
      `after ${back} frames; pair A ${await pair(d.A)}, B ${await pair(d.B)}`);
    await d.step(120);
    t.check('it is the same pair with the same secret, and nobody was asked', (await pair(d.A)) === p && (await pair(d.B)) === p &&
      (await secret(d.A, p)) === key && (await secret(d.B, p)) === key && !(await asked(d)));
    await d.until(() => synced(d), { max: 600 });
    const slot = 'coop.client.cp.idx.pairs[coop.client.cp_pair].slots["2"] ~= nil';
    let filed = -1;
    for (let i = 0; i < 10 && filed < 0; i++) { // refused while one of the two is not free yet
      await d.B.lua('coop.cp_save(2)');
      filed = await d.until(async () => (await is(d.A, slot)) && (await is(d.B, slot)), { max: 180 });
    }
    t.check('and the new host saves both games in a slot', filed >= 0, `${await saves(d.B, p)}`);

    const was = await saves(d.B, p);
    await d.A.lua('coop.leave()');
    await d.until(() => is(d.B, 'not coop.client.partner_present'), { max: 600 });
    gone = d.A;
    d.A = await Emu.start({ name: 'X', scripts: [LUA_MAIN] });
    d.ports.set(d.A, await d.net.portFor(d.A));
    await d.A.load(states.littleroot);
    await checkpointsOn(d.A);
    await come(d, d.A, code);
    await met(d);
    await d.step(120);
    const own = await pair(d.B);
    t.check('an app that was never of the pair gets a pair of its own', own !== p && /^[0-9a-f]{8}$/.test(own) && (await pair(d.A)) === own, `pair ${own}`);
    t.check('and the saves and the secret of the first one are as they were', (await saves(d.B, p)) === was && (await secret(d.B, p)) === key, was);
  } finally {
    await d.close();
    if (gone) await gone.close().catch(() => {});
  }
}
