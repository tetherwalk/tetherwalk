# SPDX-License-Identifier: GPL-3.0-or-later

extends "res://tests/ui/ui_base.gd"

const GAMES := {
	"rr41": "964f951a0fdaf209e4ea1344883ef0d557bb3a80",
	"bpee": "f3ae088181bf583e55daf962a92bb46f4f1d07b7",
	"bpre": "41cb23d8dccc8ebd7c649cd8fbb58eeace6e2fdc",
}
const SLOT_ALONE := 2


func _initialize() -> void:
	if OS.get_environment("COOP_PORTAL_CFG") == "":
		printerr("check_profiles_path: set COOP_PORTAL_CFG to a scratch file (node portal/check.mjs profiles does)")
		quit(2)
		return
	OS.set_environment("COOP_PORTAL_ROMS", "user://check_profiles_roms")
	BetaScope.active = false # these checks cover every game and option the code keeps; the public release's own offer is checked in ui/check_ui_core.gd (beta_scope_checks)
	wipe("user://check_profiles_roms")
	var games: Array = Array(OS.get_environment("PROFILE_GAMES").split(",", false)) if OS.get_environment("PROFILE_GAMES") != "" else GAMES.keys()
	var only: Array = Array(OS.get_environment("PROFILE_IDS").split(",", false))
	for g: String in games:
		if not GAMES.has(g):
			ok("known_game_" + g, false, "not one of %s" % str(GAMES.keys()))
			continue
		var main_lacks: Array = await lacks_of(GAMES[g])
		for p: Dictionary in Profiles.available(false, main_lacks, g == "rr41"):
			if only.is_empty() or only.has(p.id):
				await one(g, GAMES[g], p.id)
	print("UI done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)


func lacks_of(sha: String) -> Array:
	var m = load("res://main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	var out: Array = m._lacks_of(sha)
	m.queue_free()
	await process_frame
	return out


# The card's line saying which profile is in force
func card_now(sc: Node) -> String:
	var l: Label = sc.find_child("profile_now", true, false)
	return l.text if l != null else "(no profile_now label)"


func one(g: String, sha: String, pid: String) -> void:
	var tag := "%s_%s" % [g, pid]
	var name_text: String = Profiles.find(pid).name
	DirAccess.remove_absolute(ProjectSettings.globalize_path(OS.get_environment("COOP_PORTAL_CFG")))
	clear_dialogs()
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.selected_rom = sha
	main.settings.use_slot(main.cfg, SLOT_ALONE)
	var core := FakeCore.new()
	main.core = core
	main.touch = true
	main._game_screen()
	main._on_status({"in_room": false, "settings": {"guest": false, "shared": {}, "reqs": [], "mine": []}})
	main._open_game_settings()
	await process_frame
	var gs = main.game_settings
	var pick: OptionButton = gs.find_child("profile_pick", true, false)
	var idx := -1
	for i in pick.item_count:
		if pick.get_item_text(i) == name_text:
			idx = i
	if idx < 0:
		ok("pick_lists_" + tag, false, "not in the picker")
		await drop(main)
		return
	var p: Dictionary = gs.profile_plan(pid)
	pick.select(idx)
	pick.item_selected.emit(idx)
	var apply: Button = gs.find_child("profile_apply", true, false)
	if p.changes.is_empty():
		ok("nothing_to_apply_" + tag, apply.disabled, "a profile with no change must not offer Apply")
	else:
		apply.pressed.emit()
		await process_frame
		var d = dlg_named("D37")
		ok("asks_first_" + tag, d != null)
		if d != null:
			button(d, "Apply").pressed.emit()
			await process_frame
	# (a) the values: each change holds, each skipped key stays at its default when the game cannot offer it
	var s: Settings = main.settings
	var wrong: Array = p.changes.filter(func(c): return not same(s.entry(c.id), s.values[c.id], c.to)).map(func(c): return "%s=%s want %s" % [c.id, s.values[c.id], c.to])
	ok("values_applied_" + tag, wrong.is_empty(), str(wrong))
	var leaked: Array = p.changes.filter(func(c): return s.is_hidden(c.id) or s.unavailable.has(c.id)).map(func(c): return c.id)
	ok("lacked_never_a_change_" + tag, leaked.is_empty(), str(leaked))
	var want: Dictionary = Profiles.values_of(s, pid)
	var off: Array = want.keys().filter(func(k): return s.entry(k).size() > 0 and s.is_hidden(k) and not p.skipped.any(func(x): return x.id == k))
	ok("lacked_listed_as_skipped_" + tag, off.is_empty(), str(off))
	# the running client got each changed rule, a limited opponent level as the level this game plays
	var missing: Array = []
	for c: Dictionary in p.changes:
		var e: Dictionary = s.entry(c.id)
		if s.is_shared(c.id) or (e.get("group", "") == "rules" and e.get("live", false)):
			if not core.lua.has('coop.client:set_rule("%s", %s)' % [c.id, Portal.to_lua(s.level_gets(c.id, c.to))]): # a limited opponent level goes out as the level the game plays
				missing.append(c.id)
	ok("reaches_the_running_game_" + tag, missing.is_empty(), str(missing))
	ok("preset_" + tag, s.preset == Profiles.preset_of(pid), s.preset) # a challenge itself, or the one the profile counts as
	# (b) close and reopen: the same values, the card names the profile
	main._close_game_settings()
	main._open_game_settings()
	await process_frame
	gs = main.game_settings
	var now := card_now(gs)
	ok("card_after_reopen_" + tag, now.contains(name_text) and not now.contains("with changes"), now)
	pick = gs.find_child("profile_pick", true, false)
	ok("picker_after_reopen_" + tag, pick.get_item_text(pick.selected) == name_text, pick.get_item_text(pick.selected))
	var kept: Dictionary = {}
	for c: Dictionary in p.changes:
		kept[c.id] = s.values[c.id]
	await drop(main)
	# (c) a new portal reading the same cfg (a restart): the values, the preset and the card
	var m2 = load("res://main.tscn").instantiate()
	root.add_child(m2)
	await process_frame
	m2.selected_rom = sha
	m2.settings.use_slot(m2.cfg, SLOT_ALONE)
	var lost: Array = kept.keys().filter(func(k): return not same(m2.settings.entry(k), m2.settings.values[k], kept[k]))
	ok("persists_after_restart_" + tag, lost.is_empty() and m2.settings.preset == s.preset, "%s preset %s" % [str(lost), m2.settings.preset])
	# (d) what a game start sends (main._play: the selected game's lacks and unavailable, then for_client)
	m2.settings.lacks = m2._lacks_of(sha)
	m2.settings.unavailable = m2._unavailable_of(sha)
	var sent: Dictionary = m2.settings.for_client()
	var not_sent: Array = []
	for k: String in kept:
		var e: Dictionary = m2.settings.entry(k)
		var got: Variant = sent.rules.get(k) if e.group == "rules" else sent.options.get(e.group, {}).get(k) if sent.options.get(e.group) is Dictionary else sent.options.get(k)
		if got == null or not same(e, got, m2.settings.level_gets(k, kept[k])): # a level the game limits goes out as the level it plays
			not_sent.append("%s=%s" % [k, got])
	ok("sent_at_game_start_" + tag, not_sent.is_empty(), str(not_sent))
	m2._open_slot_settings()
	await process_frame
	var found: Array = find_all(m2, "Label", []).filter(func(l): return l.name == "profile_now")
	var lt: String = found[0].text if not found.is_empty() else "(no profile_now label)"
	ok("card_after_restart_" + tag, lt.contains(name_text) and not lt.contains("with changes"), lt)
	ok("profile_saved_" + tag, m2.settings.profile == (pid if not p.changes.is_empty() else ""), m2.settings.profile)
	# one of its options changed back by hand: the card still names the profile, "with changes" (never "Original" or a guess)
	if not p.changes.is_empty():
		var c0: Dictionary = p.changes[0]
		m2.settings.set_value(c0.id, c0.from, Time.get_datetime_string_from_system(false, true))
		var gs2: Node = found[0] if not found.is_empty() else null
		while gs2 != null and not gs2.has_method("profile_now_text"):
			gs2 = gs2.get_parent()
		var t2: String = gs2.profile_now_text() if gs2 != null else "(no settings screen)"
		ok("card_after_hand_change_" + tag, t2.contains(name_text) and t2.contains("with changes"), t2)
	m2.queue_free()
	await process_frame
	clear_dialogs()


func same(e: Dictionary, a: Variant, b: Variant) -> bool:
	if Settings.kind_of(e) == "number":
		return is_equal_approx(float(a), float(b))
	return a == b


func drop(main: Node) -> void:
	main._close_game_settings()
	if main.game != null:
		main.game.queue_free()
	main.core = null
	main.queue_free()
	await process_frame
