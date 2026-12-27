# SPDX-License-Identifier: GPL-3.0-or-later

## The list a species option is chosen from: a search field over "Game's own" and every Pokémon in National Dex order, in the
## portal's one dialog (so back, the controller's focus and the phone's width are the dialog's).
extends RefCounted

const Gamepad := preload("res://gamepad.gd")
const UI := preload("res://ui.gd")
const Lang := preload("res://lang.gd")
const SpeciesNames := preload("res://species_names.gd")

# The accented letters of the names and of what a keyboard types, to their plain ones
const PLAIN := {"á": "a", "à": "a", "â": "a", "ä": "a", "é": "e", "è": "e", "ê": "e", "ë": "e", "í": "i", "ì": "i", "î": "i", "ï": "i",
	"ó": "o", "ò": "o", "ô": "o", "ö": "o", "ú": "u", "ù": "u", "û": "u", "ü": "u", "ñ": "n", "ç": "c"}
const JUMP := 20 # rows LB / RB move by: 387 of them one by one is too far for a controller


static func fold(text: String) -> String:
	var out := text.to_lower().strip_edges()
	for c: String in PLAIN:
		out = out.replace(c, PLAIN[c])
	return out


## taken: {National Dex number: why it cannot be chosen}. on_pick(nat) runs after the dialog has closed; 0 is the game's own.
static func open(owner: Node, title: String, rom_file: String, game: String, current: int, taken: Dictionary, on_pick: Callable) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	var search := UI.edit(Lang.t("Search by name or number"))
	search.name = "species_search"
	UI.speak(search, Lang.t("Search by name or number"))
	var head := VBoxContainer.new()
	head.add_child(search)
	if Input.get_connected_joypads().any(func(d: int) -> bool: return not Gamepad.maybe_none(d)):
		head.add_child(UI.label(Lang.t("LB / RB: move %d rows") % JUMP, "DimLabel"))
	var none := UI.label(Lang.t("No Pokémon matches."), "DimLabel")
	none.name = "species_none"
	none.visible = false
	box.add_child(none)
	var rows: Array = [] # [button, folded name, number]
	var holder := {}
	var start: Button = null
	for nat in SpeciesNames.LAST + 1:
		var name := Lang.t("Game's own") if nat == 0 else SpeciesNames.title(rom_file, game, nat)
		var text := name if nat == 0 else "%03d  %s" % [nat, name]
		if taken.has(nat):
			text = "%s (%s)" % [text, taken[nat]]
		var b := UI.button(text, func():
			holder.dialog.cancel()
			on_pick.call(nat), "primary" if nat == current else "")
		b.name = "sp_%d" % nat
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.disabled = taken.has(nat)
		box.add_child(b)
		rows.append([b, fold(name), nat])
		if nat == current:
			start = b
	search.text_changed.connect(func(typed: String):
		var q := fold(typed)
		var number := int(q) if q.is_valid_int() else -1
		var found := 0
		for r: Array in rows:
			r[0].visible = q == "" or (r[2] == number if number >= 0 else str(r[1]).contains(q))
			found += int(r[0].visible)
		none.visible = found == 0)
	holder.dialog = UI.choice(title, "", [{"text": Lang.t("Close"), "cancel": true, "name": "close"}],
		{"name": "species_picker", "head": head, "jump": JUMP, "content": box, "owner": owner})
	if start != null:
		UI.focus_soon(start) # after the dialog's own first focus
	return holder.dialog
