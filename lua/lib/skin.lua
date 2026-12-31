-- SPDX-License-Identifier: GPL-3.0-or-later

-- The look each player gives their own character (personal settings own_skin, own_clothes, own_hair): the character's own palettes
-- with a few colours changed, in the in-memory ROM. No drawing is touched and nothing is written while nobody has chosen a tone.
--
-- Mine: the map palette the engine loads for my character (its entry in the table of map palettes, and its reflection's), my back
-- picture's and, where the game has one, my front picture's.
-- The partner's: their back picture (the spare one of lib/art.lua) and, on the map, a palette place of their own. The partner is drawn
-- with my character's palette in the player's place, so while the two looks are the same there is nothing to do. When they differ, the
-- partner's graphics info is copied with a palette tag no character on any map uses (TAG) and the place the engine keeps for special
-- objects (PLACE_SPECIAL, reloaded each time such an object appears). If the map has another character in that place, the partner is
-- drawn as before, with my character's palette.
--
-- The clothes colour (own_clothes) goes the same way: the palette places of the garments take another hue. A look is a tone, a
-- clothes colour or both.
--
-- The hair colour (own_hair) too, only for the characters whose hair has palette places of its own (HAIR): May and Leaf. Brendan's
-- hair is drawn in the outline's black and the outfit's navy, and Red's in the colour that outlines his cap and bag, so theirs stays.
--
-- A room for three has that one spare place for two partners (the other places of the map are its characters', their reflections',
-- and the field effects'), so the map shows their look while both chose the same one, and otherwise draws them in the game's own
-- colours: never in mine, never one in the other's. In battle each picture wears its own player's look.
--
-- Only for the characters whose drawings and palettes are the ones KNOWN lists (the games' own): a mod with other characters has
-- other colours in those places, so there the setting does nothing.
local loader = require("lib.loader")
local art = require("lib.art")
local rom = require("lib.rom")
local sprites = require("data.sprites")

local M = {}

-- Red, green and blue (of 32) and how far towards white (of 32). The number travels to the partner (docs/protocol.md, pos `k`).
M.TONES = { light = { 32, 32, 32, 10, k = 1 }, tan = { 29, 26, 23, 0, k = 2 }, brown = { 24, 19, 16, 0, k = 3 }, dark = { 18, 14, 13, 0, k = 4 } }
local BY_K = {}
for _, tone in pairs(M.TONES) do BY_K[tone.k] = tone end

-- The hue of a clothes colour: red, green and blue (of 32), the strongest at 32. The number travels to the partner (pos `c`).
-- 6 to 8 came after alpha 4, whose games draw their own colours for a number they do not know.
M.CLOTHES = { red = { 32, 3, 2, k = 1 }, blue = { 3, 12, 32, k = 2 }, green = { 4, 32, 6, k = 3 }, yellow = { 32, 27, 0, k = 4 }, purple = { 22, 3, 32, k = 5 },
  orange = { 32, 16, 0, k = 6 }, pink = { 32, 8, 20, k = 7 }, teal = { 2, 28, 25, k = 8 } }
local HUE_BY_K = {}
for _, hue in pairs(M.CLOTHES) do HUE_BY_K[hue.k] = hue end

-- A hair colour: red, green and blue (0 to 31) of the lightest hair colour; the others keep their share of it. The number travels
-- to the partner (pos `h`).
M.HAIRS = { black = { 8, 8, 10, k = 1 }, blond = { 31, 26, 11, k = 2 }, red = { 29, 11, 4, k = 3 }, blue = { 9, 14, 30, k = 4 }, silver = { 27, 28, 30, k = 5 } }
local HAIR_BY_K = {}
for _, hair in pairs(M.HAIRS) do HAIR_BY_K[hair.k] = hair end
local LOOKS = {} -- a tone, clothes and hair together, one table each, so two looks compare with ==

M.TAG, M.TAG_REFLECTION, M.PLACE_SPECIAL = 0x110B, 0x110C, 10
-- A second partner with a look of their own takes the place of the special objects' reflection. The game fills it itself with the
-- palette of TAG_REFLECTION each time it loads TAG (gReflectionEffectPaletteMap maps the place to itself), so that is what is
-- repointed: no palette is written by the module. THIRD marks such a partner's look number.
M.PLACE_THIRD, M.THIRD = 11, 1 << 23
M.CHAR = 1024 -- added to a look's number when it is worn by the other character (M.as); above every look's own number
M.SPAN = 2048 -- above those: the second place's look is counted in steps of this
local TAG_FIRST, TAG_LAST = 0x1100, 0x11FF
local INFO = 0x24        -- struct ObjectEventGraphicsInfo
local MAGIC = "TWSK"
M.BASE, M.SIZE = art.LIMIT, art.SKIN_SIZE -- this module's place: the free ROM lib/art.lua leaves at the end of its own
local GHOST = M.BASE + #MAGIC -- the partner's graphics info
local FIRST = GHOST + 2 * INFO

-- Checksum of a character's drawings and palettes -> the palette places that are skin
M.KNOWN = {
  [8062785] = { 1, 2, 3 }, [16208516] = { 1, 2, 3 }, -- Emerald's two
  [11620066] = { 2, 3 }, [7302309] = { 2, 3 },       -- FireRed and LeafGreen's two
}
-- The same checksum -> the palette places that are clothes, the same ones in the map, reflection, back and front palettes. Emerald's
-- green and red pairs (cap or bandana, bag, top; lib/art.lua swaps the two pairs on the small sheets, so both take the colour);
-- FireRed and LeafGreen's red pair (cap, hat band, vest, skirt).
M.GARMENT = {
  [8062785] = { 10, 11, 12, 13 }, [16208516] = { 10, 11, 12, 13 },
  [11620066] = { 11, 12 }, [7302309] = { 11, 12 },
}
-- The same checksum -> the palette places that are hair, for the characters that have them (May, Leaf); the darker ones also shade a
-- few outlines next to it, which take the colour with it.
M.HAIR = { [16208516] = { 4, 7, 8 }, [7302309] = { 1, 4, 8 } }

--- A palette (16 colours, two bytes each) in a tone.
---@param pal string
---@param tone table? one of M.TONES
---@param skin integer[] palette places that are skin
---@return string
function M.toned(pal, tone, skin)
  if not tone then return pal end
  local c = { string.unpack("<" .. ("I2"):rep(#pal // 2), pal) }
  c[#c] = nil
  for _, i in ipairs(skin) do
    local out = 0
    for n = 0, 2 do
      local v = (c[i + 1] >> (5 * n) & 31) * tone[n + 1] >> 5
      out = out | v + ((31 - v) * tone[4] >> 5) << (5 * n)
    end
    c[i + 1] = out
  end
  return string.pack("<" .. ("I2"):rep(#c), table.unpack(c))
end

--- A palette with the colours at `places` in a hue: each keeps its strongest and weakest channel, so the shading stays and a white
--- or a grey stays what it is.
---@param pal string
---@param hue table? one of M.CLOTHES
---@param places integer[]
---@return string
function M.dyed(pal, hue, places)
  if not hue then return pal end
  local c = { string.unpack("<" .. ("I2"):rep(#pal // 2), pal) }
  c[#c] = nil
  for _, i in ipairs(places) do
    local r, g, b = c[i + 1] & 31, c[i + 1] >> 5 & 31, c[i + 1] >> 10 & 31
    local hi, lo = math.max(r, g, b), math.min(r, g, b)
    local out = 0
    for n = 0, 2 do out = out | lo + ((hi - lo) * hue[n + 1] >> 5) << (5 * n) end
    c[i + 1] = out
  end
  return string.pack("<" .. ("I2"):rep(#c), table.unpack(c))
end

--- A palette with the colours at `places` as hair of another colour: the lightest of them takes it whole, the others as much
--- less as they were darker. A reflection's palette keeps what sets it apart from the map's.
---@param pal string
---@param hair table? one of M.HAIRS
---@param places integer[]? nil: this character's hair stays
---@param plain string? the map palette `pal` is the reflection of
---@return string
function M.haired(pal, hair, places, plain)
  if not (hair and places) then return pal end
  local c = { string.unpack("<" .. ("I2"):rep(#pal // 2), pal) }
  c[#c] = nil
  local function light(v) return math.max(v & 31, v >> 5 & 31, v >> 10 & 31) end
  local function own(i) return plain and string.unpack("<I2", plain, 2 * i + 1) or c[i + 1] end
  local top = 1
  for _, i in ipairs(places) do top = math.max(top, light(own(i))) end
  for _, i in ipairs(places) do
    local was, seen, out = own(i), c[i + 1], 0
    for n = 0, 2 do
      local wash = (seen >> (5 * n) & 31) - (was >> (5 * n) & 31)
      out = out | math.max(0, math.min(31, hair[n + 1] * light(was) // top + wash)) << (5 * n)
    end
    c[i + 1] = out
  end
  return string.pack("<" .. ("I2"):rep(#c), table.unpack(c))
end

--- A palette in a look: nil (the game's own), one of M.TONES, or what M.look makes.
---@param pal string
---@param look table?
---@param e table a character of Skin:game(): `skin`, `garment` and `hair` places
---@param plain string? for a reflection: the map palette it is made from
---@return string
local function painted(pal, look, e, plain)
  if not look then return pal end
  local tone = look.tone
  if look[1] then tone = look end
  return M.haired(M.dyed(M.toned(pal, tone, e.skin), look.hue, e.garment), look.hair, e.hair, plain)
end

--- True when an address is in this module's place.
---@param a integer
---@return boolean
function M.mine(a) return a >= M.BASE and a < M.BASE + M.SIZE end

---@param s string
---@param h integer?
---@return integer
local function sum(s, h)
  h = h or 0
  for i = 1, #s do h = (h * 31 + s:byte(i)) & 0xFFFFFF end
  return h
end

---@param mem table
---@param at integer
---@return string
local function lz(mem, at) return art.lz77(mem.readRange(at, 80), 1) end

--- The table of map palettes ({ data, tag, 0 }, 8 bytes each, a zero one last), found by its own shape after the table of graphics
--- infos: tag -> entry address. nil when it is not there.
---@param mem table
---@return table<integer,integer>?
function M.find_table(mem)
  local from, n = sprites.GFX_INFO_PTRS, 0x8000
  local s = mem.readRange(from, n)
  local function entry(o) -- o: 0-based offset
    if o < 0 or o + 8 > n then return nil end
    local p, tag, zero = string.unpack("<I4I2I2", s, o + 1)
    if zero == 0 and tag >= TAG_FIRST and tag <= TAG_LAST and rom.has(p) then return tag end
  end
  local at = 1
  while true do
    local i = s:find("\0\x11\0\0", at, true) -- the player's own tag, 0x1100
    if not i then return nil end
    local o = i - 5
    if o % 4 == 0 and entry(o) and (entry(o - 8) or entry(o + 8)) then
      while entry(o - 8) do o = o - 8 end
      local out = {}
      while entry(o) do
        out[entry(o)] = out[entry(o)] or from + o
        o = o + 8
      end
      if out[M.TAG] and out[M.TAG_REFLECTION] and out[TAG_FIRST + 1] then return out end
    end
    at = i + 1
  end
end

local Skin = {}
Skin.__index = Skin

---@param env table emulator environment
---@return table
function M.new(env) return setmetatable({ env = env, put = {}, own = nil, theirs = nil }, Skin) end

--- What this game has: the characters' palettes and drawings, read once. false when they are not the game's own.
---@return table|false
function Skin:game()
  if self.info ~= nil then return self.info end
  self.info = false
  local mem = self.env.mem
  if #sprites.sheets == 0 or sprites.approved == false or not sprites.GFX_INFO_PTRS or type(sprites.BACK_PALS) ~= "number" then return false end
  local tags = M.find_table(mem)
  if not tags then return false end
  -- an entry this module wrote in an earlier start of the script: what it had is kept before its palette
  local function original(entry)
    local p = mem.read32(entry)
    return M.mine(p) and mem.read32(p - 4) or p
  end
  local sheet = {}
  for _, s in ipairs(sprites.sheets) do sheet[s.name] = s end
  local out = { tags = tags, chars = {} }
  for g = 0, 1 do
    local c = sprites.chars[g + 1]
    local tag = mem.read16(c.gfx[1][2] + 2)
    local walk, back = sheet[c.who .. "-overworld-normal"], sheet[c.who .. "-battle-back"]
    if not (tags[tag] and tags[tag + 1] and walk and back) then return false end
    local e = { tag = tag, pal = original(tags[tag]), refl = original(tags[tag + 1]), char = c }
    local h = sum(mem.readRange(e.pal, 32), sum(mem.readRange(walk.addr, walk.size)))
    h = sum(mem.readRange(e.refl, 32), h)
    h = sum(lz(mem, c.back.pal), sum(mem.readRange(back.addr, back.size), h))
    if c.front then h = sum(lz(mem, c.front.pal), h) end
    e.sum, e.skin, e.garment, e.hair = h, M.KNOWN[h], M.GARMENT[h], M.HAIR[h]
    out.chars[g] = e
  end
  out.special = { pal = original(tags[M.TAG]), refl = original(tags[M.TAG_REFLECTION]) }
  self.sums = { out.chars[0].sum, out.chars[1].sum }
  if out.chars[0].skin and out.chars[1].skin then self.info = out end
  return self.info
end

--- The free ROM this module writes: untouched, or its own from an earlier start of the script.
---@return boolean
function Skin:place_ok()
  if self.place == nil then
    local cur = self.env.mem.readRange(M.BASE, M.SIZE)
    self.place = #cur == M.SIZE and (cur:sub(1, #MAGIC) == MAGIC or cur == ("\xFF"):rep(M.SIZE))
  end
  return self.place
end

--- What an earlier start of the script left pointing here, as `put` keeps it.
---@param g table Skin:game()
---@return table<integer,table>
function Skin:_found(g)
  local mem, out = self.env.mem, {}
  local function see(a, orig)
    local now = mem.read32(a)
    if M.mine(now) then out[a] = { orig = orig or mem.read32(now - 4), now = now } end
  end
  for _, entry in pairs(g.tags) do see(entry) end
  for _, e in pairs(g.chars) do
    local c = e.char
    for _, k in ipairs({ "back", "spare_back" }) do see(sprites.BACK_PALS + c[k].pic * 8, c.back.pal) end
    for _, k in ipairs({ "front", "spare_front" }) do if c[k] then see(sprites.FRONT_PALS + c[k].pic * 8, c.front.pal) end end
  end
  return out
end

--- Puts the palettes of the looks in place, or the game's own back. Cheap when nothing changed: a few reads.
--- own, theirs, map: a look (M.look) or nil (the game's own): mine, the one of the partner in my battles and the one of the partners
--- on the map (a room for two: the same as `theirs`); gender: my character; duo: a partner is in the room.
--- third: the look of a second partner on the map, different from mine and from `map` (false = the game's colours); nil = none.
---@param gender integer? 0 or 1, nil = not known (nothing changes)
---@param own table?
---@param theirs table?
---@param duo boolean
---@param map table|false|nil false = the game's own on the map whatever `theirs` is; nil = `theirs`
---@param third table|false|nil
---@return boolean changed whether what the engine loads for my own character on the map is different now
function Skin:apply(gender, own, theirs, duo, map, third)
  if not gender then return false end
  if map == nil then map = theirs end
  map = map or nil
  local mem, env = self.env.mem, self.env
  if self.left == nil then self.left = mem.readRange(M.BASE, #MAGIC) == MAGIC end -- an earlier start of the script put some
  if not (own or theirs or map or third ~= nil or self.left or next(self.put)) then
    self.own, self.theirs, self.map, self.third, self.gender = nil, nil, nil, nil, gender
    return false
  end
  local g = self:game()
  if not g or not self:place_ok() then return false end
  if self.left then self.put, self.left = self:_found(g), false end
  if not duo then theirs, map, third = nil, nil, nil end
  local key = string.format("%d %d %d %d %d %s %s", gender, own and own.k or 0, theirs and theirs.k or 0, map and map.k or 0,
    third == nil and -1 or third and third.k or 0, duo, art.applied and "art" or "")
  local live = self.key == key and mem.readRange(M.BASE, #MAGIC) == MAGIC
  if live then
    for a, v in pairs(self.put) do if mem.read32(a) ~= v.now then live = false end end
  end
  if live then return false end

  local bytes, at, want = { MAGIC, mem.readRange(GHOST, FIRST - GHOST) }, FIRST, {}
  local function put(s) -- returns where it will be
    local a = at
    bytes[#bytes + 1] = s
    at = at + #s
    return a
  end
  local function walk(orig, from, look, e, plain)
    return put(string.pack("<I4", orig) .. painted(mem.readRange(from, 32), look, e, plain and mem.readRange(plain, 32))) + 4
  end
  local function pic(pal, look, e) return put(art.lz77_literal(painted(lz(mem, pal), look, e))) end
  local function ptr(a, orig, now) want[a] = { orig = orig, now = now } end
  local me = g.chars[gender]
  local function as(look) return look and look.char and g.chars[look.char] or nil end -- the other character (M.as)
  -- a partner's look holds a hair colour only when they are drawn as the character with hair places (worn)
  local other = { skin = me.skin, garment = me.garment, hair = g.chars[1].hair or g.chars[0].hair }
  if own then
    local pal, refl = walk(me.pal, me.pal, own, me), walk(me.refl, me.refl, own, me, me.pal)
    for t, entry in pairs(g.tags) do -- the other character shares them on some games
      local first = t == me.tag or t == g.chars[1 - gender].tag and g.chars[1 - gender].pal == me.pal
      if first then ptr(entry, me.pal, pal); ptr(g.tags[t + 1], me.refl, refl) end
    end
    local c = me.char
    ptr(sprites.BACK_PALS + c.back.pic * 8, c.back.pal, pic(c.back.pal, own, me))
    if c.front then ptr(sprites.FRONT_PALS + c.front.pic * 8, c.front.pal, pic(c.front.pal, own, me)) end
  end
  if duo and own ~= map then
    local e = as(map)
    local drawn = e or me
    ptr(g.tags[M.TAG], g.special.pal, walk(g.special.pal, drawn.pal, map, e or other))
    if third == nil then
      ptr(g.tags[M.TAG_REFLECTION], g.special.refl, walk(g.special.refl, drawn.refl, map, e or other, drawn.pal))
    else
      local t = as(third or nil)
      ptr(g.tags[M.TAG_REFLECTION], g.special.refl, walk(g.special.refl, (t or me).pal, third or nil, t or other))
    end
  end
  if theirs and art.applied then
    for _, e in pairs(g.chars) do -- the spare pictures, which lib/art.lua points at the character's own palette
      local c = e.char
      ptr(sprites.BACK_PALS + c.spare_back.pic * 8, c.back.pal, pic(c.back.pal, theirs, e))
      if c.spare_front then ptr(sprites.FRONT_PALS + c.spare_front.pic * 8, c.front.pal, pic(c.front.pal, theirs, e)) end
    end
  end
  assert(at <= M.BASE + M.SIZE, "the looks do not fit in their place")
  local changed = self.own ~= own
  loader.write_rom(env, M.BASE, table.concat(bytes))
  for a, v in pairs(self.put) do
    if not want[a] then loader.write_rom(env, a, string.pack("<I4", v.orig)) end
  end
  for a, v in pairs(want) do
    if mem.read32(a) ~= v.now then loader.write_rom(env, a, string.pack("<I4", v.now)) end
  end
  self.put, self.key, self.own, self.theirs, self.map, self.third, self.gender = want, key, own, theirs, map, third, gender
  return changed
end

--- How a partner is to be drawn on the map: nil = with my character's palette in the player's place (the same look, or no room for
--- another palette), else a number for their own, which changes when what the game has to load for it does. busy: another character on
--- this map has a place this needs. theirs: that partner's look (false = the game's colours); left out in a room for two.
---@param busy boolean
---@param theirs table|false|nil
---@return integer?
function Skin:look(busy, theirs)
  if theirs == nil then theirs = self.map end
  theirs = theirs or nil
  if busy or not self.key or theirs == self.own or not self.put[self.info.tags[M.TAG]] then return nil end
  local third = self.third
  if theirs == self.map then
    return (self.map and self.map.k or 0) + (third == nil and 0 or M.SPAN * ((third and third.k or 0) + 1))
  end
  if third ~= nil and theirs == (third or nil) then return M.THIRD + (third and third.k or 0) end
  return nil
end

--- The partner's graphics info for a look: a copy of `info` with the palette place of its own.
---@param info integer address of the info they would be drawn with
---@param slot integer? 2 for a trio's second ghost, which has its own copy
---@return integer address of the copy
function Skin:dress(info, slot)
  local raw = self.env.mem.readRange(info, INFO)
  local new = raw:sub(1, 2) .. string.pack("<I2I2", M.TAG, M.TAG_REFLECTION) .. raw:sub(7, 0x0C)
    .. string.char(raw:byte(0x0D) & 0xF0 | M.PLACE_SPECIAL) .. raw:sub(0x0E)
  local at = slot == 2 and GHOST + INFO or GHOST
  loader.write_rom(self.env, at, new)
  return at
end

--- True when one of these graphics ids is drawn in that palette place (the special one unless told).
---@param ids integer[]
---@param place integer?
---@return boolean
function Skin:taken(ids, place)
  local mem = self.env.mem
  for _, id in ipairs(ids) do
    local info = mem.read32(sprites.GFX_INFO_PTRS + id * 4)
    if rom.has(info) and not M.mine(info) and mem.read8(info + 0x0C) & 0xF == (place or M.PLACE_SPECIAL) then return true end
  end
  return false
end

--- The tone of a rule's value or of the number a partner sent; nil = the game's own.
---@param v any
---@return table?
function M.tone(v) return M.TONES[v] or BY_K[v] end

--- The same for a clothes colour.
---@param v any
---@return table?
function M.hue(v) return M.CLOTHES[v] or HUE_BY_K[v] end

--- The same for a hair colour.
---@param v any
---@return table?
function M.hair(v) return M.HAIRS[v] or HAIR_BY_K[v] end

--- The look of a tone, a clothes colour and a hair colour (rule values or a partner's numbers); nil = the game's own. The same
--- table for the same three, and `k` is its number.
---@param tone any
---@param clothes any
---@param hair any
---@return table?
function M.look(tone, clothes, hair)
  local t, h, r = M.tone(tone), M.hue(clothes), M.hair(hair)
  if not (h or r) then return t end
  local k = (t and t.k or 0) + 8 * (h and h.k or 0) + 128 * (r and r.k or 0)
  LOOKS[k] = LOOKS[k] or { tone = t, hue = h, hair = r, k = k }
  return LOOKS[k]
end

--- A look (or the game's colours, nil) worn by the other character than mine: the partner in the palette place of their own,
--- with that character's colours ("siblings" = mixed on Emerald, whose two characters differ in the one player palette). The
--- same table for the same two, and `k` is its number.
---@param look table?
---@param char integer 0 or 1
---@return table
function M.as(look, char)
  local k = (look and look.k or 0) + M.CHAR
  local id = k + 4096 * (char + 1)
  if not LOOKS[id] then
    local tone = look and (look[1] and look or look.tone)
    LOOKS[id] = { tone = tone, hue = look and look.hue, hair = look and look.hair, k = k, char = char }
  end
  return LOOKS[id]
end

--- A look as a character can wear it: without the hair colour where that character's hair stays. So two looks that only differ in a
--- colour nothing shows are one, and a partner drawn as the character with hair, on the screen of one without, gets a place of their own.
---@param tone any
---@param clothes any
---@param hair any
---@param gender integer? the character it is drawn as
---@return table?
function Skin:worn(tone, clothes, hair, gender)
  if M.hair(hair) then
    local g = self:game()
    if not (g and g.chars[gender == 1 and 1 or 0].hair) then hair = nil end
  end
  return M.look(tone, clothes, hair)
end

--- The palette places of a character on this game, for the bench: "skin" (default), "garment" or "hair"; gender 0 (default) or 1.
--- nil when the setting does nothing here or this character has none.
---@param client table
---@param what string?
---@param gender integer?
---@return integer[]?
function M.indices(client, what, gender)
  local g = client.skin and client.skin:game()
  return g and g.chars[gender or 0][what or "skin"] or nil
end

return M
