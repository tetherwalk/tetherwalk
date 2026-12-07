local STEP = { 0, 0, 0, 1, 1, 1, 1, 1, 1 }
local ACRO = { 0, 0, 0, 0, 0, 0, 0, 0, 0, -1, -4, 0, 0, -1, -2, 0, 0, 0, 0, 0, 0, -4, -4, -2, -2, -2, -2 }
local SURF = { 0, -1, 0, -1, 0, -2 }
local FISH = { 0, 0, 1, 0, -5, 1, -1, 0, -1, 1, -5, -8 }
local CROUCH = { { frames = { 11, 12 }, cut = { 26, 28 }, head = 23 } }
local BAG, TOP = { [10] = 12, [11] = 13 }, { [12] = 10, [13] = 11 }

local sheets = {
  { name = "brendan-overworld-normal", addr = 0x0849433C, size = 0x900, w = 16, h = 32, cut = { 26, 28 }, head = 22, shift = STEP, recolour = BAG },
  { name = "brendan-overworld-running", addr = 0x08494C3C, size = 0x900, w = 16, h = 32, cut = { 25, 27 }, head = 22, shift = STEP, recolour = BAG },
  { name = "brendan-overworld-machbike", addr = 0x08497F9C, size = 0x1200, w = 32, h = 32, cut = { 22, 28 }, head = 21, recolour = BAG },
  { name = "brendan-overworld-acrobike", addr = 0x0849919C, size = 0x3600, w = 32, h = 32, cut = { 22, 28 }, head = 21, shift = ACRO, poses = CROUCH, recolour = BAG },
  { name = "brendan-overworld-surfing", addr = 0x0849739C, size = 0xC00, w = 32, h = 32, cut = { 26, 28 }, head = 23, shift = SURF, recolour = BAG },
  { name = "brendan-overworld-fieldmove", addr = 0x0849699C, size = 0xA00, w = 32, h = 32, cut = { 25, 27 }, head = 22, recolour = BAG },
  { name = "brendan-overworld-fishing", addr = 0x0849C79C, size = 0x1800, w = 32, h = 32, cut = { 26, 28 }, head = 22, shift = FISH, recolour = BAG },
  { name = "brendan-overworld-underwater", addr = 0x0849ED9C, size = 0x800, w = 32, h = 32, cut = { 22, 24 }, head = 15, recolour = BAG },
  { name = "brendan-battle-back", addr = 0x08D664C0, size = 0x2000, w = 64, h = 64, cut = { 56, 57, 58, 59, 60, 61, 62, 63 }, head = 40, recolour = BAG },
  { name = "brendan-front", addr = 0x08D6174C, lz = true, w = 64, h = 64, cut = { 25, 38, 41, 46, 48, 50, 53, 55 }, head = 23, recolour = BAG },
  { name = "may-overworld-normal", addr = 0x0849FDBC, size = 0x900, w = 16, h = 32, cut = { 24, 28 }, head = 22, shift = STEP, recolour = TOP },
  { name = "may-overworld-running", addr = 0x084A06BC, size = 0x900, w = 16, h = 32, cut = { 25, 27 }, head = 22, shift = STEP, recolour = TOP },
  { name = "may-overworld-machbike", addr = 0x084A23FC, size = 0x1200, w = 32, h = 32, cut = { 22, 28 }, head = 21, recolour = TOP },
  { name = "may-overworld-acrobike", addr = 0x084A35FC, size = 0x3600, w = 32, h = 32, cut = { 22, 28 }, head = 21, shift = ACRO, poses = CROUCH, recolour = TOP },
  { name = "may-overworld-surfing", addr = 0x084A6BFC, size = 0xC00, w = 32, h = 32, cut = { 26, 28 }, head = 23, shift = SURF, recolour = TOP },
  { name = "may-overworld-fieldmove", addr = 0x084A77FC, size = 0xA00, w = 32, h = 32, cut = { 25, 28 }, head = 22, recolour = TOP },
  { name = "may-overworld-fishing", addr = 0x084A81FC, size = 0x1800, w = 32, h = 32, cut = { 24, 28 }, head = 22, shift = FISH, recolour = TOP },
  { name = "may-overworld-underwater", addr = 0x0849F59C, size = 0x800, w = 32, h = 32, cut = { 22, 24 }, head = 15, recolour = TOP },
  { name = "may-battle-back", addr = 0x08D684C0, size = 0x2000, w = 64, h = 64, cut = { 56, 57, 58, 59, 60, 61, 62, 63 }, head = 44, recolour = TOP },
  { name = "may-front", addr = 0x08D61A98, lz = true, w = 64, h = 64, cut = { 26, 34, 42, 45, 47, 49, 53, 55 }, head = 24, recolour = TOP, cols = { 20, 63 } },
}

local chars = {
  { who = "brendan",
    gfx = { { 0, 0x08506698, 18, { "normal", "running" } }, { 1, 0x085066BC, 9, { "machbike" } }, { 2, 0x08506704, 12, { "surfing" } },
      { 3, 0x08506728, 5, { "fieldmove" } }, { 63, 0x085066E0, 27, { "acrobike" } }, { 111, 0x08507658, 9, { "underwater" } },
      { 137, 0x08507A00, 12, { "fishing" } } },
    spare = { 76, 0x08507148 },
    back = { pic = 0, images = 0x082FEDEC, anims = 0x08305690, pal = 0x08D61A70 },
    spare_back = { pic = 4, images = 0x082FEE7C, anims = 0x083056B0, pal = 0x08D66170 },
    front = { pic = 71, anims = 0x08304CD8, pal = 0x08D61A70 },
    spare_front = { pic = 91, data = 0x08D65E5C, anims = 0x08304D28, pal = 0x08D66170 } },
  { who = "may",
    gfx = { { 89, 0x0850731C, 18, { "normal", "running" } }, { 90, 0x08507340, 9, { "machbike" } }, { 92, 0x08507388, 12, { "surfing" } },
      { 93, 0x085073AC, 5, { "fieldmove" } }, { 91, 0x08507364, 27, { "acrobike" } }, { 112, 0x0850767C, 9, { "underwater" } },
      { 138, 0x08507A24, 12, { "fishing" } } },
    spare = { 77, 0x0850716C },
    back = { pic = 1, images = 0x082FEE0C, anims = 0x08305698, pal = 0x08D61D98 },
    spare_back = { pic = 5, images = 0x082FEE9C, anims = 0x083056B8, pal = 0x08D66498 },
    front = { pic = 72, anims = 0x08304CDC, pal = 0x08D61D98 },
    spare_front = { pic = 92, data = 0x08D66198, anims = 0x08304D2C, pal = 0x08D66498 } },
}

return {
  partner_gfx = { host = { [0] = 76, [1] = 77 }, guest = { [0] = 76, [1] = 77 } },
  small_rival_pic = { [71] = 91, [72] = 92 },
  sheets = sheets,
  chars = chars,
  GFX_INFO_PTRS = 0x08502364, BACK_TEMPLATES = 0x083297F8, BACK_ANIMS = 0x083056D0, BACK_PALS = 0x08305750,
  FRONT_PICS = 0x08305018, FRONT_PALS = 0x08305300, FRONT_ANIMS = 0x08304D30,
}
