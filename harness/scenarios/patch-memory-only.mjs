// SPDX-License-Identifier: GPL-3.0-or-later

// patch-memory-only: the patch lives only in memory: it installs, runs every frame, does not overwrite free memory, does not touch the .gba and
// reinstalls itself after loading a state.
import { createHash } from 'node:crypto';
import { createReadStream, statSync, existsSync, readFileSync } from 'node:fs';
import { Duo } from '../lib/duo.mjs';
import { ROM, KEY } from '../lib/emu.mjs';
import { givePokemon, warpVia, walkIntoBattle, runFromBattle, pos, posStr } from '../lib/game.mjs';
import { saveFromMenu } from './joint-save.mjs';
import { route101Done } from './wild-pair-battle.mjs';
import { sym, fn, DISK_REC, PLACE } from '../lib/addr.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'in-memory patch (active, heartbeat, free RAM, ROM intact, reinstall)';
// runs on a record that is not playable yet too, under the bench-only unlock (harness/run.mjs)
export const unlocked = true;

const SHA1_OK = DISK_REC.sha1; // lua/data/roms.lua, the record of the file on disk (a hack's base ROM under COOP_PATCH)
const sha1 = (p) => new Promise((res, rej) => { const h = createHash('sha1'); createReadStream(p).on('data', (c) => h.update(c)).on('end', () => res(h.digest('hex').toUpperCase())).on('error', rej); });
const written = (p) => (existsSync(p) ? readFileSync(p).filter((b) => b !== 0xff).length : 0); // flash bytes other than 0xFF
const hb = async (e) => Number(await e.lua('return coop.client.box:u32("HEARTBEAT")'));

export default async function (t, states) {
  const before = { sha: await sha1(ROM), mtime: statSync(ROM).mtimeMs };
  t.check('the ROM on disk is the expected one (SHA-1 from lua/data/roms.lua)', before.sha === SHA1_OK, before.sha);
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(60);
    const st = await d.A.lua('return coop.status()');
    t.check('coop.status() says "patch active"', /patch active/.test(st), st);
    t.check('"Patch loaded" notice in the log', d.A.hasLog(msgRe('note.patch_ok')), d.A.logs.find((l) => msgRe('note.patch_ok').test(l)));
    const h1 = await hb(d.A); await d.step(5); const h2 = await hb(d.A);
    t.check('HEARTBEAT changes between two reads (the Thumb code runs every frame)', h1 !== h2, `${h1} -> ${h2}`);

    // long menu and save the game in A (START > SAVE > yes). with a partner it is a joint save (B's game too)
    const w0 = written(d.A.sav);
    await saveFromMenu(d, d.A);
    await d.step(120);
    const st2 = await d.A.lua('return coop.status()');
    t.check('after opening the menu and saving the game it is still "patch active"', /patch active/.test(st2) && (await d.A.r32(sym('gMain') + 4)) === fn('CB2_Overworld'), `${st2}; .sav of A: ${w0} -> ${written(d.A.sav)} bytes written`);
    t.check('the game was really saved (the flash of A has new data)', written(d.A.sav) > w0, `${w0} -> ${written(d.A.sav)}`);
    const ram = await d.A.lua('return coop.ramcheck()');
    t.check('coop.ramcheck(): free EWRAM zero except the mailbox', /zero except the mailbox/.test(ram), ram);

    // a wild battle in the grass (Route 101; FireRed: Route 1) (A receives a Pokémon through memory) and back to the world
    await givePokemon(d.A);
    await route101Done(d.A);                         // Route 101's opening scene would hold A (story lock-step)
    const G = PLACE.grass;
    await warpVia(d.A, G.group, G.map, G.x, G.y);
    await d.step(30); // settle after the warp (as save-block-pointers): a battle started at once leaves the intro stuck on BPES
    const fought = await walkIntoBattle(d.A);
    const hbBattle = await hb(d.A); await d.step(5);
    const stBattle = await d.A.lua('return coop.status()');
    const back = await runFromBattle(d.A);
    await d.step(120);
    const st5 = await d.A.lua('return coop.status()'), ram2 = await d.A.lua('return coop.ramcheck()');
    t.check('after a wild battle it is still "patch active" and the heartbeat runs', fought && back && /patch active/.test(st5) && (await hb(d.A)) !== hbBattle, `battle=${fought}, back=${back}; ${st5}`);
    t.check('after the battle coop.ramcheck() is still zero except the mailbox', /zero except the mailbox/.test(ram2), ram2);

    // loading a state removes the patch (IWRAM goes back) and the client reinstalls it by itself
    const loaded = d.A.logs.filter((l) => msgRe('note.patch_ok').test(l)).length;
    await d.A.load(states.littleroot);
    const st3 = await d.A.lua('return coop.status()');
    t.check('after loading a state the patch is removed', /patch NOT active/.test(st3), st3);
    await d.until(async () => /patch active/.test(await d.A.lua('return coop.status()')), { max: 600 });
    const st4 = await d.A.lua('return coop.status()');
    const again = d.A.logs.filter((l) => msgRe('note.patch_ok').test(l)).length;
    t.check('and it reinstalls by itself (and the "Patch loaded" notice is not repeated)', /patch active/.test(st4) && again === loaded, `${st4}; notices ${loaded} -> ${again}`);
    const h3 = await hb(d.A); await d.step(5);
    t.check('the heartbeat runs again after reinstalling', (await hb(d.A)) !== h3);
  } finally { await d.close(); }
  const after = { sha: await sha1(ROM), mtime: statSync(ROM).mtimeMs };
  t.check('at the end the ROM SHA-1 and date have not changed (the patch lives only in memory)', after.sha === before.sha && after.mtime === before.mtime, `${after.sha}, mtime ${after.mtime === before.mtime ? 'same' : 'different'}`);
}
