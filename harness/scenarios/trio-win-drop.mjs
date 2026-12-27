// SPDX-License-Identifier: GPL-3.0-or-later

// trio-win-drop: the won trainer battle of trio-reserve-trainer-battle (1) (A and B fight, C lent its two) and the network of one of the
// three goes away for some 10 s, in the frame A's battle is decided (1-3: the reserve's, the other fighter's, that of the game that runs the
// battle) or in the frame A is back in the field (4-6, the same three).
// Pass = once together again the three agree: the trainer beaten in all of them and each paid once, or in none of them and nobody paid; each
// has its two Pokémon (the reserve's as they were), and they are free, or challenged again. Single sections: COOP_TWD=1,2,3,4,5,6
import { A as SYM, posStr, pos, flag, inOverworld, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { KEY } from '../lib/emu.mjs';
import { PLACE } from '../lib/addr.mjs';
import { luaErrors } from '../lib/invariants.mjs';
import { start, toBattle, fight, printing, lendState, hasPick, money, synced, running, party, sameParty, STRONG, MONEY0 } from './trio-reserve-trainer-battle.mjs';

export const title = 'trio: a connection that dies as the three win a battle: the trainer is beaten and paid once in the three, or in none, and nobody loses a Pokémon';
export const unlocked = true;

const T = PLACE.trainer;

async function run(t, states, n, who, field) {
  const d = await start(states, STRONG);
  try {
    const { A, B, C } = d, lost = d[who], from = d.all.map((e) => e.logs.length), own = await party(C);
    const began = await toBattle(t, d, n);
    const plain = d.step.bind(d);
    let decided = false, cut = false;
    d.step = async (k) => {
      for (let i = 0; i < k; i++) {
        await plain(1);
        if (!decided && (await A.r8(SYM.gBattleOutcome)) !== 0) decided = true;
        if (decided && !cut && (!field || (await inOverworld(A)))) { cut = true; d.net.down(lost); }
      }
    };
    await A.w8(SYM.gBattleOutcome, 0);
    const back = await fight(d, [A, B]);
    d.step = plain;
    t.check(`(${n}) ${who}'s network goes away as ${field ? 'A comes back from the won battle' : 'the battle is won'}`, began >= 0 && cut && back, `cut ${cut}, back ${back}, outcome ${await A.r8(SYM.gBattleOutcome)}`);
    await d.step(600);
    d.net.up(lost);
    const there = await d.until(() => synced(d.all), { max: 4500 });
    await d.until(async () => (await lendState(C)) === 'nil' && (await inOverworld(C)), { max: 1200 });
    const card = async () => (await Promise.all(d.all.map(hasPick))).every(Boolean);
    let free = false;
    for (let i = 0; i < 250 && !free && !(await card()); i++) {
      free = true;
      for (const e of d.all) {
        if (!(await inOverworld(e)) || (await e.r8(SYM.sLockFieldControls)) !== 0 || (await printing(e)) || (await running(e))) { free = false; await e.press(i % 2 ? KEY.B : KEY.A, 4, 4); }
      }
      await d.step(20);
    }
    await d.step(120);
    const beaten = await Promise.all(d.all.map((e) => flag(e, T.flag))), ms = await Promise.all(d.all.map(money)), again = await card();
    const won = beaten.every((x) => x === 1), none = beaten.every((x) => x === 0), where = (await Promise.all(d.all.map(pos))).map(posStr).join(' ');
    t.check(`(${n}) the three are together and ${won ? 'free' : 'free, or challenged again'}`, there >= 0 && (free || (none && again)),
      `together ${there}; free ${free}, card ${again}; lend ${await lendState(C)}; ${where}`);
    t.check(`(${n}) the trainer is beaten and paid once in the three, or in none`, (won && ms.every((m) => m > MONEY0) && Math.max(...ms) - Math.min(...ms) <= 2) || (none && ms.every((m) => m === MONEY0)),
      `beaten ${beaten}; money ${MONEY0} -> ${ms}`);
    const sizes = await Promise.all(d.all.map((e) => e.r8(PLAYER_PARTY_COUNT)));
    t.check(`(${n}) each has its two Pokémon, the reserve's as they were`, sizes.every((x) => x === 2) && sameParty(own, await party(C)), `sizes ${sizes}`);
    const errs = d.all.flatMap((e, i) => luaErrors(e, from[i]));
    t.check(`(${n}) no Lua error`, errs.length === 0, errs[0] ?? '');
    t.note(d.all.map((e, i) => `${e.name}: ${[...new Set(e.logs.slice(from[i]).filter((l) => /pair|lost|cancel|prize|beaten|lend|reserve|battle/i.test(l) && !/^(@@|__EVAL)/.test(l)))].slice(-9).join(' | ')}`).join('\n').slice(0, 2400));
  } finally { await d.close(); }
}

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const want = (n) => !process.env.COOP_TWD || process.env.COOP_TWD.split(',').includes(String(n));
  for (let n = 1; n <= 6; n++) if (want(n)) await run(t, states, n, ['C', 'B', 'A'][(n - 1) % 3], n > 3);
}
