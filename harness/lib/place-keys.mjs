// SPDX-License-Identifier: GPL-3.0-or-later

// Keys the story bench presses while it places a player (harness/lib/story-case.mjs teleport and turn). Pure rules with no game
// access, so tools/place-keys.test.mjs holds them without a ROM.

// The teleport waits for its warp. A closes an arrival message (May's house 1F, the SS Tidal's announcements: the warp script
// cannot start under it). But a trainer that saw the player on its destination tile (`trainer`: a trainer battle is configured,
// gTrainerBattleOpponent_A) starts a battle that belongs to the case, so no key there: A pressed through the sight scene fought
// the battle before the two games were connected and left its move menu open for the next key (Route 109's Simon,
// Mt. Pyre's grunts).
export function teleportPress({ arrived, trainer, free, used }) {
  return !free && !(arrived && trainer) && used >= 60 && used % 30 === 0;
}

// The player object's facing (lib/save.lua Save:position().dir) for each direction key.
export const FACING = { DOWN: 1, UP: 2, LEFT: 3, RIGHT: 4 };

// The turn toward the target (a direction key) only in the overworld with control. Under a scene it moves a cursor instead: in the
// battle's move menu RIGHT picks the second move (Growl for the bench's lead: a battle the bot never wins), in a yes/no UP or DOWN
// changes the answer. And only when the player does not face that way yet: then the key is a step, and in front of a
// coordinate trigger it walks onto the trigger before the games are connected (Rustboro's HelpGetGoodsTrigger3: the scene ran in
// one game alone and its flag never reached the other).
export const turnAllowed = ({ free, dir, face }) => free && dir !== FACING[face];
