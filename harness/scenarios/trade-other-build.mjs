// SPDX-License-Identifier: GPL-3.0-or-later

// trade-other-build: no trade and no gift between two versions of the app. They keep no checkpoint in common, so an app that closed between
// the two saves of an exchange would leave a Pokemon in both games, or in none, with nothing to go back to.
//   (1) A asks for a trade, then to give a Pokemon, then to give an item: each time its game says to update both apps, B is not
//       asked anything, and nothing moves.
//   (2) A is an app that does not know the rule (the bench hides it there): B's game refuses, and B is told once per try.
//   (3) Both on the same version again: the same gift goes through.
// Invented setup: as in pair-trade; the other version is B's build key overridden by the bench.
import { msg, msgRe } from '../lib/msg.mjs';
import { bagCount } from '../lib/game.mjs';
import { ITEM, SHINY, ZIG, FILLER, talk, drive, last, settled, setPocket, tradeDuo, parties } from './pair-trade.mjs';
import { synced, lua } from './joint-save.mjs';

export const title = 'two versions of the app: no trade and no gift, the reason is said, and nothing moves; on one version again it works';
export const unlocked = true;

const KEY_OTHER = '0123456789abcdef.0123456789abcdef.00000000.1';

export default async function (t, states) {
  const d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)], async (x) => { await setPocket(x.A, [[ITEM.POTION, 3]]); await setPocket(x.B, []); });
  const other = msgRe('note.peer_build');
  const told = (e, from) => e.logs.slice(from).filter((l) => other.test(l)).length;
  // B's build key, and the hello that carries it
  const build = async (key) => {
    await d.B.lua(`coop.client.build_key = ${key ? `"${key}"` : 'nil'}; coop.client:_hello(); return "ok"`);
    await d.A.lua('coop.client:_hello(); return "ok"');
    await d.until(async () => ((await lua(d.A, 'coop.client.peer_bbad')) === 'build') === !!key, { max: 600 });
    // B's own look at A is weighed again with A's next hello
    await d.A.lua('coop.client:_hello(); return "ok"');
    await d.until(async () => ((await lua(d.B, 'coop.client.peer_bbad')) === 'build') === !!key && (await synced(d)), { max: 600 });
    await d.step(120);
  };
  // what A's own message box said since the last call
  const listen = () => d.A.lua(`local T = coop.client.trade; said = {}
    if not T.heard then T.heard = T._fail; T._fail = function(s, why) said[#said + 1] = tostring(why); return T.heard(s, why) end end return "ok"`);
  const heard = () => d.A.lua('return table.concat(said, ",")');
  const ask = async (plan) => {
    await listen();
    const from = d.B.logs.length;
    const started = await talk(d);
    const used = started ? await drive(d, new Map([[d.A, plan], [d.B, { ask: [true], party: [0] }]]), { max: 4000 }) : -1;
    return { started, used, why: await heard(), b: await last(d.B), told: told(d.B, from) };
  };
  const goods = async () => Buffer.concat([await parties(d), Buffer.from([await bagCount(d.A, ITEM.POTION), await bagCount(d.B, ITEM.POTION)])]);
  try {
    await d.until(() => synced(d), { max: 600 });
    await build(KEY_OTHER);
    const before = await goods();
    const kinds = [['a trade', { menu: 0, party: [0], ask: [true] }], ['a Pokemon', { menu: 1, party: [0] }], ['an item', { menu: 2 }]];
    for (const [what, plan] of kinds) {
      const r = await ask({ ...plan });
      t.check(`(1) ${what}: A is told to update both apps, B is not asked, nothing moves`,
        r.started && r.used >= 0 && r.why === 'version' && r.b === 'none' && before.equals(await goods()), JSON.stringify(r));
    }
    await d.A.lua('coop.client.trade.peer.other_build = function() return false end; return "ok"');
    const r2 = await ask({ menu: 1, party: [0] });
    t.check('(2) an older app asks: B refuses and B is told why', r2.started && r2.used >= 0 && r2.told === 1 && r2.b === 'none' &&
      before.equals(await goods()), JSON.stringify(r2));
    await d.A.lua('coop.client.trade.peer.other_build = function(s) return coop.client:_trade_build(s) end; return "ok"');
    await build(null);
    const r3 = await ask({ menu: 1, party: [0] });
    const open = await settled(d);
    const after = await parties(d);
    t.check('(3) on one version again the gift goes through', r3.started && r3.why === '' && after[0] === 1 && after[1] === 3 && open[0] + open[1] === 0,
      `${JSON.stringify(r3)}; party A ${after[0]} B ${after[1]}; text "${msg('fail.version').replace('\n', ' ')}"`);
  } finally { await d.close(); }
}
