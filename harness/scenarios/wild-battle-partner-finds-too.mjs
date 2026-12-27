// SPDX-License-Identifier: GPL-3.0-or-later

// wild-battle-partner-finds-too (public issue 7): one player finds a wild Pokemon and the partner meets its own around the same moment.
// 1. The partner, already asked, keeps walking in the grass until the two games have agreed (the answer is held up to HELD frames, as a
//    slow connection does). 0.1.0-alpha.1 fails it.
// 2. The request reaches the partner's game while that game is creating its own wild Pokemon (it takes longer than a frame, and nothing
//    in memory says so yet). 0.1.0-alpha.3 fails it.
// Failing, the partner fights alone and the other game ends on "Communication error". Invented setup: each player's Pokemon, and in 2
// the moment the request is read, which a real connection hits about once in 200 encounters.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, givePokemon, inOverworld, pos, warpVia } from '../lib/game.mjs';
import { pairState, strong, waitTurn, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { route101Done } from './wild-pair-battle.mjs';
import { PLACE, SPECIES } from '../lib/addr.mjs';

export const title = 'wild: the partner, already asked for the pair battle, keeps walking in the grass until it starts';
export const unlocked = true;
const HELD = 200, G = PLACE.grass; // the game itself gives up 300 frames into the wait: held less than that, the delay alone is harmless

// B's game reads the request at the first moment in which it is half way through a frame with a wild Pokemon being created
const LATE = `local c, mb = coop.client, require("lib.mailbox"); local ask, frame, m, q = c._on_pair_request, c.on_frame, c.env.mem, nil
  function c:_on_pair_request(a, b) if HIT then return ask(self, a, b) end q = { a, b } end
  function c:on_frame() if q and m.read32(mb.ADDR + mb.OFF.WG_INFO) ~= 0 and m.read16(${A.gMain} + 0x1C) & 1 == 1 then
    HIT = true; ask(self, q[1], q[2]) end return frame(self) end`;

async function run(states, walks, wait, late) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    for (const [e, sp, dy] of [[d.A, SPECIES.TREECKO, 0], [d.B, SPECIES.MUDKIP, 1]]) {
      await givePokemon(e, strong(sp, [[GROWL, 40], [TACKLE, 35]])); await route101Done(e);
      await warpVia(e, G.group, G.map, G.x + 1, G.y + dy, { adv: (n) => d.step(n) });
    }
    await d.step(60 + wait);
    const walk = async (e) => { await e.keys(KEY[(await pos(e))?.x <= G.x + 1 ? 'RIGHT' : 'LEFT']); await d.step(16); await e.keys(0); };
    const r = { own: -1, error: null };
    if (late) {
      await d.B.lua(LATE);
      const asked = async () => (await d.A.lua('return tostring(coop.client.pb_request ~= nil)')) === 'true';
      for (let i = 0; i < 400 && !(await asked()); i++) await walk(d.A);
      for (let i = 0; i < 60 && !r.hit; i++) { await walk(d.B); r.hit = (await d.B.lua('return tostring(HIT)')) === 'true'; }
    } else {
      d.net.trap(d.A, 'up', /"t":"ps"/);
      for (let i = 0; i < 400 && (await pairState(d.B)) === 'nil'; i++) await walk(d.A);
    }
    for (let f = 0; !late && f < HELD && r.own < 0; f += 16) { if (walks) await walk(d.B); else await d.step(16); if (!(await inOverworld(d.B))) r.own = f; }
    d.net.heal(d.A, 'up');
    for (let f = 0; f < 900 && !r.error; f += 10) { await d.step(10); for (const e of [d.A, d.B]) if ((await e.r32(A.gMain)) === 0) r.error = `${e.name} +${f}`; }
    if (r.error && process.env.COOP_SHOTS) { await d.step(120); for (const e of [d.A, d.B]) await e.shot(`${process.env.COOP_SHOTS}/${e.name}.png`); }
    if (r.error) { await d.step(900); for (const e of [d.A, d.B]) r[e.name] = e.logs.filter((l) => /cancelled|finished/.test(l)); }
    r.met = !r.error && await waitTurn(d, { max: 1200 }) && (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle';
    return r;
  } finally { await d.close(); }
}

export default async function (t, states) {
  for (const wait of [0, 14, 28]) for (const walks of [false, true]) {
    const r = await run(states, walks, wait);
    t.check(`B ${walks ? 'keeps walking' : 'stands still (control)'} (${wait} frames later): no link error screen, one pair battle in both games`, r.met && r.own < 0, JSON.stringify(r));
  }
  for (const wait of [0, 14, 28]) {
    const r = await run(states, true, wait, true);
    t.check(`asked while B's own wild Pokemon is being created (${wait} frames later): no link error screen, one pair battle in both games`, r.hit && r.met, JSON.stringify(r));
  }
}
