-- SPDX-License-Identifier: GPL-3.0-or-later

-- Lua <-> Thumb code mailbox. The offsets are those of patches/mailbox.h; lua/test/mailbox_test.lua checks that they match.
local M = {
  ADDR = require("data.symbols").const.MAILBOX, -- free EWRAM after the saveblocks, per ROM (tools/games/<id>.mjs consts)
  MAGIC = 0x504F4F43,
  SIZE = 0x788,
  NPC_RING = 8,
  NPC_BYTES = 8,
  NPC_BUSY_MAX = 4,
  NPC_BUSY_BYTES = 4,
  GIFT_RING = 8,
  GIFT_BYTES = 8,
  CLEAR_ON_REINSTALL = 0x30,
  VL_RING = 32,
  VL_CMD_BYTES = 16,
  PARTNER_LOCAL_ID = 0xF1,
  GHOST2_LOCAL_ID = 0xF2, -- a trio's second ghost
  FOLLOWER_LOCAL_ID = 0xF3, -- the partner's following Pokemon, drawn one tile behind his ghost
  FOLLOWER2_LOCAL_ID = 0xF0, -- RR-trio: a trio's second ghost's following Pokemon (0xF3 is the first ghost's)
  STUB_MAGIC = 0x54535043,
  STUB_VERSION = 30,
  -- hook entries in the binary's header, in this order (patches/coop.c, coop_header)
  STUB_HOOKS = { "vlink_main1", "vlink_mp_id", "pair_enemy_level", "pair_trainer_battle", "pool_has_no_mons", "pool_is_multi",
    "show_trainer_name", "show_trainer_class", "show_trainer_pic", "show_trainer_text",
    "pool_cant_switch", "pool_force_switch", "pool_party_order",
    "lvl_getexp", "lvl_learn", "lvl_stop", "lvl_box", "turn_choose",
    "show_intro_text", "pool_partner_pal",
    "pair_wild_battle", "wild_gen_land", "wild_gen_fish", "wild_link_master", "wild_intro", "wild_finish",
    "wild_run", "wild_run_check", "wild_ball_use", "wild_ball", "catch_dex", "catch_dexinfo", "catch_nick",
    "catch_give", "catch_count",
    "lvl_traded", "ot_check", "ball_emit", "ball_anim", "ball_anim_partner", "ball_task", "link_send", "link_recv",
    "gift_additem", "gift_removeitem", "gift_givemon", "gift_giveegg", "trade_talk", "save_message",
    "ff_first", "ff_next", "hm_knows", "hm_surf", "evo_item", "ai_setup",
    "pic_draw_opp", "pic_draw_link", "pre_init" },
  OFF = {
    MAGIC = 0x00, HEARTBEAT = 0x04, SAVED_CB1 = 0x08, TABLE_ADDR = 0x0C, TABLE_COUNT = 0x10,
    GATE_CLOSED = 0x14, CMD = 0x15, CMD_RESULT = 0x16, CMD_ARG = 0x17,
    CMD_X = 0x18, CMD_Y = 0x1A, CMD_GFX = 0x1C, CMD_OBJ = 0x1D, CMD_ELEV = 0x1E, PICK_REFUSE = 0x1F,
    BLOCKED_COUNT = 0x20, BLOCKED_KIND = 0x24, STARTER_TAKEN = 0x25, CMD_LID = 0x26, BLOCKED_ARG = 0x28, CMD_DONE = 0x2C,
    PB_OPP_A = 0x30, PB_OPP_B = 0x32,
    VL_ACTIVE = 0x34, VL_ID = 0x35, VL_OUT_HEAD = 0x36, VL_OUT_TAIL = 0x37, VL_IN_HEAD = 0x38, VL_IN_TAIL = 0x39,
    VL_OVERFLOW = 0x3A, PB_PIC_B = 0x3B, VL_SENT = 0x3C, VL_RECV = 0x40, VL_OUT = 0x60, VL_IN = 0x260,
    PB_ENABLED = 0x44, PB_REQ = 0x45, PB_ROLE = 0x46, PB_LONE = 0x47, PB_ABORT = 0x48,
    PB_SHOW_A = 0x4C, PB_SHOW_B = 0x4E, PB_TEXT_A = 0x50, PB_TEXT_B = 0x54,
    PB_WILD = 0x49, WB_ENABLED = 0x4A, WB_REQ = 0x4B, WG_INFO = 0x58, WG_KIND = 0x5C, WG_ARG = 0x5D,
    PARTY_N_A = 0x5E, PARTY_N_B = 0x5F,
    CATCH_WHO = 0x46B, CATCH_WAIT = 0x46C, END_SENT = 0x46D, CATCH_SWAP = 0x46E, RESERVE_FOR = 0x46F,
    WILD_A = 0x480, WILD_B = 0x4E4,
    LM_KIND = 0x460, LM_ANS = 0x461, LM_RUN = 0x462, LM_SEQ = 0x463,
    C3_NEXT = 0x464, C3_CUR = 0x465, C3_TURN = 0x466, C3_SWAP = 0x467, KO_A = 0x468, KO_B = 0x469, C3_TURNS = 0x46A,
    LM_SCRIPT = 0x470, RC_RES = 0x479, GQ1 = 0x47A, GQ2 = 0x47B,
    RULES = 0x548, BALL_T = 0x549, BALL_WHO = 0x54A, BALL_RIGHT = 0x54B, CATCH_READY = 0x54C, CATCH_STR_IN = 0x54D,
    CATCH_STR_C = 0x54E, RC_B = 0x54F, STR1 = 0x550, STR2 = 0x55A, STR3 = 0x566, BATTLE_END = 0x570, PB_DUEL = 0x571, PB_DUEL_OUT = 0x572,
    RC_KIND = 0x573, GIFT_HEAD = 0x574, GIFT_TAIL = 0x575, RC_V = 0x576, GIFT = 0x578,
    TR_ACTIVE = 0x5B8, TR_TALK = 0x5B9, TR_UI = 0x5BA, TR_WAIT = 0x5BB, TR_SEQ = 0x5BC, TR_CANCEL = 0x5BD, TR_CAN_B = 0x5BE,
    TR_ARG = 0x5BF, TR_ANS = 0x5C0, TR_ITEM = 0x5C2, TR_POS = 0x5C4, SV_PAIRED = 0x5C5, SV_STATE = 0x5C6, TR_TEXT = 0x5C8,
    SCENE_PTR = 0x648, SCENE_SEQ = 0x64C, SCENE_GO = 0x650,
    LOCKSTEP = 0x654, STORY_N = 0x655, PB_NOSHOW = 0x656, STORY_LIST = 0x658, UI_SCRIPT = 0x6D8, FOLLOW = 0x6E0,
    XP_A = 0x720, XP_B = 0x722, CAP = 0x724, CAP_FX = 0x725, SHINY = 0x726, XFLAGS = 0x727,
    NPC_HEAD = 0x728, NPC_TAIL = 0x729, NPC_REFUSED = 0x72A, NPC_REFUSED_N = 0x72B, NPC_MAP = 0x72C, NPC_GROUP = 0x72D,
    NPC_FLUSH = 0x72E, SVC_REQ = 0x72F, NPC_APPLIED = 0x730, NPC_DROPPED = 0x732, NPC_HELD = 0x734, SVC_HOLD = 0x736, SVC_STATE = 0x737, NPC_RING = 0x738, NPC_BUSY = 0x778,
    SVC_DX = 0x786, SVC_DY = 0x787,
  },
  -- NPC ring entry kinds and the flags bit (patches/mailbox.h, NPC_*)
  SVC = { HEAL = 1, ABORT = 2 },
  -- Fields added into bytes the layout left free (CMD_LID, the reserve's RESERVE_FOR and RC_*, the ghosts' GQ1/GQ2, PB_NOSHOW): an older build's checkpoint holds zeros there, which is "inert", so they stay
  -- out of build.mailbox_hash() and a checkpoint of an older build still loads (lib/build.lua)
  COMPAT = { SVC_REQ = true, SVC_HOLD = true, SVC_STATE = true, SVC_DX = true, SVC_DY = true, CMD_LID = true,
    RESERVE_FOR = true, RC_B = true, RC_KIND = true, RC_V = true, RC_RES = true, GQ1 = true, GQ2 = true, PB_NOSHOW = true },
  NPC = { STEP = 1, PLACE = 2, FACE = 3, TYPE = 4, DONE = 0x80 },
  GIFT = { ADD = 1, REMOVE = 2, MON = 3, EGG = 4, CUSTOM = 5 },
  GIFT_CUSTOM_SLOTS = 4,
  LM = { LEARN = 1, STOP = 2, BOX = 3, DEX = 4, DEXINFO = 5, NICK = 6, NONE = 0xFF },
  CMD = { NONE = 0, SPAWN = 1, WALK = 2, WARP = 3, FACE = 4, REMOVE = 5, PAIR_BATTLE = 6, TRAINER_BATTLE = 7,
    CHOOSE_HALF = 8, HEAL_PARTY = 9, PAIR_RELEASE = 10, WILD_BATTLE = 11, GIVE_MON = 12, EVOLVE = 13,
    PICKUP = 14, GIFT = 15, REMOVE_OBJ = 16, TRADE_OPEN = 17, BLOB = 18, SET_GENDER = 19, PC = 20, SCENE = 21, ICON = 22, DUST = 23, DOOR = 24, CROWN = 25 },
  -- The steps of our trade script (patches/mailbox.h, TR_*)
  TR = { SAY = 1, SHOW = 2, ASK = 3, MENU = 4, PARTY_MENU = 5, BAG = 6, SCENE = 7, CHECK = 8, STORE = 9, TAKE = 10,
    ADD_ITEM = 11, REMOVE_ITEM = 12, END = 13, SAVE = 14, RESET = 15, IN_PARTY = 0xFF, ROOM_PARTY = 1, ROOM_PC = 2, ROOM_BAG = 4, IMPORTANT = 8 },
  TR_TEXT_BYTES = 0x80,
  STORY_MAX = 32,
  FOLLOW_BYTES = 0x40,
  -- The start menu's save with a partner (SV_STATE, patches/mailbox.h)
  SV = { IDLE = 0, ASK = 1, GO = 2, CANCEL = 3 },
}

local Box = {}
Box.__index = Box

--- Creates a mailbox accessor over the given memory interface.
---@param mem table { read8, read16, read32, readRange, write8, write16, write32 } over absolute addresses
---@return table box
function M.new(mem)
  return setmetatable({ mem = mem }, Box)
end

--- Reads an 8-bit mailbox field by name (see `M.OFF`).
---@param name string
---@return integer
function Box:u8(name) return self.mem.read8(M.ADDR + M.OFF[name]) end
--- Reads a 16-bit mailbox field by name.
---@param name string
---@return integer
function Box:u16(name) return self.mem.read16(M.ADDR + M.OFF[name]) end
--- Reads a 32-bit mailbox field by name.
---@param name string
---@return integer
function Box:u32(name) return self.mem.read32(M.ADDR + M.OFF[name]) end
--- Writes an 8-bit mailbox field by name, masked to its width.
---@param name string
---@param v integer
function Box:set_u8(name, v) self.mem.write8(M.ADDR + M.OFF[name], v & 0xFF) end
--- Writes a 16-bit mailbox field by name, masked to its width.
---@param name string
---@param v integer
function Box:set_u16(name, v) self.mem.write16(M.ADDR + M.OFF[name], v & 0xFFFF) end
--- Writes a 32-bit mailbox field by name, masked to its width.
---@param name string
---@param v integer
function Box:set_u32(name, v) self.mem.write32(M.ADDR + M.OFF[name], v & 0xFFFFFFFF) end
--- Writes a signed 16-bit mailbox field by name.
---@param name string
---@param v integer signed value
function Box:set_s16(name, v) self.mem.write16(M.ADDR + M.OFF[name], v & 0xFFFF) end

--- Zeroes the first `upto` bytes of the mailbox (all of it when not given).
---@param upto integer? byte count, a multiple of 4
function Box:clear(upto)
  for i = 0, (upto or M.SIZE) - 4, 4 do self.mem.write32(M.ADDR + i, 0) end
end

--- True when the Thumb code has run the last command.
---@return boolean
function Box:idle() return self:u8("CMD") == M.CMD.NONE end

--- True when `lid` is a local object id of one of the partner's ghosts or their followers (patches/mailbox.h IS_GHOST).
---@param lid integer
---@return boolean
function M.is_ghost(lid) return lid == M.PARTNER_LOCAL_ID or lid == M.GHOST2_LOCAL_ID or lid == M.FOLLOWER_LOCAL_ID
  or lid == M.FOLLOWER2_LOCAL_ID end

--- Writes a command for the Thumb code. The command byte is written last: the code runs it when it sees a non-zero value.
---@param c table { cmd, obj, arg, x, y, gfx, elev, lid, opp_a, opp_b, text_a, text_b, role, lone, pic_b, go, pay }; only the given fields are written
function Box:send(c)
  if c.obj then self:set_u8("CMD_OBJ", c.obj) end
  if c.arg then self:set_u8("CMD_ARG", c.arg) end
  if c.x then self:set_s16("CMD_X", c.x) end
  if c.y then self:set_s16("CMD_Y", c.y) end
  if c.gfx then self:set_u8("CMD_GFX", c.gfx) end
  if c.elev then self:set_u8("CMD_ELEV", c.elev) end
  if c.cmd == M.CMD.SPAWN then self:set_u8("CMD_LID", c.lid or M.PARTNER_LOCAL_ID) end -- which ghost a spawn makes (never a stale one)
  if c.opp_a then self:set_u16("PB_OPP_A", c.opp_a) end
  if c.opp_b then self:set_u16("PB_OPP_B", c.opp_b) end
  if c.text_a then self:set_u32("PB_TEXT_A", c.text_a) end
  if c.text_b then self:set_u32("PB_TEXT_B", c.text_b) end
  if c.role then self:set_u8("PB_ROLE", c.role) end
  if c.lone then self:set_u8("PB_LONE", c.lone) end
  if c.pic_b then self:set_u8("PB_PIC_B", c.pic_b) end
  if c.go then self:set_u32("SCENE_GO", c.go) end
  if c.pay then for i = 1, #c.pay do self.mem.write8(M.ADDR + M.OFF.STR1 + i - 1, c.pay:byte(i)) end end -- a gift's fields (CMD_GIFT, gfx 2)
  self:set_u8("CMD", c.cmd)
end

-- ---- virtual cable: link command queues (16 bytes each) ----

local function slot(base, idx) return M.ADDR + base + (idx % M.VL_RING) * M.VL_CMD_BYTES end

--- Takes out the outgoing link commands the game queued since the last call, in order.
---@return string[] cmds 16-byte strings
function Box:vl_take_out()
  local head, tail, out = self:u8("VL_OUT_HEAD"), self:u8("VL_OUT_TAIL"), {}
  while tail ~= head do
    out[#out + 1] = self.mem.readRange(slot(M.OFF.VL_OUT, tail), M.VL_CMD_BYTES)
    tail = (tail + 1) & 0xFF
  end
  self:set_u8("VL_OUT_TAIL", tail)
  return out
end

--- Free slots in the incoming link queue.
---@return integer
function Box:vl_in_space()
  return M.VL_RING - ((self:u8("VL_IN_HEAD") - self:u8("VL_IN_TAIL")) & 0xFF)
end

--- Puts a partner command in the incoming link queue. Check `vl_in_space` first.
---@param cmd string 16-byte command
function Box:vl_put_in(cmd)
  local head = self:u8("VL_IN_HEAD")
  local a = slot(M.OFF.VL_IN, head)
  for i = 0, M.VL_CMD_BYTES - 4, 4 do self.mem.write32(a + i, (string.unpack("<I4", cmd, i + 1))) end
  self:set_u8("VL_IN_HEAD", (head + 1) & 0xFF)
end

--- Takes out the deliveries the gift hooks recorded since the last call, in order. A custom gift spans `GIFT_CUSTOM_SLOTS`
--- entries (patches/mailbox.h): the entry carries ball and nature (the entry's bytes 6 and 7) and `pay`, the 22 payload bytes
--- after it (ability, shiny, six EVs, six IVs, four u16 moves).
---@return table[] gifts { kind, id, item, n, pocket, ball?, nature?, pay? }; for a custom gift id is the species and n the level
function Box:gift_take()
  local head, tail, out = self:u8("GIFT_HEAD"), self:u8("GIFT_TAIL"), {}
  while tail ~= head do
    local a = M.ADDR + M.OFF.GIFT + (tail % M.GIFT_RING) * M.GIFT_BYTES
    local id, item, kind, n, pocket, nature = string.unpack("<I2I2BBBB", self.mem.readRange(a, 8))
    local e = { kind = kind, id = id, item = item, n = n, pocket = pocket }
    local slots = 1
    if kind == M.GIFT.CUSTOM then
      slots = M.GIFT_CUSTOM_SLOTS
      e.ball, e.nature = pocket, nature
      local pay = {}
      for k = 1, slots - 1 do pay[k] = self.mem.readRange(M.ADDR + M.OFF.GIFT + ((tail + k) % M.GIFT_RING) * M.GIFT_BYTES, M.GIFT_BYTES) end
      e.pay = table.concat(pay):sub(1, 22)
    end
    out[#out + 1] = e
    tail = (tail + slots) & 0xFF
  end
  self:set_u8("GIFT_TAIL", tail)
  return out
end

--- Empties the link queues and zeroes their counters (before every battle).
function Box:vl_reset()
  for _, k in ipairs({ "VL_OUT_HEAD", "VL_OUT_TAIL", "VL_IN_HEAD", "VL_IN_TAIL", "VL_OVERFLOW" }) do self:set_u8(k, 0) end
  self:set_u32("VL_SENT", 0)
  self:set_u32("VL_RECV", 0)
end

return M
