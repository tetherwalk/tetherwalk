# SPDX-License-Identifier: GPL-3.0-or-later

extends "res://tests/check_saves_screen_shots.gd"

const Sheet := preload("res://option_sheet.gd")
const RR41 := "964f951a0fdaf209e4ea1344883ef0d557bb3a80"

var finger_at := Vector2.ZERO


func _initialize() -> void:
	out_dir = OS.get_environment("COOP_SHOTS_OUT")
	tag = OS.get_environment("COOP_SHOTS_TAG")
	DirAccess.make_dir_recursive_absolute(out_dir)
	for i in 10:
		await process_frame
	await game_saves(true)
	await game_saves(false)
	await first_run()
	await profiles()
	print("SHOTS done")
	quit(0)


func tap(p: Vector2) -> void:
	for kind in ["down", "up"]:
		var t := InputEventScreenTouch.new()
		t.position = root.get_final_transform() * p
		t.pressed = kind == "down"
		Input.parse_input_event(t)
		Input.flush_buffered_events()
		await process_frame


func settings_main() -> Node:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.selected_rom = RR41
	main.settings.use_slot(main.cfg, 2)
	main.touch = true
	var core := FakeCore.new()
	var p := Image.create(240, 160, false, Image.FORMAT_RGBA8)
	p.fill(Color(0.2, 0.4, 0.3))
	core.picture = p
	main.core = core
	main.lobby.hide()
	main._game_screen()
	main._on_status({"in_room": false, "settings": {"guest": false, "shared": {}, "reqs": [], "mine": []}})
	main._open_game_settings()
	for i in 6:
		await process_frame
	return main


func show_pick(main: Node) -> OptionButton:
	var pick: OptionButton = main.game_settings.find_child("profile_pick", true, false)
	var sc := pick.get_parent()
	while sc != null and not sc is ScrollContainer:
		sc = sc.get_parent()
	if sc != null:
		(sc as ScrollContainer).ensure_control_visible(pick)
	await process_frame
	await process_frame
	return pick


func profiles() -> void:
	# the drop-down opened by a finger
	var main = await settings_main()
	var pick: OptionButton = await show_pick(main)
	await tap(pick.get_global_rect().get_center())
	for i in 4:
		await process_frame
	print("INTSHOT dropdown sheet %s" % ("open" if Sheet.current() != null else "NOT OPEN"))
	await shot("profiles-dropdown-open")
	Sheet.back()
	await process_frame
	# the card before, after applying Nuzlocke, after reopening
	pick = await show_pick(main)
	await shot("profiles-card-1-before")
	var idx := -1
	for i in pick.item_count:
		if pick.get_item_text(i) == "Nuzlocke":
			idx = i
	if idx < 0:
		print("INTSHOT no Nuzlocke in the picker")
	else:
		pick.select(idx)
		pick.item_selected.emit(idx)
		var apply: Button = main.game_settings.find_child("profile_apply", true, false)
		apply.pressed.emit()
		await process_frame
		for d in ChoiceDialog.pending():
			if d.name == "D37" and d.is_inside_tree():
				d.buttons[d._primary].pressed.emit()
		for i in 4:
			await process_frame
		pick = await show_pick(main)
		await shot("profiles-card-2-after-apply")
		main._close_game_settings()
		main._open_game_settings()
		for i in 6:
			await process_frame
		pick = await show_pick(main)
		await shot("profiles-card-3-reopened")
	ChoiceDialog.reset()
	main._close_game_settings()
	main.queue_free()
	await process_frame
