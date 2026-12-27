// SPDX-License-Identifier: GPL-3.0-or-later

// trio-loss-drop: the lost trainer battle of trio-reserve-trainer-battle (2) (A and B fight with weak Pokémon and C's two) and the network
// of one of the three goes away in the frame A's battle is decided, for some 10 s after the fighters are back: (1) the reserve's, (2) the
// other fighter's, (3) that of the game that runs the battle.
// Pass = once together again each has its two Pokémon, able to fight, and the trainer is undefeated in the three. (1) The loss stands: the
// three at their healing point, healed, each has paid once, free. (2)(3) A fighter lost in that frame cancels the battle for the three
// (outcome 4, ran): nobody has paid and they stand where they fought, where the trainer challenges the three again. Single sections: COOP_TLD=1,2,3
import { A as SYM, pos, posStr, flag, inOverworld, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { KEY } from '../lib/emu.mjs';
import { PLACE } from '../lib/addr.mjs';
import { start, toBattle, fight, reserveAnswers, printing, lossMoney, lendState, hasPick, money, hp, synced, running, WEAK, MONEY0 } from './trio-reserve-trainer-battle.mjs';

export const unlocked = true;
export const title = 'trio: a connection that dies as the three lose a battle: each pays and is healed once or the battle is cancelled for the three, and nobody loses a Pokémon';

const T = PLACE.trainer;

async function run(t, states, n, who) {
  const d = await start(states, WEAK);
  try {
    const { A, B, C } = d, lost = d[who];
    const began = await toBattle(t, d, n);
    const plain = d.step.bind(d);
    let cut = false;
    d.step = async (k) => { for (let i = 0; i < k; i++) { await plain(1); if (!cut && (await A.r8(SYM.gBattleOutcome)) !== 0) { cut = true; d.net.down(lost); } } };
    await A.w8(SYM.gBattleOutcome, 0);
    const back = await fight(d, [A, B], 1500, () => reserveAnswers(C), 1);
    d.step = plain;
    t.check(`(${n}) ${who}'s network goes away as the battle is lost and the fighters come back`, began >= 0 && cut && back, `cut ${cut}, back ${back}, outcome ${await A.r8(SYM.gBattleOutcome)}`);
    await d.step(600);
    d.net.up(lost);
    const there = await d.until(() => synced(d.all), { max: 4500 });
    await d.until(async () => (await lendState(C)) === 'nil' && (await inOverworld(C)), { max: 1200 });
    const cancelled = (await A.r8(SYM.gBattleOutcome)) === 4, card = async () => (await Promise.all(d.all.map(hasPick))).every(Boolean);
    let free = false;
    for (let i = 0; i < 250 && !free && !(await card()); i++) {
      free = true;
      for (const [k, e] of d.all.entries()) {
        if (!(await inOverworld(e)) || (await e.r8(SYM.sLockFieldControls)) !== 0 || (await printing(e)) || (await running(e))) { free = false; await e.press(i % 2 ? KEY.B : KEY.A, 4, 4); }
      }
      await d.step(20);
    }
    await d.step(120);
    const again = await card(), on = who === 'C';
    t.check(`(${n}) the three are together, ${on ? 'free' : 'and the trainer challenges the three again (or they are free)'}`, there >= 0 && (free || (!on && again)),
      `together ${there}; free ${free}, card ${again}; lend ${await lendState(C)}; locks ${await Promise.all(d.all.map((e) => e.r8(SYM.sLockFieldControls)))}`);
    const at = await Promise.all(d.all.map(pos)), sizes = await Promise.all(d.all.map((e) => e.r8(PLAYER_PARTY_COUNT)));
    const hps = await Promise.all(d.all.map(async (e) => [await hp(e, 0), await hp(e, 1)]));
    const away = at.every((p) => p.group !== T.group || p.map !== T.map), here = at.every((p) => p.group === T.group && p.map === T.map);
    t.check(`(${n}) each has its two Pokémon, healed, ${on ? 'off the route' : 'where they fought'}`, sizes.every((x) => x === 2) && hps.flat().every(([h, m]) => h === m && h > 0)
      && (on ? away : here && cancelled), `cancelled ${cancelled}; sizes ${sizes}; hp ${hps.map((x) => x.map((y) => y.join('/')).join(' ')).join(' | ')}; ${at.map(posStr).join(' ')}`);
    const ms = await Promise.all(d.all.map(money)), due = on ? lossMoney(MONEY0) : MONEY0;
    t.check(`(${n}) ${on ? 'each paid once' : 'nobody paid'}: ${MONEY0} -> ${due}`, ms.every((m) => m === due), `A | B | C ${ms.join(' | ')}`);
    t.check(`(${n}) the trainer is undefeated in the three`, (await Promise.all(d.all.map((e) => flag(e, T.flag)))).every((x) => x === 0));
  } finally { await d.close(); }
}

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const want = (n) => !process.env.COOP_TLD || process.env.COOP_TLD.split(',').includes(String(n));
  for (const [i, who] of ['C', 'B', 'A'].entries()) if (want(i + 1)) await run(t, states, i + 1, who);
}
