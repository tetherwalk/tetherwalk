// SPDX-License-Identifier: GPL-3.0-or-later

// LeafGreen (English) rev1, BPGE: the generators' config. Same source as rev0 with pret's rev1 build: every address that moves
// comes from pokeleafgreen_rev1.sym by pret name; no list here repeats a LeafGreen address.
import bpge from './bpge.mjs';
import bpee, { tune } from './bpee.mjs';

const config = {
  ...bpge,
  id: 'bpge1', code: 'BPGE', revision: 1, target: 'BPGE rev1',
  cli: ' --game bpge1',
  pret: { name: 'pokefirered', sym: 'pokeleafgreen_rev1.sym' },
  rom: { sha1: '7862c67bdecbe21d1d69ce082ce34327e1c6ed5e', size: 0x1000000 },
  out: { dir: 'lua/data/bpge1', header: 'lua/data/bpge1/game_syms.h', pairsDoc: 'trainer-pairings-bpge1.md' },
};
// the difficulty runner's addresses (tools/games/bpee.mjs tune)
Object.defineProperty(config, 'tune', { value: tune });
// the damage oracle (tools/games/bpee.mjs oracle; FireRed's top-of-EWRAM request block is the same in this ROM), which makes Extreme+ capable here
Object.defineProperty(config, 'oracle', { value: bpee.oracle });
export default config;
