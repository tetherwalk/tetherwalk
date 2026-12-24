# SPDX-License-Identifier: GPL-3.0-or-later

# PORTAL-LOOK headless check, run by portal/portal-look.test.mjs: what a new player must be able to read and reach, from the first
# start to the two sides of a Local game. Scratch cfg and library, no emulation. Prints "LOOK name=ok|FAIL detail" and "LOOK done failed=N".
extends SceneTree

const BetaScope := preload("res://beta_scope.gd")
const SetupAssistant := preload("res://setup.gd")
const LocalGame := preload("res://local_game.gd")
const Lang := preload("res://lang.gd")
const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")

const ROMS := "user://check_look_roms"

var failed := 0


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("LOOK %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	BetaScope.active = false
	Lang.set_code("en")
	if OS.get_environment("COOP_PORTAL_CFG") == "":
		printerr("check_portal_look: set COOP_PORTAL_CFG to a scratch file (portal/portal-look.test.mjs does)")
		quit(2)
		return
	OS.set_environment("COOP_PORTAL_ROMS", ROMS)
	DirAccess.make_dir_recursive_absolute(ROMS)
	await settle()
	await setup_focus()
	await setup_layout()
	await empty_lobby()
	await pages_on_a_panel()
	await intro_width()
	await headings()
	await info_square()
	await dialog_rows()
	print("LOOK done failed=%d" % failed)
	quit(1 if failed > 0 else 0)


func settle() -> void:
	for i in 4:
		await process_frame


func boot(show_setup: bool) -> Node:
	SetupAssistant.force_headless = show_setup
	var f := FileAccess.open(OS.get_environment("COOP_PORTAL_CFG"), FileAccess.WRITE)
	f.store_string("" if show_setup else "[portal]\nsetup=\"done\"\nbeta_notice=true\n")
	f.close()
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await settle()
	main.library.validator = func(_d): return ""
	return main


func drop(main: Node) -> void:
	for c in root.get_children():
		c.queue_free()
	await settle()


func focused() -> String:
	var c := root.gui_get_focus_owner()
	return "nothing" if c == null else str(c.name)


# ---- the setup assistant: the way on is the primary button and holds the focus ------------------------------------------------

func setup_focus() -> void:
	var main = await boot(true)
	var s: Control = main.setup_screen
	ok("setup_shown", s != null)
	if s == null:
		await drop(main)
		return
	ok("setup_first_focus_is_the_way_on", focused() == "setup_next", focused())
	for i in 3:
		if s.find_child("setup_add_rom", true, false) != null:
			break
		(s.find_child("setup_next", true, false) as Button).pressed.emit()
		await settle()
	var add: Button = s.find_child("setup_add_rom", true, false)
	var next: Button = s.find_child("setup_next", true, false)
	ok("setup_game_step_reached", add != null)
	if add != null:
		ok("setup_no_rom_add_is_primary", add.theme_type_variation == "PrimaryButton" and next.theme_type_variation != "PrimaryButton")
		ok("setup_no_rom_add_has_the_focus", focused() == "setup_add_rom", focused())
		s.set_rom("A Game")
		await settle()
		ok("setup_with_rom_next_is_primary", next.theme_type_variation == "PrimaryButton" and add.theme_type_variation != "PrimaryButton")
		ok("setup_with_rom_next_has_the_focus", focused() == "setup_next", focused())
		await create_timer(1.3).timeout
		await settle()
		ok("setup_first_rom_moves_on", s.index == 2 and focused() == "setup_next", "%d %s" % [s.index, focused()])
	await drop(main)


# Back and Next follow the card of a short step on a big view, and stay at the bottom on a phone
func setup_layout() -> void:
	var before := root.size
	var scale := root.content_scale_factor
	# the factor gives each window the logical view it has on a device: a phone is compact, a monitor is taller than the card
	for case in [[Vector2i(1920, 1080), 0.5], [Vector2i(412, 915), 1.75], [Vector2i(2560, 1440), 0.5]]:
		var view: Vector2i = case[0]
		root.size = view
		root.content_scale_factor = case[1]
		var main = await boot(true)
		var s: Control = main.setup_screen
		await settle()
		var nav: Control = s.find_child("setup_nav", true, false)
		var card: Control = s.get("page_box").get_child(0)
		var gap: float = nav.get_global_rect().position.y - card.get_global_rect().end.y
		var under: float = s.get_viewport_rect().size.y - nav.get_global_rect().end.y
		var tag := "%dx%d" % [view.x, view.y]
		if view.x < view.y:
			ok("setup_nav_at_the_bottom_" + tag, under < 60.0, "under %f gap %f" % [under, gap])
		else:
			ok("setup_nav_under_the_card_" + tag, gap >= 0.0 and gap < 60.0, "gap %f under %f" % [gap, under])
		if view.x == 2560: # the window shrinks: the buttons stay on the screen
			root.size = Vector2i(1280, 400)
			await settle()
			await settle()
			ok("setup_nav_stays_in_a_shrunk_window", nav.get_global_rect().end.y <= s.get_viewport_rect().size.y + 0.5,
				"%s view %s" % [nav.get_global_rect(), s.get_viewport_rect().size])
		await drop(main)
	root.size = before
	root.content_scale_factor = scale
	await settle()


# ---- a lobby with a game in the library and no game played yet ----------------------------------------------------------------

func empty_lobby() -> void:
	var main = await boot(false)
	var bytes := PackedByteArray()
	bytes.resize(0x200)
	bytes.fill(7)
	var path := "user://check_look_pick.gba"
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()
	main._picked_rom(path)
	await settle()
	var card: Control = main.games_card_ctrl
	var new_game: Control = main.new_game_btn
	ok("empty_lobby_shows_my_games", card.is_visible_in_tree() and main.games_box.find_child("GamesEmpty", true, false) != null)
	ok("empty_lobby_new_game_comes_first", new_game.get_global_rect().position.y < card.get_global_rect().position.y,
		"new game y %f, My games y %f" % [new_game.get_global_rect().position.y, card.get_global_rect().position.y])
	ok("empty_lobby_has_no_save_files_button", main.games_box.find_child("SaveSlots", true, false) == null)
	await drop(main)


# ---- the text of the pages over the picture stands on a panel -----------------------------------------------------------------

func local_screen(host_only: bool, join_only: bool) -> LocalGame:
	var s := LocalGame.new()
	s.host_only = host_only
	s.join_only = join_only
	s.find_to = PackedStringArray(["127.0.0.1"])
	s.setup(func(): return "", func(_i): pass, "", null)
	root.add_child(s)
	return s


func on_panel(n: Node, top: Node) -> bool:
	while n != null and n != top:
		if n is PanelContainer:
			return true
		n = n.get_parent()
	return false


func bare_text(s: Control) -> Array:
	var out: Array = []
	for l: Label in s.find_children("*", "Label", true, false):
		if l.is_visible_in_tree() and l.text != "" and not on_panel(l, s):
			out.append(l.text.left(30))
	return out


func pages_on_a_panel() -> void:
	for mode in [["local", false, false], ["join", false, true], ["host", true, false]]:
		var s := local_screen(mode[1], mode[2])
		await settle()
		var bare := bare_text(s)
		ok("%s_page_text_on_a_panel" % mode[0], bare.is_empty(), str(bare))
		s.queue_free()
		await settle()


# ---- the intro of the Local game is as wide as the cards under it --------------------------------------------------------------

func intro_width() -> void:
	root.size = Vector2i(1366, 768)
	await settle()
	var s := local_screen(false, false)
	await settle()
	await settle()
	var left := INF
	var right := -INF
	for l: Label in (s.intro as Control).find_children("*", "Label", true, false):
		if l.is_visible_in_tree() and l.theme_type_variation == "DimLabel":
			left = minf(left, l.get_global_rect().position.x)
			right = maxf(right, l.get_global_rect().end.x)
	var cards: Control = s.cards
	ok("intro_uses_the_width", cards.get("columns") == 2 and right - left >= 0.9 * cards.size.x, "%f of %f" % [right - left, cards.size.x])
	s.queue_free()
	await settle()


# ---- one heading says what the title says once; a long heading is not set in the large pixel size -----------------------------

func headings() -> void:
	var s := local_screen(false, true)
	await settle()
	var again: Array = s.find_children("*", "Label", true, false).filter(func(l): return l.theme_type_variation == "HeadingLabel" and l.text == "The game's code")
	ok("join_has_no_second_heading", again.is_empty())
	s.queue_free()
	var box := VBoxContainer.new()
	box.custom_minimum_size.x = 700 # with no width of its own both headings step down until their longest word fits
	root.add_child(box)
	var short := UI.label("Host a game", "HeadingLabel")
	var long := UI.label("Play side by side, without internet", "HeadingLabel")
	box.add_child(short)
	box.add_child(long)
	box.theme = UITheme.build()
	await settle()
	var a := short.get_theme_font_size("font_size")
	var b := long.get_theme_font_size("font_size")
	ok("long_heading_takes_a_smaller_step", b < a, "%d and %d" % [b, a])
	box.custom_minimum_size.x = 60
	box.size.x = 60
	await settle()
	var narrow := short.get_theme_font_size("font_size")
	ok("heading_steps_down_where_its_longest_word_does_not_fit", narrow < a, "%d and %d" % [narrow, a])
	box.queue_free()
	await settle()


func info_square() -> void:
	var row := HBoxContainer.new()
	row.custom_minimum_size.y = 200
	root.add_child(row)
	var b := UI.info_button("Save files", "Text")
	row.add_child(b)
	await settle()
	ok("info_button_stays_square_in_a_tall_row", is_equal_approx(b.size.x, b.size.y) and b.size.y >= UITheme.MIN_BUTTON, str(b.size))
	row.queue_free()
	await settle()


# ---- three buttons of a dialog: one row, or all stacked at full width with the primary first ----------------------------------

func dialog_rows() -> void:
	for view in [Vector2i(1366, 768), Vector2i(1024, 768), Vector2i(800, 1280)]:
		root.size = view
		await settle()
		var d = UI.choice("A title", "A body.", [{"text": "Keep looking for the other phone", "kind": "primary"}, {"text": "Scan the code on the other phone"},
			{"text": "Cancel and go back to the lobby", "cancel": true}])
		await settle()
		await settle()
		var ys := {}
		var xs := {}
		var widths := {}
		for b: Button in d.buttons:
			ys[roundi(b.global_position.y)] = true
			xs[roundi(b.global_position.x)] = true
			widths[roundi(b.size.x)] = true
		var first: Button = d.buttons[0]
		var stacked: bool = xs.size() == 1 and widths.size() == 1 and d.buttons.all(func(b): return b == first or b.global_position.y > first.global_position.y)
		ok("dialog_buttons_%dx%d_one_row_or_stacked" % [view.x, view.y], ys.size() == 1 or stacked,
			str(d.buttons.map(func(b): return b.get_global_rect())))
		d.queue_free()
		await settle()
