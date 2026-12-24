-- SPDX-License-Identifier: GPL-3.0-or-later

-- The portal's settings table (lib/options.lua) and how the client applies it.
local F = require("test.fake")
local Coop = require("lib.coop")
local options = require("lib.options")
local rules = require("lib.rules")
local syms = require("data.symbols")
local T = {}

local function lone()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  env.mem.write8(syms.addr.sGlobalScriptContextStatus, 2)
  local c = Coop.new(env)
  c:install()
  for _ = 1, 3 do c:on_frame(); F.stub_frame(env) end
  return c, function(n) for _ = 1, n do c:on_frame(); F.stub_frame(env) end end
end

function T.plan_maps_every_key()
  local p = options.plan({ convenience = { repel = true, heal = false, pc = true }, cheats = { rare_candies = true, money = true, flee = false }, free_mode = true })
  assert(p.rules.conv_repel and not p.rules.conv_heal and p.rules.conv_pc)
  assert(p.rules.cheat_candies and not p.rules.cheat_flee and p.money and p.cheat and p.confirmed)
  assert(p.rules.free_mode)
end

function T.plan_ignores_cheats_before_the_confirmation()
  local p = options.plan({ convenience = {}, cheats = {}, free_mode = false })
  assert(not p.confirmed and not p.cheat and not p.money and not p.rules.cheat_candies and not p.rules.cheat_flee)
  -- the portal never sends cheats without the confirmation, but a hand-built table with only convenience must not flag anything
  assert(not options.plan({ convenience = { repel = true } }).cheat)
end

function T.plan_survives_garbage()
  local p = options.plan({ convenience = "yes", cheats = { money = "true" }, free_mode = 1 })
  assert(not p.rules.conv_repel and not p.money and not p.rules.free_mode)
  assert(options.plan(nil).key == options.plan({}).key)
  assert(options.plan({ free_mode = true }).key ~= options.plan({}).key, "the key follows the content")
end

function T.every_planned_rule_exists()
  for _, rk in pairs(options.CONVENIENCE) do assert(rules.defaults[rk] == false, rk) end
  for _, rk in pairs(options.CHEATS) do assert(rules.defaults[rk] == false, rk) end
  assert(rules.defaults.free_mode == false)
end

function T.convenience_and_free_mode_never_flag_the_save()
  local c, frames = lone()
  c.options = { convenience = { repel = true, heal = true, pc = false }, cheats = {}, free_mode = true }
  frames(2)
  local r = rules.merge(c.pair.rules)
  assert(r.conv_repel and r.conv_heal and not r.conv_pc and r.free_mode)
  assert(not c:cheat_status().on, "no flag")
  c.options = { convenience = { repel = false }, cheats = {}, free_mode = false }
  frames(2)
  assert(not rules.merge(c.pair.rules).conv_repel and not rules.merge(c.pair.rules).free_mode, "a later table replaces the earlier one")
end

function T.cheats_flag_the_save_and_apply()
  local c, frames = lone()
  c.options = { convenience = {}, cheats = { rare_candies = true, money = true, flee = true }, free_mode = false }
  frames(2)
  local r = rules.merge(c.pair.rules)
  assert(c:cheat_status().on, "the confirmed table flags the save")
  assert(r.cheat_candies and r.cheat_flee)
  assert(c.save:money() == options.MONEY, "money " .. tostring(c.save:money()))
  local used = table.concat(c:cheat_status().used, ",")
  assert(used:find("candies") and used:find("flee") and used:find("money"), used)
end

function T.confirmed_but_all_off_flags_nothing()
  local c, frames = lone()
  c.options = { convenience = {}, cheats = { rare_candies = false, money = false, flee = false }, free_mode = false }
  frames(2)
  assert(not c:cheat_status().on, "activated in the portal is not a cheat used")
end

function T.same_table_is_applied_once()
  local c, frames = lone()
  c.options = { convenience = { heal = true }, cheats = {}, free_mode = false }
  frames(2)
  c:set_rule("conv_heal", false) -- changed by hand afterwards
  frames(5)
  assert(not rules.merge(c.pair.rules).conv_heal, "an unchanged table is not applied again")
end

-- The mark of a cheat lives in the save: going back to a save from before it (a reset without saving) left the cheats shown as on
-- in the app and doing nothing in the game.
function T.cheats_count_again_in_a_save_from_before_them()
  local cheats = require("lib.cheats")
  local c, frames = lone()
  c.options = { convenience = {}, cheats = { rare_candies = true, money = true, flee = true }, free_mode = false }
  frames(2)
  assert(c.extras:effective().cheat_flee, "on in the first life")
  c.save:write_var(cheats.VAR, 0) -- what the loaded save says
  c.save:write_var(cheats.N_VAR, 0)
  c.save:set_money(3000)
  c:_new_life()
  frames(2)
  assert(cheats.on(c.save) and c.extras:effective().cheat_flee and c.extras:effective().cheat_candies, "the loaded save is marked and they work")
  assert(c.save:money() == options.MONEY, "the money of the game that starts: " .. tostring(c.save:money()))
end

function T.another_setting_does_not_refill_the_wallet()
  local c, frames = lone()
  c.options = { convenience = { repel = false }, cheats = { money = true }, free_mode = false }
  frames(2)
  c.save:set_money(1234) -- spent
  c.options = { convenience = { repel = true }, cheats = { money = true }, free_mode = false }
  frames(2)
  assert(c.save:money() == 1234, "an unrelated setting: " .. tostring(c.save:money()))
  c.options = { convenience = { repel = true }, cheats = { money = false }, free_mode = false }
  frames(2)
  c.options = { convenience = { repel = true }, cheats = { money = true }, free_mode = false }
  frames(2)
  assert(c.save:money() == options.MONEY, "turned off and on again it does")
end

return T
