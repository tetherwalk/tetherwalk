-- SPDX-License-Identifier: GPL-3.0-or-later

-- Game addresses by pret name, from the active ROM's own data (data/names.lua, written by tools/port-syms.mjs and routed per ROM by
-- lib/romselect.lua). Written as a call of the module's function: a variable or table (gMapGroups), a function WITH its Thumb bit
-- as a callback is stored (CB2_Overworld), a halfword site spelled Name+0xOFF (the tool re-verified the original halfword in this
-- ROM), a static shared by several symbols spelled Name#N (the N-th in pret's symbol file). A name that is not in the data is an
-- error, never a guess: write the name, run `node tools/port-syms.mjs --index <pokeemerald.sym>`, then regenerate the ROM's data
--. A name the ROM's data lists as false has no counterpart on that game yet (tools/gen-tables.mjs
-- writes the reason): the call returns false and the module that asked turns that feature off on this game.
local names = require("data.names")

return function(name)
  local v = names[name]
  if v == nil then error("lib/names: no address for " .. tostring(name) .. " in this ROM's data/names.lua", 2) end
  return v
end
