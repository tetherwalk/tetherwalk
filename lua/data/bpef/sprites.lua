local STEP = { 0, 0, 0, 1, 1, 1, 1, 1, 1 }
local ACRO = { 0, 0, 0, 0, 0, 0, 0, 0, 0, -1, -4, 0, 0, -1, -2, 0, 0, 0, 0, 0, 0, -4, -4, -2, -2, -2, -2 }
local SURF = { 0, -1, 0, -1, 0, -2 }
local FISH = { 0, 0, 1, 0, -5, 1, -1, 0, -1, 1, -5, -8 }
local CROUCH = { { frames = { 11, 12 }, cut = { 26, 28 }, head = 23 } }
local BAG, TOP = { [10] = 12, [11] = 13 }, { [12] = 10, [13] = 11 }

local sheets = {
  { name = "brendan-overworld-normal", addr = 0x0849C4E4, size = 0x900, w = 16, h = 32, cut = { 26, 28 }, head = 22, shift = STEP, recolour = BAG },
  { name = "brendan-overworld-running", addr = 0x0849CDE4, size = 0x900, w = 16, h = 32, cut = { 25, 27 }, head = 22, shift = STEP, recolour = BAG },
  { name = "brendan-overworld-machbike", addr = 0x084A0144, size = 0x1200, w = 32, h = 32, cut = { 22, 28 }, head = 21, recolour = BAG },
  { name = "brendan-overworld-acrobike", addr = 0x084A1344, size = 0x3600, w = 32, h = 32, cut = { 22, 28 }, head = 21, shift = ACRO, poses = CROUCH, recolour = BAG },
  { name = "brendan-overworld-surfing", addr = 0x0849F544, size = 0xC00, w = 32, h = 32, cut = { 26, 28 }, head = 23, shift = SURF, recolour = BAG },
  { name = "brendan-overworld-fieldmove", addr = 0x0849EB44, size = 0xA00, w = 32, h = 32, cut = { 25, 27 }, head = 22, recolour = BAG },
  { name = "brendan-overworld-fishing", addr = 0x084A4944, size = 0x1800, w = 32, h = 32, cut = { 26, 28 }, head = 22, shift = FISH, recolour = BAG },
  { name = "brendan-overworld-underwater", addr = 0x084A6F44, size = 0x800, w = 32, h = 32, cut = { 22, 24 }, head = 15, recolour = BAG },
  { name = "brendan-battle-back", addr = 0x08D664DC, size = 0x2000, w = 64, h = 64, cut = { 56, 57, 58, 59, 60, 61, 62, 63 }, head = 40, recolour = BAG },
  { name = "brendan-front", addr = 0x08D61768, lz = true, w = 64, h = 64, cut = { 25, 38, 41, 46, 48, 50, 53, 55 }, head = 23, recolour = BAG },
  { name = "may-overworld-normal", addr = 0x084A7F64, size = 0x900, w = 16, h = 32, cut = { 24, 28 }, head = 22, shift = STEP, recolour = TOP },
  { name = "may-overworld-running", addr = 0x084A8864, size = 0x900, w = 16, h = 32, cut = { 25, 27 }, head = 22, shift = STEP, recolour = TOP },
  { name = "may-overworld-machbike", addr = 0x084AA5A4, size = 0x1200, w = 32, h = 32, cut = { 22, 28 }, head = 21, recolour = TOP },
  { name = "may-overworld-acrobike", addr = 0x084AB7A4, size = 0x3600, w = 32, h = 32, cut = { 22, 28 }, head = 21, shift = ACRO, poses = CROUCH, recolour = TOP },
  { name = "may-overworld-surfing", addr = 0x084AEDA4, size = 0xC00, w = 32, h = 32, cut = { 26, 28 }, head = 23, shift = SURF, recolour = TOP },
  { name = "may-overworld-fieldmove", addr = 0x084AF9A4, size = 0xA00, w = 32, h = 32, cut = { 25, 28 }, head = 22, recolour = TOP },
  { name = "may-overworld-fishing", addr = 0x084B03A4, size = 0x1800, w = 32, h = 32, cut = { 24, 28 }, head = 22, shift = FISH, recolour = TOP },
  { name = "may-overworld-underwater", addr = 0x084A7744, size = 0x800, w = 32, h = 32, cut = { 22, 24 }, head = 15, recolour = TOP },
  { name = "may-battle-back", addr = 0x08D684DC, size = 0x2000, w = 64, h = 64, cut = { 56, 57, 58, 59, 60, 61, 62, 63 }, head = 44, recolour = TOP },
  { name = "may-front", addr = 0x08D61AB4, lz = true, w = 64, h = 64, cut = { 26, 34, 42, 45, 47, 49, 53, 55 }, head = 24, recolour = TOP, cols = { 20, 63 } },
}

local chars = {
  { who = "brendan",
    gfx = { { 0, 0x0850E840, 18, { "normal", "running" } }, { 1, 0x0850E864, 9, { "machbike" } }, { 2, 0x0850E8AC, 12, { "surfing" } },
      { 3, 0x0850E8D0, 5, { "fieldmove" } }, { 63, 0x0850E888, 27, { "acrobike" } }, { 111, 0x0850F800, 9, { "underwater" } },
      { 137, 0x0850FBA8, 12, { "fishing" } } },
    spare = { 76, 0x0850F2F0 },
    back = { pic = 0, images = 0x08306F58, anims = 0x0830D7FC, pal = 0x08D61A8C },
    spare_back = { pic = 4, images = 0x08306FE8, anims = 0x0830D81C, pal = 0x08D6618C },
    front = { pic = 71, anims = 0x0830CE44, pal = 0x08D61A8C },
    spare_front = { pic = 91, data = 0x08D65E78, anims = 0x0830CE94, pal = 0x08D6618C } },
  { who = "may",
    gfx = { { 89, 0x0850F4C4, 18, { "normal", "running" } }, { 90, 0x0850F4E8, 9, { "machbike" } }, { 92, 0x0850F530, 12, { "surfing" } },
      { 93, 0x0850F554, 5, { "fieldmove" } }, { 91, 0x0850F50C, 27, { "acrobike" } }, { 112, 0x0850F824, 9, { "underwater" } },
      { 138, 0x0850FBCC, 12, { "fishing" } } },
    spare = { 77, 0x0850F314 },
    back = { pic = 1, images = 0x08306F78, anims = 0x0830D804, pal = 0x08D61DB4 },
    spare_back = { pic = 5, images = 0x08307008, anims = 0x0830D824, pal = 0x08D664B4 },
    front = { pic = 72, anims = 0x0830CE48, pal = 0x08D61DB4 },
    spare_front = { pic = 92, data = 0x08D661B4, anims = 0x0830CE98, pal = 0x08D664B4 } },
}

return {
  partner_gfx = { host = { [0] = 76, [1] = 77 }, guest = { [0] = 76, [1] = 77 } },
  small_rival_pic = { [71] = 91, [72] = 92 },
  sheets = sheets,
  chars = chars,
  GFX_INFO_PTRS = 0x0850A50C, BACK_TEMPLATES = 0x08331968, BACK_ANIMS = 0x0830D83C, BACK_PALS = 0x0830D8BC,
  FRONT_PICS = 0x0830D184, FRONT_PALS = 0x0830D46C, FRONT_ANIMS = 0x0830CE9C,
}
