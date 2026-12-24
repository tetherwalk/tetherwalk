// SPDX-License-Identifier: GPL-3.0-or-later

// rr41-basics: Pokémon Radical Red 4.1 (lua/data/rr41, a closed FireRed + CFRU
// fork) with the SHIPPED stub through the real Lua client on both hosts,. (1) The client routes the record and
// installs the stub; every write of the install plan (the hooks of every kind, CFRU's word hooks and lib/cfru.lua's exp-bank site and
// veneer) reads back from the bus; the mailbox lives in FireRed's EWRAM home; the heartbeat runs for 600 frames on both. (2) A state
// saved with the patch on loads in a fresh host and the bench re-patches it first; (2b) one saved under another build of the stub is migrated. (3) From an in-game save (the boot's, lib/boot.mjs
// bootRadicalRed): both hosts power on, pick Continue and the client installs once the overworld runs; then one host soft-resets
// (A+B+START+SELECT), picks Continue again and the client installs again with a fresh mailbox while the partner's keeps running.
// Runs only on Radical Red under the bench-only unlock (the record stays playable = false):
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<"Radical Red v4.1.ups"> COOP_BENCH_UNLOCK=rr41 COOP_LOCAL=.local-rr41 node harness/run.mjs rr41-basics
// Anywhere else it SKIPs. The states come from the bench's scripted new game (bootRadicalRed): legs (1) and (2) start from
// Pallet Town's state, leg (3) from the in-game save the boot made beside it ($COOP_LOCAL/states/littleroot.sav), copied per host.
import { existsSync, copyFileSync, readFileSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { Emu, KEY, ROOT, LOCAL, LUA_MAIN } from '../lib/emu.mjs';
import { REC, A, K, hex8 } from '../lib/addr.mjs';
import { state, savFile } from '../lib/boot.mjs';

export const title = 'Radical Red: the stub through the client on CFRU\'s hooks, the heartbeat on one host and on two linked hosts, a state-load re-patch';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Pokémon Radical Red 4.1 only (COOP_ROM=<FireRed English rev0> COOP_PATCH=<the Radical Red patch> COOP_BENCH_UNLOCK=rr41); the active ROM is ${REC.id}`;
  return undefined;
}

const say = (m) => console.log(`  [rr41-basics] ${m}`);
const BOOT_STATE = state('littleroot'), BOOT_SAV = savFile('littleroot');

// ---- data: lua/lib/mailbox.lua (the offsets of patches/mailbox.h)
let D;
function data() {
  if (D) return D;
  const mbSrc = readFileSync(join(ROOT, 'lua', 'lib', 'mailbox.lua'), 'utf8');
  const OFF = Object.fromEntries([...mbSrc.match(/\n  OFF = \{([\s\S]*?)\n  \},/)[1].matchAll(/(\w+) = (0x[0-9A-F]+)/g)].map((m) => [m[1], Number(m[2])]));
  const MAGIC = Number(/\n  MAGIC = (0x[0-9A-F]+),/.exec(mbSrc)[1]);
  D = { OFF, MAGIC, MB: K.MAILBOX };
  return D;
}
const mb = { r32: (e, k) => e.r32(data().MB + data().OFF[k]) };
const cb2 = (e) => e.r32(A.gMain + 4);
const world = async (e) => (await cb2(e)) === (A.CB2_Overworld | 1);
// free: the overworld, no script running (FireRed's context status 2) and the field controls unlocked
const free = async (e) => (await world(e)) && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;

// each off_here() item with the phases of the names in its brackets (lua/data/rr41/symbols.lua's witness list "NAME = false ...: unresolved"
// and names.lua's rows)
function offPhases(items) {
  const read = (f) => readFileSync(join(ROOT, 'lua', 'data', 'rr41', f), 'utf8');
  if (!read('symbols.lua').includes('--')) return null; // lean data: the rows carry no phase to compare with
  const phase = new Map([...read('symbols.lua').matchAll(/^ {2}-- {3}(\w+) = false\b.*?: unresolved \((\w+)\)/gm),
    ...read('names.lua').matchAll(/^ {2}\["(\w+)"\] = false, -- unresolved \((\w+)\)/gm)].map((m) => [m[1], m[2]]));
  return items.map((item) => {
    const names = [...item.matchAll(/\(([^)]*)\)/g)].flatMap((m) => m[1].split(/,\s*/));
    return { item, phases: names.map((n) => phase.get(n) ?? `${n}: no phase`) };
  });
}

// A every 30 frames until the player is free for `hold` checks in a row (the Continue warp and the game's own scripts first). step(n): advance
// n frames (one host, or the duo). Returns, per host, the frames it took and the first frame the overworld ran, or -1.
async function toFree(es, step, { max, hold = 20 }) {
  const run = es.map(() => 0), first = es.map(() => -1), done = es.map(() => -1);
  for (let f = 0; f < max; f += 30) {
    for (const [i, e] of es.entries()) {
      if (done[i] >= 0) continue;
      if (first[i] < 0 && (await world(e))) first[i] = f;
      run[i] = (await free(e)) ? run[i] + 1 : 0;
      if (run[i] >= hold) done[i] = f;
    }
    if (done.every((x) => x >= 0)) break;
    await Promise.all(es.map((e, i) => e.keys(done[i] < 0 ? KEY.A : 0)));
    await step(4);
    await Promise.all(es.map((e) => e.keys(0)));
    await step(26);
  }
  return es.map((_, i) => ({ frames: done[i], world: first[i] }));
}

// ---- Lua in each host's client
const INSTALLED = 'return tostring(require("lib.loader").installed(coop.client.env))';
// install.mjs's proof over the client's own env: the stub byte for byte, gMain.callback1 = its entry, and every write of the
// loader's own plan (lib/loader.lua hook_plan: veneers, the hook sites of every kind, the link-mark fix, lib/cfru.lua's writes)
// on the bus; the hooks by kind from expected.lua; the CFRU writes counted on their own
const PROOF = `
local loader, expected, stub, mailbox, cfru = require("lib.loader"), require("data.expected"), require("data.stub"), require("lib.mailbox"), require("lib.cfru")
local env = coop.client.env
local mem, img = env.mem, loader.stub_image()
local hooks = {}
for i, name in ipairs(stub.hooks or mailbox.STUB_HOOKS) do hooks[name] = string.unpack("<I4", img, 16 + (i - 1) * 4 + 1) end
local plan = loader.hook_plan(hooks)
local ok, bad = 0, {}
for _, p in ipairs(plan) do
  if mem.readRange(p.addr, #p.bytes) == p.bytes then ok = ok + 1 else bad[#bad + 1] = string.format("%08X", p.addr) end
end
local kinds = {}
for _, h in ipairs(expected.hooks) do kinds[h[2]] = (kinds[h[2]] or 0) + 1 end
local ks = {}
for k, n in pairs(kinds) do ks[#ks + 1] = n .. " " .. k end
table.sort(ks)
local cf, cfok = cfru.plan(hooks, loader.bl_bytes, function(t) return string.pack("<I2I2I4", 0x4B00, 0x4718, t) end), 0
for _, p in ipairs(cf) do if mem.readRange(p.addr, #p.bytes) == p.bytes then cfok = cfok + 1 end end
return string.format("rec=%s stubgame=%s stub=%s bytes=%d cb1=%s writes=%d/%d hooks=%d (%s) cfru=%d/%d bad=%s", require("lib.romselect").find(env).id,
  img:sub(13, 16), mem.readRange(stub.base, #img) == img and "ok" or "differs", #img,
  mem.read32(require("data.symbols").addr.gMain) == loader.entry() and "ours" or "not ours", ok, #plan, #expected.hooks, table.concat(ks, ", "),
  cfok, #cf, table.concat(bad, ","))`;
const proofOk = (p) => /stub=ok/.test(p) && /cb1=ours/.test(p) && /stubgame=BPRE/.test(p) && /writes=(\d+)\/\1 /.test(p) &&
  /cfru=2\/2/.test(p) && /\d+ word/.test(p) && /bad=$/.test(p);

// the boot's state (lib/boot.mjs bootRadicalRed, made by the bench's ensureStates before any scenario): Pallet Town in front of the door, saved
// in game beside it. Exported for a first step (rr41-trainer-party).
export async function boot() {
  if (!existsSync(BOOT_STATE) || !existsSync(BOOT_SAV)) throw new Error(`no boot state or in-game save at ${BOOT_STATE} (lib/boot.mjs bootRadicalRed makes both)`);
  return BOOT_STATE;
}

export default async function (t) {
  const { MAGIC, MB } = data();
  const st = await boot();
  // ---- (1) the client's own install on both hosts from the boot state, then 600 frames with the client running
  {
    const d = await Duo.start({ stateA: st, stateB: st });
    const es = [d.A, d.B];
    const both = async (src) => Promise.all(es.map((e) => e.lua(src)));
    try {
      await d.connect();
      await d.until(async () => (await both(INSTALLED)).every((s) => s === 'true'), { max: 600 });
      const inst = await both(`return require("lib.romselect").find(coop.client.env).id .. " " .. ${INSTALLED.replace('return ', '')}`);
      t.check('the client routes the Radical Red record under the bench-only unlock and installs the stub on both hosts',
        inst.every((s) => s === 'rr41 true'), inst.join(' | '));
      const proof = await both(PROOF);
      t.check('the shipped rr41 stub is in the ROM copy byte for byte, callback1 is its entry and every write of the install plan (word hooks and CFRU\'s exp-bank site included) reads back from the bus',
        proof.every(proofOk), proof.join(' | '));
      // the mailbox's home is FireRed's EWRAM block (lua/data/rr41/symbols.lua MAILBOX)
      const magic = await Promise.all(es.map((e) => mb.r32(e, 'MAGIC')));
      t.check('the mailbox lives at FireRed\'s EWRAM home (0x0203F780) and holds its magic on both hosts',
        MB === 0x0203F780 && magic.every((m) => m === MAGIC), `mailbox ${hex8(MB)}, magic ${magic.map(hex8).join(' / ')}`);
      const off = (await d.A.lua('return table.concat(require("lib.coop").off_here(), "|")')).split('|').filter(Boolean);
      const later = offPhases(off);
      if (later === null) t.note(`coop.off_here(): ${off.join('; ')} (lua/data carries no comments here: phases not checked)`);
      else t.check('coop.off_here() lists only items still open (every name it gives is an unresolved row of the open phases)',
        later.every((x) => x.phases.length > 0 && x.phases.every((p) => ['Q6', 'Q7'].includes(p))),
        later.map((x) => `${x.item} [${x.phases.join(',') || 'no phase'}]`).join('; '));
      const hb0 = await Promise.all(es.map((e) => mb.r32(e, 'HEARTBEAT')));
      await d.step(600);
      const hb = await Promise.all(es.map(async (e, i) => (await mb.r32(e, 'HEARTBEAT')) - hb0[i]));
      const inWorld = await Promise.all(es.map(world));
      const still = await both(INSTALLED);
      t.check('the heartbeat runs on both hosts for 600 frames with the client on (still in the overworld, still installed)',
        hb.every((h) => h >= 500) && inWorld.every(Boolean) && still.every((s) => s === 'true'),
        `heartbeat +${hb.join(' / +')}, overworld ${inWorld.join('/')}, installed ${still.join('/')}`);

      // ---- (2) a state saved with the patch on, loaded in a fresh host: harness/lib/emu.mjs load() re-patches the ROM copy through
      // the client's loader before the first frame, so the stub's callback1 finds its code
      const ss = join(d.A.dir, 'rr41-basics-patched.ss0');
      await d.A.save(ss);
      const fresh = await Emu.start({ name: 'rr41-basics-fresh', scripts: [LUA_MAIN] });
      try {
        await fresh.load(ss);
        const hbF = await mb.r32(fresh, 'HEARTBEAT');
        await fresh.frames(120);
        const cb1 = await fresh.r32(A.gMain), entry = Number(await fresh.lua('return require("lib.loader").entry()'));
        const hbF2 = (await mb.r32(fresh, 'HEARTBEAT')) - hbF;
        const proofF = await fresh.lua(PROOF);
        t.check('a state saved with the patch on loads in a fresh host: the bench re-patches before the first frame and the stub runs on',
          fresh.repatched === 'true' && cb1 === entry && (await world(fresh)) && hbF2 >= 100 && proofOk(proofF),
          `re-patch ${fresh.repatched}; callback1 ${hex8(cb1)} (entry ${hex8(entry)}); cb2 ${hex8(await cb2(fresh))}; heartbeat +${hbF2} in 120 frames; ${proofF}`);
      } finally { await fresh.close(); rmSync(ss, { force: true }); }

      // ---- (2b) a state saved under another build of the stub (callback1 an older entry, as every rebuild of patches/ moves it):
      // load() migrates it as a checkpoint of another build is migrated (lib/loader.lua migrate_state). Before, the ROM copy stayed
      // unpatched, the loader refused to install and no command of the mod ran
      const old = join(d.A.dir, 'rr41-basics-old-stub.ss0');
      const oldEntry = Number(await d.A.lua('return require("lib.loader").entry()')) - 0x28;
      await d.A.w32(A.gMain, oldEntry);
      await d.A.save(old);
      const mig = await Emu.start({ name: 'rr41-basics-migrate', scripts: [LUA_MAIN] });
      try {
        await mig.load(old);
        const hbM = await mb.r32(mig, 'HEARTBEAT');
        await mig.frames(120);
        const cb1 = await mig.r32(A.gMain), entry = Number(await mig.lua('return require("lib.loader").entry()'));
        const hbM2 = (await mb.r32(mig, 'HEARTBEAT')) - hbM;
        const proofM = await mig.lua(PROOF);
        t.check('a state saved under another build of the stub loads in a fresh host: the bench migrates it (callback1 back to the game\'s, install) and this stub runs on',
          mig.repatched === 'migrated' && cb1 === entry && (await world(mig)) && hbM2 >= 100 && proofOk(proofM),
          `re-patch ${mig.repatched}; saved callback1 ${hex8(oldEntry)}; callback1 ${hex8(cb1)} (entry ${hex8(entry)}); cb2 ${hex8(await cb2(mig))}; heartbeat +${hbM2} in 120 frames; ${proofM}`);
      } finally { await mig.close(); rmSync(old, { force: true }); }
    } finally {
      await d.close();
    }
  }

  // ---- (3) Continue from an in-game save on both hosts, then a soft reset on B and Continue again
  const savs = ['A', 'B'].map((n) => join(LOCAL, `rr41-basics-${n}.sav`));
  for (const sv of savs) copyFileSync(BOOT_SAV, sv);
  // joint checkpoints off: the reset below is a test of the install, not of the joint save (reset-without-saving covers a partner's reset with them)
  const d = await Duo.start({ savA: savs[0], savB: savs[1], checkpoints: false });
  const es = [d.A, d.B];
  const both = async (src) => Promise.all(es.map((e) => e.lua(src)));
  try {
    await d.connect();
    const r = await toFree(es, (n) => d.step(n), { max: 6000 });
    const inst = await d.until(async () => (await both(INSTALLED)).every((x) => x === 'true'), { max: 600 });
    const magic = await Promise.all(es.map((e) => mb.r32(e, 'MAGIC')));
    const proof = await both(PROOF);
    say(`continue: overworld at ${r.map((x) => x.world).join(' / ')} frames, free at ${r.map((x) => x.frames).join(' / ')}`);
    t.check('from an in-game save both hosts pick Continue (A every 30 frames), reach the overworld and a free player, and the client installs on both after the Continue warp',
      r.every((x) => x.world >= 0 && x.frames >= 0) && inst >= 0 && magic.every((m) => m === MAGIC) && proof.every(proofOk),
      `overworld at ${r.map((x) => x.world).join('/')}, free at ${r.map((x) => x.frames).join('/')}, installed after +${inst}; magic ${magic.map(hex8).join('/')}; ${proof[0]}`);
    const hb0 = await Promise.all(es.map((e) => mb.r32(e, 'HEARTBEAT')));
    await d.step(300);
    const hb = await Promise.all(es.map(async (e, i) => (await mb.r32(e, 'HEARTBEAT')) - hb0[i]));
    t.check('after Continue the heartbeat runs on both for 300 frames', hb.every((h) => h >= 250), `heartbeat +${hb.join(' / +')}`);

    // the soft reset on B: the four keys held (the BIOS reset clears RAM, the mailbox with it; the patched ROM copy stays)
    await d.B.keys(KEY.A | KEY.B | KEY.START | KEY.SELECT);
    await d.step(20);
    await d.B.keys(0);
    await d.step(10);
    const gone = { cb2: await cb2(d.B), magic: await mb.r32(d.B, 'MAGIC'), installed: await d.B.lua(INSTALLED) };
    t.check('a soft reset on B leaves the overworld and clears its mailbox (callback1 no longer the stub\'s)',
      gone.cb2 !== (A.CB2_Overworld | 1) && gone.magic !== MAGIC && gone.installed === 'false',
      `cb2 ${hex8(gone.cb2)}, magic ${hex8(gone.magic)}, installed ${gone.installed}`);
    const hbA0 = await mb.r32(d.A, 'HEARTBEAT');
    const [rb] = await toFree([d.B], (n) => d.step(n), { max: 6000 });
    const instB = await d.until(async () => (await d.B.lua(INSTALLED)) === 'true', { max: 600 });
    const hbB0 = await mb.r32(d.B, 'HEARTBEAT');
    await d.step(300);
    const hbB = (await mb.r32(d.B, 'HEARTBEAT')) - hbB0, hbA = (await mb.r32(d.A, 'HEARTBEAT')) - hbA0;
    const magicB = await mb.r32(d.B, 'MAGIC'), proofB = await d.B.lua(PROOF), aOn = await d.A.lua(INSTALLED);
    say(`soft reset: B's overworld at ${rb.world} frames, free at ${rb.frames}`);
    t.check('B picks Continue again: the client installs a fresh mailbox once the overworld runs, its heartbeat runs, and A\'s stub ran on throughout',
      rb.frames >= 0 && instB >= 0 && magicB === MAGIC && proofOk(proofB) && hbB >= 250 && aOn === 'true' && hbA >= 300,
      `B overworld at ${rb.world}, free at ${rb.frames}, installed after +${instB}, magic ${hex8(magicB)}, heartbeat B +${hbB} in 300, A +${hbA} (installed ${aOn}); ${proofB}`);
  } finally {
    await d.close();
    for (const sv of savs) rmSync(sv, { force: true });
  }
}
