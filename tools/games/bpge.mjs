// SPDX-License-Identifier: GPL-3.0-or-later

// LeafGreen (English) rev0, BPGE: the generators' config (tools/gen-tables.mjs, gen-expected.mjs, gen-pairs.mjs).
// LeafGreen is FireRed's source built with -DLEAFGREEN (pret builds both from one tree), so its config is BPRE's with another
// identity, another `.sym` (pokeleafgreen.sym) and the link version of its own players. Every address that moves comes from
// that `.sym` by pret name; no list here repeats a FireRed address.
import bpre from './bpre.mjs';
import bpee, { tune } from './bpee.mjs';

const config = {
  ...bpre,
  // with the oracle the stub is 20,916 bytes (0x51B4), more than portLayout's 0x5000. This ROM's free tail starts at 0x08EB0E14,
  // so the stub moves down to 0x08EB0E20 (0xFF there, checked).
  // at 20,956 bytes the stub had 4 bytes left in 0x51E0, so the table moves up to 0x08EB8000 (where the LeafGreen and FireRed
  // languages already keep it, port-syms langLayout) and the stub gets 0x71E0. The art starts after the table (lib/art.lua), 0x2000 higher.
  // Nothing new is claimed: our regions still span 0x08EB0E20..0x08FF0000, all 0xFF in rev 0 and rev 1 (the game's last symbol,
  // gBerryCrush_TextWindows_Tilemap, ends at 0x08EB0E14;)
  layout: { ...bpre.portLayout, stubBase: 0x08EB0E20, tableBase: 0x08EB8000, stubMax: 0x71E0 },
  id: 'bpge', code: 'BPGE', revision: 0, target: 'BPGE rev0',
  cli: ' --game bpge',
  pret: { name: 'pokefirered', sym: 'pokeleafgreen.sym' },
  rom: { sha1: '574fa542ffebb14be69902d1d36f1ec0a4afd71e', size: 0x1000000 },
  out: { dir: 'lua/data/bpge', header: 'lua/data/bpge/game_syms.h', pairsDoc: 'trainer-pairings-bpge.md' },
  // gLinkPlayers[].version of LeafGreen's own players is VERSION_LEAF_GREEN (5); FireRed's is 4
  sprites: { ...bpre.sprites, ownVersion: 5 },
};
// the difficulty runner's addresses (tools/games/bpee.mjs tune), not enumerable: bpge1 opts in by itself
Object.defineProperty(config, 'tune', { value: tune });
// the damage oracle (tools/games/bpee.mjs oracle; FireRed's top-of-EWRAM request block is the same in this ROM), which makes Extreme+ capable here
Object.defineProperty(config, 'oracle', { value: bpee.oracle });
export default config;
