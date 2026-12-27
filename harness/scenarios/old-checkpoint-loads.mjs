// SPDX-License-Identifier: GPL-3.0-or-later

// old-checkpoint-loads: a joint checkpoint taken by an older build of the mod loads in this one.
//   (1) A pair runs the Lua of a past commit (one that predates the build fingerprint: its stub sits elsewhere in the ROM and its checkpoints carry
//       no build fingerprint) and takes its first joint checkpoint in both games.
//   (2) Both apps are updated: both reopen with this build's Lua, continue their game (the boot state) and walk away from the
//       checkpoint. They join: both games load the old checkpoint, migrated to this build, both are
//       where it was taken, and both walk on.
//   (3) A saves both games in slot 1: the new checkpoint records this build's fingerprint in both games.
// old-checkpoint-loads-legacy-stub runs the same with fec88fbf (stub version 25). old-checkpoint-refused covers the checkpoints that must be refused, partner-other-build the partners on
// another build or ROM.
import { REC } from '../lib/addr.mjs';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, renameSync, rmSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { Duo, checkpointsOn, savedOnDisk } from '../lib/duo.mjs';
import { Emu, LUA_MAIN, LOCAL, ROOT } from '../lib/emu.mjs';
import { A, pos, posStr, inOverworld } from '../lib/game.mjs';
import { synced, lua } from './joint-save.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'checkpoints across builds: a joint checkpoint of an older build (cd250b07) is migrated and loads in both games';

const STATUS = A.sGlobalScriptContextStatus;
export const idle = async (e) => (await e.r8(STATUS)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
export const same = (p, q) => p && q && p.group === q.group && p.map === q.map && p.x === q.x && p.y === q.y;
export const count = (e, re, from = 0) => e.logs.slice(from).filter((l) => re.test(l)).length;

// The lua/ folder of a past commit (git archive), kept in this ROM's bench folder: the coop_main.lua to start an emulator with
export function oldLua(commit) {
  const dir = join(LOCAL, 'old-lua', commit);
  const main = join(dir, 'lua', 'coop_main.lua');
  if (existsSync(main)) return main;
  const tmp = `${dir}.tmp${process.pid}`;
  rmSync(tmp, { recursive: true, force: true });
  mkdirSync(tmp, { recursive: true });
  const tar = execFileSync('git', ['-C', ROOT, 'archive', '--format=tar', commit, 'lua'], { maxBuffer: 1 << 28 });
  execFileSync('tar', ['-x', '-C', tmp], { input: tar });
  try { renameSync(tmp, dir); } catch { rmSync(tmp, { recursive: true, force: true }); } // another job made it first
  if (!existsSync(main)) throw new Error(`no lua/coop_main.lua in ${commit}`);
  return main;
}

// This game's checkpoints of its pair: { pair, auto: [entries, newest first], slots: [entry or false] x3 }
export async function cps(e) {
  const j = await e.lua(`local c = coop.client; local d = c.cp and c.cp_pair and c.cp.idx.pairs[c.cp_pair]
    local slots = {}
    for k = 1, 3 do slots[k] = d and d.slots[tostring(k)] or false end
    return require("lib.json").encode({ pair = c.cp_pair or "", auto = d and d.auto or {}, slots = slots })`);
  const v = JSON.parse(j);
  if (!Array.isArray(v.auto)) v.auto = [];
  return v;
}
export const newest = async (e) => (await cps(e)).auto[0]?.id ?? '';
export const quiet = async (d) => (await synced(d)) && (await lua(d.A, 'coop.client.cp_expect')) === 'nil' &&
  (await lua(d.B, 'coop.client.cp_expect')) === 'nil' && (await idle(d.A)) && (await idle(d.B));

// What the bench sets after a client starts (Duo.start): fixed routes need no partner sprite beside the player; texts as "either"
async function benchRules(e) {
  await e.lua('local ok, p = pcall(require, "lib.partner"); if ok then p.APART = false end; return "ok"');
  await e.lua('if coop.client.set_rule then coop.client:set_rule("dialogue", "either") end; return "ok"');
}

// A pair on build `scripts` (default this one) that keeps its checkpoints in A/cp and B/cp, as Duo.start makes them
export async function pairOn(states, scripts = [LUA_MAIN]) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, scripts, checkpoints: false });
  for (const e of [d.A, d.B]) { await checkpointsOn(e); await benchRules(e); }
  return d;
}

// The app of `which` ('A' or 'B') closes and opens again with `scripts`, the same .sav and checkpoint folder. edit(index object,
// cp folder) may change the checkpoint files while the app is closed; state: the game it continues (else the title screen).
export async function reopen(d, which, { scripts = [LUA_MAIN], state, edit, before } = {}) {
  const old = d[which];
  d.net.cut(old); // its sockets die at once
  await old.close();
  const cpDir = join(old.dir, 'cp');
  if (edit) {
    const path = join(cpDir, 'index.json');
    const idx = JSON.parse(readFileSync(path, 'utf8'));
    edit(idx, cpDir);
    writeFileSync(path, JSON.stringify(idx));
  }
  const e = await Emu.start({ name: old.name, scripts, sav: old.sav });
  d[which] = e;
  d.ports.set(e, await d.net.portFor(e));
  if (which === 'B') d.port = d.ports.get(e);
  if (state) await e.load(state);
  if (before) await before(e);
  await checkpointsOn(e, { keep: true, saved: savedOnDisk(old.sav) }); // the portal says whether the slot holds a save
  await benchRules(e);
  return e;
}

// Every entry of the index (auto, slots, solo) that names id
export function entriesOf(idx, id) {
  const out = [];
  for (const p of Object.values(idx.pairs ?? {})) {
    for (const e of p.auto ?? []) if (e.id === id) out.push(e);
    for (const e of Object.values(p.slots ?? {})) if (e && e.id === id) out.push(e);
  }
  for (const e of idx.solo ?? []) if (e.id === id) out.push(e);
  return out;
}

// (1) an older build's pair takes its first joint checkpoint. Returns { d, id, atA, atB } with d's games still on the old build.
export async function oldCheckpoint(t, states, commit) {
  const main = oldLua(commit);
  const d = await pairOn(states, [main]);
  await d.connect();
  await d.until(() => synced(d), { max: 600 });
  const first = await d.until(async () => (await newest(d.A)) !== '' && (await newest(d.A)) === (await newest(d.B)), { max: 1200 });
  const id = await newest(d.A);
  const sa = await cps(d.A), sb = await cps(d.B);
  t.check(`(1) the build of ${commit} takes a joint checkpoint in both games, with no fingerprint`,
    first >= 0 && id !== '' && sa.pair === sb.pair && sa.auto[0]?.fp === undefined && sb.auto[0]?.fp === undefined,
    `${first} frames; ${id || '-'}; pair A ${sa.pair} B ${sb.pair}; fp A ${JSON.stringify(sa.auto[0]?.fp)}`);
  return { d, id, atA: await pos(d.A), atB: await pos(d.B) };
}

// A pair saved before pairs had a secret (lua/lib/coop/pairproof.lua): each player is asked "Is this <name>?" and says yes. Returns how many
// were asked (0: the pair has its secret already) and whether anything of the pair was in play before both had answered.
export async function whoIsYes(d) {
  const asks = async (e) => (await lua(e, 'coop.client:_pp_who() ~= nil')) === 'true';
  const pairs = async () => (await Promise.all(d.all.map((e) => lua(e, 'coop.client.cp_pair')))).filter((p) => p !== 'nil').length;
  let asked = 0, early = false;
  await d.until(async () => {
    for (const e of d.all) {
      if (!(await asks(e))) continue;
      if (asked === 0) early = (await pairs()) > 0;
      await e.lua('return tostring(coop.cp_who(true))');
      asked++;
    }
    return (await Promise.all(d.all.map((e) => lua(e, 'coop.client:_pp_proved()')))).every((v) => v === 'true');
  }, { max: 900 });
  return { asked, early };
}

// Both apps reopen on this build, continue the game and walk away from the checkpoint (A left, B down); then they join
export async function bothUpdated(d, states, { editA, editB } = {}) {
  await reopen(d, 'A', { state: states.littleroot, edit: editA });
  await reopen(d, 'B', { state: states.littleroot, edit: editB });
  await d.step(30);
  await d.walk(d.A, 'LEFT', 2);
  await d.walk(d.B, 'DOWN', 2);
  const walkedA = await pos(d.A), walkedB = await pos(d.B);
  const from = { A: d.A.logs.length, B: d.B.logs.length };
  const code = await d.connect();
  const who = await whoIsYes(d);
  return { code, walkedA, walkedB, from, who };
}

export async function run(t, states, commit) {
  const { d, id, atA, atB } = await oldCheckpoint(t, states, commit);
  try {
    // ---- (2) both updated
    const { walkedA, walkedB, from, who } = await bothUpdated(d, states);
    t.check('(2) a pair saved before pairs had a secret: each player is asked once who the partner is, and until then nothing loads',
      who.asked === 2 && !who.early, `asked ${who.asked}`);
    const back = await d.until(async () => (await inOverworld(d.A)) && (await inOverworld(d.B)) && (await newest(d.A)) === id &&
      (await newest(d.B)) === id && (await quiet(d)), { max: 2400 });
    await d.step(60);
    const pA = await pos(d.A), pB = await pos(d.B);
    const mig = /of another build migrated to this one/;
    t.check('(2) both apps updated: both games load the old checkpoint, migrated (no reset to the intro)',
      back >= 0 && d.A.hasLog(mig, from.A) && d.B.hasLog(mig, from.B) && !d.A.crashed && !d.B.crashed,
      `${back} frames; newest A ${await newest(d.A)}, B ${await newest(d.B)} (want ${id}); migrated A ${d.A.hasLog(mig, from.A)} B ${d.B.hasLog(mig, from.B)}; crashed A ${!!d.A.crashed} B ${!!d.B.crashed}`);
    t.check('(2) both are where the checkpoint was taken, not where they had walked',
      same(pA, atA) && same(pB, atB) && !same(pA, walkedA) && !same(pB, walkedB),
      `A ${posStr(walkedA)} -> ${posStr(pA)} (checkpoint ${posStr(atA)}); B ${posStr(walkedB)} -> ${posStr(pB)} (checkpoint ${posStr(atB)})`);
    const refused = msgRe('note.cp_old_refused'), fail = msgRe('note.cp_load_fail');
    t.check('(2) nobody is told of a refusal or a failed load',
      !d.A.hasLog(refused, from.A) && !d.B.hasLog(refused, from.B) && !d.A.hasLog(fail, from.A) && !d.B.hasLog(fail, from.B),
      `refused A ${count(d.A, refused, from.A)} B ${count(d.B, refused, from.B)}; failed A ${count(d.A, fail, from.A)} B ${count(d.B, fail, from.B)}`);
    const wB = await d.walk(d.B, 'DOWN', 1), wA = await d.walk(d.A, 'LEFT', 1);
    t.check('(2) both walk on from there', wB.y > pB.y && wA.x < pA.x, `B ${posStr(pB)} -> ${posStr(wB)}; A ${posStr(pA)} -> ${posStr(wA)}`);

    // ---- (3) a checkpoint of this build records its fingerprint
    await d.until(() => quiet(d), { max: 600 });
    const ok = await lua(d.A, 'coop.cp_save(1)');
    const slot = await d.until(async () => {
      const a = (await cps(d.A)).slots[0], b = (await cps(d.B)).slots[0];
      return a && b && a.id === b.id;
    }, { max: 600 });
    const fa = (await cps(d.A)).slots[0]?.fp, fb = (await cps(d.B)).slots[0]?.fp;
    const me = JSON.parse(await d.A.lua('return require("lib.json").encode(require("lib.build").fp())'));
    t.check('(3) a slot saved by this build records its fingerprint in both games (stub, Lua, mailbox, save layout)',
      ok === 'true' && slot >= 0 && fa && fb && fa.s === me.s && fa.l === me.l && fa.m === me.m && fa.v === me.v &&
      JSON.stringify(fa) === JSON.stringify(fb) && /^[0-9a-f]{16}$/.test(fa.s) && /^[0-9a-f]{16}$/.test(fa.l),
      `cp_save ${ok}; ${slot} frames; A ${JSON.stringify(fa)}; B ${JSON.stringify(fb)}; this build ${JSON.stringify(me)}`);
  } finally { await d.close(); }
}

// The pinned past build predates the Radical Red port (no checkpoints in its Lua): old-checkpoint-hacks and old-checkpoint-refused-hacks pin their own builds
export function skip() {
  return REC.id === 'rr41' ? `old-checkpoint-loads pins cd250b07, before the ${REC.id} port; old-checkpoint-hacks and old-checkpoint-refused-hacks cover it` : undefined;
}

export default (t, states) => run(t, states, 'cd250b07');
