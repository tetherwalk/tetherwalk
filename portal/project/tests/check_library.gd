# SPDX-License-Identifier: GPL-3.0-or-later

## Headless checks of the library and the picture filters (run by portal/library.test.mjs, which gives it a data folder of its own).
extends SceneTree

const Store := preload("res://library_store.gd")
const Import := preload("res://library_import.gd")
const BorderView := preload("res://border_view.gd")
const PictureFilter := preload("res://picture_filter.gd")
const VideoPrefs := preload("res://video_prefs.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const Portal := preload("res://portal.gd")
const Lang := preload("res://lang.gd")

var dir := ""


func ok(name: String, cond: bool, detail: Variant = "") -> void:
	print("LIB %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else str(detail).substr(0, 300)])


func _initialize() -> void:
	await process_frame
	dir = OS.get_user_data_dir().path_join("check")
	DirAccess.make_dir_recursive_absolute(dir)
	Store.root = dir.path_join("library")
	_filters()
	_layout()
	_limits()
	_store()
	await _screen()
	print("LIB done")
	quit(0)


func put(name: String, data: PackedByteArray) -> String:
	var p := dir.path_join(name)
	var f := FileAccess.open(p, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()
	return p


## A bezel: opaque, with a see-through window (none with an empty one)
func bezel(w: int, h: int, window := Rect2i(), shade := 0.5) -> Image:
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(shade, 0.2, 0.2, 1.0))
	if window.has_area():
		img.fill_rect(window, Color(0, 0, 0, 0))
	return img


func zip(name: String, files: Dictionary) -> String:
	var p := dir.path_join(name)
	var z := ZIPPacker.new()
	z.open(p)
	for n in files:
		z.start_file(n)
		z.write_file(files[n])
		z.close_file()
	z.close()
	return p


func code(path: String) -> String:
	return str(Import.import_border(Store.open(), path).get("error", "ok"))


func _filters() -> void:
	var t := TextureRect.new()
	t.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ok("default_is_off", VideoPrefs.value("screen_filter") == "none" and VideoPrefs.value("filter_strength") == 60)
	PictureFilter.apply(t, "none", 60, false)
	ok("off_is_identical", t.material == null and t.texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST)
	for f in PictureFilter.MODES:
		PictureFilter.apply(t, f, 100, false)
		var m := t.material as ShaderMaterial
		ok("filter_" + f, m != null and m.get_shader_parameter("mode") == PictureFilter.MODES[f] and m.get_shader_parameter("strength") == 1.0)
	PictureFilter.apply(t, "none", 60, false)
	ok("off_again", t.material == null and t.texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST)
	PictureFilter.apply(t, "none", 60, true)
	ok("smooth_kept", t.texture_filter == CanvasItem.TEXTURE_FILTER_LINEAR)
	var listed: Array = VideoPrefs.entry("screen_filter").values.map(func(v): return v[0])
	ok("every_choice_has_a_shader", listed.all(func(v): return v == "none" or PictureFilter.usable(PictureFilter.shader_for(v)))
		and listed.size() == PictureFilter.MODES.size() + PictureFilter.REDRAWN.size() + 1)
	for f in PictureFilter.REDRAWN:
		PictureFilter.apply(t, f, 60, false)
		var m := t.material as ShaderMaterial
		ok("filter_" + f, m != null and m.shader == PictureFilter.REDRAWN[f] and is_equal_approx(m.get_shader_parameter("strength"), 0.6))
	PictureFilter.apply(t, "none", 60, false)
	ok("off_after_a_redrawn_one", t.material == null)
	PictureFilter.apply(t, "soft", 60, false)
	ok("soft_reads_between_the_pixels", t.texture_filter == CanvasItem.TEXTURE_FILTER_LINEAR)
	# a device that refused the shader of "Softer pixels": the picture keeps the player's "Picture edges" choice
	PictureFilter._refused[PictureFilter.SHADER] = true
	PictureFilter.apply(t, "soft", 60, false)
	ok("refused_soft_stays_sharp", t.material == null and t.texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST, t.texture_filter)
	PictureFilter.apply(t, "soft", 60, true)
	ok("refused_soft_keeps_smooth", t.material == null and t.texture_filter == CanvasItem.TEXTURE_FILTER_LINEAR)
	PictureFilter._refused.erase(PictureFilter.SHADER)
	PictureFilter.apply(t, "none", 60, false)
	t.free()
	# saved pictures and clips are made from the core's frames: neither file reads the screen
	for file in ["res://game_picture.gd", "res://game_clip.gd"]:
		var src := FileAccess.get_file_as_string(file)
		ok("clean_captures_" + file.get_file(), src != "" and not src.contains("get_viewport") and not src.contains("get_texture"))


func _inside(outer: Rect2, inner: Rect2) -> bool:
	return outer.grow(1.0).encloses(inner)


func _layout() -> void:
	var img := Vector2(1920, 1080)
	var hole := Rect2(240, 0, 1440, 1080) # a 4:3 window of a television overlay
	var views := {"wide_pc": Vector2(1920, 1080), "deck_16_10": Vector2(1280, 800), "phone_wide": Vector2(1040, 480)}
	for name in views:
		var view: Vector2 = views[name]
		var k := minf(view.x / 240.0, view.y / 160.0)
		var pic := Rect2((view - Vector2(240, 160) * k) / 2.0, Vector2(240, 160) * k)
		var at := BorderView.place(view, pic, img, hole)
		var window := Rect2(at.rect.position + hole.position * (at.rect.size.x / img.x), hole.size * (at.rect.size.x / img.x))
		# the window covers the picture's width or height, centred: no gap opens between the art and the picture
		ok("window_" + name, at.room and window.size.x >= pic.size.x - 1.0 and window.size.y >= pic.size.y - 1.0, at)
		ok("centred_" + name, window.get_center().distance_to(pic.get_center()) < 1.0, [window, pic])
		ok("shape_kept_" + name, is_equal_approx(at.rect.size.x / at.rect.size.y, img.x / img.y), at)
		var flat := BorderView.place(view, pic, Vector2(800, 800), Rect2())
		ok("wallpaper_covers_" + name, flat.room and _inside(flat.rect, Rect2(Vector2.ZERO, view)), flat)
	ok("upright_no_room", not BorderView.place(Vector2(480, 1040), Rect2(0, 40, 480, 320), img, hole).room)
	ok("full_picture_no_room", not BorderView.place(Vector2(720, 480), Rect2(0, 0, 720, 480), img, hole).room)
	var img_hole := Import.find_hole(bezel(320, 180, Rect2i(40, 10, 240, 160)))
	ok("hole_found", img_hole == Rect2(40, 10, 240, 160), img_hole)
	ok("no_hole", not Import.find_hole(bezel(320, 180)).has_area())


func _limits() -> void:
	var good := bezel(320, 180, Rect2i(40, 10, 240, 160))
	var png := good.save_png_to_buffer()
	for t in [["png", png], ["jpg", good.save_jpg_to_buffer()], ["webp", good.save_webp_to_buffer()]]:
		var h := Import.header(t[1])
		ok("header_" + t[0], h.get("type") == t[0] and h.get("w") == 320 and h.get("h") == 180, h)
		ok("decodes_" + t[0], Import.check_picture(t[1]).get("type") == t[0])
	var lossy := good.save_webp_to_buffer(true, 0.5)
	ok("header_webp_lossy", Import.header(lossy).get("w") == 320, Import.header(lossy))
	ok("not_a_picture", code(put("text.png", "hello, not a picture".to_utf8_buffer())) == "kind")
	ok("empty_file", code(put("empty.png", PackedByteArray())) == "kind")
	ok("missing_file", code(dir.path_join("nope.png")) == "read")
	ok("truncated", code(put("cut.png", png.slice(0, 40))) == "broken")
	ok("truncated_header", code(put("cut2.png", png.slice(0, 12))) == "kind")
	var giant := png.duplicate() # a header that claims 100000 x 100000: refused from the header, never decoded
	for i in [[16, 0], [17, 1], [18, 0x86], [19, 0xa0], [20, 0], [21, 1], [22, 0x86], [23, 0xa0]]:
		giant[i[0]] = i[1]
	ok("giant_picture", code(put("giant.png", giant)) == "pixels")
	var big := png.duplicate()
	big.resize(Import.IMAGE_MAX + 1)
	ok("too_big_file", code(put("big.png", big)) == "big")
	var cfg := "overlays = 1\noverlay0_overlay = \"img/frame.png\"\noverlay0_full_screen = true\noverlay0_descs = 0\n".to_utf8_buffer()
	ok("zip_overlay", code(zip("good.zip", {"set/frame.cfg": cfg, "set/img/frame.png": bezel(320, 180, Rect2i(40, 10, 240, 160), 0.9).save_png_to_buffer()})) == "ok")
	ok("zip_by_content", code(zip("named.png", {"a.cfg": cfg, "img/frame.png": bezel(64, 48).save_png_to_buffer()})) == "ok")
	ok("zip_no_cfg", code(zip("nocfg.zip", {"frame.png": png})) == "zip_no_cfg")
	ok("zip_no_picture", code(zip("nopic.zip", {"a.cfg": cfg})) == "zip_no_picture")
	ok("zip_traversal", code(zip("trav.zip", {"a.cfg": cfg, "../../evil.png": png})) == "zip_path")
	ok("zip_absolute", code(zip("abs.zip", {"a.cfg": cfg, "/etc/evil": png})) == "zip_path")
	ok("zip_cfg_leaves", code(zip("leave.zip", {"a.cfg": "overlay0_overlay = ../x.png\n".to_utf8_buffer()})) == "zip_no_picture")
	ok("zip_window_only", code(zip("part.zip", {"a.cfg": "overlay0_overlay = f.png\noverlay0_full_screen = false\n".to_utf8_buffer(), "f.png": png})) == "zip_no_overlay")
	var many := {}
	for i in 120:
		many["f%d.txt" % i] = PackedByteArray([1])
	ok("zip_too_many", code(zip("many.zip", many)) == "zip_many")
	var bomb := PackedByteArray()
	bomb.resize(33 * 1024 * 1024)
	ok("zip_bomb", code(zip("bomb.zip", {"a.cfg": cfg, "x.bin": bomb, "y.bin": bomb})) == "zip_expanded")
	ok("zip_cut", code(put("cut.zip", FileAccess.get_file_as_bytes(dir.path_join("good.zip")).slice(0, 60))) == "zip_bad")
	ok("no_leftover", Array(DirAccess.get_files_at(OS.get_user_data_dir())).filter(func(f): return f.ends_with(".zip")).is_empty())
	ok("no_escape", not FileAccess.file_exists(dir.path_join("evil.png")) and not FileAccess.file_exists(OS.get_user_data_dir().path_join("evil.png")))
	_wipe(Store.root)


func _wipe(p: String) -> void:
	for d in DirAccess.get_directories_at(p):
		_wipe(p.path_join(d))
	for f in DirAccess.get_files_at(p):
		DirAccess.remove_absolute(p.path_join(f))
	DirAccess.remove_absolute(p)


func _store() -> void:
	var lib := Store.open()
	var a: Dictionary = lib.add("border", "A", "a.png", "picture.png", bezel(64, 48).save_png_to_buffer()).entry
	var b: Dictionary = lib.add("border", "B", "b.png", "picture.png", bezel(64, 48, Rect2i(), 0.7).save_png_to_buffer()).entry
	ok("starts_off", Store.open().active("border", "").is_empty())
	ok("same_twice", lib.add("border", "A2", "a2.png", "picture.png", bezel(64, 48).save_png_to_buffer()).get("error") == "same")
	ok("unknown_kind", lib.add("patch", "P", "p", "p.bin", PackedByteArray([1])).get("error") == "kind")
	lib.set_on(a.id, true)
	lib.set_on(b.id, true)
	ok("one_on", Store.open().active("border", "").id == b.id and not Store.open().get_entry(a.id).on)
	lib.set_game(a.id, "abc")
	lib.set_on(a.id, true)
	ok("per_game", Store.open().active("border", "abc").id == a.id and Store.open().active("border", "other").id == b.id)
	lib.rename(a.id, "  New name ")
	ok("renamed", Store.open().get_entry(a.id).name == "New name")
	# an unreadable index is kept aside, and the library is made again from the files
	var index := Store.root.path_join(Store.INDEX)
	var junk := FileAccess.open(index, FileAccess.WRITE)
	junk.store_string("{not json")
	junk.close()
	var again := Store.open()
	ok("rebuilt", again.notice == "rebuilt" and again.entries.size() == 2 and again.get_entry(a.id).name == "New name", again.entries)
	var kept: Array = Array(DirAccess.get_files_at(Store.root)).filter(func(f): return f.begins_with(Store.INDEX + ".unreadable-"))
	ok("old_kept", kept.size() == 1 and FileAccess.get_file_as_string(Store.root.path_join(kept[0])) == "{not json")
	# a newer version's index is read and never written
	var f := FileAccess.open(index, FileAccess.WRITE)
	f.store_string(JSON.stringify({"version": 99, "entries": again.entries}))
	f.close()
	var newer := Store.open()
	ok("newer_locked", newer.locked and not newer.remove(a.id) and FileAccess.get_file_as_string(index).contains("99"))
	f = FileAccess.open(index, FileAccess.WRITE)
	f.store_string(JSON.stringify({"version": 1, "entries": [{"id": "../..", "kind": "border", "name": "x", "file": "p", "game": "", "on": true}]}))
	f.close()
	ok("edited_path_refused", Store.open().entries.is_empty())
	DirAccess.remove_absolute(index)
	var lost := Store.open()
	ok("lost_index", lost.entries.size() == 2)
	ok("removed", lost.remove(a.id) and Store.open().get_entry(a.id).is_empty() and DirAccess.get_directories_at(Store.root.path_join("removed")).size() == 1)
	lost.set_on(b.id, true)
	DirAccess.remove_absolute(Store.file_of(lost.get_entry(b.id)))
	ok("missing_file_skipped", Store.open().active("border", "").is_empty())
	var broken: Dictionary = lost.add("border", "Broken", "c.png", "picture.png", "junk".to_utf8_buffer()).entry
	lost.set_on(broken.id, true)
	var view := BorderView.new()
	root.add_child(view)
	ok("damaged_said", not view.refresh("") and view.broken == "Broken" and not view.visible)
	view.queue_free()
	_wipe(Store.root)


func _screen() -> void:
	var seed_cfg := ConfigFile.new() # the sentences read below are the English ones, whatever language the machine is set to
	Lang.save_to(seed_cfg, "en")
	Portal.save_cfg(seed_cfg, OS.get_environment("COOP_PORTAL_CFG"))
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	for i in 6:
		await process_frame
	main.call("_open_settings")
	for i in 4:
		await process_frame
	var button := main.find_child("library_button", true, false) as Button
	ok("button_in_settings", button != null)
	if button == null:
		return
	var settings: Control = main.screens.top().screen
	var before: Array = settings.get_children().map(func(c): return c is CanvasItem and c.visible)
	button.pressed.emit()
	for i in 4:
		await process_frame
	var screen := main.find_child("library_screen", true, false) as Control
	ok("screen_opens", screen != null)
	if screen == null:
		return
	var area := screen.get_global_rect()
	ok("screen_fills", area.is_equal_approx(settings.get_global_rect()) and area.size.y > 300.0) # beside Settings, not squeezed inside it
	ok("settings_hidden", not settings.visible)
	ok("empty_state", screen.find_child("action", true, false) != null)
	screen.add_file(put("screen.png", bezel(320, 180, Rect2i(40, 10, 240, 160)).save_png_to_buffer()))
	for i in 3:
		await process_frame
	var lib := Store.open()
	ok("added_and_on", lib.entries.size() == 1 and lib.entries[0].on, lib.entries)
	var id: String = lib.entries[0].id
	for n in ["on_", "preview_", "rename_", "delete_"]:
		ok("has_" + n + "button", screen.find_child(n + id, true, false) != null)
	(screen.find_child("preview_" + id, true, false) as Button).pressed.emit()
	for i in 3:
		await process_frame
	ok("preview_opens", ChoiceDialog.current(screen) != null)
	ChoiceDialog.back(screen)
	for i in 3:
		await process_frame
	await _unsaved(screen, id)
	(screen.find_child("delete_" + id, true, false) as Button).pressed.emit()
	for i in 3:
		await process_frame
	var dialog: Control = ChoiceDialog.current(screen)
	ok("delete_asks", dialog != null and Store.open().entries.size() == 1)
	if dialog != null:
		(dialog.find_child("delete", true, false) as Button).pressed.emit()
	for i in 3:
		await process_frame
	ok("deleted", Store.open().entries.is_empty())
	main.call("_back", true)
	for i in 3:
		await process_frame
	var shown: Array = settings.get_children().map(func(c): return c is CanvasItem and c.visible)
	ok("back_returns_to_settings", main.find_child("library_screen", true, false) == null and shown == before, [shown, before])
	ok("settings_shown_again", settings.visible)
	main.queue_free()
	await process_frame


# A disk that refuses the index: each change is said, and neither the list nor the files move
func _unsaved(screen: Control, id: String) -> void:
	const SAID := "The change could not be saved on this device."
	var said := screen.find_child("library_message", true, false) as Label
	var file := Store.file_of(Store.open().get_entry(id))
	var was: String = Store.open().get_entry(id).name
	var block := Store.root.path_join(Store.INDEX + ".tmp/keep") # a folder with something in it: every write of the index fails
	DirAccess.make_dir_recursive_absolute(block)
	for step in ["toggle", "rename", "delete"]:
		said.text = ""
		if step == "toggle":
			(screen.find_child("on_" + id, true, false) as BaseButton).button_pressed = false
		else:
			(screen.find_child(step + "_" + id, true, false) as Button).pressed.emit()
			for i in 3:
				await process_frame
			var dialog: Control = ChoiceDialog.current(screen)
			if step == "rename":
				(dialog.find_children("*", "LineEdit", true, false)[0] as LineEdit).text = "Another"
			(dialog.find_child("save" if step == "rename" else "delete", true, false) as Button).pressed.emit()
		for i in 4:
			await process_frame
		var now: Dictionary = Store.open().get_entry(id)
		var card := screen.find_child("on_" + id, true, false) as BaseButton
		ok(step + "_not_saved_is_said", said.text == SAID, said.text)
		ok(step + "_not_saved_changes_nothing", not now.is_empty() and now.name == was and now.on and FileAccess.file_exists(file)
			and card != null and card.button_pressed, [now, card])
	DirAccess.remove_absolute(block)
	DirAccess.remove_absolute(block.get_base_dir())
