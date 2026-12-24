# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "hide_codes" (run by `node portal/check.mjs ui`): every screen that draws a room code, a QR code, an address or
# the Wi-Fi name and password, with Settings "Hide codes on screen" off, on, and on with Show pressed.
# HIDE_DUMP=<file> writes what each screen reads with the switch off, to compare two trees. Keys are written as text so the same file runs
# against a tree without the switch.
extends "res://tests/ui/ui_base.gd"

const ROOM := "ZQ7K"
const SSID := "AndroidShare_77"
const PASS := "hunter2pw"
const SERVER := "192.0.2.77:8765"
const PIN := "73915"

var dump := PackedStringArray()


class FakePhone extends RefCounted:
	var code := PIN

	func link() -> String:
		return "http://192.0.2.77:8765/#" + PIN

	func plain_link() -> String:
		return "http://192.0.2.77:8765/"


# The phone server as the Settings row reads it
class FakeServer extends RefCounted:
	var ip := "192.0.2.77"
	var port := 8765
	var with_phone := false

	func connected() -> bool:
		return with_phone

	func running() -> bool:
		return true

	func phone_from() -> String:
		return "192.0.2.78"


class FakeControl extends Node:
	var s := FakeServer.new()

	func server(_seat: int) -> RefCounted:
		return s


# Every text a visible control under n can put on screen or read aloud; a secret field shows none of its letters
func texts(n: Node, out: PackedStringArray) -> PackedStringArray:
	if n is Control:
		if not n.is_visible_in_tree():
			return out
		var parts := [n.tooltip_text, n.accessibility_name, n.accessibility_description]
		if n is Label or n is Button:
			parts.append(n.text)
		if n is LineEdit:
			parts.append(n.placeholder_text)
			if not n.secret:
				parts.append(n.text)
		for t in parts:
			if t != "":
				out.append("%s: %s" % [n.get_class(), t])
		if n is TextureRect and n.texture is ImageTexture and n.texture.get_width() >= 80:
			out.append("<qr %d>" % n.texture.get_width())
	for c in n.get_children():
		texts(c, out)
	return out


func shows(n: Node) -> Button:
	for b: Button in n.find_children("ShowCodes", "Button", true, false):
		if b.is_visible_in_tree():
			return b
	return null


# The cover sits where the QR code was: the same middle, nothing of it beside
func covers_in_place(name: String, node: Node) -> void:
	for i in 3:
		await process_frame
	var covers := node.find_children("CodeCover", "Panel", true, false)
	ok(name + "_has_a_cover", not covers.is_empty())
	for c: Control in covers:
		var words := c.find_children("*", "Label", true, false)
		ok(name + "_cover_says_why_it_is_empty", words.size() == 1 and words[0].text.contains("Show") and c.get_global_rect().grow(1.0).encloses(words[0].get_global_rect()), str(words.map(func(l: Label) -> Rect2: return l.get_global_rect())))
		var place: Rect2 = (c.get_parent() as Control).get_global_rect()
		ok(name + "_cover_is_in_place", c.size.x > 20.0 and place.grow(1.0).encloses(c.get_global_rect()) and place.get_center().distance_to(c.get_global_rect().get_center()) < 1.5, "%s in %s" % [c.get_global_rect(), place])


# values: what must not be read while covered, and must be read once Show is pressed. qr: a QR code is on this screen.
# build: makes the screen (again, so each state is what a player opens) and returns the control to walk.
func screen(name: String, values: Array, qr: bool, build: Callable, has_show := true) -> void:
	UiPrefs.set_value("hide_codes", false)
	var node: Control = await build.call()
	await process_frame
	var off := "\n".join(texts(node, PackedStringArray()))
	dump.append("== %s\n%s" % [name, off])
	for v: String in values:
		ok("%s_off_reads_%s" % [name, v], off.contains(v), off)
	ok(name + "_off_has_no_show_button", shows(node) == null)
	UiPrefs.set_value("hide_codes", true)
	node = await build.call()
	await process_frame
	var on := "\n".join(texts(node, PackedStringArray()))
	for v: String in values:
		ok("%s_on_hides_%s" % [name, v], not on.contains(v), on)
	if qr:
		ok(name + "_on_has_no_qr", not on.contains("<qr "), on)
		await covers_in_place(name + "_on", node)
	if has_show:
		var b := shows(node)
		ok(name + "_on_has_show", b != null and b.text == "Show", on)
		if b != null:
			b.grab_focus()
			b.pressed.emit()
			await process_frame
			var open := "\n".join(texts(node, PackedStringArray()))
			for v: String in values:
				ok("%s_show_reads_%s" % [name, v], open.contains(v), open)
			if qr:
				ok(name + "_show_has_the_qr", open.contains("<qr "), open)
			var again := shows(node)
			ok(name + "_show_keeps_the_focus_and_says_hide", again != null and again.text == "Hide" and again.has_focus())
			if again != null:
				again.pressed.emit()
				await process_frame
				var closed := "\n".join(texts(node, PackedStringArray()))
				ok(name + "_hide_covers_again", values.all(func(v: String) -> bool: return not closed.contains(v)), closed)
				if qr:
					await covers_in_place(name + "_hide", node)
	UiPrefs.set_value("hide_codes", false)


func game_menu() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.core = FakeCore.new()
	main._game_screen()
	var open := func(page: String, local: bool) -> Control:
		if main.menu.visible:
			main.menu.hide()
		main._toggle_menu()
		main.status = {"partner": true, "in_room": true, "host": true, "room": ROOM}
		main.local_info = {"server": SERVER, "ssid": SSID, "password": PASS} if local else {}
		main.online_rooms = not local
		main.selected_rom = "0123456789abcdef0123456789abcdef01234567" # an invite link names a game
		main.server_text = ""
		main.menu_page = page
		main._fill_menu()
		return main.menu
	await screen("menu_first_page", [ROOM], false, open.bind("menu", false))
	await screen("menu_room_online", [ROOM], true, open.bind("room", false))
	await screen("menu_room_local", [ROOM, SSID, PASS, SERVER], true, open.bind("room", true))
	# Show does not outlive the page, and Copy goes on copying the real code
	UiPrefs.set_value("hide_codes", true)
	open.call("room", false)
	await process_frame
	var b := shows(main.menu)
	if b != null:
		b.pressed.emit()
	main._toggle_menu() # back to the first page
	await process_frame
	ok("menu_leaving_the_page_covers_again", not "\n".join(texts(main.menu, PackedStringArray())).contains(ROOM))
	open.call("room", false)
	await process_frame
	var copy := button(main.menu_box, "Copy code")
	DisplayServer.clipboard_set("")
	if copy != null:
		copy.pressed.emit()
	ok("copy_code_still_says_only_copied", copy != null and copy.text == "Copied", str(copy.text if copy != null else "no button"))
	main.menu.hide()
	main.local_info = {}
	var band: String = main.flow_ctl._status_text()
	ok("band_masks_the_room", not band.contains(ROOM) and band.contains("••••"), band)
	main.free()
	UiPrefs.set_value("hide_codes", false)


func local_page(join_only := false, host_only := false) -> Node:
	for c in root.get_children():
		if c is LocalGame:
			c.free()
	var s := LocalGame.new()
	s.net_file = "user://check_hide_codes_net.cfg"
	s.join_only = join_only
	s.host_only = host_only
	if host_only:
		s.reserve_room = func() -> String: return ROOM
	root.add_child(s)
	s.setup(func(): return "", func(_i): pass, SERVER, null)
	await process_frame
	return s


func local_screens() -> void:
	await screen("local_hotspot_host", [SSID, PASS], true, func():
		var s = await local_page()
		reveal(s, s.host_box)
		s._on_hotspot_started(SSID, PASS)
		s._host._net = "" # the hotspot, whatever networks this machine is on
		s._host._present()
		return s)
	await screen("local_room_host", [ROOM, SSID, PASS], true, func():
		var s = await local_page(false, true)
		reveal(s, s.host_box)
		s._show_room_host(SSID, PASS, SERVER)
		return s)
	await screen("local_virtual_network", ["192.0.2.66"], false, func():
		var s = await local_page()
		reveal(s, s.host_box)
		s._on_hotspot_started(SSID, PASS)
		for c in s.host_box.find_children("host_choice", "", false, false):
			c.free()
		s._host._net = "wg0"
		s._host._add_choice([{"name": "", "addresses": ["192.0.2.50"]}, {"name": "wg0", "addresses": ["192.0.2.66"]}])
		return s)
	await screen("local_waiting", [SERVER.get_slice(":", 0)], false, func():
		var s = await local_page()
		s._join(SERVER, ROOM)
		s.set_process(false)
		return s)


# The page's own flow decides what is visible; this walks one part of it, so its parents are shown
func reveal(s: Node, part: Node) -> void:
	var p := part
	while p != s:
		if p is CanvasItem:
			p.show()
		p = p.get_parent()


# The typed fields: their letters are dots while covered
func field(name: String, value: String, build: Callable) -> void:
	await screen(name, [value], false, build)


func typed_fields() -> void:
	var made := func(join_only: bool, pick: Callable) -> Callable:
		return func():
			var s = await local_page(join_only)
			var edit: LineEdit = pick.call(s)
			edit.text = ROOM
			reveal(s, edit)
			return s
	await field("join_room_field", ROOM, made.call(false, func(s): return s.room_edit))
	await field("join_only_code_field", ROOM, made.call(true, func(s): return s.room_edit))
	await field("join_only_far_field", ROOM, made.call(true, func(s): return s.far_edit))


# The waiting card, after a code was typed: looking for the game, and every way of not finding it. FAR stands for a host on a virtual network.
const FAR := "100.64.0.9"

func waiting_card() -> void:
	var nets := [{"name": "tailscale0", "addresses": ["100.64.0.7"]}]
	var page := func(plan := {}):
		var s = await local_page(true)
		s.set_process(false)
		s.ifaces_of = func() -> Array: return nets
		s.find_port = 0
		s.continue_plan = plan
		s.continue_guest = not plan.is_empty()
		return s
	await screen("search_code", [ROOM], false, func():
		var s = await page.call()
		s._search_code(ROOM)
		s.set_process(false)
		return s)
	await screen("search_far", [ROOM, FAR], false, func():
		var s = await page.call()
		(s.find_child("far_box", true, false) as Control).show() # a folded box is not in use
		s.far_edit.text = FAR
		s._search_code(ROOM)
		s.set_process(false)
		return s)
	await screen("search_failed", [ROOM], false, func():
		var s = await page.call()
		s._search_code(ROOM)
		s._search_failed()
		return s)
	await screen("search_far_failed", [FAR], false, func():
		var s = await page.call()
		(s.find_child("far_box", true, false) as Control).show() # a folded box is not in use
		s.far_edit.text = FAR
		s._search_code(ROOM)
		s._search_failed()
		return s)
	for seen in ["refused", "denied", "old"]:
		await screen("far_" + seen, [FAR], false, func():
			var s = await page.call()
			s._search_code(ROOM)
			s._far_host = FAR
			s._find = LocalGame.LanFind.new(0, 0, PackedStringArray(), ROOM)
			s._find.tcp_state = seen
			s._search_failed()
			return s)
	await screen("continue_far_failed", [FAR], false, func():
		var s = await page.call({"role": "guest", "partner": "Ana", "pair": "", "addr": FAR + ":7777", "hotspot": false, "game": ""})
		s._cont._begin_continue()
		s._continue_failed()
		s.set_process(false)
		return s)
	await screen("given_up_far", [FAR], false, func():
		var s = await page.call()
		s._look_host = {"host": FAR, "port": 1, "room": "", "key": ""}
		s._last_look = {"state": "unreachable"}
		s.main_box.hide()
		s.wait_box.show()
		s._give_up()
		return s)
	var home = await page.call()
	home._look_host = {"host": "192.168.1.23", "port": 1, "room": "", "key": ""}
	home._last_look = {"state": "unreachable", "why": "Looking for the host at 192.168.1.23:1."}
	UiPrefs.set_value("hide_codes", true)
	ok("dialog_details_hide_the_address", not home._covered_why().contains("192.168.1.23"), home._covered_why())
	UiPrefs.set_value("hide_codes", false)
	ok("dialog_details_say_the_address", home._covered_why().contains("192.168.1.23"), home._covered_why())


func lobby_screens() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var relay := "tls://relay.example.org"
	var invited := func() -> Control:
		main.lobby.hide()
		main.lobby.show()
		main.online_rooms = true
		main.link_invite = {"room": ROOM, "players": 2, "game": "x", "relay": relay}
		reveal(main.lobby, main.link_invite_label)
		reveal(main.lobby, main.room_edit)
		main.room_edit.text = ROOM
		main.lobby_ctl._refresh_invite()
		return main.lobby
	await screen("lobby_invitation", [ROOM, "relay.example.org"], false, invited)
	main.free()


func settings_and_phone() -> void:
	var obs: Node = load("res://obs_control.gd").new()
	root.add_child(obs) # the OBS page's controller, as main.gd makes it
	obs.setup(ConfigFile.new(), "user://check_hide_codes_obs.cfg")
	var s := Settings.new()
	var sc := SettingsScreen.new()
	root.add_child(sc)
	var cfg := ConfigFile.new()
	cfg.set_value("portal", "server", SERVER)
	cfg.set_value("portal", "local_server", "192.0.2.88:7000")
	sc.setup(s, cfg, "user://check_hide_codes_set.cfg", {}, false)
	var network := func() -> Control:
		sc.show_page("Controller")
		sc.show_page("Network")
		for n in ["LocalServerEdit", "ServerEdit"]:
			var p: Node = sc.find_child(n, true, false)
			while p != null and p != sc:
				p.show()
				p = p.get_parent()
		return sc
	await screen("settings_servers", ["192.0.2.88"], false, network)
	# the switch is one preference, in the three places
	for where: Array in [["General", "ctl_hide_codes"], [SettingsScreen.PAGE_OVERLAYS, "HideCodesStream"], [SettingsScreen.PAGE_OBS, "HideCodesObs"]]:
		UiPrefs.set_value("hide_codes", false)
		sc.show_page("Controller")
		sc.show_page(where[0])
		await process_frame
		var found := sc.find_child(where[1], true, false)
		var cb: CheckBox = found if found is CheckBox else (found.find_children("*", "CheckBox", true, false).front() if found != null else null)
		ok("switch_on_%s" % str(where[0]).to_snake_case(), cb != null and not cb.button_pressed)
		if cb != null:
			cb.button_pressed = true
			ok("switch_on_%s_sets_the_preference" % str(where[0]).to_snake_case(), UiPrefs.get_value("hide_codes") == true)
	UiPrefs.set_value("hide_codes", true)
	for id: String in ["D14", "D15"]:
		var d := Notices.open(id, sc, {"room": ROOM})
		var said := "\n".join(texts(d, PackedStringArray())) if d != null else ""
		ok("notice_%s_masks_the_room" % id, said.contains("••••") and not said.contains(ROOM), said)
		if d != null:
			d.free()
	UiPrefs.set_value("hide_codes", false)
	sc.free()
	await screen("phone_qr", ["192.0.2.77", PIN], true, func():
		var box: Control = load("res://phone_row.gd").qr_content(FakePhone.new())
		root.add_child(box)
		return box)
	# The row in Settings says the same address without opening the QR screen
	var Control_ = load("res://phone_control.gd")
	var was: Node = Control_.instance
	var fake := FakeControl.new()
	Control_.instance = fake
	for with_phone: bool in [false, true]:
		fake.s.with_phone = with_phone
		await screen("phone_row_%s" % ("connected" if with_phone else "waiting"), ["192.0.2.78" if with_phone else "192.0.2.77:8765"], false, func():
			var box := VBoxContainer.new()
			root.add_child(box)
			load("res://phone_row.gd").build(box, 0, func(): pass)
			return box)
	Control_.instance = was
	fake.free()


# What a screen's helper is made of: it keeps the cover, and its part names the helper itself
class Holder extends RefCounted:
	var cover = load("res://code_cover.gd").new()
	var room := ROOM

	func fill(label: Label) -> void:
		cover.text(label, func(c: RefCounted) -> String: return c.mask(room))


# A helper whose screen is gone goes too: the cover kept the part, and the part the helper, so every game left its menu in memory
func cover_lets_go() -> void:
	var holder := Holder.new()
	var gone: WeakRef = weakref(holder)
	var label := Label.new()
	root.add_child(label)
	holder.fill(label)
	holder = null
	await process_frame
	ok("cover_keeps_a_live_part", gone.get_ref() != null and label.text == ROOM, label.text)
	label.queue_free()
	for i in 3:
		await process_frame
	ok("cover_lets_go_of_a_closed_screen", gone.get_ref() == null, "still in memory")


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	await cover_lets_go()
	await game_menu()
	await local_screens()
	await typed_fields()
	await waiting_card()
	await lobby_screens()
	await settings_and_phone()
	if OS.get_environment("HIDE_DUMP") != "":
		FileAccess.open(OS.get_environment("HIDE_DUMP"), FileAccess.WRITE).store_string("\n".join(dump))
	finish_run()
