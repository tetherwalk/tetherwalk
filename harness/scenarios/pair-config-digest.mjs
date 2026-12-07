// SPDX-License-Identifier: GPL-3.0-or-later

import { Duo } from '../lib/duo.mjs';
import { A } from '../lib/game.mjs';
import { K, REC } from '../lib/addr.mjs';
import { state } from '../lib/boot.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'pair play and the game slot: one run pairs, two started runs are refused, an empty guest takes the host\'s whole configuration';
export const unlocked = true;

const HACK = REC.id === 'rr41';
// the slot's choice on a hack (mode ids of lua/data/hackcfg.lua; rnd = bit mask of own_rnd.flags) and the hack's default answer
const PICK = REC.id === 'rr41' ? { mode: 'hardcore', rnd: 0xC, dflt: 'normal' } : { mode: 'expert', rnd: 0x3, dflt: 'vanilla' };

const lua = (e, x) => e.lua(`return tostring(${x})`);
const json = (e, x) => e.lua(`local v = ${x}; return v == nil and "null" or require("lib.json").encode(v)`).then((s) => JSON.parse(s));
// the whole state of `mode` in the save: "ok ..." when every flag and var of it match (game-slot-hack-config's probe)
const probe = (e, mode) => e.lua(`local rnd, rules = require("lib.randomizer"), require("lib.rules")
local s, h = coop.client.save, rules.hack()
if not h then return "no hack record" end
local base, st = require("lib.flagpolicy").VARS_START, rnd.cfg_mode(h, "${mode}")
local out, ok = {}, true
for _, p in ipairs(st.flags) do local v = s:flag(p[1]); out[#out + 1] = ("%x=%s"):format(p[1], tostring(v)); if v ~= p[2] then ok = false end end
for _, p in ipairs(st.vars) do local v = s:var(p[1] - base); out[#out + 1] = ("v%x=%s"):format(p[1], tostring(v)); if v ~= p[2] then ok = false end end
return (ok and "ok " or "no ") .. table.concat(out, " ")`);
const answer = (e, mode) => e.lua(`local rnd, rules = require("lib.randomizer"), require("lib.rules")
rnd.cfg_write(coop.client.save, rnd.cfg_mode(rules.hack(), "${mode}")) return "ok"`);
const subset = (e) => e.lua(`local m = require("lib.randomizer").mode_read(coop.client.save)
return m and (m.m .. ":" .. table.concat(m.v, ",")) or "nil"`);
const setRule = (e, k, v) => e.lua(`local ok, why = coop.client:set_rule("${k}", ${typeof v === 'string' ? `"${v}"` : v}) return tostring(ok) .. "|" .. tostring(why)`);
const setStarted = async (e, v) => {
  const a = (await e.r32(A.gSaveBlock1Ptr)) + K.SB1_FLAGS + (K.FLAG_SYS_POKEMON_GET >> 3), b = await e.r8(a), bit = 1 << (K.FLAG_SYS_POKEMON_GET & 7);
  await e.w8(a, v ? b | bit : b & ~bit);
};
// an invented digest, written before the starter as the first started tick would (no hackcfg record: nothing of the state differs)
const inventDigest = (e, v) => e.lua(`local runrec = require("lib.runrec"); local c = coop.client
runrec.ensure(c.save, { preset = runrec.preset_index(c.run_preset), seat = c:_run_seat() })
return tostring(runrec.set_digest(c.save, c:_rules(), false, ${v}))`);
const myDg = (e) => lua(e, 'coop.client.my_dg and ("%08x %s"):format(coop.client.my_dg.value, tostring(coop.client.my_dg.late))');
const count = (e, re, from = 0) => e.logs.slice(from).filter((l) => re.test(l)).length;
const together = async (d) => (await lua(d.A, 'coop.client.peer_bad')) === 'nil' && (await lua(d.B, 'coop.client.peer_bad')) === 'nil' &&
  (await lua(d.A, 'coop.client.remote ~= nil')) === 'true' && (await lua(d.B, 'coop.client.remote ~= nil')) === 'true';
const refused = async (d) => (await lua(d.A, 'coop.client.peer_bad')) === 'cfg' && (await lua(d.B, 'coop.client.peer_bad')) === 'cfg';

// two runs started apart, each alone: on a hack two different modes, else two invented digests
async function startApart(d) {
  await Promise.all([d.A, d.B].map((e) => e.lua('coop.client:install(); return "ok"'))); // alone, as the portal does when a game is played
  if (HACK) { await answer(d.A, PICK.mode); await answer(d.B, PICK.dflt); } else { await inventDigest(d.A, 0x11112222); await inventDigest(d.B, 0x33334444); }
  await d.step(30); // a run tick sees each game before its starter, so its digest is not late
  await setStarted(d.A, true); await setStarted(d.B, true);
  return d.until(async () => (await myDg(d.A)) !== 'nil' && (await myDg(d.B)) !== 'nil', { max: 300 });
}

export default async function (t) {
  const peerCfg = msgRe('note.peer_cfg');
  if (HACK) t.note(`the host's slot: mode ${PICK.mode}, own randomizer switches 0x${PICK.rnd.toString(16)}; the guest's own answer: ${PICK.dflt}`);
  else t.note(`${REC.id}: no hackcfg record; the hack parts are left out and (b), (c) use invented digests`);
  // (a) an empty guest takes the host's configuration
  {
    const d = await Duo.start({ stateA: state('intro'), stateB: state('intro') });
    try {
      const own = await setRule(d.B, 'rnd_seed', 5);
      if (HACK) await answer(d.B, PICK.dflt);
      await d.connect();
      const r = [await setRule(d.A, 'rnd_seed', 77)];
      if (HACK) r.push(await setRule(d.A, 'hack_mode', PICK.mode), await setRule(d.A, 'hack_rnd', PICK.rnd));
      const took = await d.until(async () => (await lua(d.B, 'coop.client:_rules().rnd_seed')) === '77', { max: 600 });
      const hc = await json(d.B, 'coop.client:settings_view().host_cfg');
      const shared = await json(d.B, 'coop.client:settings_view().shared');
      t.check('(a) the empty guest is told it is fresh and takes the host\'s rules (settings.host_cfg, settings.shared)',
        took >= 0 && hc && hc.fresh === true && hc.n >= 1 && shared.rnd_seed === 77 && /^true/.test(own) && r.every((x) => /^true/.test(x)),
        `after ${took} frames: host_cfg ${JSON.stringify(hc)}, shared.rnd_seed ${shared.rnd_seed} (own rule ${own}; host's ${r.join(', ')})`);
      t.check('(a) the host is not given host_cfg', (await json(d.A, 'coop.client:settings_view().host_cfg')) === null);
      if (HACK) {
        const full = await d.until(async () => /^ok/.test(await probe(d.B, PICK.mode)) && /^ok/.test(await probe(d.A, PICK.mode)), { max: 900 });
        t.check(`(a) the guest holds the host's whole ${PICK.mode} state (every flag and var of it, not only own_mode)`, full >= 0,
          `after ${full} frames: host ${await probe(d.A, PICK.mode)}; guest ${await probe(d.B, PICK.mode)}`);
        t.check('(a) the guest says so and writes nothing of its own slot\'s (no "hack: " line)',
          d.B.hasLog(/randomizer: the host's difficulty mode in force here \(its whole hack configuration/) && !d.B.logs.some((l) => /^hack: /.test(l)),
          d.B.logs.filter((l) => /^(hack|randomizer): /.test(l)).slice(-4).join(' / '));
      }
      await setStarted(d.A, true);
      const told = await d.until(async () => (await lua(d.B, 'coop.client.peer_dg and coop.client.peer_dg.value')) !== 'nil', { max: 300 });
      await setStarted(d.B, true);
      const both = await d.until(async () => (await myDg(d.B)) !== 'nil', { max: 300 });
      await d.step(60);
      const ga = await myDg(d.A), gb = await myDg(d.B);
      t.check('(a) after both starters (the host\'s first) both hold one digest, not late', told >= 0 && both >= 0 && ga === gb && / false$/.test(ga),
        `told the guest after ${told} frames, its digest after ${both}: host ${ga}, guest ${gb}`);
      t.check('(a) the guest\'s own state hashes as the host\'s (it did not need to take the host\'s digest)', !d.B.hasLog(/run: the host's run taken/),
        d.B.logs.filter((l) => /^run: /.test(l)).join(' / '));
      const ha = await json(d.A, 'coop.client:settings_view().run_hack'), hb = await json(d.B, 'coop.client:settings_view().run_hack');
      t.check('(a) one run: nobody is refused, they play together, settings.run_hack reads the same on both',
        (await together(d)) && JSON.stringify(ha) === JSON.stringify(hb) && ha && ha.late === false && ha.hack_config === 'portal' &&
        (!HACK || (ha.hack_mode === PICK.mode && ha.hack_rnd === PICK.rnd)),
        `host ${JSON.stringify(ha)}; guest ${JSON.stringify(hb)}; peer_bad ${await lua(d.A, 'coop.client.peer_bad')}/${await lua(d.B, 'coop.client.peer_bad')}`);
      t.check('(a) nobody is told of another run', count(d.A, peerCfg) === 0 && count(d.B, peerCfg) === 0);
      const len = await d.B.lua(`local c, json = coop.client, require("lib.json")
local v = c:status_settings()
local line = json.encode({ v = 1, room = tostring(c.room), host = false, connected = true, in_room = true, partner = true, silent = false, paused = false,
  reconnecting = false, waiting = false, settings = v, invite = c.view and c.view.invite, hint = c.view and c.view.hint, saves = c:saves_view(), x = c:x_view() })
local g5 = json.encode({ rnd_cfg = v.rnd_cfg, run_hack = v.run_hack, host_cfg = v.host_cfg, peer_cfg = v.peer_cfg })
return #line .. " " .. #json.encode(v) .. " " .. #g5`);
      const [line, set, g5] = len.split(' ').map(Number);
      t.check('(a) the guest\'s status line stays under the console\'s 4095-byte cut', line > 0 && line + 15 < 4095, `line ${line} bytes (settings ${set}, of which the G5 fields ${g5})`);
    } finally { await d.close(); }
  }
  // (b) two runs started apart
  {
    const d = await Duo.start({ stateA: state('intro'), stateB: state('intro') });
    try {
      const ready = await startApart(d);
      await d.connect();
      const got = await d.until(() => refused(d), { max: 600 });
      await d.step(120);
      const pa = await json(d.A, 'coop.client:settings_view().peer_cfg'), pb = await json(d.B, 'coop.client:settings_view().peer_cfg');
      t.check('(b) two started runs: both refused once with the notice, settings.peer_cfg names both digests',
        ready >= 0 && got >= 0 && count(d.A, peerCfg) === 1 && count(d.B, peerCfg) === 1 && pa && pb && pa.mine === pb.theirs && pa.theirs === pb.mine && pa.mine !== pa.theirs,
        `digests after ${ready} frames (A ${await myDg(d.A)}, B ${await myDg(d.B)}), refused after ${got}: told A ${count(d.A, peerCfg)} B ${count(d.B, peerCfg)}; A ${JSON.stringify(pa)} B ${JSON.stringify(pb)}`);
      t.check('(b) nothing of the partner is taken while refused', (await lua(d.A, 'coop.client.remote')) === 'nil' && (await lua(d.B, 'coop.client.remote')) === 'nil');
      const from = { A: d.A.logs.length, B: d.B.logs.length };
      await setStarted(d.B, false);
      const again = await d.until(() => together(d), { max: 900 });
      t.check('(b) B before its starter again: they play together', again >= 0 && d.A.hasLog(/partner: the same run again/, from.A),
        `after ${again} frames; peer_bad ${await lua(d.A, 'coop.client.peer_bad')}/${await lua(d.B, 'coop.client.peer_bad')}`);
      await setStarted(d.B, true);
      const back = await d.until(() => refused(d), { max: 600 });
      t.check('(b) B started again: refused again, told once more', back >= 0 && count(d.A, peerCfg, from.A) === 1 && count(d.B, peerCfg, from.B) === 1,
        `after ${back} frames; told A ${count(d.A, peerCfg, from.A)} B ${count(d.B, peerCfg, from.B)}`);
    } finally { await d.close(); }
  }
  // (c) an older guest
  {
    const d = await Duo.start({ stateA: state('intro'), stateB: state('intro') });
    try {
      await d.B.lua(`local c = coop.client
local send, handle = c.send, c._handle
c.send = function(self, m) if type(m) == "table" and m.t == "hi" then m.dg, m.dl = nil, nil end return send(self, m) end
c._handle = function(self, m) if type(m) == "table" then m.dg, m.dl, m.hf, m.hv = nil, nil, nil, nil end return handle(self, m) end
return "ok"`);
      await d.connect();
      if (HACK) {
        await setRule(d.A, 'hack_mode', PICK.mode);
        await d.until(async () => /^ok/.test(await probe(d.A, PICK.mode)), { max: 300 });
        const sa = await subset(d.A);
        const follow = await d.until(async () => (await subset(d.B)) === sa, { max: 900 });
        t.check('(c) the older guest takes the host\'s own_mode subset as before', follow >= 0, `host ${sa}; guest ${await subset(d.B)}; whole: ${await probe(d.B, PICK.mode)}`);
        await answer(d.B, PICK.dflt);
      } else {
        await inventDigest(d.A, 0x11112222); await inventDigest(d.B, 0x33334444);
      }
      await setStarted(d.B, true); // B's own run, started apart from the host's
      await d.step(60);
      if (HACK) await answer(d.A, PICK.dflt === 'normal' ? 'easy' : PICK.mode);
      await setStarted(d.A, true);
      const ready = await d.until(async () => (await myDg(d.A)) !== 'nil' && (await myDg(d.B)) !== 'nil', { max: 300 });
      await d.step(240);
      const ga = await myDg(d.A), gb = await myDg(d.B);
      t.check('(c) an older guest is never refused (no digest travels)', ready >= 0 && (await together(d)) && count(d.A, peerCfg) === 0 && count(d.B, peerCfg) === 0 &&
        (await lua(d.A, 'coop.client.peer_dg')) === 'nil',
        `digests host ${ga} guest ${gb}; peer_bad ${await lua(d.A, 'coop.client.peer_bad')}/${await lua(d.B, 'coop.client.peer_bad')}`);
      t.note(`(c) the two digests ${ga === gb ? 'agree' : 'differ'} (host ${ga}, guest ${gb})`);
    } finally { await d.close(); }
  }
  // (d) the same gate and the same draw on both consoles
  {
    const d = await Duo.start({ stateA: state('intro'), stateB: state('intro') });
    try {
      await d.connect();
      // one expression: the gate over a spread of battle type flags (8 = TRAINER, 12 = TRAINER | IS_MASTER, the value a solo single trainer
      // battle reads in play; the rest are a double, wild, a link, multi and a Frontier battle) and over the pair's roles, then the draws
      const sig = (e) => lua(e, `(function()
  local play, tune, rules = require("lib.aiplus_play"), require("lib.tune"), require("lib.rules")
  local K, cap = require("data.symbols").const, play.capable()
  local r, out = coop.client:_rules(), {}
  out[#out + 1] = ("lv=%s plus=%s cap=%s"):format(tostring(r.ai_level), tostring(r.ai_plus), tostring(cap))
  for _, f in ipairs({ 8, 12, 13, 0, 1, 14, 76, 268 }) do out[#out + 1] = ("f%d=%s"):format(f, tostring(play.wanted_solo(r, f, K, cap))) end
  for _, o in ipairs({ { id = 0 }, { id = 1 }, { id = 0, wild = true } }) do out[#out + 1] = ("p%d%s=%s"):format(o.id, o.wild and "w" or "", tostring(play.wanted(r, o, cap))) end
  for tr = 1, 40 do for n = 1, 6 do for salt = 0, 6 do out[#out + 1] = ("%.12f"):format(tune.u01(tr * 7, n, n % 2, salt, 0)) end end end
  return table.concat(out, ",")
end)()`);
      const head = (x) => x.split(',').slice(0, 12).join(' ');
      // the solo gate is off in play (aiplus_play.SOLO false); the pair gate is Extreme's
      for (const [level, expectPair] of [['extreme', true], ['hard', false]]) {
        const expectSolo = false;
        const r = await setRule(d.A, 'ai_level', level);
        const follow = await d.until(async () => (await lua(d.B, 'coop.client:_rules().ai_level')) === level, { max: 600 });
        const sa = await sig(d.A), sb = await sig(d.B);
        const cap = /cap=true/.test(sa);
        const solo = (x, f) => new RegExp(`(^|,)f${f}=true`).test(x);
        t.check(`(d) ${level}: both consoles read the host's level, and their solo gate, pair gate and draws are the same`, follow >= 0 && sa === sb,
          `set ${r}; host ${head(sa)}; guest ${head(sb)}${sa === sb ? '' : '; the draws or gates differ'}`);
        t.check(`(d) ${level}: the solo gate says ${expectSolo && cap ? 'yes only for a plain single trainer battle (8, 12)' : 'no for every battle'} on both`,
          [sa, sb].every((x) => [8, 12].every((f) => solo(x, f) === (expectSolo && cap)) && [13, 0, 1, 14, 76, 268].every((f) => !solo(x, f))), `host ${head(sa)}`);
        t.check(`(d) ${level}: the pair gate (master of a trainer battle only) is the same one as before S1 on both`,
          [sa, sb].every((x) => new RegExp(`(^|,)p0=${expectPair && cap}`).test(x) && /(^|,)p1=false/.test(x) && /(^|,)p0w=false/.test(x)), `host ${head(sa)}`);
      }
    } finally { await d.close(); }
  }
}
