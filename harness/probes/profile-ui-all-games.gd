# SPDX-License-Identifier: GPL-3.0-or-later

# A copy of profile-ui.gd with LeafGreen (bpge) added to GAMES; output harness/probes/profile-rules-all-games.json.
# After the run the rows are reduced to { game: { profile: rules } } (the format profiles-applied-together-lg reads, like profile-rules.json).
# Probe: the profile card's real UI path on Emerald and FireRed (no emulation).
# For each important profile and game: Common page -> pick -> Apply -> "See the changes" -> Apply, then the stored cfg is read back with a
# new Settings (the close/reopen of Settings and the restart of the portal), a new screen is built over it (what the picker shows) and
# the rules/options that would go to the game (for_client) are compared with the profile's values.
# Run: godot --headless --path portal/project --script <this file> -- --out=<json file>
# Prints one JSON line per (game, profile) and writes the same list to --out.
extends SceneTree

const Settings := preload("res://settings.gd")
const Profiles := preload("res://profiles.gd")
const SettingsScreen := preload("res://settings_screen.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const Portal := preload("res://portal.gd")

const GAMES := {"emerald": [], "firered": ["both_bikes"], "leafgreen": ["ai_plus", "both_bikes"]} # rom_library.gd: the record's "lacks" (adds LeafGreen)
const IDS := ["recommended", "relaxed", "challenge", "nuzlocke", "hardcore_nuzlocke", "soul_link", "soul_link_random", "randomlocke", "super_nuzlocke",
	"ironmon_standard", "easy", "hard", "cheat_sandbox"]


func find_all(n: Node, cls: String, out: Array) -> Array:
	if n.get_class() == cls:
		out.append(n)
	for c in n.get_children():
		find_all(c, cls, out)
	return out


func button(n: Node, text: String) -> Button:
	for b in find_all(n, "Button", []):
		if b.text == text:
			return b
	return null


func dlg_named(n: String) -> Control:
	for d in ChoiceDialog.pending():
		if d.name == n and d.is_inside_tree():
			return d
	return null


func screen_over(s: Settings, path: String, cfg: ConfigFile, in_game := false) -> Node:
	var sc := SettingsScreen.new()
	root.add_child(sc)
	sc.setup(s, cfg, path, {"guest": false, "shared": {}, "reqs": [], "mine": []} if in_game else {}, in_game)
	await process_frame
	return sc


func _init() -> void:
	var out_path := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out_path = a.substr(6)
	var rows: Array = []
	for game: String in GAMES:
		var lacks: Array = GAMES[game]
		var probe_s := Settings.new()
		probe_s.lacks = lacks.duplicate()
		var cheat_probe := Settings.new()
		cheat_probe.cheats_activated = true
		cheat_probe.lacks = lacks.duplicate()
		var hidden: Array = Profiles.available(false, lacks).map(func(p): return p.id)
		var hidden_all: Array = Profiles.available(true, lacks).map(func(p): return p.id)
		rows.append({"game": game, "kind": "available", "ids": hidden_all, "not_offered": IDS.filter(func(i): return not hidden_all.has(i))})
		for id: String in IDS:
			if not hidden_all.has(id):
				continue
			var row: Dictionary = {"game": game, "profile": id}
			var path := "user://l6_%s_%s.cfg" % [game, id]
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
			var s := Settings.new()
			s.lacks = lacks.duplicate()
			s.cheats_activated = id.begins_with("cheat_")
			var cfg := ConfigFile.new()
			var sc = await screen_over(s, path, cfg)
			var pick: OptionButton = sc.find_child("profile_pick", true, false)
			var list: Array = Profiles.available(s.cheats_activated, lacks)
			var idx: int = list.map(func(p): return p.id).find(id)
			pick.select(idx)
			pick.item_selected.emit(idx)
			# the plan the screen would apply, from the defaults
			var plan: Dictionary = sc.profile_plan(id)
			row["planned"] = plan.changes.size()
			row["skipped"] = plan.skipped.map(func(k): return "%s (%s)" % [k.id, k.why])
			sc.find_child("profile_apply", true, false).pressed.emit()
			await process_frame
			var d37: Control = dlg_named("D37")
			row["asked"] = d37 != null
			if d37 != null:
				button(d37, "See the changes").pressed.emit()
				await process_frame
				var dlg: Control = dlg_named("profile_dialog")
				row["list_dialog"] = dlg != null
				if dlg != null:
					dlg.confirm()
					await process_frame
			# every value the profile names (live in the catalog and not lacked) must hold now
			var want: Dictionary = Profiles.values_of(s, id)
			var bad: Array = []
			var n_ok := 0
			for k: String in want:
				var e: Dictionary = s.entry(k)
				if e.is_empty() or not e.live or lacks.has(k):
					continue
				if e.page == Settings.PAGE_CHEATS and not s.cheats_activated:
					continue
				var w: Variant = Settings.clamp_number(e, want[k]) if Settings.kind_of(e) == "number" else want[k]
				if s.values[k] == w:
					n_ok += 1
				else:
					bad.append("%s want %s got %s" % [k, str(w), str(s.values[k])])
			var rules_want := {}
			for k: String in want:
				var e0: Dictionary = s.entry(k)
				if e0.is_empty() or not e0.live or lacks.has(k) or e0.page == Settings.PAGE_CHEATS:
					continue
				rules_want[k] = Settings.clamp_number(e0, want[k]) if Settings.kind_of(e0) == "number" else want[k]
			row["rules"] = rules_want
			row["values_ok"] = n_ok
			row["values_bad"] = bad
			row["preset_after_apply"] = s.preset
			var not_changed: Array = plan.skipped.map(func(k): return k.id)
			row["not_in_catalog_or_lacked"] = not_changed
			# the values that go to the game now
			var sent: Dictionary = s.for_client()
			var in_rules := 0
			var miss: Array = []
			for k: String in want:
				var e: Dictionary = s.entry(k)
				if e.is_empty() or not e.live or lacks.has(k):
					continue
				if e.page == Settings.PAGE_CHEATS:
					continue
				var tgt: Dictionary = sent.rules if e.group == "rules" else (sent.options.convenience if e.group == "convenience" else sent.options)
				if tgt.has(k) and tgt[k] == s.values[k]:
					in_rules += 1
				else:
					miss.append(k)
			row["sent_ok"] = in_rules
			row["sent_missing"] = miss
			# close and reopen Settings: same Settings object, new screen; and the portal's restart: the cfg file read back
			var cfg2 := ConfigFile.new()
			var err: int = cfg2.load(path)
			row["cfg_read"] = err == OK
			var s2 := Settings.new()
			s2.lacks = lacks.duplicate()
			s2.load_from(cfg2)
			var diff: Array = []
			for k in s.values:
				if s.values[k] != s2.values.get(k):
					diff.append(k)
			row["restart_diff"] = diff
			row["preset_after_restart"] = s2.preset
			sc.queue_free()
			await process_frame
			var sc2 = await screen_over(s2, path, cfg2)
			var pick2: OptionButton = sc2.find_child("profile_pick", true, false)
			var list2: Array = Profiles.available(s2.cheats_activated, lacks)
			row["picker_shows"] = list2[pick2.selected].id if pick2.selected >= 0 else ""
			row["apply_greyed_on_reopen"] = sc2.find_child("profile_apply", true, false).disabled
			sc2.queue_free()
			await process_frame
			# mid-game: the same profile applied from a screen opened in a game (in_game=true)
			var s3 := Settings.new()
			s3.lacks = lacks.duplicate()
			s3.cheats_activated = s.cheats_activated
			var cfg3 := ConfigFile.new()
			var sc3 = await screen_over(s3, path.replace(".cfg", "_ig.cfg"), cfg3, true)
			var changes: Array = []
			sc3.changed.connect(func(k, v): changes.append(k))
			var plan3: Dictionary = sc3.profile_plan(id)
			sc3.find_child("profile_pick", true, false).select(idx)
			sc3.find_child("profile_apply", true, false).pressed.emit()
			await process_frame
			var d = dlg_named("D37")
			if d != null:
				button(d, "See the changes").pressed.emit()
				await process_frame
				var dd: Control = dlg_named("profile_dialog")
				if dd != null:
					dd.confirm()
					await process_frame
			row["ingame_changed_signals"] = changes.size()
			row["ingame_planned"] = plan3.changes.size()
			row["ingame_skipped"] = plan3.skipped.map(func(k): return "%s (%s)" % [k.id, k.why])
			sc3.queue_free()
			await process_frame
			rows.append(row)
			print("L6 " + JSON.stringify(row))
	if out_path != "":
		var f := FileAccess.open(out_path, FileAccess.WRITE)
		f.store_string(JSON.stringify(rows, "  "))
		f.close()
	quit(0)
