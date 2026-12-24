// SPDX-License-Identifier: GPL-3.0-or-later

// trade-cut-twice-continue: two joint saves with one number are not the same save.
//   (1) a trade is cut between its two saves: the partner's game writes joint save 2 (with the host's Pokémon), the host's does not
//   (2) both close, open and press CONTINUE: checkpoint 1 loads in both, each holds their own again; the partner's .sav still has the 2
//   (3) the host saves from the start menu and the link is cut before the partner's game writes its save
//   (4) both close, open, CONTINUE: each traded Pokémon must still exist exactly once across the two games
// Then: while a load is held because the two games are at different joint saves, the autosave timer files no checkpoint of them.
// Invented memory setup (it does not exist in the game): as in pair-trade; the link is cut by losing the exact message the other
// game waits for before it saves ("sg"), and the host's five minutes alone are made by winding its autosave timer back.
// What each .sav holds is read with CONTINUE in separate emulators, on a copy, with no partner and no checkpoints.
import { join } from 'node:path';
import { copyFileSync } from 'node:fs';
import { Duo } from '../lib/duo.mjs';
import { continueAndSettle } from '../lib/continue-bench.mjs';
import { tradeDuo, SHINY, ZIG, FILLER, PARTY_COUNT, readMon, talk, drive, step, UI } from './pair-trade.mjs';
import { synced, joint, free, tap, saveFromMenu } from './joint-save.mjs';
import { inOverworld } from '../lib/game.mjs';
import { KEY } from '../lib/emu.mjs';

export const title = 'a trade cut between its two saves, then a save cut too: each Pokémon exists once after CONTINUE';
export const unlocked = true;

const HOSTS = SHINY.readUInt32LE(0), GUESTS = ZIG.readUInt32LE(0);
const nameOf = (pid) => (pid === HOSTS ? "host's" : pid === GUESTS ? "guest's" : null);
// Which of the two traded Pokémon this game holds
const holds = async (e) => {
  const out = [];
  for (let i = 0, n = await e.r8(PARTY_COUNT); i < n; i++) { const who = nameOf((await readMon(e, i)).pid); if (who) out.push(who); }
  return out.join('+') || 'none';
};
const game = async (e) => ({ joint: await joint(e), holds: await holds(e) });
const both = async (d) => ({ A: await game(d.A), B: await game(d.B) });
const str = (g) => `A joint ${g.A.joint} holds ${g.A.holds} | B joint ${g.B.joint} holds ${g.B.holds}`;
const newest = (e) => e.lua('local c = coop.client; local e = c.cp_pair and c.cp.idx.pairs[c.cp_pair] and c.cp.idx.pairs[c.cp_pair].auto[1]; return e and (e.id .. " n" .. e.n) or "none"');
const history = (e) => e.lua(`local c = coop.client; local t = {}
  for _, x in ipairs(c.cp.idx.pairs[c.cp_pair].auto) do t[#t + 1] = x.id .. " n" .. tostring(x.n) end
  return table.concat(t, ", ")`);
const filedAt1 = (d) => d.until(async () => { const a = await newest(d.A); return a.endsWith(' n1') && a === (await newest(d.B)); }, { max: 2400 });

// What the two .sav hold, without touching them
async function batteries(sav, tag) {
  const copy = {};
  for (const w of ['A', 'B']) { copy[w] = `${sav[w]}.${tag}`; copyFileSync(sav[w], copy[w]); }
  const d = await Duo.start({ savA: copy.A, savB: copy.B, checkpoints: false });
  try {
    const at = [await continueAndSettle(d, d.A), await continueAndSettle(d, d.B)];
    return at[0] >= 0 && at[1] >= 0 ? await both(d) : { A: { joint: -1, holds: 'no game' }, B: { joint: -1, holds: 'no game' } };
  } finally { await d.close(); }
}
const savOf = (d) => ({ A: d.A.sav, B: d.B.sav });
// Is each game in the world (a load can bring the second one in before it presses anything: its Continue then finds no title)
const playing = async (d) => (await inOverworld(d.A)) && (await inOverworld(d.B));
// Whatever is asked meanwhile is answered as a player would
async function calmDown(d, frames) {
  for (let f = 0; f < frames; f += 30) {
    for (const e of [d.A, d.B]) if ((await step(e))?.ui === UI.SAY) await tap(d, e, KEY.A);
    await d.step(30);
  }
}
// The host saves from the start menu; `cut`: the partner's game never gets the order to write its own
async function hostSaves(d, cut) {
  await d.until(async () => (await synced(d)) && (await free(d.A)) && (await free(d.B)), { max: 1800 });
  const trap = cut ? d.net.trap(d.A, 'up', /"t":"sg"/) : null;
  const from = d.A.logs.length;
  await saveFromMenu(d, d.A);
  await d.step(300);
  return { wrote: d.A.hasLog(/^joint save \d+$/, from), cut: !cut || trap.hit };
}

async function tradeAndSaveCut(t, states) {
  let d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)]);
  try {
    await d.until(() => synced(d), { max: 600 });
    const first = await hostSaves(d, false);
    const at1 = await filedAt1(d);
    t.check('setup: joint save 1 in both games and checkpoint 1 of it', first.wrote && at1 >= 0 && (await joint(d.A)) === 1 && (await joint(d.B)) === 1,
      `filed ${at1}; ${str(await both(d))}; checkpoint ${await newest(d.A)}`);

    // (1) the trade, cut between its two saves
    const bubbles = (e) => e.lua('local n = 0; for _ in pairs(coop.client.bz_peer or {}) do n = n + 1 end; return tostring(n)');
    await d.until(async () => (await bubbles(d.A)) === '0' && (await bubbles(d.B)) === '0', { max: 600 });
    const trap = d.net.trap(d.B, 'up', /"t":"sg"/);
    const from = d.B.logs.length;
    const started = await talk(d);
    if (started) {
      await drive(d, new Map([[d.A, { menu: 0, party: [0], ask: [true] }], [d.B, { ask: [true], party: [0] }]]),
        { max: 9000, stop: async () => d.B.hasLog(/^joint save 2$/, from) });
    }
    await d.step(600);
    t.check('(1) a trade is cut between its two saves: only the guest\'s game saved it', started && trap.hit && d.B.hasLog(/^joint save 2$/, from),
      `talk ${started}, sg lost ${trap.hit}; in memory ${str(await both(d))}`);
    let sav = savOf(d);
    await d.close();
    let got = await batteries(sav, 'step1');
    t.check('(1) the .sav: host joint 1 with its own, guest joint 2 with the host\'s',
      got.A.joint === 1 && got.A.holds === "host's" && got.B.joint === 2 && got.B.holds === "host's", str(got));

    // (2) both open again and CONTINUE: checkpoint 1
    d = await Duo.start({ savA: sav.A, savB: sav.B, checkpoints: 'keep' });
    await d.connect();
    let back = await Promise.all([continueAndSettle(d, d.A), continueAndSettle(d, d.B)]);
    await d.until(() => synced(d), { max: 2400 });
    await calmDown(d, 900);
    got = await both(d);
    t.check('(2) both CONTINUE: checkpoint 1 loads, each holds their own', await playing(d) &&
      got.A.joint === 1 && got.A.holds === "host's" && got.B.joint === 1 && got.B.holds === "guest's",
      `back ${back}; ${str(got)}; checkpoint ${await newest(d.A)}`);
    got = await batteries(savOf(d), 'step2');
    t.check('(2) the guest\'s .sav still holds the old joint save 2', got.A.joint === 1 && got.A.holds === "host's" && got.B.joint === 2 && got.B.holds === "host's", str(got));

    // (3) START > SAVE on the host, cut before the partner writes
    const saved = await hostSaves(d, true);
    sav = savOf(d);
    const ram = await both(d);
    await d.close();
    got = await batteries(sav, 'step3');
    // the number the host writes is 2 (the number the guest's .sav already has) or, once numbers are not reused, a later one
    t.check('(3) the host saves and the link is cut: only its .sav gets the new save', saved.wrote && saved.cut &&
      got.A.joint >= 2 && got.A.holds === "host's" && got.B.joint === 2 && got.B.holds === "host's",
      `host wrote ${saved.wrote}, sg lost ${saved.cut}; in memory ${str(ram)}; .sav ${str(got)}`);

    // (4) both open again and CONTINUE
    d = await Duo.start({ savA: sav.A, savB: sav.B, checkpoints: 'keep' });
    await d.connect();
    back = await Promise.all([continueAndSettle(d, d.A), continueAndSettle(d, d.B)]);
    await d.until(() => synced(d), { max: 2400 });
    await calmDown(d, 1800);
    got = await both(d);
    const all = `${got.A.holds}+${got.B.holds}`.split('+');
    const times = (who) => all.filter((x) => x === who).length;
    t.check('(4) after CONTINUE each traded Pokémon exists exactly once across the two games', await playing(d) && times("host's") === 1 && times("guest's") === 1,
      `back ${back}; host's ${times("host's")} times, guest's ${times("guest's")} times; ${str(got)}; newest checkpoint ${await newest(d.A)}`);
  } finally { await d.close(); }
}

async function heldTimer(t, states) {
  let d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)]);
  try {
    await d.until(() => synced(d), { max: 600 });
    await hostSaves(d, false);
    const at1 = await filedAt1(d);
    const saved = await hostSaves(d, true);
    const sav = savOf(d);
    await d.close();
    let got = await batteries(sav, 'held');
    t.check('(held) setup: checkpoint 1, then only the host\'s .sav has joint save 2', at1 >= 0 && saved.wrote && saved.cut && got.A.joint === 2 && got.B.joint === 1,
      str(got));

    // the host opens first and plays on alone; the guest's app comes later and waits at the title
    d = await Duo.start({ savA: sav.A, savB: sav.B, checkpoints: 'keep' });
    await d.A.lua(`coop.host("127.0.0.1", ${d.ports.get(d.A)})`);
    await d.until(async () => (await d.A.lua('return tostring(coop.client.room)')) !== 'nil', { max: 300 });
    const a = await continueAndSettle(d, d.A);
    await d.B.lua(`coop.join("${await d.A.lua('return coop.client.room')}", "127.0.0.1", ${d.ports.get(d.B)})`);
    const holdOf = () => d.A.lua('local h = coop.client.cp_hold; return h and h.id or "none"');
    await d.until(async () => (await holdOf()) !== 'none', { max: 600 });
    const hold = await holdOf();
    await d.A.lua('coop.client.cp_last = coop.client.frame - 10^7; return "ok"'); // five minutes alone, without running them
    const b = (await inOverworld(d.B)) ? -2 : await continueAndSettle(d, d.B);
    await d.until(() => synced(d), { max: 2400 });
    await calmDown(d, 900);
    got = await both(d);
    const list = await history(d.A);
    // the games were at joint saves 2 and 1: a checkpoint numbered above 1 is one of the two together
    t.check('(held) no checkpoint of the two disagreeing games is filed while the load is held', a >= 0 && await playing(d) && !/ n([2-9]|\d\d)/.test(list),
      `load held: ${hold}; back ${a}/${b}; history: ${list}; ${str(got)}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  await tradeAndSaveCut(t, states);
  await heldTimer(t, states);
}
