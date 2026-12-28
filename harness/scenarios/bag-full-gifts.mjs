// SPDX-License-Identifier: GPL-3.0-or-later

// bag-full-gifts: what the mod gives to a full bag pocket. (1) A partner's gift (a gym leader's TM) to a partner whose TM
// pocket is full. (2) Cheat mode's "give item" with the items pocket full. Both are told and the bag stays as it was; the delivery
// is dropped, so that nothing waits in the queue and holds the joint save. Radical Red's engine says yes on a full pocket and
// writes the item just before it, over the last slot of the pocket before, so there the mod asks first.
// Invented memory setup (it does not exist in the game): the gift's own (shared-hm-tm-key-items), plus B's two pockets filled.
import { A, bagAt, bagAll, bagCount, bagSlots, giveItem, runScript, pos, posStr } from '../lib/game.mjs';
import { FAMILY, K, PLACE } from '../lib/addr.mjs';
import { KEY } from '../lib/emu.mjs';
import { bothAt, giftSetup } from './shared-hm-tm-key-items.mjs';

export const title = 'a full bag pocket: what the mod gives never touches another item';
export const unlocked = true;

const TM01 = K.ITEM_TM01 ?? 289, POTION = K.ITEM_POTION ?? 13, FILL = K.ITEM_ANTIDOTE ?? 14;

const key = async (e) => (await e.r32((await e.r32(A.gSaveBlock2Ptr)) + K.SB2_KEY)) & 0xffff;
async function slot(e, pocket, i, id, n) {
  const at = (await bagAt(e, pocket)) + i * 4;
  await e.w16(at, id);
  await e.w16(at + 2, (n ^ (await key(e))) & 0xffff);
}
const fill = async (e, pocket, id) => { for (let i = 0; i < bagSlots(pocket); i++) await slot(e, pocket, i, id, 1); };
// every slot of the bag, as text: what a full pocket must leave exactly as it was
const bag = async (e) => JSON.stringify(await bagAll(e));
const state = (e) => e.lua('local c = coop.client return tostring(#c.gift_q) .. " " .. tostring(c:_qin())');
// what the game told the player since `listen`; told: how many of them are the string table's `key`, whatever its %s holds
const listen = (e) => e.lua(`_notes = {}
  local c = coop.client
  if not _heard then
    _heard = c.notify
    c.notify = function(self, text, ...) _notes[#_notes + 1] = text return _heard(self, text, ...) end
  end return "ok"`);
const told = async (e, k) => Number(await e.lua(`local want, n = require("lib.strings").get("${k}"), 0
  local head, tail = want:match("^(.-)%%s(.*)$")
  for _, x in ipairs(_notes) do
    if x == want or head and x:sub(1, #head) == head and x:sub(-#tail) == tail then n = n + 1 end
  end return tostring(n)`));

export default async function (t, states) {
  // the first gift sent as a delivery: after a talk, or after a leader's own defeat script (run as a scene, as the gift scenarios do)
  const found = PLACE.gifts.find((x) => !x.scene);
  const g = found.defeat ? { ...found, go: K[found.defeat], flag: K.TRAINER_FLAGS_START + K[found.trainer] } : found;
  const setup = giftSetup(g);
  const d = await bothAt(states, g.group, g.map, g.a, g.b, setup);
  try {
    const { A: a, B: b } = d;
    // filled on the gift's own map, right before the gift
    // FireRed's family hands the TM Case over with the first TM: a player whose TM pocket is full already has it
    if (FAMILY === 'frlg' && (await bagCount(b, K.ITEM_TM_CASE ?? 364)) === 0) await giveItem(b, K.ITEM_TM_CASE ?? 364, 1, 'key');
    await fill(b, 'tms', TM01);
    await d.step(30);
    const used = (await bagAll(b)).filter((s) => s[0] === 'tms').length;
    t.check(`invented setup: ${g.who} already defeated in both, B's TM pocket full`, used === bagSlots('tms'), `${used} of ${bagSlots('tms')} slots used`);
    await listen(b);
    const before = await bag(b), qin = Number((await state(b)).split(' ')[1]);
    if (g.go) await a.lua(`local mb = require("lib.mailbox"); coop.client.box:send({ cmd = mb.CMD.SCENE, go = ${g.go} })`);
    else { await a.keys(KEY[g.face]); await d.step(4); await a.keys(0); await d.step(16); }
    await runScript(d, a, {});
    await d.step(900);
    t.check('(1) A gets the TM from the game', (await bagCount(a, g.item)) === 1, `A ${await bagCount(a, g.item)}; A ${posStr(await pos(a))}`);
    t.check('(1) no room: B\'s bag is untouched and B is told once', (await bag(b)) === before && (await told(b, 'note.gift_add_full')) === 1,
      `bag ${(await bag(b)) === before ? 'as before' : 'changed'}; told ${await told(b, 'note.gift_add_full')}`);
    const held = await state(b);
    t.check('(1) refused: the delivery is counted and gone', held === `0 ${qin + 1}`, `queue and count ${held}, count before ${qin}`);
    await slot(b, 'tms', 5, 0, 0);
    await d.step(900);
    const n = await bagCount(b, g.item);
    t.check('(1) a slot is free: nothing more happens', n === 0 && (await told(b, 'note.gift_add')) === 0, `B has ${n}`);

    // (2) cheat mode's "give item"
    await fill(b, 'items', FILL);
    await b.lua('return tostring(coop.client:enable_cheat_mode("enable cheat mode", true))');
    await d.step(120);
    await listen(b);
    const full = await bag(b);
    const give = () => b.lua(`return tostring(coop.client:cheat_give_item(${POTION}, 3))`);
    const asked = await give();
    await d.step(600);
    t.check('(2) no room: the bag is untouched and the player is told', asked === 'true' && (await bag(b)) === full && (await told(b, 'note.bag_full')) === 1,
      `asked ${asked}; bag ${(await bag(b)) === full ? 'as before' : 'changed'}; told ${await told(b, 'note.bag_full')}`);
    await slot(b, 'items', 7, 0, 0);
    await d.step(300);
    await give();
    await d.step(600);
    t.check('(2) a slot is free: asked again, the three arrive', (await bagCount(b, POTION)) === 3 && (await told(b, 'note.bag_full')) === 1,
      `B has ${await bagCount(b, POTION)}; told ${await told(b, 'note.bag_full')}`);
  } finally { await d.close(); }
}
