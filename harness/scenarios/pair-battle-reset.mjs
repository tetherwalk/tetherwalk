// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-reset: a player resets in the middle of a pair battle. Both save together; B's Pokémon is then hurt (what the
// battle copies as "before" is not what the save holds), A walks into the route pair's sight, and at the first turn B resets
// and picks CONTINUE. B's game keeps the party and money of its save (nothing of the dropped battle is written into it), and
// A's battle is cancelled.
// Invented memory setup (it does not exist in the game): one level-50 Pokémon per player (givePokemon).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, MON, givePokemon, PLAYER_PARTY, inOverworld } from '../lib/game.mjs';
import { sym, PLACE } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { msgRe } from '../lib/msg.mjs';
import { synced, lua, saveFromMenu } from './joint-save.mjs';
import { continueGame } from './reset-without-saving.mjs';

export const title = 'a reset in the middle of a pair battle: the loaded game keeps its save, the partner\'s battle is cancelled';

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const { B } = d;
    if (PLACE.pair.sight) { await teleport(d, d.B, ...PLACE.pair.sight.b); await teleport(d, d.A, ...PLACE.pair.sight.at); }
    const species = PLACE.gym?.species ?? [277, 280, 283];
    const mon = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]], ...PLACE.pair.strong, count: 1, slot: 0 };
    await givePokemon(d.A, { ...mon, species: species[0] });
    await givePokemon(B, { ...mon, species: species[2] });
    await d.until(() => synced(d), { max: 600 });
    const hp = () => B.r16(PLAYER_PARTY + MON.hp);
    const money = () => lua(B, 'coop.client.save:money()').then(Number);
    const pair = (e) => lua(e, 'coop.client.pair.state');
    const hp0 = await hp(), m0 = await money();
    const saved = await saveFromMenu(d, B);
    t.check('joint save before the battle', saved.frames >= 0 && hp0 > 50, `${saved.frames} frames; HP ${hp0}, money ${m0}`);
    await d.step(120);

    await B.w16(PLAYER_PARTY + MON.hp, 50);
    for (const [dir, n] of PLACE.pair.sight?.walk ?? PLACE.trainer.sight) await d.walk(d.A, dir, n);
    for (let i = 0; i < 60 && (await pair(d.A)) !== 'battle'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    const turn = sym('HandleTurnActionSelectionState'), main = sym('gBattleMainFunc');
    const at = await d.until(async () => ((await d.A.r32(main)) & ~1) === turn, { max: 3600 });
    await d.step(60);
    t.check('both in the pair battle, at the first turn', at >= 0 && (await pair(B)) === 'battle', `${at} frames; A ${await pair(d.A)}, B ${await pair(B)}`);

    const fromReset = B.logs.length;
    await B.reset();
    const on = await continueGame(d, B);
    await d.step(600);
    t.check('B resets and picks CONTINUE: in the world, no pair battle left', on >= 0 && (await pair(B)) === 'nil', `${on} frames; B ${await pair(B)}`);
    t.check('B has the party of its save, not the one copied before the battle', (await hp()) === hp0, `HP ${await hp()} (saved ${hp0}, 50 when the battle began)`);
    t.check('B is not told its partner chose CONTINUE: B picked it', !B.hasLog(msgRe('note.cont_same'), fromReset),
      B.logs.slice(fromReset).filter((l) => msgRe('note.cont_same').test(l)).join(' | ') || 'not told');
    t.check('and its save\'s money', (await money()) === m0, `money ${await money()} (saved ${m0})`);
    for (let i = 0; i < 200 && !(await inOverworld(d.A)); i++) { await d.A.press(KEY.A, 4, 4); await d.step(20); }
    await d.step(300);
    t.check('A\'s battle is cancelled: back in the world, no pair battle', (await inOverworld(d.A)) && (await pair(d.A)) === 'nil', `A ${await pair(d.A)}; ${await d.diag()}`);
  } finally { await d.close(); }
}
