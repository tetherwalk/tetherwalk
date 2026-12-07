// SPDX-License-Identifier: GPL-3.0-or-later

// randomizer-spoiler-log: the randomizer's spoiler log is the same text, byte for byte, on two hosts.
// The log is a pure function of the rules in force, the plan and the game's original tables (lib/randomizer.lua M.log / M.log_text), so two
// players in one room read the same file. (1) with trades, wild, trainers, starters, types and evolutions on, game A's log and game B's are
// equal and hold every section; (2) the log tells what the game really holds: the first trade's given Pokémon is the one written in memory;
// (3) the same rules again give the same bytes; another seed, another log; (4) every option off: no log.
import { Duo } from '../lib/duo.mjs';
import { K } from '../lib/addr.mjs';
import { rule, setStarted, absent } from './randomizer-scaled-wild.mjs';

export const title = 'randomizer spoiler log: the same text, byte for byte, in both games; it tells what the game holds';
export const unlocked = true;

const SEED = 123, SEED2 = 77, POKEMON_GET = K.FLAG_SYS_POKEMON_GET ?? 0x860;
const ALL = { rnd_trades: 'both', rnd_wild: 'total', rnd_trainers: 'total', rnd_starters: 'total', rnd_types: 'total', rnd_evos: 'random' };
const ON = Object.fromEntries(Object.entries(ALL).filter(([k]) => !absent(k)));
const TRADES = !absent('rnd_trades');

// One game's log (hex, so no byte is lost on the way) and the name of the Pokémon its first in-game trade gives, read from the game's memory
const read = async (e) => {
  const raw = await e.lua(`local rnd = require("lib.randomizer"); local m = coop.client.env.mem
    local text = rnd.log_text(coop.client.tweaks, coop.client:_rules(), m)
    local hex = text:gsub(".", function(c) return string.format("%02x", c:byte()) end)
    local base = rnd.trade_table(m)
    local nick = ""
    if base then
      local b = {} for i = 0, 10 do b[#b + 1] = string.char(m.read8(base + i)) end
      nick = require("lib.invite").title(require("lib.trade").untext(table.concat(b)))
    end
    return hex .. "|" .. nick`);
  const [hex, nick] = raw.split('|');
  return { text: Buffer.from(hex, 'hex').toString('utf8'), nick };
};

export default async function (t, states) {
  t.note('invented setup: FLAG_SYS_POKEMON_GET cleared by hand when the state has it; the rules are chosen before the start');
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    for (const e of [d.A, d.B]) {
      if ((await e.lua(`return tostring(coop.client.save:flag(${POKEMON_GET}))`)) === '1') await setStarted(e, 0);
    }
    await d.step(40);
    const both = async () => [await read(d.A), await read(d.B)];
    const set = async (rules) => {
      for (const [k, v] of Object.entries(rules)) await rule(d, k, v);
      await d.step(40);
      return both();
    };

    await rule(d, 'rnd_seed', SEED);
    const on = await set(ON);
    const [a, b] = on;
    const sections = ['Starters', 'Trades', 'Wild Pokémon', 'Trainers', 'Types', 'Evolutions'].filter((s) => TRADES || s !== 'Trades');
    t.check('(1) both games hold the same log, byte for byte, with every section of the options on',
      a.text.length > 2000 && a.text === b.text && a.text.startsWith('Randomizer spoiler log\nSeed ' + SEED + '\n') && sections.every((s) => a.text.includes('\n' + s)),
      `${a.text.length} bytes, ${a.text.split('\n').length} lines; sections ${sections.filter((s) => a.text.includes('\n' + s)).join(',')}`);
    if (!TRADES) t.note(`(2) left out: no rnd_trades here (${absent('rnd_trades')})`);
    else t.check('(2) the log tells what the game holds: the first trade gives the Pokémon the game now has (its nickname is its name)',
      a.nick !== '' && a.text.includes(`Trade 1: gives ${a.nick} (was `) && b.text.includes(`Trade 1: gives ${b.nick} (was `), `game A gives ${a.nick}, game B ${b.nick}`);

    await rule(d, 'rnd_seed', SEED2);
    await d.step(40);
    const other = await both();
    t.check('(3) another seed is another log, equal in both games', other[0].text === other[1].text && other[0].text !== a.text && other[0].text.includes('Seed ' + SEED2), `${other[0].text.length} bytes`);
    await rule(d, 'rnd_seed', SEED);
    await d.step(40);
    const again = await both();
    t.check('(3) the first seed again: the first log again, byte for byte', again[0].text === a.text && again[1].text === a.text);

    await d.A.lua('coop.portal_status()');
    await d.step(5);
    const lines = d.A.logs.filter((l) => l.startsWith('rndlog ')).map((l) => ({ bytes: l.length + '@@coop-debug '.length, ...JSON.parse(l.slice(7)) }));
    const mine = lines.slice(lines.length - (lines.length ? lines[lines.length - 1].n : 0)); // the last set sent (a seed seen again is sent again)
    const joined = mine.map((c) => c.t).join('');
    const status = d.A.logs.filter((l) => l.startsWith('@@coop-status ')).pop() ?? '';
    const longest = Math.max(status.length, ...lines.map((c) => c.bytes));
    t.check('(6) the log reaches the portal in pieces under the console\'s 4095-byte cut, and the status line only names it',
      mine.length > 20 && mine.length === mine[0].n && joined === again[0].text && longest < 4095 && status.includes('"rnd_log_sig"') && !status.includes('"rnd_log"'),
      `${mine.length} chunks, ${joined.length} bytes, longest line ${longest} bytes, status line ${status.length} bytes`);

    const gift = async (e) => (await e.lua(`local rnd, gifts, G = require("lib.randomizer"), require("lib.gifts"), require("lib.mailbox").GIFT
      local own = rnd.starter_gifts(coop.client.tweaks:_rnd_plan(coop.client:_rules()))
      local fixed = {} for _, sp in ipairs(require("data.symbols").gifts.own_choice) do fixed[sp] = true end
      local n, checked, kept, shared = 0, 0, 0, 0
      for sp in pairs(own) do
        n = n + 1
        if not fixed[sp] then
          local g = { kind = G.MON, id = sp, item = 0, n = 5, pocket = 0 }
          checked = checked + 1
          if gifts.share(g, own) == nil then kept = kept + 1 end
          if gifts.share(g) ~= nil then shared = shared + 1 end
        end
      end
      return n .. "|" .. checked .. "|" .. kept .. "|" .. shared`)).split('|').map(Number);
    const ga = await gift(d.A), gb = await gift(d.B);
    const scripted = ga[0] > 0;
    t.check(scripted ? '(5) the randomized starters the lab script gives are each player\'s own pick: kept out of the gift share with the plan, shared without it'
      : '(5) no starter species is listed where the starters are no script gift (Emerald)',
      scripted ? ga[0] === 3 && ga[1] >= 1 && ga[2] === ga[1] && ga[3] === ga[1] && gb.join() === ga.join() : ga[0] === 0 && gb[0] === 0, `A ${ga.join('|')}, B ${gb.join('|')}`);

    const off = {};
    for (const k of Object.keys(ON)) off[k] = 'off';
    const none = await set(off);
    t.check('(4) every option off: no log in either game', none[0].text === '' && none[1].text === '', `${none[0].text.length} and ${none[1].text.length} bytes`);
  } finally {
    await d.close();
  }
}
