// SPDX-License-Identifier: GPL-3.0-or-later

// Movement-type classes of the NPC sync, shared by the generator (tools/gen-tables.mjs writes
// lua/data/[<id>/]npc.lua) and the inventory (tools/npc-scan.mjs). The class is decided from pret's NAME of each movement type, so the
// same rules serve Emerald and FireRed, whose numbering differs after 0x3F (FireRed 0x50 is WANDER_AROUND_SLOWER, Emerald has no 0x50 wander).
//
//   look      the object only turns by itself (LOOK_AROUND, FACE_x_AND_y): diverges in facing (RNG)
//   wander    steps and turns on random rolls (WANDER_*): diverges in tile and facing
//   rotate    turns in a fixed cycle (ROTATE_*): diverges in timing only
//   shuttle   walks back and forth on a line (WALK_UP_AND_DOWN ...): diverges in timing and collisions
//   sequence  walks a fixed four-step cycle (WALK_SEQUENCE_*): as shuttle
//   copy      mirrors the player (COPY_PLAYER*): each game mirrors its own player, never synced
// Everything else is static: it never changes tile or facing by itself (NONE, FACE_dir, in-place animations, INVISIBLE, BERRY_TREE_GROWTH,
// the disguises, BURIED, PLAYER).

export const CLASSES = ['look', 'wander', 'rotate', 'shuttle', 'sequence', 'copy'];
export const SYNCED = ['look', 'wander', 'rotate', 'shuttle', 'sequence'];

// 'WANDER_AROUND' -> 'wander'; null for a static type
export function classOf(name) {
  if (name === 'LOOK_AROUND' || /^FACE_\w+_AND_\w+$/.test(name)) return 'look';
  if (name.startsWith('WANDER_')) return 'wander';
  if (name.startsWith('ROTATE_')) return 'rotate';
  if (/^WALK_(UP|DOWN|LEFT|RIGHT)_AND_(UP|DOWN|LEFT|RIGHT)$/.test(name)) return 'shuttle';
  if (name.startsWith('WALK_SEQUENCE_')) return 'sequence';
  if (name.startsWith('COPY_PLAYER')) return 'copy';
  return null;
}

// "#define MOVEMENT_TYPE_NAME 0x1F" lines of include/constants/event_object_movement.h -> [{ name, id }] in file order
export function parseMovementTypes(headerText) {
  const out = [];
  for (const m of headerText.matchAll(/^\s*#define\s+MOVEMENT_TYPE_(\w+)\s+(0x[0-9A-Fa-f]+|\d+)\b/gm)) out.push({ name: m[1], id: Number(m[2]) });
  return out;
}

// The field-obstacle actions of the NPC sync: the held movements that cut a tree, break a rock and push a boulder (the
// slow walk), by pret's name. Their numbers differ per game (Emerald 0x5B/0x5A and 4..7, FireRed 0x69/0x68 and 0xC..0xF).
export const OBSTACLE_ACTIONS = [
  ['cut_tree', 'CUT_TREE'], ['smash_rock', 'ROCK_SMASH_BREAK'],
  ['push_down', 'WALK_SLOW_DOWN'], ['push_up', 'WALK_SLOW_UP'], ['push_left', 'WALK_SLOW_LEFT'], ['push_right', 'WALK_SLOW_RIGHT'],
  ['exclaim', 'EMOTE_EXCLAMATION_MARK'], // the trainer's "!" when it spots the player (Emerald 0x56, FireRed 0x62)
];

// "#define MOVEMENT_ACTION_NAME 0x5B" lines -> { NAME: id }
export function parseMovementActions(headerText) {
  const out = {};
  for (const m of headerText.matchAll(/^\s*#define\s+MOVEMENT_ACTION_(\w+)\s+(0x[0-9A-Fa-f]+|\d+)\b/gm)) out[m[1]] = Number(m[2]);
  return out;
}

// { look: [ids], ... } and the static ids, from the parsed types
export function groupTypes(types) {
  const by = Object.fromEntries(CLASSES.map((c) => [c, []]));
  const statics = [];
  for (const t of types) {
    const c = classOf(t.name);
    (c ? by[c] : statics).push(t.id);
  }
  return { by, statics };
}

const hex2 = (n) => '0x' + n.toString(16).toUpperCase().padStart(2, '0');

// The generated lua/data/npc.lua text. `header` is the generator's three-line comment block.
// `turning`: "group:map" of each map whose scripts turn its people with the floor (each game's own puzzle, never synced).
export function renderLua(header, types, actions, turning = []) {
  const { by, statics } = groupTypes(types);
  const nameOf = new Map(types.map((t) => [t.id, t.name]));
  let s = header + '-- Class of each object-event movement type (tools/npc-classes.mjs): the NPC sync drives the objects whose template type is in\n';
  s += '-- `synced`; every type in none of the lists is static. Object-event template: movement type at +9.\n';
  s += 'return {\n  classes = {\n';
  for (const c of CLASSES) {
    s += `    ${c} = {\n`;
    for (const id of by[c]) s += `      ${hex2(id)}, -- ${nameOf.get(id)}\n`;
    s += '    },\n';
  }
  s += '  },\n';
  s += `  synced = { ${SYNCED.map((c) => `"${c}"`).join(', ')} },\n`;
  s += `  static_count = ${statics.length}, -- movement types in no class\n`;
  if (actions) {
    s += '  -- held-movement action ids of the field obstacles: a tree cut, a rock broken, a boulder pushed (the slow walk, by direction)\n  actions = {\n';
    for (const [k, n] of OBSTACLE_ACTIONS) {
      if (actions[n] === undefined) throw new Error(`event_object_movement.h: no MOVEMENT_ACTION_${n}`);
      s += `    ${k} = ${hex2(actions[n])}, -- ${n}\n`;
    }
    s += '  },\n';
  }
  if (turning.length) {
    s += '  -- maps whose floor turns its people (moverotatingtileobjects): each game keeps its own arrangement\n  turning = {\n';
    for (const t of turning) s += `    ["${t.key}"] = true, -- ${t.name}\n`;
    s += '  },\n';
  }
  s += '}\n';
  return s;
}
