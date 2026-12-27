-- SPDX-License-Identifier: GPL-3.0-or-later

-- SHA-256 (FIPS 180-4) and HMAC (RFC 2104) in plain Lua 5.4: neither mGBA's Lua nor the portal's has one. Used for the proof of a
-- saved pair (lib/coop/pairproof.lua): a few short texts per connection, never per frame.
local M = {}

-- the fractional parts of the cube roots of the first 64 primes, and of the square roots of the first 8
local K = {
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}
local START = { 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 }

local function ror(x, n) return ((x >> n) | (x << (32 - n))) & 0xFFFFFFFF end

--- SHA-256 of a byte string, as 32 raw bytes.
---@param s string
---@return string
function M.raw(s)
  local h = { table.unpack(START) }
  local text = s .. "\128" .. ("\0"):rep((55 - #s) % 64) .. string.pack(">I8", #s * 8)
  local w = {}
  for at = 1, #text, 64 do
    for i = 1, 16 do w[i] = string.unpack(">I4", text, at + (i - 1) * 4) end
    for i = 17, 64 do
      local a, b = w[i - 15], w[i - 2]
      w[i] = (w[i - 16] + (ror(a, 7) ~ ror(a, 18) ~ (a >> 3)) + w[i - 7] + (ror(b, 17) ~ ror(b, 19) ~ (b >> 10))) & 0xFFFFFFFF
    end
    local a, b, c, d, e, f, g, x = table.unpack(h)
    for i = 1, 64 do
      local t1 = x + (ror(e, 6) ~ ror(e, 11) ~ ror(e, 25)) + ((e & f) ~ (~e & g & 0xFFFFFFFF)) + K[i] + w[i]
      local t2 = (ror(a, 2) ~ ror(a, 13) ~ ror(a, 22)) + ((a & b) ~ (a & c) ~ (b & c))
      x, g, f, e, d, c, b, a = g, f, e, (d + t1) & 0xFFFFFFFF, c, b, a, (t1 + t2) & 0xFFFFFFFF
    end
    local v = { a, b, c, d, e, f, g, x }
    for i = 1, 8 do h[i] = (h[i] + v[i]) & 0xFFFFFFFF end
  end
  return string.pack(">I4I4I4I4I4I4I4I4", table.unpack(h))
end

local function hex(s) return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end

--- SHA-256 of a byte string, as 64 lowercase hex digits.
---@param s string
---@return string
function M.hex(s) return hex(M.raw(s)) end

--- HMAC-SHA-256 of `text` under `key` (both byte strings), as 64 lowercase hex digits.
---@param key string
---@param text string
---@return string
function M.hmac(key, text)
  if #key > 64 then key = M.raw(key) end
  key = key .. ("\0"):rep(64 - #key)
  local function pad(x) return (key:gsub(".", function(c) return string.char(c:byte() ~ x) end)) end
  return hex(M.raw(pad(0x5C) .. M.raw(pad(0x36) .. text)))
end

return M
