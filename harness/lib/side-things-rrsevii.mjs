// SPDX-License-Identifier: GPL-3.0-or-later

// The Sevii Islands as Radical Red opens them (harness/walk-people.mjs --group rrsevii): no invitation of Bill's. After the League, with every
// rival of its own beaten, a man in Route 16's house gives the Tri-Pass; then the boats, the lost girl's story and what follows it.
import { flag, giveItem } from './game.mjs';
import { step, talked, walked, walkedBeaten, beside, boats } from './side-things-sevii.mjs';

const CIN = 0x4071, CELIO = 0x4076, CORNER = 0x4079, THREE = 0x407B;
const TRI_PASS = 367, GIVEN = 0x846, RESCUED = 0x2A3;
// the battles and scenes he asks about, in his order
const RIVALS = [0x931, 0x933, 0x1003, 0x950, 0x96C, 0x96D, 0x959, 0x932, 0x934, 0x98D, 0x945, 0x93D, 0x1004, 0x82C];

// he first hands over the Fly machine to who has not got it, and says no more that time
const FLY = 340, withFly = async (e) => giveItem(e, FLY, 1);

// Its first arrival in the forest walks the player three steps on and shuts the start menu (var 5139). Invented: that scene counts as
// seen, by a script in memory (the var is one of the hack's own, outside the save's list), so that a teleport lands where it is told
const FOREST = 'its scene on entering the forest counted as seen; the party healed';
const seenForest = async (e) => {
  await e.lua(`local mb = require("lib.mailbox"); local base = mb.ADDR + mb.OFF.FOLLOW
    local b = string.pack("<BI2I2B", 0x16, 0x5139, 1, 0x02)
    for k = 1, #b do coop.client.env.mem.write8(base + k - 1, b:byte(k)) end
    coop.client.box:send({ cmd = mb.CMD.SCENE, go = base })`);
};

export const THINGS = [
  step({ id: 'rr-pass', leg: 'home', map: 'Route16_House', lid: 1, act: talked, ways: ['turns', 'same', 'late10', 'menu', 'battle', 'town', 'cut', 'reopen'], set: RIVALS, invent: withFly,
    mint: { way: 'turns', leg: 'rrsevii1' }, reached: [CELIO, 1], vars: [[CELIO, 1], [CIN, 4]], flags: { [GIVEN]: 1 }, gain: { bag: { [TRI_PASS]: 1 } } }),
  // one rival still standing: he only says who
  step({ id: 'rr-pass-early', leg: 'home', map: 'Route16_House', lid: 1, act: talked, ways: ['same'], set: RIVALS.filter((f) => f !== 0x1003), invent: withFly, clear: [0x1003], reached: [CELIO, 1], vars: [] }),
  boats({ id: 'rr-boats', leg: 'rrsevii1', x: 1, y: 2, z: 3, ways: ['alone', 'apart', 'same', 'late10', 'late60', 'cancel', 'menu', 'battle', 'town', 'cut', 'reopen'] }),
  step({ id: 'rr-corner', leg: 'rrsevii1', map: 'TwoIsland', at: [39, 9], spots: beside(39, 10, 'UP'), act: walked,
    ways: ['turns', 'same', 'late10', 'town'], mint: { way: 'turns', leg: 'rrsevii2' }, reached: [CORNER, 1], vars: [[CORNER, 1], [THREE, 2]] }),
  step({ id: 'rr-bikers-argue', leg: 'rrsevii2', map: 'ThreeIsland', at: [8, 27], spots: [{ x: 8, y: 28, dir: 'UP' }, { x: 9, y: 28, dir: 'UP' }],
    act: walked, ways: ['turns', 'same', 'late60', 'menu'], mint: { way: 'turns', leg: 'rrsevii3' }, reached: [THREE, 3], vars: [[THREE, 3]] }),
  step({ id: 'rr-bikers-fight', leg: 'rrsevii3', map: 'ThreeIsland', at: [8, 26], spots: [{ x: 8, y: 27, dir: 'UP' }, { x: 9, y: 27, dir: 'UP' }],
    act: walkedBeaten, max: 24000, answers: [true], no: [false], ignore: ['money'], invented: 'the other side at 1 HP; the party healed',
    ways: ['turns', 'noYes', 'turns@lostA', 'same@lostBoth', 'battle'], mint: { way: 'turns', leg: 'rrsevii4' }, reached: [THREE, 4], vars: [[THREE, 4]] }),
  // the girl in the forest, a Mew over her that always gets away, and back to her father
  step({ id: 'rr-lostelle', leg: 'rrsevii4', map: 'ThreeIsland_BerryForest', lid: 1, act: talked, invent: seenForest, invented: FOREST, gain: { bag: { 593: 1 } },
    ways: ['turns', 'same', 'late10', 'cut'], mint: { way: 'turns', leg: 'rrsevii5' }, reached: [CORNER, 3], vars: [[CORNER, 3]], flags: { [RESCUED]: 1 },
    async check({ e, k, problems }) { if (await flag(e, 0x915)) problems.push(`${'AB'[k]}: the scene's own battle switch 915 stays on`); } }),
  step({ id: 'rr-father', leg: 'rrsevii5', map: 'TwoIsland_JoyfulGameCorner', lid: 1, act: talked, ways: ['turns', 'reopen'], reached: [CORNER, 3], vars: [[CORNER, 3]] }),
];
