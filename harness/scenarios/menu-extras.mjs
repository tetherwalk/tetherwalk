// SPDX-License-Identifier: GPL-3.0-or-later

// menu-extras: the extras of the Menu in both games, on Route 102.
// (1) the defaults: nothing asked, nothing sent, nothing in the status line of either game (no `x`);
// (2) the partner's party HP: each game asks for the other's, the list that arrives is the other game's party, and a change of HP
// in B's memory reaches A within a second;
// (3) the story progress (the stories apart: free mode): each game's percent is the other's `peer` percent (5 for the first
// Pokémon, 10 per badge), the next milestone text too;
// (4) quick signals: A's "Thanks" arrives in B (number, index), a second one at once is refused (not sent), one 2 s later arrives,
// and B's signal reaches A;
// (5) a profile applied by the host (the shared keys of "Hard": trainer level +3, smart trainers, set battle style) reaches the
// joiner, and "Original" puts them back in both;
// (6) the fast-forward verdict: allowed in a calm overworld once the calm frames have passed, withdrawn the moment a save is under
// way, allowed again after the calm frames; never when the player did not ask for it.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon), the first-Pokémon and badge flags
// written by hand, B's HP written in the field, and the save's "under way" mark set and cleared by hand in (6).
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { K, REC } from '../lib/addr.mjs';
import { A, MON, givePokemon, PLAYER_PARTY } from '../lib/game.mjs';
import { strong, GROWL, TACKLE } from './pair-battle-switches.mjs';

export const title = 'extras: the partner\'s party HP, the story progress, quick signals, a profile reaching the joiner, the fast-forward verdict';

const TREECKO = 277, MUDKIP = 283, POKEMON_GET = K.FLAG_SYS_POKEMON_GET;
const HARD = { trainer_level: 3, trainer_ai: 'smart', battle_style: 'set' };

async function rule(d, k, v) {
  const lit = typeof v === 'string' ? `"${v}"` : String(v);
  const ok = await d.A.lua(`return tostring((coop.client:set_rule("${k}", ${lit})))`);
  const got = await d.until(async () => (await d.B.lua(`return tostring(coop.client:_rules().${k})`)) === String(v), { max: 300 });
  if (ok !== 'true' || got < 0) throw new Error(`rule ${k} = ${v}: set ${ok}, reaches B ${got >= 0}`);
}

const extras = (e, o) => e.lua(`coop.extras({hp=${o.hp ?? false},pr=${o.pr ?? false},st=${o.st ?? false},ff=${o.ff ?? 1}}); return "ok"`);
const party = (e) => e.lua('local p = require("lib.hud").party(coop.client.env.mem); return p and table.concat(p, ",") or "nil"');
const peerHp = (e) => e.lua('local x = coop.client:x_view(); return x and x.peer and x.peer.hp and table.concat(x.peer.hp, ",") or "nil"');
const prog = (e) => e.lua('local x = coop.client:x_view(); local me, pe = x and x.me, x and x.peer; return (me and me.g or "nil") .. "|" .. (me and me.m or "nil") .. "|" .. (pe and pe.g or "nil") .. "|" .. (pe and pe.m or "nil")');
const sig = (e) => e.lua('local x = coop.client:x_view(); local s = x and x.sig; return s and (s.n .. "," .. s.k) or "nil"');
const view = (e) => e.lua('return tostring(coop.client:x_view())');
const flag = (e, id, on) => e.lua(`coop.client.save:write_flag(${id}, ${on}); return "ok"`);
const badge1 = (e) => e.lua('return tostring(require("data.symbols").const.BADGE1_FLAG)').then(Number);
const ff = (e) => e.lua('local x = coop.client:x_view(); return tostring(x and x.ff)');

export default async function (t, states) {
  t.note('invented setup: A with a level 50 Treecko and B with a level 50 Mudkip; the first-Pokémon and badge flags, B\'s HP and the save\'s "under way" mark written by hand');
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mv = [[GROWL, 40], [TACKLE, 35]];
    await givePokemon(d.A, strong(TREECKO, mv));
    await givePokemon(d.B, strong(MUDKIP, mv));
    await d.step(120);

    // (1) the defaults
    const v0 = [await view(d.A), await view(d.B)];
    const w0 = [await d.A.lua('return coop.client.x.want_sent .. "|" .. tostring(coop.client.x.px_sent)'), await d.B.lua('return coop.client.x.want_sent .. "|" .. tostring(coop.client.x.px_sent)')];
    t.check('(1) defaults: no x in either status line, nothing asked of the partner, nothing sent',
      v0.every((v) => v === 'nil') && w0.every((w) => w === '|nil'), `view ${v0}; asked/sent ${w0}`);

    // (2) the partner's party HP
    await extras(d.A, { hp: true });
    await extras(d.B, { hp: true });
    const got = await d.until(async () => (await peerHp(d.A)) === (await party(d.B)) && (await peerHp(d.B)) === (await party(d.A)), { max: 300 });
    const pa = [await party(d.A), await party(d.B)];
    t.check('(2a) each game shows the other\'s party HP, the list the other game holds', got >= 0 && pa.every((p) => p !== 'nil'),
      `A has ${pa[0]}, sees ${await peerHp(d.A)}; B has ${pa[1]}, sees ${await peerHp(d.B)}`);
    await d.B.w16(PLAYER_PARTY + MON.hp, 7);
    const after = await d.until(async () => (await peerHp(d.A)) === (await party(d.B)), { max: 120 });
    t.check('(2b) B\'s HP written in the field reaches A in under 2 seconds', after >= 0 && (await peerHp(d.A)).startsWith('7,'), `B ${await party(d.B)}, A sees ${await peerHp(d.A)} after ${after} frames`);

    // (3) the story progress
    await extras(d.A, { hp: true, pr: true });
    await extras(d.B, { hp: true, pr: true });
    await rule(d, 'free_mode', true); // each their own story: the flags are not copied, so the two percents differ
    await flag(d.A, POKEMON_GET, 1);
    await flag(d.A, await badge1(d.A), 1);
    await d.step(60);
    await flag(d.B, POKEMON_GET, 1);
    const match = await d.until(async () => {
      const [a, b] = [(await prog(d.A)).split('|'), (await prog(d.B)).split('|')];
      return a[0] === '15' && b[2] === '15' && b[0] === '5' && a[2] === '5';
    }, { max: 300 });
    const [pA, pB] = [await prog(d.A), await prog(d.B)];
    t.check('(3) the progress matches in both: A 15 (first Pokémon + badge), B 5 (first Pokémon), each sees the other\'s percent and next milestone',
      match >= 0 && pA.split('|')[1].startsWith('Badge 2') && pB.split('|')[3] === pA.split('|')[1] && pA.split('|')[3] === pB.split('|')[1], `A ${pA}; B ${pB}`);

    const named = { bpee: 'Brawly in Dewford Town', bpre: 'Misty in Cerulean City', bpge: 'Misty in Cerulean City', rr41: 'Misty in Cerulean City' }[REC.id];
    const step = pA.split('|')[1];
    t.check('(3b) the next milestone names the leader and the city of this game, read from the ROM',
      named ? step === `Badge 2: ${named}` : /^Badge 2: \S.* in \S/.test(step), step);

    // (4) quick signals
    const sent1 = await d.A.lua('return tostring((coop.signal(5)))');
    const arrived = await d.until(async () => (await sig(d.B)) === '1,5', { max: 120 });
    const sent2 = await d.A.lua('local ok, why = coop.client:send_signal(2); return tostring(ok) .. "|" .. tostring(why)');
    await d.step(40);
    const second = await sig(d.B);
    await d.step(100);
    const sent3 = await d.A.lua('return tostring((coop.client:send_signal(2)))');
    const third = await d.until(async () => (await sig(d.B)) === '2,2', { max: 120 });
    const back = await d.B.lua('return tostring((coop.client:send_signal(1)))');
    const home = await d.until(async () => (await sig(d.A)) === '1,1', { max: 120 });
    t.check('(4) a signal arrives (number and index), one right after is refused and not sent, one later arrives, and B\'s reaches A',
      sent1 === 'true' && arrived >= 0 && sent2 === 'false|wait a moment' && second === '1,5' && sent3 === 'true' && third >= 0 && back === 'true' && home >= 0,
      `sent ${sent1} arrived ${arrived}; second ${sent2} B sees ${second}; third ${sent3} ${third}; back ${back} ${home}`);

    // (5) a profile applied by the host reaches the joiner
    for (const [k, v] of Object.entries(HARD)) await rule(d, k, v);
    const hard = [await d.A.lua('local r = coop.client:_rules(); return r.trainer_level .. "," .. r.trainer_ai .. "," .. r.battle_style'),
      await d.B.lua('local r = coop.client:_rules(); return r.trainer_level .. "," .. r.trainer_ai .. "," .. r.battle_style')];
    const plain = { trainer_level: 0, trainer_ai: 'original', battle_style: 'option' };
    t.check('(5a) the host\'s "Hard" profile (trainer level +3, smart, set) is in force in both games', hard.every((h) => h === '3,smart,set'), `A ${hard[0]}; B ${hard[1]}`);
    for (const [k, v] of Object.entries(plain)) await rule(d, k, v);
    const orig = [await d.A.lua('local r = coop.client:_rules(); return r.trainer_level .. "," .. r.trainer_ai .. "," .. r.battle_style'),
      await d.B.lua('local r = coop.client:_rules(); return r.trainer_level .. "," .. r.trainer_ai .. "," .. r.battle_style')];
    t.check('(5b) "Original" puts the three back in both games', orig.every((o) => o === '0,original,option'), `A ${orig[0]}; B ${orig[1]}`);

    // (6) the fast-forward verdict
    const none = await ff(d.A);
    await extras(d.A, { hp: true, pr: true, ff: 3 });
    const allowed = await d.until(async () => (await ff(d.A)) === 'true', { max: 200 });
    await d.A.lua('coop.client.native_save = true; return "ok"');
    await d.step(20);
    const busy = await ff(d.A);
    await d.A.lua('coop.client.native_save = nil; return "ok"');
    await d.step(5);
    const calming = await ff(d.A);
    const again = await d.until(async () => (await ff(d.A)) === 'true', { max: 200 });
    t.check('(6) fast-forward: not offered when not asked, allowed in a calm overworld, withdrawn while a save is under way, allowed again after the calm frames',
      none === 'nil' && allowed >= 0 && busy === 'false' && calming === 'false' && again >= 0, `unasked ${none}; allowed ${allowed}; during a save ${busy}; just after ${calming}; again ${again}`);
  } finally {
    await d.close();
  }
}
