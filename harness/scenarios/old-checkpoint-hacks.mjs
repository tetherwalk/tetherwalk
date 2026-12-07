// SPDX-License-Identifier: GPL-3.0-or-later

// old-checkpoint-hacks: old-checkpoint-loads on the CFRU hack the release offers. An older build of the mod,
// the Lua of an earlier commit (the first one that supported the hack), takes a joint checkpoint;
// both apps are updated; this build loads it (migrated) or, if it cannot be done safely, refuses it cleanly. The checks are old-checkpoint-loads's.
import { REC } from '../lib/addr.mjs';
import { run } from './old-checkpoint-loads.mjs';

export const title = 'checkpoints across builds on Radical Red: the checkpoint of the build that merged the hack loads in both games';

// The old build to pin per hack
export const OLD = { rr41: 'b22fca32' };

export function skip() {
  if (!OLD[REC.id]) return `old-checkpoint-hacks pins a past build for Radical Red only; the active ROM is ${REC.id}`;
  return undefined;
}

export default (t, states) => run(t, states, OLD[REC.id]);
