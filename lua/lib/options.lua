-- SPDX-License-Identifier: GPL-3.0-or-later

-- The portal's settings table (portal/project/portal.gd options_call) turned into this client's rules.
-- The portal assigns, before every connect:
--   coop.client.options = { convenience = { repel, heal, pc, candies }, cheats = { rare_candies, money, flee }, free_mode }
-- `cheats` is non-empty only after the portal's typed confirmation and accepted warning, so a non-empty table is that
-- confirmation: it is what lets this module flag the save. Pure: lib/coop.lua applies the plan (Coop:_options_tick).
local cheats = require("lib.cheats")

local M = {}
M.MONEY = 999999 -- the cheat "money" setting sets this much (the game's own cap)

-- portal key -> rules.lua key
M.CONVENIENCE = { repel = "conv_repel", heal = "conv_heal", pc = "conv_pc", candies = "conv_candies" }
M.CHEATS = { rare_candies = "cheat_candies", flee = "cheat_flee" }

local function flag(t, k) return type(t) == "table" and t[k] == true end

--- Turns the portal's options table into this client's rules.
---@param opts table? the portal's table (anything else is ignored)
---@return table plan { rules = { rules.lua key = boolean } for every setting the portal can send, confirmed = the portal sent cheats (typed confirmation done), cheat = some cheat is on (the save must be flagged before it is applied), money = the money cheat is on, key = a string that changes when the plan changes }
function M.plan(opts)
  opts = type(opts) == "table" and opts or {}
  local confirmed = type(opts.cheats) == "table" and next(opts.cheats) ~= nil
  local p = { rules = {}, confirmed = confirmed, cheat = false, money = false }
  for k, rk in pairs(M.CONVENIENCE) do p.rules[rk] = flag(opts.convenience, k) end
  for k, rk in pairs(M.CHEATS) do
    p.rules[rk] = confirmed and flag(opts.cheats, k)
    p.cheat = p.cheat or p.rules[rk]
  end
  p.money = confirmed and flag(opts.cheats, "money")
  p.cheat = p.cheat or p.money
  p.rules.free_mode = flag(opts, "free_mode")
  local keys = {}
  for rk, v in pairs(p.rules) do keys[#keys + 1] = rk .. "=" .. tostring(v) end
  table.sort(keys)
  p.key = table.concat(keys, ",") .. ",money=" .. tostring(p.money)
  return p
end

--- Applies a plan through the client's own calls (`set_rule`, `enable_cheat_mode`, `cheat_money`).
---@param client table the coop client
---@param p table plan from `M.plan`
---@return string[] failed one message per call that failed
function M.apply(client, p)
  local failed = {}
  if p.cheat then
    local ok, why = client:enable_cheat_mode(cheats.CONFIRM, true) -- the portal already asked for it
    if not ok then failed[#failed + 1] = "cheat mode: " .. tostring(why) end
  end
  for rk, v in pairs(p.rules) do
    local ok, why = client:set_rule(rk, v)
    if not ok then failed[#failed + 1] = rk .. ": " .. tostring(why) end
  end
  if p.money then
    local ok, why = client:cheat_money(M.MONEY)
    if not ok then failed[#failed + 1] = "money: " .. tostring(why) end
  end
  return failed
end

return M
