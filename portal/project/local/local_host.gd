# SPDX-License-Identifier: GPL-3.0-or-later

# Hosting side of the Local game screen: opening the phone's hotspot (Android) or the relay on the current network (elsewhere), and
# showing the join QR, the network name, the password and the room code. Created by local_game.gd, which keeps the state and the
# plugin signal handlers and delegates here.
extends RefCounted

const AndroidPlugin := preload("res://android_plugin.gd")
const CrashLog := preload("res://crash_log.gd")
const InviteLink := preload("res://invite_link.gd")
const JoinGame := preload("res://join_game.gd")
const Lang := preload("res://lang.gd")
const Notices := preload("res://notices.gd")
const Portal := preload("res://portal.gd")
const QR := preload("res://qr.gd")
const SlotStore := preload("res://slot_store.gd")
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

var _seen := "" # the networks the page on screen was drawn from
var _redrawing := false # the page is drawn again for another network list: the room and its code stay

const NETWORKS_EVERY_S := 2.0 # how often an open page looks for a virtual network turned on or off

const SHORT_VIEW := 480.0 # units of height under which the view is short: a phone lying down


func _init(screen) -> void:
	scr = screen
	scr.resized.connect(_place_start) # the phone turned over while hosting
	scr.resized.connect(_turn_sides)
	var watch := Timer.new()
	watch.wait_time = NETWORKS_EVERY_S
	watch.autostart = true
	watch.timeout.connect(_look_at_networks)
	watch.timeout.connect(scr._sync_screen)
	scr.add_child(watch)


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


func _remember(name: String) -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("local", "network", name)
	cfg.save(scr.net_file)


static func _key(nets: Array) -> String:
	return str(nets.map(func(n: Dictionary) -> String: return "%s=%s" % [n.name, ",".join(n.addresses)]))


# A virtual network turned on or off while the page is up: the choice, the address and the copy button follow. The network picked the
# last time is taken when it is there, else the one on screen stays. The focus stays on the same button; what is over the page is not touched.
func _look_at_networks() -> void:
	if opening or scr.host_box.get_child_count() == 0 or not scr.is_visible_in_tree(): # under the guide it waits
		return
	var nets := _networks()
	if _key(nets) == _seen:
		return
	var cfg := ConfigFile.new()
	cfg.load(scr.net_file)
	var names := nets.map(func(n: Dictionary) -> String: return n.name)
	var want := str(cfg.get_value("local", "network", ""))
	if cfg.has_section_key("local", "network") and want in names:
		_net = want
	elif not _net in names:
		_net = str(names[0]) if not names.is_empty() else ""
	_redrawing = true
	_present_keeping_focus()
	_redrawing = false


# The page is drawn again and the focus of a controller goes to the button that says the same, or to Start the game
func _present_keeping_focus() -> void:
	var held: Control = scr.get_viewport().gui_get_focus_owner()
	var mark := ""
	var nth := 0
	if held is Button and scr.host_box.is_ancestor_of(held):
		mark = held.text
		nth = _buttons_saying(mark).find(held)
	_present()
	if mark == "":
		return
	var same := _buttons_saying(mark)
	var to: Control = same[mini(nth, same.size() - 1)] if not same.is_empty() else scr._start_button()
	if to != null:
		to.grab_focus()


func _buttons_saying(text: String) -> Array:
	return scr.host_box.find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return b.text == text)


# "Go to hosting" on the two homes page: the host page with the virtual network picked, when this device is on one
func go_virtual() -> void:
	var name := ""
	for n: Dictionary in _networks():
		if n.name != "":
			name = n.name
			break
	if scr.host_box.get_child_count() > 0: # already hosting: only the network changes
		if name != "" and name != _net:
			choose_network(name)
	else:
		if name != "":
			_remember(name)
		if scr.host_only:
			scr._begin_host()
		else:
			scr.host_button.pressed.emit()
	var start: Button = scr._start_button()
	if start != null:
		start.grab_focus.call_deferred()


# The player picks the network: the QR, the addresses and the room menu's server change together
func choose_network(name: String) -> void:
	_remember(name)
	_net = name
	if name == "" and scr.hotspot != null and _hot.is_empty():
		opening = true
		scr.set_status(Lang.t("Opening this phone's Wi-Fi... (allow the permission if asked)"))
		scr.hotspot.start()
		return
	_present_keeping_focus()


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
	return AndroidPlugin.has(scr.hotspot, "open_settings")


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
	if AndroidPlugin.has(scr.hotspot, "stop"):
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
	_seen = _key(nets)
	var addrs: PackedStringArray = []
	for n in nets:
		if n.name == _net:
			addrs = n.addresses
	var hot := _net == "" and not _hot.is_empty()
	var ssid: String = _hot[0] if hot else ""
	var password: String = _hot[1] if hot else ""
	var servers: PackedStringArray = []
	for a in addrs:
		servers.append(Portal.join_address(a, Portal.own_port))
	var server: String = servers[0] if servers.size() else "?"
	scr.set_status("")
	scr.on_local.call({"ssid": ssid, "password": password, "server": server})
	if scr.host_only:
		scr._show_room_host(ssid, password, server)
	elif hot:
		scr._show_host(QR.image(QR.wifi_text(ssid, password), 6), func(c: RefCounted) -> Array:
			return scr.hotspot_lines(c.mask(ssid), c.mask(password), PackedStringArray(Array(addrs).map(c.mask))))
	else:
		scr._show_host(null, func(c: RefCounted) -> Array:
			return [
				Lang.t("Hosting on this network, at the address %s") % " / ".join(PackedStringArray(Array(servers).map(c.mask))),
				Lang.t("Choose Start the game. Your room code appears on the game screen: the other player types it in Join with a code."),
			])
	if nets.size() > 1 or _net != "": # a virtual network alone too: its address is what a computer far away needs
		_add_choice(nets)
	elif scr.host_only and _net == "": # no virtual network here: a partner far away still needs to hear of one
		scr.host_box.add_child(scr._two_homes_button("homes_host_page"))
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
			address = Portal.join_address(n.addresses[0], Portal.own_port)
	_choice = VBoxContainer.new()
	_choice.name = "host_choice"
	_choice.add_theme_constant_override("separation", 12)
	var label = scr._label(Lang.t("Your partner is on:"), "DimLabel")
	label.name = "host_networks_label"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_choice.add_child(label)
	_choice.add_child(row)
	if address != "":
		var how = scr._label("", "DimLabel")
		scr.cover.text(how, func(c: RefCounted) -> String: return Lang.t("From another home, on the same virtual network: your partner chooses Join with a code, Playing from another home?, and types this address and the code: %s") % c.mask(address))
		how.name = "host_address"
		how.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_choice.add_child(how)
		if not scr.host_only:
			_choice.add_child(scr.cover.button())
		var link := InviteLink.make_far(address, scr.room_code, str(scr.host_info.get("game", ""))) if scr.host_only else ""
		if link != "": # one thing to send: the address and the code together; the partner pastes it in the code box
			var copy = UI.copies(scr._button(Lang.t("Copy address and code"), func(): pass), func(): return link)
			copy.name = "host_copy"
			_choice.add_child(copy)
			if UI.share_plugin() != null:
				var share = UI.shares(scr._button(Lang.t("Share invite"), func(): pass), func(): return link)
				share.name = "host_share"
				_choice.add_child(share)
		# 0.1.0-alpha.1 has neither the address box nor the link: it only says that no game has that code
		var older = scr._label(Lang.t("If your partner does not see “Playing from another home?”, their app is an older version: update it first.") + " " + Portal.newest_line(), "DimLabel")
		older.name = "host_older_partner"
		older.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_choice.add_child(older)
	_choice.add_child(scr._two_homes_button("homes_host_page"))
	scr.host_box.add_child(_choice)
	scr.host_box.move_child(_choice, 0)
	_turn_sides()


# lines: the steps, or a Callable(cover) that writes them with what the cover hides
func _show_host(qr: Image, lines: Variant) -> void:
	for c in scr.host_box.get_children():
		scr.host_box.remove_child(c)
		c.queue_free()
	if qr:
		var tex := TextureRect.new()
		tex.texture = ImageTexture.create_from_image(qr)
		tex.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		tex.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		scr.host_box.add_child(tex)
		scr.cover.qr(tex)
	if qr or lines is Callable:
		scr.host_box.add_child(scr.cover.button())
	_start = scr._button(Lang.t("Start the game"), scr._start_hosted) # above the steps: under them it was off a phone's screen
	_start.set_meta("starts_game", true)
	scr.host_box.add_child(_start)
	_first_step = _stay_line(scr.host_box) # it heads the steps: _place_start moves Start above it, never under it
	var make: Callable = lines if lines is Callable else func(_c: RefCounted) -> Array: return lines
	for i in make.call(scr.cover).size():
		var step = scr._label("", "DimLabel")
		scr.cover.text(step, func(c: RefCounted) -> String: return make.call(c)[i])
		scr.host_box.add_child(step)
		if _first_step == null:
			_first_step = step
	scr._set_primary()


# A phone's system pauses an app behind another one, and then nobody finds its game: the host's page says so, on a phone only
func _stay_line(box: Control) -> Control:
	if not scr.on_phone:
		return null
	var line = scr._label(Lang.t("Leave this screen open: with another app in front, your partner cannot find the game."), "DimLabel")
	line.name = "host_stay"
	line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(line)
	return line


# The text the join QR holds for this host: Wi-Fi when there is one, the relay, the room, the game and the host's name (qr.gd join_text).
func join_info(ssid: String, password: String, server: String) -> Dictionary:
	var info := {"ssid": ssid, "password": password, "server": server, "room": scr.room_code, "key": str(scr.room_key_of.call(scr.room_code)) if scr.room_key_of.is_valid() else "", "pair": str(scr.host_info.get("pair", "")), "game": str(scr.host_info.get("game", "")),
		"name": str(scr.host_info.get("name", "")), "gname": str(scr.host_info.get("gname", "")), "find": str(scr.host_info.get("find", ""))}
	if scr.own_of.is_valid() and scr.own_of.call():
		info["own"] = true
	return info


# New game's host screen: the room is made first (so the code on screen is real), then the big QR, the code under it and the wait.
func _show_room_host(ssid: String, password: String, server: String) -> void:
	if scr.room_code == "" or (scr._started and not _redrawing): # a change of network keeps the room, and so its code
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
	var room: String = scr.room_code
	scr.cover.qr(tex)
	scr.cover.text(code, func(c: RefCounted) -> String: return c.mask(room))
	words.add_child(scr.cover.button())
	var wait = scr._label(JoinGame.waiting_text(str(scr.continue_plan.get("partner", ""))))
	wait.name = "host_waiting"
	wait.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	words.add_child(wait)
	# a typed code alone cannot find a phone's hotspot, nor a host on a virtual network (its address goes with it, above): only the QR carries all
	var fresh: String = Lang.t("Your partner chooses Join with a code, then Scan the QR.")
	if ssid == "": # a computer has no camera button: on a virtual network it goes by the address and code, above
		fresh = Lang.t("Your partner scans the code, or types it in Join with a code.") if _net == "" else Lang.t("On a phone or tablet, your partner can also choose Join with a code, then Scan the QR.")
	var how = scr._label(fresh if scr.continue_plan.is_empty() or _net != "" else # a virtual network is not the home Wi-Fi
		Lang.t("On the same home Wi-Fi your partner's device finds this game by itself. On a hotspot they scan this code."), "DimLabel")
	how.name = "host_how"
	how.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	words.add_child(how)
	if ssid == "": # on a hotspot a late partner needs this screen's code to find the game
		var early = scr._label(Lang.t("You can start before your partner joins: the code stays in the menu, under Room."), "DimLabel")
		early.name = "host_early"
		early.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		words.add_child(early)
	var start = scr._button(Lang.t("Start the game"), scr._start_hosted)
	start.name = "host_start"
	start.set_meta("starts_game", true)
	words.add_child(start)
	_stay_line(words)
	if ssid != "": # under the button: on a phone lying down there is no room for these above it
		for make: Callable in [func(c: RefCounted) -> String: return Lang.t("Wi-Fi: %s · password: %s") % [c.mask(ssid), c.mask(password)],
				func(_c: RefCounted) -> String: return Lang.t("No camera? They join this Wi-Fi first, then type the code.")]:
			var line = scr._label("", "DimLabel")
			scr.cover.text(line, make)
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


# Who looked at the room a moment ago is ready: said where the wait stands, which comes back when the looks stop. Only the words change,
# so the focus and the scroll stay where they are.
func _poll_looks() -> void:
	if scr.room_code == "" or not scr.looker_of.is_valid():
		return
	var wait := scr.host_box.find_child("host_waiting", true, false) as Label
	if wait == null:
		return
	var who: Dictionary = scr.looker_of.call(scr.room_code)
	var text: String = JoinGame.waiting_text(str(scr.continue_plan.get("partner", "")))
	if not who.is_empty():
		var named := SlotStore.clean_name(str(who.name))
		text = Lang.t("%s is ready. Start the game.") % named if named != "" else Lang.t("Your partner is ready. Start the game.")
	if wait.text != text:
		wait.text = text


func _start_hosted() -> void:
	if scr._blocked():
		return
	CrashLog.note("local game", "start the game (host)")
	scr._started = scr.room_code != ""
	scr.play.emit("127.0.0.1:%d" % Portal.own_port, scr.room_code)
