// SPDX-License-Identifier: GPL-3.0-or-later

// trade-cut-between-saves: after a trade each game writes its own battery save, and B (who coordinates) writes first. A's app is
// killed once B has written and before A has: A's battery is older than the trade, B's holds it. A is opened again and joins the
// same room. The joint checkpoint from before the trade must be loaded in both games, so that each holds its own Pokemon again.
// The cut is made exact by holding, from B's "sg" (save now) on, everything the relay sends to A: the message a power cut or a
// killed app would not let arrive.
// Invented memory setup (it does not exist in the game): as in pair-trade.
import { Emu, LUA_MAIN, KEY } from '../lib/emu.mjs';
import { checkpointsOn } from '../lib/duo.mjs';
import { msgRe } from '../lib/msg.mjs';
import { tradeDuo, SHINY, ZIG, FILLER, readMon, talk, drive } from './pair-trade.mjs';
import { synced, joint, lua, saveFromMenu } from './joint-save.mjs';
import { kill9 } from './connection-storm.mjs';
import { continueGame } from './reset-without-saving.mjs';

export const title = 'the app dies between the two battery saves of a trade: the joint checkpoint undoes the trade in both games';
export const unlocked = true;

const AUTOSAVE = /^checkpoint \S+ \(autosave\)$/;
const firsts = async (d) => [(await readMon(d.A, 0)).pid, (await readMon(d.B, 0)).pid];
const hex = (l) => l.map((p) => p.toString(16)).join('/');

export default async function (t, states) {
  const d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)]);
  try {
    await d.until(() => synced(d), { max: 600 });
    const own = await firsts(d);
    const from = [d.A.logs.length, d.B.logs.length];
    const saved = await saveFromMenu(d, d.A);
    const filed = await d.until(() => d.A.hasLog(AUTOSAVE, from[0]) && d.B.hasLog(AUTOSAVE, from[1]), { max: 1800 });
    t.check('joint save 1 before the trade, and a checkpoint of it in both games (precondition)',
      saved.frames >= 0 && filed >= 0 && (await joint(d.A)) === 1 && (await joint(d.B)) === 1,
      `save ${saved.frames}, checkpoint ${filed}; joint ${await joint(d.A)}/${await joint(d.B)}`);

    const room = await lua(d.A, 'coop.client.room');
    const bz = (e) => e.lua('local n = 0; for _ in pairs(coop.client.bz_peer or {}) do n = n + 1 end; return tostring(n)');
    await d.until(async () => (await bz(d.A)) === '0' && (await bz(d.B)) === '0', { max: 600 });
    d.chunk = 1;
    const trap = d.net.trap(d.A, 'down', /"t":"sg"/);
    const cut = [d.A.logs.length, d.B.logs.length];
    if (await talk(d)) {
      await drive(d, new Map([[d.A, { menu: 0, party: [0], ask: [true] }], [d.B, { ask: [true], party: [0] }]]),
        { max: 9000, stop: async () => d.B.hasLog(/^joint save 2$/, cut[1]) });
    }
    const traded = await firsts(d);
    t.check('cut: both games hold the trade, B has written its save and A has not (precondition)',
      trap.hit && d.B.hasLog(/^joint save 2$/, cut[1]) && !d.A.hasLog(/^joint save 2$/, cut[0]) && traded[0] === own[1] && traded[1] === own[0],
      `trap ${trap.hit}; slot 1 ${hex(traded)}, own ${hex(own)}; joint ${await joint(d.A)}/${await joint(d.B)}`);

    // A's app dies and is opened again: it joins from the title, then picks CONTINUE
    d.chunk = 6;
    const old = d.A, seen = d.B.logs.length;
    d.net.cut(old);
    await kill9(old);
    d.ports.delete(old);
    const e = await Emu.start({ name: 'A', scripts: [LUA_MAIN], sav: old.sav });
    d.A = e;
    d.ports.set(e, await d.net.portFor(e));
    await checkpointsOn(e, { keep: true });
    await d.step(120);
    await e.lua(`coop.join("${room}", "127.0.0.1", ${d.ports.get(e)})`);
    await d.step(300);
    await continueGame(d, e); // what its player does
    // B still has the last text of the trade up: it cannot load yet, and is asked again until its player has closed it
    await d.step(900);
    const kept = await firsts(d), open = await d.B.lua('return tostring(coop.client.trade:trading())');
    // (Radical Red's trade closes by itself: there B loads at once)
    if (open === 'true') t.check('B on the last text of the trade: nothing loads yet (precondition)', kept[1] === own[0], `slot 1 ${hex(kept)}`);
    for (let i = 0; i < 3; i++) { await d.B.keys(KEY.A); await d.step(6); await d.B.keys(0); await d.step(60); }
    const loaded = await d.until(async () => d.B.hasLog(msgRe('note.cp_loaded'), seen) && (await synced(d)), { max: 3600 });
    await d.step(600);
    const got = await firsts(d);
    t.check('both games load the checkpoint from before the trade', loaded >= 0,
      `${loaded} frames; ${d.B.logs.slice(seen).filter((l) => /^checkpoint/.test(l)).join(' / ')}`);
    t.check('each game holds its own Pokemon again: none twice, none lost', got[0] === own[0] && got[1] === own[1],
      `slot 1 ${hex(got)}, own ${hex(own)}`);
    t.check('both on the same joint save, and the survivor is told a save was loaded',
      (await joint(d.A)) === (await joint(d.B)) && d.B.hasLog(msgRe('note.cp_loaded'), seen), `joint ${await joint(d.A)}/${await joint(d.B)}`);
  } finally { await d.close(); }
}
