# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Portal := preload("res://portal.gd")
const BetaScope := preload("res://beta_scope.gd")
const BetaNotice := preload("res://beta_notice.gd")
const Lang := preload("res://lang.gd")
const LocalGame := preload("res://local_game.gd")
const NewGame := preload("res://new_game.gd")
const RomLibrary := preload("res://rom_library.gd")
const Settings := preload("res://settings.gd")
const SettingsScreen := preload("res://settings_screen.gd")
const SlotStore := preload("res://slot_store.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")

const ROOT := "user://f5_beta_notice_check"
const ONLINE_WORDS := ["online", "create a room", "crear una sala", "salle"]
# per language: the alpha word, the word for deleting, the path to the report zip, the line about playing together
const EXPECT := {
	"en": ["alpha", "deletes your games", "Settings > About > Send the report", "Playing together works on the same Wi-Fi or over a virtual network."],
	"es": ["alfa", "se borran tus partidas", "Ajustes > Acerca de > Enviar el informe", "Se puede jugar juntos en la misma wifi o por una red virtual."],
	"de": ["Alpha", "deine Spiele", "Einstellungen > Info > Bericht senden", "Zusammen spielen geht im selben WLAN oder über ein virtuelles Netzwerk."],
	"fr": ["alpha", "supprime tes parties", "Réglages > À propos > Envoyer le rapport", "Jouer à deux fonctionne sur le même Wi-Fi ou via un réseau virtuel."],
	"it": ["alpha", "cancella le tue partite", "Impostazioni > Informazioni > Invia il rapporto", "Si può giocare insieme sulla stessa rete Wi-Fi o tramite una rete virtuale."],
}

var failed := 0


func ok(name: String, cond: bool, detail := "") -> void:
	print("F5 %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func _initialize() -> void:
	call_deferred("_run")


func dlg(prefix: String) -> Control:
	for d in ChoiceDialog.pending():
		if str(d.name).begins_with(prefix) and d.is_inside_tree():
			return d
	return null


func texts(n: Node) -> String:
	var out := ""
	for c in n.find_children("*", "Control", true, false):
		if c is Label or c is Button or c is LineEdit:
			out += " " + str(c.get("text")).to_lower() + " " + str(c.get("placeholder_text") if c is LineEdit else "").to_lower()
	return out


# A visible control that talks about online games
func online_controls(n: Node) -> Array:
	var bad: Array = []
	for c in n.find_children("*", "Control", true, false):
		if not (c is Label or c is Button or c is LineEdit) or not (c as Control).is_visible_in_tree():
			continue
		var t := (str(c.get("text")) + " " + str(c.get("placeholder_text") if c is LineEdit else "")).to_lower()
		for w in ONLINE_WORDS:
			if t.contains(w):
				bad.append("%s '%s'" % [c.get_class(), t.left(40)])
	return bad


func _run() -> void:
	BetaScope.active = false
	Lang.set_code("en")
	var cfg_path := ROOT + ".cfg"
	var cfg := ConfigFile.new()

	# once
	ok("headless_shows_none_unasked", not BetaNotice.due(cfg))
	BetaNotice.force_headless = true
	ok("fresh_config_is_due", BetaNotice.due(cfg))
	ok("never_for_a_guest", not BetaNotice.due(cfg, true))
	ok("never_with_a_game_open", not BetaNotice.due(cfg, false, true))
	BetaNotice.mark(cfg)
	Portal.save_cfg(cfg, cfg_path)
	var again := ConfigFile.new()
	again.load(cfg_path)
	ok("flag_stored_and_reloaded", BetaNotice.seen(again) and not BetaNotice.due(again))
	BetaNotice.reset(again)
	ok("reset_makes_it_due_again", BetaNotice.due(again))
	BetaNotice.force_headless = false

	# words, in every language
	for code in EXPECT:
		Lang.set_code(code)
		var body := BetaNotice.body()
		var miss: Array = []
		for w in EXPECT[code]:
			if not body.contains(w) and not Lang.t("This is an alpha").contains(w):
				miss.append(w)
		ok("words_" + code, miss.is_empty(), str(miss))
	# three short sentences after the title, in both variants, and no promise of anything to come
	for shipped_scope: bool in [false, true]:
		BetaScope.active = shipped_scope
		Lang.set_code("en")
		var plain_body := BetaNotice.body()
		ok("three_sentences_%s" % ("shipped" if shipped_scope else "full"), plain_body.split("\n\n").size() == 3 and plain_body.length() < 300
			and not plain_body.contains("soon") and not plain_body.contains("being built"), "%d %s" % [plain_body.length(), plain_body])
	# the shipped scope (no report zip in the UI): no word of "Send the report"
	BetaScope.active = true
	for code in EXPECT:
		Lang.set_code(code)
		var shipped := BetaNotice.body()
		var wrong: Array = []
		if shipped.contains(EXPECT[code][2]) or shipped.contains(Lang.t("Send the report")):
			wrong.append("still sends the player to the report zip")
		if not shipped.contains(EXPECT[code][3]):
			wrong.append("playing together line")
		if not shipped.contains(Lang.t("Save files")) or not shipped.contains(Lang.t("Export this save (.sav)")):
			wrong.append("how to keep a game outside the app")
		ok("shipped_words_" + code, wrong.is_empty(), str(wrong))
	Lang.set_code("en")
	BetaNotice.open(root, func(): pass)
	await process_frame
	var plain := dlg("beta_notice_dialog")
	ok("shipped_has_no_button_to_the_zip", plain != null and plain.find_child("ok", true, false) != null and plain.find_child("backup", true, false) == null)
	if plain != null:
		plain.confirm()
	await process_frame
	await process_frame
	# the Voice section carries the Experimental mark while voice is offered only on the Wi-Fi rule
	var vsc := SettingsScreen.new()
	root.add_child(vsc)
	vsc.voice_offered = true
	vsc.setup(Settings.new(), ConfigFile.new(), cfg_path, {}, false)
	await process_frame
	var vsec: Node = vsc.find_child("VoiceSection", true, false)
	ok("voice_section_marked_experimental", vsec != null and (vsec.find_child("experimental_tag", true, false) != null) == BetaScope.voice_lan_experimental() and BetaScope.voice_lan_experimental())
	vsc.queue_free()
	BetaScope.active = false
	Lang.set_code("en")
	BetaNotice.open(root, func(): pass)
	await process_frame
	ok("dialog_opens", dlg("beta_notice_dialog") != null)
	var shown := dlg("beta_notice_dialog")
	ok("dialog_has_ok_and_backup", shown != null and shown.find_child("ok", true, false) != null and shown.find_child("backup", true, false) != null)
	if shown != null:
		shown.confirm()
	await process_frame
	await process_frame

	# about
	var cfg2 := ConfigFile.new()
	BetaNotice.mark(cfg2)
	var sc := SettingsScreen.new()
	root.add_child(sc)
	sc.setup(Settings.new(), cfg2, cfg_path, {}, false)
	await process_frame
	var btn: Button = sc.about_box.find_child("about_beta_notice", true, false) if sc.about_box != null else null
	ok("about_has_the_button", btn != null)
	if btn != null:
		btn.pressed.emit()
		await process_frame
		var again_dlg := dlg("beta_notice_dialog")
		ok("about_reopens_the_notice", again_dlg != null)
		ok("about_leaves_the_flag", BetaNotice.seen(cfg2))
		if again_dlg != null:
			again_dlg.cancel()
			await process_frame
	sc.queue_free()
	await process_frame

	# online stays hidden
	ok("online_flag_is_false", BetaScope.ONLINE_ROOMS_OFFERED == false)
	var lib := RomLibrary.new()
	lib.dir = ROOT.path_join("roms")
	lib.saves_dir = ROOT.path_join("saves")
	lib.checkpoints_dir = ROOT.path_join("cps")
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	DirAccess.make_dir_recursive_absolute(lib.checkpoints_dir)
	var st := SlotStore.new(lib)
	var ng := NewGame.new()
	ng.setup(st, ConfigFile.new(), Settings.new(), [{"sha1": "f3ae088181bf583e55daf962a92bb46f4f1d07b7", "name": "Emerald"}], func(_s): return {"name": "Emerald", "hack_id": ""})
	root.add_child(ng)
	await process_frame
	ok("new_game_no_online_control", online_controls(ng).is_empty(), str(online_controls(ng)))
	ng.queue_free()
	for mode in ["host", "join", "continue", "plain"]:
		var lg := LocalGame.new()
		lg.margins_override = [0, 0, 0, 0]
		match mode:
			"host":
				lg.host_only = true
				lg.host_info = {"game": "f3ae088181bf583e55daf962a92bb46f4f1d07b7", "name": "Ana"}
				lg.reserve_room = func() -> String: return "ROOM42"
			"join":
				lg.join_only = true
			"continue":
				lg.join_only = true
				lg.continue_guest = true
				lg.continue_plan = {"role": "guest", "partner": "Ana", "pair": "p1"}
		lg.setup(func() -> String: return "", func(_i): pass, "", null)
		root.add_child(lg)
		await process_frame
		ok("screen_%s_no_online_control" % mode, online_controls(lg).is_empty(), str(online_controls(lg)))
		lg.queue_free()
		await process_frame

	# the lobby itself
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	await process_frame
	ok("lobby_online_rooms_off", main.online_rooms == false)
	ok("lobby_online_entries_hidden", main.play_online.all(func(c): return not c.is_visible_in_tree()))
	ok("lobby_no_online_control", online_controls(main.lobby).is_empty(), str(online_controls(main.lobby)))
	ok("lobby_headless_no_notice", dlg("beta_notice_dialog") == null)
	main.queue_free()
	await process_frame
	print("F5 done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)
