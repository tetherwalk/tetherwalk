// SPDX-License-Identifier: GPL-3.0-or-later

// trio-trade-first-save: in a trio, two players trade before any joint save exists. The trade is final only after all three games
// have saved together (and once more after it): the third game, which takes no part in the trade and stands beside them, answers
// its save questions, and the trade ends with both Pokémon exchanged, the three on joint save 2 and everybody free.
// Invented memory setup (it does not exist in the game): the two traders side by side in the trade house, two Pokémon each built
// by the bench, the second with another trainer id; the third game one tile above the first.
import { Emu, LUA_MAIN, KEY } from '../lib/emu.mjs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { warpVia, pos, posStr, inOverworld, A } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { lua, joint, free } from './joint-save.mjs';
import { step, UI, drive, talk, last, journals, setParty, readMon, otherTrainer, hexOf, SHINY, ZIG, FILLER } from './pair-trade.mjs';

export const title = 'trio: the pair\'s first trade, before any joint save: the third game saves too and the trade ends well';
export const unlocked = true;

const synced = async (es) => { for (const e of es) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };

export default async function (t, states) {
  const T = PLACE.trade;
  if (!T) { t.note('no trade place on this game'); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    d.C = await Emu.start({ name: 'C', scripts: [LUA_MAIN] });
    d.ports.set(d.C, await d.net.portFor(d.C));
    await d.C.load(states.littleroot);
    await checkpointsOn(d.C);
    // what Duo.start and the other trio scenarios set in the bench: no join cards, avatars may share a tile
    await d.C.lua('require("lib.partner").APART = false; require("lib.coop").FOURTH_CARD = false; return "ok"');
    const { A: X, B: Y, C: Z } = d;
    await setParty(X, [SHINY, FILLER(1)]);
    await setParty(Y, [ZIG, FILLER(2)]);
    await otherTrainer(Y);
    await X.lua(`coop.host("127.0.0.1", ${d.ports.get(X)}, 3)`);
    if ((await d.until(async () => (await lua(X, 'coop.client.room')) !== 'nil', { max: 300 })) < 0) throw new Error('A gets no trio room code');
    const code = await lua(X, 'coop.client.room');
    await Y.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(Y)})`);
    await d.step(60);
    await Z.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(Z)})`);
    const met = await d.until(() => synced(d.all), { max: 1200 });
    await warpVia(X, T.group, T.map, ...T.a, { adv: (n) => d.step(n) });
    await warpVia(Y, T.group, T.map, ...T.b, { adv: (n) => d.step(n) });
    // a trio that plays together must all be near each other for a trade (the gate counts every seat)
    await warpVia(Z, T.group, T.map, T.a[0], T.a[1] - 1, { adv: (n) => d.step(n) });
    await d.step(90);
    const before = await Promise.all(d.all.map(joint));
    t.check('the three in one trio room, the two traders side by side, no joint save yet', met >= 0 && before.every((n) => n === 0),
      `${met} frames; A ${posStr(await pos(X))} B ${posStr(await pos(Y))} C ${posStr(await pos(Z))}; joint ${before}`);

    const sent = [await readMon(X, 0), await readMon(Y, 0)];
    const from = Z.logs.length;
    const started = await talk(d);
    let said = -100, held = -1;
    const used = started ? await drive(d, new Map([[X, { menu: 0, party: [0], ask: [true] }], [Y, { ask: [true], party: [0] }]]), {
      each: async (f) => { // the third game: A on whatever its save shows
        const st = await step(Z);
        if (st && (st.ui === UI.SAY || st.ui === UI.ASK) && f - said >= 30) {
          said = f; if (held < 0) held = f;
          await Z.keys(KEY.A); await d.step(4); await Z.keys(0);
        }
      },
    }) : -1;
    await d.step(300);
    const got = [await readMon(X, 0), await readMon(Y, 0)];
    const nums = await Promise.all(d.all.map(joint));
    t.check('the trade ends in both traders\' games, each with the other\'s Pokémon', started && used >= 0 && got[0].pid === sent[1].pid && got[1].pid === sent[0].pid,
      `start ${started}, ${used} frames; A ${await last(X)}; B ${await last(Y)}; A holds ${hexOf(got[0])}; B holds ${hexOf(got[1])}`);
    t.check('the three games saved together, before it was final and after it (joint save 2 in each)', nums.every((n) => n === 2),
      `joint ${nums}; C's first box at frame ${held}; C: ${Z.logs.slice(from).filter((l) => /joint save|save asked|not saved|trade S/.test(l)).join(' | ')}`);
    const loose = [];
    for (const e of d.all) loose.push((await inOverworld(e)) && (await free(e)) && (await e.r8(A.sLockFieldControls)) === 0);
    t.check('all three end free and no trade journal stays open', loose.every(Boolean) && (await journals(X)) === (await journals(Y)) && /^0/.test(await journals(X)),
      `free ${loose}; journals A ${await journals(X)} B ${await journals(Y)}`);
  } finally { await d.close(); }
}
