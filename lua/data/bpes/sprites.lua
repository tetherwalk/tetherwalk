local STEP = { 0, 0, 0, 1, 1, 1, 1, 1, 1 }
local ACRO = { 0, 0, 0, 0, 0, 0, 0, 0, 0, -1, -4, 0, 0, -1, -2, 0, 0, 0, 0, 0, 0, -4, -4, -2, -2, -2, -2 }
local SURF = { 0, -1, 0, -1, 0, -2 }
local FISH = { 0, 0, 1, 0, -5, 1, -1, 0, -1, 1, -5, -8 }
local CROUCH = { { frames = { 11, 12 }, cut = { 26, 28 }, head = 23 } }
local BAG, TOP = { [10] = 12, [11] = 13 }, { [12] = 10, [13] = 11 }

local sheets = {
  { name = "brendan-overworld-normal", addr = 0x0849AC54, size = 0x900, w = 16, h = 32, cut = { 26, 28 }, head = 22, shift = STEP, recolour = BAG },
  { name = "brendan-overworld-running", addr = 0x0849B554, size = 0x900, w = 16, h = 32, cut = { 25, 27 }, head = 22, shift = STEP, recolour = BAG },
  { name = "brendan-overworld-machbike", addr = 0x0849E8B4, size = 0x1200, w = 32, h = 32, cut = { 22, 28 }, head = 21, recolour = BAG },
  { name = "brendan-overworld-acrobike", addr = 0x0849FAB4, size = 0x3600, w = 32, h = 32, cut = { 22, 28 }, head = 21, shift = ACRO, poses = CROUCH, recolour = BAG },
  { name = "brendan-overworld-surfing", addr = 0x0849DCB4, size = 0xC00, w = 32, h = 32, cut = { 26, 28 }, head = 23, shift = SURF, recolour = BAG },
  { name = "brendan-overworld-fieldmove", addr = 0x0849D2B4, size = 0xA00, w = 32, h = 32, cut = { 25, 27 }, head = 22, recolour = BAG },
  { name = "brendan-overworld-fishing", addr = 0x084A30B4, size = 0x1800, w = 32, h = 32, cut = { 26, 28 }, head = 22, shift = FISH, recolour = BAG },
  { name = "brendan-overworld-underwater", addr = 0x084A56B4, size = 0x800, w = 32, h = 32, cut = { 22, 24 }, head = 15, recolour = BAG },
  { name = "brendan-battle-back", addr = 0x08D6647C, size = 0x2000, w = 64, h = 64, cut = { 56, 57, 58, 59, 60, 61, 62, 63 }, head = 40, recolour = BAG },
  { name = "brendan-front", addr = 0x08D61708, lz = true, w = 64, h = 64, cut = { 25, 38, 41, 46, 48, 50, 53, 55 }, head = 23, recolour = BAG },
  { name = "may-overworld-normal", addr = 0x084A66D4, size = 0x900, w = 16, h = 32, cut = { 24, 28 }, head = 22, shift = STEP, recolour = TOP },
  { name = "may-overworld-running", addr = 0x084A6FD4, size = 0x900, w = 16, h = 32, cut = { 25, 27 }, head = 22, shift = STEP, recolour = TOP },
  { name = "may-overworld-machbike", addr = 0x084A8D14, size = 0x1200, w = 32, h = 32, cut = { 22, 28 }, head = 21, recolour = TOP },
  { name = "may-overworld-acrobike", addr = 0x084A9F14, size = 0x3600, w = 32, h = 32, cut = { 22, 28 }, head = 21, shift = ACRO, poses = CROUCH, recolour = TOP },
  { name = "may-overworld-surfing", addr = 0x084AD514, size = 0xC00, w = 32, h = 32, cut = { 26, 28 }, head = 23, shift = SURF, recolour = TOP },
  { name = "may-overworld-fieldmove", addr = 0x084AE114, size = 0xA00, w = 32, h = 32, cut = { 25, 28 }, head = 22, recolour = TOP },
  { name = "may-overworld-fishing", addr = 0x084AEB14, size = 0x1800, w = 32, h = 32, cut = { 24, 28 }, head = 22, shift = FISH, recolour = TOP },
  { name = "may-overworld-underwater", addr = 0x084A5EB4, size = 0x800, w = 32, h = 32, cut = { 22, 24 }, head = 15, recolour = TOP },
  { name = "may-battle-back", addr = 0x08D6847C, size = 0x2000, w = 64, h = 64, cut = { 56, 57, 58, 59, 60, 61, 62, 63 }, head = 44, recolour = TOP },
  { name = "may-front", addr = 0x08D61A54, lz = true, w = 64, h = 64, cut = { 26, 34, 42, 45, 47, 49, 53, 55 }, head = 24, recolour = TOP, cols = { 20, 63 } },
}

local chars = {
  { who = "brendan",
    gfx = { { 0, 0x0850CFB0, 18, { "normal", "running" } }, { 1, 0x0850CFD4, 9, { "machbike" } }, { 2, 0x0850D01C, 12, { "surfing" } },
      { 3, 0x0850D040, 5, { "fieldmove" } }, { 63, 0x0850CFF8, 27, { "acrobike" } }, { 111, 0x0850DF70, 9, { "underwater" } },
      { 137, 0x0850E318, 12, { "fishing" } } },
    spare = { 76, 0x0850DA60 },
    back = { pic = 0, images = 0x0830568C, anims = 0x0830BF30, pal = 0x08D61A2C },
    spare_back = { pic = 4, images = 0x0830571C, anims = 0x0830BF50, pal = 0x08D6612C },
    front = { pic = 71, anims = 0x0830B578, pal = 0x08D61A2C },
    spare_front = { pic = 91, data = 0x08D65E18, anims = 0x0830B5C8, pal = 0x08D6612C } },
  { who = "may",
    gfx = { { 89, 0x0850DC34, 18, { "normal", "running" } }, { 90, 0x0850DC58, 9, { "machbike" } }, { 92, 0x0850DCA0, 12, { "surfing" } },
      { 93, 0x0850DCC4, 5, { "fieldmove" } }, { 91, 0x0850DC7C, 27, { "acrobike" } }, { 112, 0x0850DF94, 9, { "underwater" } },
      { 138, 0x0850E33C, 12, { "fishing" } } },
    spare = { 77, 0x0850DA84 },
    back = { pic = 1, images = 0x083056AC, anims = 0x0830BF38, pal = 0x08D61D54 },
    spare_back = { pic = 5, images = 0x0830573C, anims = 0x0830BF58, pal = 0x08D66454 },
    front = { pic = 72, anims = 0x0830B57C, pal = 0x08D61D54 },
    spare_front = { pic = 92, data = 0x08D66154, anims = 0x0830B5CC, pal = 0x08D66454 } },
}

return {
  partner_gfx = { host = { [0] = 76, [1] = 77 }, guest = { [0] = 76, [1] = 77 } },
  small_rival_pic = { [71] = 91, [72] = 92 },
  sheets = sheets,
  chars = chars,
  GFX_INFO_PTRS = 0x08508C7C, BACK_TEMPLATES = 0x083300B4, BACK_ANIMS = 0x0830BF70, BACK_PALS = 0x0830BFF0,
  FRONT_PICS = 0x0830B8B8, FRONT_PALS = 0x0830BBA0, FRONT_ANIMS = 0x0830B5D0,
}
