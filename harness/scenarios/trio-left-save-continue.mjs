// SPDX-License-Identifier: GPL-3.0-or-later

// trio-left-save-continue: in a trio, A and B trade and the three save. Then A loads the checkpoint from before the trade for the three,
// and its player resets and picks CONTINUE: the battery save is still the one with the trade, of the game the three left. A Pokémon of
// that game next to the others' is there twice, and the other one nowhere: the three must end in one game, and the save that follows
// keeps each Pokémon in one game only.
// Then a chain: C's Pokémon goes to A and A gives it on to B, the three load the checkpoint from before both, and it is B who goes back
// to the save with them. The trade of A and B cannot be made again in A's game alone: what it gave is C's there.
// Invented memory setup (it does not exist in the game): as in trio-trade-first-save.
import { Emu, LUA_MAIN, KEY } from '../lib/emu.mjs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { warpVia, inOverworld } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { lua, joint, free, saveFromMenu } from './joint-save.mjs';
import { continueGame } from './reset-without-saving.mjs';
import { step, UI, drive, talk, last, setParty, readMon, otherTrainer, PARTY_COUNT, SHINY, ZIG, FILLER } from './pair-trade.mjs';

export const title = 'trio: CONTINUE on the save the three had left for a checkpoint: one game again, no Pokémon twice, none lost';
export const unlocked = true;

const OTHER = FILLER(7);
const LIFE = 'coop.client.life';
const synced = async (es) => { for (const e of es) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };
const pids = async (e) => { const l = []; for (let i = 0; i < (await e.r8(PARTY_COUNT)); i++) l.push((await readMon(e, i)).pid); return l; };
const hex = (l) => l.map((p) => p.toString(16)).join('+');

export default async function (t, states) {
  await run(t, states, false);
  await run(t, states, true);
}

async function run(t, states, chain) {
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
    const { A, B, C } = d;
    await setParty(A, [SHINY, FILLER(1)]);
    await setParty(B, [ZIG, FILLER(2)]);
    await setParty(C, [OTHER, FILLER(3)]);
    await otherTrainer(B);
    await A.lua(`coop.host("127.0.0.1", ${d.ports.get(A)}, 3)`);
    if ((await d.until(async () => (await lua(A, 'coop.client.room')) !== 'nil', { max: 300 })) < 0) throw new Error('A gets no trio room code');
    const code = await lua(A, 'coop.client.room');
    await B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(B)})`);
    await d.step(60);
    await C.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(C)})`);
    await d.until(() => synced(d.all), { max: 1200 });
    await warpVia(A, T.group, T.map, ...T.a, { adv: (n) => d.step(n) });
    await warpVia(B, T.group, T.map, ...T.b, { adv: (n) => d.step(n) });
    await warpVia(C, T.group, T.map, T.a[0], T.a[1] - 1, { adv: (n) => d.step(n) });
    await d.step(90);
    const [x0, y0, z0] = await Promise.all(d.all.map(pids));

    const said = new Map();
    let f = 0;
    const read = async (who) => { // A on every text of our script, in the games of `who`: what their players do
      f += 1;
      for (const e of who) {
        if (f - (said.get(e) ?? -100) < 8) continue;
        const st = await step(e);
        if (st && [UI.SAY, UI.ASK, UI.SCENE].includes(st.ui)) { said.set(e, f); await e.keys(KEY.A); await d.step(4); await e.keys(0); }
      }
    };
    const together = async (max, more = async () => true) => {
      let calm = 0;
      return d.until(async () => {
        await read(d.all);
        let ok = (await synced(d.all)) && (await more());
        for (const e of d.all) ok = ok && (await free(e));
        calm = ok ? calm + 1 : 0;
        return calm > 20;
      }, { max });
    };

    await saveFromMenu(d, A);
    const n0 = await joint(A);
    const ID = `(function() local c = coop.client for id in pairs(c.cp_both or {}) do local e = c.cp:find(c.cp_pair, id)
      if e and e.n == ${n0} then return id end end return nil end)()`;
    const filed = await d.until(async () => (await lua(A, ID)) !== 'nil', { max: 1200 });
    const id = await lua(A, ID);
    // A trades its first Pokémon for the first one of `who`, and the three save
    const trade = async (who, dir) => {
      const n = await joint(A);
      d.chunk = 1;
      const two = { A, B: who, step: (k) => d.step(k) };
      const started = await talk(two, A, dir);
      if (started) {
        await drive(two, new Map([[A, { menu: 0, party: [0], ask: [true] }], [who, { ask: [true], party: [0] }]]), {
          max: 9000, each: () => read(d.all.filter((e) => e !== A && e !== who)),
          stop: async () => { for (const e of d.all) if ((await joint(e)) <= n) return false; return true; },
        });
      }
      d.chunk = 6;
      await together(1200);
      return started;
    };
    const started = (!chain || await trade(C, 'UP')) && await trade(B, 'RIGHT');
    const [x1, y1, z1] = await Promise.all(d.all.map(pids));
    const nums = await Promise.all(d.all.map(joint));
    t.check(chain ? "a checkpoint of the three, and then C's Pokémon goes to A and on to B, all saved (precondition)"
      : 'a checkpoint of the three, and then a trade the three have saved (precondition)',
      filed >= 0 && x1.includes(y0[0]) && y1.includes((chain ? z0 : x0)[0]) && nums.every((n) => n > n0 && n === nums[0]),
      `checkpoint ${id} at ${n0}; started ${started}; joint ${nums}; A ${hex(x1)}, B ${hex(y1)}, C ${hex(z1)}; ${await last(A)}`);

    const from = d.all.map((e) => e.logs.length);
    const lives = await Promise.all(d.all.map((e) => lua(e, LIFE)));
    await d.until(async () => (await lua(A, 'coop.client:_cp_calm() == true')) === 'true', { max: 600 });
    const loaded = await lua(A, `coop.cp_load("${id}")`);
    const back = await together(1500, async () => {
      for (const [i, e] of d.all.entries()) if (!(await inOverworld(e)) || (await lua(e, LIFE)) === lives[i]) return false;
      return true;
    });
    const nums2 = await Promise.all(d.all.map(joint));
    t.check('the three load the checkpoint from before the trade (precondition)',
      loaded === 'true' && back >= 0 && nums2.every((n) => n === n0) && hex(await pids(A)) === hex(x0) && hex(await pids(B)) === hex(y0),
      `cp_load ${loaded}, ${back} frames; joint ${nums2}`);

    const who = chain ? B : A;
    await who.reset();
    const on = await continueGame(d, who);
    const numsOn = await Promise.all(d.all.map(joint));
    const one = await together(3000, async () => { const n = await Promise.all(d.all.map(joint)); return n.every((v) => v === n[0]); });
    t.check(`${who.name} picks CONTINUE and the three are in one game again`, on >= 0 && one >= 0,
      `${on} frames, joint ${numsOn}; then ${one} frames, joint ${await Promise.all(d.all.map(joint))}`);

    const next = await saveFromMenu(d, A);
    await together(600);
    const [x3, y3, z3] = await Promise.all(d.all.map(pids));
    const all = [...x3, ...y3, ...z3], own = [...x0, ...y0, ...z0];
    const end = await Promise.all(d.all.map(joint));
    t.check('the save that follows is one of the three: no Pokémon is in two games and none is lost',
      next.frames >= 0 && end.every((n) => n === end[0]) && own.every((p) => all.filter((q) => q === p).length === 1) && all.length === own.length,
      `${next.frames} frames; joint ${end}; A ${hex(x3)}, B ${hex(y3)}, C ${hex(z3)}; before the trades A ${hex(x0)}, B ${hex(y0)}, C ${hex(z0)}`);
    t.note(d.all.map((e, i) => `${e.name}: ${e.logs.slice(from[i]).filter((l) => /joint save|trade |checkpoint|differ/.test(l) && !l.startsWith('@@')).join(' | ')}`).join('\n').slice(0, 1800));
  } finally { await d.close(); }
}
