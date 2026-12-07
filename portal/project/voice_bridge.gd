# SPDX-License-Identifier: GPL-3.0-or-later

## How the voice chat reaches the relay in the real portal. The room's TCP line belongs to the game's Lua client; this file
## holds the two small Lua pieces that borrow it, without a change to lua/: the client's `_handle` is wrapped so that the relay's `voice`,
## `voice_peer` and `vc` messages (and the `no_voice` refusal) come back to Godot as a debug line, and `_vsend` writes one JSON line straight to
## the socket (not through Coop:send, so a trio room's addressing rules never rewrite a voice message). Installed once per Lua client.
extends RefCounted

const Portal := preload("res://portal.gd")

const LINE_PREFIX := "@@coop-debug vc "

const INSTALL_LUA := """
local c = coop and coop.client
if c and not c._vbridge then
  c._vbridge = true
  local json = require("lib.json")
  local orig = c._handle
  c._handle = function(self, msg)
    local t = type(msg) == "table" and msg.t or nil
    if t == "voice" or t == "voice_peer" or t == "vc" then
      self.env.log("vc " .. json.encode(msg))
      return
    end
    if t == "error" and msg.code == "no_voice" then
      self.env.log("vc " .. json.encode(msg))
    end
    return orig(self, msg)
  end
  c._vsend = function(self, text)
    if not self.sock then return false end
    self.outq = self.outq .. text .. "\\n"
    return self:_flush()
  end
end
"""


static func install(core: Object) -> void:
	if core != null:
		core.run_lua(INSTALL_LUA)


## A line the core logged: the relay's voice message it carries, or {} when it is any other line
static func parse(raw: String) -> Dictionary:
	var i := raw.find(LINE_PREFIX)
	if i < 0:
		return {}
	var v: Variant = JSON.parse_string(raw.substr(i + LINE_PREFIX.length()).strip_edges())
	return v if v is Dictionary else {}


## The Callable VoiceChat.send_line gets: the message goes out on the Lua client's line
static func sender(core_of: Callable) -> Callable:
	return func(msg: Dictionary) -> void:
		var core: Object = core_of.call()
		if core != null:
			core.run_lua("coop.client:_vsend(%s)" % Portal.to_lua(JSON.stringify(msg)))
