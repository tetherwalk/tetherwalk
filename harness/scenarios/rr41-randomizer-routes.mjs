// SPDX-License-Identifier: GPL-3.0-or-later

// rr41-randomizer-routes: the mod's randomizer reaches the wild Pokemon Radical Red really gives. The game looks a map up in a table by
// the hour (two of them, 83 maps each) before FireRed's own table; a randomizer that changes FireRed's alone leaves those routes with the
// hack's own Pokemon. (1) the control, randomizer off: the species met in the grass are in one of the route's tables by the hour;
// (2) rnd_wild "total": with the same seeds every species met is one the changed tables hold and nearly none is the control's;
// (3) every table of the route changed, and both games hold the same ones; (4) off again: both games hold the route's own tables,
// and every species met is one of theirs. The seeds are not compared one by one there: a sample starts from the state saved after the last
// rule, another moment of the game than the control's, and the same seed meets another species there (12 of 24 differed on the code that
// never touched the tables by the hour). (5) A game already begun with the hack's own randomizer keeps it: switching the mod's on
// changes nothing.
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<"Radical Red v4.1.ups"> COOP_BENCH_UNLOCK=rr41 COOP_LOCAL=.local-rr41 node harness/run.mjs rr41-randomizer-routes
import { REC } from '../lib/addr.mjs';
import { grassSpot, landTables, setRule } from './wild-tables-settings.mjs';
import { setStarted } from './randomizer-scaled-wild.mjs';

export const title = "Radical Red: the mod's randomizer changes the wild Pokemon of the tables the game reads by the hour";
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Pokémon Radical Red 4.1 only (COOP_BENCH_UNLOCK=rr41); the active ROM is ${REC.id}`;
  return undefined;
}

const N = 24;

export default async function (t, states) {
  const g = await grassSpot(states);
  try {
    const met = async () => { const out = []; for (let i = 0; i < N; i++) out.push((await g.sample(i)).species); return out; };
    const species = (tables) => tables.map((tb) => tb.map((r) => r.species).join(','));
    const own = species(await landTables(g.e));
    // the first is FireRed's table: with one by the hour for this route, the game never reads it
    const byHour = (tables) => tables.slice(1).find((x) => x) !== undefined;
    const inOne = (list, tables) => tables.slice(1).some((tb) => { const s = new Set(tb.split(',').map(Number)); return list.every((x) => s.has(x)); });

    const off = await met();
    t.check('(1) randomizer off: every species met is in one of the route\'s tables by the hour', byHour(own) && inOne(off, own),
      `${own.length} tables; met ${[...new Set(off)].join(' ')}`);

    // the room's rule reaches the partner only from the live game: set there, then saved for the samples
    await g.e.load(g.state);
    for (const [k, v] of [['rnd_ours', 'on'], ['rnd_seed', 123], ['rnd_wild', 'total']]) await setRule(g.e, k, v);
    await g.d.step(120);
    await g.e.save(g.state);
    const now = species(await landTables(g.e)), partner = species(await landTables(g.d.B));
    const on = await met();
    const kept = on.filter((x, i) => x === off[i]).length;
    t.check('(2) rnd_wild total: every species met is one of the changed table\'s, and at most one in ten is the control\'s', inOne(on, now) && kept <= N / 10,
      `${kept} of ${N} the same as the control; met ${[...new Set(on)].join(' ')}`);
    t.check('(3) every table of the route changed, and both games hold the same ones', now.length === own.length && now.every((x, i) => x !== own[i]) && now.join(';') === partner.join(';'),
      `changed ${now.filter((x, i) => x !== own[i]).length} of ${own.length}; same in both ${now.join(';') === partner.join(';')}`);

    await g.apply('rnd_wild', 'off');
    await g.d.step(120); // the partner's game gets the rule
    const restored = [species(await landTables(g.e)).join(';'), species(await landTables(g.d.B)).join(';')], back = await met();
    t.check('(4) off again: both games hold the route\'s own tables, and every species met is one of theirs', restored.every((x) => x === own.join(';')) && inOne(back, own),
      `host ${restored[0] === own.join(';')}, partner ${restored[1] === own.join(';')}; met ${[...new Set(back)].join(' ')}`);

    // a game begun with the hack's own randomizer (invented setup: its species flag and FLAG_SYS_POKEMON_GET written in both games)
    await g.e.load(g.state);
    await setRule(g.e, 'rnd_ours', 'off');
    await g.d.step(120);
    for (const e of g.d.all) {
      await e.lua('coop.client.save:write_flag(require("data.symbols").own_rnd.flags[1], 1); return "ok"');
      await setStarted(e, 1);
    }
    await g.d.step(60);
    const asked = await g.e.lua('return tostring((coop.client:set_rule("rnd_ours", "on", true)))');
    // the app's own choice arriving for that game: the rules table it starts with says "ours, total"
    await g.e.lua('local c = coop.client c.pair.rules = c.pair.rules or {} c.pair.rules.rnd_ours = "on" c.pair.rules.rnd_wild = "total" require("lib.rules").touch() return "ok"');
    await g.d.step(240);
    const flags = [], held = [];
    for (const e of g.d.all) {
      flags.push(await e.lua('return tostring(coop.client.save:flag(require("data.symbols").own_rnd.flags[1]))'));
      held.push((species(await landTables(e)).join(';') === own.join(';')) + '/' + await e.lua('return require("lib.randomizer").read(coop.client.save).rnd_ours'));
    }
    t.check('(5) a game begun with the hack\'s own randomizer keeps it: the mod\'s is refused, the hack\'s switch stays on and no table is changed',
      asked !== 'true' && flags.every((f) => f === '1') && held.every((k) => k === 'true/off'), `set_rule ${asked}; hack's flag ${flags}; tables own / save's rnd_ours ${held}`);
  } finally { await g.close(); }
}
