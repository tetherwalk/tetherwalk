# SPDX-License-Identifier: GPL-3.0-or-later

# Scripted actions for the smoke runs on a device or an emulator (--smoke arguments): press keys, save and resume,
# checkpoints, the games list, voice chat and gamepad probes. Each prints `SMK-` lines the runner reads from the log;
# none of it runs in a normal session.
# A RefCounted controller owned by main.gd (the `*_ctl` members): `shell` is the main Control, and the state it works on is
# read and written as `shell.<member>`.

extends RefCounted

const LocalGame := preload("res://local_game.gd")
const Portal := preload("res://portal.gd")
const Seats := preload("res://seats.gd")
const SettingsScreen := preload("res://settings_screen.gd")
const Smoke := preload("res://smoke.gd")
const VoicePerm := preload("res://voice_perm.gd")
const VoicePrefs := preload("res://voice_prefs.gd")

var shell # main.gd: owns this controller and holds the state it works on


func _init(main) -> void:
	shell = main


# the device smoke drives the Local game's host path from a launch flag (smoke.gd); a player never sets it.
# Test-only (smoke.gd): a line every 3 s with what the client reports, so a script can tell the seat is in a room and the game moves on.
func _smoke_heartbeat() -> void:
	while shell.is_inside_tree():
		await shell.get_tree().create_timer(3.0).timeout
		print("[smoke] hb in_room=%s paused=%s core=%s ticks=%d" % [shell.status.get("in_room", false), shell.app_paused, shell.core != null, Engine.get_process_frames()])

# One key press of the smoke: [mask, hold seconds, gap seconds], through the seat's own set_keys path in _process.
func _smoke_press(step: Array) -> void:
	shell._smoke_keys = int(step[0])
	await shell.get_tree().create_timer(float(step[1])).timeout
	shell._smoke_keys = 0
	await shell.get_tree().create_timer(float(step[2])).timeout

# Runs a Lua line in the core and returns the "SMK-" line it logged (the game runs on in _process meanwhile).
func _smoke_ask(lua: String) -> String:
	shell._smoke_line = ""
	shell.core.run_lua(lua)
	for i in 40:
		await shell.get_tree().create_timer(0.25).timeout
		if shell._smoke_line != "":
			break
	print("[smoke] " + shell._smoke_line)
	return shell._smoke_line

# save-make plays START > SAVE in a solo game and save-resume presses A to CONTINUE from the power-on screen; each prints the
# fingerprint (overworld, money, position) of the game it ends in. Nothing else: no shortcut writes the save.
func _smoke_save(act: String, args: PackedStringArray) -> void:
	await shell.get_tree().create_timer(2.0).timeout
	print("[smoke] %s: rom=%s" % [act, shell.selected_rom])
	shell.play_ctl._play("", "", false, true)
	if shell.core == null:
		print("[smoke] %s: no game started" % act)
		return
	shell._smoke_keys = 0
	_smoke_heartbeat()
	await shell.get_tree().create_timer(6.0).timeout
	if act == "save-make":
		var st := Smoke.state_path(args)
		if st != "":
			await _smoke_ask(Smoke.load_state_lua(st))
			await shell.get_tree().create_timer(3.0).timeout
		await _smoke_ask(Smoke.set_money_lua())
		await _smoke_ask(Smoke.fingerprint_lua("SMK-PRE"))
		for step in Smoke.save_steps():
			await _smoke_press(step)
		var tries := 0
		while tries < 40 and not shell.library.save_info(shell.selected_rom, shell.playing_slot).saved:
			await _smoke_press(Smoke.more_step())
			tries += 1
		if not shell.library.save_info(shell.selected_rom, shell.playing_slot).saved:
			print("[smoke] SMK-SAVE fail: the battery file holds no game after %d presses" % tries)
			return
		await shell.get_tree().create_timer(4.0).timeout
		await _smoke_ask(Smoke.fingerprint_lua("SMK-SAVED"))
		print("[smoke] SMK-SAVE ok")
	else:
		var tries := 0
		while tries < 80:
			await _smoke_press([Smoke.KEY_A, 0.4, 1.0])
			tries += 1
			var tick: String = await _smoke_ask(Smoke.fingerprint_lua("SMK-TICK"))
			if tick.contains("overworld=true"):
				break
		await shell.get_tree().create_timer(3.0).timeout
		await _smoke_ask(Smoke.fingerprint_lua("SMK-RESUME"))
		print("[smoke] SMK-RESUME done")

# the solo checkpoint the index of the playing slot names ("" when none yet)
func _smoke_cp_id() -> String:
	var f = FileAccess.open(shell.library.checkpoints_path(shell.selected_rom, shell.playing_slot).path_join("index.json"), FileAccess.READ)
	return Smoke.solo_id(f.get_as_text()) if f != null else ""

# cp-make keeps a checkpoint with "Save now" (the Saves screen's own call) in a game loaded from a bench state, then changes the money;
# cp-load starts a game from the power-on screen and loads the checkpoint (the Saves screen's Load call). Each prints the fingerprint.
func _smoke_cp(act: String, args: PackedStringArray) -> void:
	await shell.get_tree().create_timer(2.0).timeout
	print("[smoke] %s: rom=%s" % [act, shell.selected_rom])
	shell.play_ctl._play("", "", false, true)
	if shell.core == null:
		print("[smoke] %s: no game started" % act)
		return
	shell._smoke_keys = 0
	_smoke_heartbeat()
	await shell.get_tree().create_timer(6.0).timeout
	if act == "cp-make":
		var st := Smoke.state_path(args)
		if st != "":
			await _smoke_ask(Smoke.load_state_lua(st))
			await shell.get_tree().create_timer(3.0).timeout
		await _smoke_ask(Smoke.set_money_lua())
		await _smoke_ask(Smoke.fingerprint_lua("SMK-PRE"))
		var tries := 0
		while tries < 20 and _smoke_cp_id() == "":
			await _smoke_ask(Smoke.cp_save_lua())
			await shell.get_tree().create_timer(3.0).timeout
			tries += 1
		var id := _smoke_cp_id()
		if id == "":
			print("[smoke] SMK-CP fail: the index holds no checkpoint after %d tries" % tries)
			return
		await _smoke_ask(Smoke.fingerprint_lua("SMK-CPSAVED"))
		await _smoke_ask(Smoke.set_money_lua(Smoke.CHANGED_MONEY))
		await _smoke_ask(Smoke.fingerprint_lua("SMK-CHANGED"))
		print("[smoke] SMK-CP ok id=%s" % id)
	else:
		var id := _smoke_cp_id()
		print("[smoke] SMK-CP index id=%s" % id)
		if id == "":
			print("[smoke] SMK-CPLOAD fail: no checkpoint on this device")
			return
		await _smoke_ask(Smoke.fingerprint_lua("SMK-CPBEFORE"))
		await _smoke_ask(Smoke.cp_load_lua(id))
		var tries := 0
		while tries < 40:
			await shell.get_tree().create_timer(1.0).timeout
			tries += 1
			var tick: String = await _smoke_ask(Smoke.fingerprint_lua("SMK-TICK"))
			if tick.contains("overworld=true"):
				break
		await shell.get_tree().create_timer(3.0).timeout
		await _smoke_ask(Smoke.fingerprint_lua("SMK-CPLOADED"))
		print("[smoke] SMK-CPLOAD done")

func _smoke_entry() -> void:
	var act := Smoke.action(OS.get_cmdline_user_args() + OS.get_cmdline_args()) # the user args, or the engine's own list where the platform keeps the flag there
	if act != "": # what the library looked like to this process at start (plat-2406: a bench script that pushes the ROM reads this line)
		var names = DirAccess.get_files_at(shell.library.dir) if DirAccess.dir_exists_absolute(shell.library.dir) else PackedStringArray()
		var probe := ""
		for n in names:
			var f = FileAccess.open(shell.library.dir.path_join(n), FileAccess.READ)
			probe += " %s:%s" % [n.left(8), "ok" if f != null else "err%d" % FileAccess.get_open_error()]
		print("[smoke] library dir=%s exists=%s dir_err=%d files=%d list=%d selected=%s%s" % [ProjectSettings.globalize_path(shell.library.dir),
			DirAccess.dir_exists_absolute(shell.library.dir), DirAccess.get_open_error(), names.size(), shell.library.list().size(), shell.selected_rom, probe])
	if act == "pad-probe":
		_smoke_pads(OS.get_cmdline_user_args() + OS.get_cmdline_args())
		return
	if act == "cp-make" or act == "cp-load":
		_smoke_cp(act, OS.get_cmdline_user_args() + OS.get_cmdline_args())
		return
	if act == "voice-perm":
		_smoke_voice(OS.get_cmdline_user_args() + OS.get_cmdline_args())
		return
	if act == "my-games":
		_smoke_my_games()
		return
	if act == "save-make" or act == "save-resume":
		_smoke_save(act, OS.get_cmdline_user_args() + OS.get_cmdline_args())
		return
	if act != "local-host":
		return
	await shell.get_tree().create_timer(2.0).timeout
	print("[smoke] local-host: rom=%s" % shell.selected_rom)
	shell.play_ctl._open_local()
	for c in shell.get_children():
		if c.get_script() == LocalGame:
			c._host_here()
			if shell.relay == null:
				print("[smoke] local-host: port %d is taken" % Portal.LOCAL_PORT)
				return
			c._start_hosted()
			print("[smoke] local-host: started")
			_smoke_heartbeat()
			return
	print("[smoke] local-host: no Local game screen")

# The start flow on a device: the My games cards the lobby shows, then Continue pressed on the first one (the real button).
# Prints "SMK-GAMES cards=<n> first=<title | game | kind>" and, once the game runs, "SMK-GAMES played core=true".
func _smoke_my_games() -> void:
	await shell.get_tree().create_timer(4.0).timeout
	var first: Control = null
	var n := 0
	for c in shell.games_box.get_children():
		if str(c.name).begins_with("Game_"):
			n += 1
			if first == null:
				first = c
	var line := ""
	if first != null:
		line = " first=%s | %s" % [(first.find_child("title", true, false) as Label).text, (first.find_child("caption", true, false) as Label).text]
	print("SMK-GAMES cards=%d%s" % [n, line])
	if first == null:
		return
	(first.find_child("Continue", true, false) as Button).pressed.emit()
	for i in 90:
		await shell.get_tree().create_timer(1.0).timeout
		if shell.core != null:
			print("SMK-GAMES played core=true")
			return
	print("SMK-GAMES played core=false")

# Voice build: Settings > Network, the Voice chat switch (or Test microphone) driven through the real controls; prints "SMK-VOICE" with how it
# ended (tools/device-smoke/android-voice-perm.sh answers the system's microphone dialog meanwhile).
func _smoke_voice(args: PackedStringArray) -> void:
	var step := "enable"
	for a in args:
		if a.begins_with("--smoke-voice="):
			step = a.trim_prefix("--smoke-voice=")
	await shell.get_tree().create_timer(3.0).timeout
	shell.play_ctl._open_settings(SettingsScreen.PAGE_NETWORK)
	var s: SettingsScreen = null
	for c in shell.get_children():
		if c is SettingsScreen:
			s = c
	if s == null:
		print("[smoke] SMK-VOICE fail: no settings screen")
		return
	for i in 20: # the page builds on the next frames
		if _smoke_voice_switch(s) != null:
			break
		await shell.get_tree().create_timer(0.5).timeout
	print("[smoke] voice: step=%s offered=%s granted=%s" % [step, s.voice_offered, VoicePerm.granted()])
	if step == "test":
		s._voice_test_toggle()
	else:
		var cb := _smoke_voice_switch(s)
		if cb == null:
			print("[smoke] SMK-VOICE fail: no Voice chat switch")
			return
		cb.button_pressed = true
		await shell.get_tree().create_timer(1.0).timeout
		var yes: Button = null
		for d in load("res://choice_dialog.gd").pending(): # the privacy text, shown the first time
			if d.name == "voice_privacy":
				yes = d.find_child("voice_privacy_ok", true, false)
		print("[smoke] voice: privacy=%s" % (yes != null))
		if yes != null:
			yes.pressed.emit()
	var waited := 0
	while waited < 240 and not VoicePrefs.is_on() and s.voice_meter == null and not s.voice_denied:
		await shell.get_tree().create_timer(0.5).timeout
		waited += 1
	await shell.get_tree().create_timer(2.0).timeout # a second opening, if there is one, shows up now
	var cb2 := _smoke_voice_switch(s)
	var meters := 0
	var mics := 0
	for c in s.get_children():
		if c.get_script() == load("res://voice_meter.gd"):
			meters += 1
			for g in c.get_children():
				if g is AudioStreamPlayer and g.stream is AudioStreamMicrophone:
					mics += 1
	print("[smoke] SMK-VOICE step=%s switch=%s pref=%s denied=%s meters=%d mics=%d granted=%s" % [step,
		cb2 != null and cb2.button_pressed, VoicePrefs.is_on(), s.voice_denied, meters, mics, VoicePerm.granted()])
	if step == "test": # the script looks at who records now, then again once the test is stopped
		await shell.get_tree().create_timer(12.0).timeout
		if s.voice_meter != null:
			s._voice_test_toggle()
		print("[smoke] SMK-VOICE-STOPPED meter=%s" % (s.voice_meter != null))

func _smoke_voice_switch(s: SettingsScreen) -> CheckBox:
	var sec := s.find_child("VoiceSection", true, false)
	if sec == null:
		return null
	for c in sec.find_children("*", "CheckBox", true, false):
		return c # the first row of the Voice section is the Voice chat switch
	return null

# the pad filter of a real window process (seats.gd, gamepad.gd). Two synthetic pads, a press of GBA A on each every second
# (the path tests/check_window_pads.gd feeds), one line per second; --smoke-tick=<n> ticks pad n for this window once, as Settings > Controller does.
func _smoke_pads(args: PackedStringArray) -> void:
	shell.gamepad.add_device(0, "Pad A", "guid-a", false, 0, "SA")
	shell.gamepad.add_device(1, "Pad B", "guid-b", false, 0, "SB")
	var tick := Smoke.tick_device(args)
	var t0 := Time.get_ticks_msec()
	var ticked := false
	print("SMK-PAD start seat=%d" % Seats.seat)
	while float(Time.get_ticks_msec() - t0) / 1000.0 < Smoke.PROBE_MAX_S:
		if tick >= 0 and not ticked and float(Time.get_ticks_msec() - t0) / 1000.0 >= Smoke.TICK_AFTER_S:
			ticked = true
			shell.gamepad.set_listens(tick, true)
			print("SMK-PAD ticked device=%d seat=%d" % [tick, Seats.seat])
		var got := []
		for d in [0, 1]:
			var e := InputEventJoypadButton.new()
			e.device = d
			e.button_index = 1 # GBA A
			e.pressed = true
			shell.gamepad.handle(e)
			got.append(1 if shell.gamepad.mask & 1 else 0)
			e.pressed = false
			shell.gamepad.handle(e)
		print("SMK-PAD seat=%d pad0=%d pad1=%d" % [Seats.seat, got[0], got[1]])
		await shell.get_tree().create_timer(1.0).timeout
	shell.get_tree().quit()
