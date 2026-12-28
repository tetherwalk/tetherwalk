// SPDX-License-Identifier: GPL-3.0-or-later

// mixed-save-close: a pair (by default two builds, see COOP_LUA_A / COOP_LUA_B) gives a Pokemon and an item, each player picks SAVE
// in the start menu, both games close and two fresh ones CONTINUE from the .sav files alone. Each game comes back exactly as
// saved (position, party byte for byte, bag, money), and no joint checkpoint is left half written.
import { join } from 'node:path';
import { mkdirSync, rmSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { Duo, savedOnDisk } from '../lib/duo.mjs';
import { LOCAL } from '../lib/emu.mjs';
import { pos, posStr, bagCount, warpVia } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { continueAndSettle } from '../lib/continue-bench.mjs';
import { lua, saveFromMenu, joint } from './joint-save.mjs';
import { ITEM, SHINY, ZIG, FILLER, PARTY_COUNT, readMon, hexOf, talk, drive, setParty, otherTrainer, setPocket, refusesTrades } from './pair-trade.mjs';

export const title = 'two builds: gifts, SAVE from each start menu, close, CONTINUE: everything as saved';
export const unlocked = true;
export const skip = () => (process.env.COOP_LUA_A || process.env.COOP_LUA_B || process.env.COOP_MIXED ? undefined
  : 'two builds: set COOP_LUA_A / COOP_LUA_B (or COOP_MIXED=1 to run it with one build)');

const snap = async (e) => {
  const n = await e.r8(PARTY_COUNT), party = [];
  for (let i = 0; i < n; i++) party.push(Buffer.from((await readMon(e, i)).raw).toString('hex'));
  return { at: posStr(await pos(e)), party: party.join(' '), potions: await bagCount(e, ITEM.POTION), joint: await joint(e) };
};
const files = (dir) => {
  try {
    return readdirSync(dir, { recursive: true }).filter((f) => statSync(join(dir, f)).isFile()).map((f) => `${f}:${statSync(join(dir, f)).size}`).sort();
  } catch { return []; }
};

export default async function (t, states) {
  const dir = join(LOCAL, 'mixed-save');
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
  const savA = join(dir, 'A.sav'), savB = join(dir, 'B.sav');
  const T = PLACE.trade;
  let d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, savA, savB });
  let before;
  try {
    await setParty(d.A, [SHINY, ZIG]);
    await setParty(d.B, [FILLER(2)]);
    await otherTrainer(d.B);
    await setPocket(d.A, [[ITEM.POTION, 3]]);
    await setPocket(d.B, []);
    await d.connect();
    await warpVia(d.A, T.group, T.map, T.a[0], T.a[1], { adv: (n) => d.step(n) });
    await warpVia(d.B, T.group, T.map, T.b[0], T.b[1], { adv: (n) => d.step(n) });
    await d.step(300);
    await talk(d);
    const g1 = await drive(d, new Map([[d.A, { menu: 1, party: [1] }], [d.B, { ask: [true] }]]));
    await talk(d);
    const g2 = await drive(d, new Map([[d.A, { menu: 2 }], [d.B, { ask: [true] }]]));
    const given = [await d.A.r8(PARTY_COUNT), await d.B.r8(PARTY_COUNT), await bagCount(d.A, ITEM.POTION), await bagCount(d.B, ITEM.POTION)];
    const refused = await refusesTrades(d); // two versions of the app, one of them knowing that they do not trade (trade-other-build)
    t.check(refused ? '(1) two versions: neither the Pokemon nor the Potion moves' : '(1) a Pokemon and a Potion move from A to B once',
      g1 >= 0 && g2 >= 0 && given.join() === (refused ? '2,1,3,0' : '1,2,2,1'), `${g1}/${g2} frames; parties and potions ${given}`);
    for (const e of [d.A, d.B]) {
      const from = [d.A.logs.length, d.B.logs.length];
      const r = await saveFromMenu(d, e);
      await d.step(400);
      const said = [...d.A.logs.slice(from[0]).map((l) => `A: ${l}`), ...d.B.logs.slice(from[1]).map((l) => `B: ${l}`)].filter((l) => !/@@coop-status/.test(l) && /sav|version|checkpoint|partner/i.test(l));
      t.note(`SAVE from ${e.name}'s start menu: ${JSON.stringify(r)}; joint ${await joint(d.A)}/${await joint(d.B)}; .sav ${savedOnDisk(savA)}/${savedOnDisk(savB)}`);
      for (const l of said.slice(0, 30)) t.note(`   ${l}`);
    }
    // the shared save points (the Saves screen's three slots): asked of the host and of the guest
    for (const e of [d.A, d.B]) {
      const from = [d.A.logs.length, d.B.logs.length];
      const r = await e.lua('local ok, why = coop.client:cp_save(1); return tostring(ok) .. " " .. tostring(why)');
      await d.step(400);
      const said = [...d.A.logs.slice(from[0]).map((l) => `A: ${l}`), ...d.B.logs.slice(from[1]).map((l) => `B: ${l}`)].filter((l) => !/@@coop-status/.test(l));
      t.note(`shared save point asked by ${e.name}: ${r}`);
      for (const l of said.slice(0, 12)) t.note(`   ${l.slice(0, 300)}`);
    }
    for (const e of [d.A, d.B]) t.note(`peer of another build for ${e.name}: ${await lua(e, 'coop.client.peer_bad')}`);
    for (const e of [d.A, d.B]) t.note(`checkpoint folder ${e.name}: ${files(join(e.dir, 'cp')).join(' ') || 'empty'}`);
    before = { A: await snap(d.A), B: await snap(d.B) };
    t.check('(2) both .sav files hold a game, and no temporary file is left in a checkpoint folder',
      savedOnDisk(savA) && savedOnDisk(savB) && ![d.A, d.B].some((e) => files(join(e.dir, 'cp')).some((f) => /\.tmp:|:0$/.test(f))),
      `.sav ${savedOnDisk(savA)}/${savedOnDisk(savB)}`);
  } finally { await d.close(); }

  d = await Duo.start({ savA, savB, checkpoints: 'keep' });
  try {
    const back = await Promise.all([continueAndSettle(d, d.A), continueAndSettle(d, d.B)]);
    const after = { A: await snap(d.A), B: await snap(d.B) };
    for (const k of ['A', 'B']) {
      const diff = Object.keys(before[k]).filter((f) => before[k][f] !== after[k][f]).map((f) => `${f}: ${before[k][f]} -> ${after[k][f]}`);
      t.check(`(3) ${k} continues where it saved, with the same party and bag`, back[k === 'A' ? 0 : 1] >= 0 && diff.length === 0,
        diff.join('; ') || `${before[k].at}; potions ${before[k].potions}; party ${before[k].party.length / 200} of them`);
    }
    await d.connect();
    await d.step(600);
    const seen = [await lua(d.A, 'coop.client.partner_present'), await lua(d.B, 'coop.client.partner_present')];
    t.check('(4) they pair again and nothing changes by it', seen.join() === 'true,true' &&
      JSON.stringify([await snap(d.A), await snap(d.B)]) === JSON.stringify([after.A, after.B]), `partner ${seen}`);
  } finally { await d.close(); }
}
