-- SPDX-License-Identifier: GPL-3.0-or-later

local json = require("lib.json")
local T = {}

function T.roundtrip()
  local v = { t = "pos", x = 5, y = -3, f = { { 1, 0 }, { 2, 1 } }, ok = true, s = 'a"b\\c\n\t\u{f1}' }
  local back = assert(json.decode(json.encode(v)))
  assert(back.t == "pos" and back.x == 5 and back.y == -3 and back.ok == true and back.s == v.s)
  assert(back.f[2][1] == 2 and math.type(back.x) == "integer")
end

function T.deterministic_keys() assert(json.encode({ b = 1, a = 2 }) == '{"a":2,"b":1}') end

function T.escapes()
  assert(json.decode('"\\u00fc\\n"') == "ü\n")
  assert(json.encode("\1") == '"\\u0001"')
end

function T.invalid()
  for _, s in ipairs({ "", "{", '{"a":}', "[1,]x", '{"a":1} x', '"abc', "nul", "{1:2}", string.rep("[", 40) .. string.rep("]", 40) }) do
    local v, err = json.decode(s)
    assert(v == nil and err, "should have failed: " .. s)
  end
end

function T.empty() assert(json.encode({}) == "[]" and #json.decode("[]") == 0) end

-- A number too large for a double would decode as infinity, which encode refuses: it is refused on the way in.
function T.a_number_beyond_a_double_is_refused()
  for _, bad in ipairs({ '{"why":1e999}', "-1e999", "[1e999]" }) do assert(json.decode(bad) == nil, bad) end
end

return T
