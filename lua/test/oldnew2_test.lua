-- SPDX-License-Identifier: GPL-3.0-or-later

-- The cases of oldnew_test.lua with 0.1.0-alpha.2 as the older version
local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
return assert(loadfile(here .. "/oldnew_test.lua"))("alpha2")
