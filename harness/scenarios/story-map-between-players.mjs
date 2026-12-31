// SPDX-License-Identifier: GPL-3.0-or-later

// story-map-between-players: story mode "together", the captain's HM is in the bag and the players are apart: A aboard the S.S. Anne beside
// the ship's door, B in Vermilion City (B lost a battle aboard alone and woke up in the Pokemon Center). The one map between them, the
// ship's exterior, starts a story scene on arrival (the ship leaves), so the way to the partner is a story moment for both. Each is held
// once and told where the other one is; then the way to each other has to open, they meet, and the ship leaves for both.
// Nothing outside the game's keys may be needed: what the portal offers meanwhile (the invitation's Go, "Go to my partner", Reunite) is
// noted, and changes nothing. Second round: only B is held, and A, who was busy, walks out afterwards without having been held first.
// Invented setup: the scene's var, the ticket's flag and the teleports.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, inOverworld, setFlag, setVar, varGet, pos, posStr } from '../lib/game.mjs';
import { teleport } from '../lib/story-case.mjs';
import { luaErrors } from '../lib/invariants.mjs';
import { REC } from '../lib/addr.mjs';

export const title = 'together: a story map between the two players never keeps them from reaching each other (S.S. Anne)';
export const skip = () => (['bpre', 'rr41'].includes(REC.id) ? undefined : `the maps and vars are FireRed (USA) and Radical Red's; the active ROM is ${REC.id}`);

const ABOARD = [1, 5], OUTSIDE = 4, CITY = [3, 5], SHIP = 0x7E; // VAR_MAP_SCENE_VERMILION_CITY: 1 the ship leaves, 2 the city's scene, 3 over
const TICKET = 0x234; // FLAG_GOT_SS_TICKET
const LATCH = 0x53; // VAR_VERMILION_CITY_TICKET_CHECK_TRIGGER, each player's own: 1 past the pier's guard
const inCity = (p) => p?.group === CITY[0] && p.map === CITY[1];
const aboard = (p) => p?.group === ABOARD[0] && p.map === ABOARD[1];
const ready = async (e) => (await inOverworld(e)) && (await e.r8(A.sLockFieldControls)) === 0 && (await e.r8(A.sGlobalScriptContextStatus)) === 2;
const where = async (d) => `A ${posStr(await pos(d.A))} var ${await varGet(d.A, SHIP)}, B ${posStr(await pos(d.B))} var ${await varGet(d.B, SHIP)}`;
const offered = (e) => e.lua(`local c = coop.client; local v = c.view.invite; local r = c:_reunite_view()
  return string.format("line %s, asked %s, reunite %s, gate %s", v and (v.out and "waits" or "asks") or "none", tostring(c.invite_in ~= nil), tostring(r ~= nil), tostring(c.real_gate))`);

async function press(d, e, key, frames = 40) { await e.keys(key); await d.step(frames); await e.keys(0); await d.step(60); }
// both sides try their own way out: A the ship's door, B the pier (its two columns: the ticket guard's and the one beside it)
// (aboard; outside: up the pier into the city; on the pier: around the partner, who may stand in the guard's column reading)
async function tryA(d) {
  const p = await pos(d.A);
  if (aboard(p)) await press(d, d.A, KEY.UP);
  else if (p?.group === ABOARD[0] && p.map === OUTSIDE) await press(d, d.A, KEY.UP, 180);
  else if (inCity(p) && p.y >= 33) { if (p.x === 23) await d.walk(d.A, 'LEFT'); await press(d, d.A, KEY.UP); }
}
async function tryB(d) {
  for (const x of [23, 24]) {
    for (let i = 0; i < 4 && inCity(await pos(d.B)) && (await pos(d.B)).x !== x; i++) await d.walk(d.B, (await pos(d.B)).x < x ? 'RIGHT' : 'LEFT');
    if (inCity(await pos(d.B))) await press(d, d.B, KEY.DOWN, 64);
  }
}

async function round(t, states, name, busy) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const { A: a, B: b } = d;
  try {
    await d.connect();
    await setFlag(a, TICKET);
    await setVar(a, SHIP, 1);
    await d.until(async () => (await varGet(b, SHIP)) === 1, { max: 300 });
    await setVar(a, LATCH, 1); // as A's own boarding left it
    await teleport(d, a, ...ABOARD, 19, 3);
    await teleport(d, b, ...CITY, 24, 30);
    await d.step(120);
    const la = a.logs.length, lb = b.logs.length;
    t.check(`${name}: setup, A aboard, B in the city, the ship has not left`, aboard(await pos(a)) && inCity(await pos(b)) && (await varGet(b, SHIP)) === 1, await where(d));

    if (!busy) await tryA(d);
    await tryB(d);
    if (!busy) await tryA(d);
    await d.step(200);
    t.note(`${name}: after each tried once: ${await where(d)}; A ${await offered(a)}; B ${await offered(b)}`);
    if (!busy && aboard(await pos(a)) && inCity(await pos(b))) { // what the portal can do, one thing after the other
      for (const [what, act] of [['Go on both portals', 'return tostring(coop.client:invite_answer(true))'], ['Go to my partner', 'return tostring((coop.client:go_partner()))']]) {
        const said = [await a.lua(act), await b.lua(act)];
        await tryA(d); await tryB(d);
        await d.step(300);
        t.note(`${name}: ${what} (${said.join(', ')}): ${await where(d)}`);
      }
    }
    // by keys alone, as somebody would who reads "one of you has to go to the other"
    let met = false;
    for (let i = 0; i < 6 && !met; i++) {
      await tryA(d); await tryB(d);
      const [pa, pb] = [await pos(a), await pos(b)];
      met = (pa?.group === pb?.group && pa?.map === pb?.map) || [pa, pb].some((p) => p?.group === ABOARD[0] && p.map === OUTSIDE);
    }
    const lines = (e, n) => e.logs.slice(n).filter((l) => !/coop-(status|part)|coop-settings/.test(l)).slice(-6).join(' | ');
    t.check(`${name}: one of the two gets through to the other`, met, `${await where(d)}; A: ${lines(a, la)}; B: ${lines(b, lb)}`);
    if (!met) return;
    const over = await d.until(async () => {
      for (const e of d.all) await e.keys(KEY.A);
      await d.step(6);
      for (const e of d.all) await e.keys(0);
      await d.step(6);
      const over3 = (await varGet(a, SHIP)) === 3 && (await varGet(b, SHIP)) === 3;
      if (over3) return (await ready(a)) && (await ready(b)); // nobody walks on: the guard at the pier would stop them again
      if (await ready(b)) await tryB(d);
      if (await ready(a)) await tryA(d);
      return false;
    }, { max: 9000 });
    t.check(`${name}: the ship leaves for both, and both end in the city, free`, over >= 0 && inCity(await pos(a)) && inCity(await pos(b)), await where(d));
    const errs = [...luaErrors(a), ...luaErrors(b)];
    t.check(`${name}: no Lua error`, errs.length === 0, errs.slice(0, 2).join(' | '));
  } finally { await d.close(); }
}

export default async function (t, states) {
  await round(t, states, 'both held', false);
  await round(t, states, 'only B held', true);
}
