# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "phone text" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files, no ROM): on a narrow phone
# a heading never runs under the button beside it, a time is never cut in two lines, and a sentence is never squeezed beside buttons.
extends "res://tests/ui/ui_base.gd"

const DiaryPage := preload("res://diary_page.gd")
const Editor := preload("res://touch_layout_editor.gd")
const LangTable := preload("res://lang.gd")
const Look := preload("res://ui_theme.gd")
const Prefs := preload("res://touch_prefs.gd")
const Saves := preload("res://saves_screen.gd")
const Widgets := preload("res://ui.gd")

const PHONE := Vector2(360, 780)

var stage: Control


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	stage = Control.new()
	stage.theme = Look.build()
	stage.size = PHONE
	root.add_child(stage)
	await diary_title()
	await editor_title()
	await save_file_row()
	read_only_text()
	finish_run()


func frames(n := 4) -> void:
	for i in n:
		await process_frame


# The lines a label shows, as the text of each
func lines_of(l: Label) -> PackedStringArray:
	var p := TextParagraph.new()
	p.add_string(l.text, l.get_theme_font("font"), l.get_theme_font_size("font_size"))
	p.width = l.size.x
	p.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND
	var out := PackedStringArray()
	for i in p.get_line_count():
		var r := p.get_line_range(i)
		out.append(l.text.substr(r.x, r.y - r.x).replace("\u00a0", " ").strip_edges())
	return out


func diary_title() -> void:
	for code in LangTable.CODES:
		LangTable.set_code(code)
		var page := DiaryPage.new()
		var card: Control = page._card({"t": 1763252000, "min": 134, "together": false, "with": "", "new_badges": 0, "team": []})
		card.size = Vector2(300, 100)
		stage.add_child(card)
		await frames()
		var title: Label = find_all(card, "Label", [])[0]
		var time: String = DiaryPage.PlayTime.text(134)
		var shown := lines_of(title)
		ok("diary_time_in_one_line_%s" % code, Array(shown).any(func(s): return s.contains(time)), str(shown))
		ok("diary_copy_has_plain_spaces_%s" % code, not DiaryPage._title({"t": 1763252000, "min": 134}).contains("\u00a0"))
		card.free()
		page.free()
	LangTable.set_code("en")


func editor_title() -> void:
	for code in LangTable.CODES:
		LangTable.set_code(code)
		var ed := Editor.new()
		ed.setup(Prefs.new(), ConfigFile.new(), "user://check_phone_text.cfg")
		ed.size = PHONE
		stage.add_child(ed)
		await frames()
		var title: Label = ed._title
		var font := title.get_theme_font("font")
		var px := title.get_theme_font_size("font_size")
		var widest := 0.0
		for word in title.text.split(" "):
			widest = maxf(widest, font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x)
		ok("layout_title_clear_of_the_help_%s" % code, title.size.x > 0.0 and widest <= title.size.x, "%s: %d in %d" % [title.text, widest, title.size.x])
		ed.free()
	LangTable.set_code("en")


# The words of a save file and its buttons: a sentence gets the whole width, a short line keeps the buttons beside it
func save_file_row() -> void:
	for case in [["long", "Save file 1 · Together · Empty: no game started yet. Every rule can still be changed.", true], ["short", "Has a save", false]]:
		var tail := HFlowContainer.new()
		tail.add_child(Widgets.button("Start", func(): pass))
		tail.add_child(Widgets.button("⋯", func(): pass, "ghost"))
		var row: Control = Saves.fit_row(Widgets.list_row("My game", case[1], Callable(), tail))
		Saves.stack_row(row, tail)
		row.size = Vector2(328, 60)
		stage.add_child(row)
		await frames(8)
		var words: Label = row.find_child("caption", true, false)
		ok("save_file_%s_row" % case[0], tail.get_parent().vertical == case[2] and words.get_line_count() <= 3,
			"stacked %s, %d lines in %d" % [tail.get_parent().vertical, words.get_line_count(), words.size.x])
		row.free()


# A text that can only be copied (an exported configuration, a report) reads on its own field, in both themes
func read_only_text() -> void:
	for scheme in ["dark", "light"]:
		Look._pal = Look.Tokens.palette(scheme == "dark", false)
		var p := Look.palette()
		var t := Theme.new()
		Look._fill(t)
		for case in [["TextEdit", "font_readonly_color"], ["LineEdit", "font_uneditable_color"]]:
			var ink := t.get_color(case[1], case[0])
			var ratio := contrast(ink, p.surface_3)
			ok("read_only_text_reads_%s_%s" % [scheme, case[0]], t.has_color(case[1], case[0]) and ratio >= 4.5, "%.2f" % ratio)
	Look._pal = {}


func contrast(a: Color, b: Color) -> float:
	var la := a.srgb_to_linear().get_luminance() + 0.05
	var lb := b.srgb_to_linear().get_luminance() + 0.05
	return maxf(la, lb) / minf(la, lb)
