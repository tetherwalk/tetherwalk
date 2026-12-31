// SPDX-License-Identifier: GPL-3.0-or-later

// modified-selftest-trips: on a modified copy that writes where co-op's mailbox lives (COOP_BENCH_ROM_AS=<record id>), the
// self-test stops co-op with its sentence: nothing installed, nothing written to the save, the game goes on alone.
import { Duo } from '../lib/duo.mjs';
import { BENCH_ROM_AS } from '../lib/emu.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'modified copy that writes in the mailbox: co-op stops, the game plays alone';
export const skip = () => (BENCH_ROM_AS ? undefined : 'needs a modified copy (COOP_ROM and COOP_BENCH_ROM_AS)');

const HOME = `local S, A, K = require("lib.save"), require("data.symbols").addr, require("data.symbols").const
local p = coop.client.env.mem.read32(S.HOME_SB2 and A.gSaveBlock2Ptr or A.gSaveBlock1Ptr)
return (coop.client.env.mem.readRange(p + K.SB1_UNUSED, K.SB1_UNUSED_BYTES):gsub(".", function(c) return string.format("%02x", c:byte()) end))`;

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, checkpoints: false });
  try {
    const before = await d.A.lua(HOME);
    await d.A.lua('coop.client:install() return "ok"');
    await d.step(120);
    const why = await d.A.lua('return tostring(coop.client.test and coop.client.test.failed)');
    t.check('the self-test failed on the mailbox', why === 'mailbox', why);
    t.check('the player is told', d.A.hasLog(msgRe('note.selftest_fail')));
    const state = await d.A.lua('local l = require("lib.loader"); return tostring(l.installed(coop.client.env))');
    t.check('the stub is not in', state === 'false', state);
    const home = await d.A.lua(HOME);
    t.check('nothing written to the save', home === before, `${before.slice(0, 40)} -> ${home.slice(0, 40)}`);
    const x0 = await d.A.lua('return tostring(coop.client.env.mem.read32(require("data.symbols").addr.gMain + 0x24))');
    await d.step(60);
    const x1 = await d.A.lua('return tostring(coop.client.env.mem.read32(require("data.symbols").addr.gMain + 0x24))');
    t.check('the game keeps running alone', x0 !== x1, `${x0} ${x1}`);
  } finally {
    await d.close();
  }
}
