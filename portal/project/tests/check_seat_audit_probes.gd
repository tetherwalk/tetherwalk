# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const BetaScope := preload("res://beta_scope.gd")
const PhoneSeat := preload("res://phone_seat.gd")
const PhoneControl := preload("res://phone_control.gd")
const SlotStore := preload("res://slot_store.gd")
const Lang := preload("res://lang.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const UI := preload("res://ui.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")

var failed := 0
var client: StreamPeerTCP = null
var got := PackedByteArray()


func ok(name: String, cond: bool, detail := "") -> void:
	print("N12 %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 400)])
	if not cond:
		failed += 1


func _initialize() -> void:
	BetaScope.active = false
	OS.set_environment("COOP_PORTAL_LANG", "en") # the checks read English texts
	var a := {}
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else ""
	var scratch := ProjectSettings.globalize_path("user://n12-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	Seats.proc_dir = ""
	PhoneSeat.lan_ip = "127.0.0.1"
	match str(a.get("case", "")):
		"s1":
			case_s1()
		"s4":
			case_s4()
		"s3":
			case_s3(str(a.get("rom", "")))
		_:
			print("N12 done failed=1 (no --case)")
			quit(1)


func frames(n: int) -> void:
	for i in n:
		await process_frame


func finish() -> void:
	print("N12 done failed=%d" % failed)
	Seats.release()
	Seats.current = 0
	quit(1 if failed > 0 else 0)


func case_s1() -> void:
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await frames(2)
	# every other seat is held: were the phone's window still opened, it would say "full" here instead of starting a process
	for n in range(1, Seats.MAX + 1):
		if not Seats.taken(n):
			DirAccess.make_dir_recursive_absolute(Seats.base.path_join(Seats.DIR))
			var f := FileAccess.open(Seats.lock_path(n), FileAccess.WRITE)
			f.store_string("%d n12-%d" % [OS.get_process_id(), n])
			f.close()
	var game := RefCounted.new() # stands for the running core: add_player only asks whether there is one
	first.core = game
	first.relay = null # an online game, or a Local game joined as a client: nothing listens on this device's Local port
	var why: String = PhoneSeat.add_player(first)
	ok("s1_no_hosted_game_refused", why == "not_hosting", "add_player said %s" % why)
	ok("s1_reason_text", PhoneSeat.note_text("not_hosting") != PhoneSeat.note_text("?"), PhoneSeat.note_text("not_hosting"))
	ok("s1_no_shell_opened", TwoPlayers.active == null)
	first.core = null
	for n in range(2, Seats.MAX + 1):
		DirAccess.remove_absolute(Seats.lock_path(n))
	finish()


func screen_in(n: Node) -> Control:
	for ch in n.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("settings_screen.gd"):
			return ch
	return null


func texts(n: Node, out: Array) -> Array:
	if "text" in n and n.text is String and n.is_inside_tree():
		out.append(n.text)
	for ch in n.get_children():
		texts(ch, out)
	return out


func case_s4() -> void:
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await process_frame
	TwoPlayers.enter(first)
	var shell: Control = TwoPlayers.active
	await frames(2)
	var second: Node = shell.mains[1]
	second._as_seat() # seat 2 speaks German, seat 1 English
	Lang.set_code("de")
	var de_note: String = Lang.t("Game controllers, by USB or Bluetooth (pair them in the system first). Only this device: nothing here is sent to the game or to your partner.")
	var de_place: String = Lang.t("Place the overlays")
	Seats.current = 0

	# A: a controller comes or goes (the engine's signal runs with no seat set) while seat 2's Settings > Controller is open
	second._as_seat()
	second._open_settings("Controller")
	await frames(4)
	var s2 := screen_in(second)
	Seats.current = 0
	second.gamepad.changed.emit()
	var after := texts(s2.controller_box, [])
	var win := after.filter(func(t): return t.contains("Fenster") or t.contains("window"))
	ok("s4_pad_change_keeps_seat2_language", after.has(de_note), "the Controller page was rebuilt in another seat's language")
	ok("s4_pad_change_keeps_seat2_window_number", str(win).contains("2"), str(win))
	ok("s4_seat_restored_after_pad_change", Seats.current == 0, "Seats.current=%d" % Seats.current)
	s2.queue_free()
	await frames(2)

	# B: seat 2's pad presses "Reset to defaults" on Overlays (the page refills with call_deferred), routed as the shell routes it
	second._as_seat()
	second._open_settings("Overlays")
	await frames(4)
	s2 = screen_in(second)
	var reset: Button = s2.find_child("reset_overlays", true, false)
	shell.router.pad_seat[7] = 1
	reset.grab_focus()
	Seats.current = 0
	await frames(2)
	for pressed in [true, false]:
		var ev := InputEventAction.new()
		ev.action = "ui_accept"
		ev.pressed = pressed
		Seats.current = 2 # two_players.gd _input: current = seat, push_input, current = 0
		(shell.inputs[1] as Viewport).push_input(ev)
		Seats.current = 0
		await frames(1)
	await frames(4)
	for d in ChoiceDialog.pending(): # the reset asks first
		if d.name == "reset_overlays_dialog":
			Seats.current = 2
			(d.find_child("ok", true, false) as Button).pressed.emit()
			Seats.current = 0
	await frames(4)
	var ov := texts(s2, [])
	ok("s4_overlays_reset_refills_in_seat2_language", ov.has(de_place) and not ov.has("Place the overlays"), "de=%s en=%s" % [ov.has(de_place), ov.has("Place the overlays")])
	s2.queue_free()
	await frames(2)

	# C: seat 2 asked for reduced motion, seat 1 did not; a dialog opened by seat 2's press (its entrance is deferred) does not animate
	second._as_seat()
	UiPrefs.write_in("ui", "reduce_motion", true)
	first._as_seat()
	UiPrefs.write_in("ui", "reduce_motion", false)
	Seats.current = 2
	var dlg: Control = UI.choice("t", "b", [{"text": "OK", "kind": "primary", "cancel": true}], {"name": "n12_dialog", "owner": second})
	Seats.current = 0
	await frames(1)
	var panel: Control = dlg.panel
	ok("s4_dialog_uses_seat2_reduce_motion", panel.modulate.a == 1.0 and panel.scale == Vector2.ONE, "modulate.a=%s scale=%s" % [panel.modulate.a, panel.scale])
	dlg.queue_free()
	await frames(1)
	second._as_seat()
	UiPrefs.write_in("ui", "reduce_motion", false)
	Seats.current = 0
	for m in shell.mains:
		m.core = null
	finish()


func masked(op: int, payload: PackedByteArray) -> PackedByteArray:
	var m := PackedByteArray([1, 2, 3, 4])
	var out := PackedByteArray([0x80 | op])
	out.append(0x80 | payload.size()) # every message here is under 126 bytes
	out.append_array(m)
	for i in payload.size():
		out.append(payload[i] ^ m[i % 4])
	return out


func settle(ms: int) -> void:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		await process_frame
		OS.delay_msec(4)
		if client == null:
			continue
		client.poll()
		if client.get_status() == StreamPeerTCP.STATUS_CONNECTED and client.get_available_bytes() > 0:
			got.append_array(client.get_data(client.get_available_bytes())[1])


func phone_join(port: int, token: String) -> bool:
	got = PackedByteArray()
	client = StreamPeerTCP.new()
	client.connect_to_host("127.0.0.1", port)
	await settle(100)
	client.put_data(("GET /ws HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nOrigin: http://127.0.0.1:%d\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n" % [port, port]).to_utf8_buffer())
	await settle(200)
	client.put_data(masked(1, JSON.stringify({"t": "hello", "token": token}).to_utf8_buffer()))
	await settle(300)
	return got.get_string_from_ascii().contains("101")


func wait_for(cond: Callable, ms: int) -> bool:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		if cond.call():
			return true
		await settle(50)
	return cond.call()


func seats_line(shell: Control) -> String:
	var out := []
	for i in shell.mains.size():
		var m: Node = shell.mains[i]
		out.append("s%d core=%s in_room=%s slot=%d" % [i + 1, m.core != null, m.status.get("in_room", false), m.playing_slot])
	return "stage=%s | %s" % [shell.stage, " | ".join(out)]


func case_s3(rom: String) -> void:
	if rom == "" or not FileAccess.file_exists(rom):
		print("N12 s3 skipped: no --rom")
		finish()
		return
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await process_frame
	var imported: Dictionary = first.library.import_file(rom)
	first.selected_rom = imported.get("sha1", "")
	TwoPlayers.enter(first)
	var shell: Control = TwoPlayers.active
	await settle(100)
	shell.router.pad_seat[9001] = 1 # seat 2 is a pad player
	var why: String = PhoneSeat.add_player(first) # the phone takes seat 3, added for it
	ok("s3_phone_takes_seat3", why == "" and shell.mains.size() == 3 and shell.is_phone_seat(2), "add=%s seats=%d" % [why, shell.mains.size()])
	if shell.mains.size() < 3:
		finish()
		return
	var ps: Node = shell.mains[2].phone_seat
	var ctl: Node = PhoneControl.instance
	await settle(100)
	var joined := await phone_join(ctl.server(ps.seat_no()).port, ctl.server(ps.seat_no()).token)
	ok("s3_phone_joined", joined)
	var s1: Node = shell.mains[0]
	var b: Node = shell.mains[2]
	var asked1 := await wait_for(func(): return s1.slots_screen != null or b.slots_screen != null, 5000)
	ok("s3_seat1_picks_first", asked1 and s1.slots_screen != null and b.slots_screen == null, "seat1 screen=%s phone seat screen=%s" % [s1.slots_screen != null, b.slots_screen != null])
	if s1.slots_screen != null:
		s1.slots_screen.play_slot.emit(1, SlotStore.KIND_TOGETHER)
		await wait_for(func(): return b.slots_screen != null, 5000)
	if b.slots_screen != null:
		b.slots_screen.play_slot.emit(1, SlotStore.KIND_TOGETHER)
	var all := await wait_for(func(): return shell.all_in_room(), 90000)
	ok("s3_three_seats_in_room", all and shell.stage == "together", seats_line(shell))
	var slots_ok := true
	for m in shell.mains:
		slots_ok = slots_ok and m.playing_slot > 0
	ok("s3_every_seat_has_a_slot", slots_ok, seats_line(shell))
	print("N12 s3 state: " + seats_line(shell))
	for m in shell.mains:
		if m.core != null:
			m._as_seat()
			m._quit_to_lobby()
	Seats.current = 0
	for k in ctl.servers.keys():
		ctl.close(k)
	client = null
	print("N12 done failed=%d" % failed)
	shell.quit_both()
