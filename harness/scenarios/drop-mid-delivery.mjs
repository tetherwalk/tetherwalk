// SPDX-License-Identifier: GPL-3.0-or-later

// drop-mid-delivery: a connection drops mid-delivery. A receives a gym leader's TM (not a story moment, so a delivery: a story
// NPC such as the Cutter is one scene in both games and gives nothing over the network); the delivery for B is on its way when
// B's connection drops (it never reaches B's game). The server keeps it: when B's client is back by itself, B gets it,
// exactly once; A does not get it twice. Then a joint save says it is in B's game, and the server forgets it.
// Invented setup as in shared-hm-tm-key-items: the leader already defeated in both.
import { KEY } from '../lib/emu.mjs';
import { bagCount, runScript, partyMon, PLAYER_PARTY, PLAYER_PARTY_COUNT, MON } from '../lib/game.mjs';
import { PLACE, K } from '../lib/addr.mjs';
import { bothAt, SENT_GIFT, giftSetup } from './shared-hm-tm-key-items.mjs';
import { synced, joint, lua, tap, saveFromMenu } from './joint-save.mjs';

export const title = 'a connection drops mid-delivery: the server keeps it and B gets it once when back; a joint save clears it';
export const unlocked = true;

//: a game whose only delivery is a gift Pokemon runs the giver's script as a scene in A's game
// (as the battle's end would) and counts that species in each party
const M = SENT_GIFT ? null : PLACE.sentMon;
const G = SENT_GIFT ?? M, TM39 = G?.item; // the gym leader's TM (shared-hm-tm-key-items's first delivered gift; a game's: HM03 for a carried Key Stone)
const count = M ? async (e) => { let n = 0; for (let i = 0; i < await e.r8(PLAYER_PARTY_COUNT); i++) if ((await partyMon(e, i)).species === K[M.species]) n++; return n; }
  : (e) => bagCount(e, TM39);
const GIFT = M ? M.what : 'TM39';
//: the fields a custom-Pokemon gift script chose, read from a flat party Pokemon (struct BoxPokemon: moves 11 bits in words 8, 12 and 16,
// held item 10 bits, nature 5 bits in word 20, ability slot its top 2 bits, EVs at 24, Ball the low 5 bits of byte 50; shiny is the Pokemon's
// own trainer ids xor personality, below 8: the shiny flag of the struct stays 0 on a gift)
const fields = (f) => {
  const w = (o) => f.readUInt32LE(o);
  return { item: w(20) & 0x3ff, nature: (w(20) >>> 10) & 31, shiny: ((w(0) ^ w(4) ^ (w(0) >>> 16) ^ (w(4) >>> 16)) & 0xffff) < 8 ? 1 : 0, ability: w(20) >>> 30, evs: [...f.subarray(24, 30)].join(','),
    ball: f[50] & 31, moves: [w(8) & 0x7ff, w(12) & 0x7ff, (w(12) >>> 11) & 0x7ff, (w(16) >>> 16) & 0x7ff].join(','), level: f[60] };
};
const lastMon = async (e) => fields(await e.rr(PLAYER_PARTY + ((await e.r8(PLAYER_PARTY_COUNT)) - 1) * MON.bytes, MON.bytes));
// the script's own arguments (the command after the msgbox, 8 bytes): species u16, level, item u16, ball, nature, ability, 6 EVs, 6 IVs, 4 moves, shiny
const chosen = async (e) => {
  const c = await e.rr(K[M.go] + 8 + 1, 29), evs = [...c.subarray(8, 14)];
  let sum = 0;
  for (let i = 0; i < 6; i++) { evs[i] = Math.min(evs[i], 510 - sum); sum += evs[i]; } // the game's 510 cap
  return { item: c.readUInt16LE(3), nature: c[6], shiny: c[28], ability: c[7], evs: evs.join(','), ball: c[5],
    moves: [0, 1, 2, 3].map((i) => c.readUInt16LE(20 + i * 2)).join(',') };
};
export const skip = () => (G ? undefined : 'this game has no gift sent as a delivery (harness/lib/addr.mjs PLACE.gifts)');

export default async function (t, states) {
  const d = await bothAt(states, G.group, G.map, G.a, G.b, giftSetup(G));
  try {
    await d.until(() => synced(d), { max: 600 });
    const fromA = d.A.logs.length, fromB = d.B.logs.length;
    const trap = d.net.trap(d.B, 'down', /"t":"gf"/);
    if (M) await d.A.lua(`local mb = require("lib.mailbox"); coop.client.box:send({ cmd = mb.CMD.SCENE, go = ${K[M.go]} })`);
    else await tap(d, d.A, KEY[G.face]);
    let cut = false, lost = -1;
    const drop = async () => { if (trap.hit && !cut) { d.net.cut(d.B); cut = true; lost = await count(d.B); } };
    const presses = await runScript(d, d.A, { key: async () => { await drop(); return KEY.A; } });
    await d.until(async () => { await drop(); return cut; }, { max: 600 });
    const back = await d.until(async () => (await synced(d)) && (await count(d.B)) === 1, { max: 2400 });
    await d.step(300); // in case anything comes twice
    const sent = d.A.logs.slice(fromA).filter((l) => /delivery for both/.test(l)), recv = d.B.logs.slice(fromB).filter((l) => /partner delivery/.test(l));
    t.check('the delivery was on its way when B dropped: B did not have it yet',
      trap.hit && cut && lost === 0 && presses >= 0, `trap ${trap.hit}, cut ${cut}, B's ${GIFT} then ${lost}, script ${presses} presses`);
    t.check(`B comes back by itself and the server gives it the delivery: ${GIFT} once in each ${M ? 'party' : 'bag'}, one delivery sent and one applied`,
      back >= 0 && (await count(d.A)) === 1 && (await count(d.B)) === 1 && sent.length === 1 && recv.length === 1,
      `${back} frames; A ${await count(d.A)}, B ${await count(d.B)}; A: ${sent.join(' / ') || 'nothing'} | B: ${recv.join(' / ') || 'nothing'}`);
    if (M && MON.flat) {
      const want = await chosen(d.A), a = await lastMon(d.A), b = await lastMon(d.B), same = (x, y) => JSON.stringify(x) === JSON.stringify(y);
      const pick = (o) => ({ item: o.item, nature: o.nature, shiny: o.shiny, ability: o.ability, evs: o.evs, ball: o.ball, moves: o.moves });
      t.check('(R9) A\'s copy carries what the hack chose: held item, nature, ability slot, EVs, moves, Ball, shiny', same(pick(a), want), `${JSON.stringify(pick(a))} vs script ${JSON.stringify(want)}`);
      t.check('(R9) B\'s copy is identical to A\'s in those fields and in its level', same(b, a), `A ${JSON.stringify(a)} | B ${JSON.stringify(b)}`);
    }
    const code = await lua(d.A, 'coop.client.room');
    // with a relay outside this process (COOP_SERVER) its queue cannot be read: only the two games are checked
    const queued = () => d.srv ? d.srv.rooms.get(code)?.q?.[1]?.length ?? -1 : 'unseen';
    const before = queued();
    const r = await saveFromMenu(d, d.A);
    await d.step(60);
    t.check('the server kept it for B until a joint save said it is in B\'s game, then forgets it',
      (!d.srv || (before === 1 && queued() === 0)) && r.frames >= 0 && (await joint(d.B)) === 1 && (await lua(d.B, 'coop.client:_qin()')) === '1',
      `queued for B before ${before}, after ${queued()}; joint save B ${await joint(d.B)}; B's last delivery in the game ${await lua(d.B, 'coop.client:_qin()')}`);
  } finally { await d.close(); }
}
