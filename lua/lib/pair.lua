-- SPDX-License-Identifier: GPL-3.0-or-later

local mailbox = require("lib.mailbox")
local loader = require("lib.loader")
local strings = require("lib.strings")
local syms = require("data.symbols")
local expected = require("data.expected")
local pairs_table = require("data.pairs")
local rules = require("lib.rules")
local cheats = require("lib.cheats")
local sprites = require("data.sprites")
local art = require("lib.art")
local mon = require("lib.mon")
local tune = require("lib.tune")
local mon_lib = mon
local again = require("lib.again")
local A, K = syms.addr, syms.const
local PRINTER = require("lib.names")("sTextPrinters") -- printer 0: the message box
local FADE_ACTIVE = 7 -- struct PaletteFadeControl: the byte whose bit 7 is `active`
local STORAGE = require("lib.names")("gPokemonStoragePtr") -- the PC
local N = require("lib.names")
-- The game's own drawing of the battle on the way back from the bag, without its first steps: those make the windows again, and the
-- bag had freed them. In a battle that is on screen they are not free: the heap runs out and the game stays in that step for good.
local NO_SPRITES, RESHOW = N("ResetSpriteData"), N("CB2_ReshowBattleScreenAfterMenu")
local RESHOW_STEP = N("gBattleScripting") + 0x21 -- reshowMainState; reshowHelperState goes next
local RESHOW_FROM = 4 -- the sprites' palettes; from here on the steps are the same on every game

local M = {}
M.MON_BYTES = mon.BYTES            -- sizeof(struct Pokemon) of this game (100; 76 on a rebuilt game)
M.TRAINER_BYTES = K.TRAINER_SIZE or 0x28 -- sizeof(struct Trainer); trainerPic at +3 (1.9.2: 0x24 bytes, trainerPic at +0x12)
M.LINK_PLAYER_BYTES = 0x1C         -- sizeof(struct LinkPlayer); trainerId at +4
M.SB2_TRAINER_ID = 0x0A            -- SaveBlock2.playerTrainerId[4]
M.KIND = { LEADER = 1, PAIR = 2, ALONE = 3, LEADER_ALONE = 4, RIVAL = 5 } -- lua/data/pairs.lua
M.PM_TIMEOUT = 600                 -- frames to wait for the partner's party after the battle
M.FINISH_WAIT = 600                -- frames a battle whose partner already finished it, and then went, has to end by itself
M.LEND_WAIT = 600                  -- frames a fighter waits for the reserve's Pokémon (`rm`) before it battles without it
-- The game's wireless task on a Pokemon Center's ground floor (Task_InitUnionRoom): where its heap block keeps the state, the state
-- in which it listens and the one that closes the radio, frees everything and ends the task
M.UNION_ROOM = { STATE = 0x14, LISTENING = 3, CLOSE = 4 }
-- frames a battle waits for the game's wireless task to end (some 80 at most, normally): then it is cancelled. The partner, already in
-- its battle start, gets the game's link error screen some 455 frames after the request: the cancel has to reach it before that.
M.ROOM_WAIT = 300
M.STUCK_FRAMES = 600               -- frames with the battle unable to continue: stuck
M.REDRAW_FRAMES = 180              -- frames the cable waits, at most, for this game to draw the battle again (some 40 normally)
M.OUTCOME = { WON = 1, LOST = 2, DREW = 3, RAN = 4, CAUGHT = 7 }
M.MON_LEVEL = mon.LEVEL + 1        -- struct Pokemon: level at +84 (position 85 of the string), unencrypted; +60 on a rebuilt game
M.STAT = { TOTAL_BATTLES = 7, WILD_BATTLES = 8, TRAINER_BATTLES = 9, POKEMON_CAPTURES = 11 } -- pret constants/game_stat.h

-- one-time trainerbattle modes (pret include/constants/battle_setup.h): the others go as the original
local SINGLE = { [K.TB_SINGLE] = true, [K.TB_CONTINUE_SCRIPT_NO_MUSIC] = true, [K.TB_CONTINUE_SCRIPT] = true,
  [K.TB_SINGLE_NO_INTRO_TEXT] = true }
local DOUBLE = { [K.TB_DOUBLE] = true, [K.TB_CONTINUE_SCRIPT_DOUBLE] = true, [K.TB_CONTINUE_SCRIPT_DOUBLE_NO_MUSIC] = true }
-- CFRU's scaled forms battle as their base form (CFRU gym leaders use type 15, SINGLE_NO_INTRO_TEXT_SCALED); only a
-- game whose record lists them (tools/games/<id>.mjs extraConsts TB_*_SCALED) has the constants, every other mode is its own
local AS = {}
if K.TB_SINGLE_SCALED then AS[K.TB_SINGLE_SCALED] = K.TB_SINGLE end
if K.TB_DOUBLE_SCALED then AS[K.TB_DOUBLE_SCALED] = K.TB_DOUBLE end
if K.TB_SINGLE_NO_INTRO_TEXT_SCALED then AS[K.TB_SINGLE_NO_INTRO_TEXT_SCALED] = K.TB_SINGLE_NO_INTRO_TEXT end

local function hex(s) return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end
local function unhex(h) return (h:gsub("%x%x", function(x) return string.char(tonumber(x, 16)) end)) end
M.hex, M.unhex = hex, unhex

-- ---- rules (pure) -------------------------------------------------------------------------------------------------

--- How is it fought? req = { a, b, flags, mode } as the script left them; defeated(id) -> bool (trainer flag).
--- Returns nil (original battle) or { a, b, lone, keep_b, split }: keep_b = trainer b stays defeated when winning;
--- split = the rival's party is split in order with the small rival. A third value: true = end the script without a
--- battle (a rival already defeated: trainerbattle_no_intro does not check the flag); "continue" = skip the battle and let the
--- script go on with its next command, as after a won battle (a scripted sequence's trainer already beaten with its pair).
---@param req table { a, b, flags, mode }
---@param defeated fun(id:integer):boolean
---@param tbl table? pairs table, defaults to data.pairs
---@return table|boolean|string|nil plan
---@return string? reason
function M.decide(req, defeated, tbl)
  tbl = tbl or pairs_table
  if AS[req.mode] then req = { a = req.a, b = req.b, flags = req.flags, mode = AS[req.mode] } end
  if not (SINGLE[req.mode] or DOUBLE[req.mode]) then return nil, "mode " .. tostring(req.mode) end
  local e = tbl[req.a]
  if not e then return nil, "trainer not in the table" end
  if K.BT_TWO_OPPONENTS and req.flags & K.BT_TWO_OPPONENTS ~= 0 and req.b ~= 0 then -- (FireRed has no two-opponent battles)
    return { a = req.a, b = req.b, lone = false, keep_b = true } -- two that see you at once: they battle together
  end
  local partner, kind = e[1], e[2]
  -- A scripted sequence (Route 111's Winstrates: Victor, then Victoria) battles the pair's trainers one after the other with
  -- trainerbattle_no_intro, which never checks the trainer's flag. The first battle already beat both together (keep_b), so the
  -- second would fight a trainer that is defeated in both games: the script goes on without a battle, to the rest of the
  -- sequence (the Space Center's third Magma grunt and the state var after him: ending the script there left the scene to
  -- start again on every frame)
  if req.mode == K.TB_SINGLE_NO_INTRO_TEXT and kind == M.KIND.PAIR and defeated(req.a) then
    return nil, "defeated together with their pair", "continue"
  end
  if kind == M.KIND.RIVAL then
    if defeated(req.a) then return nil, "rival already defeated", true end
    -- the split needs the small rival's own picture (sprites.small_rival_pic); a game without it (FireRed: the rival is not the
    -- player's character there) has the rival fight alone with the full party, as the leaders who fight alone do (split,
    -- with no picture, showed the same rival twice)
    return { a = req.a, b = 0, lone = true, keep_b = false, split = e[4] > 1 and next(sprites.small_rival_pic) ~= nil }
  end
  if DOUBLE[req.mode] or kind == M.KIND.ALONE or partner == 0 then return { a = req.a, b = 0, lone = true, keep_b = false } end
  if kind == M.KIND.LEADER then return { a = req.a, b = partner, lone = false, keep_b = false } end -- their assistant is still there
  if defeated(partner) then return { a = req.a, b = 0, lone = true, keep_b = false } end
  return { a = req.a, b = partner, lone = false, keep_b = true }
end

--- The battle of a scene under way: its script starts it without a word of the trainer's own and goes on after it.
---@param mode integer the script's trainer battle mode
---@return boolean
function M.in_scene(mode) return (AS[mode] or mode) == K.TB_SINGLE_NO_INTRO_TEXT end

--- The script of a Leader or of the rival gives more after the battle than the trainer's mark (the badge, the rest of the scene).
---@param id integer
---@return boolean
function M.script_gives(id)
  local k = (pairs_table[id] or {})[2]
  return k == M.KIND.LEADER or k == M.KIND.LEADER_ALONE or k == M.KIND.RIVAL
end

--- The other ids of the same battle: a trainer whose party goes by the player's starter has a row for each, equal in every column (the
--- same prize, party size and words).
---@param id integer
---@param tbl table? pairs table, defaults to data.pairs
---@return integer[] ids in order; empty for a trainer with one row
function M.other_rows(id, tbl)
  tbl = tbl or pairs_table
  local e, out = tbl[id], {}
  if not e or e[5] == nil then return out end
  for k, r in pairs(tbl) do
    local same = k ~= id and #r == #e
    for i = 1, same and #e or 0 do same = same and r[i] == e[i] end
    if same then out[#out + 1] = k end
  end
  table.sort(out)
  return out
end

--- A practice battle: its row gives no money (Radical Red's Coach, paid for each battle and fought as often as one pays).
---@param id integer
---@return boolean
function M.practice(id)
  return (pairs_table[id] or {})[3] == 0
end

--- A player's part of an amount split by the prize_split rule (the host's percent; the host is the battle's master, id 0),
--- rounded down: 50 is half for each.
---@param total integer
---@param id integer 0 for the host
---@param pct integer? host percent, default 50
---@return integer
function M.split(total, id, pct)
  pct = pct or 50
  return total * (id == 0 and pct or 100 - pct) // 100
end

-- A trainer's original prize from its pairs row. A row with a sixth column (a rebuilt game, the trainer's level is the
-- player's highest plus that offset, 1 to 100) holds the prize of one level; `top` is the player's highest level.
local function row_prize(row, top)
  if not row then return 0 end
  if row[6] == nil then return row[3] end
  return row[3] * math.max(1, math.min(100, (top or 1) + row[6]))
end

--- The sum of the original prizes of the battle's trainers (both, or one when lone)
---@param a integer first trainer id
---@param b integer second trainer id
---@param lone boolean? only the first trainer battles
---@param tbl table?
---@param top integer? top party level
---@return integer
function M.prize_total(a, b, lone, tbl, top)
  tbl = tbl or pairs_table
  return row_prize(tbl[a], top) + (not lone and row_prize(tbl[b], top) or 0)
end

--- A player's prize: their part (M.split) of the sum of the original prizes of the battle's trainers.
---@param a integer
---@param b integer
---@param lone boolean?
---@param tbl table?
---@param id integer player id
---@param pct integer?
---@param top integer?
---@return integer
function M.prize_share(a, b, lone, tbl, id, pct, top)
  return M.split(M.prize_total(a, b, lone, tbl, top), id, pct)
end

--- A trio battle with a reserve that lent Pokémon is split in three, rounded down; the master (part 0) keeps what the
--- rounding leaves, so the three parts add up to the total. part: 0 the master, 1 the slave, 2 the reserve.
---@param total integer
---@param part integer 0 master, 1 slave, 2 reserve
---@return integer
function M.split3(total, part)
  local third = total // 3
  return part == 0 and total - 2 * third or third
end

--- The highest level in a party string (party_bytes) of `count` Pokémon: the level a scaled trainer row adds its offset to.
---@param party string party bytes
---@param count integer? number of Pokémon
---@return integer
function M.top_level(party, count)
  local top = 1
  for s = 0, (count or 0) - 1 do top = math.max(top, party:byte(s * M.MON_BYTES + M.MON_LEVEL) or 0) end
  return top
end

--- Money after losing: the original takes half (DoWhiteOut); here each player loses pct % of that (money_loss, 50 by default).
---@param m0 integer money before the battle
---@param pct integer? default 50
---@return integer
function M.loss_money(m0, pct) return m0 - (m0 - m0 // 2) * (pct or 50) // 100 end

-- A Pokémon's data: lib/mon.lua reads and writes it in the layout of the game loaded (pret's or 1.9.2's packed one)
M.mon_exp, M.mon_subs, M.mon_pack, M.shiny_value = mon.exp, mon.subs, mon.pack, mon.shiny_value

--- The caught Pokémon becomes the thrower's: their id, their name and their trainer gender. Personality, substructures (IVs,
--- nature, ability, gender...) do not change. If with the thrower's full id the shininess would change, their public id is kept
--- (low 16 bits) and the secret one is chosen that gives the same shiny value it had: so it never changes.
---@param mon string Pokémon bytes
---@param otid integer thrower trainer id (32 bits)
---@param name string thrower name bytes
---@param gender integer trainer gender
---@return string
function M.retrain(mon, otid, name, gender)
  local pid, old = string.unpack("<I4I4", mon)
  local was = M.shiny_value(pid, old)
  if (M.shiny_value(pid, otid) < 8) ~= (was < 8) then
    otid = (otid & 0xFFFF) | ((was ~ (otid & 0xFFFF) ~ (pid & 0xFFFF) ~ (pid >> 16)) << 16)
  end
  -- the name first: the flat layout packs from the subs' raw copy, and its name sits at +31, not +20
  local at = mon_lib.OT_NAME
  mon = mon:sub(1, at) .. name:sub(1, 7) .. mon:sub(at + 8)
  local subs = mon_lib.with_ot_gender(M.mon_subs(mon), gender)
  return M.mon_pack(mon, pid, otid, subs)
end

--- Whether two Pokémon copies are the same one (mon.ident; when only the first 8 bytes of y are known, by those).
---@param x string
---@param y string
---@return boolean
local function same_mon(x, y)
  return x:sub(1, 8) == y:sub(1, 8) and mon.has(x) and (#y < mon.BOX_BYTES or mon.ident(x) == mon.ident(y))
end
M.same_mon = same_mon

function M.pick(mine, theirs)
  if theirs and #theirs == M.MON_BYTES and same_mon(mine, theirs) and M.mon_exp(theirs) > M.mon_exp(mine) then return theirs, true end
  return mine, false
end

--- The party slot (1-6) a Pokémon is in now, or nil. Once the battle ends the player can reorder the party or leave one in the PC,
--- so what comes after it (the partner's copy, an evolution) goes to the Pokémon and never to the slot it had.
---@param party string
---@param id string its bytes (the first 8 do: personality and trainer id; whole, Ninjask and its Shedinja are told apart)
---@param was integer the slot it had: two can be alike, and that one counts first
---@param used? table<integer, boolean> slots of others already found
---@return integer? slot
function M.slot_of(party, id, was, used)
  local function here(s) return not (used and used[s]) and same_mon(party:sub((s - 1) * M.MON_BYTES + 1, s * M.MON_BYTES), id) end
  if here(was) then return was end
  for s = 1, K.PARTY_SIZE do
    if here(s) then return s end
  end
  return nil
end

--- Slots that can battle (1-6): with a species, not an egg, with HP and not marked fallen (marked, not yet buried).
---@param party string
---@param count integer
---@return integer[] slots
function M.eligible(party, count)
  local out = {}
  for i = 1, count do
    local p = party:sub((i - 1) * M.MON_BYTES + 1, i * M.MON_BYTES)
    if mon.has(p) and not mon.egg(p) and mon.hp(p) > 0 and not mon.marked(p) then out[#out + 1] = i end
  end
  return out
end

--- gSelectedOrderFromParty (bytes 1-6, 0 = end) -> valid list of slots; empty if not valid.
---@param raw integer[]
---@param eligible integer[]
---@return integer[]
function M.normalize(raw, eligible)
  local ok, seen, out = {}, {}, {}
  for _, s in ipairs(eligible) do ok[s] = true end
  for i = 1, math.min(#raw, K.MULTI_PARTY_SIZE) do
    local s = raw:byte(i)
    if s == 0 then break end
    if not ok[s] or seen[s] then return {} end
    seen[s] = true
    out[#out + 1] = s
  end
  return out
end

--- Party for the battle: the chosen ones in front, in their order, and the rest empty (the battle only reads the first 3).
--- lent: the reserve's Pokémon (100 bytes) this fighter carries, right after the chosen ones (slot 2 or 5 of the battle).
---@param party string
---@param sel integer[] chosen slots
---@param lent string?
---@return string
function M.arrange(party, sel, lent)
  local out = {}
  for _, s in ipairs(sel) do out[#out + 1] = party:sub((s - 1) * M.MON_BYTES + 1, s * M.MON_BYTES) end
  if lent and #lent == M.MON_BYTES and #out < K.MULTI_PARTY_SIZE then out[#out + 1] = lent end
  return table.concat(out) .. string.rep("\0", (K.PARTY_SIZE - #out) * M.MON_BYTES)
end

--- Party after the battle: the one from before, with each chosen one replaced by its battle copy (base = first own slot, 0 or 3).
---@param backup string
---@param battle string
---@param sel integer[]
---@param base integer
---@return string party
function M.restore(backup, battle, sel, base)
  local slots = {}
  for i = 1, K.PARTY_SIZE do slots[i] = backup:sub((i - 1) * M.MON_BYTES + 1, i * M.MON_BYTES) end
  for i, s in ipairs(sel) do
    local at = (base + i - 1) * M.MON_BYTES
    slots[s] = battle:sub(at + 1, at + M.MON_BYTES)
  end
  return table.concat(slots)
end

-- ---- session ------------------------------------------------------------------------------------------------------

local Pair = {}
Pair.__index = Pair

--- env: { mem, rom_write8 }; send(msg) sends to the partner; save: lib/save.lua
---@param env table
---@param send fun(msg:table)
---@param save table
---@return table Pair
function M.new(env, send, save)
  return setmetatable({ env = env, mem = env.mem, box = mailbox.new(env.mem), send = send, save = save,
    state = nil, inbox = {}, gave = {}, took = 0, results = {}, owed = {}, frame = 0, rules = nil,
    host_rules = nil }, Pair) -- host_rules: the host's shared values (Coop sets it on a guest): they replace the shared keys of rules
end

--- The player's trainer ID, read byte by byte (the field is not 4-aligned).
---@param mem table memory reader
---@return integer
function M.trainer_id(mem)
  local sb2 = mem.read32(A.gSaveBlock2Ptr)
  -- 0x0A is not 4-aligned: the bus read32 aligns the address and would give another value; byte by byte
  local id = 0
  for i = 3, 0, -1 do id = (id << 8) | mem.read8(sb2 + M.SB2_TRAINER_ID + i) end
  return id
end

--- True while a pair battle session is running.
---@return boolean
function Pair:busy() return self.state ~= nil end

--- The battle is over: this game is back on the field (end_battle) and only the party's return, the heal and the look at who evolves
--- are left, while the script that goes on after the battle already shows its boxes: they are shared as before the battle. Only the
--- evolution itself is this game's.
---@return boolean
function Pair:settled()
  local s = self.state
  return s == "merge" or s == "heal" or s == "give" or s == "done" or s == "evolve" and not self.evolving
end

--- "pk" heartbeat: in battle it carries this player's bits of gBattleControllerExecFlags (the controllers it is running)
---@return table
function Pair:keepalive()
  if self.state ~= "battle" then return { t = "pk" } end
  -- rc_park (lib/coop_reserve.lua): the battler parked for the reserve's choice is busy as a player in a menu is, with no limit
  return { t = "pk", s = self.o.sid,
    x = ((self.mem.read32(A.gBattleControllerExecFlags) >> 4 * self.o.id) & 0xF) | (self.rc_park or 0) }
end

--- Battle stuck? gBattleControllerExecFlags carries, for each battler, one bit per player: bits 0-3 of
--- player 0 and 4-7 of player 1, set while that player's controller has not finished the command. With each heartbeat
--- from the partner: am I waiting for a battler to finish that their game is not running, with the cable not having moved since the
--- previous heartbeat? That is how the battle gets stuck if a command never gets to run in one game (the lost block of 3.7, or an
--- own command that does not come back: then it is the partner who waits). If the partner is in a menu their bit stays
--- set, and if something moves over the cable the battle goes on: neither of the two counts. It is counted by heartbeats and not by
--- frames: with no heartbeats (network down) it does not count, 3.5's silence takes care of that. Returns true only once, at
--- 10 s (M.STUCK_FRAMES / how many frames a heartbeat takes).
--- A heartbeat without a session (`s`) means the partner's pair is idle: its game left this battle (it ended before any link traffic) and no cable command will ever come. 10 s of those in a row end the battle here too (counted like the above).
---@param msg table
---@param every integer frames per heartbeat
---@return boolean stuck
function Pair:on_pk(msg, every)
  if self.state == "battle" and not self.aborting and msg.s == nil then
    self.pk_away = (self.pk_away or 0) + 1
    return self.pk_away == M.STUCK_FRAMES // every
  end
  if not self:mine(msg) or type(msg.x) ~= "number" or self.state ~= "battle" or self.aborting then return false end
  self.pk_away = 0
  local x = math.tointeger(msg.x) or 0xF
  local cable = self.box:u32("VL_SENT") .. "/" .. self.box:u32("VL_RECV")
  local waiting = (self.mem.read32(A.gBattleControllerExecFlags) >> 4 * (1 - self.o.id)) & ~x & 0xF ~= 0
  self.pk_stuck = waiting and cable == self.pk_cable and (self.pk_stuck or 0) + 1 or 0
  self.pk_cable = cable
  return self.pk_stuck == M.STUCK_FRAMES // every
end

local function party_bytes(m) return m.readRange(A.gPlayerParty, K.PARTY_SIZE * M.MON_BYTES) end
local function write_party_at(m, at, s)
  for i = 0, #s - 4, 4 do m.write32(at + i, (string.unpack("<I4", s, i + 1))) end
end
local function write_party(m, s) write_party_at(m, A.gPlayerParty, s) end
M.party_bytes, M.write_party_at = party_bytes, write_party_at

--- ROM literals that are changed during the battle (lua/data/expected.lua: experience and link items).
--- It only writes if what is there is the original or the changed one; otherwise it is not touched and a warning is given.
--- keep: { name = true } of literals left original even when on (items_mask: the game's own "can't use items" stays).
---@param on boolean
---@param keep table<string,boolean>?
---@return boolean done
function Pair:patch_literals(on, keep)
  local done = true
  for i, l in ipairs(expected.literals) do
    local orig, patched = l[3], string.format("%08x", syms.literals[i][5])
    patched = patched:sub(7, 8) .. patched:sub(5, 6) .. patched:sub(3, 4) .. patched:sub(1, 2) -- little endian
    local want = (on and not (keep and keep[l[1]])) and patched or orig
    local have = hex(self.mem.readRange(l[2], 4))
    if have ~= want then
      if have ~= orig and have ~= patched then done = false
      else
        local bytes = unhex(want)
        for k = 1, 4 do self.env.rom_write8(l[2] - 0x08000000 + k - 1, bytes:byte(k)) end
      end
    end
  end
  return done
end

--- Prepares this game. o = { id (0 master, 1 slave), role (1 = talked to the trainer or found the wild Pokémon), a, b, lone,
--- keep_b, tids, sid, wild (wild battle), wa, wb (the two wild Pokémon, 100 bytes in hex), duel (1 single,
--- 2 double; the Final Duel, each with their whole party and nothing kept) }.
--- sid: identifier of this session (set by whoever requests the battle). Every battle message carries it and one from
--- another session is discarded: after a cut, what was still on its way from the previous battle does not slip into the next one.
--- A trio pick with a reserve: lend = true (a reserve was named), lent = the reserve's Pokémon this fighter carries (100
--- bytes), false for none, nil while its `rm` has not arrived (the choice waits for it: Pair:lend).
---@param o table session options
function Pair:begin(o)
  local m = self.mem
  self.o = o
  self.lent, self.lend_back, self.lend_frame = o.lent, nil, nil
  -- the outgoing queue may hold commands the cut battle never got to send: they are not from this session
  self.box:vl_reset()
  self.inbox, self.partner_sel, self.partner_pm, self.sel = {}, nil, nil, nil
  self.base = o.id == 0 and 0 or K.MULTI_PARTY_SIZE -- first own slot in the battle party
  self.main_seen, self.menu_snap, self.items_sent, self.items_recv = false, nil, 0, 0
  self.amulet, self.lamulet, self.partner_lamulet, self.last_stages, self.stage_snap = false, false, false, nil, nil
  self.lm_seq, self.lm_mon, self.lm_q, self.lm_sent = nil, nil, nil, 0
  self.cs_sent, self.catch, self.giving, self.evo, self.evolving, self.release_cmd = false, nil, false, {}, nil, nil
  self.down_said, self.fought, self.left_at = false, false, nil
  self.redraw, self.bare, self.other_snap, self.gave, self.took = nil, nil, nil, {}, 0
  self.partner_pd, self.pickup, self.active_rules = nil, false, nil
  self.choosing, self.unused, self.partner_un = false, nil, nil
  self.backup = party_bytes(m)
  self.backup_count = m.read8(A.gPlayerPartyCount)
  self.pd_cfru, self.sent_close, self.seen_close = nil, nil, nil
  self.money0 = self.save:money()
  self.bag0 = self.save:bag_raw()
  self.locked = o.role == 1 -- the player's control is locked by the battle (trainer script, choice or start)
  -- Whoever was asked is free in the field until the two games have told each other their Pokemon (a round trip). A script of theirs
  -- started in that time (a talk with the same trainer) went on under the battle's start, and its own trainer battle took the pair
  -- battle's place: that player fought alone and the other one got the game's link error. So the controls are held from here on.
  self.held = false
  self:_hold()
  self.aborting, self.finishing, self.pk_stuck, self.pk_cable, self.pk_away = nil, nil, 0, nil, 0
  self.room_wait = 0
  self.state = "select"
end

-- ---- cancelled battle ----
-- The states that come after the battle's end in this game: its result stands, whatever happens to the partner
local AFTER_BATTLE = { closing = true, merge = true, heal = true, give = true, evolve = true, done = true }

--- Whether the battle goes on here without the partner: their game already ended it and sent its party, so it ended for both and
--- this one only has its last messages left. A Final Duel never does.
---@return boolean
function Pair:goes_on()
  return self.state == "battle" and self.partner_pm ~= nil and not self.aborting and not (self.o and self.o.duel)
end

--- Whether this player already caught a wild Pokémon in the battle under way ("cs" arrived; on the master, its own code). Only the
--- thrower's game keeps it, and the partner's may have ended the battle already: undone here, the Pokémon would be nobody's.
---@return boolean
function Pair:caught_mine()
  local o = self.o
  return self.state == "battle" and o ~= nil and o.wild == true and not o.duel and self.box:u8("CATCH_WHO") == o.id + 1
end

--- Whether the game has left the battle and is on its way to the map: the trainer's mark is set and the script waits for the map with
--- the badge still to give. Cut there, the trainer stayed beaten with nothing given. M.FINISH_WAIT frames at most, as any other end.
---@return boolean
function Pair:left_battle()
  return self.state == "battle" and self.left_at ~= nil and self.frame - self.left_at <= M.FINISH_WAIT
end

--- The game's own battle again, as the script asked for it (a pair battle that began left its own type and opponents).
---@param mem table memory accessor
---@param req table { a, b, flags } what the script had left (Coop:_on_trainer_battle)
function M.as_asked(mem, req)
  mem.write16(A.gTrainerBattleOpponent_A, req.a)
  if A.gTrainerBattleOpponent_B then mem.write16(A.gTrainerBattleOpponent_B, req.b) end
  mem.write32(A.gBattleTypeFlags, req.flags)
  mem.write32(A.gMain + 8, A.CB2_EndTrainerBattle | 1)
end

--- The battle that is being cancelled is fought alone, from its beginning, by the player whose script asked for it: the script goes on.
function Pair:then_alone()
  if self.aborting and self.o.orig and self.o.role == 1 then self.release_cmd = mailbox.CMD.TRAINER_BATTLE end
end

--- The partner left or does not respond: nobody is left blocked. Before the battle the preparation is undone; during the
--- battle the Thumb code cuts it (PB_ABORT) and returns to the overworld; in both cases the party, the bag and the money return to how they were
--- before the battle and the trainer stays undefeated. If the battle had already ended in this game, its result stays (the
--- trainer's script already went on: badge, item) and the partner is simply no longer waited for. Returns true if it cancels anything:
--- false once the battle ended here (nothing is undone, so the player is not told that it was cancelled).
--- The partner's party ("pm") is in: the battle ended in their game and what it gave them stays. Everything their game had to say
--- on the cable came before it, so this one ends by itself too: undone here only, this player alone would lose what it won.
--- M.FINISH_WAIT frames at most. A battle where this player already caught the wild Pokémon is cut as any other, but counts as the
--- catch it was (caught_mine): nothing is undone and they keep it.
---@param why string?
---@return boolean
function Pair:abort(why)
  if not self.state or self.aborting then return false end
  if self:goes_on() then
    self.finishing = self.finishing or { from = self.frame, why = why or "cancelled" }
    return false
  end
  self.aborting = why or "cancelled"
  return not AFTER_BATTLE[self.state] and not self:caught_mine() and not self:left_battle()
end

-- The partner's gLinkPlayers entry (its version at +0): the other multiplayer id.
function Pair:_partner_link() return A.gLinkPlayers + (self.o.id ~ 1) * M.LINK_PLAYER_BYTES end

-- Returns nil (waiting), the result when finished or "go" (follow the normal ending: the battle had already ended here).
function Pair:_pump_abort(overworld, stub_free)
  local box, m, st = self.box, self.mem, self.state
  if st == "menu_out" then
    if not overworld then self.state = "menu_in" end
    return nil
  elseif st == "menu_in" then
    if overworld then self.state = "cancel" end -- the choose screen closes with the player; then it is cancelled
    return nil
  elseif st == "select" or st == "chosen" or st == "ready" or st == "queued" then
    -- the wild battle did not start: whoever found it battles it alone (1v1), with the encounter's Pokémon
    if self.o.wild and self.o.role == 1 then self.release_cmd = mailbox.CMD.WILD_BATTLE end
    self.state = "cancel"
  elseif st == "starting" or st == "battle" then
    local ab = box:u8("PB_ABORT")
    if ab == 0 then
      if self:left_battle() and not overworld then return nil end
      -- The code ends the battle by putting gPreBattleCallback1 back into callback1, and the game writes it only when the battle
      -- takes callback1 over (after the two games met). Cut before that, it holds nothing (zero after a boot): callback1 would stay
      -- empty and the game without the mod. What callback1 holds now is what it must get back.
      local cb1 = m.read32(A.gMain)
      -- The game's link error screen empties callback1 (the partner's game took too long): it gets the mod's back.
      if cb1 == 0 then cb1 = loader.entry() or (A.CB1_Overworld | 1) end
      if cb1 == (A.CB1_Overworld | 1) or cb1 == loader.entry() then m.write32(A.gPreBattleCallback1, cb1) end
      box:set_u8("PB_ABORT", 1)
      return nil
    end
    if ab == 1 then
      if st == "starting" and not overworld then self.state = "battle"
      elseif st == "battle" and overworld then -- it ended by itself before the cut arrived: normal ending, without waiting for the other
        box:set_u8("PB_ABORT", 0)
        if self.o.duel then -- the Final Duel's own ending: no prize, loss, experience or statistics
          self:end_duel()
        else
          self:end_battle()
          self:merge()
        end
        return "go"
      end
      return nil
    end
    if not overworld then return nil end -- cut: still returning to the overworld
    box:set_u8("PB_ABORT", 0)
    if self:caught_mine() then -- the cut left its own outcome (ran)
      m.write8(A.gBattleOutcome, M.OUTCOME.CAUGHT)
      self:end_battle()
      self:merge()
      return "go"
    end
    self.state = "cancel"
  elseif st == "merge" then
    self:merge()
    return "go"
  elseif st ~= "cancel" and st ~= "release" then
    return "go"
  end

  if self.state == "cancel" and overworld then
    write_party(m, self.backup)
    m.write8(A.gPlayerPartyCount, self.backup_count)
    if self.bag0 then self.save:set_bag_raw(self.bag0) end
    if self.money0 then self.save:set_money(self.money0) end
    box:set_u8("VL_ACTIVE", 0)
    box:set_u8("PB_DUEL", 0)
    self:patch_literals(false)
    art.partner_version(m, self:_partner_link(), false)
    self.r = { duel = self.o.duel, outcome = 0, aborted = self.aborting, at = st, sent = box:u32("VL_SENT"), recv = box:u32("VL_RECV"),
      money = self.save:money(), sel = self.sel, exp = {} }
    self.state = "release"
  end
  if self.state == "release" then
    if self.held and not self.locked then m.write8(A.sLockFieldControls, 0) end -- nothing but our hold: no menu, no battle start
    self.held = false
    if not self.locked and box:idle() then return self:close() end
    if stub_free then
      if self.release_cmd == mailbox.CMD.WILD_BATTLE then self:_write_mon("WILD_A", unhex(self.o.own_wa or self.o.wa)) end
      if self.release_cmd == mailbox.CMD.TRAINER_BATTLE then M.as_asked(m, self.o.orig) end
      box:send({ cmd = self.release_cmd or mailbox.CMD.PAIR_RELEASE })
      self.locked = false
    end
  end
  return nil
end

--- Is the message from the session in progress?
---@param msg table
---@return boolean
function Pair:mine(msg) return self.state ~= nil and msg.s == self.o.sid end

--- Sends the partner a battle message, with the session identifier
---@param msg table
---@return any
function Pair:tell(msg)
  msg.s = self.o.sid
  return self.send(msg)
end

--- Slave: the master no longer waits for the slave to show each command and the slave runs behind. What arrives apart
--- from the cable (lq, cs, ct) is applied in its place: after handing the game the cable commands that arrived earlier.
---@param fn fun(self:table,msg:table)
---@param msg table
function Pair:in_order(fn, msg)
  if self.state and self.o.id == 1 and (#self.inbox > 0 or self.box:vl_in_space() < mailbox.VL_RING) then
    self.inbox[#self.inbox + 1] = { fn, msg }
  else
    fn(self, msg)
  end
end

--- Queues the partner's cable commands ("vl") and feeds them to the game once the cable is up.
---@param msg table
---@return boolean accepted
function Pair:on_vl(msg)
  local list = msg.c
  if not self:mine(msg) or type(list) ~= "table" then return false end
  for _, h in ipairs(list) do
    if type(h) == "string" and #h == mailbox.VL_CMD_BYTES * 2 and not h:find("[^%x]") then
      self.inbox[#self.inbox + 1] = unhex(h)
      if h:sub(1, 4):upper() == "FF5F" then self.seen_close = true end -- the partner's LINKCMD_READY_CLOSE_LINK (see closing)
    end
  end
  -- as soon as it arrives (between frames), with the cable already in place: the game picks it up on the next frame, not one later.
  -- Before it is in place ("queued" state) the queue is emptied: what arrives earlier waits in the inbox.
  if self.box:u8("VL_ACTIVE") == 1 then self:feed() end
  return true
end

--- Moves the inbox to the cable's input queue: cable commands and, in their place, the in_order messages (with the cable
--- queue empty).
function Pair:feed()
  local box = self.box
  while #self.inbox > 0 and not self:_redrawing() do
    local h, space = self.inbox[1], box:vl_in_space()
    if type(h) == "table" and space == mailbox.VL_RING then
      table.remove(self.inbox, 1)
      h[1](self, h[2])
    elseif type(h) == "string" and space > 0 then
      box:vl_put_in(table.remove(self.inbox, 1))
    else
      break
    end
  end
end

--- The frame after the sprites went (Pair:_give): the game draws its battle again, from the sprites on
function Pair:_draw_battle()
  if not self.bare or self.frame - self.bare < 2 then return end -- 2: the message can come before this frame's turn or after it
  self.bare = nil
  local m = self.mem
  if m.read32(A.gMain + 4) ~= NO_SPRITES then return end
  m.write8(RESHOW_STEP, RESHOW_FROM)
  m.write8(RESHOW_STEP + 1, 0)
  m.write32(A.gMain + 4, RESHOW)
end

--- Whether this game is drawing the battle again after a Pokémon came back (Pair:_give): no command of the cable reaches it until
--- the screen is whole, or a message or an attack would be drawn on half a screen. The partner's game waits, as with a slow network.
---@return boolean
function Pair:_redrawing()
  if not self.redraw then return false end
  local whole = self.mem.read32(A.gMain + 4) == (A.BattleMainCB2 | 1) and self.mem.read8(A.gPaletteFade + FADE_ACTIVE) & 0x80 == 0
  if whole or self.frame - self.redraw > M.REDRAW_FRAMES then self.redraw = nil end
  return self.redraw ~= nil
end

--- "ps": the slots and species the partner chose
---@param msg table
function Pair:on_ps(msg)
  if self:mine(msg) and type(msg.sel) == "table" then self.partner_sel = msg end
end

--- "pm": the battle party as it ended up in the partner's game (600 bytes in hex)
---@param msg table
function Pair:on_pm(msg)
  local h = msg.p
  if self:mine(msg) and type(h) == "string" and #h == K.PARTY_SIZE * M.MON_BYTES * 2 and not h:find("[^%x]") then
    self.partner_pm = unhex(h)
    self.partner_pd = math.tointeger(msg.pd)
    self.partner_lamulet = msg.am == true
    self.partner_un = math.tointeger(msg.un)
  end
end

local ACTION_ITEM, ACTION_SCRIPT, CTRL_ITEM = 1, 10, 35 -- B_ACTION_USE_ITEM, B_ACTION_EXEC_SCRIPT; the answers' commands
local RUN_ITEMS = { [80] = true, [81] = true } -- Poke Doll and Fluffy Tail: the same ids in every game

--- The game that runs the battle: what each player chose this turn and has not used yet, by battler.
function Pair:watch_unused()
  if self.o.id ~= 0 or not (A.gBattleMainFunc and A.gChosenActionByBattler and A.gBattleBufferB) then return end
  local m = self.mem
  if m.read32(A.gBattleMainFunc) & ~1 == A.HandleTurnActionSelectionState & ~1 then
    self.choosing, self.unused = true, nil
    return
  end
  if self.choosing then -- the turn starts
    self.choosing, self.unused = false, {}
    for b = 0, 2, 2 do
      if m.read8(A.gChosenActionByBattler + b) == ACTION_ITEM then
        local at = A.gBattleBufferB + b * 0x200
        self.unused[b] = m.read8(at + 1) | m.read8(at + 2) << 8
      end
    end
  end
  if self.unused and m.read8(A.gCurrentActionFuncId) == ACTION_SCRIPT then
    local n = m.read8(A.gCurrentTurnActionNumber)
    if n < 4 then self.unused[m.read8(A.gBattlerByTurnOrder + n)] = nil end -- its turn came
  end
end

--- What this player chose and never used, back in the bag: once, and only an item that left this bag in this battle.
function Pair:_put_back()
  local m, o = self.mem, self.o
  local id = self.partner_un
  if o.id == 0 then id = self.unused and self.unused[0]
  elseif not id and A.gBattleBufferB and self.r.outcome == M.OUTCOME.CAUGHT and self.r.catch_who == 1
    and m.read8(A.gAbsentBattlerFlags) & 4 == 0 then -- (nobody left standing chose nothing that turn: the answer is an older one)
    local at = A.gBattleBufferB + 2 * 0x200
    if m.read8(at) == CTRL_ITEM then id = m.read8(at + 1) | m.read8(at + 2) << 8 end -- its last answer was the item
  end
  self.unused, self.partner_un = nil, nil
  if id and id ~= 0 and (RUN_ITEMS[id] or self.save:is_ball_in(id, self.bag0)) and self.save:put_back(id, self.bag0) then self.r.put_back = id end
end

-- ---- items in battle ----
-- An item (Potion, Antidote, Ether...) is used from the bag of whoever uses it and its effect is applied in THEIR game: to the
-- Pokémon in their party (and to their gBattleMons, which on the slave does not count). When returning from the bag to the battle, if their
-- Pokémon changed they are sent to the other game ("iu"), which copies them and updates HP, status and PP of the battler on the field.
-- Battle items (X Attack, Dire Hit...) do not touch the party: they change the battler's stat stages (+0x18, 8 bytes) and
-- Focus Energy (status2); they also go in "iu" (st), for each battler carrying one of their own Pokémon. They go
-- as a difference (what changed while the bag was open): on the slave those stages are not the battle's (the
-- master does not send them; they are at 0), so only what the item added counts.
-- sizeof(struct BattlePokemon) and its fields: pret's (stages +0x18, pp +0x24, hp +0x28, item +0x2E, status1 +0x4C, status2 +0x50)
-- unless the data place them elsewhere (K.BM_*: 1.9.2's struct is 0x60 bytes)
M.BM_BYTES = K.BM_BYTES or 0x58
local SPRITE_BYTES, SPRITE_FLAGS, SPRITE_DATA0, SPRITE_INVISIBLE = 0x44, 0x3E, 0x2E, 4 -- struct Sprite (flags: bit0 in use)
local MON_LEVEL = 84 -- struct Pokemon.level (unencrypted)
local SPRITE_X, OFF_X = 0x20, 304 -- struct Sprite.x; right of the 240 px screen
local BM_STAGES, BM_STATUS2 = K.BM_STAGES or 0x18, K.BM_STATUS2 or 0x50
local BM_MOVES, STATUS2_TRANSFORMED = 0x0C, 1 << 21 -- pret's
local BM_PP, BM_HP, BM_STATUS1 = K.BM_PP or 0x24, K.BM_HP or 0x28, K.BM_STATUS1 or 0x4C
-- Where the engine applies a bag item in the battle script (1.9.2: BS_ItemRestoreHP and the others read
-- gBattleStruct->itemPartyIndex[battler], which the party menu sets in the game of whoever used it), the slot goes in "iu" (ip)
-- and the game running the battle writes it into its own struct before the script reads it. K absent (pret): the item works
-- on the party in the bag's game and "iu" carries the result (p, st).
local BS_ITEM_PARTY = K.BS_ITEM_PARTY_INDEX

-- Battlers on the players' side (0 and 2) that now carry a Pokémon from slots [base, base + 3)
local function my_battlers(m, base)
  local out = {}
  for b = 0, 2, 2 do
    local idx = m.read16(A.gBattlerPartyIndexes + 2 * b)
    if idx >= base and idx < base + K.MULTI_PARTY_SIZE then out[#out + 1] = b end
  end
  return out
end
-- { [battler] = party slot } of the item used from this game's bag on that battler's turn (BS_ITEM_PARTY); clear = mark them unused
local function item_slots(m, base, clear)
  local out, bs = {}, m.read32(A.gBattleStruct)
  for _, b in ipairs(my_battlers(m, base)) do
    if clear then m.write8(bs + BS_ITEM_PARTY + b, K.PARTY_SIZE)
    else
      local ip = m.read8(bs + BS_ITEM_PARTY + b)
      if ip >= base and ip < base + K.MULTI_PARTY_SIZE then out[#out + 1] = { b = b, i = ip } end
    end
  end
  return out
end
-- The stages an item from this game's bag can change: those of the battlers with this player's Pokémon and of the one this player
-- commands (0 for the host, 2 for the guest), which may be the partner's.
local function stages_of(m, base)
  local st, own = {}, my_battlers(m, base)
  own[#own + 1] = base == 0 and 0 or 2
  for _, b in ipairs(own) do
    local bm = A.gBattleMons + b * M.BM_BYTES
    st[b] = { s = m.readRange(bm + BM_STAGES, 8), f = m.read32(bm + BM_STATUS2) & K.STATUS2_FOCUS_ENERGY }
  end
  return st
end
--- { { b, d = { 8 differences }, f = 1 if Focus Energy was set } } of the battlers that changed between x (before) and y
---@param x table stage snapshot before
---@param y table stage snapshot after
---@return table[]
function M.stage_delta(x, y)
  local out = {}
  for b, now in pairs(y) do
    local was = x[b]
    if was then
      local d, any = {}, false
      for i = 1, 8 do
        d[i] = string.unpack("i1", now.s, i) - string.unpack("i1", was.s, i)
        any = any or d[i] ~= 0
      end
      local f = (now.f ~= 0 and was.f == 0) and 1 or 0
      if any or f == 1 then out[#out + 1] = { b = b, d = d, f = f } end
    end
  end
  table.sort(out, function(p, q) return p.b < q.b end)
  return out
end

M.mon_pp = mon.pp

function M.gifts(was, now, base)
  local out = {}
  for k = 0, K.MULTI_PARTY_SIZE - 1 do
    local x, y = was:sub(k * M.MON_BYTES + 1, (k + 1) * M.MON_BYTES), now:sub(k * M.MON_BYTES + 1, (k + 1) * M.MON_BYTES)
    if x ~= y and mon.has(x) and mon.ident(x) == mon.ident(y) then
      local h, p, q, pp, any = mon.hp(y) - mon.hp(x), mon.pp(x), mon.pp(y), {}, false
      for i = 1, 4 do
        pp[i] = math.max(0, (q >> 8 * (i - 1) & 0xFF) - (p >> 8 * (i - 1) & 0xFF))
        any = any or pp[i] > 0
      end
      local cured = string.unpack("<I4", x, mon.STATUS + 1) ~= 0 and string.unpack("<I4", y, mon.STATUS + 1) == 0
      if h > 0 or cured or any then
        out[#out + 1] = { i = base + k, id = hex(mon.ident(y)), h = math.max(0, h), s = cured and 1 or 0, pp = pp }
      end
    end
  end
  return out
end

local function small(v, max) return math.type(v) == "integer" and v >= 0 and v <= max end
local function good_gift(e, base)
  if type(e) ~= "table" or not small(e.i, K.PARTY_SIZE - 1) or e.i < base or e.i >= base + K.MULTI_PARTY_SIZE then return false end
  if type(e.id) ~= "string" or not small(e.h, 999) or not small(e.s, 1) or type(e.pp) ~= "table" then return false end
  for i = 1, 4 do if not small(e.pp[i], 99) then return false end end
  return true
end

--- The most PP each move of a Pokémon can have (its PP Ups counted); nil for one without data (no move, or a layout not known).
local MOVE_ROW, MOVE_PP, PP_BONUSES = 12, 4, 8 -- struct BattleMove and its pp; ppBonuses in the growth substructure
local function most_pp(m, one)
  local out, table_at = {}, K.CFRU_MOVES or N("gBattleMoves")
  if not table_at or (K.MON_FLAT or 0) ~= 0 then return out end
  local ups = mon.subs(one).G:byte(PP_BONUSES + 1)
  for i, id in ipairs(mon.moves(one)) do
    local pp = id > 0 and m.read8(table_at + id * MOVE_ROW + MOVE_PP) or 0
    if pp > 0 then out[i] = pp + pp * 20 * (ups >> 2 * (i - 1) & 3) // 100 end
  end
  return out
end

--- A Pokémon's bytes with what a medicine did to it.
---@param one string the Pokémon's bytes
---@param e table an `o` entry
---@param most table? the most PP of each move: two Ethers can cross
---@return string
function M.with_gift(one, e, most)
  local function u16(at) return (string.unpack("<I2", one, at + 1)) end
  local function put(at, bytes) one = one:sub(1, at) .. bytes .. one:sub(at + #bytes + 1) end
  put(mon.HP, string.pack("<I2", math.min(math.max(u16(mon.HP), u16(mon.HP + 2)), u16(mon.HP) + e.h))) -- maxHP follows hp
  if e.s == 1 then put(mon.STATUS, string.pack("<I4", 0)) end
  local pp, any = mon.pp(one), false
  for i = 0, 3 do
    any = any or e.pp[i + 1] > 0
    local has = pp >> 8 * i & 0xFF
    local v = math.max(has, math.min(mon.PP_MASK, most and most[i + 1] or mon.PP_MASK, has + e.pp[i + 1]))
    pp = pp & ~(0xFF << 8 * i) | v << 8 * i
  end
  if any then
    local pid, otid = string.unpack("<I4I4", one)
    one = mon.pack(one, pid, otid, mon.with_pp(mon.subs(one), pp))
  end
  return one
end

-- Three Pokémon with a list of `o` entries done to those of them it names
local function three_with(m, three, list, base)
  local out = {}
  for k = 0, K.MULTI_PARTY_SIZE - 1 do
    local one = three:sub(k * M.MON_BYTES + 1, (k + 1) * M.MON_BYTES)
    for _, e in ipairs(list) do
      if e.i == base + k and mon.has(one) and hex(mon.ident(one)) == e.id then one = M.with_gift(one, e, most_pp(m, one)) end
    end
    out[k + 1] = one
  end
  return table.concat(out)
end

--- Copies HP, status and PP of a Pokémon to its battler. The PP of a move the battler does not have from its party (Transform, Mimic)
--- are the battle's own and stay, as with the game's own Ether.
local function to_battler(m, b, one)
  local bm = A.gBattleMons + b * M.BM_BYTES
  local pp = M.mon_pp(one) -- 4 bytes, one per move (byte by byte: 1.9.2's pp[] is at an odd offset)
  local copied, moves = m.read32(bm + BM_STATUS2) & STATUS2_TRANSFORMED ~= 0, mon_lib.moves(one)
  for i = 0, 3 do
    local has = m.read16(bm + BM_MOVES + 2 * i) -- 0: the joined game does not keep them
    if not copied and (has == 0 or has == moves[i + 1]) then m.write8(bm + BM_PP + i, (pp >> (8 * i)) & 0xff) end
  end
  m.write16(bm + BM_HP, (string.unpack("<I2", one, mon_lib.HP + 1))) -- the layout's HP and status (86/80; the flat 62/56)
  m.write32(bm + BM_STATUS1, (string.unpack("<I4", one, mon_lib.STATUS + 1)))
end

--- A Pokémon that was down in its place on the field stands again: the game counts it as there from now on, and draws the battle again,
--- or it would fight with neither picture nor box.
---@param b integer its battler
function Pair:_stands(b)
  local m = self.mem
  m.write8(A.gAbsentBattlerFlags, m.read8(A.gAbsentBattlerFlags) & ~(1 << b))
  if m.read32(A.gMain + 4) == (A.BattleMainCB2 | 1) and NO_SPRITES and RESHOW then
    m.write32(A.gMain + 4, NO_SPRITES) -- one frame of it; Pair:_draw_battle goes on
    self.redraw, self.bare = self.frame, self.frame
  end
end

--- The partner's medicine on this player's own Pokémon (`o`): done here too, to the Pokémon where it is now (a menu holds the party in
--- battle order) and to its battler.
---@param list table[] the message's `o`
function Pair:_give(list)
  local m, good = self.mem, {}
  for k = 1, K.MULTI_PARTY_SIZE do if good_gift(list[k], self.base) then good[#good + 1] = list[k] end end
  for _, e in ipairs(good) do
    for j = 0, K.PARTY_SIZE - 1 do
      local at = A.gPlayerParty + (e.i + j) % K.PARTY_SIZE * M.MON_BYTES -- its own place first
      local one = m.readRange(at, M.MON_BYTES)
      if mon.has(one) and hex(mon.ident(one)) == e.id then
        local new = M.with_gift(one, e, most_pp(m, one))
        write_party_at(m, at, new)
        if mon.hp(one) == 0 and mon.hp(new) > 0 then self.down_said = false end
        for b = 0, 2, 2 do
          if m.read16(A.gBattlerPartyIndexes + 2 * b) == e.i then
            to_battler(m, b, new)
            if mon.hp(one) == 0 and mon.hp(new) > 0 then self:_stands(b) end
          end
        end
        break
      end
    end
  end
  -- a menu open here: what the partner did is not this player's doing when it closes
  if self.menu_snap then self.menu_snap = three_with(m, self.menu_snap, good, self.base) end
end

--- CFRU keeps the Pay Day uses per party index in its dynamic battle struct (freed with the battle): 5 x level x uses, as its
--- givepaydaymoney sums them. Polled on the master while the battle runs, the last sum kept.
function Pair:watch_payday()
  if not K.CFRU_PAYDAY_NEWBS then return end
  local m = self.mem
  local bs = m.read32(K.CFRU_PAYDAY_NEWBS)
  if bs >> 24 ~= 2 then return end -- an EWRAM pointer (0 before the battle struct exists)
  local sum, party = 0, party_bytes(m)
  for i = 0, K.PARTY_SIZE - 1 do
    sum = sum + 5 * party:byte(i * M.MON_BYTES + M.MON_LEVEL) * m.read8(bs + K.CFRU_PAYDAY_OFF + i)
  end
  if sum > 0 then self.pd_cfru = math.min(sum, 0xFFFF) end
end

--- Polls the bag state and sends the party and stat changes of a used item to the partner ("iu").
function Pair:watch_items()
  if self:_redrawing() then return end -- not a menu
  local m = self.mem
  local in_main = m.read32(A.gMain + 4) == (A.BattleMainCB2 | 1)
  local at, other = A.gPlayerParty + self.base * M.MON_BYTES, K.MULTI_PARTY_SIZE - self.base
  local other_at = A.gPlayerParty + other * M.MON_BYTES
  if in_main then self.main_seen = true end
  if not self.main_seen then return end
  if in_main then
    -- Amulet Coin: doubles half the prize of whoever carries it if one of their Pokémon goes out to the field with it. The reserve's
    -- lent Pokémon (the slot after this player's own choice) is the reserve's: its coin doubles the reserve's third (lamulet), not ours
    local lent_at = self.lent and self.sel and (self.base + #self.sel)
    for _, b in ipairs(my_battlers(m, self.base)) do
      local slot = m.read16(A.gBattlerPartyIndexes + 2 * b) -- the party's item: gBattleMons is empty in the joined game
      if mon.item(m.readRange(A.gPlayerParty + slot * M.MON_BYTES, M.MON_BYTES)) == K.ITEM_AMULET_COIN then
        if lent_at and slot == lent_at then self.lamulet = true else self.amulet = true end
      end
    end
  end
  if not in_main and not self.menu_snap then
    self.menu_snap = m.readRange(at, K.MULTI_PARTY_SIZE * M.MON_BYTES)
    self.other_snap = m.readRange(other_at, K.MULTI_PARTY_SIZE * M.MON_BYTES)
    self.stage_snap = self.last_stages or stages_of(m, self.base)
    if BS_ITEM_PARTY then item_slots(m, self.base, true) end
  elseif in_main and self.menu_snap then
    local now, st = m.readRange(at, K.MULTI_PARTY_SIZE * M.MON_BYTES), M.stage_delta(self.stage_snap, stages_of(m, self.base))
    local ip = BS_ITEM_PARTY and item_slots(m, self.base) or {}
    local o = M.gifts(self.other_snap, m.readRange(other_at, K.MULTI_PARTY_SIZE * M.MON_BYTES), other)
    if now ~= self.menu_snap or #st > 0 or #ip > 0 or #o > 0 then
      -- `it`: the item picked in the bag, so that the other screen can name it (nothing else changes these while it is open)
      self:tell({ t = "iu", base = self.base, p = hex(now), st = st, ip = ip, o = #o > 0 and o or nil, n = self.took,
        it = A.gSpecialVar_ItemId and m.read16(A.gSpecialVar_ItemId) })
      if #o > 0 then self.gave[#self.gave + 1] = o end
      self.items_sent = self.items_sent + 1
    end
    self.menu_snap, self.other_snap = nil, nil
  end
  -- the stages from before opening the bag: those of the last frame in the battle (once opened it is no longer in BattleMainCB2)
  if in_main then self.last_stages = stages_of(m, self.base) end
end

--- Applies the partner's item use ("iu"): copies their Pokémon and updates the battlers on the field.
---@param msg table
function Pair:on_iu(msg)
  local h, base = msg.p, msg.base
  if self.state ~= "battle" or self.o.duel or not self:mine(msg) or base ~= K.MULTI_PARTY_SIZE - self.base or type(h) ~= "string"
    or #h ~= K.MULTI_PARTY_SIZE * M.MON_BYTES * 2 or h:find("[^%x]") then return end
  local m, p, down = self.mem, unhex(h), {}
  for b = 0, 2, 2 do
    down[b] = m.read16(A.gPlayerParty + m.read16(A.gBattlerPartyIndexes + 2 * b) % K.PARTY_SIZE * M.MON_BYTES + mon.HP) == 0
  end
  -- n: how many of this player's medicines on the partner's Pokémon had reached the partner's game when it sent its copy; the ones
  -- that crossed with it on the way are done to the copy here, or it would take them back
  if small(msg.n, #self.gave) then
    for k = msg.n + 1, #self.gave do p = three_with(m, p, self.gave[k], base) end
  end
  if self.other_snap then
    -- a menu open here, whose medicine may have worked already on one of these three (it is told when the menu closes): done to the
    -- copy too, or it would be taken back and the item spent for nothing
    local now, was = {}, self.other_snap
    for k = 0, K.MULTI_PARTY_SIZE - 1 do
      local one = was:sub(k * M.MON_BYTES + 1, (k + 1) * M.MON_BYTES)
      for j = 0, K.PARTY_SIZE - 1 do
        local at = A.gPlayerParty + (base + k + j) % K.PARTY_SIZE * M.MON_BYTES -- its own place first
        if mon.has(one) and mon.ident_at(m, at) == mon.ident(one) then one = m.readRange(at, M.MON_BYTES); break end
      end
      now[k + 1] = one
    end
    self.other_snap = p
    p = three_with(m, p, M.gifts(was, table.concat(now), base), base)
  end
  if m.read32(A.gMain + 4) == (A.BattleMainCB2 | 1) then
    write_party_at(m, A.gPlayerParty + base * M.MON_BYTES, p)
  else
    -- this player is in the bag or the party menu, which holds gPlayerParty in battle order (own mon first) until it closes
    -- and then puts it back: each of the partner's Pokémon goes to the slot that holds it now (mon.ident), empty
    -- ones and those of personality 0 nowhere (a write by position lost this player's own lead at COOP_NET=80/30)
    for k = 0, K.MULTI_PARTY_SIZE - 1 do
      local its = p:sub(k * M.MON_BYTES + 1, (k + 1) * M.MON_BYTES)
      for j = 0, K.PARTY_SIZE - 1 do
        local a = A.gPlayerParty + j * M.MON_BYTES
        if string.unpack("<I4", its) ~= 0 and mon.has(its) and mon.ident_at(m, a) == mon.ident(its) then
          write_party_at(m, a, its)
          break
        end
      end
    end
  end
  for b = 0, 3, 2 do -- battlers on the players' side
    local idx = m.read16(A.gBattlerPartyIndexes + 2 * b)
    if idx >= base and idx < base + K.MULTI_PARTY_SIZE then
      local one = p:sub((idx - base) * M.MON_BYTES + 1, (idx - base + 1) * M.MON_BYTES)
      to_battler(m, b, one)
      -- revived by its own player, who had none standing (last_mon_turns gives it the bag)
      if down[b] and mon.has(one) and mon.hp(one) > 0 then self:_stands(b) end
    end
  end
  for _, e in ipairs(type(msg.st) == "table" and msg.st or {}) do
    if type(e) == "table" and (e.b == 0 or e.b == 2) and type(e.d) == "table" and #e.d == 8 then
      local bm = A.gBattleMons + e.b * M.BM_BYTES
      for i = 1, 8 do
        local v = m.read8(bm + BM_STAGES + i - 1) + (math.tointeger(e.d[i]) or 0)
        m.write8(bm + BM_STAGES + i - 1, math.max(0, math.min(12, v))) -- MIN_STAT_STAGE .. MAX_STAT_STAGE
      end
      if e.f == 1 then m.write32(bm + BM_STATUS2, m.read32(bm + BM_STATUS2) | K.STATUS2_FOCUS_ENERGY) end
    end
  end
  if BS_ITEM_PARTY then
    local bs = m.read32(A.gBattleStruct)
    for _, e in ipairs(type(msg.ip) == "table" and msg.ip or {}) do
      local b, i = type(e) == "table" and e.b, type(e) == "table" and math.tointeger(e.i)
      if (b == 0 or b == 2) and i and i >= base and i < base + K.MULTI_PARTY_SIZE then m.write8(bs + BS_ITEM_PARTY + b, i) end
    end
  end
  if type(msg.o) == "table" then
    self.took = self.took + 1
    self:_give(msg.o)
  end
  self.items_recv = self.items_recv + 1
  local it = math.type(msg.it) == "integer" and self.env.notify and require("lib.guide").item_name(m, msg.it)
  if it then self.env.notify(string.format(strings.get("note.partner_used"), self:_who(), it)) end
end

local BS_EXP_MON, BR_BEFORE_LVLUP, STATS_BYTES = K.BS_EXP_GETTER_MON or 0x10, 0x10, 12
local LM_NONE = mailbox.LM.NONE

local function remote_mon(mon) return math.type(mon) == "integer" and mon >= K.MULTI_PARTY_SIZE and mon < K.PARTY_SIZE end
local function hex_of(h, bytes) return type(h) == "string" and #h == bytes * 2 and not h:find("[^%x]") end

--- Polls the level-up and evolution requests of the battle and relays them ("lq").
function Pair:watch_levelup()
  local m, box = self.mem, self.box
  local kind = box:u8("LM_KIND")
  if self.o.id == 0 then
    local seq = box:u8("LM_SEQ")
    if kind >= mailbox.LM.DEX and box:u8("LM_ANS") == LM_NONE and seq ~= self.lm_seq then
      self.lm_seq = seq -- B's capture: Pokédex, its page or the nickname, in their game
      self:tell({ t = "lq", k = kind, q = seq })
      self.lm_sent = self.lm_sent + 1
    elseif kind ~= 0 and box:u8("LM_ANS") == LM_NONE and seq ~= self.lm_seq then
      local mon = m.read8(m.read32(A.gBattleStruct) + BS_EXP_MON)
      self.lm_seq, self.lm_mon = seq, mon
      self:tell({ t = "lq", k = kind, q = seq, mon = mon, mv = m.read16(A.gMoveToLearn),
        p = hex(m.readRange(A.gPlayerParty + mon * M.MON_BYTES, M.MON_BYTES)),
        st = hex(m.readRange(m.read32(m.read32(A.gBattleResources) + BR_BEFORE_LVLUP), STATS_BYTES)) })
      self.lm_sent = self.lm_sent + 1
    elseif kind == 0 and self.lm_mon then
      self:tell({ t = "lq", k = 0, q = self.lm_seq, mon = self.lm_mon,
        p = hex(m.readRange(A.gPlayerParty + self.lm_mon * M.MON_BYTES, M.MON_BYTES)) })
      self.lm_mon = nil
    end
  elseif kind ~= 0 and box:u8("LM_ANS") ~= LM_NONE then
    self:tell({ t = "la", q = self.lm_q, a = box:u8("LM_ANS") })
    box:set_u8("LM_KIND", 0)
  end
end

--- Slave: the master's request (k > 0) or the Pokémon as it ended up (k = 0). k 4-6: B's capture, with no more data.
---@param msg table
function Pair:on_lq(msg)
  local k = msg.k
  if self.state ~= "battle" or self.o.id ~= 1 or not self:mine(msg) or math.type(k) ~= "integer" or k < 0 or k > 6 then return end
  if k >= mailbox.LM.DEX then
    self.lm_q = msg.q
    self.box:set_u8("LM_ANS", LM_NONE)
    self.box:set_u8("LM_RUN", 0)
    self.box:set_u8("LM_KIND", k)
    return
  end
  if not remote_mon(msg.mon) or not hex_of(msg.p, M.MON_BYTES) then return end
  if k > 0 and (math.type(msg.mv) ~= "integer" or not hex_of(msg.st, STATS_BYTES)) then return end
  local m, box = self.mem, self.box
  write_party_at(m, A.gPlayerParty + msg.mon * M.MON_BYTES, unhex(msg.p))
  if k == 0 then return end
  m.write16(A.gMoveToLearn, msg.mv)
  m.write8(m.read32(A.gBattleStruct) + BS_EXP_MON, msg.mon)
  local st, at = unhex(msg.st), m.read32(m.read32(A.gBattleResources) + BR_BEFORE_LVLUP)
  for i = 0, STATS_BYTES - 2, 2 do m.write16(at + i, (string.unpack("<I2", st, i + 1))) end
  self.lm_q = msg.q
  box:set_u8("LM_ANS", LM_NONE)
  box:set_u8("LM_RUN", 0)
  box:set_u8("LM_KIND", k)
end

function Pair:on_la(msg)
  local box, a = self.box, msg.a
  if self.state ~= "battle" or self.o.id ~= 0 or not self:mine(msg) or msg.q ~= self.lm_seq or box:u8("LM_KIND") == 0
    or box:u8("LM_ANS") ~= LM_NONE or math.type(a) ~= "integer" or a < 0 or a > 4 then return end
  box:set_u8("LM_ANS", a)
end

-- ---- capture ----
-- On a capture the master sends the slave who threw and the caught Pokémon ("cs"): the texts, Pokédex and nickname of B read
-- it there, and the thrower's game keeps it at the end.
local BM_PERSONALITY, BM_OT_ID = K.BM_PERSONALITY or 0x48, K.BM_OT_ID or 0x54

function Pair:_write_mon(off, mon) write_party_at(self.mem, mailbox.ADDR + mailbox.OFF[off], mon) end

--- Master, wild battle: announces the caught Pokémon to the slave ("cs").
function Pair:watch_catch()
  local m, box = self.mem, self.box
  if self.o.id ~= 0 or not self.o.wild or self.cs_sent or box:u8("CATCH_WHO") == 0 then return end
  self.cs_sent = true
  self:tell({ t = "cs", w = box:u8("CATCH_WHO"), sw = box:u8("CATCH_SWAP"),
    p0 = hex(m.readRange(A.gEnemyParty, M.MON_BYTES)), p3 = hex(m.readRange(A.gEnemyParty + 3 * M.MON_BYTES, M.MON_BYTES)) })
end

--- Slave, wild battle: applies the catch announced by the master.
---@param msg table
function Pair:on_cs(msg)
  local w = msg.w
  if self.state ~= "battle" or self.o.id ~= 1 or not self.o.wild or not self:mine(msg) or (w ~= 1 and w ~= 2)
    or not hex_of(msg.p0, M.MON_BYTES) or not hex_of(msg.p3, M.MON_BYTES) then return end
  local m, p0 = self.mem, unhex(msg.p0)
  write_party_at(m, A.gEnemyParty, p0)
  write_party_at(m, A.gEnemyParty + 3 * M.MON_BYTES, unhex(msg.p3))
  -- displaydexinfo reads the target's personality and OT (here 1): those of the caught Pokémon
  local bm = A.gBattleMons + M.BM_BYTES
  m.write32(bm + BM_PERSONALITY, (string.unpack("<I4", p0, 1)))
  m.write32(bm + BM_OT_ID, (string.unpack("<I4", p0, 5)))
  -- the opponent battler 1 reads slot 0 from now on (the capture commands and texts): already so on Emerald; on FireRed battler
  -- 1 stands on slot 3 (the stub's wild_ball does the same on the master, GAME_CATCH_INDEXES); on 1.9.2 the master's gBattlerTarget
  -- stays the right opponent (3), so its index points at slot 0 too (K.CATCH_INDEXES_BOTH)
  m.write16(A.gBattlerPartyIndexes + 2, 0)
  if K.CATCH_INDEXES_BOTH then m.write16(A.gBattlerPartyIndexes + 6, 0) end
  self.box:set_u8("CATCH_SWAP", msg.sw == 1 and 1 or 0)
  self.box:set_u8("CATCH_WHO", w)
end

-- Box texts ("sent to the PC") of the thrower: as soon as the Thumb code leaves them (CATCH_READY = 1), to the other game ("ct").
-- On the master they are already there: it can print as soon as they come out (CATCH_STR_IN).
local STR_BYTES = { STR1 = 10, STR2 = 11, STR3 = 10 }
-- Between two languages (`two_languages`, set by Coop:set_two_languages) no word of the game goes over: a box nobody renamed travels
-- as its number (`b` for STR1, `f` for STR3), the name of a Pokémon nobody named as its species (`n`), and the other game writes its own words.
local BOX_NUMBER = { STR1 = "b", STR3 = "f" }
local PC_BOXES, BOX_NAME = K.PC_BOXES or 14, 9 -- sizeof(boxNames[0]): 8 letters and the end
local PC_NAMES_AT = 4 + PC_BOXES * (K.PC_BOX_MONS or 30) * mon.BOX_BYTES -- struct PokemonStorage: currentBox, the boxes, boxNames
local function until_end(s) return s:match("^[^\255]*") end

-- The number of the box this name belongs to when it is one the game gave: the box's own number ends it, whatever the language the
-- save was started in (a player's "ABC3" on box 3 passes for one too). nil: the player's own words
function Pair:_box_number(name)
  local digits = ""
  for i = #name, 1, -1 do
    local d = name:byte(i) - 0xA1
    if d < 0 or d > 9 then break end
    digits = d .. digits
  end
  local n = tonumber(digits)
  local pc = STORAGE and self.mem.read32(STORAGE) or 0
  if not n or n < 1 or n > PC_BOXES or pc >> 24 ~= 2 then return nil end
  return until_end(self.mem.readRange(pc + PC_NAMES_AT + (n - 1) * BOX_NAME, BOX_NAME)) == name and n or nil
end

-- This game's own name of a species, as it writes it into a Pokémon nobody named
function Pair:_species_name(sp)
  local obs = require("lib.obs")
  if not obs.NAME_BASE or sp < 1 or sp > obs.MAX_SPECIES then return "" end
  return until_end(self.mem.readRange(obs.NAME_BASE + sp * obs.NAME_ROW, obs.NAME_LEN))
end

-- Whether the thrower typed this name for the caught one, of species `sp`: not the name it had (either game may have made it, in its
-- own language)
function Pair:_typed_name(name, sp)
  for _, h in ipairs({ self.o.wa or "", self.o.wb or "", self.o.own_wa or "" }) do
    local had = hex_of(h, M.MON_BYTES) and unhex(h)
    if had and mon.species(had) == sp and until_end(had:sub(9, 18)) == name then return false end
  end
  return name ~= "" and name ~= self:_species_name(sp)
end

-- The "ct" of two languages: numbers in the place of the game's words
function Pair:_ct_numbers(msg)
  for k, field in pairs(BOX_NUMBER) do
    local n = self:_box_number(until_end(unhex(msg[k:lower()])))
    if n then msg[field], msg[k:lower()] = n, nil end
  end
  local sp = mon.species(self.mem.readRange(A.gEnemyParty, M.MON_BYTES)) -- the caught one: the Thumb code read STR2 off it
  if not self:_typed_name(until_end(unhex(msg.str2)), sp) then msg.n, msg.str2 = sp, nil end
end

-- The other way: this game's own words where a number came. Whatever this game's flag: the master's battle waits for these texts
function Pair:_ct_words(msg)
  for k, field in pairs(BOX_NUMBER) do
    local n = msg[field]
    if msg[k:lower()] == nil and math.type(n) == "integer" and n >= 1 and n <= PC_BOXES then
      local name = require("lib.trade").text(string.format(strings.get("pc.box"), n)):sub(1, BOX_NAME - 1)
      msg[k:lower()] = hex(name .. string.rep("\xFF", STR_BYTES[k] - #name))
    end
  end
  if msg.str2 == nil and math.type(msg.n) == "integer" then
    local name = self:_species_name(msg.n):sub(1, STR_BYTES.STR2 - 1)
    msg.str2 = hex(name .. string.rep("\xFF", STR_BYTES.STR2 - #name))
  end
end

--- Wild battle: sends the text strings the catch needs ("ct").
function Pair:watch_strings()
  local box, m = self.box, self.mem
  if not self.o.wild or box:u8("CATCH_READY") ~= 1 then return end
  box:set_u8("CATCH_READY", 2)
  local msg = { t = "ct", c = box:u8("CATCH_STR_C") }
  for k, n in pairs(STR_BYTES) do msg[k:lower()] = hex(m.readRange(mailbox.ADDR + mailbox.OFF[k], n)) end
  if self.two_languages then self:_ct_numbers(msg) end
  self:tell(msg)
  if self.o.id == 0 then box:set_u8("CATCH_STR_IN", 1) end
end

--- Applies the catch text strings sent by the partner.
---@param msg table
function Pair:on_ct(msg)
  if self.state ~= "battle" or not self.o.wild or not self:mine(msg) or math.type(msg.c) ~= "integer" then return end
  self:_ct_words(msg)
  for k, n in pairs(STR_BYTES) do if not hex_of(msg[k:lower()], n) then return end end
  local m = self.mem
  for k in pairs(STR_BYTES) do
    local s = unhex(msg[k:lower()])
    for i = 1, #s do m.write8(mailbox.ADDR + mailbox.OFF[k] + i - 1, s:byte(i)) end
  end
  self.box:set_u8("CATCH_STR_C", msg.c)
  self.box:set_u8("CATCH_STR_IN", 1)
end

-- ---- the battle scripts stack ----
-- CFRU starts its Mega Evolution and Ultra Burst scripts with BattleScriptExecute, which pushes nothing, and ends them with end3,
-- which pops: the empty stack's size wraps to 255. In a battle alone the next push and its pop go through ptr[255], past the 8
-- slots, and nothing touches that word in between; in the link battle it is overwritten between them, so a later `return` jumps
-- to garbage and the master's battle stops for good (seen with an opposing Mega Evolution followed by a KO). Each battle frame a
-- size past the slots is put back to 0, what the stack held before the pop. gBattleResources->battleScriptsStack: pret's layout
-- (FireRed's, CFRU's base); only a CFRU game (K.CFRU_NEW_BS) gets it, the expansion's struct BattleResources is not that one.
local BR_SCRIPTS_STACK, SS_SIZE, SS_SLOTS = 8, 0x20, 8

--- Polls the battle-script stack of a CFRU battle (used to detect a pending catch).
function Pair:watch_scripts_stack()
  if not K.CFRU_NEW_BS then return end
  local m = self.mem
  local res = m.read32(A.gBattleResources)
  if res == 0 then return end
  local st = m.read32(res + BR_SCRIPTS_STACK)
  if st == 0 or m.read8(st + SS_SIZE) <= SS_SLOTS then return end
  m.write8(st + SS_SIZE, 0)
  self.stack_fixed = (self.stack_fixed or 0) + 1
  if self.env.log then self.env.log("battle scripts stack underflow put right (" .. self.stack_fixed .. ")") end
end

--- Species of the chosen slots, in order.
---@param party string
---@param sel integer[]
---@return integer[]
local function species_of(party, sel)
  local out = {}
  for i, s in ipairs(sel) do out[i] = mon.species(party:sub((s - 1) * M.MON_BYTES + 1, s * M.MON_BYTES)) end
  return out
end
M.species_of = species_of

--- Holds the controls of whoever was asked until the battle starts, every frame: a map that has just loaded gives them back.
--- A script that is already running keeps its own lock.
function Pair:_hold()
  local m = self.mem
  if self.o.role == 1 or m.read8(A.sLockFieldControls) ~= 0 or m.read8(A.sGlobalScriptContextStatus) == 0 then return end
  m.write8(A.sLockFieldControls, 1)
  self.held = true
end

--- The wireless task of a Pokemon Center's ground floor must be gone before a battle starts: the battle starts the heap again with
--- the task still alive, the task reads its lost state as "just begun" and opens the radio over the battle's cable ("Communication
--- error" in both games). It is ended the game's own way; the map creates it again on the way back from the battle.
--- It is only asked to close once it listens (some 40 frames after the floor appears): before that its state is still being built.
---@return boolean gone
function Pair:end_union_room()
  local m, task, alive = self.mem, A.Task_InitUnionRoom, false
  if not task then return true end
  for i = 0, 15 do
    local t = A.gTasks + i * 0x28 -- func +0, isActive +4
    if m.read8(t + 4) ~= 0 and m.read32(t) == (task | 1) then alive = true; break end
  end
  if not alive then return true end
  self.room_wait = (self.room_wait or 0) + 1
  local room = m.read32(A.sWirelessLinkMain)
  if room == 0 then return false end -- no memory of its own: nothing to ask it through
  if m.read8(room + M.UNION_ROOM.STATE) == M.UNION_ROOM.LISTENING then m.write8(room + M.UNION_ROOM.STATE, M.UNION_ROOM.CLOSE) end
  return false
end

--- The battle has waited M.ROOM_WAIT frames for the wireless task and it is still there. The battle must not start over it, and
--- nothing else would end the wait: whoever asks cancels it (Coop:_pump_pair). Until then the partner, whose task ended or who
--- had none, may already be in its battle start; the cancel brings it back too (PB_ABORT, also from the game's link error screen).
---@return boolean
function Pair:room_stuck()
  return self.state == "queued" and not self.aborting and (self.room_wait or 0) >= M.ROOM_WAIT
end

--- Once per frame, also in battle. stub_free: the mailbox accepts a command right now. Returns the result when finished.
---@param overworld boolean true when the game is back in the overworld
---@param stub_free boolean
---@return table? result
function Pair:pump(overworld, stub_free)
  if not self.state then return nil end
  self.frame = self.frame + 1
  self:_draw_battle()
  if self.state == "battle" then -- gMain.inBattle, once it was seen: down again, the game left the battle
    local on = self.mem.read8(A.gMain + tune.GMAIN_INBATTLE) & tune.INBATTLE_BIT ~= 0
    if on then self.fought, self.left_at = true, nil elseif self.fought then self.left_at = self.left_at or self.frame end
  end
  local fin = self.finishing
  if fin and self.state == "battle" and not self.aborting and self.frame - fin.from > M.FINISH_WAIT then
    self.aborting = fin.why -- it does not end: cut, as any other
    if self.env.notify and not self:caught_mine() then self.env.notify(strings.get("note.pair_cancelled")) end
  end
  if self.aborting then
    local r = self:_pump_abort(overworld, stub_free)
    if r ~= "go" then return r end
  end
  local m, box, st = self.mem, self.box, self.state

  if st == "select" and self.o.lend and self.lent == nil then
    -- the reserve's Pokémon goes into the battle party with the chosen ones; its `rm` comes from the reserve's game
    self.lend_frame = self.lend_frame or self.frame
    if self.frame - self.lend_frame > M.LEND_WAIT then self.lent = false end -- never came: the battle goes on without it
  elseif st == "select" and self.o.duel then
    self.sel = {} -- the Final Duel: the whole party as it is, nothing chosen nor arranged
    self.state = "chosen"
  elseif st == "select" and overworld and stub_free then
    self.elig = M.eligible(self.backup, self.backup_count)
    -- per_player (shared: the same in both games): the battle menu chooses up to 3, the first per_player picks battle
    self.per = rules.over(self.rules, self.host_rules).per_player
    if self.o.pick then self.per = 2 end -- a trio's pick battle has two fighters with two Pokemon each, whatever the host set
    if #self.elig > self.per and not self.o.wild and not self.o.pick then
      for i = 0, 3 do m.write8(A.gSelectedOrderFromParty + i, 0) end
      box:send({ cmd = mailbox.CMD.CHOOSE_HALF })
      self.locked = true
      self.state = "menu_out"
    else
      self.sel = { table.unpack(self.elig, 1, self.per) } -- wild: the first per_player standing, no menu
      self.state = "chosen"
    end
  elseif st == "menu_out" and not overworld then
    self.state = "menu_in"
  elseif st == "menu_in" and overworld then
    self.sel = M.normalize(m.readRange(A.gSelectedOrderFromParty, K.MULTI_PARTY_SIZE), self.elig)
    if #self.sel == 0 then self.sel = { table.unpack(self.elig, 1, self.per) } end -- cancelled: the first per_player
    if #self.sel > self.per then
      self.sel = { table.unpack(self.sel, 1, self.per) }
      if self.env.notify then self.env.notify(string.format(strings.get("note.per_player"), self.per, self.per)) end
    end
    self.state = "chosen"
  end

  if self.state == "chosen" then
    if not self.o.duel then
      local lent = self.lent or nil
      write_party(m, M.arrange(self.backup, self.sel, lent))
      m.write8(A.gPlayerPartyCount, #self.sel + (lent and 1 or 0))
    end
    -- the battle's rules: the master's (the slave's do not count). xs: a game whose Exp. Share is a flag (Radical Red)
    -- sends its own, so the master's stub shares per player (patches/games/frlg.c share_flag, share_mon)
    self:tell({ t = "ps", sel = self.sel, sp = species_of(self.backup, self.sel), n = self.backup_count,
      r = self.o.id == 0 and rules.over(self.rules, self.host_rules) or nil, lt = self.lent and 1 or nil,
      xs = K.RR_FLAG_EXP_SHARE and self.save:flag(K.RR_FLAG_EXP_SHARE) or nil,
      np = 1, -- this build can leave the parade of both parties out (patches/games/emerald.c pre_init)
      lm = 1 }) -- and its party screen can offer the partner's reserves (patches/coop_pair_battle.h pool_mine)
    self.state = "ready"
  elseif self.state == "ready" and self.partner_sel then
    self.state = "queued"
  end

  if overworld and (self.state == "select" or self.state == "ready" or self.state == "queued") then self:_hold() end
  if self.state == "queued" and overworld and stub_free and self:end_union_room() then
    local o = self.o
    box:vl_reset()
    -- Task_WaitForLinkPlayerConnection requires the connected players to be the "saved" ones (DoesLinkPlayerCountMatchSaved)
    m.write8(A.gSavedLinkPlayerCount, 2)
    -- the virtual cable is the serial cable: a wireless type left at 1 (the title menu's adapter check on CONTINUE, or a real
    -- adapter) sends the battle's OpenLink to the wireless path, which never connects ("Communication error")
    if A.gWirelessCommType then m.write8(A.gWirelessCommType, 0) end
    for i = 0, 1 do m.write32(A.sSavedLinkPlayers + i * M.LINK_PLAYER_BYTES + 4, o.tids[i]) end
    if o.cage then -- the cage match (lib/coop/cage.lua): this one alone; every ending puts the party of Pair:begin back
      write_party(m, o.cage .. ("\0"):rep(#self.backup - #o.cage))
      m.write8(A.gPlayerPartyCount, 1)
    end
    self.active_rules = o.id == 0 and rules.over(self.rules, self.host_rules) or rules.merge(self.partner_sel.r)
    if not cheats.on(self.save) then self.active_rules.cheat_flee = false end -- the cheat counts only in a flagged save
    -- items "wild_only": against trainers the link's own mask stays, so the bag says the game's "Items can't be used now"
    local keep = (self.active_rules.items == "wild_only" and not o.wild) and { items_mask = true } or nil
    self.literals_ok = o.duel or self:patch_literals(true, keep) -- the duel is the game's own link battle: nothing patched
    box:set_u8("VL_ID", o.id)
    box:set_u8("PB_WILD", o.wild and 1 or 0)
    box:set_u8("PB_DUEL", o.duel or 0)
    box:set_u8("PB_DUEL_OUT", 0)
    -- Emerald's parade of both parties goes only if both games leave it out: it exchanges a block and closes the link, so a
    -- partner from a build without np (its "ps" has none) makes both parade
    box:set_u8("PB_NOSHOW", self.partner_sel.np == 1 and 1 or 0)
    box:set_u8("RULES", o.duel and 0 or rules.encode(self.active_rules) | (self:trio3() and 16 or 0))
    if o.wild then
      self:_write_mon("WILD_A", unhex(o.wa))
      self:_write_mon("WILD_B", unhex(o.wb))
      local theirs = math.tointeger(self.partner_sel.n) or K.PARTY_SIZE
      box:set_u8(o.id == 0 and "PARTY_N_A" or "PARTY_N_B", self.backup_count)
      box:set_u8(o.id == 0 and "PARTY_N_B" or "PARTY_N_A", theirs)
    end
    box:set_u8("VL_ACTIVE", 1)
    -- each opponent's defeat text on screen (solo battle: the same trainer in both slots)
    local text = function(id) return pairs_table[id] and pairs_table[id][5] or 0 end
    -- the rival's split: the small rival shows their own picture and does not talk
    local pic = o.split and sprites.small_rival_pic[m.read8(A.gTrainers + o.a * M.TRAINER_BYTES + (K.TRAINER_PIC or 3))] or 0
    box:send({ cmd = mailbox.CMD.PAIR_BATTLE, opp_a = o.a, opp_b = o.b, role = o.wild and 0 or o.role,
      lone = o.lone and (o.split and 2 or 1) or 0, pic_b = pic,
      text_a = text(o.a), text_b = o.split and 0 or text(o.lone and o.a or o.b) })
    self.locked = true
    self.state = "starting"
  end

  local out = box:vl_take_out()
  if #out > 0 then
    for i, c in ipairs(out) do
      if c:byte(1) == 0xFF and c:byte(2) == 0x5F then self.sent_close = true end -- LINKCMD_READY_CLOSE_LINK (see end_duel)
      out[i] = hex(c)
    end
    self:tell({ t = "vl", c = out })
  end
  self:feed()

  if self.state == "starting" and not overworld then
    -- the leader's assistant is not left defeated: at the end, pair_end sets B = PB_OPP_B
    if not self.o.keep_b then box:set_u16("PB_OPP_B", 0) end
    self.state = "battle"
  elseif self.state == "battle" and overworld then
    if self.o.duel then self:end_duel() else self:end_battle() end
  elseif self.state == "closing" then
    self:closing()
  elseif self.state == "battle" and not self.o.duel then
    art.partner_version(self.mem, self:_partner_link(), true) -- the partner's back picture (lib/art.lua)
    self:watch_items()
    self:watch_payday()
    self:watch_unused()
    self:watch_catch()
    self:watch_strings()
    self:watch_levelup()
  elseif self.state == "merge" and (self.partner_pm or self.frame - self.end_frame > M.PM_TIMEOUT) then
    self:merge()
  end
  if self.state == "battle" and not overworld then self:watch_scripts_stack() end -- also the duel
  self:_idle_tick()
  self:_no_foe_tick()
  self:_switch_tick()
  self:_partner_tick()
  self:_down_tick()
  self:_page_tick()
  self:_cable_tick()
  if self.state == "heal" and stub_free then
    box:send({ cmd = mailbox.CMD.HEAL_PARTY, arg = 0 })
    self.state = "give"
  elseif self.state == "give" then
    self:_pump_give(overworld, stub_free)
  elseif self.state == "evolve" then
    self:_pump_evolve(overworld, stub_free)
  elseif self.state == "done" and box:idle() then
    return self:close() -- with the mailbox free: the last command (heal) already ran and nobody overwrites it
  end
  return nil
end

--- A trainer with a single Pokemon fought alone against the pair: one opponent place (battler 1 or 3, by the game's party
--- layout) has none, yet the double battle counts it as there and draws an empty healthbox ("? Lv0") and a "?" sprite. Both are
--- kept off the screen from their first frame (the intro's animations show them again), and from the first turn's menu on the
--- place is marked absent, as the engine does with a side down to one: not earlier, the intro waits for all four battlers and
--- would stop for good. The game that runs the battle gets to that menu; the other one only sees the mark arrive.
function Pair:_no_foe_tick()
  local o = self.o
  if self.state ~= "battle" or not o.lone or o.split or o.duel or o.wild then return end
  local ids, absent, mem = A.gHealthboxSpriteIds, A.gAbsentBattlerFlags, self.mem
  if not (ids and absent and A.gBattlerSpriteIds and A.gSprites and A.gBattleMainFunc and A.gBattlerPartyIndexes) then return end
  local i1, i3 = mem.read16(A.gBattlerPartyIndexes + 2), mem.read16(A.gBattlerPartyIndexes + 6)
  if not (i1 == 0 and i3 == 3 or i1 == 3 and i3 == 0) then return end -- not this battle's yet
  local function level(i) return mem.read8(A.gEnemyParty + i * M.MON_BYTES + MON_LEVEL) end
  local b = level(i1) == 0 and level(i3) > 0 and 1 or level(i3) == 0 and level(i1) > 0 and 3
  if not b then return end
  if mem.read8(absent) & (1 << b) == 0 and mem.read32(A.gBattleMainFunc) & ~1 == A.HandleTurnActionSelectionState & ~1
    and mem.read16(A.gBattleMons + (b ~ 2) * M.BM_BYTES) ~= 0 and mem.read16(A.gBattleMons + b * M.BM_BYTES) == 0 then
    mem.write8(absent, mem.read8(absent) | (1 << b))
  end
  -- a sprite id may still be another sprite's (the trainer's picture, a freed slot): hide only what says it is this battler's
  local function hide(id)
    if id >= 64 then return end
    local at = A.gSprites + id * SPRITE_BYTES + SPRITE_FLAGS
    local f = mem.read8(at)
    if f & 1 == 1 and f & SPRITE_INVISIBLE == 0 then mem.write8(at, f | SPRITE_INVISIBLE) end
  end
  local function data(id, n) return mem.read16(A.gSprites + id * SPRITE_BYTES + SPRITE_DATA0 + 2 * n) end
  local box = mem.read8(ids + b)
  if box < 64 and data(box, 6) == b then
    hide(box)
    hide(mem.read16(A.gSprites + box * SPRITE_BYTES + 6) & 0xFF) -- its other half (oam.affineParam)
    hide(data(box, 5) & 0xFF) -- its health bar
  end
  local mon = mem.read8(A.gBattlerSpriteIds + b)
  -- the sent out sprite of species none goes off the screen instead: with its invisible bit set the intro never ends
  if mon < 64 and data(mon, 0) == b and data(mon, 2) == 0 then mem.write16(A.gSprites + mon * SPRITE_BYTES + SPRITE_X, OFF_X) end
end

--- This game joined the link battle (the other one runs it): this player's battler and a foe's, for what reads the field. In a duel
--- the joined game has the second battler. nil in the game that runs the battle, whose gBattleMons is the field.
---@return integer[]?
function Pair:joined()
  if not self.state or not self.o or self.o.id ~= 1 then return nil end
  return self.o.duel and { 1, 0 } or { 2, 1 }
end

--- The partner's controllers run and this game's none: they are choosing (a move, the bag, a new Pokemon) and this game shows
--- only the game's "Link standby...". After a minute of it, and every minute, say whom it waits for. Nothing forces their move;
--- the side that is choosing never reads it (its own controllers run).
function Pair:_idle_tick()
  local mine, theirs = 0, 0
  if self.state == "battle" and not self.aborting then
    local flags = self.mem.read32(A.gBattleControllerExecFlags)
    mine, theirs = (flags >> 4 * self.o.id) & 0xF, (flags >> 4 * (1 - self.o.id)) & 0xF
  end
  if mine ~= 0 or theirs == 0 then self.idle = nil return end
  if not self.idle then self.idle = again.new(self.frame, again.IDLE, again.IDLE)
  elseif again.due(self.idle, self.frame) and self.env.notify then
    local who = self.partner_name and self.partner_name() or strings.get("note.your_partner")
    self.env.notify(string.format(strings.get("note.wait_partner"), who))
  end
end

-- pret CONTROLLER_*: what the game asks this player's battler and the party screen's answer (patches/coop_battle_sync.h)
local CTRL_ACTION, CTRL_PARTY, CTRL_PARTY_ANSWER, CTRL_NOP = 18, 22, 34, 56

--- The six are shared, so both players can switch to the same Pokemon on one turn. patches/coop_battle_sync.h (same_switch)
--- throws the later choice out and the game shows that player's action menu again, with nothing said: say it. Seen from this
--- player's own battler: the action menu, the party screen answered with a slot, and the action menu again with nothing in
--- between (a choice that stands is followed by "Link standby...").
function Pair:_switch_tick()
  local a, b = A.gBattleBufferA, A.gBattleBufferB
  if not (a and b) or self.state ~= "battle" or self.aborting or self.o.duel then self.sw = nil return end
  local off, sw = 2 * self.o.id * 0x200, self.sw or {} -- this player's battler: 0 or 2
  self.sw = sw
  local cmd = self.mem.read8(a + off)
  if sw.open and self.mem.read8(b + off) == CTRL_PARTY_ANSWER then
    local slot = self.mem.read8(b + off + 1)
    if slot < K.PARTY_SIZE then sw.slot = slot end -- kept: the host's game overwrites its answer when it throws it out
  end
  if cmd == sw.cmd or cmd == CTRL_NOP then return end
  if cmd == CTRL_PARTY and sw.cmd == CTRL_ACTION then
    sw.open, sw.slot = true, nil
    self.mem.write8(b + off, 0) -- an earlier answer must not count: the new one is written when the screen closes
  else
    if cmd == CTRL_ACTION and sw.open and sw.slot then self:_switch_taken(sw.slot) end
    sw.open, sw.slot = false, nil
  end
  sw.cmd = cmd
end

function Pair:_switch_taken(slot)
  if not self.env.notify then return end
  local raw = self.mem.readRange(A.gPlayerParty + slot * M.MON_BYTES, M.MON_BYTES)
  local name = mon.has(raw) and require("lib.trade").untext(raw:sub(9, 18)) or "" -- the nickname, as the party screen shows it
  if name == "" then name = strings.get("note.that_mon") end
  self.env.notify(string.format(strings.get("note.switch_taken"), self:_who(), name))
end

function Pair:_who()
  return self.partner_name and self.partner_name() or strings.get("note.your_partner")
end

local CTRL_ONE_VALUE, ACTION_RUN = 33, 3

--- Two things the partner does that this player's screen does not say: choosing the next Pokemon after a faint (only "Link
--- standby..." here) and choosing to run from a wild battle, which counts for both. Read from the partner's battler, whose
--- commands and answers the link copies to both games. Its HP is read from the party, which every controller keeps up to date:
--- only the game that runs the battle fills in gBattleMons.
function Pair:_partner_tick()
  local a, b = A.gBattleBufferA, A.gBattleBufferB
  if not (a and b and self.env.notify) or self.state ~= "battle" or self.aborting or self.o.duel then self.pw = nil return end
  local who, mem, pw = 2 - 2 * self.o.id, self.mem, self.pw -- the partner's battler: 2 or 0
  local off = who * 0x200
  local cmd = mem.read8(a + off)
  if cmd == CTRL_NOP then cmd = pw and pw.cmd end -- the answer is followed by an empty command: the last one that asked
  local ran = mem.read8(b + off) == CTRL_ONE_VALUE and mem.read8(b + off + 1) == ACTION_RUN
  local slot = cmd == CTRL_PARTY and A.gBattlerPartyIndexes and mem.read16(A.gBattlerPartyIndexes + 2 * who) or K.PARTY_SIZE
  local fainted = slot < K.PARTY_SIZE and mon.hp(mem.readRange(A.gPlayerParty + slot * M.MON_BYTES, M.MON_BYTES)) == 0
  if not pw then pw = { ran = ran, fainted = false }; self.pw = pw end -- an answer left from before says nothing
  if fainted and not pw.fainted then self.env.notify(string.format(strings.get("note.partner_choosing"), self:_who())) end
  if ran and not pw.ran and cmd == CTRL_ACTION and self.o.wild then
    self.env.notify(string.format(strings.get("note.partner_ran"), self:_who()))
  end
  pw.ran, pw.fainted, pw.cmd = ran, fainted, cmd
end

--- Said once: every Pokemon of this player's half is down and the partner fights on, so no menu comes back to this screen.
--- Not while the partner's one this player sent out stands: it is commanded here every turn. With a reserve's Pokemon in the battle
--- that one is the reserve's to command, so there the half alone decides.
--- Read from the party alone, as above: in the joined game gBattleMons says nothing. Only on the battle's own screen: the party menu
--- holds the party in battle order, where a player's half has other Pokemon in it.
function Pair:_down_tick()
  if not self.env.notify or self.state ~= "battle" or self.aborting or self.o.duel or self.down_said then return end
  if self.mem.read32(A.gMain + 4) ~= (A.BattleMainCB2 | 1) then return end
  -- one Pokemon at a time, this player's half first: the first one standing ends it, which is nearly every frame of a battle
  local function at(i) return self.mem.readRange(A.gPlayerParty + i * M.MON_BYTES, M.MON_BYTES) end
  local own, theirs = false, false
  for i = self.base, self.base + K.MULTI_PARTY_SIZE - 1 do
    local one = at(i)
    if mon.has(one) then
      if mon.hp(one) > 0 then return end
      own = true
    end
  end
  -- not own: until the two games have traded parties the guest's Pokemon are still in slots 0-2 and its half is empty
  if not own then return end
  for i = 0, K.PARTY_SIZE - 1 do
    if i < self.base or i >= self.base + K.MULTI_PARTY_SIZE then
      local one = at(i)
      theirs = theirs or mon.has(one) and mon.hp(one) > 0
    end
  end
  if not theirs then return end
  if A.gBattlerPartyIndexes and not self:trio3() then
    local slot = self.mem.read16(A.gBattlerPartyIndexes + 4 * self.o.id) -- battler 0 or 2
    if slot < K.PARTY_SIZE and mon.hp(at(slot)) > 0 then return end
  end
  self.down_said = true
  self.env.notify(string.format(strings.get("note.all_down"), self:_who()))
end

-- struct TextPrinter (pret text.h): the wait counter, in use, the state; its states that wait at the end of a page
local TP_WAITED, TP_ACTIVE, TP_STATE, TP_WAIT, TP_SCROLL_START = 0x16, 0x1B, 0x1C, 1, 3
-- the count at which TextPrinterWaitAutoMode lets a page go (the same instruction in every language, and in Radical Red), and the
-- count a page starts from here: FireRed's and LeafGreen's 120 (2 s) becomes Emerald's 49 (under 1 s)
local PAGE_END = A.gQuestLogState and 120 or 49
local PAGE_START = PAGE_END - 49
local HELD_KEYS, KEYS_AB = 0x2C, 3 -- struct Main's heldKeys; A and B

--- A link battle's text passes its pages by itself: the game counts frames and ignores the keys. Here the count of this player's
--- own message box is moved on: it starts at Emerald's length in every game, and a new press of A or B ends it, as in a battle
--- alone. Only this game's text goes faster. The two cannot part: the guest draws what the host's game sends, in its order, however
--- far behind it is, and what needs an answer from both waits for both (patches/coop_battle_sync.h).
function Pair:_page_tick()
  if self.state ~= "battle" or not PRINTER then self.page_keys = nil return end
  local m, keys = self.mem, self.mem.read16(A.gMain + HELD_KEYS) & KEYS_AB
  local new = keys & ~(self.page_keys or keys) ~= 0
  self.page_keys = keys
  if m.read8(PRINTER + TP_ACTIVE) ~= 1 then return end
  local st, n = m.read8(PRINTER + TP_STATE), m.read8(PRINTER + TP_WAITED)
  if st < TP_WAIT or st > TP_SCROLL_START then return end
  local to = new and PAGE_END or PAGE_START
  if n < to then m.write8(PRINTER + TP_WAITED, to) end
end

-- struct Task (pret include/task.h): func, isActive, prev, next, priority, data[16]; and the two words of the battle's
-- sending task (Task_HandleSendLinkBuffersData): data[10] what is left of its first count, data[11] its state, data[13] the frames
-- it still waits
local TASK, TASKS, T_ACTIVE, T_PREV = 0x28, 16, 4, 5
local SEND_COUNT, SEND_STATE, SEND_PAUSE = 8 + 10 * 2, 8 + 11 * 2, 8 + 13 * 2
local SEND_FIRST, SEND_NEXT, PAUSE = 1, 3, 5 -- the state of the first count, the one that sends the next block; the wait before it

--- Between two blocks of a battle the game waits 5 frames on purpose, for the other side of a real cable. Here a block waits
--- in the queue until the game on the other side can take it (patches/coop_pair_battle.h), so the wait is cut: some 10 to 15
--- seconds of a FireRed pair battle. The sending task is the one made just before the task that receives.
--- Before its first block it counts 100 frames, for the same reason. Where a block goes whole (A.LinkMain2: the stub's cable_more)
--- the start is shorter than that count, so it ends at once; only with the players in, or the game would wait for four of them.
function Pair:_cable_tick()
  local recv = A.Task_HandleCopyReceivedLinkBuffersData
  if self.state ~= "battle" or not recv then return end
  local m = self.mem
  for i = 0, TASKS - 1 do
    local t = A.gTasks + i * TASK
    if m.read8(t + T_ACTIVE) == 1 and m.read32(t) == (recv | 1) then
      local prev = m.read8(t + T_PREV)
      if prev >= TASKS then return end
      local s = A.gTasks + prev * TASK
      local wait = m.read16(s + SEND_PAUSE)
      if m.read8(s + T_ACTIVE) == 1 and m.read16(s + SEND_STATE) == SEND_NEXT and wait > 0 and wait <= PAUSE then
        m.write16(s + SEND_PAUSE, 0)
      elseif A.LinkMain2 and m.read8(s + T_ACTIVE) == 1 and m.read16(s + SEND_STATE) == SEND_FIRST
        and m.read16(s + SEND_COUNT) > 1 and m.read8(A.gReceivedRemoteLinkPlayers) ~= 0 then
        m.write16(s + SEND_COUNT, 1)
      end
      return
    end
  end
end

-- The caught Pokémon, to the thrower: party or, if full, box (GiveMonToPlayer, like givecaughtmon).
function Pair:_pump_give(overworld, stub_free)
  local box = self.box
  if self.pickup then -- Pickup: in each player's game, with their party already rebuilt (the original's Cmd_pickup)
    if overworld and stub_free then
      box:send({ cmd = mailbox.CMD.PICKUP })
      self.pickup = false
    end
    return
  end
  if self.giving then
    if box:idle() then
      self.r.given = box:u8("CMD_RESULT") -- 0 party, 1 box, 2 does not fit
      self.catch, self.giving = nil, false
    end
  elseif not self.catch then
    self.state = "evolve"
  elseif overworld and stub_free then
    -- the caught Pokémon, the thrower's: their id, name and trainer gender (the rest, exact)
    local sb2 = self.mem.read32(A.gSaveBlock2Ptr)
    self.catch = M.retrain(self.catch, M.trainer_id(self.mem), self.mem.readRange(sb2, 7), self.mem.read8(sb2 + 8))
    self:_write_mon("WILD_A", self.catch)
    box:send({ cmd = mailbox.CMD.GIVE_MON })
    self.giving = true
  end
end

--- Takes the next Pokémon off a list of evolutions to come ({ slot, id }) and says which slot it is in now, counted from 0; nil when
--- the list is over. One that is not in the party any more (left in the PC, given in a trade) is passed over.
---@param m table memory
---@param evo table[]
---@return integer? slot
function M.next_evo(m, evo)
  while evo[1] do
    local e = table.remove(evo, 1)
    local party = party_bytes(m)
    local slot = M.slot_of(party, e.id, e.slot)
    -- one that evolved meanwhile (a stone, a battle of the game's own after this one) had its evolution
    if slot and mon.species(party:sub((slot - 1) * M.MON_BYTES + 1, slot * M.MON_BYTES)) == mon.species(e.id) then return slot - 1 end
  end
  return nil
end

--- The evolutions earned in one battle join those still owed from others: each Pokémon once, as its newest battle left it.
---@param more? table[] { slot, id }
function Pair:owe(more)
  for _, e in ipairs(more or {}) do
    local at = #self.owed + 1
    for i, o in ipairs(self.owed) do if same_mon(o.id, e.id) then at = i; break end end
    self.owed[at] = e
  end
end

--- A battle was won: the evolutions still owed and its own, for whoever plays them now.
---@param more table[]
---@return table[]
function Pair:collect(more)
  self:owe(more)
  local all = self.owed
  self.owed = {}
  return all
end

--- Whether an evolution earned here still waits with no session to play it: a script asked for its next battle first.
---@return boolean
function Pair:owes() return self.state == nil and #self.owed > 0 end

--- The player is free at last: a session with nothing left but the evolutions owed. Its battles gave their results already, so it has
--- none of its own (close returns nil), and no message belongs to it.
function Pair:resume()
  self.o, self.active_rules, self.evolving = { sid = false, id = 0, role = 0, a = 0, b = 0 }, nil, nil
  self.evo, self.owed, self.state = self.owed, {}, "evolve"
end

-- Evolution after the battle (wild and trainer): like the original, only on a win and for those that levelled up.
-- Each one in their game, one after another, with the native scene (B cancels it); it waits for the player to be free (the trainer's
-- script already ended).
-- That script may ask for another battle first, and it waits for the answer while this waits for its end. So the battle just fought gives
-- way: it closes with its result, and what evolves is owed until the player is free (Pair:resume) or the next battle's end takes it in.
function Pair:_pump_evolve(overworld, stub_free)
  local m, box = self.mem, self.box
  local ev = self.evolving
  local asked = overworld and (box:u8("PB_REQ") == 1 or box:u8("WB_REQ") == 1)
  if ev == "sent" then
    if box:idle() then self.evolving = box:u8("CMD_RESULT") == 0 and "in" or nil end
  elseif ev == "in" then
    if not overworld then self.evolving = "back" end
  elseif ev == "back" then
    if overworld and (asked or m.read8(A.sLockFieldControls) == 0) then
      self.evolving = nil
      local r = self.r or self.results[#self.results] -- owed from before: the newest battle's record counts it
      if r then r.evolved = (r.evolved or 0) + 1 end
    end
  elseif #self.evo == 0 then
    self.state = "done"
  elseif asked then
    self:owe(self.evo)
    self.evo, self.state = {}, "done"
  elseif overworld and stub_free and m.read8(A.sLockFieldControls) == 0 and m.read8(A.sGlobalScriptContextStatus) ~= 0
    and m.read8(A.gPlayerAvatar + 2) == 0 and m.read8(A.gPlayerAvatar + 3) == 0 then
    -- still: neither turning (runningState 1, the frames a held key turns the player before the walk), walking nor mid-step
    -- (tileTransitionState); the turn reads tileTransitionState 0, so a walk that starts with a turn released the scene
    local slot = M.next_evo(m, self.evo)
    if slot then
      box:send({ cmd = mailbox.CMD.EVOLVE, arg = slot })
      self.evolving = "sent"
    end
  end
end

-- CFRU's engine puts out its battle switches (inverse battle, no items, ...) when a battle ends, from a table of its own. Only the game
-- that runs the battle gets there: in the other one a switch its script had set stayed on, and that player's next battle had it too.
local function switches_off(m)
  for i = 0, (K.CFRU_BATTLE_CLEAR_N or 0) - 1 do
    local d = m.read16(K.CFRU_BATTLE_CLEAR + 2 * i) - 0x900 -- all of CFRU's own flags
    local at = K.CFRU_EXT_FLAGS + d // 8
    local was, bit = m.read8(at), 1 << (d % 8)
    if was & bit ~= 0 then m.write8(at, was & ~bit) end
  end
end

--- Back in the overworld: own party rebuilt with its copy, money, ROM as it was and cable off.
function Pair:end_battle()
  local m, box, o = self.mem, self.box, self.o
  if o.id ~= 0 then switches_off(m) end
  self.battle = party_bytes(m)
  write_party(m, M.restore(self.backup, self.battle, self.sel, self.base))
  m.write8(A.gPlayerPartyCount, self.backup_count)
  self.pd = m.read16(A.gPaydayMoney) -- Pay Day: collected by the game that runs the battle (the master)
  if self.pd_cfru then self.pd = math.max(self.pd, self.pd_cfru) end
  self:tell({ t = "pm", p = hex(self.battle), pd = o.id == 0 and self.pd or nil, am = self.lamulet or nil,
    un = o.id == 0 and (self.unused and self.unused[2] or 0) or nil }) -- 0: nothing to give back, so nothing is guessed
  local r = { outcome = m.read8(A.gBattleOutcome), sent = box:u32("VL_SENT"), recv = box:u32("VL_RECV"),
    overflow = box:u8("VL_OVERFLOW"), sel = self.sel, partner_sel = self.partner_sel.sp, money0 = self.money0,
    literals = self.literals_ok, items_sent = self.items_sent, items_recv = self.items_recv }
  box:set_u8("VL_ACTIVE", 0)
  self:patch_literals(false)
  art.partner_version(m, self:_partner_link(), false)
  if o.wild and r.outcome == M.OUTCOME.CAUGHT and box:u8("CATCH_WHO") == o.id + 1 then
    self.catch = m.readRange(A.gEnemyParty, M.MON_BYTES) -- this player threw it: they keep it (_pump_give)
  end
  r.wild, r.catch_who = o.wild, o.wild and box:u8("CATCH_WHO") or nil
  -- the other one threw: only their game keeps it, and this one says so once it is back on the map
  if o.wild and r.outcome == M.OUTCOME.CAUGHT and r.catch_who ~= 0 and r.catch_who ~= o.id + 1 and self.env.notify then
    local name = require("lib.trade").untext(m.readRange(A.gEnemyParty + 8, 10)) -- the nickname of the caught one
    if name ~= "" then self.env.notify(string.format(strings.get("note.partner_caught"), self:_who(), name)) end
  end
  -- the rule "second_catch": the other wild Pokemon, as the battle left it (slot 3 in both games, "cs"), is this player's to meet
  -- alone once back on the map (Coop:_second_wild)
  if o.wild and self.active_rules and self.active_rules.second_catch == true and r.outcome == M.OUTCOME.CAUGHT
    and r.catch_who ~= 0 and r.catch_who ~= o.id + 1 then
    local rest = m.readRange(A.gEnemyParty + 3 * M.MON_BYTES, M.MON_BYTES)
    if mon.has(rest) and mon.valid(rest) and mon.hp(rest) > 0 then r.rest = rest end
  end
  local lost = r.outcome == M.OUTCOME.LOST or r.outcome == M.OUTCOME.DREW
  if self.money0 then
    local ar = self.active_rules
    if lost then r.share = 0; self.save:set_money(M.loss_money(self.money0, ar.money_loss))
    elseif r.outcome == M.OUTCOME.WON and not o.wild then -- there is no prize in the wild
      local top = M.top_level(self.backup, self.backup_count)
      local mine = self:trio3() and M.split3(M.prize_total(o.a, o.b, o.lone, nil, top), o.id) -- a third each
        or M.prize_share(o.a, o.b, o.lone, nil, o.id, ar.prize_split, top)
      r.share = mine * (ar.money_mult or 100) // 100 * (self.amulet and 2 or 1)
      r.amulet = self.amulet
      self.save:set_money(self.save:money() + r.share)
    end
  end
  -- stats of each game: the pair battle does not go through DoStandardWildBattle / DoTrainerBattle, which raise them
  self.save:add_stat(M.STAT.TOTAL_BATTLES, 1)
  self.save:add_stat(o.wild and M.STAT.WILD_BATTLES or M.STAT.TRAINER_BATTLES, 1)
  if r.catch_who == 2 then -- B threw: the capture script (incrementgamestat) only runs on the master
    self.save:add_stat(M.STAT.POKEMON_CAPTURES, o.id == 0 and -1 or 1)
  end
  r.money = self.save:money()
  r.lost = lost
  r.rules = self.active_rules
  self.r, self.end_frame, self.state = r, self.frame, "merge"
end

--- The Final Duel ended: no prize, penalty, experience or change of any kind. The party goes back byte for byte
--- (HP and PP included), and the bag and money too; the result is this game's (the slave's is already the master's flipped).
function Pair:end_duel()
  local m, box = self.mem, self.box
  write_party(m, self.backup)
  m.write8(A.gPlayerPartyCount, self.backup_count)
  if self.bag0 then self.save:set_bag_raw(self.bag0) end
  if self.money0 then self.save:set_money(self.money0) end
  -- Radical Red (data/rr41 const CFRU_DUEL): CFRU's master leaves the link battle on the non-link path, without the
  -- closing handshake, and the slave would wait for it forever (SetLinkBattleEndCallbacks): the command the game did not send
  if K.CFRU_DUEL and not self.sent_close then
    self:tell({ t = "vl", c = { hex(string.pack("<I2", 0x5FFF) .. string.rep("\0", mailbox.VL_CMD_BYTES - 2)) } })
    box:set_u32("VL_SENT", box:u32("VL_SENT") + 1)
    self.sent_close, self.close_from, self.state = true, self.frame, "closing"
    return self:closing()
  end
  self:finish_duel()
end

-- Radical Red (K.CFRU_DUEL): that master's game no longer reads the cable, so the partner's own closing command (its
-- last) is received here for it, as the game's LinkCB_ReadyCloseLink would: taken from the cable's queue or the inbox once it
-- arrives (CLOSE_WAIT frames at most); anything else still unread stays and counts as lost
local CLOSE_WAIT = 300
local function is_close(c) return c:byte(1) == 0xFF and c:byte(2) == 0x5F end
--- Duel: waits for the close-link command, then finishes the duel.
function Pair:closing()
  local box = self.box
  local tail = box:u8("VL_IN_TAIL")
  local got
  if tail ~= box:u8("VL_IN_HEAD") then
    got = is_close(self.mem.readRange(mailbox.ADDR + mailbox.OFF.VL_IN + (tail % mailbox.VL_RING) * mailbox.VL_CMD_BYTES, mailbox.VL_CMD_BYTES))
    if got then box:set_u8("VL_IN_TAIL", (tail + 1) & 0xFF) end
  elseif type(self.inbox[1]) == "string" and is_close(self.inbox[1]) then
    table.remove(self.inbox, 1)
    got = true
  end
  if got then box:set_u32("VL_RECV", box:u32("VL_RECV") + 1) end
  -- seen and no longer pending: the game itself read it before it left
  if got or (self.seen_close and box:u8("VL_IN_TAIL") == box:u8("VL_IN_HEAD") and #self.inbox == 0)
    or self.frame - self.close_from > CLOSE_WAIT then
    self:finish_duel()
  end
end

--- Duel: builds the result record from the mailbox counters.
function Pair:finish_duel()
  local box = self.box
  self.r = { duel = self.o.duel, outcome = box:u8("PB_DUEL_OUT"), sent = box:u32("VL_SENT"), recv = box:u32("VL_RECV"),
    overflow = box:u8("VL_OVERFLOW"), money = self.save:money(), exp = {} }
  box:set_u8("VL_ACTIVE", 0)
  box:set_u8("PB_DUEL", 0)
  self.state = "done"
end

--- With the partner's copy (or without it if it did not arrive): each own Pokémon keeps the one with more experience. The own copy
--- has been in the party since end_battle and the player may have opened the menu since: the partner's copy goes where that Pokémon
--- is now, with the item it holds now, and only that slot is written.
function Pair:merge()
  local m = self.mem
  local now, used, taken, kept, exp = party_bytes(m), {}, 0, {}, {}
  local function nth(party, i) return party:sub((i - 1) * M.MON_BYTES + 1, i * M.MON_BYTES) end
  for i, s in ipairs(self.sel) do
    local own = nth(self.battle, self.base + i)
    local slot = M.slot_of(now, own, s, used)
    local mine = slot and nth(now, slot) or own
    local got, theirs = M.pick(mine, self.partner_pm and nth(self.partner_pm, self.base + i))
    if theirs and mon.species(mine) ~= mon.species(own) then got, theirs = mine, false end -- evolved in the menu meanwhile
    if slot then
      used[slot] = true
      if theirs then
        if mon.item(mine) ~= mon.item(own) then
          local pid, otid = string.unpack("<I4I4", got)
          got = M.mon_pack(got, pid, otid, mon.with_item(M.mon_subs(got), mon.item(mine)))
        end
        write_party_at(m, A.gPlayerParty + (slot - 1) * M.MON_BYTES, got)
        taken = taken + 1
      end
    end
    kept[i], exp[i] = got, M.mon_exp(got) - M.mon_exp(nth(self.backup, s))
  end
  self.r.taken, self.r.pm, self.r.exp = taken, self.partner_pm ~= nil, exp
  if self.r.outcome == M.OUTCOME.WON then
    -- Pay Day (the original gives it on a win): split as the prize (prize_split), with each one's Amulet Coin; and Pickup in each game
    local pd = (self.o.id == 0 and self.pd or self.partner_pd) or 0
    local part = self:trio3() and M.split3(pd, self.o.id) or M.split(pd, self.o.id, self.active_rules.prize_split)
    self.r.payday = part * (self.amulet and 2 or 1)
    if self.r.payday > 0 then self.save:set_money(self.save:money() + self.r.payday) end
    self.pickup = true
  end
  -- evolution: the own ones that levelled up, if won. Each with its slot of before: next_evo finds it when its turn comes
  self.evo = {}
  if self.r.outcome == M.OUTCOME.WON then
    for i, s in ipairs(self.sel) do
      if kept[i]:byte(M.MON_LEVEL) > nth(self.backup, s):byte(M.MON_LEVEL) then
        self.evo[#self.evo + 1] = { slot = s, id = kept[i] }
      end
    end
    self.evo = self:collect(self.evo) -- with those owed from the battles before; not won, they stay owed until this session is over
  end
  if self:trio3() and self.o.id == 0 then self:_lend_back() end
  self:_put_back()
  if self.party_back then self.party_back() end -- the rules look at who fell before the heal
  self.state = self.r.lost and "heal" or "give"
end

--- A reserve lent Pokémon to this battle (this fighter's or the partner's slot after the chosen ones). Both fighters know:
--- the master from its own `lent`, the slave from the master's "ps" `lt`, and the other way round.
---@return boolean
function Pair:trio3()
  local ps = self.partner_sel
  return self.o.lend == true and (self.lent and true or (ps ~= nil and ps.lt == 1))
end

-- The master, after the merge: what goes back to the reserve (`rb`, lib/coop_pick.lua). Each lent Pokémon as the battle left it
-- (the copy with more experience, M.pick), the reserve's third of the prize and of Pay Day, and the loss.
function Pair:_lend_back()
  local battle, theirs, ps, r = self.battle, self.partner_pm, self.partner_sel, self.r
  local mons = {}
  local function take(pos)
    local at = pos * M.MON_BYTES
    local mine = battle:sub(at + 1, at + M.MON_BYTES)
    mons[#mons + 1] = hex((M.pick(mine, theirs and theirs:sub(at + 1, at + M.MON_BYTES))))
  end
  if self.lent then take(#self.sel) end
  if ps and ps.lt == 1 and type(ps.sel) == "table" then take(K.MULTI_PARTY_SIZE + #ps.sel) end
  local ar, o, share = self.active_rules, self.o, 0
  if r.outcome == M.OUTCOME.WON and not o.wild then
    -- the reserve's Amulet Coin (on a lent Pokémon that went out to the field in either game) doubles its third, as the engine's own
    local x = (self.lamulet or self.partner_lamulet) and 2 or 1
    share = (M.split3(M.prize_total(o.a, o.b, o.lone, nil, M.top_level(self.backup, self.backup_count)), 2)
      * (ar.money_mult or 100) // 100 + M.split3(self.pd or 0, 2)) * x
  end
  self.lend_back = { mons = mons, share = share, lost = r.lost == true, ml = ar.money_loss or 50, won = r.outcome == M.OUTCOME.WON }
end

--- The game was started again under a session: it ends with no result and without a write into the game (party, money and
--- bag are the loaded save's). Only the ROM's patched addresses, which outlive a reset, go back.
function Pair:forget()
  if not self.state then return end
  self:patch_literals(false)
  self.r, self.locked, self.held, self.release_cmd = nil, false, false, nil
  self:close()
end

--- Ends the session and returns its result.
---@return table result
function Pair:close()
  local r = self.r
  self.state, self.backup, self.battle, self.inbox, self.partner_pm, self.r = nil, nil, nil, {}, nil, nil
  self.bag0, self.aborting, self.finishing, self.catch, self.evo = nil, nil, nil, nil, {}
  -- only the newest result is read (the others are counted), and each holds its battle's records: an evening would pile them up
  if r then
    local n = #self.results
    if n > 0 then self.results[n] = false end
    self.results[n + 1] = r
  end
  return r
end

return M
