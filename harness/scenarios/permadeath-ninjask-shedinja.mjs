// SPDX-License-Identifier: GPL-3.0-or-later

// permadeath-ninjask-shedinja: a Ninjask and the Shedinja that came from it share the personality and the trainer id. In real wild
// battles with both in A's party: (1) with "held items back", a battle leaves each its own item; (2) with permadeath and lives, the one
// in front uses Explosion and faints: it alone is fallen, it costs one life, and the other one stays in the party, alive. Both orders.
// Invented memory setup: A's two Pokémon, with the same first 8 bytes, as the game makes them.
import { Duo } from '../lib/duo.mjs';
import { givePokemon, inOverworld, warpVia, MON, PLAYER_PARTY, A as SYM } from '../lib/game.mjs';
import { PLACE, K } from '../lib/addr.mjs';
import { KEY } from '../lib/emu.mjs';
import { strong, TACKLE } from './pair-battle-switches.mjs';
import { route101Done, encounter } from './wild-pair-battle.mjs';
import { rule } from './permadeath-pair-whiteout.mjs';

export const title = 'a Ninjask and its Shedinja in one party: only the one that faints is fallen, and each keeps its own held item';
export const unlocked = true;

const NINJASK = 302, SHEDINJA = K.SPECIES_SHEDINJA ?? 303, EXPLOSION = 153, POTION = 13;
const NAME = { [NINJASK]: 'Ninjask', [SHEDINJA]: 'Shedinja' };

const state = async (e) => JSON.parse(await e.lua(`local c = coop.client.challenge
  local mon = require("lib.mon")
  local party = {}
  for _, p in ipairs(c:_party() or {}) do
    local raw = c.mem.readRange(p.a, require("lib.pair").MON_BYTES)
    party[#party + 1] = { sp = mon.species(raw), item = mon.item(raw), marked = p.marked and true or false, hp = p.hp, id = raw:sub(1, 8):byte(1) }
  end
  return require("lib.json").encode({ party = party, fallen = c:fallen_count(), lives = c.lives or -1 })`));
const fmt = (s) => `${s.party.map((m) => `${NAME[m.sp] ?? m.sp}${m.marked ? ' marked' : ''} hp${m.hp} item${m.item}`).join(', ')}; fallen ${s.fallen}, lives ${s.lives}`;

// (level 10: a Pokémon of another trainer above it may disobey without badges; 1800 is what level 10 needs, less would hang the EXP bar)
// A walks into the grass and uses its first move until it is back in the world; true when a battle was fought to its end
async function battle(d) {
  if ((await encounter(d, d.A)) < 0) return false;
  for (let i = 0; i < 400; i++) {
    if (i > 5 && (await inOverworld(d.A))) { await d.step(200); return true; }
    await d.A.keys(KEY.A); await d.step(4); await d.A.keys(0); await d.step(20);
  }
  return false;
}

export default async function (t, states) {
  for (const [front, back] of [[SHEDINJA, NINJASK], [NINJASK, SHEDINJA]]) {
    const who = `${NAME[front]} in front`;
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      const { A } = d;
      const give = async (move, item) => {
        for (const [slot, sp] of [front, back].entries()) {
          await givePokemon(A, strong(sp, [[slot ? TACKLE : move, 35]], { slot, count: 2, item: item[slot], level: 10, exp: 1800, ...(sp === SHEDINJA ? { hp: 1 } : {}) }));
          for (const at of [0, 4]) await A.w32(PLAYER_PARTY + slot * MON.bytes + at, 24); // one personality, one trainer id
        }
      };
      await give(TACKLE, [0, POTION]);
      await givePokemon(d.B, strong(PLACE.pair?.strong?.species ?? 1, [[TACKLE, 35]]));
      await route101Done(A); await route101Done(d.B);
      await warpVia(A, PLACE.grass.group, PLACE.grass.map, PLACE.grass.x, PLACE.grass.y, { adv: (n) => d.step(n) });
      await rule(d, 'held_restore', true);
      await d.step(120);
      const s0 = await state(A);
      t.check(`(${who}) setup: both in the party, the same 8 bytes, only the second holds an item`,
        s0.party.length === 2 && s0.party[0].sp === front && s0.party[1].sp === back && s0.party[0].id === s0.party[1].id
        && s0.party[0].item === 0 && s0.party[1].item === POTION, fmt(s0));
      const over1 = await battle(d), s1 = await state(A);
      t.check(`(${who}) after a battle the item is still one, on its own Pokémon`,
        over1 && s1.party.length === 2 && s1.party[0].item === 0 && s1.party[1].item === POTION, `fought ${over1}; ${fmt(s1)}`);
      await rule(d, 'permadeath', true);
      await rule(d, 'lives', 3);
      await give(EXPLOSION, [0, 0]);
      await d.step(300);
      const s2 = await state(A);
      const over2 = await battle(d);
      await d.step(600);
      const s3 = await state(A);
      const kept = s3.party.filter((m) => !m.marked), fell = s3.party.filter((m) => m.marked);
      t.check(`(${who}) it faints with Explosion: it alone is fallen and the other one stays alive in the party`,
        over2 && kept.length === 1 && kept[0].sp === back && kept[0].hp > 0
        && (PLACE.pc ? fell.length === 1 && fell[0].sp === front && fell[0].hp === 0 : fell.length === 0), `fought ${over2}; before ${fmt(s2)}; after ${fmt(s3)}`);
      t.check(`(${who}) one life less, not two`, s2.lives === 3 && s3.lives === 2 && s3.fallen === 1, `${s2.lives} -> ${s3.lives}, fallen ${s3.fallen}`);
    } finally { await d.close(); }
  }
}
