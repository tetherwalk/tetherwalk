# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const BetaScope := preload("res://beta_scope.gd")
const PhoneSeat := preload("res://phone_seat.gd")
const PhoneRow := preload("res://phone_row.gd")
const PhoneControl := preload("res://phone_control.gd")
const SlotStore := preload("res://slot_store.gd")

var failed := 0
var client: StreamPeerTCP = null
var got := PackedByteArray()
var pictures := 0


func ok(name: String, cond: bool, detail := "") -> void:
	print("PS %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func _init() -> void:
	BetaScope.active = false
	var a := {}
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else ""
	run(a)


# ---- the fake phone ----------------------------------------------------------------------------------------------------------

func masked(op: int, payload: PackedByteArray) -> PackedByteArray:
	var m := PackedByteArray([1, 2, 3, 4])
	var out := PackedByteArray([0x80 | op])
	var n := payload.size()
	out.append(0x80 | n) # every message here is under 126 bytes
	out.append_array(m)
	for i in n:
		out.append(payload[i] ^ m[i % 4])
	return out


func keys_frame(mask: int, seq: int) -> PackedByteArray:
	return masked(2, PackedByteArray([1, mask & 0xFF, (mask >> 8) & 0xFF, seq & 0xFF, (seq >> 8) & 0xFF]))


# Server frames (never masked): [[op, payload], ...]
func frames_of(b: PackedByteArray) -> Array:
	var out := []
	var i := 0
	while i + 2 <= b.size():
		var op := b[i] & 0x0F
		var n := b[i + 1] & 0x7F
		var o := i + 2
		if n == 126:
			n = (b[o] << 8) | b[o + 1]
			o += 2
		elif n == 127:
			n = int(b.decode_u64(o))
			o += 8
		if o + n > b.size():
			break
		out.append([op, b.slice(o, o + n)])
		i = o + n
	return out


func settle(ms: int, mask := -1, ack := true) -> void:
	var end := Time.get_ticks_msec() + ms
	var seq := 0
	while Time.get_ticks_msec() < end:
		await process_frame
		OS.delay_msec(4)
		if client == null:
			continue
		client.poll()
		if client.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			continue
		var n := client.get_available_bytes()
		if n > 0:
			var d := client.get_data(n)[1] as PackedByteArray
			got.append_array(d)
			if not ack:
				continue
			for f in frames_of(d):
				if f[0] == 2 and f[1].size() >= 10 and f[1][0] == 1: # a picture: ack it or the host sends no more than two
					pictures += 1
					client.put_data(masked(2, PackedByteArray([2, f[1][4], f[1][5], f[1][6], f[1][7]])))
		if mask >= 0:
			seq += 1
			client.put_data(keys_frame(mask, seq))


func phone_join(port: int, token: String) -> bool:
	client = StreamPeerTCP.new()
	client.connect_to_host("127.0.0.1", port)
	await settle(100)
	var origin := "http://127.0.0.1:%d" % port
	client.put_data(("GET /ws HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nOrigin: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n" % [port, origin]).to_utf8_buffer())
	await settle(200)
	client.put_data(masked(1, JSON.stringify({"t": "hello", "token": token}).to_utf8_buffer()))
	await settle(300)
	return got.get_string_from_ascii().contains("101")


# ---- the run -----------------------------------------------------------------------------------------------------------------

func run(a: Dictionary) -> void:
	var scratch := ProjectSettings.globalize_path("user://ps4-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	Seats.proc_dir = ""
	PhoneSeat.lan_ip = "127.0.0.1"
	var rom: String = a.get("rom", "")
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await process_frame
	if rom != "":
		var imported: Dictionary = first.library.import_file(rom)
		ok("rom_imported", imported.has("sha1"), str(imported))
		first.selected_rom = imported.get("sha1", "")

	# row 1: no phone
	var ps1: Node = first.phone_seat
	ok("no_phone_state_off", ps1.state() == "off", ps1.state())
	var box := VBoxContainer.new()
	root.add_child(box)
	PhoneRow.build(box, 1, func(): pass)
	ok("row_no_phone_offers_add_a_phone_player", box.find_child("PhoneAdd", true, false) != null and box.find_child("PhoneQuit", true, false) == null)
	ok("row_keeps_its_info_button_and_no_inline_text", _has_info(box))
	root.remove_child(box)
	box.free()
	ok("pure_state_names", PhoneSeat.state_for(false, false, false, false) == "off" and PhoneSeat.state_for(true, false, false, false) == "pairing"
		and PhoneSeat.state_for(true, true, false, false) == "joined" and PhoneSeat.state_for(true, true, false, true) == "playing" and PhoneSeat.state_for(true, false, true, true) == "lost")
	var big := Image.create(480, 320, false, Image.FORMAT_RGBA8)
	big.fill(Color(1, 0, 0))
	var small := PhoneSeat.fit(big)
	ok("fit_is_240x160_rgb8", small.get_width() == 240 and small.get_height() == 160 and small.get_format() == Image.FORMAT_RGB8)
	var tall := Image.create(100, 300, false, Image.FORMAT_RGBA8)
	tall.fill(Color(1, 1, 1))
	var lb := PhoneSeat.fit(tall)
	ok("fit_letterboxes_a_tall_view", lb.get_pixel(0, 80) == Color(0, 0, 0) and lb.get_pixel(120, 80) == Color(1, 1, 1))

	# row 2: pairing (the QR shown)
	var why := PhoneSeat.add_player(first)
	ok("add_player_starts", why == "", why)
	var shell: Control = TwoPlayers.active
	ok("shell_made_for_the_phone_seat", shell != null and shell.mains.size() == 2 and shell.mode == "phone", str(shell))
	var b: Node = shell.mains[1]
	var ps: Node = b.phone_seat
	ps.stage_auto = rom != ""
	await process_frame
	var ctl: Node = PhoneControl.instance
	ok("pairing_state", ps.state() == "pairing" and ctl.is_on(2), ps.state())
	ok("pairing_qr_is_up", _find_named(first, "phone_qr") != null or _find_named(root, "phone_qr") != null)
	ok("phone_seat_view_hidden_seat_1_has_the_window", not shell.views[1].visible and shell.views[0].visible)
	var box2 := VBoxContainer.new()
	root.add_child(box2)
	PhoneRow.build(box2, 2, func(): pass)
	ok("row_pairing_offers_quit_not_add", box2.find_child("PhoneQuit", true, false) != null and box2.find_child("PhoneAdd", true, false) == null and box2.find_child("PhoneConnect", true, false) != null)
	root.remove_child(box2)
	box2.free()

	# row 3: a phone joins
	var joined := await phone_join(ctl.server(2).port, ctl.server(2).token)
	ok("fake_phone_joined", joined and ctl.server(2).connected(), got.get_string_from_ascii().substr(0, 80))
	ok("joined_state", ps.state() in ["joined", "playing"], ps.state())
	await settle(200)
	ok("qr_closed_when_the_phone_joined", _find_named(root, "phone_qr") == null)

	# the virtual pad: over a panel the keys are ui_* actions pushed into the seat's viewport
	var probe := Node.new()
	var gs := GDScript.new()
	gs.source_code = "extends Node\nvar seen := []\nfunc _input(e):\n\tif e is InputEventAction:\n\t\tseen.append([str(e.action), e.pressed])\n"
	gs.reload()
	probe.set_script(gs)
	b.add_child(probe)
	if b.core == null:
		await settle(400, 0x80 | 0x01) # down + A
		await settle(300, 0)
		var seen: Array = probe.seen
		ok("virtual_pad_down_and_accept_pressed", ["ui_down", true] in seen and ["ui_accept", true] in seen, str(seen))
		ok("virtual_pad_releases", ["ui_down", false] in seen and ["ui_accept", false] in seen, str(seen))
		ok("virtual_pad_counted", ps.actions_sent >= 4, str(ps.actions_sent))
	probe.queue_free()

	# a key held in the game is not a new press for a panel that opens under it (its release would press the focused button)
	var fake := GDScript.new()
	fake.source_code = "extends Node\nvar core: Variant = 1\nvar panel_covered := false\nfunc seat_no():\n\treturn 2\nfunc _as_seat():\n\tpass\n"
	fake.reload()
	var stub := Node.new()
	stub.set_script(fake)
	root.add_child(stub)
	var held: Node = load("res://phone_seat.gd").new()
	held.main = stub
	held.set_process(false)
	root.add_child(held)
	held.set_process(false)
	await settle(150, 0x01)
	held._process(0.0)
	stub.panel_covered = true
	held._process(0.0)
	ok("held_game_key_is_no_press_over_a_new_panel", held.actions_sent == 0, str(held.actions_sent))
	held.queue_free()
	stub.queue_free()
	await settle(300, 0)

	if rom != "":
		await _play(shell, ps, b)

	# the phone drops with A held on a panel's button: the button lets go, and is not clicked
	var clicks := []
	var held_button := Button.new()
	held_button.pressed.connect(func(): clicks.append(1))
	if b.core == null:
		b.add_child(held_button)
		held_button.grab_focus()
		await settle(300, 0x01)
		ok("held_a_presses_the_button", held_button.get_draw_mode() == BaseButton.DRAW_PRESSED, str(held_button.get_draw_mode()))

	# row 5: phone lost (the socket dies, nobody pressed Disconnect)
	client.disconnect_from_host()
	await settle(500, -1, false)
	ok("phone_lost_state", ps.state() == "lost", ps.state())
	ok("phone_lost_holds_no_keys", ctl.mask_of(2) == 0)
	if held_button.is_inside_tree():
		ok("phone_lost_lets_the_held_button_go", held_button.get_draw_mode() != BaseButton.DRAW_PRESSED and clicks.is_empty() and held_button.has_focus(), "mode=%d clicks=%d" % [held_button.get_draw_mode(), clicks.size()])
	held_button.free()
	ok("phone_lost_seat_still_there", is_instance_valid(b) and shell.mains.size() == 2)

	# row 6: the phone comes back, then Disconnect
	var link_before: String = ctl.server(2).token
	var again := await phone_join(ctl.server(2).port, ctl.server(2).token)
	ok("phone_rejoins_after_loss", again and ctl.server(2).connected())
	ok("lost_cleared_on_rejoin", ps.state() in ["joined", "playing"], ps.state())
	ps.disconnect_phone()
	await settle(300, -1, false)
	ok("disconnect_drops_the_phone", not ctl.server(2).connected() and ps.state() == "pairing", ps.state())
	ok("disconnect_renews_the_link", ctl.server(2).token != link_before)
	ok("disconnect_keeps_the_seat_open_for_another_phone", ctl.is_on(2))

	# row 7: quit
	ps.quit_player()
	await process_frame
	ok("quit_state_off", ps.state() == "off" and not ctl.is_on(2), ps.state())
	ok("quit_back_to_the_two_halves", shell.mode == "split")
	ok("quit_ends_the_seat_game", b.core == null)
	var src := FileAccess.get_file_as_string("res://phone_seat.gd")
	ok("no_machine_names_or_color_literals", not src.contains("Color(") and not src.contains("lap" + "top") and not src.contains("tow" + "er"))

	print("PS done failed=%d" % failed)
	var code := 1 if failed > 0 else 0
	shell.quit_both()
	quit(code)


# Seat 1 picks its slot on the PC, the phone seat picks its own (the phone drives that screen), the shell pairs them; then pictures
# stream to the phone and its keys move the seat.
func _play(shell: Control, ps: Node, b: Node) -> void:
	var c: Node = PhoneControl.instance
	var a: Node = shell.mains[0]
	var end := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < end and a.slots_screen == null:
		await settle(50)
	ok("slot_pick_of_seat_1_opens_on_the_pc", a.slots_screen != null, ps.stage_note)
	if a.slots_screen == null:
		return
	a.slots_screen.play_slot.emit(1, SlotStore.KIND_TOGETHER)
	end = Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < end and b.slots_screen == null:
		await settle(50)
	ok("slot_pick_of_the_phone_seat_opens", b.slots_screen != null)
	if b.slots_screen == null:
		return
	b.slots_screen.play_slot.emit(1, SlotStore.KIND_TOGETHER)
	end = Time.get_ticks_msec() + 90000
	while Time.get_ticks_msec() < end and not shell.together():
		await settle(20)
	ok("paired_with_seat_1_over_loopback", shell.together(), "stage %s, %s" % [shell.stage, ps.stage_note])
	ok("playing_state", ps.state() == "playing", ps.state())
	pictures = 0
	await settle(2500)
	ok("fake_phone_gets_frames", pictures >= 10, str(pictures))
	await settle(1200, 0x10) # right held
	var keep: int = Seats.current
	Seats.current = 2 # the mask getter reads the seat that runs (main.gd marks it per frame)
	var mb: int = b.gamepad.mask
	Seats.current = 1
	var ma: int = a.gamepad.mask
	Seats.current = keep
	ok("phone_keys_reach_the_seat_pad", mb == 0x10 and ctl_mask(2) == 0x10, str(mb))
	ok("phone_keys_do_not_reach_seat_1", ma == 0 and ctl_mask(1) == 0, str(ma))
	ok("phone_keys_reach_the_core", b.core != null and b.core.run_lua("assert(emu:getKeys() & 0x10 ~= 0)"))
	await settle(400, 0)
	ok("released_keys_reach_the_core", b.core != null and b.core.run_lua("assert(emu:getKeys() == 0)"))
	ok("phone_seat_sound_goes_to_the_phone", c.sound_to_phone(2) or not c.server(2).sound_on)


func _find_named(n: Node, nm: String) -> Node:
	for ch in n.find_children("*", "", true, false):
		if ch.name == nm:
			return ch
	return null


func _has_info(n: Node) -> bool:
	for ch in n.find_children("*", "Button", true, false):
		if "info" in str(ch.name).to_lower() or ch.text == "i" or ch.text == "ⓘ":
			return true
	return false

func ctl_mask(seat: int) -> int:
	return int(PhoneControl.instance.mask_of(seat))
