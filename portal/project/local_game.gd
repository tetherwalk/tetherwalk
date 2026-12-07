# SPDX-License-Identifier: GPL-3.0-or-later

# The Local game screen: play side by side without internet. On Android one tap opens a LocalOnlyHotspot (the
# LocalHotspot plugin) and the relay inside the portal (relay.gd, owned by main.gd), and shows a standard Wi-Fi QR code
# the other phone's camera joins, with the network name, password and server as text. Elsewhere (a PC on the same Wi-Fi
# or router) it hosts the relay without a hotspot. Joining: the server and the room code. On Android the server is prefilled with
# the gateway of a Wi-Fi without internet (the phone that created the game); on a home router the gateway is the router, so the
# field stays empty or keeps the last game's, and the waiting screen finds the host by asking the network (lan_find.gd).
# The help text depends on the device (Portal.local_help).
# Joining never depends on timing: the joiner does not go straight into the game. It lands on a waiting screen that asks the
# host's relay, once a second, whether the host is in its game yet (a join to the only room: "no_such_room" = not yet, "joined" with
# the host in it = yes), and offers a Join game button once it is. The pairing (Wi-Fi and server) is kept for the next time.
#
# This script keeps the state, the signals and the Android scanner; the hosting, the Continue cards and the page builders live in
# local/ (LocalHost, LocalContinue, LocalPages), each holding a reference to this screen.
extends ScrollContainer

signal closed
signal add_rom # The "Add a ROM..." notice button: the lobby goes to its picker
signal play(server: String, room: String) # room "" creates a room, Portal.ANY_ROOM joins the host's only room

const Portal := preload("res://portal.gd")
const QR := preload("res://qr.gd")
const UI := preload("res://ui.gd")
const UIScale := preload("res://ui_scale.gd")
const SafeFrame := preload("res://safe_frame.gd")
const UITheme := preload("res://ui_theme.gd")
const CrashLog := preload("res://crash_log.gd")
const SavesScreen := preload("res://saves_screen.gd")
const Notices := preload("res://notices.gd")
const Lang := preload("res://lang.gd")
const LanFind := preload("res://lan_find.gd")
const JoinGame := preload("res://join_game.gd")
const LocalHost := preload("res://local/local_host.gd")
const LocalContinue := preload("res://local/local_continue.gd")
const LocalPages := preload("res://local/local_pages.gd")

const JOIN_MIN := 112 # the Join button's least width (it keeps its label whole, whatever the field beside it asks for)
const WIDE_MAX := 1040 # the page's width, in two columns (from the expanded class: UIScale.size_class)...
const NARROW_MAX := 640 # ... and in one
const TEXT_MAX := 720 # no block of text runs wider than this
const WAIT_MAX := 560 # the waiting card

var host_box: VBoxContainer # what the hosting side shows once the game is open
var main_box: VBoxContainer # the two cards (host, join); hidden while the joiner waits
var wait_box: PanelContainer # the joiner's waiting screen: one centred card
var page_box: VBoxContainer # everything, as wide as _fit_width says
var safe_frame: SafeFrame # the safe frame around the page
var intro: Control # the heading and the help text under the header (a bar header already says "Local game")
var host_button: Button # the Host card's button
var rejoin_button: Button # the Join card's Rejoin, when there is a last game
var cards: GridContainer # the Host and Join cards: two columns on a wide screen, one on a narrow one
var wait_title: Label
var wait_dots: Label
var wait_note: Label
var join_game: Button # appears once the host is in its game
var look_again: Button # appears when the waiting screen gave up
var wait_limit_s := 60.0 # the waiting screen stops looking after this long without finding the host's game, and says why
var _wait_started_ms := 0
var _last_look := {} # what the last look found (its state says why the waiting screen gave up)
var status: Label
var join_status: Label
var server_edit: LineEdit
var room_edit: LineEdit
var hotspot: Object # the Android plugin singleton, or null
var start_relay: Callable # main.gd's: -> String ("" when listening, "port_busy" when the port is taken)
var on_local: Callable # main.gd's: remembers {ssid, password, server} for the in-game menu
var cannot_play: Callable
var play_check: Callable # main.gd's: -> String, a code for what is missing before a game can start ("no_rom", "no_core"), "" when ready
var on_pair: Callable # main.gd's: (pairing: Dictionary) remembers the last successful pairing
var pairing := {} # {ssid, password, security, server, room} of the last pairing, {} when there is none
var reach_timeout_ms := 4000 # how long one look at the host's relay waits for an answer
var poll_s := 1.0 # between two looks
var waiting := false # the waiting screen is up (the host is not known to be in its game, or is and Join game is shown)
var host_ready := false # the host is in its game: Join game is shown
var _pair := {} # the pairing of the join in progress
var _wifi := {} # {ssid, password, security} while a Wi-Fi join is pending (a scan or a rejoin)
var _rejoining := false # Continue's search was started by Rejoin (the Local game page's last game): the two cards are still behind its card
var _cont_wifi := false # Continue asked Android for the game's saved Wi-Fi itself: the search goes on once it is joined, a failure stays quiet
var _look_host := {} # {host, port, room} the waiting screen looks for
var _play_room := "" # what play carries: Portal.ANY_ROOM, or the code that was typed
var _probe: Probe # the look in progress
var _next_probe_ms := 0
var wait_host: Label
var _wifi_held := false # this screen asked Android for the host's Wi-Fi (joined or still pending) and it was not released
var _scan_id := 0 # bumped by every scan answer; the watchdog only speaks if it is still the same scan
var _scan_open := false # the scanner was asked for and has not answered yet
var scan_patience_s := 15.0 # how long the scanner may take to open or answer before it counts as failed
var join_port := Portal.LOCAL_PORT # the host's relay port (the check points it at a scratch relay)
var find_port := Portal.FIND_PORT # LAN discovery's UDP port (lan_find.gd); 0 = the waiting screen only dials the server it was given
var find_to: PackedStringArray = [] # where discovery asks; empty = LanFind.targets(Portal.lan_addresses()) (the check asks 127.0.0.1)
var _find: LanFind # the discovery of the join in progress
var saves_dir := "" # main.gd's: this ROM's joint checkpoints; set before setup
var prefer := "" # the checkpoint picked on the Saves screen: the game together starts from it ("" = the newest both have)
var prefer_label: Label
var host_only := false # New game's host screen (new_game.gd): only the QR, the room code and the wait; set before setup
var host_info := {} # {game, name}: what the join QR says about this game and its host (qr.gd join_text); set before setup
var reserve_room: Callable # main.gd's: -> String, a room held on this device's relay for the partner ("" = none could be made)
var release_room: Callable # main.gd's: (code) frees that room again when the host leaves without starting
var room_key_of: Callable # main.gd's: (code) -> the join secret of that room on this device's relay ("" = none); the join QR carries it
var room_code := "" # the room this host screen holds
var _started := false # the game was started with that room: it is not to be released
var _title: Label
var saves_screen: SavesScreen
# "Join with a code" (join_game.gd): the screen for joining a game for the first time. The code field is at the top with Scan the QR under
# it; a typed code is looked for on the Wi-Fi (lan_beacon.gd answers by room code); what the QR or the beacon says about the game goes to main.gd's
# prepare_join before anything is joined (the game is picked or its missing ROM asked for), and the slot is made when play comes.
var join_only := false # set before setup
var prepare_join: Callable # main.gd's: (info {server, room, game, name, ssid...}, then: Callable) -> void; calls `then` once the game is ready to join
var my_name := "" # this device's player name: sent with the join so the host's slot knows who joined
var join_target := {} # what the join in progress is for: {server, room, game, name}
var find_limit_s := JoinGame.SEARCH_S # a typed code is looked for this long
var kb_height_override := -1.0 # the checks' fake keyboard height (view units); -1 = ask the device
var searching := false # a typed code is being looked for
var code_box: VBoxContainer # the join_only page: the code field, Scan the QR, what to do on a hotspot
var code_row: Control # the code field and its Join button
var kb_spacer: Control # as high as the on-screen keyboard, so the page can scroll the field clear of it
var _code := "" # the code being looked for
var _search_ms := 0
var _join_info := {} # the QR's join while its Wi-Fi is being joined
# Continue on a together game card. continue_plan is JoinGame.continue_plan of the slot:
# with host_only the host's room opens again and waits for the partner; with continue_guest (and join_only) the guest looks for that host.
var continue_plan := {}
var continue_guest := false
var continuing := false # the guest is looking for its host
var scan_button: Button # the waiting card's Scan: a hotspot's code is the only way in
var code_button: Button # ... and the typed code, the last way
var _in_code := false # the guest went on to typing a code: Back then returns to the code field, as in Join with a code
var _cont_probe: Probe
var _cont_addr_tried := false


# Helpers that build the pages; each works on this screen's state.
var _host: LocalHost = LocalHost.new(self)
var _cont: LocalContinue = LocalContinue.new(self)
var _pages: LocalPages = LocalPages.new(self)

# plugin: the Android plugin (the check passes a stand-in); by default Android's LocalHotspot singleton, if there is one.
func setup(start_relay_fn: Callable, on_local_fn: Callable, last_server: String, plugin: Object = null, play_check_fn: Callable = Callable(),
		saved_pairing := {}, on_pair_fn := Callable()) -> void:
	start_relay = start_relay_fn
	on_local = on_local_fn
	play_check = play_check_fn
	on_pair = on_pair_fn
	pairing = saved_pairing if valid_pairing(saved_pairing) else {}
	set_anchors_preset(Control.PRESET_FULL_RECT)
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var safe := SafeFrame.new()
	safe.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(safe)
	safe_frame = safe
	UI.touch_scroll(self)
	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	safe.add_child(center)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 16)
	center.add_child(box)
	page_box = box
	resized.connect(_fit_width)
	var back := UI.button(Lang.t("Back"), request_back)
	_title = UI.label(Lang.t("Continue") if not continue_plan.is_empty() else Lang.t("New game") if host_only else (Lang.t("Join with a code") if join_only else Lang.t("Local game")), "TitleLabel", false)
	box.add_child(UI.sub_header(back, _title)) # a bar on a phone, a centred title elsewhere
	main_box = VBoxContainer.new()
	main_box.add_theme_constant_override("separation", 16)
	box.add_child(main_box)
	var intro_box := VBoxContainer.new()
	intro_box.add_theme_constant_override("separation", 16)
	intro_box.add_child(UI.capped(UI.label(Lang.t("Play side by side, without internet"), "HeadingLabel"), TEXT_MAX))
	intro_box.add_child(UI.capped(UI.label(Portal.local_help(OS.get_name()), "DimLabel"), TEXT_MAX)) # this device's own lines (Portal.local_help)
	var more := Portal.local_help_more(OS.get_name()) # the lines for other devices, folded away until asked for
	if more != "":
		var more_label := UI.capped(UI.label(more, "DimLabel"), TEXT_MAX)
		more_label.hide()
		var fold := UI.button(Portal.local_help_fold_title(), func(): pass)
		fold.icon = UITheme.chevron(false)
		fold.pressed.connect(func():
			more_label.visible = not more_label.visible
			fold.icon = UITheme.chevron(more_label.visible))
		intro_box.add_child(fold)
		intro_box.add_child(more_label)
	main_box.add_child(intro_box)
	intro = intro_box

	cards = GridContainer.new()
	cards.columns = 1
	cards.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cards.add_theme_constant_override("h_separation", 16)
	cards.add_theme_constant_override("v_separation", 16)
	main_box.add_child(cards)
	_pages._build_waiting(box)
	if saves_dir != "" and not host_only and not SavesScreen.disk_view(saves_dir).is_empty(): # the saves together on this device, before entering
		var saves := HBoxContainer.new()
		saves.add_theme_constant_override("separation", 12)
		saves.add_child(_button(Lang.t("Saves"), _open_saves))
		prefer_label = _label("", "DimLabel")
		saves.add_child(prefer_label)
		main_box.add_child(saves)
	var host_card := UI.card(Lang.t("Host a game"))
	cards.add_child(host_card[0])
	var hb: VBoxContainer = host_card[1]

	if plugin == null and Engine.has_singleton("LocalHotspot"):
		plugin = Engine.get_singleton("LocalHotspot")
	hotspot = plugin
	if hotspot:
		hotspot.connect("started", _on_hotspot_started)
		hotspot.connect("scanned", _on_scanned)
		hotspot.connect("scan_failed", _on_scan_failed)
		hotspot.connect("wifi_joined", _on_wifi_joined)
		hotspot.connect("wifi_failed", _on_wifi_failed)
		hotspot.connect("failed", _on_hotspot_failed) # methods, not lambdas: Godot drops them with this screen
		hotspot.connect("stopped", _on_hotspot_stopped)
		host_button = _button(Lang.t("Create a local game (opens this phone's Wi-Fi)"), _create_on_phone)
	else:
		host_button = _button(Lang.t("Host a game on this network (same Wi-Fi or router)"), _host_here)
	hb.add_child(host_button)
	status = _label("")
	hb.add_child(status)
	host_box = VBoxContainer.new()
	hb.add_child(host_box)

	var join_card := UI.card(Lang.t("Join a game"))
	cards.add_child(join_card[0])
	var jb: VBoxContainer = join_card[1]
	join_status = _label("", "DimLabel")
	if not pairing.is_empty():
		jb.add_child(_label(Lang.t("Your last game: %s") % _pairing_name(pairing), "DimLabel"))
		rejoin_button = _button(Lang.t("Rejoin your last game"), _pages._rejoin)
		jb.add_child(rejoin_button)
	if hotspot:
		jb.add_child(_label(Lang.t("Scan the QR code on the other phone's screen. One tap, no code to type."), "DimLabel"))
		jb.add_child(_button(Lang.t("Scan to join"), _scan))
		jb.add_child(join_status)
		jb.add_child(HSeparator.new())
		jb.add_child(_label(Lang.t("Or by hand: the server and the room code the other device shows"), "DimLabel"))
	else:
		jb.add_child(_label(Lang.t("The server and the room code the other device shows"), "DimLabel"))
	server_edit = UI.edit(Lang.t("Server (e.g. 192.168.49.1)"))
	server_edit.text = prefill(wifi_links(hotspot), hotspot.gateway() if hotspot else "", last_server)
	jb.add_child(server_edit)
	UI.placeholder_or_nothing(server_edit) # the line above says what to type; the example shows only where it fits
	var row := HBoxContainer.new() # the room code and Join in one row at every class: Join keeps its label and JOIN_MIN units
	row.add_theme_constant_override("separation", 12)
	room_edit = UI.edit(Lang.t("Room code (optional)"))
	room_edit.max_length = 8
	room_edit.text_changed.connect(func(_t): _room_edited()) # only letters and digits go in (Portal.filter_room): a bad code cannot be sent
	room_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	room_edit.custom_minimum_size.x = 0.0
	row.add_child(room_edit)
	var join := UI.button(Lang.t("Join"), _join_typed)
	join.custom_minimum_size.x = JOIN_MIN
	row.add_child(join)
	jb.add_child(row)
	UI.placeholder_or_nothing(room_edit)
	if not hotspot:
		jb.add_child(join_status)
	_set_primary()
	if join_only:
		_pages._build_join_only()
		if continue_guest:
			code_box.hide()
			_cont._begin_continue.call_deferred()
	UI.on_class(self, func(cls: Dictionary): intro.visible = not UI.is_bar(cls) and not host_only and not join_only) # a bar header says "Local game"; the heading's room goes to the cards
	if host_only: # no cards, no join controls: the page is the host's status and the QR with its code
		cards.hide()
		intro.hide()
		set_status(status.text) # an empty status takes no room above the QR
		hb.remove_child(status)
		hb.remove_child(host_box)
		main_box.add_child(status)
		main_box.add_child(host_box)
		_begin_host.call_deferred()
	_fit_width()


# The host card's status line. On the host-only page (no cards) an empty one is hidden: it would be a blank gap above the QR.
func set_status(text: String) -> void:
	status.text = text
	status.visible = not host_only or text != ""


# New game's host screen opens straight onto hosting: the phone's Wi-Fi on Android, this network elsewhere.
func _begin_host() -> void:
	if hotspot:
		_create_on_phone()
	else:
		_host_here()


# One primary button per view: while the hosting side is open it is Start the game; else Rejoin when there is a last game;
# else the Host button. Scan to join and Join are never primary.
func _set_primary() -> void:
	var start := _start_button()
	var order: Array = [start, rejoin_button, host_button]
	var winner: Button = null
	for b in order:
		if b != null and is_instance_valid(b):
			winner = b
			break
	for b in [host_button, rejoin_button, start]:
		if b != null and is_instance_valid(b):
			b.theme_type_variation = "PrimaryButton" if b == winner else ""


func _start_button() -> Button:
	for c in host_box.get_children():
		if c is Button and not c.is_queued_for_deletion():
			return c
	return null


# The page's width and the number of columns follow the size class of the view (UIScale.size_class): two cards side by side from the
# expanded class (840 units across: a tablet, a phone held sideways, a PC window), one column below it.
# The available width is the screen's after the safe frame's margins (a phone's cutout and rounded corners, and the gutter): the page
# is never wider than that, or the centring container grows past the screen and the right side of the page is cut off.
var margins_override: Array = [] # [left, top, right, bottom] in place of the device's safe frame (the checks)


func _fit_width() -> void:
	if not is_inside_tree():
		return # entering the tree resizes it: the width is worked out then
	var m: Array = margins_override if margins_override.size() == 4 else SafeFrame.margins(DisplayServer.get_display_safe_area(),
		DisplayServer.screen_get_size(), Vector2(DisplayServer.window_get_size()), get_viewport_rect().size, OS.has_feature("mobile"))
	if margins_override.size() == 4 and safe_frame.override != margins_override:
		safe_frame.override = margins_override
		safe_frame._update()
	var avail: float = size.x - m[0] - m[2] - 24
	var two: bool = [UIScale.EXPANDED, UIScale.LARGE, UIScale.XLARGE].has(UIScale.size_class(get_viewport_rect().size).width)
	page_box.custom_minimum_size.x = clampf(avail, 280, WIDE_MAX if two else NARROW_MAX)
	cards.columns = 2 if two else 1
	wait_box.custom_minimum_size.x = minf(WAIT_MAX, page_box.custom_minimum_size.x)


# What is missing before a game can start here (a ROM chosen): a code, "" when nothing is.
func _missing() -> String:
	return play_check.call() if play_check.is_valid() else ""


# True after showing why nothing can start (no ROM, or no emulator); the caller stops there.
func _blocked() -> bool:
	if join_only:
		return false # main.gd's prepare_join picks the game the code names, or asks for its ROM
	var missing := _missing()
	if missing == "":
		return false
	if missing == "no_core":
		Notices.open("N2", self)
	elif cannot_play.is_valid() and missing != "no_rom":
		cannot_play.call(missing, self)
	else:
		Notices.open("D1", self, {}, {"add": func(): add_rom.emit()})
	return true


func _room_edited() -> void:
	var f := Portal.filter_room(room_edit.text)
	if f != room_edit.text:
		var at := room_edit.caret_column
		room_edit.text = f
		room_edit.caret_column = mini(at, f.length())


# What the server field starts with. links: the plugin's Wi-Fi networks ([{gateway, internet}]), null from a plugin without
# wifi_links (then gateway, its gateway() answer, is all there is). The host is the gateway only on a Wi-Fi without internet (the
# host phone's own); else the last game's server when it is on a LAN; else nothing, and Join finds the host on this Wi-Fi.
static func prefill(links: Variant, gateway: String, last_server: String) -> String:
	var g := LanFind.phone_gateway(links) if links is Array else gateway
	if g != "":
		return "%s:%d" % [g, Portal.LOCAL_PORT]
	var last := Portal.parse_server(last_server)
	return last_server.strip_edges() if not last.has("error") and Portal.is_private_ipv4(str(last.host)) else ""


# The plugin's Wi-Fi networks (LocalHotspot.wifi_links: a JSON array), null when it has no such call or its answer is not one
static func wifi_links(plugin: Object) -> Variant:
	if plugin == null or not plugin.has_method("wifi_links"):
		return null
	var j := JSON.new()
	return j.data if j.parse(str(plugin.wifi_links())) == OK and j.data is Array else null


# Join: no code means the only room (the Local game's relay hosts exactly one), never "create a room".
func _join_typed() -> void:
	if join_only:
		_search_code(Portal.filter_room(room_edit.text))
		return
	var code := Portal.filter_room(room_edit.text)
	_join(server_edit.text, code if code != "" else Portal.ANY_ROOM)


# Joining never goes straight into the game: it opens the waiting screen, which looks for the host's game until it is there. The
# game is started by the Join game button, so it never races the host. wifi: the host's Wi-Fi when it was joined from here (kept
# with the server as the pairing).
func _join(server: String, room: String, wifi := {}) -> void:
	if waiting:
		return
	if _blocked():
		return
	var srv := Portal.parse_server(server)
	if server.strip_edges() == "" and find_port > 0: # no server: the host is found on this Wi-Fi (_found)
		srv = {"host": "", "port": join_port}
	if srv.has("error"):
		Notices.open("N3", self, {"text": str(srv.error), "hide": ["settings"]}) # the server field is right here
		return
	var key := Portal.room_key(room)
	room = Portal.room_code(room)
	_pair = {"server": server.strip_edges(), "room": Portal.ANY_ROOM, "key": key, "ssid": wifi.get("ssid", ""), "password": wifi.get("password", ""),
		"security": wifi.get("security", "")} # a typed code is this game's, not worth keeping: the pairing joins "the only room"
	_look_host = {"host": srv.host, "port": srv.port, "room": "" if room == Portal.ANY_ROOM else room.strip_edges().to_upper(), "key": key}
	_play_room = Portal.with_key(room, key)
	CrashLog.note("local game", "waiting for the host at " + _pair.server)
	_start_looking()
	main_box.hide()
	wait_box.show()
	wait_host.text = Lang.t("Host: %s") % _pair.server if srv.host != "" else Lang.t("Looking for the host on this Wi-Fi...")
	join_status.text = ""


func _start_looking() -> void:
	waiting = true
	host_ready = false
	_probe = null
	_next_probe_ms = 0
	_wait_started_ms = Time.get_ticks_msec()
	_last_look = {}
	wait_title.text = Lang.t("Waiting for player 1 to enter the game")
	if str(join_target.get("name", "")) != "":
		wait_title.text = Lang.t("Waiting for %s to enter the game") % join_target.name
	wait_note.text = ""
	wait_dots.show()
	join_game.disabled = false
	join_game.hide()
	look_again.hide()
	scan_button.hide()
	code_button.hide()
	_stop_finding()
	if find_port > 0:
		_find = LanFind.new(find_port, int(_look_host.port), find_to if not find_to.is_empty() else LanFind.targets(Portal.lan_addresses()))
	set_process(true)


func _stop_finding() -> void:
	if _find != null:
		_find.close()
	_find = null


# Discovery answered: the host is at `at`. The waiting screen moves there only while it has no address or the one it has did not
# answer (a home router's gateway, an old game's server): a server that answers is never second-guessed.
func _found(at: String) -> void:
	if at == "" or at == str(_look_host.host):
		return
	if str(_look_host.host) != "" and str(_last_look.get("state", "")) != "unreachable":
		return
	CrashLog.note("local game", "found the host on this Wi-Fi at %s (was %s)" % [at, _look_host.host if _look_host.host != "" else "none"])
	_look_host.host = at
	_pair.server = "%s:%d" % [at, _look_host.port]
	_probe = null # a look at the old address may still be running
	_next_probe_ms = 0
	_last_look = {}
	wait_host.text = Lang.t("Host: %s") % _pair.server
	wait_note.text = ""


# The waiting screen does not wait for ever: after wait_limit_s without the host's game it stops looking and says what it last saw.
# The Wi-Fi is kept (Look again, or Cancel gives it back).
func _give_up() -> void:
	set_process(join_only)
	_probe = null
	_stop_finding()
	wait_dots.hide()
	look_again.show()
	wait_title.text = Lang.t("No game found")
	var state := str(_last_look.get("state", "unreachable"))
	wait_note.text = give_up_text(state, str(_pair.get("ssid", "")) != "")
	CrashLog.note("local game", "gave up waiting (%s)" % _last_look.get("state", "no answer"))
	if state != "waiting" and state != "full": # the host's phone never answered: a dialog with the ways on
		Notices.open("D29", self, {"details": str(_last_look.get("why", ""))}, {"retry": _start_looking, "scan": func():
			if continue_guest and not _in_code: # the card stays: only the wait ends, the scan then joins
				waiting = false
				_probe = null
				_stop_finding()
			else:
				_cancel_wait()
			_scan()})


# Why the waiting screen stopped, from the last look's state; wifi: the host's Wi-Fi was joined from here (it may have changed).
static func give_up_text(state: String, wifi: bool) -> String:
	var again := Lang.t(" If the host created a new game, its Wi-Fi changed: tap Cancel and scan its new code.") if wifi else ""
	match state:
		"waiting":
			return Lang.t("Player 1 is not in the game yet. On the host, tap Start the game, then Look again.")
		"full":
			return Lang.t("The host's game still has two players. Tap Look again in a few seconds: a player who left frees a seat.")
	return Lang.t("The host's phone did not answer for a minute.") + again


# One look per poll_s at the host's relay, from _process (no coroutine: nothing is left waiting when the screen goes away).
func _process(_delta: float) -> void:
	if join_only:
		_follow_keyboard()
		if searching:
			_poll_search()
	if continuing: # Continue's, or the Local game page's Rejoin
		_cont._poll_continue()
	if not waiting or host_ready:
		return
	var now := Time.get_ticks_msec()
	if now - _wait_started_ms > wait_limit_s * 1000.0:
		_give_up()
		return
	wait_dots.text = dots(now)
	if _find != null:
		_found(_find.poll(now))
	if _probe == null and now >= _next_probe_ms and _look_host.host != "":
		_probe = Probe.new(_look_host.host, _look_host.port, Portal.with_key(str(_look_host.room), str(_look_host.get("key", ""))).replace("*", ""), reach_timeout_ms, my_name)
	if _probe != null:
		_probe.poll()
		if not _probe.result.is_empty():
			var r: Dictionary = _probe.result
			_probe = null
			_next_probe_ms = now + int(poll_s * 1000)
			_on_look(r)


# What one look found: {state: "ready" | "waiting" | "full" | "unreachable", why}.
func _on_look(r: Dictionary) -> void:
	_last_look = r
	match r.state:
		"ready":
			host_ready = true
			wait_title.text = Lang.t("Player 1 is in the game")
			wait_note.text = Lang.t("Press Join game to enter.")
			wait_dots.hide()
			join_game.show()
			_stop_finding()
			CrashLog.note("local game", "the host is in its game")
			pairing = _pair.duplicate()
			pairing.erase("key") # the room's key is new at every start: Rejoin looks the host up again by the pair id, never with an old key
			pairing["pair"] = JoinGame.clean_pair(str(join_target.get("pair", "")))
			if on_pair.is_valid():
				on_pair.call(pairing.duplicate())
		"full":
			wait_note.text = Lang.t("That game already has two players.")
		"unreachable":
			wait_note.text = str(r.why)
		_:
			wait_note.text = ""


# The animated dots of the waiting screen: one to three, a step every 400 ms.
static func dots(ms: int) -> String:
	return ".".repeat(1 + (ms / 400) % 3)


# Join game: the host is in its game, so the join cannot miss it.
func _enter() -> void:
	if not host_ready or not waiting:
		return
	waiting = false
	set_process(join_only)
	_stop_finding()
	join_game.disabled = true
	wait_note.text = Lang.t("Starting the game...")
	CrashLog.note("local game", "join game")
	await get_tree().process_frame # let that text reach the screen: loading the game is a moment of work
	play.emit(_pair.server, _play_room)


func _cancel_wait() -> void:
	CrashLog.note("local game", "cancel waiting")
	waiting = false
	host_ready = false
	_probe = null
	searching = false
	continuing = false
	_cont_probe = null
	_join_info = {}
	if _rejoining: # Rejoin's card goes back to the two cards, and this page is no Continue again
		_rejoining = false
		continue_guest = false
	set_process(join_only)
	_stop_finding()
	_release_wifi()
	wait_box.hide()
	main_box.show()
	join_status.text = ""


# The Saves screen over this one: a pick is the checkpoint both games load once the partner is in (the host decides)
func _open_saves() -> void:
	saves_screen = SavesScreen.new()
	saves_screen.setup(SavesScreen.disk_view(saves_dir), true, prefer)
	saves_screen.closed.connect(_close_saves)
	saves_screen.load_pressed.connect(func(id: String):
		prefer = "" if id == prefer else id # a second tap takes the pick back
		_close_saves())
	get_parent().add_child(saves_screen)
	hide()


func _close_saves() -> void:
	if saves_screen != null:
		saves_screen.queue_free()
		saves_screen = null
	if prefer_label != null:
		var t := 0
		var v := SavesScreen.disk_view(saves_dir)
		for e in v.get("auto", []) + v.get("slots", []):
			if e is Dictionary and e.get("id") == prefer:
				t = int(e.get("t", 0))
		prefer_label.text = Lang.t("Starts from the save of %s (the host decides)") % SavesScreen.date_text(t) if prefer != "" else ""
	show()


# Back, one level up: the Saves screen over this one closes; the waiting card gives way to the two cards; a host who already opened
# the game is asked first (the partner and this phone's Wi-Fi go with it); else the lobby. Also Android's back button and Esc (main.gd).
func request_back() -> void:
	if saves_screen != null:
		_close_saves()
	elif continue_guest and not _in_code and not _rejoining:
		_back() # Continue has no screen behind its waiting card
	elif waiting or searching or (join_only and wait_box.visible) or (_rejoining and wait_box.visible):
		_cancel_wait()
	elif host_box != null and host_box.get_child_count() > 0 and not host_only:
		_ask_end()
	else:
		_back()


# Leaving a hosted session asks first: the words are the existing ones
func _ask_end() -> void:
	Notices.open("D31", self, {}, {"end": _back})


func _back() -> void:
	if waiting:
		_cancel_wait()
	continuing = false
	_cont_probe = null
	_stop_finding()
	_free_room()
	_release_wifi() # also a Wi-Fi join still waiting for Android's answer: it must not bind the app to that network later
	closed.emit()


# The room this screen holds goes back to the relay when the host leaves without starting the game.
func _free_room() -> void:
	if room_code != "" and not _started and release_room.is_valid():
		release_room.call(room_code)
	if not _started:
		room_code = ""


# Back to the phone's own network when this screen took the host's Wi-Fi and no game was started with it.
func _release_wifi() -> void:
	if _wifi_held and hotspot:
		hotspot.release_wifi()
	_wifi_held = false


# The host's Wi-Fi the game about to start runs on ({ssid, password, security}), {} when this screen joined none: main.gd asks
# Android for it again if it goes while the game runs.
func game_wifi() -> Dictionary:
	if not _wifi_held or str(_pair.get("ssid", "")) == "":
		return {}
	return {"ssid": _pair.ssid, "password": _pair.password, "security": _pair.security}


# A saved pairing is a server and, when the Wi-Fi was joined from the app, that Wi-Fi.
static func valid_pairing(p: Variant) -> bool:
	return p is Dictionary and p.get("server") is String and not Portal.parse_server(p.server).has("error") \
		and p.get("ssid", "") is String and p.get("password", "") is String and p.get("security", "") is String


func _pairing_name(p: Dictionary) -> String:
	return Lang.t("Wi-Fi %s") % p.ssid if p.get("ssid", "") != "" else Lang.t("server %s") % p.server


# One look at the host's relay without blocking: joins its only room (or the one asked for) and says what came back. A host
# that is not in its game yet answers no_such_room; one that is answers joined with the host in the room (peer). The look leaves
# at once, which the relay treats like any dropped connection.
class Probe extends RefCounted:
	var peer := StreamPeerTCP.new()
	var line := ""
	var sent := false
	var buf := ""
	var until := 0
	var target := ""
	var result := {} # empty while the look is running

	func _init(host: String, port: int, room: String, timeout_ms: int, guest := "") -> void:
		target = "%s:%d" % [host, port]
		var msg := {"t": "join", "room": room}
		if guest != "":
			msg["name"] = guest # the host's relay keeps it for its slot
		line = JSON.stringify(msg) + "\n"
		until = Time.get_ticks_msec() + timeout_ms
		if peer.connect_to_host(host, port) != OK:
			result = {"state": "unreachable", "why": Lang.t("%s is not a usable address.") % target}

	func poll() -> void:
		if not result.is_empty():
			return
		peer.poll()
		match peer.get_status():
			StreamPeerTCP.STATUS_CONNECTED:
				if not sent:
					peer.put_data(line.to_utf8_buffer())
					sent = true
				var n := peer.get_available_bytes()
				if n > 0:
					buf += peer.get_utf8_string(n)
				var nl := buf.find("\n")
				if nl >= 0:
					result = _read(buf.substr(0, nl))
			StreamPeerTCP.STATUS_ERROR, StreamPeerTCP.STATUS_NONE:
				result = _unreachable()
		if result.is_empty() and Time.get_ticks_msec() > until:
			result = _unreachable()
		if not result.is_empty():
			peer.disconnect_from_host()

	func _unreachable() -> Dictionary:
		return {"state": "unreachable", "why": Lang.t("Looking for the host at %s. Check that both phones are on the same Wi-Fi.") % target}

	func _read(text: String) -> Dictionary:
		var j := JSON.new()
		var msg = j.data if j.parse(text) == OK else null
		if not msg is Dictionary:
			return {"state": "waiting", "why": ""}
		if msg.get("t") == "joined":
			return {"state": "ready" if msg.get("peer") == true else "waiting", "why": ""} # peer: the host is in the room
		return {"state": "full" if msg.get("code") == "room_full" else "waiting", "why": ""} # no_such_room: not in its game yet


# ---- Join with a code ----------------------------------------------------------------------------------------------------------------


# The on-screen keyboard covers the bottom of the view: the page grows a spacer as high as it and scrolls the code field clear of it.
func keyboard_units() -> float:
	if kb_height_override >= 0.0:
		return kb_height_override
	if not DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD):
		return 0.0
	var px := float(DisplayServer.virtual_keyboard_get_height())
	if px <= 0.0:
		return 0.0
	return px * get_viewport_rect().size.y / maxf(1.0, float(DisplayServer.window_get_size().y))


func _follow_keyboard() -> void:
	if kb_spacer == null or room_edit == null or not is_inside_tree():
		return
	var kh := keyboard_units()
	if absf(kb_spacer.custom_minimum_size.y - kh) > 0.5:
		kb_spacer.custom_minimum_size.y = kh
	var shift := JoinGame.keyboard_shift(code_row.get_global_rect(), get_viewport_rect().size.y, kh)
	if shift > 0.0:
		scroll_vertical += int(ceilf(shift))


# A typed code: the game that holds it answers on this Wi-Fi (lan_beacon.gd). Bounded: after find_limit_s the screen says nobody has it.
func _search_code(code: String) -> void:
	if searching or waiting:
		return
	if code == "":
		join_status.text = Lang.t("Type the code the other phone shows.")
		room_edit.grab_focus()
		return
	_code = code
	join_status.text = ""
	_stop_finding()
	searching = true
	_search_ms = Time.get_ticks_msec()
	if room_edit != null:
		room_edit.release_focus()
	wait_title.text = Lang.t("Looking for the game %s on this Wi-Fi") % code
	wait_note.text = ""
	wait_host.text = ""
	wait_dots.show()
	join_game.hide()
	look_again.hide()
	main_box.hide()
	wait_box.show()
	CrashLog.note("local game", "looking for a game by its code")
	if find_port > 0:
		_find = LanFind.new(find_port, join_port, find_to if not find_to.is_empty() else LanFind.targets(Portal.lan_addresses()), code)
	else:
		_search_ms -= int(find_limit_s * 1000.0) + 1
	set_process(true)


func _poll_search() -> void:
	var now := Time.get_ticks_msec()
	wait_dots.text = dots(now)
	if _find != null:
		var at := _find.poll(now)
		if at != "":
			var info := JoinGame.found("%s:%d" % [at, join_port], _code, _find.found_key, _find.found_pair, _find.found_name, _find.found_game, "", _find.found_gname)
			searching = false
			_stop_finding()
			_proceed(info)
			return
	if now - _search_ms > int(find_limit_s * 1000.0):
		_search_failed()


func _search_failed() -> void:
	searching = false
	_stop_finding()
	wait_dots.hide()
	wait_title.text = Lang.t("No game with the code %s") % _code
	wait_note.text = Lang.t("Check the code, and that both phones are on the same Wi-Fi. If the other phone made a hotspot, scan its QR instead: the code alone cannot find it.")
	look_again.text = Lang.t("Try again")
	look_again.show()
	CrashLog.note("local game", "no game found for the code")


func _look_again() -> void:
	if continue_guest and not _in_code:
		_cont._begin_continue()
	elif join_only and _code != "" and not waiting:
		_search_code(_code)
	else:
		_start_looking()


# THE way into a game, whatever found the host (a beacon's answer, a typed code, a scanned QR, Continue, Rejoin): JoinGame.found(). What it says
# of the game goes to main.gd first (the game is picked, or its missing ROM asked for, or the save file resolved or made: join_game.gd join);
# `then` runs when the game is ready, and never when the player gave up there.
func _proceed(info: Dictionary) -> void:
	if continue_guest:
		var game := str(info.get("game", ""))
		var other_pair := JoinGame.clean_pair(str(info.get("pair", ""))) != "" and JoinGame.clean_pair(str(continue_plan.get("pair", ""))) != "" and JoinGame.clean_pair(str(info.pair)) != JoinGame.clean_pair(str(continue_plan.pair))
		if other_pair or (game != "" and str(continue_plan.get("game", "")) != "" and game != str(continue_plan.game)):
			join_status.text = ""
			wait_title.text = Lang.t("This code is for another game")
			wait_note.text = Lang.t("Scan the code of the game you are continuing.")
			wait_dots.hide()
			look_again.text = Lang.t("Try again")
			look_again.show()
			scan_button.visible = hotspot != null
			wait_box.show()
			main_box.hide()
			return
		if str(continue_plan.get("partner", "")) != "":
			info["name"] = str(continue_plan.partner) # the partner as this save file keeps it, so an older save is still matched by it
		if str(info.get("pair", "")) == "":
			info["pair"] = JoinGame.clean_pair(str(continue_plan.get("pair", ""))) # a host that sent none: the game this card is
	join_target = info
	if not continue_guest: # a Continue's waiting card stays as it is
		_code = str(info.get("room", ""))
		if join_only:
			wait_box.hide()
			main_box.show()
	if prepare_join.is_valid():
		prepare_join.call(info, _go_join.bind(info))
	else:
		_go_join(info)


# The join itself: the QR's Wi-Fi first (Android asks once), then its server and room; a typed code's server is the host that answered.
func _go_join(info: Dictionary) -> void:
	join_target = info
	if str(info.get("ssid", "")) != "" and hotspot:
		_wifi = {"ssid": info.ssid, "password": info.get("password", ""), "security": info.get("security", "")}
		_join_info = info
		join_status.text = Lang.t("Joining the Wi-Fi %s... (accept Android's prompt)") % info.ssid
		_wifi_held = true
		CrashLog.note("local game", "join QR: join the Wi-Fi")
		hotspot.join_wifi(info.ssid, info.get("password", ""), info.get("security", ""))
		return
	_join(str(info.get("server", "")), _keyed_room(info))


# The room a join asks for: the code ("*" = the host's only room) and the join secret the QR or the beacon gave, "CODE~KEY"
func _keyed_room(info: Dictionary) -> String:
	var code := str(info.get("room", ""))
	return Portal.with_key(code if code != "" else Portal.ANY_ROOM, str(info.get("key", "")))


# main.gd brings the screen back after the missing ROM was added: the same join, from the top
func resume(info: Dictionary) -> void:
	_proceed.call_deferred(info)


func _scan() -> void:
	if _blocked(): # before the Wi-Fi is joined, not after
		return
	if host_box != null and host_box.get_child_count() > 0: # scanning joins another phone's game: this one would end
		Notices.open("D30", self, {}, {"end": func():
			_host._end_hosting()
			_scan()})
		return
	join_status.text = Lang.t("Opening the scanner...")
	CrashLog.note("local game", "scan")
	_scan_open = true
	_scan_id += 1
	# a method, not a lambda: Godot drops a method's connection when this screen is freed, while a lambda would still run on the
	# freed screen when the timer fires (a crash: Back right after Scan)
	get_tree().create_timer(scan_patience_s).timeout.connect(_scan_watchdog.bind(_scan_id))
	hotspot.scan()


func _scan_watchdog(id: int) -> void:
	if id == _scan_id and _scan_open:
		_scan_open = false
		join_status.text = ""
		_scanner_problem("", "other")


# The scanner gave a text: a Wi-Fi code is joined from the app (Android asks the player to accept once).
func _on_scanned(text: String) -> void:
	_scan_id += 1
	_scan_open = false
	var w := QR.join_parse(text)
	if w.has("error"):
		join_status.text = ""
		Notices.open("D27", self, {"details": str(w.error)}, {"scan": _scan})
		return
	if str(w.server) != "" or str(w.room) != "": # a game's join QR: Wi-Fi, server and room in one go
		join_status.text = ""
		_proceed(w)
		return
	_wifi = {"ssid": w.ssid, "password": w.password, "security": w.security}
	join_status.text = Lang.t("Joining the Wi-Fi %s... (accept Android's prompt)") % w.ssid
	_wifi_held = true
	CrashLog.note("local game", "scanned: join the Wi-Fi")
	hotspot.join_wifi(w.ssid, w.password, w.security)


func _on_scan_failed(why: String) -> void:
	_scan_id += 1
	_scan_open = false
	join_status.text = ""
	if Notices.reason_code(why) != "cancelled": # the player closed the scanner: nothing to say
		_scanner_problem(Notices.reason_raw(why), Notices.reason_code(why))


# The camera scanner did not open or never answered: Notices offers Try again and Type the code (the fields below). `code` is the
# plugin's reason ("permission", "unsupported", "other", ...) and picks the wording; `raw` is what Android said, for the crash log.
func _scanner_problem(raw: String, code := "other") -> void:
	CrashLog.note("local game", "scanner problem: %s %s" % [code, raw])
	Notices.open("D26", self, {"code": code, "details": raw}, {"retry": _scan, "type": func(): (room_edit if join_only else server_edit).grab_focus()})


# On the host's Wi-Fi the host is the gateway: join its only room, no typing.
func _on_wifi_joined(gateway: String) -> void:
	_wifi_held = true
	CrashLog.note("local game", "Wi-Fi joined")
	if _cont_wifi: # Continue moved the phone back to the game's Wi-Fi: its search finds the host from here
		_cont_wifi = false
		_search_ms = Time.get_ticks_msec()
		return
	join_status.text = Lang.t("Joined the Wi-Fi.")
	if not _join_info.is_empty(): # a join QR: its own server and room, the gateway only when it named none
		var info := _join_info
		_join_info = {}
		_join(str(info.server) if str(info.server) != "" else "%s:%d" % [gateway, join_port], _keyed_room(info), _wifi)
		return
	_join("%s:%d" % [gateway, join_port], Portal.ANY_ROOM, _wifi)


func _on_wifi_failed(why: String) -> void:
	_wifi_held = false # the plugin already let it go
	if _cont_wifi: # the search ends on its own with "Scan <name>'s code"
		_cont_wifi = false
		return
	var code := Notices.reason_code(why)
	CrashLog.note("local game", "Wi-Fi failed: %s %s" % [code, Notices.reason_raw(why)])
	join_status.text = ""
	Notices.open("D28", self, {"code": code, "rejoin": _rejoining, "details": Notices.reason_raw(why)}, {
		"retry": _retry_wifi, "scan": _scan})


# Try again after a failed join: the same Wi-Fi (the scanned code's, or the saved pairing's) asked for again
func _retry_wifi() -> void:
	if _wifi.is_empty() or not hotspot:
		return
	join_status.text = Lang.t("Joining the Wi-Fi %s... (accept Android's prompt)") % _wifi.ssid
	_wifi_held = true
	hotspot.join_wifi(_wifi.ssid, _wifi.password, _wifi.security)


func _create_on_phone() -> void:
	_host._create_on_phone()


func _on_hotspot_failed(why: String) -> void:
	_host._on_hotspot_failed(why)


func _on_hotspot_stopped() -> void:
	_host._on_hotspot_stopped()


func _open_settings(page: String) -> void:
	_host._open_settings(page)


# The check's way in to the hotspot's answer, without the Android plugin
func _on_hotspot_started_for_check(ssid: String, password: String) -> void:
	_host._on_hotspot_started_for_check(ssid, password)


func _on_hotspot_started(ssid: String, password: String) -> void:
	_host._on_hotspot_started(ssid, password)


# What the host phone shows under its QR code. addrs: Portal.lan_addresses(), the hotspot's first; a phone that kept its home Wi-Fi
# also has that one's, and a partner on the same home Wi-Fi joins there with nothing to type (the waiting screen finds the host).
static func hotspot_lines(ssid: String, password: String, addrs: PackedStringArray) -> Array:
	var server := "%s:%d" % [addrs[0] if addrs.size() else "?", Portal.LOCAL_PORT]
	var lines := [
		Lang.t("1. The other player scans this code with the camera (Android or iPhone) to join this phone's Wi-Fi."),
		Lang.t("   Or by hand: network %s, password %s") % [ssid, password],
		Lang.t("2. Tap Start the game. On their portal: Local game > Scan to join. Nothing to type. If they scan first, their screen waits until you are in the game."),
		Lang.t("   (Without the scanner: Local game > Join, server %s and the room code shown on your game screen, or no code at all.)") % server,
	]
	if addrs.size() > 1:
		var home: PackedStringArray = []
		for a in addrs.slice(1):
			home.append("%s:%d" % [a, Portal.LOCAL_PORT])
		lines.append(Lang.t("   Already on the same home Wi-Fi as this phone? Local game > Join finds this game with the server field empty (or type %s).") % " / ".join(home))
	return lines


func _host_here() -> void:
	_host._host_here()


func _show_host(qr: Image, lines: Array) -> void:
	_host._show_host(qr, lines)


# The text the join QR holds for this host: Wi-Fi when there is one, the relay, the room, the game and the host's name (qr.gd join_text).
func join_info(ssid: String, password: String, server: String) -> Dictionary:
	return _host.join_info(ssid, password, server)


# New game's host screen: the room is made first (so the code on screen is real), then the big QR, the code under it and the wait.
func _show_room_host(ssid: String, password: String, server: String) -> void:
	_host._show_room_host(ssid, password, server)


func _start_hosted() -> void:
	_host._start_hosted()


func _label(text: String, variation := "") -> Label:
	var l := UI.label(text, variation)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART # a long Wi-Fi name has no spaces to wrap at: it breaks inside the word
	return l


func _button(text: String, on_press: Callable, kind := "") -> Button:
	var b := UI.button(text, on_press, kind)
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART # a long caption wraps: otherwise it sets the card's width and the two cards come out unequal
	return b


# ---- Continue, the guest's side ----


func _continue_failed() -> void:
	_cont._continue_failed()


