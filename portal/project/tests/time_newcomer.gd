# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const SetupAssistant := preload("res://setup.gd")

const LIMIT_MS := 90000

var args := {}
var main: Node
var shared := ""


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else ""
	shared = str(args.get("shared", ""))
	mark("engine_up")
	run()


static func now_ms() -> int:
	return int(Time.get_unix_time_from_system() * 1000.0)


func mark(what: String) -> void:
	print("T %s %d" % [what, now_ms()])


func stop(why: String) -> void:
	print("NOTE stopped: " + why)
	quit(1)


# Waits until `cond` answers true, frame by frame; false after LIMIT_MS
func until(cond: Callable, what: String) -> bool:
	var end := Time.get_ticks_msec() + LIMIT_MS
	while not cond.call():
		if Time.get_ticks_msec() > end:
			stop("no " + what)
			return false
		await process_frame
	return true


func find(node_name: String) -> Node:
	var n := root.find_child(node_name, true, false)
	if n == null or n.is_queued_for_deletion() or (n is CanvasItem and not n.is_visible_in_tree()):
		return null
	return n


func start_button() -> Button:
	for b in root.find_children("*", "Button", true, false):
		if b.has_meta("starts_game") and b.is_visible_in_tree() and not b.is_queued_for_deletion():
			return b
	return null


func press(node_name: String) -> bool:
	if not await until(func(): return find(node_name) != null and not find(node_name).disabled, "button " + node_name):
		return false
	find(node_name).pressed.emit()
	return true


func put(file: String, text := "") -> void:
	var f := FileAccess.open(shared.path_join(file + ".tmp"), FileAccess.WRITE)
	f.store_string(text)
	f.close()
	DirAccess.rename_absolute(shared.path_join(file + ".tmp"), shared.path_join(file))


func got(file: String) -> bool:
	return FileAccess.file_exists(shared.path_join(file))


func run() -> void:
	SetupAssistant.force_headless = true # a headless run has no first-run assistant of its own
	var scene: PackedScene = load("res://main.tscn")
	mark("scene_loaded")
	main = scene.instantiate()
	root.add_child(main)
	await process_frame
	await process_frame
	mark("first_screen")
	var host: bool = args.get("role") == "host"
	var fresh: bool = args.get("mode") == "new"
	if fresh:
		if not await setup():
			return
	var there := false
	if host and fresh:
		there = await host_new()
	elif host:
		there = await host_continue()
	elif fresh:
		there = await join_new()
	else:
		there = await join_continue()
	if not there:
		return
	if not await in_game():
		return
	mark("done")
	main._close()
	quit(0)


# The assistant, one Next per step; the game is added on its own step (the picker's answer, without the system's file dialog)
func setup() -> bool:
	if not await until(func(): return main.setup_screen != null, "setup assistant"):
		return false
	var steps := 0
	var added := false
	mark("setup_start")
	while is_instance_valid(main.setup_screen) and not main.setup_screen.is_queued_for_deletion():
		if not added and find("setup_add_rom") != null:
			await add_rom()
			added = true
			continue
		var next: Button = find("setup_next")
		if next != null:
			next.pressed.emit()
			steps += 1
		await process_frame
		await process_frame
		if steps > 12:
			stop("the assistant did not end")
			return false
	mark("setup_done")
	print("NOTE setup: %d presses of Next, ROM added on its step: %s" % [steps, added])
	if not added:
		await add_rom()
	if main.selected_rom == "":
		stop("the ROM was not taken")
		return false
	if not await until(func(): return main.library.has_cover(main.selected_rom), "cover"):
		return false
	mark("cover_done")
	return true


func add_rom() -> void:
	mark("rom_start")
	main._picked_rom(str(args.rom))
	await process_frame
	await process_frame
	mark("rom_done")


func host_new() -> bool:
	mark("create_start")
	if not await press("NewGame") or not await press("ng_kind_together") or not await press("ng_create"):
		return false
	if not await until(func(): return find("ns_partner") != null, "naming step"):
		return false
	var field: LineEdit = find("ns_partner")
	field.text = "Friend"
	field.text_changed.emit("Friend")
	mark("names_shown")
	if not await press("ns_save"):
		return false
	return await host_page()


func host_continue() -> bool:
	mark("create_start")
	if not await press("Continue"):
		return false
	return await host_page()


func host_page() -> bool:
	if not await until(func(): return find("host_qr") != null, "host page"):
		return false
	mark("qr_shown")
	var code: Label = find("host_code")
	put("code", code.text)
	if not await until(func(): return got("connected"), "partner at the door"):
		return false
	var start := start_button()
	if start == null:
		stop("no Start the game button")
		return false
	mark("start_pressed")
	put("start_pressed")
	start.pressed.emit()
	return true


func join_screen() -> Node:
	return main.join_screen if is_instance_valid(main.join_screen) else null


func join_new() -> bool:
	if not await until(func(): return got("code"), "the host's code"):
		return false
	mark("join_open")
	if not await press("JoinWithCode"):
		return false
	var s := join_screen()
	s.find_to = PackedStringArray(["127.0.0.1"]) # nothing goes out on the real network
	await process_frame
	await process_frame
	mark("join_screen")
	s.room_edit.text = FileAccess.get_file_as_string(shared.path_join("code"))
	mark("join_pressed")
	s._join_typed()
	return await joined()


func join_continue() -> bool:
	if not await until(func(): return got("code"), "the host's room"):
		return false
	mark("join_pressed")
	if not await press("Continue"):
		return false
	join_screen().find_to = PackedStringArray(["127.0.0.1"])
	return await joined()


# Waiting card -> the host's relay answers -> the host is in its game -> this device's game
func joined() -> bool:
	if not await until(func(): return join_screen() != null and not join_screen()._last_look.is_empty(), "the host's answer"):
		return false
	mark("connected")
	print("NOTE host answered: " + str(join_screen()._last_look.get("state")))
	put("connected")
	var seen := false
	var tapped := false
	var named := false
	var end := Time.get_ticks_msec() + LIMIT_MS
	while main.core == null:
		if Time.get_ticks_msec() > end:
			stop("this device's game never started")
			return false
		var s := join_screen()
		if s != null and s.host_ready and not seen:
			seen = true
			mark("host_seen_in_game")
		var tap: Button = s.join_game if s != null and s.join_game.is_visible_in_tree() else null
		if tap != null and not tap.disabled and not tapped:
			tapped = true
			print("NOTE a tap on Join game was asked for")
			tap.pressed.emit()
		var save: Button = find("ns_save")
		if save != null and not save.disabled and not named:
			named = true
			print("NOTE the guest's naming step was shown")
			save.pressed.emit()
		await process_frame
	return true


# The game's own picture, then the partner drawn in it
func in_game() -> bool:
	if not await until(func(): return main.core != null, "core"):
		return false
	mark("core_loaded")
	if not await until(func(): return picture(), "picture"):
		return false
	mark("first_picture")
	if args.get("mode") == "continue": # the title screen is the game's own: A until the save is in the overworld
		if not await until(press_to_overworld(), "overworld"):
			return false
		main._smoke_keys = -1
		mark("overworld")
	if not await until(func(): return main.status.get("partner", false) == true, "partner in the room"):
		return false
	mark("partner_in_room")
	if args.get("mode") == "continue": # a new game's players meet only after the game's own opening, which a player plays
		if not await until(partner_drawn(), "partner on screen"):
			return false
		mark("partner_seen")
	put("done_" + str(args.role))
	# neither side leaves while the other still needs it
	return await until(func(): return got("done_host") and got("done_join"), "the other side to finish")


# A 0/1 question to the Lua client (`c`), ten times a second
func ask(expr: String) -> Callable:
	var out := ProjectSettings.globalize_path("user://asked.txt")
	DirAccess.remove_absolute(out)
	var lua := 'local _, c = debug.getupvalue(coop.join, 1); local f = io.open("%s", "w"); f:write((%s) and "1" or "0"); f:close()' % [out, expr]
	var asked := [0]
	return func() -> bool:
		if Time.get_ticks_msec() - asked[0] < 100:
			return false
		asked[0] = Time.get_ticks_msec()
		return main.core.run_lua(lua) and FileAccess.get_file_as_string(out) == "1"


# Presses A four times a second until the mod's patch is in (the player is walking about)
func press_to_overworld() -> Callable:
	var installed := ask("c.was_installed")
	return func() -> bool:
		main._smoke_keys = 1 if Time.get_ticks_msec() % 250 < 100 else 0
		return installed.call()


# Whether the partner's sprite is an object on this map
func partner_drawn() -> Callable:
	return ask('c.ghost_shown and c.ghost_shown[1] and #c.save:objects_with(package.loaded["lib.mailbox"].PARTNER_LOCAL_ID) > 0')


func picture() -> bool:
	var img: Image = main.core.get_image()
	if img == null:
		return false
	for y in range(8, img.get_height(), 16):
		for x in range(8, img.get_width(), 16):
			var c := img.get_pixel(x, y)
			if c.r + c.g + c.b > 0.1:
				return true
	return false
