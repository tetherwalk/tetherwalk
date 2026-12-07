-- SPDX-License-Identifier: GPL-3.0-or-later

-- Convenience, cheat mode and free mode.
local F = require("test.fake")
local Coop = require("lib.coop")
local cheats = require("lib.cheats")
local policy = require("lib.flagpolicy")
local rules = require("lib.rules")
local mailbox = require("lib.mailbox")
local save = require("lib.save")
local syms = require("data.symbols")
local K = syms.const
local T = {}

local function setup(pa, pb)
  local relay = F.relay()
  local envA, envB = F.rom_env(), F.rom_env()
  F.game_boot(envA, table.unpack(pa))
  F.game_boot(envB, table.unpack(pb))
  envA.mem.write8(syms.addr.sGlobalScriptContextStatus, 2) -- no script running: both players are free
  envB.mem.write8(syms.addr.sGlobalScriptContextStatus, 2)
  envA.socket, envB.socket = relay.socket, relay.socket
  local a, b = Coop.new(envA), Coop.new(envB)
  local w = { relay = relay, envA = envA, envB = envB, a = a, b = b }
  function w.frames(n)
    for _ = 1, n do
      relay.pump(a.sock or { poll = function() end }, b.sock or { poll = function() end })
      a:on_frame(); F.stub_frame(envA)
      b:on_frame(); F.stub_frame(envB)
    end
  end
  function w.connect()
    assert(a:host("127.0.0.1"))
    w.frames(1)
    assert(b:join(a.room, "127.0.0.1"))
    w.frames(3)
    assert(a.partner_present and b.partner_present)
  end
  return w
end

-- one game that has not joined any room (the other one is only there to share the helper)
local function lone()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  w.a:install()
  w.frames(3)
  return w
end

function T.confirm_is_exact()
  assert(cheats.confirm("enable cheat mode", true))
  assert(not cheats.confirm("enable cheat mode", false), "the warning must be accepted")
  assert(not cheats.confirm("enable cheat mode", nil))
  assert(not cheats.confirm("Enable cheat mode", true), "case counts")
  assert(not cheats.confirm("enable cheat mode ", true), "so do spaces")
  assert(not cheats.confirm(nil, true))
end

function T.pure_rules()
  assert(cheats.topup(99, 99) == 0 and cheats.topup(60, 99) == 0, "no top-up until half is gone")
  assert(cheats.topup(49, 99) == 50 and cheats.topup(0, 99) == 99)
  assert(cheats.topup(0, 1000) == 255, "a command carries at most 255")
  local e = cheats.entry(cheats.KINDS.money, 123)
  local what, minutes = cheats.decode(e)
  assert(what == "money" and minutes == 120, "the time is in 5-minute units")
  assert(cheats.push(3, e, cheats.KINDS.money, 124) == nil, "the same kind in the same 5 minutes is not logged again")
  assert(cheats.push(3, e, cheats.KINDS.money, 125) == 3, "a later one is")
  assert(select(3, cheats.push(0xFFFF, nil, 1, 0)) == 0, "the count wraps")
  assert(rules.encode({ cheat_flee = true }) == 4 and rules.encode({ capture = "one", exp = "half" }) == 3)
end

function T.storage_in_unsynced_vars()
  for _, v in ipairs({ cheats.VAR, cheats.LOG_VAR, cheats.LOG_VAR + cheats.LOG_SIZE - 1, cheats.N_VAR }) do
    assert(not policy.var(v), "var " .. v .. " must not be synced")
  end
  assert(cheats.LOG_VAR + cheats.LOG_SIZE - 1 < cheats.N_VAR, "the ring does not run into the counter")
end

function T.ring_and_reload()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 1, 1)
  local s = save.new(env.mem)
  assert(not cheats.on(s))
  for i, what in ipairs({ "enable", "candies", "money", "flee", "balls", "items", "badges", "candies", "money" }) do
    env.mem.write8(0x02024000 + 0x10, i * 10) -- play time minutes
    assert(cheats.record(s, what))
  end
  local again = cheats.status(save.new(env.mem)) -- "loading" the game again: the same bytes
  assert(again.on and #again.log == 7, "only the last 7 are kept")
  assert(again.log[7].what == "money" and again.log[7].minutes == 90 and again.log[1].what == "money")
  assert(table.concat(again.used, ",") == "enable,candies,money,flee,balls,items,badges", "every kind used stays in the mask")
end

-- An expansion-based game's data leave VAR_COOP_CHEAT_LOG false: the module loads with them and
-- keeps the flag, the mask and the count, with no ring
function T.activation_flags_both()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  w.connect()
  w.frames(5)
  assert(not w.a:enable_cheat_mode("enable cheat mode", false), "the warning")
  assert(not w.a:enable_cheat_mode("enable cheats", true), "the text")
  assert(not w.a:cheat_status().on and not w.b:cheat_status().on)
  assert(w.a:enable_cheat_mode("enable cheat mode", true))
  w.frames(5)
  assert(w.a:cheat_status().on and w.b:cheat_status().on, "both saves are flagged")
  assert(w.b:cheat_status().used[1] == "partner" and w.a:cheat_status().used[1] == "enable")
  assert(select(2, w.a:enable_cheat_mode("enable cheat mode", true)) == "already enabled")
end

function T.activation_reaches_a_partner_who_comes_later()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 14, 10, 2, 1 })
  assert(w.a:host("127.0.0.1"))
  w.frames(2)
  assert(w.a:enable_cheat_mode("enable cheat mode", true))
  assert(w.b:join(w.a.room, "127.0.0.1"))
  w.frames(6)
  assert(w.b:cheat_status().on, "the host's hello carries the flag")
end

function T.cheat_settings_need_the_flag()
  local w = lone()
  local a = w.a
  assert(not a:set_rule("cheat_flee", true), "cheat mode is off")
  assert(not a:set_rule("nonsense", true) and not a:set_rule("conv_heal", "yes"))
  assert(a:set_rule("conv_heal", true), "convenience needs nothing")
  assert(not a:cheat_status().on, "and never flags the save")
  assert(not a:cheat_give_item(K.ITEM_RARE_CANDY, 5) and not a:cheat_money(1) and not a:cheat_badge(1, true))
  assert(a:enable_cheat_mode("enable cheat mode", true))
  assert(a:set_rule("cheat_flee", true))
  w.frames(3)
  assert(a.box:u8("RULES") & 4 == 4, "the stub is told outside battles too")
  assert(a:set_rule("cheat_flee", false))
  w.frames(3)
  assert(a.box:u8("RULES") & 4 == 0)
end

function T.heal_with_cooldown()
  local w = lone()
  local a = w.a
  assert(select(2, a:heal_party()) == "off")
  a:set_rule("conv_heal", true)
  a:set_rule("conv_heal_cooldown", 10)
  assert(a:heal_party())
  w.frames(3)
  assert(w.envA.heals == 1)
  local ok, why, left = a:heal_party()
  assert(not ok and why == "cooldown" and left >= 9)
  w.frames(10 * 60)
  assert(a:heal_party())
  w.frames(3)
  assert(w.envA.heals == 2)
  assert(not a:cheat_status().on)
end

function T.pc_from_anywhere()
  local w = lone()
  local a = w.a
  assert(select(2, a:open_pc()) == "off")
  a:set_rule("conv_pc", true)
  assert(a:open_pc(true))
  w.frames(3)
  assert(w.envA.pcs[1] == 1, "the item PC")
  assert(a:open_pc(false))
  w.frames(3)
  assert(w.envA.pcs[2] == 0, "the Pokemon PC")
end

function T.infinite_repel()
  local w = lone()
  local idx = K.VAR_REPEL_STEP_COUNT - policy.VARS_START
  w.a:set_rule("conv_repel", true)
  F.set_var(w.envA, idx, 3)
  w.frames(2)
  assert(F.var(w.envA, idx) == 250, "kept up")
  F.set_var(w.envA, idx, 200)
  w.frames(2)
  assert(F.var(w.envA, idx) == 200, "not touched while there is plenty")
  w.a:set_rule("conv_repel", false)
  w.frames(2)
  assert(F.var(w.envA, idx) == 0, "and stopped when the setting goes off")
end

function T.candies_and_balls_are_topped_up()
  local w = lone()
  local a = w.a
  assert(a:enable_cheat_mode("enable cheat mode", true))
  assert(a:set_rule("cheat_candies", true) and a:set_rule("cheat_balls", true))
  w.frames(200)
  local got = {}
  for _, g in ipairs(w.envA.gifts or {}) do got[g.id] = (got[g.id] or 0) + g.n; assert(g.kind == mailbox.GIFT.ADD) end
  assert(got[K.ITEM_RARE_CANDY] and got[K.ITEM_POKE_BALL] and got[K.ITEM_GREAT_BALL] and got[K.ITEM_ULTRA_BALL])
  local used = table.concat(a:cheat_status().used, ",")
  assert(used:find("candies") and used:find("balls"))
end

function T.items_money_badges()
  local w = lone()
  local a = w.a
  assert(a:enable_cheat_mode("enable cheat mode", true))
  assert(not a:cheat_give_item(0, 1) and not a:cheat_give_item(K.ITEM_RARE_CANDY, 0) and not a:cheat_give_item(1, 1000))
  assert(a:cheat_give_item(K.ITEM_RARE_CANDY, 300))
  w.frames(5)
  local g = w.envA.gifts
  assert(#g == 2 and g[1].n + g[2].n == 300 and g[1].id == K.ITEM_RARE_CANDY, "a command carries at most 255")
  assert(a:cheat_money(5000) and a.save:money() == 5000)
  assert(a:cheat_money(10000000, true) and a.save:money() == 999999, "capped")
  assert(a:cheat_badge(3, true) and a.save:flag(K.FLAG_BADGE08_GET - 5) == 1)
  assert(a:cheat_badge(3, false) and a.save:flag(K.FLAG_BADGE08_GET - 5) == 0)
  assert(not a:cheat_badge(9, true))
  local used = table.concat(a:cheat_status().used, ",")
  assert(used:find("items") and used:find("money") and used:find("badges"))
end

-- Story mode "individual" is a shared setting: the host's value is the one in force, the guest's own does not count
function T.free_mode_follows_the_host()
  local w = setup({ 0, 9, 10, 10, 1, 0 }, { 0, 9, 40, 10, 2, 1 }) -- far apart
  w.connect()
  w.frames(5)
  assert(w.a.box:u8("GATE_CLOSED") == 1 and w.a.real_gate == 1)
  w.b:set_rule("free_mode", true) -- the guest's own preference: not in force while the host says otherwise
  w.frames(5)
  assert(w.a.box:u8("GATE_CLOSED") == 1 and w.b.box:u8("GATE_CLOSED") == 1, "only the guest has it: nothing changes")
  w.a:set_rule("free_mode", true) -- the host decides, the guest does not need to agree
  w.b:set_rule("free_mode", false)
  w.frames(5)
  assert(w.a.box:u8("GATE_CLOSED") == 0 and w.b.box:u8("GATE_CLOSED") == 0, "the host's choice: the story does not wait")
  assert(w.a.real_gate == 1, "but the real distance is still known (wild 2v2 and trades need it)")
  assert(w.a.box:u8("WB_ENABLED") == 0, "no pair wild battle from far away")
  assert(not w.a:cheat_status().on, "story mode is not a cheat")
  w.a:set_rule("free_mode", false)
  w.frames(5)
  assert(w.a.box:u8("GATE_CLOSED") == 1 and w.b.box:u8("GATE_CLOSED") == 1, "the host changes it back: co-op again")
end

function T.free_mode_without_a_room()
  local w = lone()
  w.a:set_rule("free_mode", true)
  w.frames(3)
  assert(w.a.free and w.a.box:u8("GATE_CLOSED") == 0)
end

return T
