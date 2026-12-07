// SPDX-License-Identifier: GPL-3.0-or-later

// The FireRed rev 0 reference build for the CFRU hack (Radical Red): pret's pokefirered tree and
// its pokefirered.sym (reference only, never copied), and the FireRed English rev 0 dump the hack's patch is applied to. Not a ROM
// anyone plays: a private generator runs tools/gen-tables.mjs with this config into a temporary folder, so the reference data
// come from pret's own symbols, and then keeps every address in place (a CFRU hack keeps FireRed's code at FireRed's addresses,
// (tools/keep-match.mjs) instead of moving it with tools/sig-match.mjs.
//
// It is FireRed's own config (tools/games/bpre.mjs) with the output folder changed: the generated files never enter the
// repository. The pret trees are $PRET_DIR/pokefirered and $PRET_DIR/pokefirered-sym (the folders check.sh names).
// Undo: delete this file and the fr0 entry in tools/games/index.mjs.
import { homedir } from 'node:os';
import { join } from 'node:path';
import bpre from './bpre.mjs';

const pret = process.env.PRET_DIR ?? join(homedir(), '.cache', 'pret');

const out = process.env.FR0_OUT ?? '.local-fr0';

// The CFRU hacks use the 'own' rule for Oak's lab (the rival counters each player's own pick, no shared third ball) and have no
// rival var (0x40C2 may be the hack's own), so the reference drops both.
const { gate_value, rival_window, rival_sites, ...ownPicks } = { ...bpre.story.picks, rival: 'own' }; // eslint-disable-line no-unused-vars
const config = {
  ...bpre,
  story: { ...bpre.story, picks: ownPicks },
  consts: bpre.consts.filter((e) => (typeof e === 'string' ? e : e[0]) !== 'VAR_COOP_RIVAL'),
  id: 'fr0', target: 'FireRed rev 0 reference (pret pokefirered)',
  rom: bpre.rom,
  // the pret trees (tools/gen-tables.mjs takes the source tree and the tree that holds pokefirered.sym); the image the reference is
  // read from is the base dump itself (the hack's $COOP_ROM), so there is no `gba` here
  engine: { dir: join(pret, 'pokefirered'), symDir: join(pret, 'pokefirered-sym'), sym: join(pret, 'pokefirered-sym', bpre.pret.sym), gba: null, name: 'pokefirered rev 0', version: 'FireRed rev 0' },
  out: { dir: out, header: `${out}/game_syms.h` },
};
// the damage oracle's names (tools/games/bpre.mjs oracle). Not enumerable, as in bpre.mjs. The reference carries them so
// a private generator can resolve each one in a closed build that opts in (rr41: patches/oracle.c, the CFRU variant); a closed build
// without an oracle of its own still gets the names, which stay data it never reads.
Object.defineProperty(config, 'oracle', { value: bpre.oracle });
export default config;
