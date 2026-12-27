# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const BetaScope := preload("res://beta_scope.gd")
const RomLibrary := preload("res://rom_library.gd")
const SlotStore := preload("res://slot_store.gd")
const Seats := preload("res://seats.gd")
const NewGame := preload("res://new_game.gd")
const UITheme := preload("res://ui_theme.gd")
const Settings := preload("res://settings.gd")
const QR := preload("res://qr.gd")
const LocalGame := preload("res://local_game.gd")
const Relay := preload("res://relay.gd")

const ROOT := "user://f2_new_game_check"
const SHA_A := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"
const SHA_B := "964f951a0fdaf209e4ea1344883ef0d557bb3a80"

var failed := 0
var fired: Array = []


func ok(name: String, cond: bool, detail := "") -> void:
	print("F2 %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	BetaScope.active = false
	_wipe(ROOT)
	var lib := RomLibrary.new()
	lib.dir = ROOT.path_join("roms")
	lib.saves_dir = ROOT.path_join("saves")
	lib.checkpoints_dir = ROOT.path_join("cps")
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	DirAccess.make_dir_recursive_absolute(lib.checkpoints_dir)
	var st := SlotStore.new(lib)
	var settings := Settings.new()
	var cfg := ConfigFile.new()
	var games := [{"sha1": SHA_A, "name": "Emerald"}, {"sha1": SHA_B, "name": "Radical Red"}]
	var prep := func(sha1: String) -> Dictionary:
		return {"name": "Emerald" if sha1 == SHA_A else "Radical Red", "hack_id": ""}

	# The page sits at the top, with no gap over it. Must be the first page of the run: only that one is laid out tall before it settles.
	var scale_mode := root.content_scale_mode
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	await process_frame
	var host := Control.new()
	host.theme = UITheme.build()
	host.size = Vector2(400, 860)
	root.add_child(host)
	var top := NewGame.new()
	top.setup(st, cfg, settings, [{"sha1": SHA_A, "name": "POKEMON EMER (BPEE)"}, {"sha1": SHA_B, "name": "POKEMON FIRE"}], prep)
	host.add_child(top)
	for i in 6:
		await process_frame
	var box: Control = top._box
	ok("page_starts_at_the_top", box.position.y == 0.0 and box.get_parent().size.y == box.size.y, "y=%s page=%s box=%s" % [box.position.y, box.get_parent().size, box.size])
	host.queue_free()
	root.content_scale_mode = scale_mode

	# pure rules: the first free place
	var rows := st.list(SHA_A, cfg)
	ok("first_free_empty", NewGame.first_free(rows) == 1 and not NewGame.is_full(rows))

	# two games: the picker comes first, then the questions with nothing preselected
	var ng := _wizard(st, cfg, settings, games, prep)
	ok("picker_two_games", ng.step == "game" and ng.find_child("ng_game_0", true, false) != null and ng.find_child("ng_game_1", true, false) != null)
	ng.find_child("ng_game_0", true, false).pressed.emit()
	ok("how_step", ng.step == "how" and ng.sha1 == SHA_A and ng.kind == "")
	var tg: Button = ng.find_child("ng_kind_together", true, false)
	var al: Button = ng.find_child("ng_kind_alone", true, false)
	ok("kind_nothing_preselected", tg != null and al != null and tg.theme_type_variation == "" and al.theme_type_variation == "" and ng.kind == "")
	ok("kind_no_options_button", ng.find_child("slot_create_options", true, false) == null)
	ok("kind_create_disabled", (ng.find_child("ng_create", true, false) as Button).disabled and (ng.find_child("ng_rules_change", true, false) as Button).disabled)
	ng._create()
	ok("kind_create_refused", fired.is_empty() and ng.slot == 0 and not st.exists(SHA_A, 1, cfg) and ng.message != "")
	ok("one_window_not_offered_here", ng.find_child("ng_two_here", true, false) == null)
	ng.one_window = true
	ng._draw()
	var here: Button = ng.find_child("ng_two_here", true, false)
	var asked := []
	ng.two_here.connect(func(): asked.append(1))
	if here != null:
		here.pressed.emit()
	ok("one_window_asks_and_makes_nothing", asked.size() == 1 and fired.is_empty() and ng.slot == 0 and not st.exists(SHA_A, 1, cfg))
	ok("rules_line", (ng.find_child("ng_rules", true, false) as Label).text.begins_with("Rules: "))

	# the choice enables Create; the slot is the first free one, named after the game
	ng.find_child("ng_kind_together", true, false).pressed.emit()
	ok("kind_chosen", ng.kind == "together" and not (ng.find_child("ng_create", true, false) as Button).disabled)
	ok("together_says_the_partner_needs_the_same_game", (ng.find_child("ng_hint", true, false) as Label).text.contains("same game") and (ng.find_child("ng_hint", true, false) as Label).visible)
	ng._create()
	# a co-op game is named before its first start: nothing starts until the game's name and the partner's are valid
	var step: Node = ng._names
	ok("together_asks_for_names", step != null and fired.is_empty() and ng.slot == 1 and st.exists(SHA_A, 1, cfg))
	var save: Button = step.find_child("ns_save", true, false)
	var gedit: LineEdit = step.find_child("ns_game", true, false)
	var pedit: LineEdit = step.find_child("ns_partner", true, false)
	ok("names_game_prefilled_partner_empty_blocks", gedit.text == "Emerald" and pedit.text == "" and save.disabled and (step.find_child("ns_hint", true, false) as Label).text.contains("Enter a name"), (step.find_child("ns_hint", true, false) as Label).text)
	save.pressed.emit()
	ok("names_empty_partner_cannot_start", fired.is_empty())
	pedit.text = "Ana 😀"
	pedit.text_changed.emit(pedit.text)
	ok("names_emoji_blocks_and_says_why", save.disabled and (step.find_child("ns_hint", true, false) as Label).text.contains("Partner"), (step.find_child("ns_hint", true, false) as Label).text)
	pedit.text = "Ana"
	pedit.text_changed.emit("Ana")
	gedit.text = "   "
	gedit.text_changed.emit("   ")
	ok("names_empty_game_blocks", save.disabled and (step.find_child("ns_hint", true, false) as Label).text.begins_with("Game name"))
	gedit.text = "x".repeat(25)
	gedit.text_changed.emit(gedit.text)
	ok("names_over_24_blocks", save.disabled and (step.find_child("ns_hint", true, false) as Label).text.contains("24"))
	gedit.text = "Our  Emerald run"
	gedit.text_changed.emit(gedit.text)
	ok("names_valid_enables_start", not save.disabled and (step.find_child("ns_hint", true, false) as Label).text == "")
	save.pressed.emit()
	ok("slot_first_free", fired.size() == 1 and fired[0] == [SHA_A, 1, "together"], str(fired))
	var named := st.get_slot(SHA_A, 1, cfg)
	ok("slot_named_by_the_player", named.get("name", "") == "Our Emerald run" and named.get("partner", "") == "Ana" and named.get("kind", "") == "together", str(named))
	_drop(ng)

	# a game together is there already: one window would go on with that one, so the wizard does not offer it as a new game
	var second := _wizard(st, cfg, settings, games, prep)
	second.one_window = true
	second.find_child("ng_game_0", true, false).pressed.emit()
	ok("one_window_not_offered_over_a_saved_pair", second.step == "how" and second.find_child("ng_two_here", true, false) == null)
	_drop(second)

	# alone takes the next one (slot 1 is configured, though nobody started it)
	fired.clear()
	ng = _wizard(st, cfg, settings, [games[0]], prep)
	ok("single_game_skips_picker", ng.step == "how" and ng.sha1 == SHA_A)
	ng.find_child("ng_kind_alone", true, false).pressed.emit()
	ng._create()
	ok("dispatch_alone", fired == [[SHA_A, 2, "alone"]], str(fired))
	_drop(ng)

	# Change makes the slot (a record to edit) and says which; Back before Create removes it again
	fired.clear()
	var opened: Array = []
	ng = _wizard(st, cfg, settings, [games[0]], prep)
	ng.open_rules.connect(func(n: int): opened.append(n))
	ng.find_child("ng_kind_together", true, false).pressed.emit()
	ng.find_child("ng_rules_change", true, false).pressed.emit()
	ok("change_opens_rules_of_new_slot", opened == [3] and st.exists(SHA_A, 3, cfg) and fired.is_empty(), str(opened))
	ok("change_locks_kind", (ng.find_child("ng_kind_alone", true, false) as Button).disabled)
	st.update(SHA_A, 3, {"preset": "nuzlocke"}, cfg)
	ng.refresh()
	ok("rules_line_custom", (ng.find_child("ng_rules", true, false) as Label).text == "Rules: Custom", (ng.find_child("ng_rules", true, false) as Label).text)
	ng.request_back()
	ok("back_discards_unplayed_slot", not st.exists(SHA_A, 3, cfg))
	_drop(ng)

	# Back from the naming step: the file only Create made goes again, so the other way can still be chosen
	fired.clear()
	ng = _wizard(st, cfg, settings, [games[0]], prep)
	ng.find_child("ng_kind_together", true, false).pressed.emit()
	ng.find_child("ng_create", true, false).pressed.emit()
	var made_slot: int = ng.slot
	ng.request_back()
	await process_frame
	ng.find_child("ng_kind_alone", true, false).pressed.emit()
	ok("back_from_names_lets_the_way_change", ng.kind == "alone" and ng.slot == 0 and not st.exists(SHA_A, made_slot, cfg), "kind=%s slot=%d" % [ng.kind, ng.slot])
	_drop(ng)

	# a disk that refuses the names' write: the step stays and says so, the game does not start nameless
	fired.clear()
	ng = _wizard(st, cfg, settings, [games[0]], prep)
	ng.find_child("ng_kind_together", true, false).pressed.emit()
	ng.find_child("ng_create", true, false).pressed.emit()
	var blocker: String = st.sidecar_path(SHA_A) + Seats.tmp_suffix() # a folder where the temporary file goes: the write fails
	DirAccess.make_dir_recursive_absolute(blocker)
	ng._names.done.emit("Our game", "Ana")
	var said: Label = ng._names.hint
	ok("names_not_written_is_said", fired.is_empty() and said.text == "The change could not be saved on this device.", "fired=%s hint=%s" % [fired, said.text])
	DirAccess.remove_absolute(blocker)
	ng._names.done.emit("Our game", "Ana")
	ok("names_written_on_retry", fired.size() == 1 and str(st.get_slot(SHA_A, ng.slot, cfg).get("partner", "")) == "Ana", str(fired))
	st.delete(SHA_A, ng.slot, cfg)
	_drop(ng)

	# all six full: the replace prompt first, nothing is created
	fired.clear()
	for n in range(1, 7):
		if not st.exists(SHA_B, n, cfg):
			st.create(SHA_B, "alone" if n % 2 == 0 else "together", n, {}, {"name": "Radical Red"}, cfg)
	ok("full_rows", NewGame.is_full(st.list(SHA_B, cfg)) and NewGame.first_free(st.list(SHA_B, cfg)) == 0)
	ng = _wizard(st, cfg, settings, games, prep)
	ng.find_child("ng_game_1", true, false).pressed.emit()
	ok("full_prompt", ng.step == "full" and ng.find_child("ng_full_1", true, false) != null and ng.find_child("ng_full_6", true, false) != null and ng.find_child("ng_kind_alone", true, false) == null)
	ok("full_nothing_created", fired.is_empty() and st.list(SHA_B, cfg).all(func(r): return r.configured))
	# replacing: the slot goes (the confirm dialog is main's Notices; here the store does what its Delete does), then the questions come
	st.delete(SHA_B, 4, cfg)
	ng._recheck()
	ok("full_then_how_after_replace", ng.step == "how" and NewGame.first_free(st.list(SHA_B, cfg)) == 4)
	ng.find_child("ng_kind_alone", true, false).pressed.emit()
	ng._create()
	ok("full_replaced_slot_taken", fired == [[SHA_B, 4, "alone"]], str(fired))
	_drop(ng)

	# the QR: encode and parse round trip, long names cut, the old plain format
	var info := {"ssid": "DIRECT-ab-Pixel", "password": "p;a:ss\\w", "server": "192.168.49.1:7777", "room": "k7m2", "game": SHA_A, "name": "Ana's phone"}
	var p := QR.join_parse(QR.join_text(info))
	ok("qr_round_trip", p.get("version") == 1 and p.ssid == "DIRECT-ab-Pixel" and p.password == "p;a:ss\\w" and p.server == "192.168.49.1:7777" and p.room == "K7M2" and p.game == SHA_A and p.name == "Ana's phone", str(p))
	ok("qr_fits", not QR.encode(QR.join_text(info)).is_empty())
	var old := QR.join_parse(QR.wifi_text("MyNet", "secret"))
	ok("qr_old_wifi", old.get("version") == 0 and old.ssid == "MyNet" and old.password == "secret" and not old.has("error"), str(old))
	var lan := QR.join_parse(QR.join_text({"server": "192.168.1.5:7777", "room": "ab12", "game": "radical-red", "name": "Mum"}))
	ok("qr_without_wifi", lan.get("version") == 1 and lan.ssid == "" and lan.room == "AB12" and lan.server == "192.168.1.5:7777" and lan.game == "radical-red", str(lan))
	ok("qr_not_ours", QR.join_parse("https://example.com").has("error") and QR.join_parse("").has("error"))
	var long := info.duplicate()
	long.name = "N".repeat(300)
	ok("qr_long_name_dropped", QR.join_text(long).length() <= QR.MAX_BYTES and QR.join_parse(QR.join_text(long)).room == "K7M2")

	# the relay: a reserved room exists before anybody joins, is released when empty, stays when occupied
	var relay := Relay.new()
	var code := relay.reserve_room()
	ok("relay_reserved", code != "" and relay.rooms.has(code) and relay.rooms[code].seats.all(func(s): return s == null))
	relay.release_room(code)
	ok("relay_released", not relay.rooms.has(code))
	var code2 := relay.reserve_room()
	relay.rooms[code2].seats[1] = "someone"
	relay.release_room(code2)
	ok("relay_keeps_occupied", relay.rooms.has(code2))

	# the host screen: the room is made first and its code is the one shown and the one in the QR
	var made: Array = []
	var released: Array = []
	var lg := LocalGame.new()
	lg.host_only = true
	lg.host_info = {"game": SHA_A, "name": "Ana"}
	lg.reserve_room = func() -> String:
		made.append("ROOM42")
		return "ROOM42"
	lg.release_room = func(c: String): released.append(c)
	lg.setup(func() -> String: return "", func(_i): pass, "", null, func() -> String: return "")
	root.add_child(lg)
	lg._on_hotspot_started_for_check("Net", "pw")
	var code_label: Label = lg.find_child("host_code", true, false)
	ok("host_room_before_code", made == ["ROOM42"] and code_label != null and code_label.text == "ROOM42", str(made))
	ok("host_waiting_text", (lg.find_child("host_waiting", true, false) as Label).text == "Waiting for your partner...")
	ok("host_hotspot_steps_join_the_wifi_first", lg.host_box.find_children("*", "Label", true, false).any(func(l): return l.text.contains("They join this Wi-Fi first")))
	ok("host_big_qr", lg.find_child("host_qr", true, false) != null)
	ok("host_no_join_controls", lg.server_edit == null or not lg.server_edit.is_visible_in_tree())
	var q := QR.join_parse(QR.join_text(lg.join_info("Net", "pw", "10.0.0.2:7777")))
	ok("host_qr_carries_code_and_game", q.room == "ROOM42" and q.game == SHA_A and q.name == "Ana" and q.ssid == "Net", str(q))
	lg.request_back()
	ok("host_back_releases_room", released == ["ROOM42"], str(released))
	lg.queue_free()

	_wipe(ROOT)
	print("F2 done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)


func _wizard(st: SlotStore, cfg: ConfigFile, settings: Settings, games: Array, prep: Callable) -> Node:
	var ng := NewGame.new()
	ng.setup(st, cfg, settings, games, prep)
	ng.started.connect(func(s: String, n: int, k: String): fired.append([s, n, k]))
	root.add_child(ng)
	return ng


func _drop(n: Node) -> void:
	n.queue_free()


func _wipe(path_: String) -> void:
	if not DirAccess.dir_exists_absolute(path_):
		return
	for d in DirAccess.get_directories_at(path_):
		_wipe(path_.path_join(d))
	for f in DirAccess.get_files_at(path_):
		DirAccess.remove_absolute(path_.path_join(f))
	DirAccess.remove_absolute(path_)
