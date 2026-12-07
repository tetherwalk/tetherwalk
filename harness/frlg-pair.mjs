// SPDX-License-Identifier: GPL-3.0-or-later

// FireRed rev0 bench driver. Until FireRed has its own Lua side, this script does what
// lib/loader.lua and lib/pair.lua will do: it installs the SHIPPED stub (lua/data/bpre/stub.lua) with the hooks, literals and
// veneers of lua/data/bpre/expected.lua (every original checked first), and relays the virtual cable between two windowless
// emulators frame by frame (no server, no Lua client). Every address comes from lua/data/bpre/ (harness/lib/addr.mjs).
//   COOP_ROM=<FireRed rev0> node harness/frlg-pair.mjs install   install check on the boot state, then 600 frames in the world
//   COOP_ROM=<FireRed rev0> node harness/frlg-pair.mjs battle    design A pair battle: Brock (A) + Liam (B), to the end
// States come from the FireRed spike (.local-bpre/states: boot.ss0, party-s5win.ss0). Run under the bench lock.
import { readFileSync, existsSync } from 'node:fs';
import { join, dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
process.env.COOP_LOCAL ??= join(ROOT, '.local-bpre');
const { Emu, KEY, LOCAL } = await import('./lib/emu.mjs');
const { REC, A, sym, dataFile, pairText, hex8 } = await import('./lib/addr.mjs');
if (REC.id !== 'bpre') throw new Error(`set COOP_ROM to the FireRed rev0 dump; the active ROM is ${REC.id}`);

const say = (m) => console.log(`[frlg] ${m}`);
const read = (f) => readFileSync(dataFile(f), 'utf8');
const unhex = (h) => Buffer.from(h, 'hex');
const u32 = (v) => { const b = Buffer.alloc(4); b.writeUInt32LE(v >>> 0); return b; };

// ---- data: lua/lib/mailbox.lua (the offsets of patches/mailbox.h), lua/data/bpre/{stub,expected,symbols}.lua
const mbSrc = readFileSync(join(ROOT, 'lua', 'lib', 'mailbox.lua'), 'utf8');
const top = (n) => Number(mbSrc.match(new RegExp(`^  ${n} = (\\w+),`, 'm'))[1]);
const OFF = Object.fromEntries([...mbSrc.match(/\n  OFF = \{([\s\S]*?)\n  \},/)[1].matchAll(/(\w+) = (0x[0-9A-F]+)/g)].map((m) => [m[1], Number(m[2])]));
const CMD_PAIR_BATTLE = Number(mbSrc.match(/PAIR_BATTLE = (\d+)/)[1]);
const [MAGIC, MB_SIZE, RING, CMD_BYTES, STUB_MAGIC, STUB_VERSION] = ['MAGIC', 'SIZE', 'VL_RING', 'VL_CMD_BYTES', 'STUB_MAGIC', 'STUB_VERSION'].map(top);

const symSrc = read('symbols.lua');
const MB = Number(symSrc.match(/^\s+MAILBOX = (\d+),/m)[1]); // patches/games/frlg.c GAME_MAILBOX
const TRAINER_FLAGS_START = Number(symSrc.match(/^\s+TRAINER_FLAGS_START = (\d+),/m)[1]);
const LIT_ON = [...symSrc.match(/\n  literals = \{([\s\S]*?)\n  \},/)[1].matchAll(/\{ "(\w+)", 0x\w+, 0x\w+, 0x\w+, (0x\w+) \}/g)].map((m) => [m[1], Number(m[2])]);

const stubSrc = read('stub.lua');
const STUB = Buffer.from([...stubSrc.match(/hex = table\.concat\(\{([\s\S]*?)\}\)/)[1].matchAll(/"([0-9a-f]+)"/g)].map((m) => m[1]).join(''), 'hex');
const STUB_BASE = Number(stubSrc.match(/base = (0x\w+)/)[1]);
const HOOK_NAMES = [...stubSrc.match(/hooks = \{([^}]*)\}/)[1].matchAll(/"(\w+)"/g)].map((m) => m[1]);

const expSrc = read('expected.lua');
const EXP = {
  hooks: [...expSrc.matchAll(/\{ "(\w+)", "(bl|entry|word)", (0x\w+), "(\w+)" \}/g)].map((m) => ({ name: m[1], kind: m[2], addr: Number(m[3]), orig: unhex(m[4]) })),
  literals: [...expSrc.match(/\n  literals = \{([\s\S]*?)\n  \},/)[1].matchAll(/\{ "(\w+)", (0x\w+), "(\w+)" \}/g)].map((m) => ({ name: m[1], addr: Number(m[2]), orig: unhex(m[3]) })),
  veneer: (([, b, s, h]) => ({ base: Number(b), size: Number(s), head: unhex(h) }))(expSrc.match(/veneer = \{ base = (0x\w+), size = (0x\w+), head = "(\w+)" \}/)),
  stubBase: Number(expSrc.match(/stubBase = (0x\w+)/)[1]), stubMax: Number(expSrc.match(/stubMax = (0x\w+)/)[1]),
  tableBase: Number(expSrc.match(/tableBase = (0x\w+)/)[1]),
};

// ---- the stub header: magic, version, coop_cb1, game code, then one entry per hook (stub.lua's list, header order)
if (STUB.readUInt32LE(0) !== STUB_MAGIC || STUB.readUInt32LE(4) !== STUB_VERSION) throw new Error('stub.lua: bad header (sh patches/build.sh)');
if (STUB.toString('latin1', 12, 16) !== REC.gameCode) throw new Error(`stub.lua was built for ${STUB.toString('latin1', 12, 16)}`);
if (STUB_BASE !== EXP.stubBase || STUB.length > EXP.stubMax) throw new Error('the stub does not fit the reserved region');
const ENTRY = STUB.readUInt32LE(8);
const HOOK = Object.fromEntries(HOOK_NAMES.map((n, i) => [n, STUB.readUInt32LE(16 + i * 4)]));

const veneer = (target) => Buffer.concat([Buffer.from([0x00, 0x4B, 0x18, 0x47]), u32(target)]); // ldr r3,[pc]; bx r3; .word
function blBytes(site, dest) {
  const off = dest - (site + 4), b = Buffer.alloc(4);
  b.writeUInt16LE(0xF000 | ((off >> 12) & 0x7FF), 0);
  b.writeUInt16LE(0xF800 | ((off >> 1) & 0x7FF), 2);
  return b;
}

// lib/loader.lua hook_plan, plus the 'word' kind (a pool word rewritten to the stub's function)
function hookPlan() {
  const plan = [];
  let nbl = 0;
  for (const h of EXP.hooks) {
    const t = HOOK[h.name];
    if (!t) throw new Error(`the stub has no hook ${h.name}`);
    if (h.kind === 'bl') {
      const v = EXP.veneer.base + nbl++ * 8;
      plan.push({ addr: v, bytes: veneer(t), what: `veneer ${h.name}` });
      plan.push({ addr: h.addr, bytes: blBytes(h.addr, v), orig: h.orig, what: `hook ${h.name} bl` });
    } else plan.push({ addr: h.addr, bytes: h.kind === 'word' ? u32(t) : veneer(t), orig: h.orig, what: `hook ${h.name} ${h.kind}` });
  }
  if (nbl * 8 > EXP.veneer.size) throw new Error('no more room for veneers');
  return plan;
}

async function cartWrite(e, writes) {
  const lines = writes.map(({ addr, bytes }) => `w(${addr & 0x1FFFFFF}, "${bytes.toString('hex')}")`);
  await e.lua(`local function w(off, h) for i = 1, #h, 2 do emu.memory.cart0:write8(off + (i - 1) // 2, tonumber(h:sub(i, i + 1), 16)) end end\n${lines.join('\n')}\nreturn "ok"`);
}

// Checks every original (hooks, literals, veneer head, free stub region), writes the ROM part, reads it all back.
async function patchRom(e, { report = false } = {}) {
  const plan = hookPlan(), rows = [];
  const vhead = await e.rr(EXP.veneer.base, 4);
  if (!vhead.equals(EXP.veneer.head)) throw new Error(`${e.name}: the veneer area does not have its original bytes`);
  const region = await e.rr(STUB_BASE, STUB.length);
  if (!region.every((b) => b === 0xFF)) throw new Error(`${e.name}: the stub region is not free`);
  for (const p of plan) if (p.orig) {
    const cur = await e.rr(p.addr, p.orig.length);
    if (!cur.equals(p.orig)) throw new Error(`${e.name}: ${p.what} at ${hex8(p.addr)} holds ${cur.toString('hex')}, not the original ${p.orig.toString('hex')}`);
    rows.push(p);
  }
  for (const l of EXP.literals) {
    const cur = await e.rr(l.addr, 4);
    if (!cur.equals(l.orig)) throw new Error(`${e.name}: literal ${l.name} at ${hex8(l.addr)} holds ${cur.toString('hex')}`);
  }
  await cartWrite(e, [{ addr: STUB_BASE, bytes: STUB }, ...plan]);
  if (!(await e.rr(STUB_BASE, STUB.length)).equals(STUB)) throw new Error(`${e.name}: the stub did not stick`);
  for (const p of plan) {
    const now = await e.rr(p.addr, p.bytes.length);
    if (!now.equals(p.bytes)) throw new Error(`${e.name}: ${p.what} at ${hex8(p.addr)} did not stick`);
    if (report && p.orig) say(`${p.what.padEnd(34)} ${hex8(p.addr)}  original ${p.orig.toString('hex').padEnd(16)} verified -> ${now.toString('hex')}`);
  }
  if (report) {
    const kinds = {};
    for (const h of EXP.hooks) kinds[h.kind] = (kinds[h.kind] ?? 0) + 1;
    say(`stub ${STUB.length} bytes at ${hex8(STUB_BASE)} (region ${EXP.stubMax}); ${HOOK_NAMES.length} hook entries, ${EXP.hooks.length} sites `
      + `(${Object.entries(kinds).map(([k, n]) => `${n} ${k}`).join(', ')}), ${plan.length - rows.length} veneers; every original verified`);
  }
  return rows.length;
}

// The literals of lib/pair.lua patch_literals: the battle value during a pair battle, the original after
async function literals(e, on) {
  for (const [i, l] of EXP.literals.entries()) {
    const [name, value] = LIT_ON[i];
    if (name !== l.name) throw new Error(`symbols.lua / expected.lua literal order differs (${name}, ${l.name})`);
    const want = on ? u32(value) : l.orig, cur = await e.rr(l.addr, 4);
    if (!cur.equals(l.orig) && !cur.equals(u32(value))) throw new Error(`${e.name}: literal ${name} holds ${cur.toString('hex')}`);
    await cartWrite(e, [{ addr: l.addr, bytes: want }]);
    if (!(await e.rr(l.addr, 4)).equals(want)) throw new Error(`${e.name}: literal ${name} did not stick`);
  }
}

const mb = {
  r8: (e, k) => e.r8(MB + OFF[k]), r16: (e, k) => e.r16(MB + OFF[k]), r32: (e, k) => e.r32(MB + OFF[k]),
  w8: (e, k, v) => e.w8(MB + OFF[k], v), w16: (e, k, v) => e.w16(MB + OFF[k], v), w32: (e, k, v) => e.w32(MB + OFF[k], v),
};
const cb2 = (e) => e.r32(A.gMain + 4);
const world = async (e) => (await cb2(e)) === (A.CB2_Overworld | 1);

// lib/loader.lua install: the ROM part, a cleared mailbox, gMain.callback1 -> coop_cb1 (in the overworld)
async function install(e, opts) {
  const cb1 = await e.r32(A.gMain);
  if (cb1 !== (A.CB1_Overworld | 1) || !(await world(e))) throw new Error(`${e.name}: not in the overworld (cb1 ${hex8(cb1)})`);
  const n = await patchRom(e, opts);
  for (let i = 0; i < MB_SIZE; i += 4) await e.w32(MB + i, 0);
  await mb.w32(e, 'SAVED_CB1', A.CB1_Overworld | 1);
  await mb.w32(e, 'TABLE_ADDR', EXP.tableBase);
  await mb.w32(e, 'TABLE_COUNT', 0);
  await mb.w32(e, 'MAGIC', MAGIC);
  await e.w32(A.gMain, ENTRY);
  return n;
}

// ---- install check: one game, the boot state; then 600 frames in the world through coop_cb1
async function installCheck() {
  const e = await Emu.start({ name: 'install' });
  await e.load(join(LOCAL, 'states', 'boot.ss0'));
  await e.frames(4);
  const n = await install(e, { report: true });
  const hb0 = await mb.r32(e, 'HEARTBEAT');
  for (let i = 0; i < 6; i++) { await e.press(i % 2 ? KEY.LEFT : KEY.RIGHT, 16, 34); await e.frames(50); }
  const hb = (await mb.r32(e, 'HEARTBEAT')) - hb0, cb1 = await e.r32(A.gMain), inWorld = await world(e);
  say(`${n} hook sites + ${EXP.literals.length} literals checked; 600 frames later: heartbeat +${hb}, cb1 ${cb1 === ENTRY ? 'coop_cb1' : hex8(cb1)}, overworld ${inWorld}`);
  await e.close();
  return hb >= 500 && cb1 === ENTRY && inWorld;
}

// ---- the virtual cable (lib/pair.lua vl_take_out / vl_put_in, without the network)
async function relay(from, to) {
  const h = await from.rr(MB + OFF.VL_OUT_HEAD, 2);
  const head = h[0];
  let tail = h[1];
  if (head === tail) return 0;
  const t = await to.rr(MB + OFF.VL_IN_HEAD, 2);
  let inHead = t[0], n = 0;
  while (tail !== head && ((inHead - t[1]) & 0xFF) < RING) {
    const c = await from.rr(MB + OFF.VL_OUT + (tail % RING) * CMD_BYTES, CMD_BYTES);
    for (let i = 0; i < CMD_BYTES; i += 4) await to.w32(MB + OFF.VL_IN + (inHead % RING) * CMD_BYTES + i, c.readUInt32LE(i));
    inHead = (inHead + 1) & 0xFF;
    tail = (tail + 1) & 0xFF;
    n++;
  }
  await to.w8(MB + OFF.VL_IN_HEAD, inHead);
  await from.w8(MB + OFF.VL_OUT_TAIL, tail);
  return n;
}

// level / hp of the 6 party slots (outside the encrypted substructures)
async function party(e) {
  const out = [];
  for (let i = 0; i < 6; i++) { const b = await e.rr(A.gPlayerParty + i * 100, 100); out.push(b.readUInt32LE(0) ? `L${b[84]}/hp${b.readUInt16LE(86)}` : '-'); }
  return out.join(' ');
}
async function flag(e, id) { // SaveBlock1 flags (FireRed's struct offset)
  const sb1 = await e.r32(A.gSaveBlock1Ptr);
  return ((await e.r8(sb1 + 0xEE0 + (id >> 3))) >> (id & 7)) & 1;
}
function text(b) {
  let s = '';
  for (const c of b) {
    if (c === 0xFF) break;
    s += c >= 0xBB && c <= 0xD4 ? String.fromCharCode(65 + c - 0xBB) : c >= 0xD5 && c <= 0xEE ? String.fromCharCode(97 + c - 0xD5)
      : c >= 0xA1 && c <= 0xAA ? String.fromCharCode(48 + c - 0xA1) : c === 0 ? ' ' : c === 0xFE || c === 0xFA ? ' / ' : c >= 0xF7 ? '' : c === 0xAD ? '.' : c === 0xAB ? '!' : '·';
  }
  return s.trim();
}

// A every 12 frames (texts, FIGHT, first move, target); in the party menu (a fainted mon) RIGHT, A, A sends the other one out
function fightPolicy() {
  const since = [-1, -1], menu = sym('CB2_UpdatePartyMenu') | 1;
  return (c2, f, i) => {
    if (c2 !== menu) { since[i] = -1; return f % 12 < 2 ? KEY.A : 0; }
    if (since[i] < 0 || f - since[i] > 300) since[i] = f;
    const t = f - since[i];
    return t >= 60 && t < 62 ? KEY.RIGHT : (t >= 90 && t < 92) || (t >= 130 && t < 132) ? KEY.A : 0;
  };
}

const BROCK = 414, LIAM = 142; // TRAINER_LEADER_BROCK + TRAINER_CAMPER_LIAM (lua/data/bpre/pairs.lua [414])
const MAX = Number(process.env.FRLG_MAX ?? 90000);

async function battle() {
  const st = join(LOCAL, 'states', 'party-s5win.ss0');
  if (!existsSync(st)) throw new Error(`${st} is missing (the FireRed spike's state)`);
  const es = [await Emu.start({ name: 'master' }), await Emu.start({ name: 'slave' })];
  await Promise.all(es.map((e) => e.load(st)));
  await Promise.all(es.map((e) => e.frames(4)));
  for (const e of es) await install(e);
  const tids = [];
  for (const e of es) tids.push(await e.r32((await e.r32(A.gSaveBlock2Ptr)) + 0xA));
  const before = await Promise.all(es.map(party));
  // lib/pair.lua "queued": cable reset, saved link players, literals, the command
  for (const [id, e] of es.entries()) {
    for (const k of ['VL_OUT_HEAD', 'VL_OUT_TAIL', 'VL_IN_HEAD', 'VL_IN_TAIL', 'VL_OVERFLOW']) await mb.w8(e, k, 0);
    await mb.w32(e, 'VL_SENT', 0);
    await mb.w32(e, 'VL_RECV', 0);
    await e.w8(A.gSavedLinkPlayerCount, 2);
    for (let i = 0; i < 2; i++) await e.w32(A.sSavedLinkPlayers + i * 0x1C + 4, tids[i]);
    await literals(e, true);
    await mb.w8(e, 'VL_ID', id);
    for (const k of ['PB_WILD', 'PB_DUEL', 'PB_DUEL_OUT', 'RULES', 'PB_LONE', 'PB_PIC_B']) await mb.w8(e, k, 0);
    await mb.w8(e, 'VL_ACTIVE', 1);
    await mb.w16(e, 'PB_OPP_A', BROCK);
    await mb.w16(e, 'PB_OPP_B', LIAM);
    await mb.w32(e, 'PB_TEXT_A', pairText(BROCK));
    await mb.w32(e, 'PB_TEXT_B', pairText(LIAM));
    await mb.w8(e, 'PB_ROLE', id === 0 ? 1 : 0);
    await mb.w8(e, 'CMD', CMD_PAIR_BATTLE);
  }
  const policy = fightPolicy(), texts = new Set(), outcome = [0, 0], names = Object.fromEntries(Object.entries(A).map(([k, v]) => [v | 1, k]));
  let f = 0, moved = 0, started = false, inBattle = false, done = false;
  for (; f < MAX && !done; f++) {
    const c2 = await Promise.all(es.map(cb2));
    await Promise.all(es.map((e, i) => e.keys(inBattle ? policy(c2[i], f, i) : 0)));
    await Promise.all(es.map((e) => e.frames(1)));
    moved += (await relay(es[0], es[1])) + (await relay(es[1], es[0]));
    if (f === 2 && (await Promise.all(es.map((e) => mb.r8(e, 'CMD')))).some(Boolean)) throw new Error('CMD_PAIR_BATTLE not taken');
    if (!started && !(await world(es[0])) && !(await world(es[1]))) {
      started = true; // lib/pair.lua "starting" -> "battle": from here on the stub reads PB_SHOW_A/B
      for (const e of es) await mb.w16(e, 'PB_OPP_B', 0);
    }
    if (c2.every((c) => c === (A.BattleMainCB2 | 1))) inBattle = true;
    if (inBattle && f % 4 === 0) for (const [i, e] of es.entries()) {
      const o = await e.r8(A.gBattleOutcome);
      if (o) outcome[i] = o;
      const t = text(await e.rr(sym('gDisplayedStringBattle'), 0x100));
      if (t) texts.add(`${e.name}: ${t}`);
    }
    if (f % 3000 === 0) say(`f${f} cb2 ${c2.map((c) => names[c] ?? hex8(c)).join(' / ')} relayed ${moved}`);
    if (inBattle && c2.every((c) => c === (A.CB2_Overworld | 1))) done = true;
  }
  for (const e of es) { await e.frames(120); await literals(e, false); }
  say(`pair battle: ${done ? 'back in the overworld' : 'NOT finished'} after ${f} frames, ${moved} link commands relayed`);
  const flags = [];
  for (const [i, e] of es.entries()) {
    flags.push([await flag(e, TRAINER_FLAGS_START + BROCK), await flag(e, TRAINER_FLAGS_START + LIAM)]);
    say(`${e.name}: outcome ${outcome[i]} (1 = won), flag Brock ${flags[i][0]} flag Liam ${flags[i][1]}, `
      + `overflow ${await mb.r8(e, 'VL_OVERFLOW')}, cb1 ${(await e.r32(A.gMain)) === ENTRY ? 'coop_cb1' : hex8(await e.r32(A.gMain))}`);
    say(`${e.name}: party ${before[i]} -> ${await party(e)}`);
  }
  // the story of the battle: intro order, who sends out what (each trainer's own half), faints, EXP, the end
  for (const t of [...texts].filter((x) => /battle|sent out|fainted|EXP|defeated|won|lost/i.test(x))) say(`text ${t}`);
  await Promise.all(es.map((e) => e.close()));
  // the master talked to Brock: CB2_EndTrainerBattle sets A's flag, pair_end B's; the slave ends as a wild battle
  return done && outcome.every((o) => o === 1) && flags[0][0] === 1 && flags[0][1] === 1;
}

const mode = process.argv[2];
const ok = mode === 'install' ? await installCheck() : mode === 'battle' ? await battle() : (() => { throw new Error('usage: frlg-pair.mjs install|battle'); })();
say(ok ? 'PASS' : 'FAIL');
process.exit(ok ? 0 : 1);
