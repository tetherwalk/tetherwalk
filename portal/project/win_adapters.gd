# SPDX-License-Identifier: GPL-3.0-or-later
extends RefCounted
## The names of Windows' network adapters. Godot asks Windows to leave the friendly name out (GAA_FLAG_SKIP_FRIENDLY_NAME in
## drivers/windows/ip_windows.cpp), so an adapter may arrive as its GUID alone. Both names are in the registry, read without admin
## and without a window: the connection's name (what Network Connections shows, the user may change it) and the driver's description
## (the program's own, kept through a rename). Portal.lan_networks_of fills them in; its name rules read both.

const NET := "{4D36E972-E325-11CE-BFC1-08002BE10318}" # Microsoft's device setup class "Net"
const KEYS: Array[String] = ["HKLM\\SYSTEM\\CurrentControlSet\\Control\\Network\\" + NET, # <GUID>\Connection: Name
	"HKLM\\SYSTEM\\CurrentControlSet\\Control\\Class\\" + NET] # NNNN: NetCfgInstanceId, DriverDesc
## Longest the caller waits for the registry (it takes a fraction of this); a slower read is picked up by a later call
const WAIT_MS := 1500

static var os_name := OS.get_name() # the check makes these two up
static var reader := Callable() # () -> the text of the two queries; empty = reg.exe
static var _names := {} # lower-case GUID -> {friendly, description}; an empty entry: asked, and the registry has no name
static var _thread: Thread
static var _asked: Array[String] = []


## `ifaces` (IP.get_local_interfaces' shape) with `friendly` filled where it came empty and `description` added. As given on any
## other system, and when the registry cannot be read: the caller then goes by the address ranges alone.
static func fill(ifaces: Array) -> Array:
	if os_name != "Windows":
		return ifaces
	var unknown: Array[String] = []
	for iface: Dictionary in ifaces:
		var guid := _guid(iface)
		if guid != "" and not _names.has(guid):
			unknown.append(guid)
	if _thread == null and not unknown.is_empty():
		_asked = unknown
		_thread = Thread.new()
		_thread.start(reader if reader.is_valid() else _query)
	if _thread != null:
		var until := Time.get_ticks_msec() + WAIT_MS
		while _thread.is_alive() and Time.get_ticks_msec() < until:
			OS.delay_msec(10)
		if not _thread.is_alive():
			_keep(parse(str(_thread.wait_to_finish())), _asked)
			_thread = null
	return ifaces.map(func(i: Dictionary) -> Dictionary:
		var known: Dictionary = _names.get(_guid(i), {})
		if known.is_empty():
			return i
		var out := i.duplicate()
		if str(i.get("friendly", "")) in ["", str(i.get("name", ""))]:
			out["friendly"] = known.get("friendly", "")
		out["description"] = known.get("description", "")
		return out)


## The adapter's GUID when `name` is one and the friendly name is missing, else ""
static func _guid(iface: Dictionary) -> String:
	var name := str(iface.get("name", ""))
	return name.to_lower() if name.begins_with("{") and str(iface.get("friendly", "")) in ["", name] else ""


## A failed read (nothing parsed) is not kept: the next call asks again
static func _keep(found: Dictionary, asked: Array[String]) -> void:
	if found.is_empty():
		return
	for guid in asked:
		_names[guid] = {}
	_names.merge(found, true)


## Runs on the thread. reg.exe by its full path; its exit code is not read: one subkey of the class is closed to a normal user, so a
## query that printed every other adapter still ends non-zero.
static func _query() -> String:
	var reg := OS.get_environment("SystemRoot").path_join("System32/reg.exe")
	var text := ""
	for key in KEYS:
		var out: Array = []
		OS.execute(reg, ["query", key, "/s"], out)
		if not out.is_empty():
			text += str(out[0]) + "\n"
	return text


## The text of `reg query <key> /s` for one or both keys -> {lower-case GUID: {friendly, description}}
static func parse(text: String) -> Dictionary:
	var connection := RegEx.create_from_string("(?i)\\\\Control\\\\Network\\\\[^\\\\]+\\\\([{][0-9a-f-]+[}])\\\\Connection$")
	var device := RegEx.create_from_string("(?i)\\\\Control\\\\Class\\\\[^\\\\]+\\\\[0-9]{4}$")
	var value := RegEx.create_from_string("^ +(Name|NetCfgInstanceId|DriverDesc) +REG_SZ +(.*)$")
	var out := {}
	var guid := "" # of the Connection key being read
	var card := {} # the values of the NNNN key being read; null outside one
	var cards: Array = []
	for line in text.split("\n"):
		line = line.strip_edges(false, true)
		if line.begins_with("HKEY_"):
			var at := connection.search(line)
			guid = at.get_string(1).to_lower() if at != null else ""
			card = {}
			if device.search(line) != null:
				cards.append(card)
			continue
		var found := value.search(line)
		if found == null:
			continue
		if guid != "" and found.get_string(1) == "Name":
			out.get_or_add(guid, {})["friendly"] = found.get_string(2)
		elif found.get_string(1) != "Name":
			card[found.get_string(1)] = found.get_string(2)
	for c: Dictionary in cards:
		if c.has("NetCfgInstanceId") and c.has("DriverDesc"):
			out.get_or_add(str(c.NetCfgInstanceId).to_lower(), {})["description"] = c.DriverDesc
	return out
