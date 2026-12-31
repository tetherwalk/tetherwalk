# SPDX-License-Identifier: GPL-3.0-or-later

# Continuing a together game from the Local game screen: the host reopens its room and waits for the partner, the guest looks for that
# host on the network. Created by local_game.gd, which keeps the state and delegates here.
extends RefCounted

const InviteLink := preload("res://invite_link.gd")
const CrashLog := preload("res://crash_log.gd")
const JoinGame := preload("res://join_game.gd")
const LanFind := preload("res://lan_find.gd")
const Lang := preload("res://lang.gd")
const Portal := preload("res://portal.gd")
const UI := preload("res://ui.gd")

var scr # the screen this helper works for


func _init(screen) -> void:
	scr = screen


# Looks for the host of this game: its beacon answers a find keyed on the pair id (the only answer that carries the room's current key; the key of
# the last session is never sent), else the player
# scans (a phone hotspot) or types the code. Bounded: after find_limit_s the card says nobody is there and offers Try again.
func _begin_continue() -> void:
	var partner = str(scr.continue_plan.get("partner", ""))
	var pair = str(scr.continue_plan.get("pair", ""))
	scr._in_code = false
	scr.continuing = true
	scr._cont_probe = null
	scr._cont_addr_tried = false
	scr._search_ms = Time.get_ticks_msec()
	scr._stop_finding()
	scr.main_box.hide()
	scr.wait_box.show()
	scr.fail.clear()
	scr.wait_title.text = JoinGame.waiting_text(partner)
	scr.wait_note.text = Lang.t("Looking for the game on this Wi-Fi")
	scr.wait_host.text = ""
	scr.wait_dots.show()
	scr.join_game.hide()
	scr.look_again.hide()
	scr.wait_help.hide()
	scr.scan_button.hide()
	scr.code_button.hide()
	_address_row().hide()
	if scr.hotspot != null and bool(scr.continue_plan.get("hotspot", false)):
		scr.wait_title.text = JoinGame.scan_title(partner)
		scr.fail.show_steps(JoinGame.scan_steps(partner))
		scr.scan_button.show()
		if saved_wifi_matches(scr.pairing, str(scr.continue_plan.get("addr", ""))): # the phone goes back to the game's Wi-Fi by itself
			scr._cont_wifi = true
			scr._wifi_held = true
			CrashLog.note("local game", "continue: join the saved Wi-Fi")
			scr.hotspot.join_wifi(str(scr.pairing.ssid), str(scr.pairing.get("password", "")), str(scr.pairing.get("security", "")))
	if scr.find_port > 0 and pair != "":
		var to: PackedStringArray = scr.find_to if not scr.find_to.is_empty() else LanFind.targets(Portal.lan_addresses())
		var last := str(scr.continue_plan.get("addr", "")).get_slice(":", 0) # also asked directly: a virtual network carries no broadcast
		if (Portal.is_private_ipv4(last) or Portal.is_virtual_ipv4(last)) and not last in to:
			to.append(last)
		scr._find = LanFind.new(scr.find_port, scr.join_port, to, "", pair)
		scr._find.find_word = str(scr.continue_plan.get("find", ""))
		var saved := Portal.parse_server(str(scr.continue_plan.get("addr", "")))
		if not saved.has("error") and str(saved.host).is_valid_ip_address():
			scr._find.direct = str(saved.host) # asked over TCP too when UDP stays quiet
			scr._find.direct_port = int(saved.port)
	else: # no pair id (an old save file): there is no beacon ask to make
		scr._search_ms -= int(scr.find_limit_s * 1000.0) + 1 # nothing to look with: the answer is the card below
	CrashLog.note("local game", "continue: looking for the host")
	scr.set_process(true)


# The field for a host whose address changed, above Try again; made when first needed
func _address_row() -> Control:
	var row: Control = scr.wait_box.find_child("address_row", true, false)
	if row != null:
		return row
	row = BoxContainer.new() # one line where the view is short (local_game.gd _fit_width)
	row.name = "address_row"
	row.vertical = scr.size.y >= scr.SHORT_VIEW
	row.add_theme_constant_override("separation", 12)
	var edit := UI.edit(Lang.t("Host's address"))
	edit.name = "new_address"
	UI.speak(edit, Lang.t("Host's address"))
	var go := func() -> void:
		var srv := Portal.parse_server(InviteLink.parse_far(edit.text).get("addr", edit.text)) # the host may send the whole link
		if srv.has("error"):
			scr.wait_note.text = str(srv.error)
			return
		scr.continue_plan["addr"] = Portal.join_address(srv.host, srv.port)
		_begin_continue()
	edit.text_submitted.connect(func(_t): go.call())
	var field := UI.capped(edit, scr.TEXT_MAX)
	field.size_flags_stretch_ratio = 2.0
	row.add_child(field)
	scr.cover.secret(edit)
	row.add_child(UI.capped(UI.button(Lang.t("Look at this address"), go), scr.TEXT_MAX))
	var column: Node = scr.wait_buttons.get_parent() # not wait_box: the card draws its children on top of each other
	column.add_child(row)
	column.move_child(row, scr.wait_buttons.get_index())
	return row


## The saved pairing (cfg local_pair) is the one of this game when it holds a Wi-Fi and the same server as the game's saved address
static func saved_wifi_matches(pairing: Dictionary, addr: String) -> bool:
	return addr != "" and str(pairing.get("ssid", "")) != "" and str(pairing.get("server", "")) == addr


func _poll_continue() -> void:
	var now := Time.get_ticks_msec()
	scr.wait_dots.text = scr.dots(now)
	if scr._find != null:
		var at = scr._find.poll(now)
		if at != "":
			_continue_found(Portal.join_address(at, scr._find.found_port), scr._find.found_room, scr._find.found_key, scr._find.found_gname, scr._find.found_find)
			return
	# a long line is still answering: the question is out, so the search lasts until that ask ends (lan_find.gd)
	if now - scr._search_ms > int(scr.find_limit_s * 1000.0) and not (scr._find != null and scr._find.answer_pending()):
		scr._continue_failed()


func _continue_found(server: String, room: String, key := "", gname := "", word := "") -> void:
	scr.continuing = false
	scr._cont_probe = null
	scr._stop_finding()
	CrashLog.note("local game", "continue: the host answered")
	scr._proceed(JoinGame.found(server, room, key, str(scr.continue_plan.get("pair", "")), str(scr.continue_plan.get("partner", "")), str(scr.continue_plan.get("game", "")), "", gname, word))


func _continue_failed() -> void:
	scr.continuing = false
	scr._cont_probe = null
	var seen: String = scr._find.tcp_state if scr._find != null else ""
	scr._stop_finding()
	var partner = str(scr.continue_plan.get("partner", ""))
	scr.wait_dots.hide()
	var title := JoinGame.not_found_title(partner)
	var steps := JoinGame.not_found_steps(partner)
	if scr.hotspot != null and bool(scr.continue_plan.get("hotspot", false)):
		title = JoinGame.scan_title(partner)
		steps = JoinGame.scan_steps(partner)
	var saved := Portal.parse_server(str(scr.continue_plan.get("addr", "")))
	var far: bool = not saved.has("error") and scr.is_far(str(saved.host), scr.ifaces_of.call())
	if not far and not saved.has("error") and not bool(scr.continue_plan.get("hotspot", false)) and seen in ["old", "denied", "quiet"]: # on the same Wi-Fi too: that address answered, and this is how
		scr._say_far_fail(str(saved.host), seen, true)
	elif far:
		# the last host was on a virtual network: say why, and ask for nothing but its address in case it changed
		scr._say_far_fail(str(saved.host), seen, true, "", [Lang.t("If the host's address has changed, type the new one.")] if seen == "" else [])
		if seen == "":
			_address_row().show()
	else:
		scr.wait_title.text = title
		scr.fail.show_steps(steps)
	scr.scan_button.visible = scr.hotspot != null
	scr.code_button.show()
	scr.look_again.text = Lang.t("Try again")
	scr.look_again.show()
	scr.wait_help.visible = scr.open_help.is_valid()
	scr._reach_first_button()
	CrashLog.note("local game", "continue: host not found")


# The last way: the typed code, as in Join with a code (the save file is still the same one)
func _type_code() -> void:
	if scr.code_box == null: # the Local game page: its own server and code fields are the code step
		scr._cancel_wait()
		scr.server_edit.grab_focus()
		return
	scr._in_code = true
	scr._code = ""
	scr.continuing = false
	scr.wait_box.hide()
	scr.code_box.show()
	scr.main_box.show()
	scr.room_edit.grab_focus()


# Cancel on the waiting card: a Continue leaves the screen, any other wait goes back to its page
func _wait_cancel() -> void:
	if scr.continue_guest and not scr._in_code and not scr._rejoining:
		scr._back()
	else:
		scr._cancel_wait()
