return {
  fam = "rr41",
  dex = { 50, 100, 250, 500 },
  rows = {
    { id = "story_ss_ticket", group = "St", shown = "hidden", rule = "S", flags = { "FLAG_GOT_SS_TICKET" } },
    { id = "col_rods", group = "Co", shown = "visible", rule = "S", flags = { "FLAG_GOT_OLD_ROD", "FLAG_GOT_GOOD_ROD", "FLAG_GOT_SUPER_ROD" } },
    { id = "dif_extreme_hack_hardest", group = "Di", shown = "visible", rule = "D", level = "extreme", mode = "hardest", edge = true, label = true },
    { id = "chal_hack_randomlocke", group = "Ch", shown = "visible", rule = "X", preset = "nuzlocke", rnd = true, edge = true },
    { id = "chal_hack_restricted", group = "Ch", shown = "visible", rule = "X", unchanged = true, mode = "restricted", edge = true },
    { id = "fun_min_grinding_clear", group = "Fu", shown = "hidden", rule = "S", mode = "min_grinding", steady = true, edge = true },
  },
}
