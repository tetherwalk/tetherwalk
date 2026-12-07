local STEP = { 0, 0, 0, 1, 1, 1, 1, 1, 1 }
local ACRO = { 0, 0, 0, 0, 0, 0, 0, 0, 0, -1, -4, 0, 0, -1, -2, 0, 0, 0, 0, 0, 0, -4, -4, -2, -2, -2, -2 }
local SURF = { 0, -1, 0, -1, 0, -2 }
local FISH = { 0, 0, 1, 0, -5, 1, -1, 0, -1, 1, -5, -8 }
local CROUCH = { { frames = { 11, 12 }, cut = { 26, 28 }, head = 23 } }
local BAG, TOP = { [10] = 12, [11] = 13 }, { [12] = 10, [13] = 11 }

local sheets = {
  { name = "brendan-overworld-normal", addr = 0x084A9328, size = 0x900, w = 16, h = 32, cut = { 26, 28 }, head = 22, shift = STEP, recolour = BAG },
  { name = "brendan-overworld-running", addr = 0x084A9C28, size = 0x900, w = 16, h = 32, cut = { 25, 27 }, head = 22, shift = STEP, recolour = BAG },
  { name = "brendan-overworld-machbike", addr = 0x084ACF88, size = 0x1200, w = 32, h = 32, cut = { 22, 28 }, head = 21, recolour = BAG },
  { name = "brendan-overworld-acrobike", addr = 0x084AE188, size = 0x3600, w = 32, h = 32, cut = { 22, 28 }, head = 21, shift = ACRO, poses = CROUCH, recolour = BAG },
  { name = "brendan-overworld-surfing", addr = 0x084AC388, size = 0xC00, w = 32, h = 32, cut = { 26, 28 }, head = 23, shift = SURF, recolour = BAG },
  { name = "brendan-overworld-fieldmove", addr = 0x084AB988, size = 0xA00, w = 32, h = 32, cut = { 25, 27 }, head = 22, recolour = BAG },
  { name = "brendan-overworld-fishing", addr = 0x084B1788, size = 0x1800, w = 32, h = 32, cut = { 26, 28 }, head = 22, shift = FISH, recolour = BAG },
  { name = "brendan-overworld-underwater", addr = 0x084B3D88, size = 0x800, w = 32, h = 32, cut = { 22, 24 }, head = 15, recolour = BAG },
  { name = "brendan-battle-back", addr = 0x08D664F0, size = 0x2000, w = 64, h = 64, cut = { 56, 57, 58, 59, 60, 61, 62, 63 }, head = 40, recolour = BAG },
  { name = "brendan-front", addr = 0x08D6177C, lz = true, w = 64, h = 64, cut = { 25, 38, 41, 46, 48, 50, 53, 55 }, head = 23, recolour = BAG },
  { name = "may-overworld-normal", addr = 0x084B4DA8, size = 0x900, w = 16, h = 32, cut = { 24, 28 }, head = 22, shift = STEP, recolour = TOP },
  { name = "may-overworld-running", addr = 0x084B56A8, size = 0x900, w = 16, h = 32, cut = { 25, 27 }, head = 22, shift = STEP, recolour = TOP },
  { name = "may-overworld-machbike", addr = 0x084B73E8, size = 0x1200, w = 32, h = 32, cut = { 22, 28 }, head = 21, recolour = TOP },
  { name = "may-overworld-acrobike", addr = 0x084B85E8, size = 0x3600, w = 32, h = 32, cut = { 22, 28 }, head = 21, shift = ACRO, poses = CROUCH, recolour = TOP },
  { name = "may-overworld-surfing", addr = 0x084BBBE8, size = 0xC00, w = 32, h = 32, cut = { 26, 28 }, head = 23, shift = SURF, recolour = TOP },
  { name = "may-overworld-fieldmove", addr = 0x084BC7E8, size = 0xA00, w = 32, h = 32, cut = { 25, 28 }, head = 22, recolour = TOP },
  { name = "may-overworld-fishing", addr = 0x084BD1E8, size = 0x1800, w = 32, h = 32, cut = { 24, 28 }, head = 22, shift = FISH, recolour = TOP },
  { name = "may-overworld-underwater", addr = 0x084B4588, size = 0x800, w = 32, h = 32, cut = { 22, 24 }, head = 15, recolour = TOP },
  { name = "may-battle-back", addr = 0x08D684F0, size = 0x2000, w = 64, h = 64, cut = { 56, 57, 58, 59, 60, 61, 62, 63 }, head = 44, recolour = TOP },
  { name = "may-front", addr = 0x08D61AC8, lz = true, w = 64, h = 64, cut = { 26, 34, 42, 45, 47, 49, 53, 55 }, head = 24, recolour = TOP, cols = { 20, 63 } },
}

local chars = {
  { who = "brendan",
    gfx = { { 0, 0x0851B684, 18, { "normal", "running" } }, { 1, 0x0851B6A8, 9, { "machbike" } }, { 2, 0x0851B6F0, 12, { "surfing" } },
      { 3, 0x0851B714, 5, { "fieldmove" } }, { 63, 0x0851B6CC, 27, { "acrobike" } }, { 111, 0x0851C644, 9, { "underwater" } },
      { 137, 0x0851C9EC, 12, { "fishing" } } },
    spare = { 76, 0x0851C134 },
    back = { pic = 0, images = 0x08313D98, anims = 0x0831A63C, pal = 0x08D61AA0 },
    spare_back = { pic = 4, images = 0x08313E28, anims = 0x0831A65C, pal = 0x08D661A0 },
    front = { pic = 71, anims = 0x08319C84, pal = 0x08D61AA0 },
    spare_front = { pic = 91, data = 0x08D65E8C, anims = 0x08319CD4, pal = 0x08D661A0 } },
  { who = "may",
    gfx = { { 89, 0x0851C308, 18, { "normal", "running" } }, { 90, 0x0851C32C, 9, { "machbike" } }, { 92, 0x0851C374, 12, { "surfing" } },
      { 93, 0x0851C398, 5, { "fieldmove" } }, { 91, 0x0851C350, 27, { "acrobike" } }, { 112, 0x0851C668, 9, { "underwater" } },
      { 138, 0x0851CA10, 12, { "fishing" } } },
    spare = { 77, 0x0851C158 },
    back = { pic = 1, images = 0x08313DB8, anims = 0x0831A644, pal = 0x08D61DC8 },
    spare_back = { pic = 5, images = 0x08313E48, anims = 0x0831A664, pal = 0x08D664C8 },
    front = { pic = 72, anims = 0x08319C88, pal = 0x08D61DC8 },
    spare_front = { pic = 92, data = 0x08D661C8, anims = 0x08319CD8, pal = 0x08D664C8 } },
}

return {
  partner_gfx = { host = { [0] = 76, [1] = 77 }, guest = { [0] = 76, [1] = 77 } },
  small_rival_pic = { [71] = 91, [72] = 92 },
  sheets = sheets,
  chars = chars,
  GFX_INFO_PTRS = 0x08517350, BACK_TEMPLATES = 0x0833E7B8, BACK_ANIMS = 0x0831A67C, BACK_PALS = 0x0831A6FC,
  FRONT_PICS = 0x08319FC4, FRONT_PALS = 0x0831A2AC, FRONT_ANIMS = 0x08319CDC,
}
