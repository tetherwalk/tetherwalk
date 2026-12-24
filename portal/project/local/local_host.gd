# SPDX-License-Identifier: GPL-3.0-or-later

# Hosting side of the Local game screen: opening the phone's hotspot (Android) or the relay on the current network (elsewhere), and
# showing the join QR, the network name, the password and the room code. Created by local_game.gd, which keeps the state and the
# plugin signal handlers and delegates here.
extends RefCounted

const CrashLog := preload("res://crash_log.gd")
const InviteLink := preload("res://invite_link.gd")
const JoinGame := preload("res://join_game.gd")
const Lang := preload("res://lang.gd")
const Notices := preload("res://notices.gd")
const Portal := preload("res://portal.gd")
const QR := preload("res://qr.gd")
const UI := preload("res://ui.gd")
const UIScale := preload("res://ui_scale.gd")
const UITheme := preload("res://ui_theme.gd")

var scr # the screen this helper works for

var _net := "" # the network on screen and in the QR: "" = the same Wi-Fi (or hotspot), else a virtual network's name
var opening := false # the phone's Wi-Fi was asked for and Android has not answered yet
var _hot: Array = [] # [ssid, password] of the hotspot this screen opened, [] = none
var ifaces := Callable() # the checks' made-up interfaces; empty = this device's
var _start: Button # Start the game on the host's page, and the first of the steps under it: _place_start moves the one before the other
var _sides: BoxContainer # the QR and, under or beside it, the code, the words and Start the game
var _choice: VBoxContainer # "Your partner is on:", the networks and, on a virtual one, the address (several networks only)
var _first_step: Control

const SHORT_VIEW := 480.0 # units of height under which the view is short: a phone lying down


func _init(screen) -> void:
	scr = screen
	scr.resized.connect(_place_start) # the phone turned over while hosting
	scr.resized.connect(_turn_sides)


# What the host can be reached on: [{name, addresses}]. A phone that can open a hotspot always offers "the same Wi-Fi".
func _networks() -> Array:
	var out: Array = Portal.lan_networks_of(ifaces.call() if ifaces.is_valid() else IP.get_local_interfaces())
	if scr.hotspot != null and not out.is_empty() and out[0].name != "":
		out.push_front({"name": "", "addresses": PackedStringArray()})
	return out


# The network remembered from the last game, the same Wi-Fi when that one is not there now
func _remembered(nets: Array) -> String:
	var cfg := ConfigFile.new()
	cfg.load(scr.net_file)
	var want := str(cfg.get_value("local", "network", ""))
	if nets.any(func(n: Dictionary) -> bool: return n.name == want):
		return want
	return str(nets[0].name) if not nets.is_empty() else ""


# The player picks the network: the QR, the addresses and the room menu's server change together
func choose_network(name: String) -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("local", "network", name)
	cfg.save(scr.net_file)
	_net = name
	if name == "" and scr.hotspot != null and _hot.is_empty():
		opening = true
		scr.set_status(Lang.t("Opening this phone's Wi-Fi... (allow the permission if asked)"))
		scr.hotspot.start()
		return
	_present()


func _create_on_phone() -> void:
	var nets := _networks()
	_hot = []
	if not nets.is_empty() and _remembered(nets) != "": # a virtual network needs no hotspot: opening one could drop the Wi-Fi under it
		_host_here()
		return
	scr.set_status(Lang.t("Opening this phone's Wi-Fi... (allow the permission if asked)"))
	CrashLog.note("local game", "create a local game")
	opening = true
	scr.hotspot.start()


func _on_hotspot_failed(why: String) -> void:
	opening = false
	var code := Notices.reason_code(why)
	CrashLog.note("local game", "the hotspot did not start: %s %s" % [code, Notices.reason_raw(why)])
	scr.set_status("")
	Notices.open("D23", scr, {"code": code, "details": Notices.reason_raw(why), "hide": [] if _can_open_settings() else ["settings"]}, {
		"retry": scr._create_on_phone, "settings": _to_settings.bind("app"), "cancel": _give_up})


# New game's host page holds nothing when hosting did not start: it closes, never an empty page. A page a link covered waits (uncover_pages)
func _give_up() -> void:
	if scr.host_only and scr.visible and not scr.hosting():
		scr._back()


func _to_settings(page: String) -> void:
	scr._open_settings(page)
	_give_up()


func _on_hotspot_stopped() -> void:
	CrashLog.note("local game", "the hotspot stopped")
	opening = false
	_hot = []
	if _net != "": # the game is served over the virtual network
		return
	scr.set_status("")
	_end_hosting() # the code on screen is no good any more
	Notices.open("D24", scr, {}, {"again": scr._create_on_phone, "cancel": _give_up})


# Android's settings, for the dialogs that send the player there: only where the plugin can open them
func _can_open_settings() -> bool:
	return scr.hotspot != null and scr.hotspot.has_method("open_settings")


func _open_settings(page: String) -> void:
	if _can_open_settings():
		scr.hotspot.open_settings(page)


# The hosting side goes back to its first state: the code and Start the game go, the phone's Wi-Fi closes
func _end_hosting() -> void:
	_hot = []
	_net = ""
	for c in scr.host_box.get_children():
		scr.host_box.remove_child(c)
		c.queue_free()
	if scr.hotspot and scr.hotspot.has_method("stop"):
		scr.hotspot.stop()
	scr.set_status("")
	scr._set_primary()


# The check's way in to the hotspot's answer, without the Android plugin
func _on_hotspot_started_for_check(ssid: String, password: String) -> void:
	scr._on_hotspot_started(ssid, password)


func _on_hotspot_started(ssid: String, password: String) -> void:
	opening = false
	if scr.start_relay.call() != "":
		scr.set_status("")
		Notices.open("D3", scr, {"port": Portal.LOCAL_PORT}, {"retry": func(): scr._on_hotspot_started(ssid, password), "cancel": _give_up})
		return
	_hot = [ssid, password]
	_net = _remembered(_networks())
	_present()


func _host_here() -> void:
	if scr.start_relay.call() != "":
		Notices.open("D3", scr, {"port": Portal.LOCAL_PORT}, {"retry": scr._host_here, "cancel": _give_up})
		return
	var nets := _networks()
	if nets.is_empty():
		Notices.open("D25", scr, {"hide": [] if _can_open_settings() else ["settings"]}, {"settings": _to_settings.bind("wifi"), "retry": scr._host_here, "cancel": _give_up})
		return
	_net = _remembered(nets)
	_present()


# The host's page for the chosen network. With a single network nothing differs from a plain Local game.
func _present() -> void:
	var nets := _networks()
	var addrs: PackedStringArray = []
	for n in nets:
		if n.name == _net:
			addrs = n.addresses
	var hot := _net == "" and not _hot.is_empty()
	var ssid: String = _hot[0] if hot else ""
	var password: String = _hot[1] if hot else ""
	var servers: PackedStringArray = []
	for a in addrs:
		servers.append("%s:%d" % [a, Portal.own_port])
	var server: String = servers[0] if servers.size() else "?"
	scr.set_status("")
	scr.on_local.call({"ssid": ssid, "password": password, "server": server})
	if scr.host_only:
		scr._show_room_host(ssid, password, server)
	elif hot:
		scr._show_host(QR.image(QR.wifi_text(ssid, password), 6), scr.hotspot_lines(ssid, password, addrs))
	else:
		scr._show_host(null, [
			Lang.t("Hosting on this network, at the address %s") % " / ".join(servers),
			Lang.t("Tap Start the game. Your room code appears on the game screen: the other player types it in Join with a code."),
		])
	if nets.size() > 1 or _net != "": # a virtual network alone too: its address is what a computer far away needs
		_add_choice(nets)
	_place_start()


# Under the QR and above the steps; on a short view above everything on the page, or the QR alone pushes it off the screen
func _place_start() -> void:
	if not is_instance_valid(_start) or not is_instance_valid(_first_step) or _start.get_parent() != scr.host_box or not scr.is_inside_tree():
		return
	var at := _first_step.get_index()
	if scr.get_viewport_rect().size.y < SHORT_VIEW:
		at = 0
	elif _start.get_index() < at:
		at -= 1
	scr.host_box.move_child(_start, at)


# "Same Wi-Fi" or "Virtual network (name)", above the QR; on a virtual network the address is written out, to be read to the partner
func _add_choice(nets: Array) -> void:
	var row := HFlowContainer.new()
	row.name = "host_networks"
	row.alignment = FlowContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("h_separation", 12)
	row.add_theme_constant_override("v_separation", 12)
	var group := ButtonGroup.new()
	var address := ""
	for n in nets:
		var name: String = n.name
		var b := UI.button(Lang.t("Same Wi-Fi") if name == "" else Lang.t("Virtual network (%s)") % name, func(): pass)
		UI.choice_toggle(b)
		b.button_group = group
		b.button_pressed = name == _net
		b.pressed.connect(func():
			if name != _net:
				choose_network(name))
		row.add_child(b)
		UI.on_class(b, func(cls: Dictionary): # on an upright phone the caption wraps: in Russian it was wider than the screen and pushed the card out
			var compact: bool = cls.width == UIScale.COMPACT
			b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if compact else TextServer.AUTOWRAP_OFF
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL if compact else Control.SIZE_FILL
			b.custom_minimum_size.x = 0.0
			if compact:
				UI.keep_words_whole(b)
				b.custom_minimum_size.x += UITheme.tick(true).get_width() + b.get_theme_constant("h_separation"))
		if name == _net and name != "":
			address = "%s:%d" % [n.addresses[0], Portal.own_port]
	_choice = VBoxContainer.new()
	_choice.name = "host_choice"
	_choice.add_theme_constant_override("separation", 12)
	var label = scr._label(Lang.t("Your partner is on:"), "DimLabel")
	label.name = "host_networks_label"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_choice.add_child(label)
	_choice.add_child(row)
	if address != "":
		var how = scr._label(Lang.t("From another home, on the same virtual network: your partner taps Join with a code, Playing from another home?, and types this address and the code: %s") % address, "DimLabel")
		how.name = "host_address"
		how.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_choice.add_child(how)
		var link := InviteLink.make_far(address, scr.room_code, str(scr.host_info.get("game", ""))) if scr.host_only else ""
		if link != "": # one thing to send: the address and the code together; the partner pastes it in the code box
			var copy = scr._button(Lang.t("Copy address and code"), func(): DisplayServer.clipboard_set(link))
			copy.name = "host_copy"
			_choice.add_child(copy)
		# 0.1.0-alpha.1 has neither the address box nor the link: it only says that no game has that code
		var older = scr._label(Lang.t("If your partner does not see “Playing from another home?”, their app is an older version: update it first."), "DimLabel")
		older.name = "host_older_partner"
		older.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_choice.add_child(older)
	scr.host_box.add_child(_choice)
	scr.host_box.move_child(_choice, 0)
	_turn_sides()


func _show_host(qr: Image, lines: Array) -> void:
	for c in scr.host_box.get_children():
		scr.host_box.remove_child(c)
		c.queue_free()
	if qr:
		var tex := TextureRect.new()
		tex.texture = ImageTexture.create_from_image(qr)
		tex.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		tex.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		scr.host_box.add_child(tex)
	_start = scr._button(Lang.t("Start the game"), scr._start_hosted) # above the steps: under them it was off a phone's screen
	_start.set_meta("starts_game", true)
	scr.host_box.add_child(_start)
	_first_step = null
	for l in lines:
		var step = scr._label(l, "DimLabel")
		scr.host_box.add_child(step)
		if _first_step == null:
			_first_step = step
	scr._set_primary()


# The text the join QR holds for this host: Wi-Fi when there is one, the relay, the room, the game and the host's name (qr.gd join_text).
func join_info(ssid: String, password: String, server: String) -> Dictionary:
	return {"ssid": ssid, "password": password, "server": server, "room": scr.room_code, "key": str(scr.room_key_of.call(scr.room_code)) if scr.room_key_of.is_valid() else "", "pair": str(scr.host_info.get("pair", "")), "game": str(scr.host_info.get("game", "")),
		"name": str(scr.host_info.get("name", "")), "gname": str(scr.host_info.get("gname", ""))}


# New game's host screen: the room is made first (so the code on screen is real), then the big QR, the code under it and the wait.
func _show_room_host(ssid: String, password: String, server: String) -> void:
	if scr.room_code == "" or scr._started: # a change of network keeps the room, and so its code
		scr._free_room()
		scr.room_code = str(scr.reserve_room.call()) if scr.reserve_room.is_valid() else ""
	if scr.room_code == "":
		scr.set_status(Lang.t("Could not make a room on this device. Go back and try again."))
		return
	for c in scr.host_box.get_children():
		scr.host_box.remove_child(c)
		c.queue_free()
	scr.host_box.alignment = BoxContainer.ALIGNMENT_BEGIN
	var tex := TextureRect.new()
	tex.name = "host_qr"
	tex.texture = ImageTexture.create_from_image(QR.image(QR.join_text(scr.join_info(ssid, password, server)), 5))
	tex.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	tex.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	tex.size_flags_vertical = Control.SIZE_SHRINK_BEGIN # beside a taller column it stays at the top, whole on the first screen
	_sides = BoxContainer.new()
	_sides.name = "host_sides"
	_sides.add_theme_constant_override("separation", 12)
	_sides.add_child(tex)
	var words := VBoxContainer.new()
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.add_theme_constant_override("separation", 12)
	_sides.add_child(words)
	scr.host_box.add_child(_sides)
	_turn_sides()
	var code = UI.label(scr.room_code, "TitleLabel", false)
	code.name = "host_code"
	code.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	words.add_child(code)
	var wait = scr._label(JoinGame.waiting_text(str(scr.continue_plan.get("partner", ""))))
	wait.name = "host_waiting"
	wait.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	words.add_child(wait)
	# a typed code alone cannot find a phone's hotspot, nor a host on a virtual network (its address goes with it, above): only the QR carries all
	var fresh: String = Lang.t("Your partner taps Join with a code, then Scan the QR.")
	if ssid == "": # a computer has no camera button: on a virtual network it goes by the address and code, above
		fresh = Lang.t("Your partner scans the code, or types it in Join with a code.") if _net == "" else Lang.t("On a phone or tablet, your partner can also choose Join with a code, then Scan the QR.")
	var how = scr._label(fresh if scr.continue_plan.is_empty() else
		Lang.t("On the same home Wi-Fi your partner's device finds this game by itself. On a hotspot they scan this code."), "DimLabel")
	how.name = "host_how"
	how.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	words.add_child(how)
	var start = scr._button(Lang.t("Start the game"), scr._start_hosted)
	start.name = "host_start"
	start.set_meta("starts_game", true)
	words.add_child(start)
	if ssid != "": # under the button: on a phone lying down there is no room for these above it
		for text in [Lang.t("Wi-Fi: %s · password: %s") % [ssid, password], Lang.t("No camera? They join this Wi-Fi first, then type the code.")]:
			var line = scr._label(text, "DimLabel")
			line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			words.add_child(line)
	scr._set_primary()


# On a short view (a phone lying down) the code and Start the game stand beside the QR: under it they were off the screen. The choice of
# network goes under Start the game there: above the QR it pushed the QR's last rows off the screen, and a cut QR cannot be scanned.
func _turn_sides() -> void:
	if not is_instance_valid(_sides) or _sides.get_parent() != scr.host_box or not scr.is_inside_tree():
		return
	_sides.vertical = scr.get_viewport_rect().size.y >= SHORT_VIEW
	if not is_instance_valid(_choice) or _choice.is_queued_for_deletion():
		return
	var home: Node = scr.host_box if _sides.vertical else _sides.get_child(1)
	if _choice.get_parent() != home:
		_choice.reparent(home, false)
	home.move_child(_choice, 0 if _sides.vertical else -1)


func _start_hosted() -> void:
	if scr._blocked():
		return
	CrashLog.note("local game", "start the game (host)")
	scr._started = scr.room_code != ""
	scr.play.emit("127.0.0.1:%d" % Portal.own_port, scr.room_code)
