// SPDX-License-Identifier: GPL-3.0-or-later

// difficulty-solo-battle: a trainer battle fought ALONE on a game with a difficulty table (lib/tune.lua). The two games are
// connected, in the story's individual mode (free_mode); the partner is on another map, so the one who walks into the trainer (the host, then the guest) fights a solo
// battle with its own run of the mod. Levels: very_easy, easy, hard, extreme and custom (only the route category changed, to
// hard) against the route trainer; and, at very_easy and hard, one of the game's own double trainer battles where the bench
// knows one. Checked in each: the values in force are the table's row for that level, the trainer's flag word holds what the
// level says (very_easy/easy: its own, with forced moves; hard: its own, or own | 7 when the battle's draw says so;
// extreme: own | 7), the battle is won and ends in the overworld, and the word is back to its own.
// Invented memory setup: each player's Pokémon (giveOwn), their HP kept full, the opponents' moves set to Tackle and Growl (and, late in a double, their HP to 1).
// Single sections: COOP_SOLO=hard,custom  COOP_SOLO_WHO=A,B  COOP_SOLO_KIND=single,double
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, giveOwn, inOverworld } from '../lib/game.mjs';
import { teleport } from '../lib/story-case.mjs';
import { sym, PLACE, SPECIES, REC } from '../lib/addr.mjs';
import { pairState, strong, ACTION_CURSOR, MOVE_CURSOR, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { route101Done } from './wild-pair-battle.mjs';

export const title = 'difficulty in a battle fought alone: the level\'s table row plays for host and guest, and the flags go back';
export const unlocked = true;
export const skip = () => (['bpee', 'bpre', 'bpge'].includes(REC.id) ? null : `${REC.id} has no difficulty table`);

const TRAINERS = sym('gTrainers'), OUTCOME = sym('gBattleOutcome'), OPPONENT = sym('gTrainerBattleOpponent_A');
const bmon = (b) => A.gBattleMons + b * BM.bytes;
const word = (id) => TRAINERS + id * 40 + 0x1C;
// the game's own double battle met by one player: Tate & Liza; FireRed/LeafGreen's Cool Couple (Victory Road 3F)
const DOUBLE = PLACE.aiDouble ?? (['bpre', 'bpge'].includes(REC.id) ? { group: 1, map: 41, a: [38, 14], name: 'Ray & Tyra' } : null);

const STATE = 'local k = coop.client.knobs; if not k or not k.v then return "none" end; local v, s = k.v, k.t and k.t.stats or {}; '
  + 'local tune = package.loaded["lib.tune"]; local mode = k.env.mem.read32(tune.addresses(k.sym).typeFlags) & k.sym.const.BT_DOUBLE ~= 0 and "doubles" or "singles"; '
  + 'local row = tune.values(k.env.tbl, mode, v.level) or {}; local p = coop.client.knobs_play; '
  + 'return ("%s %s %s %s %s %s %s %s %s %d %d %d %d %d %d %s %s %s"):format(mode, v.level, tostring(v.s), tostring(v.h), tostring(v.orf), '
  + 'tostring(row.s), tostring(row.h), tostring(v.hook), tostring(row.q), s.dec or -1, s.forced or -1, s.land or -1, s.miss or -1, s.mixed or -1, s.own or -1, '
  + 'tostring(p ~= nil and p:active()), tostring(p and p.errors or 0), tostring(package.loaded["lib.aiplus_play"].capable()))';
const KEYS = ['mode', 'level', 's', 'h', 'orf', 'rowS', 'rowH', 'hook', 'rowQ', 'dec', 'forced', 'land', 'miss', 'mixed', 'own', 'search', 'searchErrors', 'capable'];
const parse = (line) => (line === 'none' ? null : Object.fromEntries(line.split(' ').map((v, i) => [KEYS[i], v])));

async function fight(t, states, who, level, double) {
  const tag = `${who === 'A' ? 'host' : 'guest'}, ${level}, ${double ? 'double' : 'single'}`;
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const e = d[who], other = who === 'A' ? d.B : d.A;
    const mv = [[GROWL, 40], [TACKLE, 35]];
    await giveOwn(e, strong(SPECIES.TREECKO, mv));
    if (double) await giveOwn(e, { ...strong(SPECIES.MUDKIP, mv), slot: 1, count: 2 });
    // story "individual": with the partner far away the game's own battle is fought alone (lib/coop/pair_battle.lua)
    await d.A.lua('return tostring((coop.client:set_rule("free_mode", true)))');
    const rules = level === 'custom' ? [['ai_cat_route', 'hard'], ['ai_level', 'custom']] : [['ai_level', level]];
    for (const [k, v] of rules) await d.A.lua(`return tostring((coop.client:set_rule("${k}", "${v}")))`);
    const want = level === 'custom' ? 'hard' : level;
    const synced = (await d.until(async () => (await d.B.lua('return tostring(coop.client:_rules().ai_level)')) === level, { max: 600 })) >= 0;
    await e.lua('coop.client.knobs.env.probe = true return "ok"');
    const base = await e.rr(TRAINERS, 900 * 40);
    if (double) {
      await teleport(d, e, DOUBLE.group, DOUBLE.map, DOUBLE.a[0], DOUBLE.a[1]);
      await e.press(KEY.UP, 4, 4); await d.step(20);
    } else {
      for (const x of [d.A, d.B]) await route101Done(x);
      await teleport(d, other, PLACE.grass.group, PLACE.grass.map, PLACE.grass.x, PLACE.grass.y);
      for (const [dir, n] of PLACE.trainer.sight) await d.walk(e, dir, n);
    }
    for (let i = 0; i < 90 && (await inOverworld(e)); i++) { await e.press(KEY.A, 4, 4); await d.step(14); }
    const started = !(await inOverworld(e));
    t.check(`${tag}: a solo battle starts with the level in the room`, synced && started && (await pairState(e)) !== 'battle',
      `synced ${synced}, started ${started}, pair ${await pairState(e)}`);
    if (!started) return;
    let id = 0, seen = new Set(), last = null, pair = false, searched = false, outcome = 0, n = 0;
    for (; n < (double ? 2500 : 700) && !(await inOverworld(e)); n++) {
      const growl = n < 80;
      for (const b of [1, 3].slice(0, double ? 2 : 1)) if (growl && (await e.r16(bmon(b) + BM.hp)) > 0) {
        await e.w16(bmon(b) + BM.moves, TACKLE); await e.w16(bmon(b) + BM.moves + 2, GROWL);
        await e.w16(bmon(b) + BM.moves + 4, 0); await e.w16(bmon(b) + BM.moves + 6, 0);
        await e.w8(bmon(b) + BM.pp, 30); await e.w8(bmon(b) + BM.pp + 1, 30);
      }
      // a double trainer's team outlasts the bench's two: after a while the opponents are one hit from falling
      if (double && n > 600) for (const b of [1, 3]) if ((await e.r16(bmon(b) + BM.hp)) > 1) await e.w16(bmon(b) + BM.hp, 1);
      for (const b of [0, 2]) {
        await e.w8(ACTION_CURSOR + b, 0); await e.w8(MOVE_CURSOR + b, growl ? 0 : 1);
        if ((await e.r16(bmon(b) + BM.hp)) > 0) await e.w16(bmon(b) + BM.hp, await e.r16(bmon(b) + BM.maxHp));
      }
      await e.keys(KEY.A); await d.step(4); await e.keys(0); await d.step(14);
      const s = parse(await e.lua(STATE));
      if (s) {
        last = s;
        if (!id) id = await e.r16(OPPONENT);
        seen.add(await e.r32(word(id)));
        searched ||= s.search === 'true';
        if ((await pairState(e)) === 'battle') pair = true;
      }
      outcome = (await e.r8(OUTCOME)) || outcome;
    }
    await d.step(60);
    const own = id ? base.readUInt32LE(id * 40 + 0x1C) : 0;
    const after = id ? await e.r32(word(id)) : 0;
    const words = [...seen], hex = (w) => `0x${w.toString(16)}`;
    const raised = (own | 7) >>> 0;
    const about = `search ran ${searched}; trainer ${id}: own ${hex(own)}, seen ${words.map(hex).join(' ')}, after ${hex(after)}; ${JSON.stringify(last)}`;
    let ok = !!last && !pair && last.level === want;
    if (ok && (want === 'very_easy' || want === 'easy')) {
      ok = Number(last.s) > 0 && last.s === last.rowS && words.every((w) => w === own) && Number(last.dec) > 0
        && (want === 'easy' || Number(last.forced) > 0) && Number(last.miss) === 0;
    } else if (ok && want === 'hard') {
      ok = Number(last.h) > 0 && last.h === last.rowH && words.every((w) => w === own || w === raised)
        && (Number(last.mixed) > 0) === (raised !== own && words.includes(raised)) && (Number(last.h) < 1 || words.includes(raised));
    } else if (ok) {
      ok = last.orf === '7' && last.hook === 'true' && words.includes(raised) && last.searchErrors === '0' && searched === (last.capable === 'true');
    }
    t.check(`${tag}: the battle plays what the table says for the level`, ok, about);
    t.check(`${tag}: the battle is won, ends in the overworld and the trainer's flags are its own again`,
      outcome === 1 && (await inOverworld(e)) && after === own, `outcome ${outcome}, ${n} rounds, after ${hex(after)}, own ${hex(own)}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  const pick = (name, all) => (process.env[name] ? process.env[name].split(',') : all);
  for (const kind of pick('COOP_SOLO_KIND', ['single', 'double'])) {
    if (kind === 'double' && !DOUBLE) continue;
    for (const level of pick('COOP_SOLO', kind === 'double' ? ['very_easy', 'hard'] : ['very_easy', 'easy', 'hard', 'extreme', 'custom'])) {
      for (const who of pick('COOP_SOLO_WHO', ['A', 'B'])) await fight(t, states, who, level, kind === 'double');
    }
  }
}
