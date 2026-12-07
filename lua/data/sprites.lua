local STEP = { 0, 0, 0, 1, 1, 1, 1, 1, 1 }
local ACRO = { 0, 0, 0, 0, 0, 0, 0, 0, 0, -1, -4, 0, 0, -1, -2, 0, 0, 0, 0, 0, 0, -4, -4, -2, -2, -2, -2 }
local SURF = { 0, -1, 0, -1, 0, -2 }
local FISH = { 0, 0, 1, 0, -5, 1, -1, 0, -1, 1, -5, -8 }
local CROUCH = { { frames = { 11, 12 }, cut = { 26, 28 }, head = 23 } }
local BAG, TOP = { [10] = 12, [11] = 13 }, { [12] = 10, [13] = 11 }

local sheets = {
  { name = "brendan-overworld-normal", addr = 0x084975F8, size = 0x900, w = 16, h = 32, cut = { 26, 28 }, head = 22, shift = STEP, recolour = BAG },
  { name = "brendan-overworld-running", addr = 0x08497EF8, size = 0x900, w = 16, h = 32, cut = { 25, 27 }, head = 22, shift = STEP, recolour = BAG },
  { name = "brendan-overworld-machbike", addr = 0x0849B258, size = 0x1200, w = 32, h = 32, cut = { 22, 28 }, head = 21, recolour = BAG },
  { name = "brendan-overworld-acrobike", addr = 0x0849C458, size = 0x3600, w = 32, h = 32, cut = { 22, 28 }, head = 21, shift = ACRO, poses = CROUCH, recolour = BAG },
  { name = "brendan-overworld-surfing", addr = 0x0849A658, size = 0xC00, w = 32, h = 32, cut = { 26, 28 }, head = 23, shift = SURF, recolour = BAG },
  { name = "brendan-overworld-fieldmove", addr = 0x08499C58, size = 0xA00, w = 32, h = 32, cut = { 25, 27 }, head = 22, recolour = BAG },
  { name = "brendan-overworld-fishing", addr = 0x0849FA58, size = 0x1800, w = 32, h = 32, cut = { 26, 28 }, head = 22, shift = FISH, recolour = BAG },
  { name = "brendan-overworld-underwater", addr = 0x084A2058, size = 0x800, w = 32, h = 32, cut = { 22, 24 }, head = 15, recolour = BAG },
  { name = "brendan-battle-back", addr = 0x08D66480, size = 0x2000, w = 64, h = 64, cut = { 56, 57, 58, 59, 60, 61, 62, 63 }, head = 40, recolour = BAG },
  { name = "brendan-front", addr = 0x08D6170C, lz = true, w = 64, h = 64, cut = { 25, 38, 41, 46, 48, 50, 53, 55 }, head = 23, recolour = BAG },
  { name = "may-overworld-normal", addr = 0x084A3078, size = 0x900, w = 16, h = 32, cut = { 24, 28 }, head = 22, shift = STEP, recolour = TOP },
  { name = "may-overworld-running", addr = 0x084A3978, size = 0x900, w = 16, h = 32, cut = { 25, 27 }, head = 22, shift = STEP, recolour = TOP },
  { name = "may-overworld-machbike", addr = 0x084A56B8, size = 0x1200, w = 32, h = 32, cut = { 22, 28 }, head = 21, recolour = TOP },
  { name = "may-overworld-acrobike", addr = 0x084A68B8, size = 0x3600, w = 32, h = 32, cut = { 22, 28 }, head = 21, shift = ACRO, poses = CROUCH, recolour = TOP },
  { name = "may-overworld-surfing", addr = 0x084A9EB8, size = 0xC00, w = 32, h = 32, cut = { 26, 28 }, head = 23, shift = SURF, recolour = TOP },
  { name = "may-overworld-fieldmove", addr = 0x084AAAB8, size = 0xA00, w = 32, h = 32, cut = { 25, 28 }, head = 22, recolour = TOP },
  { name = "may-overworld-fishing", addr = 0x084AB4B8, size = 0x1800, w = 32, h = 32, cut = { 24, 28 }, head = 22, shift = FISH, recolour = TOP },
  { name = "may-overworld-underwater", addr = 0x084A2858, size = 0x800, w = 32, h = 32, cut = { 22, 24 }, head = 15, recolour = TOP },
  { name = "may-battle-back", addr = 0x08D68480, size = 0x2000, w = 64, h = 64, cut = { 56, 57, 58, 59, 60, 61, 62, 63 }, head = 44, recolour = TOP },
  { name = "may-front", addr = 0x08D61A58, lz = true, w = 64, h = 64, cut = { 26, 34, 42, 45, 47, 49, 53, 55 }, head = 24, recolour = TOP, cols = { 20, 63 } },
}

local chars = {
  { who = "brendan",
    gfx = { { 0, 0x08509954, 18, { "normal", "running" } }, { 1, 0x08509978, 9, { "machbike" } }, { 2, 0x085099C0, 12, { "surfing" } },
      { 3, 0x085099E4, 5, { "fieldmove" } }, { 63, 0x0850999C, 27, { "acrobike" } }, { 111, 0x0850A914, 9, { "underwater" } },
      { 137, 0x0850ACBC, 12, { "fishing" } } },
    spare = { 76, 0x0850A404 },
    back = { pic = 0, images = 0x082FF428, anims = 0x08305CCC, pal = 0x08D61A30 },
    spare_back = { pic = 4, images = 0x082FF4B8, anims = 0x08305CEC, pal = 0x08D66130 },
    front = { pic = 71, anims = 0x08305314, pal = 0x08D61A30 },
    spare_front = { pic = 91, data = 0x08D65E1C, anims = 0x08305364, pal = 0x08D66130 } },
  { who = "may",
    gfx = { { 89, 0x0850A5D8, 18, { "normal", "running" } }, { 90, 0x0850A5FC, 9, { "machbike" } }, { 92, 0x0850A644, 12, { "surfing" } },
      { 93, 0x0850A668, 5, { "fieldmove" } }, { 91, 0x0850A620, 27, { "acrobike" } }, { 112, 0x0850A938, 9, { "underwater" } },
      { 138, 0x0850ACE0, 12, { "fishing" } } },
    spare = { 77, 0x0850A428 },
    back = { pic = 1, images = 0x082FF448, anims = 0x08305CD4, pal = 0x08D61D58 },
    spare_back = { pic = 5, images = 0x082FF4D8, anims = 0x08305CF4, pal = 0x08D66458 },
    front = { pic = 72, anims = 0x08305318, pal = 0x08D61D58 },
    spare_front = { pic = 92, data = 0x08D66158, anims = 0x08305368, pal = 0x08D66458 } },
}

return {
  partner_gfx = { host = { [0] = 76, [1] = 77 }, guest = { [0] = 76, [1] = 77 } },
  small_rival_pic = { [71] = 91, [72] = 92 },
  sheets = sheets,
  chars = chars,
  GFX_INFO_PTRS = 0x08505620, BACK_TEMPLATES = 0x08329DF8, BACK_ANIMS = 0x08305D0C, BACK_PALS = 0x08305D8C,
  FRONT_PICS = 0x08305654, FRONT_PALS = 0x0830593C, FRONT_ANIMS = 0x0830536C,
}
