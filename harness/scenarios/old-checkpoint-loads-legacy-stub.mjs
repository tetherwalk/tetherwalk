// SPDX-License-Identifier: GPL-3.0-or-later

// old-checkpoint-loads-legacy-stub: old-checkpoint-loads with the Lua of fec88fbf (stub version 25, entry 0x8e3fc11 on Spanish Emerald): its joint checkpoint
// is migrated and loads in both games once both apps are updated.
import { REC } from '../lib/addr.mjs';
import { run } from './old-checkpoint-loads.mjs';

export const title = 'checkpoints across builds: a joint checkpoint of an older build (fec88fbf, stub v25) is migrated and loads in both games';

// fec88fbf plays English and Spanish Emerald only: FireRed had data but no stub yet, so that build says "Patch not
// loaded" there and takes no checkpoint; the hacks and the other languages came later.
export function skip() {
  if (!['bpee', 'bpes'].includes(REC.id)) return `fec88fbf plays English and Spanish Emerald only; the active ROM is ${REC.id}`;
  return undefined;
}

export default (t, states) => run(t, states, 'fec88fbf');
