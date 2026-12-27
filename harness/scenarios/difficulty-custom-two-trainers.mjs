// SPDX-License-Identifier: GPL-3.0-or-later

// difficulty-custom-two-trainers (Emerald): a solo double battle against two trainers who see the player at once, with the
// opponent level "Custom": each trainer's AI flags follow its own category, the second one's (battler 3) included.
// Invented memory setup (it does not exist in the game): on Route 102 Rick's object template (and object, if it is already on
// screen) is moved just south of the tile where Calvin sees the player, facing north with sight 1; one of the two trainers gets a
// copy of its script in free RAM with the trainer id of a gym trainer, so the two categories differ; A gets two Pokémon.
// Template and object offsets are pret's struct SaveBlock1, ObjectEventTemplate and ObjectEvent.
import { readFileSync } from 'node:fs';
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, inOverworld, givePokemon } from '../lib/game.mjs';
import { sym, PLACE, K, REC } from '../lib/addr.mjs';
import { SCENE_AT } from './screen-sync-shared-scene.mjs';
import { turnSelect, strong, TACKLE } from './pair-battle-switches.mjs';

export const title = 'Custom difficulty against two trainers at once: each one takes its own category';
export const unlocked = true;
export const skip = () => (REC.id === 'bpee' ? undefined : `Emerald only: the active ROM is ${REC.id}`);

const ROW_AI = 28, ROW_BYTES = K.TRAINER_SIZE ?? 0x28;
const TEMPLATES = 0xc70, TEMPLATE_BYTES = 0x18, TEMPLATE_COUNT = 64; // SaveBlock1.objectEventTemplates
const OBJECT_BYTES = 0x24, MAP_OFFSET = 7;
const TWO_OPPONENTS = 0x8000, TRAINERBATTLE = 0x5c;
const FACE_UP = 7, DIR_NORTH = 2;
const HARD = 7; // the flags Hard adds in an Emerald double battle
const rowFlags = (e, id) => e.r32(sym('gTrainers') + id * ROW_BYTES + ROW_AI);

const gymIds = () => [...readFileSync(new URL('../../lua/data/trainer_cats.lua', import.meta.url), 'utf8')
  .matchAll(/\[(\d+)\] = "gym"/g)].map((m) => Number(m[1]));

// the object template of the current map whose script starts a battle with trainer `id`
async function templateOf(e, id) {
  const base = (await e.r32(A.gSaveBlock1Ptr)) + TEMPLATES;
  for (let i = 0; i < TEMPLATE_COUNT; i++) {
    const at = base + i * TEMPLATE_BYTES;
    const script = await e.r32(at + 0x10);
    if ((script >>> 24) !== 8 && (script >>> 24) !== 2) continue;
    if ((await e.r8(script)) !== TRAINERBATTLE) continue;
    const who = (await e.r8(script + 2)) | ((await e.r8(script + 3)) << 8); // two bytes: a script may sit at an odd address
    if (who === id) return { at, script, lid: await e.r8(at) };
  }
  return null;
}

async function moveBesideTheSpot(e, tpl, x, y) {
  await e.w16(tpl.at + 4, x); await e.w16(tpl.at + 6, y);
  await e.w8(tpl.at + 9, FACE_UP);
  await e.w16(tpl.at + 14, 1); // sight
  for (let i = 0; i < 16; i++) {
    const at = A.gObjectEvents + i * OBJECT_BYTES;
    if (((await e.r8(at)) & 1) === 0 || (await e.r8(at + 8)) !== tpl.lid) continue;
    for (const off of [0x0c, 0x10, 0x14]) { await e.w16(at + off, x + MAP_OFFSET); await e.w16(at + off + 2, y + MAP_OFFSET); }
    await e.w8(at + 6, FACE_UP);
    await e.w8(at + 0x18, DIR_NORTH | (DIR_NORTH << 4));
    await e.w8(at + 0x1d, 1);
  }
}

export default async function (t, states) {
  const [a, b] = [PLACE.pair.a, PLACE.pair.b];
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    const e = d.A;
    const mon = strong(286, [[TACKLE, 35]]);
    await givePokemon(e, { ...mon, slot: 0, count: 2 });
    await givePokemon(e, { ...mon, slot: 1, count: 2 });
    let gym = 0;
    for (const id of gymIds()) if (((await rowFlags(e, id)) & HARD) !== HARD) { gym = id; break; }
    const rick = await templateOf(e, b), calvin = await templateOf(e, a);
    const own = [await rowFlags(e, a), await rowFlags(e, b), gym ? await rowFlags(e, gym) : HARD];
    t.check('both route trainers are on the map and their flags, like a gym trainer\'s, are not already Hard (precondition)',
      !!rick && !!calvin && gym > 0 && own.every((f) => (f & HARD) !== HARD),
      `Calvin ${!!calvin}, Rick ${!!rick}, gym trainer ${gym}; flags ${own.map((f) => f.toString(16))}`);
    if (!rick || !calvin || !gym) return;

    // Rick is the one swapped for the gym trainer: his script, copied, with the other id
    for (let i = 0; i < 64; i++) await e.w8(SCENE_AT + i, await e.r8(rick.script + i));
    await e.w16(SCENE_AT + 2, gym);
    await e.w32(rick.at + 0x10, SCENE_AT);
    const [x, y] = PLACE.trainer.arrive;
    await moveBesideTheSpot(e, rick, x, y + 1);

    for (const [dir, n] of PLACE.trainer.sight) await d.walk(e, dir, n);
    // which of the two is the second opponent is the game's choice: the categories are set once both ids are in, before the battle
    let ids = null, second = 0;
    for (let i = 0; i < 120 && !(await turnSelect(d)); i++) {
      if (!ids) {
        const now = [await e.r16(sym('gTrainerBattleOpponent_A')), await e.r16(sym('gTrainerBattleOpponent_B'))];
        if (now.includes(a) && now.includes(gym)) {
          ids = now; second = now[1];
          const [route, gymLevel] = second === gym ? ['original', 'hard'] : ['hard', 'original'];
          await e.lua(`coop.client:set_rule("ai_cat_route", "${route}"); coop.client:set_rule("ai_cat_gym", "${gymLevel}"); coop.client:set_rule("ai_level", "custom")`);
        }
      }
      await e.press(KEY.A, 4, 4); await d.step(14);
    }
    const select = await d.until(() => turnSelect(d), { max: 3600 });
    await d.step(90);
    const kind = await e.r32(sym('gBattleTypeFlags'));
    t.check('a solo double battle against two different trainers is at its turn selection (precondition)',
      !!ids && select >= 0 && !(await inOverworld(e)) && (kind & TWO_OPPONENTS) !== 0, `opponents ${ids}, battle type ${kind.toString(16)}`);
    if (!ids) return;
    const [first, other] = ids;
    const was = (id) => (id === gym ? own[2] : own[0]);
    const now = [await rowFlags(e, first), await rowFlags(e, other)];
    const hex = `first ${first}: ${was(first).toString(16)} -> ${now[0].toString(16)}; second ${other}: ${was(other).toString(16)} -> ${now[1].toString(16)}`;
    t.check('the first trainer keeps its own flags (its category is Original)', now[0] === was(first), hex);
    t.check('the second trainer (battler 3) takes its own category, Hard', now[1] === ((was(other) | HARD) >>> 0), hex);
  } finally { await d.close(); }
}
