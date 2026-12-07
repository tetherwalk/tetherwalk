-- SPDX-License-Identifier: GPL-3.0-or-later

-- Lib/rom.lua's bounds per record. Every 16 MiB ROM keeps 0x09000000 / 0x08FF0000 and its art up to the top block.
local rom = require("lib.rom")
local T = {}

local function ex(dir) return dofile(assert(package.searchpath("data." .. dir .. "expected", package.path))) end

function T.vanilla_keeps_the_16_mib_bounds()
  for _, dir in ipairs({ "", "bpes.", "bpre.", "bpre1.", "bpge.", "bpge1.", "bpgi.", "bpgd.", "bpgf.", "bpgs.", "bprs.", "bprf.", "bprd.",
    "bpri." }) do
    local b = rom.bounds(ex(dir))
    assert(b.END == 0x09000000 and b.TOP == 0x08FF0000 and b.ART_END == b.TOP, dir .. ": 16 MiB bounds")
  end
end

function T.active_game_fields_are_its_bounds()
  local b = rom.bounds(require("data.expected"))
  for k, v in pairs(b) do assert(rom[k] == v, k) end
end

return T
