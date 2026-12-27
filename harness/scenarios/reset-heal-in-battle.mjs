// SPDX-License-Identifier: GPL-3.0-or-later

// reset-heal-in-battle: A asks for "heal the party" while in a battle (it waits until A is free), resets without saving and picks
// CONTINUE: the loaded party is not healed.
// Invented memory setup (it does not exist in the game): A's Pokémon is built by the bench with 3 HP and saved before joining, and
// the wild battle runs from a script in free RAM. B has no Pokémon and takes no part.
// It does not tell the Lua before Extras:forget_orders apart: seen on Emerald, that one spends the order before the save is loaded.
import { inOverworld, givePokemon, partyMon } from '../lib/game.mjs';
import { writeScene, startScene, SCENE_AT } from './screen-sync-shared-scene.mjs';
import { cases, savedPair, softReset, reload, playOn, STRONG, WILD } from './reset-partner-waits.mjs';

export const title = 'a heal asked for in a battle does not reach the game loaded after a reset';
export const unlocked = true;

const HP = 3;

export default async function (t, states) {
  await cases(t, [['heal', async (keep) => {
    const d = keep(await savedPair(states, (x) => givePokemon(x.A, { ...STRONG, hp: HP })));
    await d.A.lua('coop.client:set_rule("conv_heal", true); coop.client:set_rule("conv_heal_cooldown", 5)');
    await d.step(60);
    await writeScene(d.A);
    for (let i = 0; i < WILD.length; i++) await d.A.w8(SCENE_AT + i, WILD[i]);
    await startScene(d.A, false);
    const battle = await d.until(async () => !(await inOverworld(d.A)), { max: 600 });
    await d.step(600);
    const asked = await d.A.lua('return tostring((coop.client:heal_party()))');
    await d.step(120);
    t.check('A asks for a heal in battle: accepted, not applied yet (precondition)',
      battle >= 0 && asked === 'true' && !(await inOverworld(d.A)) && (await partyMon(d.A, 0)).hp === HP, `asked ${asked}, HP ${(await partyMon(d.A, 0)).hp}`);
    await softReset(d, d.A);
    t.check('A picks CONTINUE', await reload(d, d.A));
    await d.step(900);
    const hp = (await partyMon(d.A, 0)).hp;
    t.check('the loaded party keeps its 3 HP', hp === HP, `HP ${hp}`);
    await playOn(t, d, 'heal');
    return d;
  }]]);
}
