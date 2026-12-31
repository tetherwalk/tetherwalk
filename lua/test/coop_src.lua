-- SPDX-License-Identifier: GPL-3.0-or-later

-- The source text of the coop client, which is spread over lib/coop.lua and lib/coop/*.lua. Tests that scan the source
-- (notice keys, event codes, message tables) read it through here so they follow the code when it moves between modules.
local M = {}

M.FILES = { "coop", "coop/common", "coop/wire", "coop/net", "coop/outbox", "coop/messages", "coop/pair_battle", "coop/cage", "coop/own", "coop/rules",
  "coop/starters", "coop/save", "coop/checkpoint", "coop/pairproof", "coop/pairback", "coop/extras", "coop/langs", "coop/frame", "coop/ghost", "coop/lockstep", "coop/pick",
  "coop/leash", "coop/puzzle", "coop/doors", "coop/ui", "coop/ticks" }

-- `read(name)` returns the text of lib/<name>.lua (the caller knows where lib/ is relative to its working folder).
function M.text(read)
  local parts = {}
  for _, name in ipairs(M.FILES) do parts[#parts + 1] = read(name) end
  return table.concat(parts, "\n")
end

return M
