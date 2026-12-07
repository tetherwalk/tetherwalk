# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const UiPrefs := preload("res://ui_prefs.gd")
const UITheme := preload("res://ui_theme.gd")
const UI := preload("res://ui.gd")
const Lang := preload("res://lang.gd")
const Profiles := preload("res://profiles.gd")

var failed := 0


func ok(name: String, cond: bool, detail := "") -> void:
	print("B2 %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _init() -> void:
	var kept := UiPrefs.cfg
	UiPrefs.cfg = ConfigFile.new() # a scratch cfg with no path: nothing is saved
	ok("style_default_is_pixel", UiPrefs.style() == "pixel" and UiPrefs.pixel_titles() and UiPrefs.font() == "clean", UiPrefs.style())
	UiPrefs.cfg.set_value("ui", "font", "pixel") # a cfg of before the Style setting: the whole UI in the pixel face
	ok("legacy_font_pixel_is_full", UiPrefs.style() == "full" and UiPrefs.font() == "pixel", UiPrefs.style())
	UiPrefs.cfg.set_value("ui", "font", "clean")
	ok("legacy_font_clean_is_pixel", UiPrefs.style() == "pixel" and UiPrefs.font() == "clean", UiPrefs.style())
	UiPrefs.cfg.set_value("ui", "style", "modern") # the new key wins over the old one
	ok("style_wins_over_legacy", UiPrefs.style() == "modern" and not UiPrefs.pixel_titles(), UiPrefs.style())
	UiPrefs.set_value("style", "nonsense")
	ok("style_unknown_falls_back", UiPrefs.style() == "pixel", UiPrefs.style())

	var pixel: FontFile = UITheme.pixel_font()
	var t := UITheme.build() # the one shared Theme: rebuild() refills it in place, so each style is read right after its rebuild
	var widths := {}
	for s in UiPrefs.STYLES:
		UiPrefs.set_value("style", s)
		UITheme.rebuild()
		ok("style_%s_applies" % s, UiPrefs.style() == s)
		widths[s] = _width(t, "ChosenButton")
		var floor_ok: bool = ["DimLabel", "ErrorLabel", "CodeLabel"].all(func(v): return t.get_font_size("font_size", v) >= 16)
		ok("theme_%s_reading_floor_16" % s, floor_ok)
		match s:
			"modern":
				ok("theme_modern_titles_atkinson", t.get_font("font", "TitleLabel") != pixel and t.get_font("font", "HeadingLabel") != pixel
					and t.get_font("font", "TitleLabel").get_font_style() & TextServer.FONT_BOLD != 0 and t.get_font("font", "Button") != pixel,
					"%s %s %s" % [t.get_font("font", "TitleLabel") == pixel, t.get_font("font", "TitleLabel").get_font_style(), t.get_font("font", "Button") == pixel])
			"pixel":
				ok("theme_pixel_titles_pixel", t.get_font("font", "TitleLabel") == pixel and t.get_font("font", "HeadingLabel") == pixel and t.get_font("font", "Button") != pixel)
			"full":
				ok("theme_full_everything_pixel", t.get_font("font", "TitleLabel") == pixel and t.get_font("font", "Button") == pixel and t.default_font == pixel)
		await _cards_keep_words(t, s)
	var px := t
	UiPrefs.set_value("style", "pixel")

	var chosen := UI.button("Alone", func(): pass, "chosen")
	var plain := UI.button("Alone", func(): pass)
	var prim := UI.button("Alone", func(): pass, "primary")
	var cb := _width(px, "ChosenButton")
	ok("chosen_variation", chosen.theme_type_variation == "ChosenButton" and plain.theme_type_variation == "" and prim.theme_type_variation == "PrimaryButton")
	ok("chosen_edge_thicker_than_plain", cb >= 3 and cb > _width(px, "Button") and cb > _width(px, "PrimaryButton"), "%d vs %d" % [cb, _width(px, "Button")])
	chosen.free()
	plain.free()
	prim.free()

	for code in ["en", "es", "fr", "de", "it"]:
		Lang.set_code(code)
		var names := UiPrefs.STYLES.map(func(s): return UiPrefs.style_label(s))
		ok("labels_%s_distinct" % code, names.size() == 3 and names[0] != names[1] and names[1] != names[2] and names[0] != names[2], str(names))
	Lang.set_code("en")
	UiPrefs.cfg = kept
	print("B2 done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)


func _width(t: Theme, type: String) -> int:
	var sb := t.get_stylebox("normal", type)
	return (sb as StyleBoxFlat).border_width_left if sb is StyleBoxFlat else -1


# The profile cards of Settings and the starting-settings buttons of the first-run setup never break a word of a profile name, in any
# style or language (Full pixel's wide face broke "Recommended" of "Recommended co-op" inside the 150-unit card): the minimum width the
# helper gives is at least the longest word's width in the font the card draws, plus its box.
func _cards_keep_words(t: Theme, style: String) -> void:
	var holder := Control.new() # in the tree, where a type variation's box and face resolve as they do on screen
	holder.theme = t
	await process_frame # the root is busy while the script is being created
	root.add_child(holder)
	for code in ["en", "es", "fr", "de", "it"]:
		Lang.set_code(code)
		for id in ["original", "recommended", "relaxed", "challenge"]:
			var name: String = Lang.t(str(Profiles.find(id).name))
			var b := Button.new()
			b.theme_type_variation = "RailButton"
			b.text = name + "\nIn force"
			holder.add_child(b)
			UI.keep_words_whole(b, 150.0)
			var font: Font = b.get_theme_font("font")
			var fs := b.get_theme_font_size("font_size")
			var widest := 0.0
			for word in b.text.replace("\n", " ").split(" ", false):
				widest = maxf(widest, font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
			var need := widest + t.get_stylebox("normal", "RailButton").get_minimum_size().x # the box the variation draws: 32 units
			ok("cards_%s_%s_%s_whole_words" % [style, code, id], b.custom_minimum_size.x >= need and b.custom_minimum_size.x >= 150.0,
				"%s needs %.0f has %.0f" % [name, need, b.custom_minimum_size.x])
			if id == "recommended" and code == "en":
				print("B2 info cards_%s en recommended card min x = %.0f (need %.0f)" % [style, b.custom_minimum_size.x, need])
			b.free()
	holder.free()
	Lang.set_code("en")
