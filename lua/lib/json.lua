-- SPDX-License-Identifier: GPL-3.0-or-later

-- Minimal JSON (enough for the protocol in docs/protocol.md). Pure Lua, no dependencies.
-- An array is a table with #t > 0 (or empty); anything else is encoded as an object with sorted keys.
local M = {}

local ESC = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function enc_string(s)
  return '"' .. s:gsub('[%c"\\]', function(c) return ESC[c] or string.format("\\u%04x", c:byte()) end) .. '"'
end

local function enc(v, out, depth)
  if depth > 32 then error("json: too deep") end
  local t = type(v)
  if t == "string" then
    out[#out + 1] = enc_string(v)
  elseif t == "number" then
    if v ~= v or v == math.huge or v == -math.huge then error("json: invalid number") end
    out[#out + 1] = math.type(v) == "integer" and string.format("%d", v) or string.format("%.14g", v)
  elseif t == "boolean" then
    out[#out + 1] = tostring(v)
  elseif t == "table" then
    if #v > 0 or next(v) == nil then
      out[#out + 1] = "["
      for i = 1, #v do
        if i > 1 then out[#out + 1] = "," end
        enc(v[i], out, depth + 1)
      end
      out[#out + 1] = "]"
    else
      local keys = {}
      for k in pairs(v) do
        if type(k) ~= "string" then error("json: invalid key") end
        keys[#keys + 1] = k
      end
      table.sort(keys)
      out[#out + 1] = "{"
      for i, k in ipairs(keys) do
        if i > 1 then out[#out + 1] = "," end
        out[#out + 1] = enc_string(k) .. ":"
        enc(v[k], out, depth + 1)
      end
      out[#out + 1] = "}"
    end
  else
    error("json: unsupported type " .. t)
  end
end

--- Encodes a Lua value (nil excluded) as JSON; errors on an unsupported type or on nesting deeper than 32.
---@param v any
---@return string
function M.encode(v)
  local out = {}
  enc(v, out, 0)
  return table.concat(out)
end

local function skip(s, i) return s:find("[^ \t\r\n]", i) or #s + 1 end

local dec

local function dec_string(s, i)
  local out, j = {}, i + 1
  while true do
    local k = s:find('["\\]', j)
    if not k then error("json: unterminated string") end
    out[#out + 1] = s:sub(j, k - 1)
    if s:sub(k, k) == '"' then return table.concat(out), k + 1 end
    local c = s:sub(k + 1, k + 1)
    if c == "u" then
      local hex = s:match("^%x%x%x%x", k + 2)
      if not hex then error("json: invalid \\u") end
      out[#out + 1] = utf8.char(tonumber(hex, 16))
      j = k + 6
    else
      local map = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
      if not map[c] then error("json: invalid escape") end
      out[#out + 1] = map[c]
      j = k + 2
    end
  end
end

function dec(s, i, depth)
  if depth > 32 then error("json: too deep") end
  i = skip(s, i)
  local c = s:sub(i, i)
  if c == "{" then
    local obj = {}
    i = skip(s, i + 1)
    if s:sub(i, i) == "}" then return obj, i + 1 end
    while true do
      i = skip(s, i)
      if s:sub(i, i) ~= '"' then error("json: expected a key") end
      local k
      k, i = dec_string(s, i)
      i = skip(s, i)
      if s:sub(i, i) ~= ":" then error("json: expected ':'") end
      obj[k], i = dec(s, i + 1, depth + 1)
      i = skip(s, i)
      local d = s:sub(i, i)
      if d == "}" then return obj, i + 1 end
      if d ~= "," then error("json: expected ',' or '}'") end
      i = i + 1
    end
  elseif c == "[" then
    local arr = {}
    i = skip(s, i + 1)
    if s:sub(i, i) == "]" then return arr, i + 1 end
    while true do
      arr[#arr + 1], i = dec(s, i, depth + 1)
      i = skip(s, i)
      local d = s:sub(i, i)
      if d == "]" then return arr, i + 1 end
      if d ~= "," then error("json: expected ',' or ']'") end
      i = i + 1
    end
  elseif c == '"' then
    return dec_string(s, i)
  elseif s:sub(i, i + 3) == "true" then
    return true, i + 4
  elseif s:sub(i, i + 4) == "false" then
    return false, i + 5
  elseif s:sub(i, i + 3) == "null" then
    return nil, i + 4
  else
    local num = s:match("^-?%d+%.?%d*[eE]?[+-]?%d*", i)
    local v = num and tonumber(num)
    if not v or v == math.huge or v == -math.huge then error("json: invalid value") end -- encode refuses infinity too
    return v, i + #num
  end
end

--- Decodes a JSON text: the value, or nil and a message if the text is not valid JSON (trailing text included).
---@param s string
---@return any? value
---@return string? err
function M.decode(s)
  local ok, v, i = pcall(dec, s, 1, 0)
  if not ok then return nil, tostring(v) end
  if skip(s, i) <= #s then return nil, "json: trailing text" end
  return v
end

return M
