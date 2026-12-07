// SPDX-License-Identifier: GPL-3.0-or-later

// convenience-features: Convenience, which never flags the save. (1) Heal the party anywhere, with a cooldown (a second heal during it is
// refused); (2) infinite Repel: on Route 101 an encounter comes within a few legs without it and none comes with it; (3) the PC
// from anywhere: the native Pokémon storage and the item storage open on the field and give the controls back when closed.
// Rare Candies up to the level cap are pending: there is no level cap setting yet.
// Invented memory setup (it does not exist in the game): a level 20 Pokémon given through memory (as in patch-memory-only), the settings written
// into the live rules through Coop:set_rule.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, MON, pos, posStr, givePokemon, warpVia, walkIntoBattle, runFromBattle, varGet, setVar, PLAYER_PARTY, inOverworld } from '../lib/game.mjs';
import { K, PLACE } from '../lib/addr.mjs';
import { lua, tap, free } from './joint-save.mjs';
import { route101Done } from './wild-pair-battle.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'convenience: heal anywhere with cooldown, infinite Repel, PC from anywhere (the save is never flagged)';
export const unlocked = true;

const REPEL_VAR = K.VAR_REPEL_STEP_COUNT - 0x4000; // VAR_REPEL_STEP_COUNT (Emerald 0x4021, FireRed 0x4020), from the ROM's symbols
const CHEAT_VAR = K.VAR_COOP_CHEAT ? K.VAR_COOP_CHEAT - 0x4000 : null; // VAR_COOP_CHEAT (0x40F7 on Emerald, per ROM: modVars); null where cheat mode is off
const cheatVar = async (e) => (CHEAT_VAR === null ? 0 : varGet(e, CHEAT_VAR));

const hp = (e) => e.r16(PLAYER_PARTY + MON.hp);
// The native PC screen is up while our script waits for it (waitstate: status 1) with the controls locked; it is closed when the
// script has ended (status 2: shut down, the screen handed the controls back through ScriptContext_Enable)
const screenUp = async (e) => (await e.r8(A.sGlobalScriptContextStatus)) === 1 && (await e.r8(A.sLockFieldControls)) === 1;
const scriptEnded = async (e) => (await e.r8(A.sGlobalScriptContextStatus)) === 2;

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(60);
    await givePokemon(d.A, { level: 20, exp: 8000, hp: 60, stat: 40 });
    await route101Done(d.A); await route101Done(d.B); // Route 101's opening scene would hold A (story lock-step)
    await warpVia(d.A, PLACE.grass.group, PLACE.grass.map, PLACE.grass.x, PLACE.grass.y, { adv: (n) => d.step(n) }); // next to the grass
    await d.step(60);

    // ---- (1) heal anywhere, with a cooldown
    await d.A.w16(PLAYER_PARTY + MON.hp, 3);
    const off = await lua(d.A, 'select(2, coop.client:heal_party())');
    await d.step(10);
    t.check('(1) the setting off: no heal', off === 'off' && (await hp(d.A)) === 3, `answer "${off}", HP ${await hp(d.A)}`);
    await d.A.lua('coop.client:set_rule("conv_heal", true); coop.client:set_rule("conv_heal_cooldown", 5)');
    const ok1 = await lua(d.A, 'coop.client:heal_party()');
    await d.until(async () => (await hp(d.A)) === 60, { max: 120 });
    t.check('(1) on: the party is healed where it stands', ok1 === 'true' && (await hp(d.A)) === 60, `HP ${await hp(d.A)}, answer ${ok1}`);
    await d.A.w16(PLAYER_PARTY + MON.hp, 3);
    const again = await lua(d.A, 'coop.client:heal_party()');
    const why = await lua(d.A, 'select(2, coop.client:heal_party())');
    await d.step(60);
    t.check('(1) a second heal during the cooldown is refused', again === 'false' && why === 'cooldown' && (await hp(d.A)) === 3, `answer ${again}/${why}, HP ${await hp(d.A)}`);
    await d.step(5 * 60);
    const ok2 = await lua(d.A, 'coop.client:heal_party()');
    await d.until(async () => (await hp(d.A)) === 60, { max: 120 });
    t.check('(1) after the cooldown it heals again', ok2 === 'true' && (await hp(d.A)) === 60, `HP ${await hp(d.A)}, answer ${ok2}`);

    // ---- (1b) the Menu entry (Coop:convenience_act, what the portal's Heal button calls): the same heal, with the player's notices
    await d.A.w16(PLAYER_PARTY + MON.hp, 3);
    const mark = d.A.logs.length;
    const cool = await lua(d.A, 'coop.client:convenience_act("heal")'); // the cooldown the heal above just started is still running
    await d.step(30);
    t.check('(1b) the Menu entry during the cooldown: refused, and the notice says how long', cool === 'false' && (await hp(d.A)) === 3 && d.A.hasLog(msgRe('note.heal_wait'), mark),
      `answer ${cool}, HP ${await hp(d.A)}, notice ${d.A.hasLog(msgRe('note.heal_wait'), mark)}`);
    await d.step(5 * 60);
    const mark2 = d.A.logs.length;
    const ok3 = await lua(d.A, 'coop.client:convenience_act("heal")');
    await d.until(async () => (await hp(d.A)) === 60, { max: 120 });
    await d.step(30);
    t.check('(1b) the Menu entry after it: the party is healed and the player is told', ok3 === 'true' && (await hp(d.A)) === 60 && d.A.hasLog(msgRe('note.heal_done'), mark2),
      `answer ${ok3}, HP ${await hp(d.A)}, notice ${d.A.hasLog(msgRe('note.heal_done'), mark2)}`);
    await d.A.lua('coop.client:set_rule("conv_heal", false)');
    const mark3 = d.A.logs.length;
    const offAct = await lua(d.A, 'coop.client:convenience_act("heal")');
    await d.step(20);
    t.check('(1b) the Menu entry with the setting off: nothing happens and the player is told', offAct === 'false' && d.A.hasLog(msgRe('note.conv_off'), mark3), `answer ${offAct}`);
    await d.A.lua('coop.client:set_rule("conv_heal", true)');

    // ---- (2) infinite Repel: the baseline comes first (an encounter must come without it)
    const base = await walkIntoBattle(d.A, { maxLegs: 60 });
    if (base) await runFromBattle(d.A);
    await d.step(60);
    t.check(`(2) without Repel an encounter comes on ${PLACE.grass.name}`, base, `battle ${base}`);
    await d.A.lua('coop.client:set_rule("conv_repel", true)');
    await setVar(d.A, REPEL_VAR, 5);
    await d.step(10);
    const v1 = await varGet(d.A, REPEL_VAR);
    const fight = await walkIntoBattle(d.A, { maxLegs: 40 });
    if (fight) await runFromBattle(d.A);
    const v2 = await varGet(d.A, REPEL_VAR);
    t.check('(2) with infinite Repel the counter is kept up and 160 steps in the grass bring no encounter', !fight && v1 >= 100 && v2 >= 100,
      `counter 5 -> ${v1} -> ${v2}; battle ${fight}`);

    // ---- (3) PC from anywhere
    const at = await pos(d.A);
    const off2 = await lua(d.A, 'select(2, coop.client:open_pc(false))');
    t.check('(3) the setting off: no PC', off2 === 'off', off2);
    await d.A.lua('coop.client:set_rule("conv_pc", true)');
    for (const [items, label] of [[false, 'Pokémon storage'], [true, 'item storage']]) {
      const ask = await lua(d.A, `coop.client:open_pc(${items})`);
      const up = await d.until(() => screenUp(d.A), { max: 600 });
      await tap(d, d.A, KEY.LEFT, 20, 20); // the controls are locked: the avatar does not move
      const moved = await pos(d.A);
      t.check(`(3) ${label}: the native screen opens on the field and the avatar is held`, ask === 'true' && up >= 0 && moved.x === at.x && moved.y === at.y && !(await free(d.A)) && !(await scriptEnded(d.A)),
        `asked ${ask}, screen up after ${up} frames; ${posStr(moved)}`);
      let back = -1;
      for (let i = 0; i < 12 && back < 0; i++) {
        await tap(d, d.A, KEY.B, 4, 40);
        if (await free(d.A)) back = i;
      }
      await d.step(30);
      t.check(`(3) ${label}: closing it gives the controls back`, back >= 0 && (await free(d.A)) && (await scriptEnded(d.A)), `free after ${back} presses of B`);
    }
    // the Menu entry (Coop:convenience_act "pc") opens the same screen
    const askMenu = await lua(d.A, 'coop.client:convenience_act("pc")');
    const upMenu = await d.until(() => screenUp(d.A), { max: 600 });
    let backMenu = -1;
    for (let i = 0; i < 12 && backMenu < 0; i++) { await tap(d, d.A, KEY.B, 4, 40); if (await free(d.A)) backMenu = i; }
    await d.step(30);
    t.check('(3) the Menu entry opens the Pokémon storage and closing it gives the controls back', askMenu === 'true' && upMenu >= 0 && backMenu >= 0 && (await scriptEnded(d.A)),
      `asked ${askMenu}, screen up after ${upMenu} frames, free after ${backMenu} presses`);
    let after = await d.walk(d.A, 'LEFT', 1);
    if (after.x === at.x && after.y === at.y) after = await d.walk(d.A, 'RIGHT', 1); // the tile to the left can be a wall (FireRed's Route 1)
    t.check('(3) and the player walks again', after.x !== at.x || after.y !== at.y, `${posStr(at)} -> ${posStr(after)}`);

    // ---- none of this flags the save
    t.check('none of it flagged the save (the cheat variable is 0 in both games)', (await cheatVar(d.A)) === 0 && (await cheatVar(d.B)) === 0,
      `A ${await cheatVar(d.A)}, B ${await cheatVar(d.B)}; in the overworld ${await inOverworld(d.A)}`);
    t.note('Rare Candies up to the level cap: pending, there is no level cap setting yet');
  } finally { await d.close(); }
}
