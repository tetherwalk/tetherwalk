// SPDX-License-Identifier: GPL-3.0-or-later

// rr41-trainer-party: Radical Red's own CreateNPCTrainerParty (lua/data/rr41 GAME_RR_CreateNPCTrainerParty,
// 0x0907B625), the weak witness (a unique mask, `bl` calls and a push), is entered by a REAL trainer battle with the arguments the
// stub's build_enemy_party would pass (party, trainerId, firstTrainer, side). mGBA 0.10.5's Lua has no breakpoints, so the bench puts a
// logging shim over the function's first 12 bytes in its in-memory ROM copy (a private spike, assembled here with
// arm-none-eabi-as) and starts the battle with a script run by the game's own script engine: givemon, trainerbattle (trainer 0x2D).
// No stub, no client: the base game only. Also reads the odd address of UpdateBurmy (0x09099CDD) as the image holds it.
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<"Radical Red v4.1.ups"> COOP_BENCH_UNLOCK=rr41 COOP_LOCAL=.local-rr41 node harness/run.mjs rr41-trainer-party
import { readFileSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';
import { Duo } from '../lib/duo.mjs';
import { Emu, KEY, ROOT, LOCAL } from '../lib/emu.mjs';
import { REC, A, hex8 } from '../lib/addr.mjs';
import { boot } from './rr41-basics.mjs';

export const title = 'Radical Red: CreateNPCTrainerParty is entered by a real trainer battle with (party, trainerId, firstTrainer, side)';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Pokémon Radical Red 4.1 only (COOP_BENCH_UNLOCK=rr41); the active ROM is ${REC.id}`;
  if (spawnSync('arm-none-eabi-as', ['--version']).status !== 0) return 'arm-none-eabi-as is missing (the shim cannot be assembled)';
  return undefined;
}

const E = 0x0907B624, SHIM = 0x08C2C000, LOG = 0x0203FF80, SCRIPT = 0x0203FF10, TRAINER = 0x2D;
const ENTRY_BYTES = 'f0b5' + '1500' + '1f00' + '0022' + '8023' + '97b0'; // push {r4-r7,lr}; movs r5,r2; movs r7,r3; movs r2,#0; movs r3,#128; sub sp,#92
const u16 = (v) => [v & 255, v >> 8], u32 = (v) => [v & 255, (v >> 8) & 255, (v >> 16) & 255, v >>> 24];
const say = (m) => console.log(`  [rr41-trainer-party] ${m}`);

function shim() {
  const out = join(LOCAL, 'rr41-trainer-party-shim');
  const o = join(out, 'shim.o'), b = join(out, 'shim.bin');
  spawnSync('mkdir', ['-p', out]);
  let r = spawnSync('arm-none-eabi-as', ['-mthumb', '-o', o, join(ROOT, 'tools', 'spikes', 'radicalred-q3', 'cnpt-shim.s')]);
  if (r.status !== 0) throw new Error(`as: ${r.stderr}`);
  r = spawnSync('arm-none-eabi-objcopy', ['-O', 'binary', '-j', '.text', o, b]);
  if (r.status !== 0) throw new Error(`objcopy: ${r.stderr}`);
  const bin = readFileSync(b);
  rmSync(out, { recursive: true, force: true });
  return bin;
}

export default async function (t) {
  const st = await boot();
  const e = await Emu.start({ name: 'rr41-trainer-party' });
  try {
    await e.load(st);
    await e.frames(4);
    const put = async (addr, bytes) => { for (let i = 0; i < bytes.length; i++) await e.lua(`emu.memory.cart0:write8(${addr - 0x08000000 + i}, ${bytes[i]}) return 1`); };
    const orig = Buffer.from(await e.rr(E, 12)).toString('hex').slice(0, 24);
    t.check('the function\'s first 12 bytes are the ones the shim replays (push {r4-r7,lr} and the argument moves)', orig === ENTRY_BYTES, orig);
    await put(SHIM, shim());
    await put(E, [0x01, 0xB4, 0x01, 0x48, 0x00, 0x47, 0xC0, 0x46, ...u32(SHIM | 1)]);
    const FF = 0x09FE3040;
    const script = [0x79, ...u16(25), 5, ...u16(0), ...u32(0), ...u32(0), 0, 0x5C, 0, ...u16(TRAINER), ...u16(0), ...u32(FF), ...u32(FF), 0x02];
    for (let i = 0; i < script.length; i++) await e.w8(SCRIPT + i, script[i]);
    const ctx = A.sGlobalScriptContext;
    await e.w8(A.sLockFieldControls, 1);
    await e.w8(ctx, 0); await e.w8(ctx + 1, 1); await e.w32(ctx + 4, 0); await e.w32(ctx + 8, SCRIPT);
    await e.w8(A.sGlobalScriptContextStatus, 0);
    let count = 0, at = -1;
    for (let i = 0; i < 120 && count === 0; i++) { // A every 30 frames: the script's fanfare wait and the trainer's texts
      await e.keys(KEY.A); await e.frames(4); await e.keys(0); await e.frames(26);
      count = await e.r32(LOG);
      at = i * 30;
    }
    const [party, id, first, side, lr] = await Promise.all([4, 8, 12, 16, 20].map((o) => e.r32(LOG + o)));
    say(`entered ${count}x after ~${at} frames: party ${hex8(party)} trainer ${hex8(id)} first ${first} side ${side} lr ${hex8(lr)}`);
    t.check('a real trainer battle enters Radical Red\'s CreateNPCTrainerParty (0x0907B625) exactly once, for the opponent\'s party (gEnemyParty), trainer 0x2D, firstTrainer 1, side 1',
      count === 1 && party === 0x0202402C && id === TRAINER && first === 1 && side === 1, `count ${count}, party ${hex8(party)}, trainer ${id}, first ${first}, side ${side}`);
    t.check('the caller is Radical Red\'s own party setup code (the 0x0907C000.. region the mask witness sits in)', lr >= 0x0907C000 && lr < 0x0907D000, `lr ${hex8(lr)}`);
    const flags = await e.r32(A.gBattleTypeFlags);
    say(`gBattleTypeFlags ${hex8(flags)}`);
    // UpdateBurmy: an odd address in the data (Thumb), its first halfword read at the even one
    const cfru = readFileSync(join(ROOT, 'lua', 'data', 'rr41', 'cfru.lua'), 'utf8');
    const m = /UpdateBurmy = \{ (0x[0-9A-F]+), (0x[0-9A-F]+) \}/.exec(cfru);
    const w = await e.r16(Number(m[1]) & ~1);
    t.check('UpdateBurmy\'s odd address (Thumb bit) is read at the even one: the image holds the push the data names',
      Number(m[1]) % 2 === 1 && w === Number(m[2]), `${m[1]}: halfword ${w.toString(16)} (data ${m[2]})`);
  } finally { await e.close(); }

  // (2) The same battle with the stub installed (the client on one host): the Opponent's intro wait is the stub's opp_intro_wait, which
  // hands a battle that is not a link battle to Radical Red's own hook (0x09044513), so the intro ends and the player's
  // action menu comes up (the controller is HandleInputChooseAction, FireRed's address with the Thumb bit; CFRU's veneer sits there)
  {
    const d = await Duo.start({ stateA: st, stateB: st });
    const f = d.A;
    try {
      await d.connect();
      const installed = async () => (await f.lua('return tostring(require("lib.loader").installed(coop.client.env))')) === 'true';
      const inst = await d.until(installed, { max: 600 });
      const script = [0x79, ...u16(25), 5, ...u16(0), ...u32(0), ...u32(0), 0, 0x5C, 0, ...u16(TRAINER), ...u16(0), ...u32(0x09FE3040), ...u32(0x09FE3040), 0x02];
      for (let i = 0; i < script.length; i++) await f.w8(SCRIPT + i, script[i]);
      const ctx = A.sGlobalScriptContext;
      await f.w8(A.sLockFieldControls, 1);
      await f.w8(ctx, 0); await f.w8(ctx + 1, 1); await f.w32(ctx + 4, 0); await f.w32(ctx + 8, SCRIPT);
      await f.w8(A.sGlobalScriptContextStatus, 0);
      const MENU = 0x0802E438 | 1;
      let at = -1;
      for (let i = 0; i < 200 && at < 0; i++) {
        await f.keys(KEY.A); await d.step(4); await f.keys(0); await d.step(26);
        if ((await f.r32(A.gMain + 4)) === (A.BattleMainCB2 | 1) && (await f.r32(A.gBattlerControllerFuncs)) === MENU) at = i * 30;
      }
      t.check('with the stub installed a single trainer battle gets through the intro (the stub\'s opp_intro_wait hands it to Radical Red\'s own hook) to the player\'s action menu',
        inst >= 0 && at >= 0, `installed after +${inst}, action menu after ~${at} frames, controller ${hex8(await f.r32(A.gBattlerControllerFuncs))}, cb2 ${hex8(await f.r32(A.gMain + 4))}`);
    } finally { await d.close(); }
  }
}
