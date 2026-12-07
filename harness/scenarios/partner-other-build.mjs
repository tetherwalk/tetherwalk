// SPDX-License-Identifier: GPL-3.0-or-later

// partner-other-build: partners on another build or another ROM.
//   (1) A pair takes its first joint checkpoint.
//   (2) One updated: B's app reopens on another build (its build key overridden), walks away and joins. Both players are told
//       once that the partner runs another version; they play on together, but no checkpoint loads (B stays where it walked),
//       a slot save is refused and no autosave is taken.
//   (3) Both updated: B reopens on A's build and joins. Nobody is told anything; the pair's checkpoint loads in both as on any
//       rejoin.
//   (4) Another ROM: the portal tells A and B two different ROM sha1s (coop.build_info). Both are told once to pick the same
//       game; their games take nothing of each other (no sync, no checkpoint).
// Invented setup: B's build key and both ROM sha1s are set by the bench, standing for another APK and another ROM file.
import { pos, posStr } from '../lib/game.mjs';
import { synced, lua } from './joint-save.mjs';
import { msgRe } from '../lib/msg.mjs';
import { pairOn, reopen, newest, quiet, same, count, cps } from './old-checkpoint-loads.mjs';

export const title = 'partners on another build or ROM: both told once, play on with no shared checkpoint; another ROM takes nothing';

export default async function (t, states) {
  const build = msgRe('note.peer_build'), rom = msgRe('note.peer_rom'), refused = msgRe('note.cp_old_refused');
  const d = await pairOn(states);
  try {
    // ---- (1)
    const code = await d.connect();
    await d.until(() => synced(d), { max: 600 });
    const first = await d.until(async () => (await newest(d.A)) !== '' && (await newest(d.A)) === (await newest(d.B)) && (await quiet(d)), { max: 1200 });
    const id0 = await newest(d.A);
    const atB = await pos(d.B);
    t.check('(1) a pair takes its first joint checkpoint', first >= 0, `${first} frames; ${id0}`);

    // join B again: reopen it (before: what runs before its checkpoints open), walk it away, join A's room
    const rejoin = async (before) => {
      await d.until(() => quiet(d), { max: 900 });
      const nb = await reopen(d, 'B', { state: states.littleroot, before });
      await d.step(30);
      await d.walk(nb, 'DOWN', 2);
      const walked = await pos(nb);
      const from = { A: d.A.logs.length, B: nb.logs.length };
      await nb.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(nb)})`);
      const met = await d.until(async () => (await lua(d.A, 'coop.client.partner_present')) === 'true' &&
        (await lua(nb, 'coop.client.partner_present')) === 'true', { max: 900 });
      return { nb, walked, from, met };
    };

    // ---- (2) one updated
    let r = await rejoin((e) => e.lua('coop.client.build_key = "0123456789abcdef.0123456789abcdef.00000000.1"; return "ok"'));
    let told = await d.until(async () => count(d.A, build, r.from.A) >= 1 && count(r.nb, build, r.from.B) >= 1 && (await synced(d)), { max: 1200 });
    await d.step(600);
    const pB = await pos(r.nb);
    t.check('(2) one updated: both are told once that the partner runs another version, and they play on together',
      r.met >= 0 && told >= 0 && count(d.A, build, r.from.A) === 1 && count(r.nb, build, r.from.B) === 1 && (await synced(d)),
      `met ${r.met}, told after ${told} frames; told A ${count(d.A, build, r.from.A)} B ${count(r.nb, build, r.from.B)}; synced ${await synced(d)}`);
    const slot = await lua(d.A, 'select(2, coop.client:cp_save(1))');
    t.check('(2) no checkpoint across builds: nothing loads (B stays where it walked), a slot save is refused, no autosave is taken',
      !d.A.hasLog(/checkpoint: both games load/, r.from.A) && same(pB, r.walked) && slot !== 'nil' &&
      (await newest(d.A)) === id0 && (await newest(r.nb)) === id0 && count(d.A, refused, r.from.A) === 0,
      `B ${posStr(r.walked)} -> ${posStr(pB)}; cp_save: ${slot}; newest A ${await newest(d.A)} B ${await newest(r.nb)} (was ${id0})`);

    // ---- (3) both updated
    r = await rejoin();
    const back = await d.until(async () => (await newest(r.nb)) === id0 && d.A.hasLog(/checkpoint: both games load/, r.from.A) && (await quiet(d)), { max: 2400 });
    await d.step(60);
    const pB3 = await pos(r.nb);
    t.check('(3) both updated: nobody is told anything, and the pair\'s checkpoint loads in both as on any rejoin',
      back >= 0 && count(d.A, build, r.from.A) === 0 && count(r.nb, build, r.from.B) === 0 && same(pB3, atB) &&
      (await lua(d.A, 'coop.client.peer_bad')) === 'nil',
      `${back} frames; told A ${count(d.A, build, r.from.A)} B ${count(r.nb, build, r.from.B)}; B ${posStr(r.walked)} -> ${posStr(pB3)} (checkpoint ${posStr(atB)}); peer_bad ${await lua(d.A, 'coop.client.peer_bad')}`);

    // ---- (4) another ROM
    await d.A.lua(`coop.build_info({ rom = "${'a'.repeat(40)}" }); return "ok"`);
    r = await rejoin((e) => e.lua(`coop.build_info({ rom = "${'b'.repeat(40)}" }); return "ok"`));
    told = await d.until(async () => count(d.A, rom, r.from.A) >= 1 && count(r.nb, rom, r.from.B) >= 1, { max: 1200 });
    await d.step(600);
    const pB4 = await pos(r.nb);
    const before = (await cps(d.A)).auto.length;
    t.check('(4) another ROM: both are told once to pick the same game',
      r.met >= 0 && told >= 0 && count(d.A, rom, r.from.A) === 1 && count(r.nb, rom, r.from.B) === 1 &&
      count(d.A, build, r.from.A) === 0 && count(r.nb, build, r.from.B) === 0,
      `met ${r.met}, told after ${told} frames; rom A ${count(d.A, rom, r.from.A)} B ${count(r.nb, rom, r.from.B)}; build A ${count(d.A, build, r.from.A)} B ${count(r.nb, build, r.from.B)}`);
    t.check('(4) the games take nothing of each other: no sync, no checkpoint loaded or taken',
      !(await synced(d)) && !d.A.hasLog(/checkpoint: both games load/, r.from.A) && same(pB4, r.walked) &&
      (await lua(d.A, 'coop.client.peer_bad')) === 'rom' && (await lua(r.nb, 'coop.client.peer_bad')) === 'rom' &&
      (await cps(d.A)).auto.length === before,
      `synced ${await synced(d)}; B ${posStr(r.walked)} -> ${posStr(pB4)}; peer_bad A ${await lua(d.A, 'coop.client.peer_bad')} B ${await lua(r.nb, 'coop.client.peer_bad')}`);
  } finally { await d.close(); }
}
