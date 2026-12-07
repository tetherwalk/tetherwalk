// SPDX-License-Identifier: GPL-3.0-or-later

// the national Pokedex numbers of the legendary Pokemon
// that `col_legendary` looks for among the owned bits (lua/lib/achieve.lua). Emitted as the top-level list `legend_dex` of every
// lua/data/<id>/symbols.lua. Nothing here is an address; `flags.legend` is not usable (flags, with "defeated" mixed with "hide").
const range = (a, b) => Array.from({ length: b - a + 1 }, (_, i) => a + i);

// Generations 1 to 3 (bpee, bpre and their languages): the birds, Mewtwo, Mew, the beasts, Lugia, Ho-Oh, Celebi, the Regis, the
// Weather trio's dragons, Jirachi and Deoxys
export const LEGEND_GEN3 = [144, 145, 146, 150, 151, 243, 244, 245, 249, 250, 251, ...range(377, 386)];
export const LEGEND_CFRU = [...LEGEND_GEN3, ...range(480, 493), 494, ...range(638, 649), ...range(716, 721), ...range(785, 792), ...range(800, 802), 807];

export const legendLine = (list) => `  legend_dex = { ${list.join(', ')} }, -- national numbers of the legendaries (tools/games/legend-dex.mjs; lib/achieve.lua col_legendary)\n`;
