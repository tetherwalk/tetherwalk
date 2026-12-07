// SPDX-License-Identifier: GPL-3.0-or-later

import { Emu, KEY, LUA_MAIN } from '../lib/emu.mjs';
import { Duo } from '../lib/duo.mjs';
import { A, cb2, flag } from '../lib/game.mjs';
import { REC, K, fn, sym } from '../lib/addr.mjs';
import { state } from '../lib/boot.mjs';

export const title = 'The game slot\'s hack mode and own randomizer: written over the hack\'s new-game answers until the starter, alone and as host';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Radical Red 4.1 only; the active ROM is ${REC.id}`;
  return undefined;
}

// the slot's choice and the answer A gives to the hack's question (mode ids of lua/data/hackcfg.lua; rnd = bit mask of own_rnd.flags)
const PICK = REC.id === 'rr41' ? { mode: 'hardcore', rnd: 0xC, dflt: 'normal' } : { mode: 'expert', rnd: 0x3, dflt: 'vanilla' };

// the state of `mode` in the save, read in the client: "ok ..." when every flag and var of it and (rnd >= 0) the switches match
const probe = (e, mode, rnd = -1) => e.lua(`local rnd, rules = require("lib.randomizer"), require("lib.rules")
local s, h = coop.client.save, rules.hack()
if not h then return "no hack record" end
if not s:sb1() then return "no game" end
local base, st = require("lib.flagpolicy").VARS_START, rnd.cfg_mode(h, "${mode}")
local out, ok = {}, true
for _, p in ipairs(st.flags) do local v = s:flag(p[1]); out[#out + 1] = ("%x=%s"):format(p[1], tostring(v)); if v ~= p[2] then ok = false end end
for _, p in ipairs(st.vars) do local v = s:var(p[1] - base); out[#out + 1] = ("v%x=%s"):format(p[1], tostring(v)); if v ~= p[2] then ok = false end end
local t = rnd.tid_read(s)
out[#out + 1] = "rnd=" .. (t and ("0x%x"):format(t.m) or "nil")
if ${rnd} >= 0 and (not t or t.m ~= ${rnd}) then ok = false end
return (ok and "ok " or "no ") .. table.concat(out, " ")`);
// the hack's handler answering `mode` (its whole state) and no randomizer, written as it would
const answer = (e, mode) => e.lua(`local rnd, rules = require("lib.randomizer"), require("lib.rules")
local s = coop.client.save
rnd.cfg_write(s, rnd.cfg_mode(rules.hack(), "${mode}"))
local t = rnd.tid_read(s)
if t then rnd.tid_write(s, { m = 0, id = t.id }) end
return "ok"`);
// the own_mode subset (data.symbols own_mode) a guest takes through "rt"
const subset = (e) => e.lua(`local m = require("lib.randomizer").mode_read(coop.client.save)
return m and (m.m .. ":" .. table.concat(m.v, ",")) or "nil"`);
const digest = (e) => e.lua(`local d = require("lib.runrec").digest(coop.client.save)
if d then return ("v=0x%08x hack=%s late=%s"):format(d.value, tostring(d.hack), tostring(d.late)) end
local c = coop.client
return ("nil (ingame %s, run_err %s, record %s)"):format(tostring(c.ingame), tostring(c.run_err), tostring(require("lib.runrec").view(c.save) ~= nil))`);
const setRule = (e, k, v) => e.lua(`local ok, why = coop.client:set_rule("${k}", ${typeof v === 'string' ? `"${v}"` : v}) return tostring(ok) .. "|" .. tostring(why)`);
const setStarted = async (e, v) => {
  const a = (await e.r32(A.gSaveBlock1Ptr)) + K.SB1_FLAGS + (K.FLAG_SYS_POKEMON_GET >> 3), b = await e.r8(a), bit = 1 << (K.FLAG_SYS_POKEMON_GET & 7);
  await e.w8(a, v ? b | bit : b & ~bit);
};
const ours = (logs) => logs.filter((l) => /^hack: /.test(l));

// A every 30 frames from power-on until the player is free for 20 checks in a row (the boots' untilFree); the frames it took or -1
async function untilFree(e, max) {
  const ow = fn('CB2_Overworld');
  const free = async () => (await cb2(e)) === ow && (await e.r8(sym('sGlobalScriptContextStatus'))) === 2 && (await e.r8(sym('sLockFieldControls'))) === 0;
  for (let f = 0, run = 0; f < max; f += 30) {
    run = (await free()) ? run + 1 : 0;
    if (run >= 20) return f;
    if (run) await e.frames(30); else await e.press(KEY.A, 4, 26);
  }
  return -1;
}

export default async function (t) {
  t.note(`the slot's choice: mode ${PICK.mode}, own randomizer switches 0x${PICK.rnd.toString(16)}; the hack's default answer: ${PICK.dflt}`);
  // (1) alone, from power-on
  {
    const e = await Emu.start({ name: 'game-slot-hack-config-solo', scripts: [LUA_MAIN] });
    try {
      const r1 = await setRule(e, 'hack_mode', PICK.mode), r2 = await setRule(e, 'hack_rnd', PICK.rnd);
      await e.lua('coop.client:install(); return "ok"'); // as the portal does when a game is played (the client tries again until the overworld)
      t.check('(1) the slot\'s rules take the mode and the switches', /^true/.test(r1) && /^true/.test(r2), `hack_mode ${r1}; hack_rnd ${r2}`);
      const f = await untilFree(e, REC.id === 'rr41' ? 20000 : 60000);
      const got = await probe(e, PICK.mode, PICK.rnd);
      const said = ours(e.logs);
      t.check('(1) through the hack\'s new-game questions answered by default, the slot\'s mode and switches are in the save', f >= 0 && /^ok/.test(got),
        `free after ${f} frames: ${got}; the log: ${said.join(' / ')}`);
      const writes = said.filter((l) => /difficulty mode .* written/.test(l)).length;
      t.check('(1) the write is said in the log', writes >= 1, `${writes} writes`);
      t.note(`(1) ${writes} writes of the mode before the starter: more than one means the hack's own handler changed it after our first write and was overwritten`);
      const fresh = await digest(e);
      await setStarted(e, true);
      await e.frames(120);
      const after = await probe(e, PICK.mode, PICK.rnd), dg = await digest(e);
      t.check('(1) after the (invented) starter the mode and switches stay', /^ok/.test(after), after);
      t.check('(1) the RUN1 digest is written at the first started tick, not late, not under hack configuration', /^nil/.test(fresh) && /late=false/.test(dg) && /hack=false/.test(dg), `before ${fresh}; after ${dg}`);
      await answer(e, PICK.dflt); // a started game: the player's own (here invented) answer stands
      await e.frames(120);
      const own = await probe(e, PICK.dflt, 0), dg2 = await digest(e);
      t.check('(1) a started game is left alone: no write after the starter, the digest is not rewritten', /^ok/.test(own) && dg2 === dg, `${own}; digest ${dg2}`);
    } finally { await e.close(); }
  }
  // (2) a room's host, from the intro state
  {
    const d = await Duo.start({ stateA: state('intro'), stateB: state('intro') });
    try {
      await d.connect();
      await d.step(60);
      const r1 = await setRule(d.A, 'hack_mode', PICK.mode), r2 = await setRule(d.A, 'hack_rnd', PICK.rnd);
      const took = await d.until(async () => /^ok/.test(await probe(d.A, PICK.mode, PICK.rnd)), { max: 300 });
      t.check('(2) the host writes the slot\'s mode and switches', took >= 0, `after ${took} frames (rules ${r1}, ${r2}): ${await probe(d.A, PICK.mode, PICK.rnd)}`);
      await answer(d.A, PICK.dflt);
      const back = await d.until(async () => /^ok/.test(await probe(d.A, PICK.mode, PICK.rnd)), { max: 300 });
      t.check('(2) the hack\'s question answered again on the host is overwritten', back >= 0, `after ${back} frames`);
      const sa = await subset(d.A);
      const follow = await d.until(async () => (await subset(d.B)) === sa, { max: 900 });
      t.check('(2) the guest takes the host\'s own_mode subset through "rt" (unchanged path)', follow >= 0, `host ${sa}; guest ${await subset(d.B)} after ${follow} frames`);
      const whole = await d.until(async () => /^ok/.test(await probe(d.B, PICK.mode)), { max: 300 });
      t.check(`(2) G5: the guest holds the host's whole ${PICK.mode} state, more than own_mode where the mode writes more`, whole >= 0, `after ${whole} frames: ${await probe(d.B, PICK.mode)}`);
      t.check('(2) the guest writes nothing of its own (the slot\'s rules are the host\'s, not applied by G3 on a guest)', ours(d.B.logs).length === 0, ours(d.B.logs).join(' / '));
      await setStarted(d.A, true);
      await d.step(120);
      const after = await probe(d.A, PICK.mode, PICK.rnd);
      t.check('(2) after the (invented) starter the host keeps the mode and switches', /^ok/.test(after), after);
      const dA = await digest(d.A);
      t.check('(2) the host\'s RUN1 digest is written at its first started tick, not late', /^v=/.test(dA) && /late=false/.test(dA), dA);
      // (3) hack configuration on the host: its owned keys go back to their defaults in the rules in force
      const keys = await d.A.lua(`local rules = require("lib.rules")
coop.client.pair.rules.ai_level, coop.client.pair.rules.exp_mult = "hard", 200
local r0 = coop.client:_rules()
coop.client.pair.rules.hack_config = "hack"
local r, bad = coop.client:_rules(), {}
for _, k in ipairs(rules.owned(rules.here_id())) do if r[k] ~= rules.defaults[k] then bad[#bad + 1] = k end end
return #rules.owned(rules.here_id()) .. "|" .. table.concat(bad, ",") .. "|" .. r0.ai_level .. "," .. r0.exp_mult .. "|" .. r.ai_level .. "," .. r.exp_mult`);
      const [n, bad, before] = keys.split('|');
      t.check('(3) under hack configuration every key the hack owns is at its default in the rules in force', Number(n) > 0 && bad === '' && before === 'hard,200', `owned ${n}; not at default: [${bad}]; ai_level,exp_mult before ${before}, after ${keys.split('|')[3]}`);
    } finally { await d.close(); }
  }
  // (4) the keys absent: today's behaviour
  {
    const e = await Emu.start({ name: 'game-slot-hack-config-none', scripts: [LUA_MAIN] });
    try {
      await e.load(state('intro'));
      await answer(e, PICK.dflt);
      await e.frames(240);
      const got = await probe(e, PICK.dflt, 0);
      t.check('(4) with hack_mode and hack_rnd absent nothing is written and nothing said', /^ok/.test(got) && ours(e.logs).length === 0, `${got}; ${ours(e.logs).join(' / ')}`);
    } finally { await e.close(); }
  }
}
