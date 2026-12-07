-- SPDX-License-Identifier: GPL-3.0-or-later

-- Protocol framing: one JSON message per line (docs/protocol.md). Pure logic, tested outside mGBA.
local json = require("lib.json")

local M = {}
M.MAX_LINE = 65536

--- One protocol message as a line of JSON ending in a newline.
---@param msg table
---@return string
function M.encode(msg)
  return json.encode(msg) .. "\n"
end

-- Accumulates the chunks that arrive over the socket and returns the complete messages.
local Framer = {}
Framer.__index = Framer

--- Creates a line framer.
---@param max_line? integer longest accepted line (default M.MAX_LINE)
---@return table
function M.new(max_line)
  return setmetatable({ buf = "", max = max_line or M.MAX_LINE, skipping = false, bad = 0 }, Framer)
end

--- push(chunk) -> list of messages (tables). Invalid or overlong lines are discarded and counted in self.bad.
---@param chunk string
---@return table[] messages
function Framer:push(chunk)
  local msgs = {}
  self.buf = self.buf .. chunk
  while true do
    local nl = self.buf:find("\n", 1, true)
    if not nl then
      if #self.buf > self.max then self.buf, self.skipping = "", true; self.bad = self.bad + 1 end
      break
    end
    local line = self.buf:sub(1, nl - 1)
    self.buf = self.buf:sub(nl + 1)
    if self.skipping then
      self.skipping = false -- the rest of an overlong line
    elseif #line > self.max then
      self.bad = self.bad + 1
    elseif line:find("%S") then
      local v = json.decode(line)
      if type(v) == "table" and type(v.t) == "string" then msgs[#msgs + 1] = v else self.bad = self.bad + 1 end
    end
  end
  return msgs
end

return M
