// SPDX-License-Identifier: GPL-3.0-or-later

// crash-resume: a pair does not lose progress when the app is killed with `kill -9` and resumed with Continue.
// Each iteration: a fresh pair (the base game's start state in both) plays a random 20-120 s (random walks of both players), makes a progress
// mark (money) and saves together from the START menu (joint save 1, which also takes a pair autosave: lua/lib/checkpoint.lua), plays on,
// marks again and saves a second time; then one or both emulator PROCESSES get SIGKILL (nothing flushes, nothing is closed):
//   host      only the host (A) dies, the guest keeps running; the host restarts, picks CONTINUE and makes a new room, the guest joins it
//   guest     only the guest (B) dies; it restarts, picks CONTINUE and joins the host's room
//   both      both die; both restart, pick CONTINUE and the pair is made again
//   mid-both / mid-host / mid-guest   the same, but the kill lands INSIDE the second joint save: the bench watches the saved file and kills a random
//                                     0-400 frames after the flash first changes, so the write is torn
// Checked every iteration: the .sav files parse (Gen 3 sectors: signature, checksum, ids, counter; harness/lib/save-image.mjs) right after the
// kill; the save counter is not behind the last completed save; each restarted game CONTINUEs to exactly its last completed save (a torn
// save: to exactly the previous or the new one, never a mix); after the pair is made again neither player is behind that save (joint save
// number, money, party size, shared story) and both hold the same shared story and joint save number; a model of the portal's
// RomLibrary.backup_save copies each .sav before each restart and no copy is corrupt. Every iteration's
// hashes are written to <run folder>/results.jsonl.
// Invented memory setup: the progress marks (money) are written by the bench; the rest is played.
//   COOP_ROM=<base> [COOP_PATCH=<hack>] COOP_LOCAL=.local-<id> [COOP_CRASH_N=10] [COOP_CRASH_SEED=1204] [COOP_CRASH_CASES=host,mid-both] [COOP_CRASH_ONLY=4,9]
//     node harness/run.mjs crash-resume
import { join } from 'node:path';
import { mkdirSync, rmSync, readFileSync, writeFileSync, appendFileSync, existsSync, readdirSync, copyFileSync } from 'node:fs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { Emu, LOCAL, LUA_MAIN } from '../lib/emu.mjs';
import { givePokemon, pos, A as SYM, inOverworld } from '../lib/game.mjs';
import { step } from './pair-trade.mjs';
import { REC } from '../lib/addr.mjs';
import { synced, joint, lua, saveFromMenu } from './joint-save.mjs';
import { fingerprint, continueAndSettle, sharedStory, diffList } from '../lib/continue-bench.mjs';
import { parseSave, selfTest, sha1, isBlank, useFamily } from '../lib/save-image.mjs';
useFamily(process.env.COOP_PATCH ? 'rr' : 'vanilla'); // a patched ROM here is Radical Red, whose sections are larger (see save-image.mjs)

export const title = 'kill -9 of one or both players (also inside a joint save) and CONTINUE: the save parses, no progress behind the last save, both resume the same story';
export const unlocked = true;

const CASES = (process.env.COOP_CRASH_CASES ?? 'host,guest,both,mid-both,mid-host,mid-guest').split(',').filter(Boolean);
const N = Number(process.env.COOP_CRASH_N ?? 10);
const SEED = Number(process.env.COOP_CRASH_SEED ?? 1204);
const ONLY = (process.env.COOP_CRASH_ONLY ?? '').split(',').filter(Boolean).map(Number); // iteration numbers to run (the others are skipped, their seeds stay)
const BACKUP_KEEP = 5; // RomLibrary.backup_keep

function rngOf(seed) { // mulberry32
  let a = seed >>> 0;
  return () => { a = (a + 0x6D2B79F5) >>> 0; let t = Math.imul(a ^ (a >>> 15), 1 | a); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
}
const ri = (rand, lo, hi) => lo + Math.floor(rand() * (hi - lo + 1));
const read = (p) => (existsSync(p) ? readFileSync(p) : Buffer.alloc(0));

// The portal's RomLibrary.backup_save as a model: a rotating copy, a blank (all 0xFF) file or one equal to the newest copy skipped
function backupSave(sav, dir, n) {
  mkdirSync(dir, { recursive: true });
  const data = read(sav);
  if (!data.length || isBlank(data)) return null;
  const old = readdirSync(dir).filter((f) => f.endsWith('.sav')).sort();
  if (old.length && sha1(read(join(dir, old.at(-1)))) === sha1(data)) return null;
  const name = `${String(Date.now()).padStart(14, '0')}-${old.length + n}.sav`;
  writeFileSync(join(dir, name), data);
  for (const f of readdirSync(dir).filter((x) => x.endsWith('.sav')).sort().slice(0, -BACKUP_KEEP)) rmSync(join(dir, f));
  return name;
}

class KilledMid extends Error {}
const kill9 = async (e) => { if (e.dead) return; e.proc.kill('SIGKILL'); await e.exited; };

// Makes the emulator `who` ('A' | 'B') die by SIGKILL and starts a new process on the same .sav in the same pair
async function respawn(d, who, sav) {
  const old = d[who];
  await kill9(old);
  d.ports.delete(old);
  const e = await Emu.start({ name: who, scripts: [LUA_MAIN], sav });
  d[who] = e;
  d.ports.set(e, await d.net.portFor(e));
  if (who === 'B') d.port = d.ports.get(e);
  await checkpointsOn(e, { keep: true });
  await e.lua('coop.client:set_rule("dialogue", "either")');
  await e.lua('require("lib.partner").APART = false; return "ok"');
  return e;
}

// Kills during the save: after the watched .sav first changes, `after` more frames, then the `victims` die (the call that was stepping throws KilledMid)
function armKill(d, watch, victims, after) {
  const orig = d.step.bind(d);
  const first = read(watch);
  const plan = { hit: false, frames: -1, left: after };
  d.step = async (n) => {
    for (let left = n; left > 0; left -= 2) {
      const k = Math.min(2, left);
      await orig(k);
      if (!plan.hit) { if (!read(watch).equals(first)) { plan.hit = true; plan.frames = 0; } continue; }
      plan.frames += k;
      if (plan.frames >= plan.left) { await Promise.all(victims.map((v) => kill9(d[v]))); d.step = orig; throw new KilledMid(); }
    }
  };
  return { plan, disarm: () => { d.step = orig; } };
}

const progress = async (e) => ({ fp: await fingerprint(e, null) });
const partyLen = (fp) => (fp.party ? fp.party.split(' ').length : 0);
// not behind: the joint save number, money, party size and every entry of the shared story the saved game had
function behind(saved, now) {
  const why = [];
  if (now.joint < saved.joint) why.push(`joint ${now.joint} < ${saved.joint}`);
  if (Number(now.money) < Number(saved.money)) why.push(`money ${now.money} < ${saved.money}`);
  if (partyLen(now) < partyLen(saved)) why.push(`party ${partyLen(now)} < ${partyLen(saved)}`);
  const have = new Set(now.story.split(','));
  const lost = saved.story.split(',').filter((k) => k && !have.has(k));
  if (lost.length) why.push(`story lost ${lost.slice(0, 6).join(' ')}`);
  return why;
}

// Random walks of both players, kept in a box around where they started: the town's edges are exits (the north one starts the game's
// own "do not go out without a Pokémon" scene, which locks the field and waits for the player: not what this test is about)
const BOX = { x: 5, y: 3 };
async function play(d, rand, frames, home) {
  let used = 0;
  while (used < frames) {
    const who = rand() < 0.5 ? d.A : d.B;
    const p = await pos(who);
    const dirs = ['LEFT', 'RIGHT', 'UP', 'DOWN'].filter((x) => !p || p.map !== home.map || (
      !(x === 'LEFT' && p.x <= home.x - BOX.x) && !(x === 'RIGHT' && p.x >= home.x + BOX.x) && !(x === 'UP' && p.y <= home.y - BOX.y) && !(x === 'DOWN' && p.y >= home.y + BOX.y)));
    const dir = dirs[Math.floor(rand() * dirs.length)];
    const n = 1;
    await d.walk(who, dir, n);
    used += n * 16 + 14;
  }
  return used;
}

async function iteration(t, states, k, kind, base) {
  const rand = rngOf(SEED + k * 7919);
  const dir = join(base, `it${String(k).padStart(2, '0')}-${kind}`);
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
  const sav = { A: join(dir, 'A.sav'), B: join(dir, 'B.sav') };
  const rec = { k, kind, seed: SEED + k * 7919, game: REC.id };
  const mid = kind.startsWith('mid-');
  const victims = (mid ? kind.slice(4) : kind) === 'both' ? ['A', 'B'] : (mid ? kind.slice(4) : kind) === 'host' ? ['A'] : ['B'];
  const label = `#${k} ${kind}`;
  let d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, savA: sav.A, savB: sav.B });
  let saved1, saved2, counters = {};
  try {
    await d.connect();
    const ok = await d.until(() => synced(d), { max: 900 });
    if (ok < 0) throw new Error('the pair does not sync');
    // ---- play, mark, save 1 (joint), play, mark, save 2
    const total = ri(rand, 1200, 7200);
    rec.playFrames = total;
    const home = await pos(d.A);
    await play(d, rand, Math.floor(total / 2), home);
    for (const [e, i] of [[d.A, 0], [d.B, 1]]) { await e.lua(`coop.client.save:set_money(${1000 * (k + 1) + 10 * i + 1})`); await givePokemon(e, { slot: 0 }); }
    await d.step(30);
    const r1 = await saveFromMenu(d, rand() < 0.5 ? d.A : d.B);
    await d.step(180);
    saved1 = { A: (await progress(d.A)).fp, B: (await progress(d.B)).fp };
    counters.c1 = parseSave(read(sav.A)).counter;
    rec.save1 = { frames: r1.frames, joint: saved1.A.joint, counterA: counters.c1, counterB: parseSave(read(sav.B)).counter, cp: readdirSync(join(d.A.dir, 'cp')).length };
    await play(d, rand, total - Math.floor(total / 2), home);
    for (const [e, i] of [[d.A, 0], [d.B, 1]]) { await e.lua(`coop.client.save:set_money(${1000 * (k + 1) + 500 + 10 * i + 2})`); await givePokemon(e, { slot: 1 }); }
    await d.step(30);
    let killedMid = false;
    // what the game is as the second save starts: the save in flight writes exactly this, with the joint save number one higher
    const pre2 = { A: (await progress(d.A)).fp, B: (await progress(d.B)).fp };
    const cand2 = { A: { ...pre2.A, joint: saved1.A.joint + 1 }, B: { ...pre2.B, joint: saved1.A.joint + 1 } };
    rec.attempts = [];
    for (let attempt = 0; attempt < 3 && !killedMid; attempt++) {
      const saver = (rand() < 0.5) !== (attempt % 2 === 1) ? d.A : d.B;
      let r2 = null;
      if (mid) {
        const arm = armKill(d, sav[saver.name], victims, ri(rand, 0, 400));
        rec.killAfterFlashChange = arm.plan.left;
        try { r2 = await saveFromMenu(d, saver); } catch (x) { if (!(x instanceof KilledMid)) throw x; killedMid = true; }
        arm.disarm();
      } else { r2 = await saveFromMenu(d, saver); await d.step(180); }
      if (killedMid) { rec.attempts.push({ saver: saver.name, killedMid }); break; } // torn by the kill
      const j = await joint(d.A);
      rec.attempts.push({ saver: saver.name, frames: r2?.frames ?? null, asked: r2?.asked, joint: j, synced: await synced(d), posA: (await pos(d.A))?.map, posB: (await pos(d.B))?.map,
        lockA: await d.A.r8(SYM.sLockFieldControls), lockB: await d.B.r8(SYM.sLockFieldControls), uiA: (await step(d.A))?.ui, uiB: (await step(d.B))?.ui, ovA: await inOverworld(d.A), ovB: await inOverworld(d.B), p: await pos(d.A), q: await pos(d.B) });
      if (j > saved1.A.joint) break; // the second joint save completed
      await d.step(120); // the save did not start (the field was busy): try again from the other player
    }
    if (!killedMid && (await joint(d.A)) <= saved1.A.joint) throw new Error(`the second joint save never completed (${JSON.stringify(rec.attempts)})`);
    if (mid && !killedMid) rec.midNote = 'the save finished before the kill fired';
    if (!killedMid) {
      saved2 = { A: (await progress(d.A)).fp, B: (await progress(d.B)).fp };
      // unsaved play after the save: it may be lost, the save may not
      await play(d, rand, ri(rand, 60, 400), home);
      await d.step(10);
      await Promise.all(victims.map((v) => kill9(d[v])));
    }
    rec.killedMid = killedMid;
    rec.midSavedBeforeKill = !!saved2;

    // ---- the files as the kill left them
    const parsed = {};
    for (const w of ['A', 'B']) parsed[w] = parseSave(read(sav[w]));
    // what each game must be when it loads its file: the last completed save; for a save torn by the kill, the new one if its counter landed in the file, else the previous
    const landed = (w) => parsed[w].ok && parsed[w].counter > rec.save1[`counter${w}`];
    const expect = Object.fromEntries(['A', 'B'].map((w) => [w, killedMid ? (landed(w) ? cand2[w] : saved1[w]) : saved2[w]]));
    rec.landed = { A: landed('A'), B: landed('B') };
    rec.afterKill = Object.fromEntries(['A', 'B'].map((w) => [w, { hash: parsed[w].hash, ok: parsed[w].ok, slot: parsed[w].slot, counter: parsed[w].counter, why: parsed[w].why, slots: parsed[w].slots.map((s) => (s.valid ? s.counter : s.why)), killed: victims.includes(w) }]));
    t.check(`${label}: the .sav files parse after the kill (a slot with all sectors valid)`, parsed.A.ok && parsed.B.ok,
      `A ${parsed.A.ok ? `slot ${parsed.A.slot} counter ${parsed.A.counter}` : parsed.A.why}; B ${parsed.B.ok ? `slot ${parsed.B.slot} counter ${parsed.B.counter}` : parsed.B.why}`);
    // a killed emulator's file is the one the kill left; a survivor's file is a live one (its writes are whole saves), checked too
    for (const w of victims) {
      const c1 = rec.save1.counterA; // both sides saved joint 1: the counters equal (the slot rotation is the game's)
      t.check(`${label}: ${w}'s save counter (${parsed[w].counter}) is not behind the last completed save (>= ${c1}${killedMid ? ', the torn one may or may not have landed' : ''})`,
        parsed[w].ok && parsed[w].counter >= (rec.save1[`counter${w}`] ?? c1), `counter ${parsed[w].counter}`);
    }

    // ---- the portal's start backup (model), then the restart: only the killed processes restart
    const backups = {};
    for (const w of ['A', 'B']) if (victims.includes(w)) backups[w] = backupSave(sav[w], join(dir, 'save_backups', w), 0);
    if (victims.length === 2) {
      await d.close();
      d = await Duo.start({ savA: sav.A, savB: sav.B, checkpoints: 'keep' });
      const back = await Promise.all([continueAndSettle(d, d.A), continueAndSettle(d, d.B)]);
      rec.continueFrames = back;
      const fp = { A: (await progress(d.A)).fp, B: (await progress(d.B)).fp };
      rec.afterContinue = fp;
      for (const w of ['A', 'B']) {
        const x = expect[w];
        const exact = x.joint === fp[w].joint && x.money === fp[w].money && x.party === fp[w].party && x.story === fp[w].story && x.pos === fp[w].pos;
        t.check(`${label}: ${w} CONTINUEs exactly to ${killedMid ? `the previous or the new save, whichever the file holds (${landed(w) ? 'new' : 'previous'}), never a mix` : 'its last completed save'}`, back[w === 'A' ? 0 : 1] >= 0 && exact,
          `back ${back}; joint ${fp[w].joint}, money ${fp[w].money}, party ${partyLen(fp[w])}, pos ${fp[w].pos}; expected joint ${x.joint} money ${x.money} party ${partyLen(x)} pos ${x.pos}`);
      }
      await d.connect();
    } else {
      const who = victims[0];
      const other = who === 'A' ? d.B : d.A;
      const e = await respawn(d, who, sav[who]);
      const back = await continueAndSettle(d, e);
      rec.continueFrames = [back];
      const fp = (await progress(e)).fp;
      rec.afterContinue = { [who]: fp };
      const x = expect[who];
      const exact = x.joint === fp.joint && x.money === fp.money && x.party === fp.party && x.story === fp.story && x.pos === fp.pos;
      t.check(`${label}: ${who} CONTINUEs exactly to ${killedMid ? `the previous or the new save, whichever the file holds (${landed(who) ? 'new' : 'previous'}), never a mix` : 'its last completed save'}`,
        back >= 0 && exact, `back ${back}; joint ${fp.joint}, money ${fp.money}, party ${partyLen(fp)}, pos ${fp.pos}; expected joint ${x.joint} money ${x.money} party ${partyLen(x)} pos ${x.pos}`);
      // the pair is made again: the survivor leaves its dead room; a new host makes a new room, a new guest joins the old one
      if (who === 'A') {
        await d.B.lua('coop.client:leave()');
        await d.step(60);
        await d.A.lua(`coop.host("127.0.0.1", ${d.ports.get(d.A)})`);
        const got = await d.until(async () => (await d.A.lua('return tostring(coop.client.room)')) !== 'nil', { max: 300 });
        if (got < 0) throw new Error('the restarted host gets no room code');
        const code = await d.A.lua('return tostring(coop.client.room)');
        await d.B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(d.B)})`);
      } else {
        const code = await d.A.lua('return tostring(coop.client.room)');
        await d.B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(d.B)})`);
      }
      void other;
    }

    // ---- the pair together again: nobody behind the last save, the same story in both
    const link = await d.until(() => synced(d), { max: 2400 });
    await d.step(600);
    const now = { A: (await progress(d.A)).fp, B: (await progress(d.B)).fp };
    rec.afterRejoin = { link, A: now.A, B: now.B };
    const sa = await sharedStory(d.A), sb = await sharedStory(d.B);
    for (const w of ['A', 'B']) {
      const lag = behind(expect[w], now[w]);
      t.check(`${label}: after the pair is made again ${w} is not behind the last completed save`, link >= 0 && lag.length === 0,
        `link ${link}; joint ${now[w].joint} money ${now[w].money} party ${partyLen(now[w])}; ${lag.join('; ') || 'nothing missing'}`);
    }
    t.check(`${label}: both players hold the same shared story and the same joint save number`, link >= 0 && diffList(sa, sb) === 'none' && now.A.joint === now.B.joint,
      `story diff ${diffList(sa, sb)}; joint ${now.A.joint}/${now.B.joint}`);
    const fin = ['A', 'B'].map((w) => parseSave(read(sav[w])));
    rec.final = fin.map((p, i) => ({ who: 'AB'[i], hash: p.hash, ok: p.ok, counter: p.counter }));
    t.check(`${label}: the .sav files still parse at the end`, fin.every((p) => p.ok), fin.map((p) => (p.ok ? `counter ${p.counter}` : p.why)).join('; '));
    // ---- the backups folder: every copy parses
    const bad = [];
    let nb = 0;
    for (const w of ['A', 'B']) {
      const bd = join(dir, 'save_backups', w);
      if (!existsSync(bd)) continue;
      for (const f of readdirSync(bd).filter((x) => x.endsWith('.sav'))) { nb++; const p = parseSave(read(join(bd, f))); if (!p.ok) bad.push(`${w}/${f}: ${p.why}`); }
    }
    rec.backups = { files: nb, corrupt: bad.length };
    t.check(`${label}: no file in the backups folder is corrupt`, nb > 0 && bad.length === 0, `${nb} copies; ${bad.join(' | ') || 'all parse'}`);
  } finally {
    await d.close().catch(() => {});
    rec.done = true;
  }
  return rec;
}

export default async function (t, states) {
  const base = join(LOCAL, ...(process.env.COOP_JOB ? [`job${process.env.COOP_JOB}`] : []), 'crash-resume');
  rmSync(base, { recursive: true, force: true });
  mkdirSync(base, { recursive: true });
  const results = join(base, 'results.jsonl');
  t.note(`run folder ${base}; ${N} iterations, seed ${SEED}, cases ${CASES.join(',')}`);
  let first = true;
  for (let k = 0; k < N; k++) {
    const kind = CASES[k % CASES.length];
    if (ONLY.length && !ONLY.includes(k)) continue;
    let rec;
    try { rec = await iteration(t, states, k, kind, base); } catch (x) {
      if (!(x instanceof Error)) throw x;
      t.check(`#${k} ${kind}: the iteration ends without error`, false, x.stack ?? x.message);
      rec = { k, kind, error: x.message };
    }
    appendFileSync(results, `${JSON.stringify(rec)}\n`);
    if (first && existsSync(join(base, `it${String(k).padStart(2, '0')}-${kind}`, 'A.sav'))) {
      first = false;
      const st = selfTest(read(join(base, `it${String(k).padStart(2, '0')}-${kind}`, 'A.sav')), rngOf(SEED), 400);
      t.check('the save parser rejects a flipped bit in a real save (self test)', st.base && st.accepted <= 2, `${st.accepted} of ${st.tries} damaged copies accepted`);
    }
  }
}
