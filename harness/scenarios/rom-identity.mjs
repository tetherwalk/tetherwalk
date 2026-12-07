// SPDX-License-Identifier: GPL-3.0-or-later

// rom-identity: ROM identity. There is only one ROM (the original English one), so another version cannot be loaded; the same
// code path of the loader (lib/loader.lua verify_rom) is tested by changing what the client reads from the ROM: CRC32 and game code.
import { Emu, LUA_MAIN } from '../lib/emu.mjs';
import { A, pos, inOverworld } from '../lib/game.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'ROM identity (the client refuses to patch another version and says why)';
// runs on a record that is not playable yet too, under the bench-only unlock (harness/run.mjs)
export const unlocked = true;

export default async function (t, states) {
  const e = await Emu.start({ name: 'rom-identity', scripts: [LUA_MAIN] });
  try {
    await e.load(states.littleroot);
    await e.frames(60);
    const expect = JSON.parse((await e.lua('local x = require("data.expected"); return string.format("{\\"base\\":%d,\\"cb1\\":%d}", x.stubBase, require("data.symbols").addr.CB1_Overworld | 1)')));
    const free = async () => (await e.rr(expect.base, 16)).toString('hex');
    const cb1 = async () => e.r32(A.gMain);
    const orig = await free();
    t.check('at the start the reserved ROM area is free (0xFF) and there is no patch', orig === 'ff'.repeat(16) && (await cb1()) === expect.cb1, `area ${orig}, callback1 0x${(await cb1()).toString(16)}`);

    const attempt = async (setup) => {
      const from = e.logs.length;
      const r = await e.lua(`${setup}\nlocal ok, err = coop.install(); return tostring(ok) .. "|" .. tostring(err)`);
      await e.frames(120); // a periodic retry must not change anything
      return { r, logs: e.logs.slice(from) };
    };
    const keep = 'coop.client.env._checksum = coop.client.env._checksum or coop.client.env.checksum; coop.client.env._game_code = coop.client.env._game_code or coop.client.env.game_code';
    const restore = 'coop.client.env.checksum = coop.client.env._checksum; coop.client.env.game_code = coop.client.env._game_code';

    // 1. another CRC32 (another version or a modified ROM)
    let a = await attempt(`${keep}\ncoop.client.env.checksum = function() return string.char(0, 0, 0, 1) end`);
    t.check('with another CRC32 it refuses and says so', a.r.startsWith('false|') && /not a supported one/.test(a.r), a.r);
    t.check('and warns in the log: "Patch not loaded: ..."', a.logs.some((l) => msgRe('note.patch_unsupported').test(l)), a.logs.find((l) => /patch not loaded/.test(l)) ?? 'no notice');
    t.check('without touching anything: the ROM area is still free and callback1 intact', (await free()) === orig && (await cb1()) === expect.cb1, `area ${await free()}, callback1 0x${(await cb1()).toString(16)}`);
    t.check('coop.status() says "patch NOT active"', /patch NOT active/.test(await e.lua('return coop.status()')));

    // 2. another game code (e.g. Ruby, AXVE)
    a = await attempt(`${restore}\ncoop.client.env.game_code = function() return "AGB-AXVE" end`);
    t.check('with another game code (AXVE) it refuses and says so', a.r.startsWith('false|') && /not a supported one/.test(a.r), a.r);
    t.check('again without touching anything', (await free()) === orig && (await cb1()) === expect.cb1);

    // 3. with the true ROM again, the automatic retry installs
    await e.lua(restore);
    await e.until(async () => /patch active/.test(await e.lua('return coop.status()')), { max: 300 });
    const st = await e.lua('return coop.status()');
    t.check('with the true ROM the client installs the patch', /patch active/.test(st) && (await inOverworld(e)) && (await pos(e)) !== null, st);
    t.note('limitation: loading a ROM of a version or language outside lua/data/roms.lua is not really tested (there is none); the CRC32 and game code the client reads are simulated');
  } finally { await e.close(); }
}
