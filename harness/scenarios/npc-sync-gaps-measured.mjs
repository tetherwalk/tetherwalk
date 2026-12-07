// SPDX-License-Identifier: GPL-3.0-or-later

// npc-sync-gaps-measured: the three open gaps of the object sync, each measured as a number.
//   (a) after a trainer battle the trainer stands where his script left him in the game that fought; the partner's copy: where?
//       (the spot of the host and the spot of the guest, free mode so the battle is the original one against him alone)
//   (b) a talk script that ends in removeobject (and sets the object's own persistent flag) with the partner on the map: does the
//       partner's copy go away?  The end state of such a script is staged (flag set + the same REMOVE_OBJ command the mod's own
//       removals queue): the bench has no NPC of that kind it can reach in a freshly started game.
//   (c) a cut tree cut in one game (its flag is a temporary one, never synced): does the partner's tree stay?  Staged the same way.
// The checks are about the measurement (the sites exist, the flags are what the study says); the gaps are reported with t.note and
// are expected to be open before the object and dust sync (lib/gifts.lua taken_objects): a closed gap is a number that changed, not a failure.
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, flag, setFlag, warpVia, givePokemon, inOverworld } from '../lib/game.mjs';
import { PLACE, REC, SPECIES } from '../lib/addr.mjs';
import { objects } from './npc-sync-walkers.mjs';

export const title = 'NPC sync gaps: trainer after the battle, removeobject with the partner present, a cut tree (measured)';

export const polOf = (e, f) => e.lua(`return tostring(require("lib.flagpolicy").flag(${f}))`).then(Number);

// the object templates of the current map of `e`: [{ lid, gfx, x, y, flag, script }]
export async function templates(e) {
  const ev = await e.r32(A.gMapHeader + 4), n = await e.r8(ev), base = await e.r32(ev + 4), out = [];
  for (let i = 0; i < n; i++) {
    const b = await e.rr(base + i * 24, 24);
    out.push({ lid: b[0], gfx: b[1], x: b.readInt16LE(4), y: b.readInt16LE(6), flag: b.readUInt16LE(0x14), script: b.readUInt32LE(0x10) });
  }
  return out;
}

// A removes object `lid` of its map the way a script's removeobject does and sets the object's flag (the end state of the script)
export async function removeInA(d, lid, flagId, here) {
  await setFlag(d.A, flagId);
  await d.A.lua(`local c = coop.client; c.gift_q[#c.gift_q + 1] = { c = { cmd = require("lib.mailbox").CMD.REMOVE_OBJ, obj = ${lid}, x = ${here.map}, y = ${here.group} } }`);
  await d.until(async () => !(await objects(d.A))[lid], { max: 300 });
}

// (b) and (c): `pick(templates, live)` chooses the object; returns the measurement line
async function stagedRemoval(t, d, label, pick) {
  const tp = await templates(d.A), liveA = await objects(d.A), liveB = await objects(d.B);
  const tpl = pick(tp, liveA);
  if (!tpl) { t.note(`${label}: no site on this game (${REC.id})`); return null; }
  const pol = await polOf(d.A, tpl.flag);
  t.check(`${label}: the object is live in both games before`, !!liveA[tpl.lid] && !!liveB[tpl.lid], `lid ${tpl.lid} flag 0x${tpl.flag.toString(16)} policy ${pol}; A ${!!liveA[tpl.lid]}, B ${!!liveB[tpl.lid]}`);
  const here = await pos(d.A);
  await removeInA(d, tpl.lid, tpl.flag, here);
  await d.step(300);
  const fB = await flag(d.B, tpl.flag), aliveB = !!(await objects(d.B))[tpl.lid];
  t.note(`GAP ${label}: flag 0x${tpl.flag.toString(16)} (policy ${pol}) set in A: B receives it ${fB === 1}; A's object removed; B's copy ${aliveB ? 'STAYS (gap open)' : 'is removed (gap closed)'}`);
  return { pol, fB, aliveB };
}

// the trainer battle seen by `fe` with the partner on the map: the mod's pair battle (the route pair, as pair-trainer-battle-trigger), fought to its end in both
// games; the pair state is nil again and both are free
const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]], ...PLACE.pair?.strong };
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
const free = async (e) => (await inOverworld(e)) && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
export async function fight(d, fe, T) {
  await givePokemon(d.A, { ...strong, species: SPECIES.TREECKO });
  await givePokemon(d.B, { ...strong, species: SPECIES.MUDKIP });
  if (PLACE.moneyRoom) for (const e of [d.A, d.B]) await e.lua(`coop.client.save:set_money(${PLACE.moneyRoom})`);
  await d.step(30);
  const from = fe.logs.length;
  for (const [dir, n] of PLACE.pair?.sight?.walk ?? T.sight) await d.walk(fe, dir, n);
  for (let i = 0; i < 60 && !fe.hasLog(/pair battle with/, from); i++) { await fe.press(KEY.A, 4, 4); await d.step(14); }
  const pair = fe.hasLog(/pair battle with/, from);
  let n = 0;
  for (; n < (PLACE.pair?.rounds ?? 900); n++) { // Radical Red: CFRU turns take 55-69 s, FireRed's 900 rounds ran out (link-multi-battle measured 1000)
    const fa = await free(d.A), fb = await free(d.B);
    if (n > 20 && fa && fb && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') break;
    if (!fa) await d.A.keys(KEY.A);
    if (!fb) await d.B.keys(KEY.A);
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  await d.step(240);
  return { pair, presses: n, beaten: await flag(fe, T.flag) };
}

export default async function (t, states) {
  // ---- (b) removeobject with the partner on the map: a persistent flag (Littleroot Town)
  let d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(60);
    const r = await stagedRemoval(t, d, 'b removeobject, persistent flag', (tp, live) => tp.find((x) => x.flag >= 0x20 && x.script && live[x.lid] && x.gfx !== 0));
    if (r) t.check('b: the flag is a shared one (policy 1 or 2) and it reaches B', r.pol > 0 && r.fB === 1, `policy ${r.pol}, B has it ${r.fB}`);
  } finally { await d.close(); }

  // ---- (c) a cut tree: a temporary flag; the maps of the ROM's own trees
  const TREE = { bpee: [0, 18, 14, 67, 8], bpre: [1, 109, 2, 12, 12] }[REC.id];
  if (!TREE) t.note(`c cut tree: no cut tree site is known for ${REC.id} (the bpre coordinates hold a different object there)`);
  else {
    d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect(); await d.step(60);
      const [g, m, lid, wx, wy] = TREE;
      for (const e of [d.A, d.B]) {
        const p = await warpVia(e, g, m, wx, wy, { adv: (n) => d.step(n) }).catch((err) => err);
        if (p instanceof Error) { t.note(`c cut tree: the warp to ${g}:${m} failed: ${p.message}`); break; }
      }
      const pa = await pos(d.A), pb = await pos(d.B);
      if (pa?.map !== m || pb?.map !== m) t.note(`c cut tree: not both on ${g}:${m} (A ${posStr(pa)}, B ${posStr(pb)})`);
      else {
        await d.step(120);
        const r = await stagedRemoval(t, d, 'c cut tree, temporary flag', (tp, live) => tp.find((x) => x.lid === lid && live[x.lid]));
        if (r) t.check('c: the tree\'s flag is a temporary one (policy 0): it never reaches B', r.pol === 0 && r.fB === 0, `policy ${r.pol}, B has it ${r.fB}`);
      }
    } finally { await d.close(); }
  }

  // ---- (a) the trainer after the battle: the spot of the host, then the spot of the guest
  const T = PLACE.trainer;
  for (const who of ['host', 'guest']) {
    d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect(); await d.step(60);
      const live0 = await objects(d.A);
      // PLACE.trainer.x/y is where the player stands in the state: the trainer is the object nearest to it
      const near = (l) => Math.abs(live0[l].x - T.x) + Math.abs(live0[l].y - T.y);
      const lid = Object.keys(live0).map(Number).sort((a, b) => near(a) - near(b))[0];
      if (lid === undefined) { t.note(`a trainer (${who}): no object near the player (${posStr(await pos(d.A))})`); continue; }
      const fe = who === 'host' ? d.A : d.B, other = who === 'host' ? d.B : d.A;
      const r = await fight(d, fe, T);
      t.check(`a trainer (${who} spots): the pair battle ran to its end and ${T.name} is beaten in the spotter's game`, r.pair && r.beaten === 1, `pair ${r.pair}, beaten ${r.beaten}, presses ${r.presses}`);
      const of = (await objects(fe))[lid], oo = (await objects(other))[lid];
      const same = of && oo && of.x === oo.x && of.y === oo.y;
      t.note(`GAP a trainer (${who} spots): ${T.name} (lid ${lid}) starts at (${live0[lid].x},${live0[lid].y}); after the battle in the fighter's game (${of ? `${of.x},${of.y}` : 'gone'}), in the partner's game (${oo ? `${oo.x},${oo.y}` : 'gone'}): ${same ? 'same tile (gap closed)' : 'DIFFERENT tiles (gap open)'}`);
    } finally { await d.close(); }
  }
}
