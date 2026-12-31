-- SPDX-License-Identifier: GPL-3.0-or-later

-- What the portal's OBS view shows: a compact snapshot of this player's game. Pure reads over the memory
-- and the Save; nothing here writes to the game. Everything that has a name (species, areas, nicknames) is read from the player's
-- own ROM at runtime, in the ROM's language, so no text or art of the game is kept in this repository.
--
-- The snapshot (the status line's x.ob.me / x.ob.peer, and the partner's "px" message field `o`):
--   p  party, up to 6: { s species, l level, h hp, m max hp, st status bits, sh 1 shiny, e 1 egg, n nickname,
--      pv personality value (a stable key for the Pokélink themes), g gender, it held item id }
--      g is 0 male, 1 female, 2 genderless; absent when this ROM's species table has no gender ratio. it is absent for no item.
--   b  badges as a bit mask 0-255
--   t  play time in minutes
--   a  the area now: the map section id
--   z  Soul Link links: the first Pokémon met in each area (party and boxes), { area, species, met level, fallen 0/1 }
--   d  the graveyard: every fallen Pokémon (party at 0 HP, or in the box of the fallen), { species, met level, area, nickname,
--      pv, g, it } (the last three are appended so an old reader that stops at the fourth still works: g 3 is unknown, it 0 none)
--   lives, lives_max  (lib/challenge.lua, set by Coop:_x_obs): lives left and the most there have been; absent without lives
--   modified  1 when the save is marked modified (a Challenge rule changed after the start with both players' consent; rule-lock)
--   honor     the honor checklist of the named challenge applied in the portal: up to 12 strings (Coop:set_honor); absent without one
--   nm species names { ["12"] = "Butterfree" } and am area names { ["16"] = "Route 101" } for the numbers above
--
-- The party icons (O:icons, the status line's x.ob.ic only, never sent to the partner): the first 32x32 frame of a species' menu icon
-- and its 16-colour palette, read from the player's own ROM in memory, as hex for the portal, which decodes it to a PNG in memory and
-- serves it to its own OBS page. Species numbers are the same on every Gen 3 game, so this ROM draws the partner's Pokémon too.
local pair = require("lib.pair")
local mon_lib = require("lib.mon")
local trade = require("lib.trade")
local invite = require("lib.invite")
local clip = require("lib.logline").clip
local N = require("lib.names")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const

local M = {}
-- GAME_LANGUAGE of a build (pret constants/global.h LANGUAGE_*) by the last letter of its game code, and where a Pokemon keeps the
-- language its name was written in (struct BoxPokemon)
local LANGUAGES = { J = 1, E = 2, F = 3, I = 4, D = 5, S = 7 }
M.LANGUAGE_AT = 18
-- the rows of a snapshot whose name its own player chose; a side table, so the snapshot's JSON is the one it always was
local CHOSEN = setmetatable({}, { __mode = "k" })
M.SPECIES_NAMES = N("gSpeciesNames")      -- gSpeciesNames: 11 bytes per species
-- 1.9.2 has no gSpeciesNames: the name is a field of gSpeciesInfo's row (the data's INFO_NAME_AT, INFO_NAME_LEN)
-- A rebuilt game: rows of 12 letters and EOS (the data's SPECIES_NAME_BYTES)
M.NAME_BASE, M.NAME_ROW, M.NAME_LEN = M.SPECIES_NAMES, K.SPECIES_NAME_BYTES or 11, K.SPECIES_NAME_BYTES or 11
if not M.SPECIES_NAMES and K.INFO_NAME_AT and A.gSpeciesInfo then
  M.NAME_BASE, M.NAME_ROW, M.NAME_LEN = A.gSpeciesInfo + K.INFO_NAME_AT, K.INFO_BYTES, K.INFO_NAME_LEN
end
M.STORAGE_PTR = N("gPokemonStoragePtr")   -- gPokemonStoragePtr: currentBox u8 (+3 pad), boxes[14][30] of BoxPokemon (80 bytes)
M.BOXES, M.SLOTS, M.BOX_MON, M.MON = K.PC_BOXES or 14, K.PC_BOX_MONS or 30, mon_lib.BOX_BYTES, pair.MON_BYTES
M.PACKED_PC = mon_lib.packed_pc(K) -- its boxes are left out of the snapshot
M.FALLEN = mon_lib.mark16(0) -- BoxPokemon +30 once lib/challenge.lua marks a fallen Pokémon (lib/mon.lua)
M.MAX_LINKS, M.MAX_DEAD, M.MAX_NAME = 80, 60, 24
M.INFO, M.INFO_BYTES, M.INFO_GENDER = A.gSpeciesInfo, K.INFO_BYTES or 28, K.INFO_GENDER -- the species row's genderRatio byte; nil = no gender
-- Feed API v1.1: a Pokémon's types, nature and held-item name, read as the game does. Type ids and nature ids are the same on
-- every Gen 3 game (0-17 with 9 the unused "???"; nature = personality % 25); their names are the ROM's own text (its language).
M.TYPE_NAMES = N("gTypeNames")                   -- gTypeNames: TYPE_NAME_LENGTH 6 + EOS = 7 bytes per type
M.NATURE_NAMES = N("gNatureNamePointers")        -- gNatureNamePointers: a pointer per nature to its name
M.TYPE_ROW, M.MAX_TYPE, M.NATURES, M.MYSTERY_TYPE, M.INFO_TYPE = 7, 17, 25, 9, 6 -- the species row's type1 at +6, type2 at +7
M.MALE, M.FEMALE, M.GENDERLESS, M.GENDER_UNKNOWN = 0, 1, 2, 3
M.MAX_AREA = 0xD4    -- the last real map section (MAPSEC_NONE is 0xD5; 0xFD and up in a Pokémon mean hatched, traded, event)
M.MAX_SPECIES = K.SPECIES_EGG or K.SPECIES_COUNT or 1023 -- bigger than any species number of the games (1.9.2's ids run to SPECIES_EGG, in its data)
M.MAX_ITEM = (K.ITEMS_COUNT or 377) - 1 -- the last held item id (the data's item count, pret's by default; as lib/trade.lua)
M.ICON_TABLE = N("gMonIconTable")                -- gMonIconTable: a pointer per species to its icon (two 32x32 4bpp frames)
M.ICON_PAL_INDEX = N("gMonIconPaletteIndices")   -- gMonIconPaletteIndices: a byte per species, which of the icon palettes
M.ICON_PALETTES = N("gMonIconPaletteTable")      -- gMonIconPaletteTable: SpritePalette { const u16 *data; u16 tag; u16 pad }
-- the last species with a menu icon of its own: Chimecho on the pret games (412 and up are eggs and forms), every id below SPECIES_EGG on 1.9.2,
-- every row of the species table on the CFRU hacks (SPECIES_COUNT rows: their icon table has one pointer per species, ICONS-CFRU)
M.ICON_SPECIES = K.SPECIES_EGG and K.SPECIES_EGG - 1 or K.SPECIES_COUNT and K.SPECIES_COUNT - 1 or 411
M.ICON_FRAME, M.ICON_PAL = 512, 32 -- bytes: one 32x32 frame of 4bpp tiles, 16 colours of BGR555
M.ICON_BATCH = 3     -- icons per status line at most: the line stays small, the rest come on the next ticks
-- The pixel styles' assets: the Normal font, the trainer card's badges and the Gym Leaders' pictures, from
-- the player's own ROM, in memory, for the portal's own page only (O:assets, the status line's x.ob.as; never sent to the partner)
M.FONT_GLYPHS = N("gFontNormalLatinGlyphs")      -- 64 bytes a glyph: a 16x16 cell of four 8x8 tiles of 2 bits a pixel (1 ink, 2 shadow)
M.FONT_WIDTHS = N("gFontNormalLatinGlyphWidths") -- a byte per character code: how far the pen moves
M.BADGE_GFX = { [0] = N("sHoennTrainerCardBadges_Gfx"), [1] = N("sKantoTrainerCardBadges_Gfx") } -- LZ77, 128x16 pixels of 4bpp
M.BADGE_PAL = { [0] = N("sHoennTrainerCardBadges_Pal"), [1] = N("sKantoTrainerCardBadges_Pal") } -- 16 colours of BGR555
M.TRAINERS = N("gTrainers")                      -- struct Trainer, 40 bytes: trainerPic u8 at +3, trainerName[12] at +4
M.TRAINER_PICS = N("gTrainerFrontPicTable")      -- CompressedSpriteSheet { data, u16 size, u16 tag } a trainer picture: LZ77 64x64 4bpp
M.TRAINER_PALS = N("gTrainerFrontPicPaletteTable") -- SpritePalette { data, u16 tag, pad } a trainer picture: LZ77 of 16 BGR555 colours
M.TRAINER_SIZE, M.TRAINER_PIC, M.TRAINER_NAME, M.TRAINER_NAME_LEN = 40, 3, 4, 12
M.TRAINER_MAX = 1023 -- bigger than any trainer table of the three games
M.GLYPH_BYTES, M.GLYPH_BATCH, M.GLYPH_MAX_WIDTH = 64, 16, 16 -- a status line carries 16 glyphs at most (about 2.3 KB of hex)
M.BADGE_BYTES, M.BADGE_PAL_BYTES, M.PIC_BYTES, M.PIC_PAL_BYTES, M.LEADERS = 1024, 32, 2048, 32, 8
-- Characters beyond lib/trade.lua's tables that the pixel text may draw; the game's byte for each comes from pret's charmap and is
-- checked against the ROM's own width table (a width of 0 drops the character, O:_glyph)
M.EXTRA_CHARS = { ["&"] = 0x2D, ["+"] = 0x2E, ["="] = 0x35, [";"] = 0x36, ["("] = 0x5C, [")"] = 0x5D, ["<"] = 0x85, [">"] = 0x86 }
local MON = M.MON

local function ewram(p) return p >= 0x02000000 and p < 0x02040000 end

local O = {}
O.__index = O

--- Creates the OBS snapshot reader of a loaded game.
---@param mem table memory accessor
---@param save table save-data reader
---@param geo? table geometry reader, a new one by default
---@return table
function M.new(mem, save, geo)
  return setmetatable({ mem = mem, save = save, geo = geo or invite.new(mem), names = {}, areas = {}, boxes = nil, icon_sent = {} }, O)
end

local function rom(p) return p >= 0x08000000 and p < 0x0A000000 end
local function hex(s) return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end

--- One species' icon as hex (512 bytes of frame 0, then the 32 bytes of its palette), or nil when the ROM has none for it
---@param sp integer species id
---@return string|nil
function O:icon(sp)
  if not (M.ICON_TABLE and M.ICON_PAL_INDEX and M.ICON_PALETTES) or math.type(sp) ~= "integer" or sp < 1 or sp > M.ICON_SPECIES then
    return nil
  end
  local m = self.mem
  local gfx = m.read32(M.ICON_TABLE + sp * 4)
  local pi = m.read8(M.ICON_PAL_INDEX + sp)
  if not rom(gfx) or pi > 5 then return nil end
  local pal = m.read32(M.ICON_PALETTES + pi * 8)
  if not rom(pal) then return nil end
  return hex(m.readRange(gfx, M.ICON_FRAME)) .. hex(m.readRange(pal, M.ICON_PAL))
end

--- The icons the portal has not had yet for the species of these snapshots (own and partner's), at most ICON_BATCH of them,
--- as { ["12"] = hex }; nil when there is nothing new. Each species is sent once per OBS session (this object).
---@param ... table snapshots (own and partner's)
---@return table<string, string>|nil
function O:icons(...)
  local out, n = {}, 0
  for _, snap in ipairs({ ... }) do
    if type(snap) == "table" then
      local list = {}
      for _, p in ipairs(snap.p or {}) do if p.e ~= 1 then list[#list + 1] = p.s end end
      for _, z in ipairs(snap.z or {}) do list[#list + 1] = z[2] end
      for _, d in ipairs(snap.d or {}) do list[#list + 1] = d[1] end
      for _, sp in ipairs(list) do
        if n >= M.ICON_BATCH then return out end
        if not self.icon_sent[sp] then
          self.icon_sent[sp] = true
          local h = self:icon(sp)
          if h then out[tostring(sp)] = h; n = n + 1 end
        end
      end
    end
  end
  return n > 0 and out or nil
end

-- LZ77 (the BIOS's type 0x10) of a string -> the unpacked string; nil when it is not LZ77 or runs out
local function unlz(s, want)
  if #s < 4 or s:byte(1) ~= 0x10 then return nil end
  local n = s:byte(2) | (s:byte(3) << 8) | (s:byte(4) << 16)
  if n ~= want then return nil end
  local out, i, len = {}, 5, 0
  while len < n do
    local flags = s:byte(i)
    if not flags then return nil end
    i = i + 1
    for bit = 7, 0, -1 do
      if len >= n then break end
      if flags & (1 << bit) ~= 0 then
        local a, b = s:byte(i, i + 1)
        if not b then return nil end
        i = i + 2
        local count, back = (a >> 4) + 3, (((a & 15) << 8) | b) + 1
        if back > len then return nil end
        for _ = 1, count do
          if len >= n then break end
          len = len + 1
          out[len] = out[len - back]
        end
      else
        local c = s:byte(i)
        if not c then return nil end
        i = i + 1
        len = len + 1
        out[len] = c
      end
    end
  end
  return string.char(table.unpack(out, 1, n))
end
M.unlz = unlz

-- The LZ77 data at a ROM pointer, unpacked and checked to be exactly `want` bytes; nil when there is none
function O:_unpack(ptr, want)
  if not rom(ptr) then return nil end
  local head = self.mem.readRange(ptr, 4)
  if head:byte(1) ~= 0x10 then return nil end
  local n = head:byte(2) | (head:byte(3) << 8) | (head:byte(4) << 16)
  if n ~= want then return nil end
  return unlz(self.mem.readRange(ptr, 4 + n + n // 8 + 8), want)
end

--- The characters the pixel text can draw, each with the byte the game's charset gives it: the ASCII the mod prints (trade.text),
--- the accents of data/charset.lua, the ellipsis, and M.EXTRA_CHARS. { { "A", 0xBB }, ... } in a fixed order, the plain ones first.
---@return table[] pairs `{ char, byte }`
function M.glyph_chars()
  local out, seen = {}, {}
  local function add(ch, code)
    if code and not seen[ch] and (code ~= 0 or ch == " ") then seen[ch] = true; out[#out + 1] = { ch, code } end
  end
  for c = 32, 126 do
    local ch = string.char(c)
    add(ch, M.EXTRA_CHARS[ch] or trade.text(ch):byte())
  end
  local accents = {}
  for ch in pairs(require("data.charset")) do accents[#accents + 1] = ch end
  table.sort(accents)
  for _, ch in ipairs(accents) do add(ch, trade.text(ch):byte()) end
  return out
end

-- trade.untext plus the characters of M.EXTRA_CHARS (a name such as the Gym Leaders' "TATE&LIZA" holds an ampersand)
local function untext_extra(s)
  local back = {}
  for ch, code in pairs(M.EXTRA_CHARS) do back[code] = ch end
  local out, run = {}, {}
  local function flush()
    if #run > 0 then out[#out + 1] = trade.untext(string.char(table.unpack(run))); run = {} end
  end
  for i = 1, #s do
    local b = s:byte(i)
    if b == 0xFF then break end
    if back[b] then flush(); out[#out + 1] = back[b] else run[#run + 1] = b end
  end
  flush()
  return table.concat(out)
end

-- One glyph for the portal: { char, width, hex of its 64 bytes } or nil when the ROM has no usable one
function O:_glyph(ch, code)
  if not (M.FONT_GLYPHS and M.FONT_WIDTHS) or code < 0 or code > 0xFF then return nil end
  local w = self.mem.read8(M.FONT_WIDTHS + code)
  if w > M.GLYPH_MAX_WIDTH or (w == 0 and ch ~= " ") then return nil end
  return { ch, w, hex(self.mem.readRange(M.FONT_GLYPHS + code * M.GLYPH_BYTES, M.GLYPH_BYTES)) }
end

-- The trainer card's badges as one chunk: the unpacked 128x16 picture and its palette, as hex; nil without them
function O:_badges()
  local set = K.BADGE_SET
  local gp, pp = set and M.BADGE_GFX[set], set and M.BADGE_PAL[set]
  if not (gp and pp) then return nil end
  local g = self:_unpack(gp, M.BADGE_BYTES) -- the symbol is the data itself: the LZ77 stream starts there
  if not g or not rom(pp) then return nil end
  return { s = set, h = hex(g) .. hex(self.mem.readRange(pp, M.BADGE_PAL_BYTES)) }
end

-- The row of Gym Leader n (1-8) in the ROM's trainer table, or nil
function O:_leader_row(n)
  local id = K["GYM_LEADER_" .. n]
  if not M.TRAINERS or math.type(id) ~= "integer" or id < 1 or id > M.TRAINER_MAX then return nil end
  return M.TRAINERS + id * M.TRAINER_SIZE
end

--- The name of Gym Leader n (1-8) as the ROM writes it, or nil.
---@param n integer
---@return string?
function O:leader_name(n)
  local t = self:_leader_row(n)
  if not t then return nil end
  local name = clip(invite.title((untext_extra(self.mem.readRange(t + M.TRAINER_NAME, M.TRAINER_NAME_LEN)):gsub("%c", ""))), M.MAX_NAME)
  return name ~= "" and name or nil
end

-- Gym Leader n (1-8): the name and the front picture (unpacked 64x64, then the palette) from the ROM's trainer tables, as hex
function O:_leader(n)
  local t = self:_leader_row(n)
  if not (t and M.TRAINER_PICS and M.TRAINER_PALS) then return nil end
  local m = self.mem
  local pic = m.read8(t + M.TRAINER_PIC)
  local img = self:_unpack(m.read32(M.TRAINER_PICS + pic * 8), M.PIC_BYTES)
  local pal = self:_unpack(m.read32(M.TRAINER_PALS + pic * 8), M.PIC_PAL_BYTES)
  if not (img and pal) then return nil end
  return { i = n, n = self:leader_name(n) or "", h = hex(img) .. hex(pal) }
end

--- The next piece of the pixel assets the portal has not had yet, at most one per call: { f = { glyphs } } (up to GLYPH_BATCH),
--- { b = badges } or { l = a leader }; nil when everything was sent or this ROM has none. Each piece is sent once per OBS session
--- (this object), the glyphs first so the text is pixel before the pictures arrive.
---@return table|nil `{ f }`, `{ b }` or `{ l }`
function O:assets()
  if not self.queue then
    local q, chars = {}, M.glyph_chars()
    for i = 1, #chars, M.GLYPH_BATCH do q[#q + 1] = { "f", chars, i } end
    q[#q + 1] = { "b" }
    for n = 1, M.LEADERS do q[#q + 1] = { "l", n } end
    self.queue, self.qi = q, 1
  end
  while self.qi <= #self.queue do
    local it = self.queue[self.qi]
    self.qi = self.qi + 1
    if it[1] == "f" then
      local list = {}
      for i = it[3], math.min(it[3] + M.GLYPH_BATCH - 1, #it[2]) do
        local g = self:_glyph(it[2][i][1], it[2][i][2])
        if g then list[#list + 1] = g end
      end
      if #list > 0 then return { f = list } end
    elseif it[1] == "b" then
      local b = self:_badges()
      if b then return { b = b } end
    else
      local l = self:_leader(it[2])
      if l then return { l = l } end
    end
  end
  return nil
end

local function clean(s)
  s = (s or ""):gsub("%c", "")
  return clip(s, M.MAX_NAME)
end

function O:_species_name(sp)
  local n = self.names[sp]
  if n == nil then
    local text = M.NAME_BASE and sp > 0 and trade.untext(self.mem.readRange(M.NAME_BASE + sp * M.NAME_ROW, M.NAME_LEN)) or ""
    n = clean(invite.title(text))
    self.names[sp] = n
  end
  return n
end

--- The species' name as the game writes it into a Pokémon never renamed (not the lists' spelling), "" when unknown.
---@param sp integer
---@return string
function O:species_text(sp)
  if not (M.NAME_BASE and math.type(sp) == "integer" and sp > 0 and sp <= M.MAX_SPECIES) then return "" end
  return clean(trade.untext(self.mem.readRange(M.NAME_BASE + sp * M.NAME_ROW, M.NAME_LEN)))
end

--- True when the Pokémon's name is one this player chose: its own trainer's, written by a game of this language, and not the species'
--- name. Any other name (a species' on a Pokémon never renamed, a received or an event Pokémon's) may be the ROM's own words.
---@param raw string the Pokémon's bytes
---@return boolean
function O:chosen_name(raw)
  local rec = require("lib.romselect").current
  local lang = rec and LANGUAGES[tostring(rec.gameCode):sub(4)]
  if not lang or raw:byte(M.LANGUAGE_AT + 1) ~= lang or string.unpack("<I4", raw, 5) ~= pair.trainer_id(self.mem) then return false end
  local nick = raw:sub(9, 18):match("^[^\255]*")
  local species = mon_lib.species(raw)
  return nick ~= "" and species >= 1 and species <= M.MAX_SPECIES and M.NAME_BASE ~= nil
    and nick ~= self.mem.readRange(M.NAME_BASE + species * M.NAME_ROW, M.NAME_LEN):match("^[^\255]*")
end

-- A name read from the ROM as the lists show it (the game spells species and items in capitals; invite.title as the species names)
function O:_text_name(key, id, addr, len)
  local t = self.names2 or {}
  self.names2 = t
  local k = key .. id
  local n = t[k]
  if n == nil then
    n = clean(invite.title(trade.untext(self.mem.readRange(addr, len))))
    t[k] = n
  end
  return n
end

--- The two types of a species as ids (type2 only when it differs), or nil when this ROM's data cannot say
---@param species integer species id
---@return integer[]|nil
function O:types(species)
  if not (M.INFO and M.TYPE_NAMES) or species < 1 or species > M.MAX_SPECIES then return nil end
  local base = M.INFO + species * M.INFO_BYTES + M.INFO_TYPE
  local t1, t2 = self.mem.read8(base), self.mem.read8(base + 1)
  local out = {}
  if t1 <= M.MAX_TYPE and t1 ~= M.MYSTERY_TYPE then out[1] = t1 end
  if t2 <= M.MAX_TYPE and t2 ~= M.MYSTERY_TYPE and t2 ~= t1 then out[#out + 1] = t2 end
  return #out > 0 and out or nil
end

--- Name of a type id as text.
---@param id integer type id
---@return string
function O:type_name(id) return self:_text_name("t", id, M.TYPE_NAMES + id * M.TYPE_ROW, M.TYPE_ROW) end

--- The nature's name: the table holds a pointer to each
---@param id integer nature id
---@return string
function O:nature_name(id)
  local ptr = M.NATURE_NAMES and self.mem.read32(M.NATURE_NAMES + id * 4)
  if not (ptr and rom(ptr)) then return "" end
  return self:_text_name("n", id, ptr, 12)
end

--- Name of an item id as text, empty when unknown.
---@param item integer item id
---@return string
function O:item_name(item)
  if not (A.gItems and item >= 1 and item <= M.MAX_ITEM) then return "" end
  return self:_text_name("i", item, A.gItems + item * trade.ITEM_NAME + trade.ITEM_NAME_AT, trade.ITEM_NAME_LEN)
end

--- The name of a map section as the ROM writes it, "" without one.
---@param sec integer
---@return string
function O:area_name(sec)
  local n = self.areas[sec]
  if n == nil then
    local e = self.geo:section(sec)
    n = e and clean(e.name) or ""
    self.areas[sec] = n
  end
  return n
end

--- The gender the game derives (pret GetGenderFromSpeciesAndPersonality): the species row's genderRatio is 255 for none, 254 for always
--- female, 0 for always male, else the personality's low byte at or above it is male. nil when this ROM's data has no such byte.
---@param species integer species id
---@param pid integer personality value
---@return integer|nil
function O:gender(species, pid)
  if not (M.INFO and M.INFO_GENDER) or species < 1 or species > M.MAX_SPECIES then return nil end
  local ratio = self.mem.read8(M.INFO + species * M.INFO_BYTES + M.INFO_GENDER)
  if ratio == 255 then return M.GENDERLESS end
  if ratio == 254 then return M.FEMALE end
  if ratio == 0 then return M.MALE end
  return (pid & 0xFF) >= ratio and M.MALE or M.FEMALE
end

--- One Pokémon (party struct of 100 bytes, or box struct of 80) as the fields every list needs, or nil when the slot is empty
---@param a integer address of the struct
---@param party? boolean true for a party struct, false for a box struct
---@return table|nil
function O:read_mon(a, party)
  local mem = self.mem
  if not mon_lib.has_at(mem, a) then return nil end
  local raw = mem.readRange(a, party and MON or M.BOX_MON)
  local species = mon_lib.species(raw)
  if species < 1 or species > M.MAX_SPECIES then return nil end
  local pid = string.unpack("<I4", raw)
  return { species = species, egg = mon_lib.egg_at(mem, a), area = mon_lib.met_area(raw), met = mon_lib.origins(raw) & 0x7F,
    nick = trade.untext(raw:sub(9, 18)), marked = mon_lib.marked(raw), shiny = mon_lib.shiny(raw),
    pid = pid, item = mon_lib.item(raw), gender = self:gender(species, pid), raw = raw }
end

--- The party: the list of mons with their battle numbers
---@return table[]
function O:party()
  local m = self.mem
  local n = m.read8(A.gPlayerPartyCount)
  local out = {}
  if n < 1 or n > 6 then return out end
  for i = 0, n - 1 do
    local a = A.gPlayerParty + i * MON
    local mon = self:read_mon(a, true)
    if mon then
      mon.level, mon.hp, mon.max = m.read8(a + mon_lib.LEVEL), m.read16(a + mon_lib.HP), m.read16(a + mon_lib.HP + 2)
      mon.status = m.read32(a + mon_lib.STATUS)
      out[#out + 1] = mon
    end
  end
  return out
end

--- Every Pokémon in the boxes, in box order
---@return table[]
function O:box_mons()
  local m, out = self.mem, {}
  local base = M.STORAGE_PTR and m.read32(M.STORAGE_PTR)
  if M.PACKED_PC or not base or not ewram(base) then return out end
  for i = 0, M.BOXES * M.SLOTS - 1 do
    local mon = self:read_mon(base + 4 + i * M.BOX_MON, false)
    if mon and not mon.egg then out[#out + 1] = mon end
  end
  return out
end

--- The boxes are looked at less often than the party: this keeps the last look
function O:refresh_boxes() self.boxes = self:box_mons() end

local function badges(save)
  local mask = 0
  for i = 0, 7 do mask = mask | ((save:flag(K.BADGE1_FLAG + i) or 0) << i) end
  return mask
end

--- The snapshot. A table that is valid JSON; nil when no game is loaded
---@return table|nil
function O:snapshot()
  local m = self.mem
  if not self.save:sb1() then return nil end
  local party = self:party()
  if self.boxes == nil then self:refresh_boxes() end
  local snap = { p = {}, z = {}, d = {}, nm = {}, am = {}, tn = {}, nn = {}, im = {}, b = badges(self.save), t = self.save:play_minutes() or 0 }
  local function name(sp) snap.nm[tostring(sp)] = self:_species_name(sp) end
  local function area(sec) if sec <= M.MAX_AREA then snap.am[tostring(sec)] = self:area_name(sec) end end
  local sec = m.read8(A.gMapHeader + 0x14)
  snap.a = sec
  area(sec)
  for _, p in ipairs(party) do
    local e = { s = p.species, l = p.level, h = p.hp, m = p.max, st = p.status & 0xFF }
    if p.shiny then e.sh = 1 end
    e.pv, e.g = p.pid, p.gender
    if p.item ~= 0 then e.it = p.item end
    local tys = self:types(p.species)
    if tys then e.ty = tys end
    if M.NATURE_NAMES and not p.egg then e.nt = p.pid % M.NATURES end
    -- the names go once in tables beside the party (as nm), not in each entry
    for _, t in ipairs(tys or {}) do snap.tn[tostring(t)] = self:type_name(t) end
    if e.nt then snap.nn[tostring(e.nt)] = self:nature_name(e.nt) end
    if e.it and A.gItems then snap.im[tostring(e.it)] = self:item_name(e.it) end
    if p.egg then e.e = 1 elseif p.nick ~= "" then e.n = clean(p.nick) end
    if e.n and self:chosen_name(p.raw) then CHOSEN[e] = true end
    snap.p[#snap.p + 1] = e
    name(p.species)
  end
  -- links and the graveyard: the party first, then the boxes
  local seen = {}
  local function track(mon, in_party)
    if mon.egg then return end
    local fell = mon.marked or (in_party and mon.hp == 0)
    if not seen[mon.area] and mon.area <= M.MAX_AREA and #snap.z < M.MAX_LINKS then
      seen[mon.area] = true
      snap.z[#snap.z + 1] = { mon.area, mon.species, mon.met, fell and 1 or 0 }
      name(mon.species); area(mon.area)
    end
    if fell and #snap.d < M.MAX_DEAD then
      local row = { mon.species, mon.met, mon.area, clean(mon.nick), mon.pid, mon.gender or M.GENDER_UNKNOWN, mon.item }
      if self:chosen_name(mon.raw) then CHOSEN[row] = true end
      snap.d[#snap.d + 1] = row
      name(mon.species); area(mon.area)
    end
  end
  for _, p in ipairs(party) do track(p, true) end
  for _, b in ipairs(self.boxes) do track(b, false) end
  return snap
end

-- ---- two languages: numbers travel, each game reads its own names ------------------------------------------------------------

local NAME_TABLES = { "nm", "am", "tn", "nn", "im" }

-- A copy of the rows where a name nobody chose is replaced by `empty`
local function nameless(rows, key, empty)
  local out = {}
  for i, row in ipairs(rows) do
    if CHOSEN[row] then out[i] = row
    else
      local copy = {}
      for k, v in pairs(row) do copy[k] = v end
      copy[key] = empty
      out[i] = copy
    end
  end
  return out
end

--- The snapshot for a partner whose game is in another language: no name tables, no honor list (words this game holds, with no number
--- the other side could read them by) and a Pokémon's name only when its player chose it. A copy: `snap` is kept.
---@param snap table from `O:snapshot`
---@return table
function M.numbers_only(snap)
  local out = {}
  for k, v in pairs(snap) do out[k] = v end
  for _, k in ipairs(NAME_TABLES) do out[k] = nil end
  out.honor = nil
  out.p, out.d = nameless(snap.p, "n", nil), nameless(snap.d, 4, "")
  return out
end

--- Fills a validated snapshot from this game's ROM by the numbers in it: the name tables `snapshot` would make (whatever came in
--- them is dropped), no honor list, and the species' name for each Pokémon that came without one.
---@param snap table from `M.valid`
---@param all? boolean replace the names that came too: they were told before this game knew of the other language
---@return table snap
function O:name_all(snap, all)
  local nm, am, tn, nn, im = {}, {}, {}, {}, {}
  local function name(sp) nm[tostring(sp)] = self:_species_name(sp) end
  local function area(sec) if sec <= M.MAX_AREA then am[tostring(sec)] = self:area_name(sec) end end
  local function own(sp) local t = self:species_text(sp); return t ~= "" and t or nil end
  area(snap.a)
  for _, e in ipairs(snap.p) do
    name(e.s)
    if e.e == 1 then e.n = nil
    elseif all or (e.n or "") == "" then e.n = own(e.s) end
    for _, t in ipairs(e.ty or {}) do tn[tostring(t)] = self:type_name(t) end
    if e.nt then nn[tostring(e.nt)] = self:nature_name(e.nt) end
    if e.it and A.gItems then im[tostring(e.it)] = self:item_name(e.it) end
  end
  for _, e in ipairs(snap.z) do area(e[1]); name(e[2]) end
  for _, e in ipairs(snap.d) do
    name(e[1]); area(e[3])
    if all or e[4] == "" then e[4] = own(e[1]) or "" end
  end
  snap.nm, snap.am, snap.tn, snap.nn, snap.im, snap.honor = nm, am, tn, nn, im, nil
  return snap
end

-- ---- the partner's snapshot, from the network: every field checked, nothing trusted --------------------------------------------

local function int(v, lo, hi) return math.type(v) == "integer" and v >= lo and v <= hi and v or nil end
local function str(v) return type(v) == "string" and clean(v) or nil end

--- The honor checklist: at most 12 strings of at most 140 plain characters; nil if there is none
---@param h any
---@return string[]|nil
function M.valid_honor(h)
  if type(h) ~= "table" then return nil end
  local out = {}
  for i = 1, math.min(#h, 12) do
    local s = type(h[i]) == "string" and clip((h[i]:gsub("%c", "")), 140)
    if s and s ~= "" then out[#out + 1] = s end
  end
  return #out > 0 and out or nil
end

--- Validates a species' type list.
---@param t any
---@return integer[]|nil
function M.valid_types(t)
  if type(t) ~= "table" then return nil end
  local a, b = int(t[1], 0, M.MAX_TYPE), int(t[2], 0, M.MAX_TYPE)
  if not a then return nil end
  return b and { a, b } or { a }
end

--- Validates and cleans a snapshot received from the partner.
---@param o any
---@return table|nil
function M.valid(o)
  if type(o) ~= "table" then return nil end
  local out = { p = {}, z = {}, d = {}, nm = {}, am = {}, tn = {}, nn = {}, im = {}, b = int(o.b, 0, 255) or 0, t = int(o.t, 0, 6000000) or 0, a = int(o.a, 0, 255) or 0 }
  local lm = int(o.lives_max, 1, 99)
  if lm and int(o.lives, 0, lm) then out.lives, out.lives_max = o.lives, lm end
  if o.modified == 1 then out.modified = 1 end -- The partner's save is marked modified (rule-lock)
  out.honor = M.valid_honor(o.honor)
  if type(o.p) == "table" then
    for i = 1, math.min(#o.p, 6) do
      local e = o.p[i]
      local s = type(e) == "table" and int(e.s, 1, M.MAX_SPECIES)
      if s then
        out.p[#out.p + 1] = { s = s, l = int(e.l, 0, 100) or 0, h = int(e.h, 0, 999) or 0, m = int(e.m, 0, 999) or 0,
          st = int(e.st, 0, 255) or 0, sh = e.sh == 1 and 1 or nil, e = e.e == 1 and 1 or nil, n = str(e.n),
          pv = int(e.pv, 0, 0xFFFFFFFF), g = int(e.g, 0, 2), it = int(e.it, 1, M.MAX_ITEM),
          nt = int(e.nt, 0, M.NATURES - 1), ty = M.valid_types(e.ty) }
      end
    end
  end
  if type(o.z) == "table" then
    for i = 1, math.min(#o.z, M.MAX_LINKS) do
      local e = o.z[i]
      local a, s = type(e) == "table" and int(e[1], 0, M.MAX_AREA), type(e) == "table" and int(e[2], 1, M.MAX_SPECIES)
      if a and s then out.z[#out.z + 1] = { a, s, int(e[3], 0, 100) or 0, e[4] == 1 and 1 or 0 } end
    end
  end
  if type(o.d) == "table" then
    for i = 1, math.min(#o.d, M.MAX_DEAD) do
      local e = o.d[i]
      local s = type(e) == "table" and int(e[1], 1, M.MAX_SPECIES)
      if s then
        out.d[#out.d + 1] = { s, int(e[2], 0, 100) or 0, int(e[3], 0, 255) or 0, str(e[4]) or "",
          int(e[5], 0, 0xFFFFFFFF) or 0, int(e[6], 0, M.GENDER_UNKNOWN) or M.GENDER_UNKNOWN, int(e[7], 0, M.MAX_ITEM) or 0 }
      end
    end
  end
  for key, into in pairs({ nm = out.nm, am = out.am, tn = out.tn, nn = out.nn, im = out.im }) do
    if type(o[key]) == "table" then
      local n = 0
      for k, v in pairs(o[key]) do
        local id = tonumber(k)
        if n < 200 and id and math.type(id) == "integer" and id >= 0 and id <= math.max(M.MAX_SPECIES, M.MAX_ITEM) and type(v) == "string" then
          into[tostring(id)] = clean(v)
          n = n + 1
        end
      end
    end
  end
  return out
end

return M
