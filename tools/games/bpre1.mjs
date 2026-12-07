// SPDX-License-Identifier: GPL-3.0-or-later

// FireRed (English) rev1, BPRE: the generators' config. Same source as rev0 with pret's rev1 build: every address that moves
// comes from pokefirered_rev1.sym by pret name; no list here repeats a FireRed address.
import bpre from './bpre.mjs';
import bpee, { tune } from './bpee.mjs';

const config = {
  ...bpre,
  layout: bpre.layout, // with the oracle the stub is 20.9 KB; rev1's free tail starts at 0x08EB0B20 like rev0's, so it takes rev0's place (0x08EB0C00; 0x7400)
  id: 'bpre1', code: 'BPRE', revision: 1, target: 'BPRE rev1',
  cli: ' --game bpre1',
  pret: { name: 'pokefirered', sym: 'pokefirered_rev1.sym' },
  rom: { sha1: 'dd5945db9b930750cb39d00c84da8571feebf417', size: 0x1000000 },
  out: { dir: 'lua/data/bpre1', header: 'lua/data/bpre1/game_syms.h', pairsDoc: 'trainer-pairings-bpre1.md' },
};
// the difficulty runner's addresses (tools/games/bpee.mjs tune)
Object.defineProperty(config, 'tune', { value: tune });
// the damage oracle (tools/games/bpee.mjs oracle; FireRed's top-of-EWRAM request block is the same in this ROM), which makes Extreme+ capable here
Object.defineProperty(config, 'oracle', { value: bpee.oracle });
export default config;
