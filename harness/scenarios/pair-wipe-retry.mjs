// SPDX-License-Identifier: GPL-3.0-or-later

// pair-wipe-retry: the Nuzlocke `wipe` rule's one non-default value, "retry", played to its end. settings-behaviour-probes (7)
// already loses one battle with a joint checkpoint; this covers the rest.
// (1) with a joint checkpoint: the pair loses, both games load it, both walk again; a second lost battle loads it again.
// (2) with no joint checkpoint (checkpoints off, as in a pair that has never taken one): the whiteout stands, the host is told,
//     and both walk again.
// Invented memory setup (it does not exist in the game): weak Pokemon with 1 HP and the money set directly.
// Single sections: COOP_WIPE=1,2
import { KEY } from '../lib/emu.mjs';
import { Duo } from '../lib/duo.mjs';
import { givePokemon, benchOptions, pos, posStr, inOverworld } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { msgAny } from '../lib/msg.mjs';
import { startBattle, enemyMoves, fightToEnd, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { money } from './wild-pair-battle.mjs';

export const title = 'wipe "retry": a second loss loads again; with no joint checkpoint the whiteout stands';
export const unlocked = true;
export const skip = () => (PLACE.settingsMons ? 'a game has its own rules for these, outside the public release' : undefined);

const lua = (e, x) => e.lua(`return tostring(${x})`);
const free = async (e) => (await inOverworld(e)) && (await lua(e, 'coop.client:_cp_calm()')) === 'true';

// a locked rule: A asks, B accepts
async function rule(d, k, v) {
  if ((await d.A.lua(`return tostring((coop.client:set_rule("${k}", "${v}")))`)) === 'false' &&
    (await d.until(async () => Number(await d.B.lua('return tostring(#coop.client.reqs)')) > 0, { max: 300 })) >= 0)
    await d.B.lua('return tostring((coop.client:answer_request(coop.client.reqs[1].id, true)))');
  const got = await d.until(async () => (await lua(d.A, `coop.client:_rules().${k}`)) === v && (await lua(d.B, `coop.client:_rules().${k}`)) === v, { max: 300 });
  if (got < 0) throw new Error(`rule ${k} = ${v} not in force`);
}

async function start(states, checkpoints) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102, checkpoints });
  await d.connect();
  await benchOptions(d);
  const mv = [[PLACE.harmlessMove ?? GROWL, 40], [PLACE.finishMove ?? TACKLE, 35]], weak = { hp: 1, stat: 1 };
  await givePokemon(d.A, strong(PLACE.evolve.from, mv, weak));
  await givePokemon(d.B, strong(PLACE.evolveB.from, mv, weak));
  for (const e of d.all) await e.lua('coop.client.save:set_money(3001); return "ok"');
  await rule(d, 'wipe', 'retry');
  await d.until(async () => (await free(d.A)) && (await free(d.B)), { max: 900 });
  return d;
}

const BY_HAND = 4002; // the money at the save by hand (3001 at the pair's own)
// no automatic save due or under way, and both games have the pair's own
const CP_IDLE = `local c = coop.client; return tostring(not (c.cp_due or c.cp_out or c.cp_load_out or c.cp_load_now) and next(c.cp_both or {}) ~= nil)`;
const CP_STATE = `local c, n = coop.client, 0; for _ in pairs(c.cp_both or {}) do n = n + 1 end return ("due=%s under way=%s joint=%d"):format(tostring(c.cp_due), tostring(c.cp_out ~= nil), n)`;
const CP_SLOT1 = `local c = coop.client; local p = c.cp and c.cp_pair and c.cp.idx.pairs[c.cp_pair]; local e = p and p.slots["1"]; return tostring(e ~= nil and c.cp_both[e.id] == true)`;

// one pair battle lost by both, then A presses A on the whiteout's texts until `done`
async function lose(d, done) {
  await startBattle(d);
  await enemyMoves(d, TACKLE);
  await fightToEnd(d, { max: 3000 });
  const outcome = await lua(d.A, 'coop.client.last_pair.outcome');
  let at = -1;
  for (let i = 0; i < 40 && at < 0; i++) {
    at = await d.until(done, { max: 45 });
    if (at < 0) for (const e of d.all) { await e.keys(KEY.A); await d.step(4); await e.keys(0); await d.step(16); }
  }
  await d.step(120);
  return { outcome, at };
}

async function walks(d, e) {
  const p = await pos(e);
  for (const k of ['DOWN', 'LEFT', 'RIGHT', 'UP']) {
    await e.keys(KEY[k]); await d.step(24); await e.keys(0); await d.step(24);
    const q = await pos(e);
    if (q.x !== p.x || q.y !== p.y) return true;
  }
  return false;
}

async function withCheckpoint(t, states) {
  const d = await start(states, true);
  try {
    // The pair takes a "start" save by itself at its first calm moment, and a save asked while one is under way is refused ("a
    // save or a load is already under way"). The save by hand waits for it, and is the one then looked for in both games.
    const before = await d.A.lua(CP_STATE);
    const ready = await d.until(async () => (await d.A.lua(CP_IDLE)) === 'true' && (await free(d.A)) && (await free(d.B)), { max: 900 });
    // more money than at the pair's own save: what a loss gives back tells which of the two was loaded, and it must be the newer one
    for (const e of d.all) await e.lua(`coop.client.save:set_money(${BY_HAND}); return "ok"`);
    await d.step(2);
    const saved = await d.A.lua('local ok, why = coop.client:cp_save(1); return tostring(ok) .. (why and (": " .. why) or "")');
    const cp = await d.until(async () => (await d.A.lua(CP_SLOT1)) === 'true', { max: 900 });
    t.check('(1) a joint checkpoint both have: the pair\'s own, then one saved by hand', ready >= 0 && saved === 'true' && cp >= 0,
      `${saved}, ${cp}; idle after ${ready}; at the first calm moment ${before}`);
    await d.step(120);
    const at0 = posStr(await pos(d.A)), at0b = posStr(await pos(d.B));
    for (const n of [1, 2]) {
      for (const e of d.all) await e.lua('coop.client.save:set_money(7777); return "ok"');
      const from = d.A.logs.length;
      const r = await lose(d, async () => (await money(d.A)) === BY_HAND && (await money(d.B)) === BY_HAND);
      await d.until(async () => (await free(d.A)) && (await free(d.B)), { max: 900 });
      const [a, b] = [posStr(await pos(d.A)), posStr(await pos(d.B))];
      t.check(`(1) loss ${n}: both games load the save by hand, newer than the pair's own, both free where it was taken`,
        r.outcome !== '1' && r.at >= 0 && d.A.hasLog(/the pair lost, both games load/, from) && a === at0 && b === at0b && (await free(d.A)) && (await free(d.B)),
        `outcome ${r.outcome}, loaded after ${r.at}; A ${a} (was ${at0}), B ${b} (was ${at0b}); money ${await money(d.A)}, ${await money(d.B)}`);
      t.check(`(1) loss ${n}: both can walk after it`, (await walks(d, d.A)) && (await walks(d, d.B)), `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
      // back to the saved tiles for the next one
      await d.step(60);
      if (n === 1) t.note('second loss on the same checkpoint');
    }
  } finally { await d.close(); }
}

async function withoutCheckpoint(t, states) {
  const d = await start(states, false);
  try {
    const at0 = posStr(await pos(d.A)), from = d.A.logs.length;
    const r = await lose(d, async () => d.A.hasLog(msgAny(['note.cp_lost_nosave']), from) && (await free(d.A)) && (await free(d.B)));
    await d.until(async () => (await free(d.A)) && (await free(d.B)), { max: 900 });
    const a = posStr(await pos(d.A));
    t.check('(2) no joint checkpoint: the host is told and the whiteout stands (both at their heal place, free)',
      r.outcome !== '1' && r.at >= 0 && a !== at0 && (await money(d.A)) < 3001 && (await free(d.A)) && (await free(d.B)) && !d.A.hasLog(/the pair lost, both games load/, from),
      `outcome ${r.outcome}, told after ${r.at}; A ${a} (was ${at0}); money ${await money(d.A)}, ${await money(d.B)}`);
    t.check('(2) both can walk after it', (await walks(d, d.A)) && (await walks(d, d.B)), `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  const want = (n) => !process.env.COOP_WIPE || process.env.COOP_WIPE.split(',').includes(String(n));
  if (want(1)) await withCheckpoint(t, states);
  if (want(2)) await withoutCheckpoint(t, states);
}
