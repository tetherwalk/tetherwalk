# SPDX-License-Identifier: GPL-3.0-or-later

## The setting "Skin tone" on the Settings screen: the sample beside each choice, the same numbers as lua/lib/skin.lua, kept across a
## restart, sent only when chosen, and left out of a game whose characters are not the ones it knows.
extends SceneTree

const Settings := preload("res://settings.gd")
const SkinTones := preload("res://skin_tones.gd")
const OptionRow := preload("res://option_row.gd")
const Hacks := preload("res://rom_hacks.gd")

var _n := 0
var _failed := 0


func _initialize() -> void:
	var e: Dictionary = Settings.new().entry("own_skin")
	_check("in_the_catalogue", not e.is_empty() and e.default == "game")
	var ids: Array = e.get("values", []).map(func(p): return p[0])
	_check("a_sample_for_each_choice", ids == SkinTones.TONES.keys(), str(ids))
	var lua := FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://").path_join("../../lua/lib/skin.lua").simplify_path())
	var rules := FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://").path_join("../../lua/lib/rules.lua").simplify_path())
	for id in ids:
		_check("the_game_takes_" + id, rules.contains('own_skin = { "game", "light", "tan", "brown", "dark" }'))
		if id != "game":
			var t: Array = SkinTones.TONES[id]
			_check("same_numbers_as_the_game_" + id, lua.contains("%s = { %d, %d, %d, %d, k = " % ([id] + t)), str(t))
	var seen := {}
	for id in ids:
		var img: Image = SkinTones.swatch(id).get_image()
		var c := img.get_pixel(10, 10)
		seen[c.to_html()] = id
		_check("round_and_solid_" + id, c.a == 1.0 and img.get_pixel(0, 0).a == 0.0)
	_check("all_different", seen.size() == ids.size(), str(seen))
	var light := SkinTones.toned(SkinTones.LIT, "light").get_luminance()
	var dark := SkinTones.toned(SkinTones.LIT, "dark").get_luminance()
	_check("light_is_lighter_and_dark_darker", light > SkinTones.toned(SkinTones.LIT, "game").get_luminance() and dark < SkinTones.toned(SkinTones.LIT, "brown").get_luminance())

	var clothes: Dictionary = Settings.new().entry("own_clothes")
	var hues: Array = clothes.get("values", []).map(func(q): return q[0])
	_check("clothes_off_by_default_and_a_sample_each", clothes.get("default") == "game" and hues == SkinTones.CLOTHES.keys(), str(hues))
	_check("the_game_takes_the_colours", rules.contains('own_clothes = { "game", "red", "blue", "green", "yellow", "purple", "orange", "pink", "teal" }'))
	var hair: Dictionary = Settings.new().entry("own_hair")
	var hairs: Array = hair.get("values", []).map(func(p): return p[0])
	_check("hair_off_by_default_and_a_sample_each", hair.get("default") == "game" and hairs == SkinTones.HAIRS.keys(), str(hairs))
	_check("the_game_takes_the_hair_colours", rules.contains('own_hair = { "game", "black", "blond", "red", "blue", "silver" }'))
	for id in hairs:
		if id != "game":
			var n: Array = SkinTones.HAIRS[id]
			_check("same_hair_numbers_as_the_game_" + id, lua.contains("%s = { %d, %d, %d, k = " % ([id] + n)), str(n))
	var colours := {}
	for id in hues:
		colours[SkinTones.clothes_swatch(id).get_image().get_pixel(10, 10).to_html()] = id
		if id != "game":
			var h: Array = SkinTones.CLOTHES[id]
			_check("same_hue_as_the_game_" + id, lua.contains("%s = { %d, %d, %d, k = " % ([id] + h)), str(h))
	_check("all_colours_different", colours.size() == hues.size(), str(colours))

	var got: Array = []
	var row: Dictionary = OptionRow.build({"id": "own_skin", "kind": "choice", "label": "x", "default": "game", "values": e.values,
		"icon_of": SkinTones.swatch, "commit": func(v): got.append(v)})
	root.add_child(row.node)
	row.show.call("dark")
	var opt: OptionButton = row.ctl
	_check("the_closed_control_shows_the_sample", opt.icon == SkinTones.swatch("dark") and opt.get_item_icon(1) == SkinTones.swatch("light"))
	opt.item_selected.emit(2)
	_check("a_tap_chooses", got == ["tan"], str(got))
	row.node.free()

	var s := Settings.new()
	_check("nothing_changes_unless_chosen", s.values.own_skin == "game")
	s.set_value("own_skin", "brown", "2026-01-01")
	var cfg := ConfigFile.new()
	s.save_to(cfg)
	var again := Settings.new()
	again.load_from(cfg)
	_check("remembered", again.values.own_skin == "brown", str(again.values.own_skin))
	for h in Hacks.HACKS:
		_check("not_offered_on_another_cast", h.get("lacks", []).has("own_skin"), str(h.get("name", "")))
		_check("no_clothes_on_another_cast", h.get("lacks", []).has("own_clothes"), str(h.get("name", "")))
		_check("no_hair_on_another_cast", h.get("lacks", []).has("own_hair"), str(h.get("name", "")))
	print("SKT done checks=%d failed=%d" % [_n, _failed])
	quit(1 if _failed > 0 else 0)


func _check(name: String, ok: bool, detail := "") -> void:
	_n += 1
	if not ok:
		_failed += 1
	print("SKT %s=%s %s" % [name, "ok" if ok else "FAIL", detail if not ok else ""])
