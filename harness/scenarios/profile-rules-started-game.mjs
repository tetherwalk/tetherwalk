// SPDX-License-Identifier: GPL-3.0-or-later

import { Duo } from '../lib/duo.mjs';
import { readFileSync, existsSync } from 'node:fs';
import { REC } from '../lib/addr.mjs';
import { fileURLToPath } from 'node:url';

// the rules each profile sets on this game (live rules of the portal's own plan): COOP_PROFILE_RULES_STARTED_GAME_FILE, else harness/probes/data/profiles-<id>.json
const FILE = process.env.COOP_PROFILE_RULES_STARTED_GAME_FILE ?? fileURLToPath(new URL(`../probes/data/profiles-${REC.id}.json`, import.meta.url));

export const unlocked = true;
export const title = 'a profile applied to a game in progress: every rule reaches both games, how many requests the guest answers';
export const skip = () => (existsSync(FILE) ? undefined : `no profile rules for ${REC.id} (${FILE})`);

const lit = (v) => (typeof v === 'string' ? `"${v}"` : String(v));

export default async function (t, states) {
  const all = JSON.parse(readFileSync(FILE, 'utf8'));
  const only = (process.env.COOP_PROFILE_RULES_STARTED_GAME_PROFILES ?? '').split(',').filter(Boolean);
  const names = Object.keys(all).filter((p) => only.length === 0 || only.includes(p));
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await d.step(40);
    const rules = async (e, ids) => JSON.parse(await e.lua(`local r, out = coop.client:_rules(), {}
      for _, k in ipairs({ ${ids.map((k) => `"${k}"`).join(', ')} }) do out[k] = r[k] end
      local function enc(v) if type(v) == "string" then return '"' .. v .. '"' end return tostring(v) end
      local parts = {}
      for k, v in pairs(out) do parts[#parts + 1] = '"' .. k .. '":' .. enc(v) end
      return "{" .. table.concat(parts, ",") .. "}"`));
    const same = (a, b) => a === b || (typeof a === 'number' && typeof b === 'number' && Math.abs(a - b) < 1e-9);
    // the guest says yes to every request until none is left; returns how many it answered
    const drain = async () => {
      let n = 0;
      for (let i = 0; i < 60; i++) {
        const waiting = Number(await d.B.lua('return tostring(#coop.client.reqs)'));
        if (waiting > 0) { await d.B.lua('return tostring((coop.client:answer_request(coop.client.reqs[1].id, true)))'); n++; await d.step(8); } else { await d.step(20); if (i > 6 && Number(await d.B.lua('return tostring(#coop.client.reqs)')) === 0) break; }
      }
      return n;
    };
    const setAll = async (vals) => {
      const calls = Object.entries(vals).map(([k, v]) => `local ok, why = coop.client:set_rule("${k}", ${lit(v)}) res[#res + 1] = "${k}=" .. tostring(ok)`).join('\n');
      const out = await d.A.lua(`local res = {}\n${calls}\nreturn table.concat(res, " ")`);
      return out.split(' ').filter(Boolean).map((s) => s.split('='));
    };
    const defaults = {};
    for (const p of names) for (const k of Object.keys(all[p])) defaults[k] = null;
    const ids = Object.keys(defaults);
    const base = await rules(d.A, ids);
    const mark = async (e) => e.lua('return tostring(require("lib.challenge").modified(coop.client.save))');

    // (a) the game has NOT started: no rule-lock, every set_rule answers true at once
    const early = names[0];
    const before = await d.A.lua('return tostring(coop.client:_rnd_started())');
    if (before === 'false') {
      const res = await setAll(all[early]);
      await d.step(40);
      const got = await rules(d.B, Object.keys(all[early]));
      const bad = res.filter(([, ok]) => ok !== 'true').map(([k]) => k);
      const wrong = Object.entries(all[early]).filter(([k, v]) => !same(got[k], v)).map(([k]) => k);
      t.check(`(a) not started: ${early} applies at once (${res.length} rules), all reach B`, bad.length === 0 && wrong.length === 0, `refused ${bad} wrong in B ${wrong}`);
      await setAll(Object.fromEntries(Object.entries(base).map(([k, v]) => [k, v])));
      await d.step(40);
    } else {
      t.note('(a) skipped: the game state already counts as started');
    }

    // the game has started (the starter is chosen)
    for (const e of [d.A, d.B]) await e.lua('coop.client.save:write_flag(require("data.symbols").const.FLAG_SYS_POKEMON_GET, 1) return "ok"');
    await d.step(24);
    t.check('(b) setup: the game counts as started', (await d.A.lua('return tostring(coop.client:_rnd_started())')) === 'true');

    for (const p of names) {
      const vals = all[p];
      const keys = Object.keys(vals);
      const now = await rules(d.A, keys);
      const need = Object.fromEntries(Object.entries(vals).filter(([k, v]) => !same(now[k], v)));
      const res = await setAll(need);
      const pending = res.filter(([, ok]) => ok !== 'true').map(([k]) => k);
      const at_once = res.length - pending.length;
      const answered = await drain();
      await d.step(60);
      const a = await rules(d.A, keys), b = await rules(d.B, keys);
      // a personal option (own_*) belongs to the player who set it: the guest keeps its own
      const wrongA = keys.filter((k) => !same(a[k], vals[k])), wrongB = keys.filter((k) => !k.startsWith('own_') && !same(b[k], vals[k]));
      const m = [await mark(d.A), await mark(d.B)];
      t.note(`(c) ${p}: ${keys.length} rules, ${Object.keys(need).length} to change, ${at_once} applied at once, ${pending.length} waited for the partner (${pending.join(',')}), the guest answered ${answered} requests; modified mark A/B ${m}`);
      t.check(`(c) ${p} mid-game: every rule ends up set in the host's game`, wrongA.length === 0, `wrong ${wrongA.map((k) => `${k}=${a[k]} want ${vals[k]}`)}`);
      t.check(`(c) ${p} mid-game: every rule ends up set in the guest's game`, wrongB.length === 0, `wrong ${wrongB.map((k) => `${k}=${b[k]} want ${vals[k]}`)}`);
      // since NIGHT-avisos the host asks the guest once for the whole profile (the guest answers one request, not one per waiting rule)
      t.check(`(c) ${p} mid-game: the guest answered the waiting rules in at most one request per rule (a whole profile is one)`,
        pending.length === 0 ? answered === 0 : answered >= 1 && answered <= pending.length, `${answered} answered for ${pending.length} waiting`);
      // put it all back (consent each time)
      const back = Object.fromEntries(keys.map((k) => [k, base[k]]).filter(([k, v]) => v !== undefined && v !== null));
      await setAll(back); await drain(); await d.step(40);
    }

    // (f) Soul Link sets trades = "items": the partner's request for a Pokemon trade is refused by the trade module ("tn" why off), an item one
    // is not; no scenario exercised the value before. The request is handed to B's trade object with its send replaced by a recorder.
    const asks = async (rule, kind) => {
      await rule_set('trades', rule);
      return d.B.lua(`local tr = coop.client.trade
        local sent, real = {}, tr.send
        tr.send = function(m) sent[#sent + 1] = tostring(m.t) .. ":" .. tostring(m.why) end
        local mon = string.rep("00", require("lib.pair").MON_BYTES)
        local s0 = tr.s
        tr:_on_request({ t = "tq", s = "x" .. tostring(os.clock()), k = "${kind}", m = mon, n = "4142", i = 13 }, "x" .. tostring(os.clock()))
        local started = tr.s ~= nil and tr.s ~= s0
        tr.send = real
        if started then tr.s = s0 end
        return table.concat(sent, ",") .. "|started=" .. tostring(started)`);
    };
    async function rule_set(k, v) { await setAll({ [k]: v }); await drain(); await d.step(20); }
    const base_trades = base.trades ?? (await rules(d.A, ['trades'])).trades;
    const r_items_mon = await asks('items', 'mon');
    const r_items_trade = await asks('items', 'trade');
    const r_off_item = await asks('off', 'item');
    const r_pokemon_item = await asks('pokemon', 'item');
    const r_items_item = await asks('items', 'item');
    const r_pokemon_mon = await asks('pokemon', 'mon');
    t.note(`(f) trades=items: mon -> ${r_items_mon}; trade -> ${r_items_trade}; trades=off: item -> ${r_off_item}; trades=pokemon: item -> ${r_pokemon_item}`);
    t.check('(f) trades "items" refuses a Pokemon trade and a Pokemon gift request (tn off)', r_items_mon.startsWith('tn:off') && r_items_trade.startsWith('tn:off'), `${r_items_mon} / ${r_items_trade}`);
    t.check('(f) trades "off" and "pokemon" refuse an item gift request (tn off)', r_off_item.startsWith('tn:off') && r_pokemon_item.startsWith('tn:off'), `${r_off_item} / ${r_pokemon_item}`);
    t.check('(f) control: trades "items" lets an item request through and "pokemon" a Pokemon one (no tn off)', !r_items_item.includes('off') && !r_pokemon_mon.includes('off'), `${r_items_item} / ${r_pokemon_mon}`);
    await rule_set('trades', base_trades ?? 'both');

    // (d) the guest is away (the room is open, the partner not present): the host's locked rule is refused with a notice and stays off
    const lockedProfile = names.find((p) => ['nuzlocke', 'soul_link', 'hardcore_nuzlocke'].includes(p));
    if (lockedProfile) {
      const vals = all[lockedProfile];
      const keys = Object.keys(vals);
      await d.A.lua('coop.client.partner_present = false return "ok"');
      const now = await rules(d.A, keys);
      const n0 = Number(await d.A.lua('return tostring(coop.client.refused and coop.client.refused.n or 0)'));
      const res = await setAll(Object.fromEntries(Object.entries(vals).filter(([k, v]) => !same(now[k], v))));
      const n1 = Number(await d.A.lua('return tostring(coop.client.refused and coop.client.refused.n or 0)'));
      const lastK = await d.A.lua('return tostring(coop.client.refused and coop.client.refused.k)');
      const refused = res.filter(([, ok]) => ok !== 'true').map(([k]) => k);
      const after = await rules(d.A, keys);
      const stuck = refused.filter((k) => same(after[k], vals[k]));
      t.note(`(d) ${lockedProfile} with the partner away: ${refused.length} of ${res.length} rules refused (${refused.join(',')}); the client's one "refused" record counts +${n1 - n0} but names only the last (${lastK}): the portal (main.gd _on_status) undoes only that one`);
      t.check(`(d) ${lockedProfile} with the partner away: the locked rules are refused, none changes in the game`, refused.length > 0 && stuck.length === 0, `refused ${refused} but set ${stuck}`);
      await d.A.lua('coop.client.partner_present = true return "ok"');
      await d.step(40);
      // (e) alone (no room): the same profile applies at once, nobody to ask
      await d.A.lua('coop.client:disconnect("test") return "ok"');
      await d.step(24);
      const inRoom = await d.A.lua('return tostring(coop.client.in_room)');
      const now2 = await rules(d.A, keys);
      const res2 = await setAll(Object.fromEntries(Object.entries(vals).filter(([k, v]) => !same(now2[k], v))));
      const refused2 = res2.filter(([, ok]) => ok !== 'true').map(([k]) => k);
      const after2 = await rules(d.A, keys);
      const wrong2 = keys.filter((k) => !same(after2[k], vals[k]));
      t.note(`(e) ${lockedProfile} alone (in_room ${inRoom}): ${res2.length} rules, ${refused2.length} refused`);
      t.check(`(e) ${lockedProfile} alone in a started game: every rule applies at once`, inRoom === 'false' && refused2.length === 0 && wrong2.length === 0, `refused ${refused2} wrong ${wrong2}`);
    }

  } finally { await d.close(); }
}
