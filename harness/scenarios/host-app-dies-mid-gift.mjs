// The host's app dies with gifts under way: relay and host game are one process there, so both go together (kill -9 of the
// emulator, the relay replaced by an empty one on the same port). The host CONTINUEs, makes a new room and the guest joins it.
// The guest gives one item and one Pokemon at four moments, each with its own ids, so one run tells them apart. The deliveries
// are sent as connection-awkward's relayCase sends them (a game gives no Potion by itself): the giver keeps nothing to get back.
import { Emu, LUA_MAIN } from '../lib/emu.mjs';
import { createServer } from '../../server/server.mjs';
import { BENCH_RELAY, Duo, checkpointsOn } from '../lib/duo.mjs';
import { givePokemon, giveItem, bagCount, partyMon, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { SPECIES } from '../lib/addr.mjs';
import { synced, joint, lua, saveFromMenu } from './joint-save.mjs';
import { connected, kill9 } from './connection-storm.mjs';
import { continueAndSettle } from '../lib/continue-bench.mjs';

export const title = "the host's app dies with the guest's gifts under way: which ones the host has once the pair is made again";

const CASES = [
  { key: 'saved', when: 'given before the last joint save', item: 13, mon: 286, kept: true },
  { key: 'applied', when: "after it, already in the host's game", item: 14, mon: 288, kept: false },
  { key: 'relay', when: 'after it, held by the relay, not yet in the host\'s game', item: 15, mon: 290, kept: false },
  { key: 'dead', when: "given once the host's app was dead", item: 18, mon: 295, kept: false },
];
const MARK = 17; // an item the guest gets after the joint save and never saves: it shows whether the guest goes back too

const give = (e, c) => e.lua(`local c = coop.client; c:send({ t = "gf", k = 1, i = ${c.item}, n = 1, b = c:_n() }); return tostring(c:send({ t = "gf", k = 3, i = ${c.mon}, n = 5, h = 0, b = c:_n() }))`);
async function hostHas(e, c) {
  let mons = 0;
  for (let i = 0, n = await e.r8(PLAYER_PARTY_COUNT); i < n; i++) if ((await partyMon(e, i)).species === c.mon) mons++;
  return { item: await bagCount(e, c.item), mon: mons };
}
const outbox = (e) => lua(e, '#coop.client.ob.items');

export default async function (t, states) {
  const [saved, applied, relay, dead] = CASES;
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await givePokemon(d.A, { species: SPECIES.TREECKO });
    await givePokemon(d.B, { species: SPECIES.MUDKIP });
    await d.until(() => synced(d), { max: 600 });
    const has = async (c) => { const h = await hostHas(d.A, c); return h.item === 1 && h.mon === 1; };

    await give(d.B, saved);
    await d.until(() => has(saved), { max: 1200 });
    const first = await saveFromMenu(d, d.A);
    await d.step(120);
    t.check('the first gift is in the host and a joint save holds it', first.frames >= 0 && (await has(saved)) && (await joint(d.A)) === 1 && (await joint(d.B)) === 1,
      `save ${first.frames}; host ${JSON.stringify(await hostHas(d.A, saved))}; joint ${await joint(d.A)}/${await joint(d.B)}`);

    await giveItem(d.B, MARK, 1);
    await give(d.B, applied);
    await d.until(() => has(applied), { max: 1200 });
    t.check("the second gift reached the host's game, not saved", await has(applied), JSON.stringify(await hostHas(d.A, applied)));

    const code = await lua(d.A, 'coop.client.room');
    const trap = d.net.trap(d.A, 'down', /"t":"gf"/);
    await give(d.B, relay);
    await d.until(async () => trap.hit && (await outbox(d.B)) === '0', { max: 600 });
    const queued = d.srv.rooms.get(code)?.q?.[0]?.length;
    t.check('the third gift is at the relay (answered to the guest) and not in the host', trap.hit && (await outbox(d.B)) === '0' && !(await has(relay)),
      `trap ${trap.hit}; guest's outbox ${await outbox(d.B)}; relay queue for the host ${queued}; host ${JSON.stringify(await hostHas(d.A, relay))}`);

    // the app dies: host game and relay at once
    const old = d.A, from = d.B.logs.length;
    d.net.down(d.B);
    d.net.cut(old);
    await kill9(old);
    d.ports.delete(old);
    d.srv.server.close();
    const e = await Emu.start({ name: 'A', scripts: [LUA_MAIN], sav: old.sav });
    d.A = e;
    d.ports.set(e, await d.net.portFor(e));
    await checkpointsOn(e, { keep: true });
    await d.step(120);
    await give(d.B, dead);
    const waiting = await outbox(d.B);
    t.check('the fourth gift waits in the guest\'s outbox', waiting === '2', `${waiting} waiting (item and Pokemon)`);

    // the app is opened again: an empty relay at the same address, CONTINUE, a new room
    d.srv = createServer({ log: (m) => { d.serverLog.push(m); }, ...BENCH_RELAY });
    await new Promise((res) => d.srv.server.listen(d.serverPort, '127.0.0.1', res));
    d.net.up(d.B);
    await e.lua('coop.client:set_rule("dialogue", "either")');
    await e.lua('require("lib.partner").APART = false; return "ok"');
    if ((await continueAndSettle(d, e)) < 0) throw new Error('the host never got back into the game with CONTINUE');
    const dropped = await d.until(async () => (await outbox(d.B)) === '0', { max: 1800 });
    await e.lua(`coop.host("127.0.0.1", ${d.ports.get(e)})`);
    if ((await d.until(async () => (await lua(e, 'coop.client.room')) !== 'nil', { max: 600 })) < 0) throw new Error('no new room');
    const room = await lua(e, 'coop.client.room');
    await d.B.lua(`coop.join("${room}", "127.0.0.1", ${d.ports.get(d.B)})`);
    const back = await d.until(async () => (await connected(d.A)) && (await synced(d)), { max: 3600 });
    await d.step(900); // in case anything comes late
    t.check('the pair is made again in a new room', back >= 0, `${back} frames; joint ${await joint(d.A)}/${await joint(d.B)}`);

    for (const c of CASES) {
      const h = await hostHas(d.A, c);
      t.check(`${c.when}: the host ${c.kept ? 'has' : 'does not have'} the item and the Pokemon`, h.item === (c.kept ? 1 : 0) && h.mon === (c.kept ? 1 : 0),
        `item ${c.item} x${h.item}, species ${c.mon} x${h.mon}`);
    }
    const lines = d.B.logs.slice(from).filter((l) => /deliveries:|delivery|reload|checkpoint/i.test(l) && !l.includes('@@coop-status'));
    t.check('the guest was told that a gift for the partner could not be sent', dropped >= 0 && lines.some((l) => /dropped unsent \(the room is gone\)/.test(l)),
      `outbox empty after ${dropped} frames; ${lines.join(' / ')}`);
    t.check('the guest goes back to the last joint save too: what it got after it is gone from its bag', (await bagCount(d.B, MARK)) === 0, `item ${MARK} x${await bagCount(d.B, MARK)}`);
  } finally { await d.close(); }
}
