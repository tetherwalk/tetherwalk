# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const SessionDiary := preload("res://session_diary.gd")
const Portal := preload("res://portal.gd")
const Settings := preload("res://settings.gd")
const SettingsScreen := preload("res://settings_screen.gd")
const LocalGame := preload("res://local_game.gd")
const UITheme := preload("res://ui_theme.gd")
const UIScale := preload("res://ui_scale.gd")
const HelpPage := preload("res://help_page.gd")
const SetupAssistant := preload("res://setup.gd")
const RomLibrary := preload("res://rom_library.gd")
const SlotStore := preload("res://slot_store.gd")
const MyGames := preload("res://my_games.gd")
const BetaNotice := preload("res://beta_notice.gd")
const BetaScope := preload("res://beta_scope.gd")
const NewGame := preload("res://new_game.gd")
const JoinGame := preload("res://join_game.gd")
const RomHacks := preload("res://rom_hacks.gd")
const QR := preload("res://qr.gd")
const OptionSheet := preload("res://option_sheet.gd")
const RouteGuideData := preload("res://route_guide_data.gd")
const Lang := preload("res://lang.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const Notices := preload("res://notices.gd")
const FileGuess := preload("res://file_guess.gd")
const UI := preload("res://ui.gd")
const SafeFrame := preload("res://safe_frame.gd")
const UiPrefs := preload("res://ui_prefs.gd")

const SETTLE_FRAMES := 4
var headless := DisplayServer.get_name() == "headless"


# Stands in for the emulator (as in ui/ui_base.gd), showing one fixed picture: the real game's when COOP_ROM was given, else a pattern
class FakeCore extends RefCounted:
	var picture: Image
	var lua: Array[String] = []

	func get_audio_rate() -> int:
		return 44100

	func set_keys(_m: int) -> void:
		pass

	func run_frame() -> void:
		pass

	func get_image() -> Image:
		return picture

	func take_audio() -> PackedVector2Array:
		var a := PackedVector2Array()
		a.resize(738)
		return a

	func take_logs() -> PackedStringArray:
		return PackedStringArray(['@@coop-perf {"rtt":2}'])

	func run_lua(code: String) -> bool:
		lua.append(code)
		return true

	func unload() -> void:
		pass


# Stands in for the Android plugin on a faked phone: the screens offer the phone's ways (hotspot, scanner)
class FakePlugin extends RefCounted:
	signal started(ssid: String, password: String)
	signal failed(reason: String)
	signal stopped
	signal scanned(text: String)
	signal scan_failed(reason: String)
	signal wifi_joined(gateway: String)
	signal wifi_failed(reason: String)

	func scan() -> void:
		pass

	func join_wifi(_ssid: String, _password: String, _security: String) -> void:
		pass

	func gateway() -> String:
		return ""

	func start() -> void:
		pass

	func release_wifi() -> void:
		pass


var out_dir := ""
var info := {} # the profile: name, w, h, inches, dpi, os_scale, touch, handheld, os, lang
var count := 0
var records: Array = []
var picture: Image
var window_px := Vector2.ZERO
var ppi := 96.0


func _initialize() -> void:
	out_dir = OS.get_environment("COOP_SHOTS_OUT")
	var parsed: Variant = JSON.parse_string(OS.get_environment("COOP_SHOTS_INFO"))
	if OS.get_environment("COOP_PORTAL_CFG") == "" or OS.get_environment("COOP_PORTAL_ROMS") == "" or out_dir == "" or not parsed is Dictionary:
		printerr("check_shots: run it through node portal/shots.mjs (COOP_PORTAL_CFG, COOP_PORTAL_ROMS, COOP_SHOTS_OUT, COOP_SHOTS_INFO)")
		quit(2)
		return
	info = parsed
	DirAccess.make_dir_recursive_absolute(out_dir)
	ppi = sqrt(float(info.w) * float(info.w) + float(info.h) * float(info.h)) / float(info.inches)
	for i in 10: # the window reaches its size
		await process_frame
	window_px = Vector2(DisplayServer.window_get_size())
	if headless: # no window to ask: the profile's size, set on the root so the layout runs as on the device (COOP_UI_FAKE carries w and h too)
		window_px = Vector2(float(info.w), float(info.h))
		root.size = Vector2i(int(info.w), int(info.h))
	picture = game_picture()
	await first_start()
	await library()
	await library_hacks()
	await local_game()
	await online_room()
	await in_game()
	await settings_pages()
	await settings_dialogs()
	await notices_sheet()
	var probe := await font_probe()
	await sheet()
	var f := FileAccess.open(out_dir.path_join("measures.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(measures_head().merged({"font_probe": probe, "shots": records}), "  "))
	f.close()
	print("SHOTS done %d png in %s" % [count, out_dir])
	quit(0)


# ---- the picture of the game -------------------------------------------------------------------------------------------------

# The real game's picture (COOP_SHOTS_ROM: a scratch copy of COOP_ROM, run ~25 s of game time with no script), else a test pattern
func game_picture() -> Image:
	var rom := OS.get_environment("COOP_SHOTS_ROM")
	if rom != "" and FileAccess.file_exists(rom) and ClassDB.class_exists("MgbaCore"):
		var core = ClassDB.instantiate("MgbaCore")
		if core.load_rom(rom, out_dir.path_join("scratch.sav")):
			var img: Image = null
			for i in 6000: # ~25 s, then on until the picture is not one flat colour (a hack's intro may sit in a black fade there)
				core.run_frame()
				core.take_audio()
				if i >= 1499 and i % 30 == 29:
					img = core.get_image()
					if img != null and not img.is_empty() and not flat(img):
						break
			img = core.get_image()
			core.unload()
			DirAccess.remove_absolute(out_dir.path_join("scratch.sav"))
			if img != null and not img.is_empty():
				return img
	var p := Image.create(240, 160, false, Image.FORMAT_RGBA8)
	for y in 160:
		for x in 240:
			p.set_pixel(x, y, Color(0.18, 0.35, 0.28) if ((x / 16) + (y / 16)) % 2 == 0 else Color(0.25, 0.45, 0.36))
	return p


# True when a sample of the picture holds a single colour (a fade, a blank screen)
func flat(img: Image) -> bool:
	var first := img.get_pixel(0, 0)
	for y in range(0, img.get_height(), 8):
		for x in range(0, img.get_width(), 8):
			if not img.get_pixel(x, y).is_equal_approx(first):
				return false
	return true


# ---- taking a picture and measuring it ---------------------------------------------------------------------------------------

func snap(name: String, focus: Node = null, extra := Callable()) -> void:
	for i in SETTLE_FRAMES:
		await process_frame
	count += 1
	var file := "%02d-%s.png" % [count, name]
	if not headless:
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(out_dir.path_join(file))
	var r := {"file": file, "name": name}
	if focus != null:
		r.merge(measure(focus))
	var shown := ChoiceDialog.current() != null
	if extra.is_valid():
		r.merge(extra.call()) # after the frames above: the layout has settled
	elif shown:
		r.merge(dialog_measure()) # UI3b: a screen that opened a dialog is measured as one
	records.append(r)
	if shown and not name.begins_with("dialog-"): # the error shots of UI3b: the dialog is part of the shot, not of the next one
		ChoiceDialog.reset()
		await process_frame


func view() -> Vector2:
	return root.get_visible_rect().size


func px_per_unit() -> float:
	return window_px.x / view().x


func dp_per_unit() -> float:
	return px_per_unit() * 160.0 / ppi


func measures_head() -> Dictionary:
	var ppu := px_per_unit()
	return {"profile": info.get("name", ""), "lang": info.get("lang", ""), "window_px": [window_px.x, window_px.y], "inches": info.inches,
		"ppi": snappedf(ppi, 0.1), "view_units": [snappedf(view().x, 0.1), snappedf(view().y, 0.1)], "px_per_unit": snappedf(ppu, 0.001),
		"dp_per_unit": snappedf(dp_per_unit(), 0.001), "body_font_dp": snappedf(16 * dp_per_unit(), 0.1),
		"body_cap_mm": snappedf(14 * ppu / ppi * 25.4, 0.01), "title_cap_mm": snappedf(35 * ppu / ppi * 25.4, 0.01),
		"button_min_dp": snappedf(56 * dp_per_unit(), 0.1), "content_scale_factor": snappedf(root.content_scale_factor, 0.001)}


func find_all(n: Node, cls: String, out: Array) -> Array:
	if n.is_class(cls):
		out.append(n)
	for c in n.get_children():
		find_all(c, cls, out)
	return out


func button(n: Node, text: String) -> Button:
	for b in find_all(n, "Button", []):
		if b.text == text:
			return b
	return null


# What the picture shows wrong in numbers: targets under 48 dp, controls out of the view, button texts wider than their button
func measure(n: Node) -> Dictionary:
	var v := view()
	var dpu := dp_per_unit()
	var small: Array = []
	var outside: Array = []
	var cut: Array = []
	var min_dp := 1e9
	var primaries: Array = []
	for b in find_all(n, "BaseButton", []):
		if not b.is_visible_in_tree() or not b.get_global_rect().intersects(Rect2(Vector2.ZERO, v)):
			continue
		var r: Rect2 = b.get_global_rect()
		if b is Button and b.theme_type_variation == "PrimaryButton":
			primaries.append(b.text.left(30))
		var h := minf(r.size.y, r.size.x) * dpu
		min_dp = minf(min_dp, h)
		if h < 47.5:
			small.append("%s (%.0f dp)" % [str(b.get("text")).left(40) if str(b.get("text")) != "" else b.name, h])
		if b is Button and b.text != "" and b.autowrap_mode == TextServer.AUTOWRAP_OFF:
			var font: Font = b.get_theme_font("font")
			var w := font.get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, b.get_theme_font_size("font_size")).x
			var room: float = r.size.x - minf(8.0, b.get_theme_stylebox("normal").get_minimum_size().x) # the keys of the pad's keyboard have thin sides
			if w > room + 0.5:
				cut.append("%s (%.0f of %.0f units)" % [b.text.left(50), w, r.size.x])
	for c in find_all(n, "Control", []):
		if not c.is_visible_in_tree() or c is Container or c is ScrollBar:
			continue
		var r: Rect2 = c.get_global_rect()
		if r.size.x > 0 and (r.position.x < -0.5 or r.end.x > v.x + 0.5) and (c is Label or c is BaseButton or c is LineEdit) and not in_hscroll(c):
			outside.append("%s %s" % [c.get_class(), str(c.get("text")).left(40)])
	var lap := overlaps(n)
	var tiny: Array = text_under_floor(n)
	return {"primaries": primaries.size(), "primary_buttons": primaries, "text_under_14": tiny.size(), "tiny": tiny.slice(0, 6), "targets_under_48dp": small.size(), "small": small.slice(0, 8), "min_target_dp": snappedf(min_dp, 0.1) if min_dp < 1e8 else null,
		"outside_view": outside.size(), "outside": outside.slice(0, 6), "cut_buttons": cut.slice(0, 6), "overlaps": lap.size(), "overlap": lap.slice(0, 6)}


func text_under_floor(n: Node) -> Array:
	var out: Array = []
	for c in find_all(n, "Control", []):
		if not c.is_visible_in_tree() or not (c is Label or c is Button or c is LineEdit or c is RichTextLabel):
			continue
		if c is Label and (c as Label).text.strip_edges() == "":
			continue
		if c is Button and (c as Button).text.strip_edges() == "":
			continue
		var fs: int = c.get_theme_font_size("normal_font_size") if c is RichTextLabel else c.get_theme_font_size("font_size")
		if fs < UITheme.MIN_TEXT:
			out.append("%s '%s' (%d)" % [c.get_class(), str(c.get("text")).left(30), fs])
	return out


# A control inside a sideways-scrolling strip (the profile cards): it is reached by scrolling, so being past the view is its design
func in_hscroll(c: Control) -> bool:
	var p := c.get_parent()
	while p != null:
		if p is ScrollContainer and (p as ScrollContainer).horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
			return true
		p = p.get_parent()
	return false


func seen_rect(c: Control) -> Rect2:
	var r := c.get_global_rect().intersection(Rect2(Vector2.ZERO, view()))
	var p := c.get_parent()
	while p != null and r.has_area():
		if p is Control and (p as Control).clip_contents:
			r = r.intersection((p as Control).get_global_rect())
		p = p.get_parent()
	return r


func overlaps(n: Node) -> Array:
	var d = ChoiceDialog.current()
	var top: Node = d if d != null else n
	if top == null:
		return []
	var items: Array = []
	for c in find_all(top, "Control", []):
		if not (c is Button or c is Label) or not c.is_visible_in_tree() or str(c.get("text")).strip_edges() == "":
			continue
		var r := seen_rect(c)
		if r.size.x > 2.0 and r.size.y > 2.0:
			items.append([c, r])
	var out: Array = []
	for i in items.size():
		for j in range(i + 1, items.size()):
			var a: Control = items[i][0]
			var b: Control = items[j][0]
			if a.is_ancestor_of(b) or b.is_ancestor_of(a):
				continue
			var x: Rect2 = (items[i][1] as Rect2).intersection(items[j][1])
			if x.size.x > 2.0 and x.size.y > 2.0:
				out.append("%s '%s' x %s '%s'" % [a.get_class(), str(a.get("text")).left(24), b.get_class(), str(b.get("text")).left(24)])
	return out


# ---- the screens ------------------------------------------------------------------------------------------------------------

func new_main(keep_setup := false) -> Node:
	var main = load("res://main.tscn").instantiate()
	if info.get("handheld", false):
		main.hotspot = FakePlugin.new() # what the Android plugin gives a phone: the screens offer the hotspot and the scanner
	root.add_child(main)
	await process_frame
	main.touch = info.get("touch", false)
	if not keep_setup and main.setup_screen != null: # the first launch's setup assistant is its own shots (first_start); it must not sit over the others
		main.setup_screen.finished.emit(SetupAssistant.DONE)
		await process_frame
	return main


func drop(main: Node) -> void:
	if main.relay != null:
		main.relay.stop()
	main.queue_free()
	await process_frame
	await process_frame


func kinds() -> Array:
	return ["touch"] if info.get("handheld", false) else ["keyboard", "gamepad"]


# The first start: the empty lobby, the tutorial's screens, a game asked for without a ROM
func first_start() -> void:
	var main = await new_main(true)
	await snap("lobby-first-start", main.setup_screen if main.setup_screen != null else main.lobby) # what a first start shows: the assistant over the lobby
	if main.setup_screen != null: # the shots below are of the lobby and of the driver's own screens: main's assistant must not sit over them
		main.setup_screen.finished.emit(SetupAssistant.SKIPPED)
		await process_frame
	BetaNotice.open(main, func(): pass)
	await snap("dialog-F5-beta-notice", main.lobby, dialog_measure)
	await close_dialogs(main)
	main._play("")
	await snap("dialog-D1-add-your-rom", main.lobby, dialog_measure)
	await close_dialogs(main)
	main.lobby.hide()
	var t := HelpPage.new()
	t.setup(kinds(), load("res://main.gd").KEYS)
	main.add_child(t)
	await snap("help-page", t)
	t.queue_free()
	load("res://whats_new.gd").open(main.lobby) # the card a player who updates sees once
	await snap("dialog-whats-new", main.lobby, dialog_measure)
	await close_dialogs(main)
	var a := SetupAssistant.new()
	a.setup(kinds(), load("res://main.gd").KEYS)
	main.add_child(a)
	for i in SetupAssistant.STEPS:
		a._go(i)
		await snap("setup-%d" % (i + 1), a)
	a.queue_free()
	main.lobby.show()
	main.crash_card.show()
	await snap("lobby-crash-notice", main.lobby)
	await drop(main)


# Picking ROMs: the library with two games, a refused file, a refused patch, the delete question, a friend in the list
func library() -> void:
	var main = await new_main()
	var pick := OS.get_environment("COOP_PORTAL_ROMS").path_join("pick")
	DirAccess.make_dir_recursive_absolute(pick)
	main.library.validator = func(_d): return "" # stand-ins, never ROMs (as ui/ui_base.gd)
	for n in 2:
		var b := PackedByteArray()
		b.resize(4096 + n)
		for i in b.size():
			b[i] = (i * 7 + n) & 0xFF
		for i in 12:
			b[0xA0 + i] = "POKEMON EMER".unicode_at(i)
		for i in 4:
			b[0xAC + i] = "BPEE".unicode_at(i)
		var f := FileAccess.open(pick.path_join("game%d.gba" % n), FileAccess.WRITE)
		f.store_buffer(b)
		f.close()
		main._picked_rom(pick.path_join("game%d.gba" % n))
	main.friends.remember("192.168.1.20:7777", "ZZ99", "now")
	main.friends.remember("relay.example.org", "QK7P", "yesterday")
	main._fill_friends()
	await snap("lobby-library-two-roms", main.lobby)
	main.library.validator = RomLibrary.new().validator
	var bad := pick.path_join("not-a-rom.gba")
	var f := FileAccess.open(bad, FileAccess.WRITE)
	f.store_string("not a rom")
	f.close()
	main._picked_rom(bad)
	await snap("lobby-error-bad-rom", main.lobby)
	var patch := pick.path_join("hack.ips")
	f = FileAccess.open(patch, FileAccess.WRITE)
	f.store_buffer("PATCH".to_ascii_buffer() + PackedByteArray([0, 0, 1, 0, 1, 0x41]) + "EOF".to_ascii_buffer())
	f.close()
	main._picked_patch(patch)
	await snap("lobby-error-patch-refused", main.lobby)
	main.room_edit.text = "AB-12!" # UI3b: the field keeps only what a code can hold, and Join waits for a code
	main.room_edit.text_changed.emit(main.room_edit.text)
	await snap("lobby-room-code-filtered", main.lobby)
	main._ask_delete(main.selected_rom, "Pokemon Emerald")
	await snap("dialog-delete-rom", main, dialog_measure)
	await close_dialogs(main)
	var sav := PackedByteArray()
	sav.resize(131072)
	sav.encode_u32(0xFF8, 0x08012025)
	DirAccess.make_dir_recursive_absolute(main.library.saves_dir)
	var sf := FileAccess.open(main.library.save_path(main.selected_rom), FileAccess.WRITE)
	sf.store_buffer(sav)
	sf.close()
	main._play_alone()
	await snap("dialog-D41-first-alone", main, dialog_measure)
	await close_dialogs(main)
	sf = FileAccess.open(main.library.save_path(main.selected_rom, 2), FileAccess.WRITE)
	sf.store_buffer(sav)
	sf.close()
	main._fill_roms()
	await snap("lobby-library-both-slots", main.lobby)
	var store: SlotStore = main._slot_store()
	var other: String = main.library.list()[0].sha1 if main.library.list()[0].sha1 != main.selected_rom else main.library.list()[1].sha1
	main.friends.list.clear()
	main.friends.remember("", "", "now", true)
	main.friends.rename(0, "Marta")
	main.friends.set_pair("", "", "0a1b2c3d", true)
	var idx: String = main.library.checkpoints_path(main.selected_rom, 1).path_join("index.json")
	DirAccess.make_dir_recursive_absolute(idx.get_base_dir())
	var xf := FileAccess.open(idx, FileAccess.WRITE)
	xf.store_string(JSON.stringify({"pairs": {"0a1b2c3d": {}}}))
	xf.close()
	store.load_store(main.selected_rom, main.cfg) # adopts the two slots that hold saves
	store.update(main.selected_rom, 1, {"name": "Pokemon Emerald"}, main.cfg)
	store.update(main.selected_rom, 1, {"played": 1700000300})
	store.rename(main.selected_rom, 2, "Nuzlocke run with the whole family in it", main.cfg)
	store.update(main.selected_rom, 2, {"played": 1700000100})
	store.create(other, "alone", 3, {}, {"name": "Pokemon Emerald"})
	DirAccess.make_dir_recursive_absolute(main.library.checkpoints_path(other, 3))
	var cf := FileAccess.open(main.library.checkpoints_path(other, 3).path_join("cp1.bin"), FileAccess.WRITE)
	cf.store_string("x")
	cf.close()
	store.rename(other, 3, "Solo practice", main.cfg)
	store.update(other, 3, {"played": 1700000200})
	main._fill_roms()
	await snap("lobby-my-games-three", main.lobby)
	main._games_menu(MyGames.collect(store, main._game_list(), main.cfg, main.friends.list)[0])
	await snap("dialog-my-games-menu", main, dialog_measure)
	await close_dialogs(main)
	main._ask_delete_slot(main.selected_rom, 1, "Pokemon Emerald")
	await snap("dialog-D42-delete-slot-game", main, dialog_measure)
	await close_dialogs(main)
	await diary_states(main)
	await new_game_states(main, store, other)
	await join_game_states(main, store)
	await continue_states(main)
	await save_files_states(main, store, other)
	await drop(main)


# "Save files" of one game: the used places with their menu, and the free ones with their two buttons (upright they go under the title)
func save_files_states(main: Node, store: SlotStore, sha: String) -> void:
	main.lobby.hide()
	for n in [2, 4, 5, 6]: # the new-game pictures filled the six places
		store.delete(sha, n, main.cfg)
	var page: Control = load("res://slot_screen.gd").new()
	page.setup(store, sha, "Pokemon Emerald", main.settings, main.cfg)
	main.add_child(page)
	await snap("save-files", page)
	var more := page.find_child("slot_more_3", true, false) as Button
	if more != null:
		more.pressed.emit()
		await snap("dialog-save-file-menu", main, dialog_measure)
		await close_dialogs(main)
	page.queue_free()
	await process_frame
	main.lobby.show()


# A save file's adventure diary: nothing written yet, then three sessions
func diary_states(main: Node) -> void:
	main.lobby.hide()
	var path: String = main.library.diary_path(main.selected_rom, 1)
	var team := [{"name": "Swampert", "level": 41, "egg": false}, {"name": "Gardevoir", "level": 39, "egg": false}, {"name": "", "level": 0, "egg": true}]
	for filled in [false, true]:
		if filled:
			for e: Dictionary in [
				{"t": 1700000000, "min": 25, "together": false, "with": "", "badges": 0, "new_badges": 0, "team": []},
				{"t": 1700090000, "min": 134, "together": true, "with": "Marta", "badges": 2, "new_badges": 2, "caught": 11, "lv0": 24, "lv1": 33, "team": team.slice(0, 2)},
				{"t": 1700180000, "min": 58, "together": true, "with": "Marta", "badges": 3, "new_badges": 1, "caught": 4, "lv0": 33, "lv1": 41, "team": team}]:
				SessionDiary.append(path, e)
		var page: Control = load("res://diary_page.gd").new()
		page.setup(path, "", "Pokemon Emerald")
		main.add_child(page)
		await snap("diary" if filled else "diary-empty", page)
		page.queue_free()
		await process_frame
	DirAccess.remove_absolute(path)
	main.lobby.show()


func new_game_states(main: Node, store: SlotStore, other: String) -> void:
	var games: Array = main._game_list()
	main.lobby.hide()
	var ng := NewGame.new()
	ng.setup(store, main.cfg, main.settings, games, main._prepare_new_game)
	main.add_child(ng)
	await snap("new-game-pick-game", ng)
	ng.find_child("ng_game_0", true, false).pressed.emit()
	await snap("new-game-how-nothing-chosen", ng)
	ng.find_child("ng_kind_together", true, false).pressed.emit()
	await snap("new-game-how-together", ng)
	ng.queue_free()
	if not UIScale.is_handheld(): # a PC whose game has no save together yet: one window is offered too
		var pc := NewGame.new()
		pc.one_window = true
		pc.setup(store, main.cfg, main.settings, [{"sha1": other, "name": "Pokemon Emerald"}], main._prepare_new_game)
		main.add_child(pc)
		await snap("new-game-how-one-window", pc)
		pc.queue_free()
	var sha: String = main.selected_rom
	for n in range(1, RomLibrary.MAX_SLOTS + 1):
		if not store.exists(other, n, main.cfg):
			store.create(other, "alone" if n % 2 == 0 else "together", n, {}, {"name": "Pokemon Emerald"}, main.cfg)
	var full := NewGame.new()
	full.setup(store, main.cfg, main.settings, [{"sha1": other, "name": "Pokemon Emerald"}], main._prepare_new_game)
	main.add_child(full)
	await snap("new-game-all-full", full)
	full.queue_free()
	var lg := LocalGame.new()
	lg.host_only = true
	lg.host_info = {"game": sha, "name": "Ana's phone"}
	lg.reserve_room = func() -> String: return "K7M2"
	lg.setup(func() -> String: return "", func(_i): pass, "", null, func() -> String: return "")
	main.add_child(lg)
	lg._on_hotspot_started_for_check("DIRECT-ab-Pixel", "pw12345678")
	await snap("host-screen-qr-and-code", lg)
	UiPrefs.set_value("hide_codes", true)
	await snap("host-screen-codes-hidden", lg)
	UiPrefs.set_value("hide_codes", false)
	lg.queue_free()
	main.lobby.show()


func join_game_states(main: Node, store: SlotStore) -> void:
	main.lobby.hide()
	var s := LocalGame.new()
	s.join_only = true
	s.my_name = "Marta"
	s.find_port = 47999 # nobody answers there
	s.find_limit_s = 600.0
	s.setup(main.start_relay, func(i: Dictionary): main.local_info = i, "", main.hotspot, Callable())
	main.add_child(s)
	await process_frame
	await snap("join-empty", s)
	var kb: Control = load("res://pad_keyboard.gd").open(s.room_edit) # the app's own keyboard, for a controller
	await snap("join-controller-keyboard", kb)
	kb.close()
	s._open_two_homes()
	await snap("two-homes", s.two_homes)
	for side in ["host", "join"]:
		s.two_homes._show(side)
		await snap("two-homes-" + side, s.two_homes)
	s.two_homes.back()
	s.two_homes.back()
	s.kb_height_override = view().y * 0.4
	s.room_edit.text = "K7M"
	s.room_edit.grab_focus()
	await snap("join-keyboard-shown", s, func() -> Dictionary:
		var r: Rect2 = s.code_row.get_global_rect()
		return {"field_above_keyboard": r.end.y <= view().y - s.kb_height_override})
	s.kb_height_override = -1.0
	s._search_code("K7M2")
	await snap("join-searching", s)
	s._search_failed()
	await snap("join-unknown-code", s)
	s.queue_free()
	await process_frame
	var game := ""
	for h: Dictionary in RomHacks.HACKS:
		game = str(h.id)
		break
	main._ask_missing_game(game, {"game": game, "name": "Ana", "room": "K7M2", "server": "192.168.1.20:7777"})
	await snap("dialog-join-missing-game", main, dialog_measure)
	await close_dialogs(main)
	main.join_resume = {}
	var sha: String = main.selected_rom
	store.delete(sha, 4, main.cfg) # the all-full shot above filled this game's places: one is freed for the join
	var made := JoinGame.join(store, main.cfg, sha, main._name_of_game(sha), {"name": "Ana", "server": "192.168.1.20:7777", "pair": ""},
		func(n: int, kind: String) -> String:
			store.create(sha, kind, n, {}, {"name": main._name_of_game(sha)}, main.cfg)
			return "")
	if made.has("error"):
		push_error("join shot: " + str(made.error))
	var w := LocalGame.new()
	w.join_only = true
	w.setup(main.start_relay, func(i: Dictionary): main.local_info = i, "", null, Callable())
	main.add_child(w)
	w.set_process(false)
	if main.relay != null:
		main.relay.stop()
		main.relay = null
	w._join("192.168.1.20:7777", "K7M2")
	w.set_process(false)
	await snap("join-success-waiting", w)
	w.queue_free()
	if made.has("slot"): # the first run of the joined game writes its save: from then on My games lists it
		var jf := FileAccess.open(main.library.save_path(sha, int(made.slot)), FileAccess.WRITE)
		jf.store_buffer(sav_for_join())
		jf.close()
	main.lobby.show()
	main._fill_roms()
	await snap("lobby-my-games-joined" if made.has("slot") else "lobby-my-games-join-failed", main.lobby)


class ContinuePlugin extends RefCounted:
	signal started(ssid: String, password: String)
	signal failed(reason: String)
	signal stopped
	signal scanned(text: String)
	signal scan_failed(reason: String)
	signal wifi_joined(gateway: String)
	signal wifi_failed(reason: String)

	func gateway() -> String:
		return ""

	func scan() -> void:
		pass

	func join_wifi(_a: String, _b: String, _c: String) -> void:
		pass

	func start() -> void:
		pass

	func release_wifi() -> void:
		pass


func continue_states(main: Node) -> void:
	main.lobby.hide()
	var h := LocalGame.new()
	h.host_only = true
	h.continue_plan = {"role": "host", "partner": "Ana", "pair": "p1"}
	h.host_info = {"game": "", "name": "Marta"}
	h.reserve_room = func() -> String: return "K7M2"
	h.setup(main.start_relay, func(i: Dictionary): main.local_info = i, "", null, Callable())
	main.add_child(h)
	await process_frame
	h._show_room_host("", "", "192.168.1.20:7777")
	await snap("continue-host-waiting", h)
	h.queue_free()
	await process_frame
	var plan := {"role": "guest", "partner": "Ana", "pair": "p1", "addr": "192.168.1.20:7777", "hotspot": false, "game": ""}
	var g := LocalGame.new()
	g.join_only = true
	g.continue_guest = true
	g.continue_plan = plan
	g.find_port = 47999 # nobody answers there
	g.find_limit_s = 600.0
	g.setup(main.start_relay, func(i: Dictionary): main.local_info = i, "", null, Callable())
	main.add_child(g)
	await process_frame
	await process_frame
	g.set_process(false)
	await snap("continue-guest-searching", g)
	g._continue_failed()
	await snap("continue-guest-not-found", g)
	g.queue_free()
	await process_frame
	var hp := plan.duplicate()
	hp["hotspot"] = true
	var t := LocalGame.new()
	t.join_only = true
	t.continue_guest = true
	t.continue_plan = hp
	t.find_port = 47999
	t.find_limit_s = 600.0
	t.setup(main.start_relay, func(i: Dictionary): main.local_info = i, "", ContinuePlugin.new(), Callable())
	main.add_child(t)
	await process_frame
	await process_frame
	t.set_process(false)
	await snap("continue-guest-hotspot-scan", t)
	t.queue_free()
	main.lobby.show()


func sav_for_join() -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(131072)
	b.encode_u32(0xFF8, 0x08012025)
	return b


# The library with Spanish Emerald and two ROM hacks, one complete (selected, with a saved game) and one whose original ROM was removed,
# as it reads in this language. Stand-ins only: 16 MiB buffers with a header, and hacks of the shipped records with the stand-ins' hashes.
func library_hacks() -> void:
	var main = await new_main()
	var pick := OS.get_environment("COOP_PORTAL_ROMS").path_join("pick_hacks")
	for f in main.library.list(): # only this shot's games: the earlier shots left theirs in the same library
		main.library.delete(f.sha1)
	main._fill_roms()
	DirAccess.make_dir_recursive_absolute(pick)
	main.library.validator = func(_d): return ""
	main.hacks.bases = main.hacks.bases.duplicate() # the shipped list is a constant
	var codes := ["BPES", "BPEE", "BPRE"]
	var shas := {}
	for n in codes.size():
		var b := PackedByteArray()
		b.resize(RomLibrary.SIZE)
		for i in 12:
			b[0xA0 + i] = "POKEMON EMER".unicode_at(i)
		for i in 4:
			b[0xAC + i] = codes[n].unicode_at(i)
		b[0x2000 + n] = n + 1
		var f := FileAccess.open(pick.path_join("%s.gba" % codes[n]), FileAccess.WRITE)
		f.store_buffer(b)
		f.close()
		shas[codes[n]] = RomLibrary.sha1_of(b)
		if codes[n] == "BPES": # the Spanish game is the plain original in this library
			main.hacks.bases.append({"code": "BPES", "revision": 0, "sha1": shas.BPES, "name": "Pokémon Emerald (Spanish) rev 0"})
	var records: Array = []
	for pair in [["rr41", "BPEE", 0x100000, "Pokémon Emerald (English, USA)", "demo_emerald_hack"], ["rr41", "BPRE", 0x100010, "Pokémon FireRed (English, USA, rev 0)"]]: # the first is a made-up Emerald-based copy of the rr41 record (the Emerald-based hacks are archived)
		var rec: Dictionary = preload("res://rom_hacks.gd").HACKS.filter(func(h): return h.id == pair[0])[0].duplicate()
		var rid: String = pair[4] if pair.size() > 4 else pair[0]
		rec.id = rid
		var patch := "PATCH".to_ascii_buffer() + PackedByteArray([(pair[2] >> 16) & 0xFF, (pair[2] >> 8) & 0xFF, pair[2] & 0xFF, 0, 1, 0x41]) + "EOF".to_ascii_buffer()
		var base_bytes := FileAccess.get_file_as_bytes(pick.path_join("%s.gba" % pair[1]))
		var out := base_bytes.duplicate()
		out[pair[2]] = 0x41
		rec.sha1 = RomLibrary.sha1_of(out)
		rec.base = shas[pair[1]]
		rec.format = "ips"
		rec.erase("patch_sha1")
		records.append(rec)
		main.hacks.bases.append({"code": pair[1], "revision": 0, "sha1": shas[pair[1]], "name": Lang.t(pair[3])}) # the name a player reads
		var pf := FileAccess.open(pick.path_join("%s.ips" % rid), FileAccess.WRITE)
		pf.store_buffer(patch)
		pf.close()
	main.hacks.hacks = records
	for code in codes:
		main._picked_rom(pick.path_join("%s.gba" % code))
	for r in records:
		main._picked_patch(pick.path_join("%s.ips" % r.id))
	var first: Dictionary = records[0]
	main.library.delete(shas.BPRE) # Radical Red's original is gone: its card says so
	main._select_rom(first.sha1)
	DirAccess.make_dir_recursive_absolute(main.library.saves_dir)
	var sav := FileAccess.open(main.library.save_path(first.sha1), FileAccess.WRITE)
	var blank := PackedByteArray()
	blank.resize(0x20000)
	blank.fill(0xFF)
	blank.encode_u32(0xFF8, 0x08012025) # sector 1's signature
	sav.store_buffer(blank)
	sav.close()
	main._fill_roms()
	await snap("lobby-library-hacks", main.lobby)
	await process_frame
	for sc in main.lobby.find_children("*", "ScrollContainer", true, false):
		for l in main.lobby.find_children("*", "Label", true, false):
			if l.text.begins_with(Lang.t("Missing the original ROM: %s").substr(0, 8)): # the card that names the missing dump
				sc.scroll_vertical += int(l.global_position.y - sc.global_position.y) - int(sc.size.y * 0.55) # that card in the lower half, the complete one above it
				break
	await process_frame
	await process_frame
	await snap("lobby-library-hacks-cards", main.lobby)
	await drop(main)


func open_local(main: Node) -> Node:
	main.lobby.hide()
	var s := LocalGame.new()
	s.setup(main.start_relay, func(i: Dictionary): main.local_info = i, "192.168.1.20:7777", main.hotspot, main._play_missing)
	# a home network and a virtual one, whatever the machine that takes the captures has: both choices in the picture, no real address in it
	s._host.ifaces = func() -> Array: return [{"name": "wlan0", "addresses": ["192.168.1.20"]}, {"name": "tailscale0", "addresses": ["100.90.1.2"]}]
	main.add_child(s)
	await process_frame
	return s


# The Local game: the two cards, hosting, the scanner's ways, the joiner's waiting screen and its ends
func local_game() -> void:
	var main = await new_main()
	var s = await open_local(main)
	await snap("local-start", s)
	records[-1].merge(join_measure(s))
	if main.hotspot != null:
		s._create_on_phone()
		await snap("local-phone-opening-wifi", s)
		s._on_hotspot_failed("permission denied")
		await snap("local-phone-hotspot-failed", s)
		s._on_hotspot_started("DIRECT-tw-Pixel7", "k3m9q2x7")
		await snap("local-phone-hosting-qr", s)
		s.join_status.text = ""
		s._scan()
		await snap("local-scan-no-rom", s)
		s.play_check = Callable()
		s._scan()
		await snap("local-scan-opening", s)
		s._scan_watchdog(s._scan_id)
		await snap("local-scan-no-answer", s)
		s._on_scan_failed("no activity")
		await snap("local-scan-failed", s)
		s._on_scanned("not a wifi code")
		await snap("local-scan-not-a-wifi-code", s)
		s._on_wifi_failed("that Wi-Fi was not joined (declined, out of range or wrong password)")
		await snap("local-wifi-failed", s)
	else:
		s._host_here()
		await snap("local-pc-hosting", s)
	if main.relay != null:
		main.relay.stop()
		main.relay = null
	s._join("192.168.49.1:7777", Portal.ANY_ROOM)
	s.set_process(false)
	await snap("local-joiner-waiting", s)
	s._on_look({"state": "waiting"})
	await snap("local-joiner-host-not-in-game", s)
	s._on_look({"state": "ready"})
	await snap("local-joiner-host-ready", s)
	s.host_ready = false
	s.join_game.hide()
	s._last_look = {"state": "unreachable"}
	s._give_up()
	await snap("local-joiner-gave-up", s)
	await drop(main)


func join_measure(s: Node) -> Dictionary:
	var b := button(s, Lang.t("Join"))
	if b == null:
		return {"join_found": false}
	var r := b.get_global_rect()
	var font: Font = b.get_theme_font("font")
	var w := font.get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, b.get_theme_font_size("font_size")).x
	return {"join_found": true, "join_w_units": snappedf(r.size.x, 0.1), "join_h_units": snappedf(r.size.y, 0.1),
		"join_w_dp": snappedf(r.size.x * dp_per_unit(), 0.1), "join_h_dp": snappedf(r.size.y * dp_per_unit(), 0.1),
		"join_label_whole": w <= r.size.x - 8}


# The game screen's touch layout (UI2e): the picture's share of the view, how much of it the default keys cover, the smallest key in dp
# (the D-pad counts as its arm: a third of its side) and the key words wider than their key
func game_measure(main: Node) -> Dictionary:
	var v := view()
	var pic: Rect2 = main._picture_rect()
	var out := {"picture_units": [snappedf(pic.position.x, 0.1), snappedf(pic.position.y, 0.1), snappedf(pic.size.x, 0.1), snappedf(pic.size.y, 0.1)],
		"picture_share": snappedf(pic.get_area() / (v.x * v.y), 0.001)}
	if main.pad == null:
		return out
	var overlap := 0.0
	var hits: Array = []
	var smallest := 1e9
	var cut: Array = []
	var dpu := dp_per_unit()
	for n in main.pad.controls:
		var c: Control = main.pad.controls[n]
		var r := Rect2(c.global_position, c.size)
		var inter := r.intersection(pic)
		if inter.get_area() > 0.5:
			overlap += inter.get_area()
			hits.append(n)
		var side := minf(r.size.x, r.size.y) / (3.0 if n == "Dpad" else 1.0)
		smallest = minf(smallest, side * dpu)
		if c is Label:
			var font: Font = c.get_theme_font("font")
			var w := font.get_string_size(c.text, HORIZONTAL_ALIGNMENT_LEFT, -1, c.get_theme_font_size("font_size")).x
			if w > r.size.x - 4.0:
				cut.append("%s (%.0f of %.0f units)" % [c.text, w, r.size.x])
	out.merge({"keys_overlap_units2": snappedf(overlap, 1.0), "keys_overlapping": hits, "min_key_dp": snappedf(smallest, 0.1), "key_words_cut": cut})
	return out


func status_line(host: bool, partner: bool) -> Dictionary:
	return {"in_room": true, "host": host, "partner": partner, "room": "QK7P", "settings": {}}


func game_main() -> Node:
	var main = await new_main()
	var core := FakeCore.new()
	core.picture = picture
	main.core = core
	main.lobby.hide() # _play frees it before the game screen
	main._game_screen()
	await process_frame
	return main


# An online room: created and waiting for the partner, the partner in, a notice, a joiner who cannot reach the host
func online_room() -> void:
	var main = await game_main()
	main._on_status({"in_room": true, "host": true, "partner": false, "room": "QK7P", "settings": {}})
	await snap("room-created-waiting", main)
	main._on_status(status_line(true, true))
	main._notice(Lang.t("The host accepted: %s (%s)") % [main.settings.title("repel"), main.settings.value_text("repel", true)]) # main.gd _on_status's answer to a request
	await snap("room-notice-host-accepted", main)
	main._dismiss_notice()
	main._game_notice(Lang.t("Could not reach your partner. Try again later.")) # lobby_play.gd's words
	await snap("room-notice-unreachable", main)
	await drop(main)


# The game: touch keys, the menu, its pages and editors, the invitation, the overlays
func in_game() -> void:
	var main = await game_main()
	var st := status_line(true, true)
	st["x"] = {"me": {"g": 40, "m": "Rustboro"}, "peer": {"g": 55, "m": "Rustboro", "hp": [20, 40]}}
	main._on_status(st)
	main._update_partner(false)
	await snap("game-screen", main)
	records[-1].merge(game_measure(main))
	main._on_event({"code": "load_asked", "who": "Ana", "label": "Slot 2"}) # a question that comes up by itself while they play
	await snap("dialog-game-partner-asks-load", main, dialog_measure)
	await close_dialogs(main)
	main.flow_ctl._ask_quit()
	await snap("dialog-game-quit", main, dialog_measure)
	await close_dialogs(main)
	var inv := status_line(false, true)
	inv["invite"] = {"out": false, "who": "Player 1", "zone": "Route 103", "go": false}
	main._on_status(inv)
	main._update_partner(false)
	await snap("game-story-invitation", main)
	main._on_status(st)
	main._toggle_perf()
	await snap("game-perf-overlay", main)
	main._toggle_perf()
	main.extras_prefs.set_value("progress", "story")
	main.extras_prefs.set_value("party_hp", true)
	main._refresh_extras()
	main._update_partner(false)
	await snap("game-extras-overlay", main)
	var sv := status_line(true, true)
	sv["settings"] = {"guest": false, "shared": {}, "reqs": [], "mine": []}
	sv["saves"] = {"host": true, "together": true, "req": {"id": "0a1b2c3d-3", "label": "slot:1"},
		"auto": [{"id": "0a1b2c3d-6", "t": 1791636740, "zone": "Littleroot Town", "from": "slot:1", "both": true},
			{"id": "0a1b2c3d-5", "t": 1791636000, "zone": "Route 101", "pre": true, "both": true},
			{"id": "0a1b2c3d-2", "t": 1791634000, "zone": "Littleroot Town", "both": false}],
		"slots": [{"id": "0a1b2c3d-3", "t": 1791634500, "zone": "Oldale Town", "both": true}, false, false], "solo": false}
	sv["x"] = guide_x()
	main._on_status(sv)
	main._toggle_menu()
	await snap("game-menu", main.menu)
	UiPrefs.set_value("hide_codes", true)
	await snap("game-menu-codes-hidden", main.menu)
	UiPrefs.set_value("hide_codes", false)
	main._open_requests_page()
	await snap("game-requests", main.menu)
	main._open_menu_page()
	main._toggle_menu()
	main._open_saves()
	await snap("game-saves", main.saves_screen)
	main._toggle_menu()
	main._open_guide()
	await snap("game-route-guide", main.route_guide)
	var rgv = main.route_guide.view
	var ids: Array = []
	for shop in rgv.shops:
		ids.append_array(shop.items.map(func(it): return it.id))
	ids.append_array(rgv.gifts.map(func(g): return g.id))
	main.route_guide._reveal(ids)
	await process_frame
	var sc: Array = main.route_guide.find_children("*", "ScrollContainer", true, false)
	if not sc.is_empty():
		await process_frame
		# the shops section: scroll to the first priced row (a money or a points price) so the section is in view
		var first_row: Control = null
		for n in main.route_guide.find_children("*", "Control", true, false):
			var t: String = str(n.get("text")) if n.get("text") != null else ""
			if first_row == null and n.is_visible_in_tree() and (t.ends_with(" BP") or t.contains(" · $")) and t != "":
				first_row = n
		if first_row != null:
			sc[0].scroll_vertical = int(first_row.global_position.y - sc[0].global_position.y + sc[0].scroll_vertical - 160)
	await snap("game-route-guide-shops", main.route_guide)
	main._toggle_menu()
	main._open_game_settings()
	await snap("game-settings", main.game_settings)
	main._toggle_menu()
	main._open_layout_editor()
	await snap("editor-touch-layout", main.layout_editor)
	main.layout_editor.closed.emit()
	await process_frame
	main._open_overlay_editor()
	await snap("editor-overlays", main.overlay_editor)
	main.overlay_editor.closed.emit()
	await drop(main)


func guide_x() -> Dictionary:
	return {"rg": {"g": 0, "m": 16, "sec": 16, "a": "Route 104", "it": [
		{"k": RouteGuideData.BALL, "i": 13, "q": 2, "n": "Potion", "c": 1},
		{"k": RouteGuideData.HIDDEN, "i": 4, "q": 1, "n": "Poke Ball", "c": 0}],
		"en": [{"m": "land", "r": 20, "s": [{"s": 261, "n": "Poochyena", "lo": 2, "hi": 4, "p": 55}, {"s": 265, "n": "Wurmple", "lo": 3, "hi": 3, "p": 45}]},
			{"m": "old", "r": 30, "s": [{"s": 129, "n": "Magikarp", "lo": 5, "hi": 10, "p": 100}]}],
		"sh": [[{"i": 13, "p": 300, "n": "Potion"}, {"i": 4, "p": 200, "n": "Poke Ball"}],
			[{"i": 3, "p": 3000, "n": "Red Chair", "d": 1}, {"i": 7, "p": 2000, "n": "Blue Cushion", "d": 1}],
			[{"i": 17, "p": 16, "n": "Max Repel", "u": 1}, {"i": 21, "p": 48, "n": "Leftovers", "u": 1}, {"i": 5, "p": 24, "n": "Red Chair", "u": 1, "d": 1}]],
		"gf": [{"k": 1, "i": 13, "q": 3, "n": "Potion", "c": 1}, {"k": 2, "i": 25, "q": 5, "n": "Pikachu", "m": 1}, {"k": 3, "i": 129, "q": 0, "n": "Magikarp"}]}}


func settings_screen_of(main: Node) -> Node:
	for ch in main.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("settings_screen.gd"):
			return ch
	return null


func settings_measure(s: Node) -> Dictionary:
	var m := measure(s)
	var top: float = s.tabs.get_global_rect().position.y
	m["chrome_units"] = snappedf(top, 0.1)
	m["chrome_share"] = snappedf(top / view().y, 0.001)
	m["page_height"] = snappedf(s.tabs.get_global_rect().size.y, 0.1) # the options' own height (UI2c)
	m["layout"] = "dropdown" if s.page_pick.visible else ("rail+back" if s.back_slot.get_child_count() > 0 else "rail")
	return m


# Every Settings page from the lobby, with what sits above the page (its chrome) measured
func settings_pages() -> void:
	var main = await new_main()
	main._open_slot_settings()
	await process_frame
	var s = settings_screen_of(main)
	for i in s.tabs.get_child_count():
		var page: String = s.tabs.get_child(i).name
		s.show_page(page)
		if i == s.search_page: # with something to find, or the picture is an empty page
			s.search_field.text = Lang.t("Sound")
			s.search_field.text_changed.emit(s.search_field.text)
		for k in SETTLE_FRAMES:
			await process_frame
		count += 1
		var file := "%02d-settings-%02d-%s.png" % [count, i + 1, page.to_lower().replace(" ", "-")]
		if not headless:
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png(out_dir.path_join(file))
		records.append({"file": file, "name": "settings " + page}.merged(settings_measure(s)))
	await drop(main)


# The report, restore and .sav dialogs of Settings > About, over a scratch game (a stand-in ROM file, a save and a report built from them)
class FakeShare:
	extends RefCounted
	var answer := "old_android"

	func share_file(_path: String, _mime: String) -> String:
		return answer


func report_dialogs(s: Node) -> void:
	# the alpha scope hides the report zip (send_report returns at once), so these dialogs exist only with the scope off
	var scope_was := BetaScope.active
	BetaScope.active = false
	var b = s._bundle()
	var sha := "7".repeat(40)
	DirAccess.make_dir_recursive_absolute(b.library.dir)
	DirAccess.make_dir_recursive_absolute(b.library.saves_dir)
	var rom := FileAccess.open(b.library.rom_path(sha), FileAccess.WRITE)
	rom.store_buffer(PackedByteArray([1, 2, 3]))
	rom.close()
	var sav := PackedByteArray()
	sav.resize(131072)
	sav.encode_u32(0xFF8, 0x08012025)
	var sf := FileAccess.open(b.library.save_path(sha), FileAccess.WRITE)
	sf.store_buffer(sav)
	sf.close()
	b.selected = sha
	b.reports_dir = "user://shots_reports"
	b.backups_dir = "user://shots_backups"
	s.show_page(SettingsScreen.PAGE_ABOUT)
	s.send_report()
	await snap("dialog-report-send", s, dialog_measure)
	await close_dialogs(s)
	s.share_plugin = FakeShare.new()
	s.send_report()
	await process_frame
	ChoiceDialog.current().confirm()
	await snap("dialog-report-fallback", s, dialog_measure)
	await close_dialogs(s)
	s.share_plugin = null
	var made: Dictionary = b.build()
	s.restore_from(made.path)
	await snap("dialog-restore-plan", s, dialog_measure)
	ChoiceDialog.current().confirm()
	await process_frame
	await snap("dialog-restore-done", s, dialog_measure)
	await close_dialogs(s)
	s.restore_from("user://shots_nothing.zip")
	await snap("dialog-restore-refused", s, dialog_measure)
	await close_dialogs(s)
	var sav_path := "user://shots_import.sav"
	var imp := FileAccess.open(sav_path, FileAccess.WRITE)
	imp.store_buffer(sav)
	imp.close()
	s.sav_from(sav_path)
	await snap("dialog-sav-slot", s, dialog_measure)
	await close_dialogs(s)
	s.sav_from(sav_path, 1)
	await snap("dialog-sav-plan", s, dialog_measure)
	await close_dialogs(s)
	BetaScope.active = scope_was


func close_dialogs(_n: Node) -> void:
	for d in ChoiceDialog.pending():
		d.cancel()
	await process_frame


# UI3a: the dialog showing, as the audit's section 4 specifies it: the panel's width (at most 560 units), the smallest button's height
# (56 units), whether the buttons are stacked, the button that has the focus, and whether the panel is inside the safe frame
func dialog_measure() -> Dictionary:
	var d = ChoiceDialog.current()
	if d == null:
		return {"dialog": null}
	var v := view()
	var pr: Rect2 = d.panel.get_global_rect()
	var min_h := 1e9
	var focus_text := ""
	var stacked := false
	for i in d.buttons.size():
		var b: Button = d.buttons[i]
		min_h = minf(min_h, b.size.y)
		if b.has_focus():
			focus_text = b.text
		if i > 0 and absf(b.global_position.x - d.buttons[0].global_position.x) < 1.0:
			stacked = true
	return {"dialog": {"panel_w_units": snappedf(pr.size.x, 0.1), "panel_h_units": snappedf(pr.size.y, 0.1), "button_min_h_units": snappedf(min_h, 0.1),
		"button_min_h_dp": snappedf(min_h * dp_per_unit(), 0.1), "stacked": stacked, "focus_on": focus_text, "buttons": d.buttons.map(func(b): return b.text),
		"inside_safe_frame": SafeFrame.rect(v).grow(0.5).encloses(pr)}}


# The questions and messages of Settings: cheat warning, reset, a profile, export, import, a refused import
func settings_dialogs() -> void:
	var main = await new_main()
	main._open_slot_settings(0, Settings.PAGE_CHEATS)
	await process_frame
	var s = settings_screen_of(main)
	var edit: LineEdit = find_all(s.tabs.get_child(2), "LineEdit", [])[0]
	edit.text = "enable cheat mode"
	edit.text_changed.emit(edit.text)
	var go: Button = button(s.tabs.get_child(2), Lang.t("Enable cheat mode..."))
	if go != null:
		go.pressed.emit()
		await snap("dialog-cheat-warning", s, dialog_measure)
		await close_dialogs(s)
	s.show_page(Settings.PAGE_COMMON)
	s._ask_reset_page(Settings.PAGE_COMMON)
	await snap("dialog-reset-page", s, dialog_measure)
	await close_dialogs(s)
	s._ask_profile("relaxed")
	await snap("dialog-apply-profile", s, dialog_measure)
	await close_dialogs(s)
	main.settings.set_value("own_skin", "brown", "t") # the row with the sample of the tone in use, then its list on a touch screen
	s._rows._sync_row(s.rows.own_skin)
	s._nav._go_to("own_skin")
	await snap("settings-skin-tone", s)
	if info.get("touch", false):
		var list := OptionSheet.open(s.rows.own_skin.ctl)
		await create_timer(0.4).timeout
		await snap("dialog-skin-tone-list", list)
		list.close()
		await create_timer(0.4).timeout
	s._export_dialog()
	await snap("dialog-export", s, dialog_measure)
	await close_dialogs(s)
	s._import_dialog()
	await snap("dialog-import", s, dialog_measure)
	await close_dialogs(s)
	s.import_text("not a configuration")
	await snap("dialog-import-refused", s, dialog_measure)
	await close_dialogs(s)
	await report_dialogs(s)
	await drop(main)
	main = await new_main() # the host leaving a Local game
	var lg = await open_local(main)
	lg._ask_end()
	await snap("dialog-local-leave", lg, dialog_measure)
	await close_dialogs(lg)
	await drop(main)


# ---- the contact sheet -------------------------------------------------------------------------------------------------------

# Draws the theme's font at each size it uses (body 16, heading 24, title 40, code 48, and 32), white on black, and reads the
# window back. Per size: the screen pixels one font pixel takes (size / 8 x px per unit), the colours found (2 = no blur: only the
# text and the ground), the lengths of the horizontal runs of lit pixels, and "even": every run a whole multiple of one font pixel,
# so every font pixel is drawn equally wide (at x.5 px per unit the 24 and 40 sizes take 7.5 / 12.5 px: drawn 7 and 8 wide in turn).
const PROBE_SIZES := [16, 24, 32, 40, 48]
const PROBE_TEXT := "HIL1"


func font_probe() -> Dictionary:
	if headless:
		return {}
	var layer := CanvasLayer.new()
	layer.layer = 100
	root.add_child(layer)
	var ground := ColorRect.new()
	ground.color = Color.BLACK
	ground.size = view()
	layer.add_child(ground)
	var labels := []
	var y := 8.0
	for size in PROBE_SIZES:
		var l := Label.new()
		l.theme = UITheme.build()
		l.text = PROBE_TEXT
		l.add_theme_font_size_override("font_size", size)
		l.add_theme_color_override("font_color", Color.WHITE)
		l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0))
		l.add_theme_constant_override("outline_size", 0)
		l.position = Vector2(8, y)
		layer.add_child(l)
		labels.append(l)
		y += size * 1.6 + 8.0
	for i in SETTLE_FRAMES:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var ppu := px_per_unit()
	var out := {}
	for l: Label in labels:
		var size: int = l.get_theme_font_size("font_size")
		var r: Rect2 = l.get_global_rect()
		var x0 := int(floor(r.position.x * ppu))
		var y0 := int(floor(r.position.y * ppu))
		var x1 := mini(int(ceil(r.end.x * ppu)), img.get_width())
		var y1 := mini(int(ceil(r.end.y * ppu)), img.get_height())
		var colours := {}
		var runs := {}
		for py in range(y0, y1):
			var run := 0
			for px in range(x0, x1 + 1):
				var c := img.get_pixel(px, py) if px < x1 else Color.BLACK
				colours[c.to_html(false)] = true
				if c.get_luminance() > 0.5:
					run += 1
				elif run > 0:
					runs[run] = true
					run = 0
		var block := size / 8.0 * ppu
		var whole := absf(block - roundf(block)) < 0.05  # px per unit is window px / units shown: 2.502, not 2.5
		var even := whole and runs.keys().all(func(n): return n % int(roundf(block)) == 0)
		var lengths := runs.keys()
		lengths.sort()
		out[str(size)] = {"px_per_font_px": snappedf(block, 0.01), "colours": colours.size(), "runs": lengths.slice(0, 8), "even": even}
	layer.queue_free()
	await process_frame
	return out


func sheet() -> void:
	if headless:
		return
	var files: Array = records.map(func(r): return r.file)
	var thumb_w := 300.0
	var aspect := window_px.y / window_px.x
	var thumb := Vector2(thumb_w, thumb_w * aspect) if aspect <= 1.4 else Vector2(200, 200 * aspect)
	var cols := 8 if aspect > 1.4 else 6
	var cell := thumb + Vector2(12, 40)
	var rows := ceili(files.size() / float(cols))
	var vp := SubViewport.new()
	vp.size = Vector2i(int(cell.x * cols + 12), int(cell.y * rows + 64))
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.transparent_bg = false
	root.add_child(vp)
	var bg := ColorRect.new()
	bg.color = Color("07130f")
	bg.size = Vector2(vp.size)
	vp.add_child(bg)
	var theme := UITheme.build()
	var head := Label.new()
	head.theme = theme
	head.position = Vector2(12, 12)
	var mh := measures_head()
	head.text = "%s  %s  %dx%d px  %.1f in  view %dx%d units  %.2f dp/unit  body %.1f dp" % [info.get("name", ""), info.get("lang", ""), window_px.x, window_px.y,
		float(info.inches), mh.view_units[0], mh.view_units[1], mh.dp_per_unit, mh.body_font_dp]
	vp.add_child(head)
	for i in files.size():
		var at := Vector2(12 + (i % cols) * cell.x, 56 + (i / cols) * cell.y)
		var img := Image.load_from_file(out_dir.path_join(files[i]))
		img.resize(int(thumb.x), int(thumb.y), Image.INTERPOLATE_BILINEAR)
		var tex := TextureRect.new()
		tex.texture = ImageTexture.create_from_image(img)
		tex.position = at
		vp.add_child(tex)
		var l := Label.new()
		l.theme = theme
		l.text = files[i].get_basename().left(int(thumb.x / 6))
		l.position = at + Vector2(0, thumb.y + 4)
		l.add_theme_font_size_override("font_size", 8)
		vp.add_child(l)
	for i in 3:
		await process_frame
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png(out_dir.path_join("contact-sheet.png"))
	vp.queue_free()


const SAMPLES := {"D2": {"details": "log line"}, "D3": {"port": 7777}, "D12": {"name": "Pokemon Emerald"}, "D13": {"where": "192.168.1.20:7777"},
	"D14": {"room": "AB12"}, "D15": {"room": "AB12"}, "D19": {"why": "The save could not be read"}, "D21": {"mine": 3, "theirs": 4},
	"D22": {"who": "Your partner", "label": "Slot 2"}, "D57": {"who": "Maximiliano"}, "D40": {"from": "Radical Red 4.0", "to": "Radical Red 4.1"}, "D42": {"slot": 1, "name": "Radical Red 4.1"}, "D52": {"slot": 1, "name": "Radical Red 4.1", "when": "Dec 22 10:00", "what": "Deleted game", "game": true}, "D28": {"rejoin": true, "code": "declined"}, "D34": {}, "D35": {"warning": Settings.CHEAT_WARNING},
	"D36": {"page": "Common"}, "D37": {"name": "Relaxed", "count": 12}, "N1": {"text": "This hack or version is not supported. Choose a patch of a hack the app lists."},
	"N3": {"text": "That is not an address. It looks like 192.168.1.20:7777."}}


func notices_sheet() -> void:
	var main = await new_main()
	for id: String in Notices.IDS:
		var p: Dictionary = SAMPLES.get(id, {}).duplicate()
		for k: String in ["who", "warning", "page", "name", "what", "text"]: # the callers pass these already translated
			if p.has(k):
				p[k] = Lang.t(p[k])
		Notices.open(id, main, p, {})
		await snap("dialog-%s" % id, null, dialog_measure)
		await close_dialogs(main)
	for v: Array in [["risk", true, false], ["back", false, true], ["back-risk", true, true]]: # the other forms of "Is this <name>?"
		Notices.open("D57", main, {"who": "Maximiliano", "risk": v[1], "back": v[2]}, {})
		await snap("dialog-D57-%s" % v[0], null, dialog_measure)
		await close_dialogs(main)
	await add_game_dialogs(main)
	await drop(main)


# Adding a game: every sentence for a file or a zip that is not taken (file_guess.gd), the list of a zip's games and the wait
func add_game_dialogs(main) -> void:
	var whys := {}
	for k in ["japanese", "revision", "changed"]:
		whys[k] = FileGuess.sentence(k, "Pokémon LeafGreen", 2)
	for k in ["locked", "damaged", "too_large", "method", "empty", "archive"]:
		whys[k] = FileGuess.zip_sentence(k)
	whys["nothing"] = FileGuess.zip_sentence("other", "rom", "holiday_photo_0001.png, readme.txt, notes about the trip.pdf, ...")
	for k in whys:
		Notices.open("D4", main, {"why": whys[k]}, {})
		await snap("dialog-D4-%s" % k, null, dialog_measure)
		await close_dialogs(main)
	Notices.open("D7", main, {"why": FileGuess.zip_sentence("other", "patch", "readme.txt, cover.png")}, {})
	await snap("dialog-D7-zip", null, dialog_measure)
	await close_dialogs(main)
	var games := []
	for n in ["Pokemon - LeafGreen Version (USA, Europe) (Rev 1).gba", "esmeralda.gba", "Pokemon - Version Vert Feuille (France).gba", "firered.gba"]:
		games.append({"name": n})
	main.roms_ctl._ask_entry("", games, "rom")
	await snap("dialog-zip-games", null, dialog_measure)
	await close_dialogs(main)
	UI.choice(Lang.t("Opening the zip file..."), "", [{"text": Lang.t("Cancel"), "cancel": true}], {"name": "zip_opening", "owner": main})
	await snap("dialog-zip-opening", null, dialog_measure)
	await close_dialogs(main)

