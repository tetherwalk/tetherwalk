// SPDX-License-Identifier: GPL-3.0-or-later

// pc-withdraw-fallen: permadeath against the game's own PC. In a Pokémon Center the player takes Pokémon out of the box through
// the real Pokémon Storage System menus: (1) a fallen one (boxed by the rule) comes out in the menu and
// goes back to the box of the fallen as soon as the player is free, and the party keeps the living ones; (2) a living one stored
// there comes out the same way and stays.
// Invented memory setup: three Pokémon given to A (distinct identities), the fainting is HP 0 written into the party, the living
// one of (2) is moved into a box by copying its record, and the PC's open box is set to the box that holds the one wanted.
import { Duo } from '../lib/duo.mjs';
import { A, MON, givePokemon, PLAYER_PARTY, inOverworld } from '../lib/game.mjs';
import { KEY } from '../lib/emu.mjs';
import { teleport } from '../lib/story-case.mjs';
import { strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { rule } from './soul-link-pair-catch.mjs';
import { PLACE, SPECIES, FAMILY, REC } from '../lib/addr.mjs';

export const title = 'permadeath and the real PC: a fallen Pokémon taken out through the menus goes back, a living one stays';
export const unlocked = true;
export const skip = () => (!PLACE.nurse ? 'no Pokémon Center place in the bench for this game'
  : REC.id === 'rr41' ? 'Radical Red keeps the fallen in the party, marked (permadeath-packed-pc): its boxes are not written' : undefined);

const FR = FAMILY === 'frlg';
const SP = FR ? [1, 4, 7] : [SPECIES.TREECKO, SPECIES.TORCHIC, SPECIES.MUDKIP];
const PCX = FR ? 11 : 10; // the PC of a Center's ground floor, used from the tile below
const SHOTS = process.env.COOP_SHOTS;

// [box, slot, species] of every stored Pokémon
const stored = async (e) => JSON.parse(await e.lua(`local m = coop.client.env.mem; local mon = require("lib.mon"); local C = require("lib.challenge")
  local base = m.read32(C.STORAGE_PTR); local out = {}
  for b = 0, C.BOXES - 1 do for s = 0, C.SLOTS - 1 do
    local a = base + 4 + (b * C.SLOTS + s) * C.BOX_MON
    if mon.has_at(m, a) then out[#out + 1] = { b, s, mon.species(m.readRange(a, C.BOX_MON)) } end
  end end
  return require("lib.json").encode(out)`));
const partyOf = async (e) => JSON.parse(await e.lua(`local m = coop.client.env.mem; local mon = require("lib.mon"); local S = require("data.symbols").addr
  local out = {}
  local n = require("lib.pair").MON_BYTES  -- by slot, not by the count: the game recounts only as the box screen closes
  for i = 0, 5 do if mon.has_at(m, S.gPlayerParty + i * n) then out[#out + 1] = mon.species(m.readRange(S.gPlayerParty + i * n, n)) end end
  return require("lib.json").encode(out)`));
const identity = async (e, slot, n) => { const a = PLAYER_PARTY + slot * MON.bytes; await e.w32(a, 24 * n); await e.w32(a + 4, 24 * n); };

// The party's second Pokémon moved into the first box's first slot: its box record copied, the party left with one
const boxTheSecond = (d, e) => e.lua(`local m = coop.client.env.mem; local C = require("lib.challenge"); local S = require("data.symbols").addr
  local n = require("lib.pair").MON_BYTES; local from = S.gPlayerParty + n; local to = m.read32(C.STORAGE_PTR) + 4
  for i = 0, C.BOX_MON - 1 do m.write8(to + i, m.read8(from + i)) end
  for i = 0, n - 1 do m.write8(from + i, 0) end
  m.write8(S.gPlayerPartyCount, 1) return ''`);

const press = async (d, e, key, after = 45) => { await e.keys(key); await d.step(6); await e.keys(0); await d.step(after); };

// Open the PC, take the Pokémon in `box`, slot 0, out through WITHDRAW, and leave. `inside` is the party as the menu left it
async function withdraw(d, e, box, wanted, tag) {
  const n = PLACE.nurse, ptr = Number(await e.lua('return tostring(require("lib.challenge").STORAGE_PTR)'));
  await teleport(d, e, n.group, n.map, PCX, 2);
  await press(d, e, KEY.UP, 24);
  await e.w8(await e.r32(ptr), box); // the box the storage system opens on (read after the warp: Emerald moves it)
  const shot = async (s) => { if (SHOTS) await e.shot(`${SHOTS}/${tag}-${s}.png`); };
  await press(d, e, KEY.A, 90);          // the PC: "booted up"
  await press(d, e, KEY.A, 90);          // the list of PCs
  await shot('list');
  await press(d, e, KEY.A, 90);          // the Pokémon Storage System (the first row)
  await press(d, e, KEY.A, 90);          // "accessed"
  await press(d, e, KEY.A, 90);          // "Pokémon Storage System opened"
  await shot('menu');
  await press(d, e, KEY.A, 90);          // the storage menu
  await shot('storage');
  await press(d, e, KEY.A, 240);         // WITHDRAW POKéMON (the first row): the box screen
  await shot('box');
  await press(d, e, KEY.A, 60);          // the Pokémon under the cursor: its menu
  await shot('mon');
  await press(d, e, KEY.A, 150);         // (its menu finishes drawing)
  await shot('out');
  // WITHDRAW is the first row of that menu. One more A on FireRed/LeafGreen, whose PC has a message more: A until it is taken
  // (in the emptied box another A does nothing)
  for (let i = 0; i < 3 && !(await partyOf(e)).includes(wanted); i++) await press(d, e, KEY.A, 180);
  await shot('taken');
  const inside = await partyOf(e);        // the party while the box screen is still open
  // leave: B in the box asks "Continue BOX operations?" (NO is the second row), then B closes each menu
  await press(d, e, KEY.B, 90);
  await press(d, e, KEY.DOWN, 24);
  await press(d, e, KEY.A, 180);
  await shot('closed');
  for (let i = 0; i < 6 && ((await e.r8(A.sLockFieldControls)) !== 0 || !(await inOverworld(e))); i++) {
    await press(d, e, KEY.B, 90);
    await shot(`leave${i}`);
  }
  return { free: (await e.r8(A.sLockFieldControls)) === 0 && (await inOverworld(e)), inside };
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const e = d.A;
    await rule(d, 'permadeath', true);
    for (let i = 0; i < 3; i++) await givePokemon(e, strong(SP[i], [[GROWL, 40], [TACKLE, 35]], { slot: i, count: 3 }));
    for (let i = 0; i < 3; i++) await identity(e, i, i + 2);
    await givePokemon(d.B, strong(SP[0], [[GROWL, 40]]));
    await d.step(300);
    await e.w16(PLAYER_PARTY + 2 * MON.bytes + MON.hp, 0); // the third falls: the rule boxes it
    await d.until(async () => (await partyOf(e)).length === 2, { max: 3600 });
    const fallen = (await stored(e)).find((s) => s[2] === SP[2]);
    t.check('setup: the fallen Pokémon is in a box, two living in the party', fallen && String(await partyOf(e)) === String([SP[0], SP[1]]),
      `party ${await partyOf(e)}, stored ${JSON.stringify(await stored(e))}`);

    const { free, inside } = await withdraw(d, e, fallen[0], SP[2], 'fallen');
    t.check('setup: the menus really took the fallen Pokémon into the party', inside.includes(SP[2]), `party inside the PC ${inside}`);
    await d.until(async () => (await partyOf(e)).length === 2, { max: 3600 });
    await d.step(300);
    t.check('(1) a fallen Pokémon taken out through the PC\'s WITHDRAW goes back to its box, and the living stay',
      free && String(await partyOf(e)) === String([SP[0], SP[1]]) && (await stored(e)).some((s) => s[2] === SP[2]),
      `free ${free}; party ${await partyOf(e)}; stored ${JSON.stringify(await stored(e))}`);

    await boxTheSecond(d, e);             // the second, alive, moved to the first box
    const living = await withdraw(d, e, 0, SP[1], 'living');
    await d.step(600);
    t.check('(2) a living Pokémon taken out the same way stays in the party, and the fallen one stays in its box',
      living.free && String(await partyOf(e)) === String([SP[0], SP[1]]) && (await stored(e)).map((s) => s[2]).join() === String(SP[2]),
      `free ${living.free}; inside the PC ${living.inside}; party ${await partyOf(e)}; stored ${JSON.stringify(await stored(e))}`);
    const errs = [...d.A.logs, ...d.B.logs].filter((l) => /stack traceback|Lua error/i.test(l));
    t.check('no script error', errs.length === 0, errs.slice(0, 3).join(' | '));
  } finally { await d.close(); }
}
