# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const LanBeacon := preload("res://lan_beacon.gd")
const LanFind := preload("res://lan_find.gd")
const LobbyPlay := preload("res://screens/lobby_play.gd")
const Lang := preload("res://lang.gd")
const Portal := preload("res://portal.gd")
const SoloPlay := preload("res://screens/solo_play.gd")
const SlotStore := preload("res://slot_store.gd")
const RomLibrary := preload("res://rom_library.gd")

const PORT := 47311
const PAIR := "0a1b2c3d"
const SHA := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"
const ROOT := "user://solo_play_check"

var failed := 0


func ok(name: String, cond: bool, detail := "") -> void:
	print("SOLO %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


class FakeCore extends RefCounted:
	var calls: Array = []
	func run_lua(code: String) -> void:
		calls.append(code)


class FakePanels extends RefCounted:
	var said: Array = []
	func _game_notice(text: String) -> void:
		said.append(text)


class FakePlay extends RefCounted:
	var switched := 0
	var real: LobbyPlay
	func start_switch() -> void:
		switched += 1
		real.start_switch()


class FakeProbe extends RefCounted:
	var asked := ""
	var verdict := ""
	var why := ""
	func start(host: String, port: int) -> void:
		asked = "%s:%d" % [host, port]
	func poll() -> String:
		return verdict
	func cancel() -> void:
		pass


class FakeSettings extends RefCounted:
	var sha1 := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"
	var game_name := "Emerald"


class FakeRoms extends RefCounted:
	var store: SlotStore
	func _slot_store() -> SlotStore:
		return store


class FakeShell extends Control:
	var core: Variant = FakeCore.new()
	var playing_slot := 2
	var alone_told := false
	var solo_quiet := true
	var had_partner := false
	var server_text := ""
	var probe_room := ""
	var cfg := ConfigFile.new()
	var panels_ctl := FakePanels.new()
	var play_ctl := FakePlay.new()
	var roms_ctl := FakeRoms.new()
	var settings := FakeSettings.new()
	var probe := FakeProbe.new()
	var probe_kind := ""
	var status := {}
	var bridge: Variant = null
	var online_rooms := false
	var playing_local := true
	var solo_ctl: Variant


func _init() -> void:
	Lang.set_code("en")
	call_deferred("_run")


func _wait_for(cond: Callable, ms := 3000) -> bool:
	var end := Time.get_ticks_msec() + ms
	while not cond.call() and Time.get_ticks_msec() < end:
		await process_frame
	return cond.call()


func _run() -> void:
	# entry
	var rec := {"kind": "together", "role": "guest", "pair": PAIR}
	ok("entry_locked_before_the_milestone", not SoloPlay.unlocked(rec))
	rec["alone_ok"] = true
	ok("entry_open_after_the_milestone", SoloPlay.unlocked(rec))
	ok("entry_not_for_the_host", not SoloPlay.unlocked({"kind": "together", "role": "host", "pair": PAIR, "alone_ok": true}))
	ok("entry_not_for_an_alone_game", not SoloPlay.unlocked({"kind": "alone", "role": "guest", "pair": PAIR, "alone_ok": true}))
	ok("entry_needs_a_pair", not SoloPlay.unlocked({"kind": "together", "role": "guest", "pair": "", "alone_ok": true}))

	var lib := RomLibrary.new()
	lib.dir = ROOT.path_join("roms")
	lib.saves_dir = ROOT.path_join("saves")
	lib.checkpoints_dir = ROOT.path_join("cps")
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	DirAccess.make_dir_recursive_absolute(lib.checkpoints_dir)
	var store := SlotStore.new(lib)
	store.create(SHA, "together", 2, {})
	store.update(SHA, 2, {"role": "guest", "pair": PAIR, "find": "11223344", "addr": "", "played": 1}, null)
	var shell := FakeShell.new()
	shell.roms_ctl.store = store
	root.add_child(shell)
	var s := SoloPlay.new(shell)
	shell.solo_ctl = s
	var lobby := LobbyPlay.new(shell)
	shell.play_ctl.real = lobby
	ok("milestone_not_in_status_yet", not s.note_status({"al": {"ms": false, "bt": false}}, 2))
	ok("milestone_stored_once", s.note_status({"al": {"ms": true, "bt": false}}, 2) and not s.note_status({"al": {"ms": true}}, 2))
	shell.core = FakeCore.new() # the next game, the same slot number: another ROM, or a new save file in it
	ok("milestone_stored_again_in_a_later_game", s.note_status({"al": {"ms": true}}, 2))

	# the host: a real beacon holding the pair's room, and its once-per-session notice
	var host := FakeShell.new()
	host.panels_ctl = FakePanels.new()
	var hs := SoloPlay.new(host)
	var beacon := LanBeacon.new()
	beacon.listen(0, PORT, "127.0.0.1", false)
	beacon.pair_lookup = func(pair: String) -> Dictionary: return {"room": "ROOM42", "key": "KEY1", "game": "sha", "name": "Ana", "gname": "Duo", "find": "11223344"} if pair == PAIR else {} # it removed somebody: the word is needed
	beacon.alone_asked.connect(func(_p: String): hs.partner_alone_asked())

	# the guest listens
	s.armed = true
	s.find_port = beacon.port()
	s.relay_port = PORT
	s.find_to = PackedStringArray(["127.0.0.1"])
	s.pair = PAIR
	s.set("word", "11223344") # the finder is the entry's own: it asks with the pair's word
	var st := {"in_room": true, "room": "OWN1", "host": true, "partner": false, "al": {"ms": true, "bt": true}}
	for i in 12: # a battle is on: the notice waits
		beacon.poll()
		s.poll(st)
		await create_timer(0.1).timeout
	ok("host_told_once", host.panels_ctl.said.size() == 1 and host.alone_told, str(host.panels_ctl.said))
	ok("host_text", host.panels_ctl.said.size() == 1 and "own" in str(host.panels_ctl.said[0]))
	ok("notice_found_but_waits_in_battle", s._find.found == "127.0.0.1" and root.find_child("D51", true, false) == null, s._find.found)
	st["al"] = {"ms": true, "bt": false}
	s.poll(st)
	var d51 := root.find_child("D51", true, false)
	ok("notice_opens_when_the_battle_ends", d51 != null and "Ana is connected" in _texts(d51), _texts(d51) if d51 != null else "none")
	ok("notice_has_join_and_later", _button(d51, "Join") != null and _button(d51, "Later") != null)

	# Later hides it and brings it back after a while
	_button(d51, "Later").pressed.emit()
	await process_frame
	await process_frame
	ok("later_hides_it", root.find_child("D51", true, false) == null or root.find_child("D51", true, false).is_queued_for_deletion())
	for i in 6:
		beacon.poll()
		s.poll(st)
		await create_timer(0.1).timeout
	ok("later_keeps_it_hidden", s._find == null and not _open(root))
	ok("decide_quiet_during_later", s.decide(st, "1.2.3.4", "R", Time.get_ticks_msec()) == "")
	var back := Time.get_ticks_msec() + SoloPlay.LATER_MS + 1
	ok("decide_offers_after_later", s.decide(st, "1.2.3.4", "R", back) == "offer")
	ok("decide_not_while_reconnecting", s.decide({"reconnecting": true}, "1.2.3.4", "R", back) == "")
	ok("decide_not_with_a_partner", s.decide({"partner": true}, "1.2.3.4", "R", back) == "")
	ok("decide_not_for_the_room_it_is_in", s.decide({"in_room": true, "room": "R", "host": false}, "1.2.3.4", "R", back) == "")
	s._quiet_until = 0
	for i in 30: # the finder is made again and finds the host again
		beacon.poll()
		s.poll(st)
		await create_timer(0.1).timeout
		if _open(root):
			break
	ok("notice_comes_back", _open(root))

	# Join refused (the game being played is not the slot the host's pair belongs to): said, and the game goes on alone
	shell.playing_slot += 1
	_button(root.find_child("D51", true, false), "Join").pressed.emit()
	await process_frame
	ok("refused_join_is_said", shell.panels_ctl.said.size() == 1 and "Could not join" in str(shell.panels_ctl.said[0]) and shell.play_ctl.switched == 0, str(shell.panels_ctl.said))
	shell.playing_slot -= 1
	var again: int = Time.get_ticks_msec() + SoloPlay.LATER_MS + 1000
	ok("refused_join_offers_again_later", s.decide(st, "1.2.3.4", "R", again) == "offer")
	s._quiet_until = 0
	for i in 30:
		beacon.poll()
		s.poll(st)
		await create_timer(0.1).timeout
		if _open(root):
			break

	# Join, the host does not answer: said, and the game being played alone keeps looking and sounding as it did
	var core: Variant = shell.core
	_button(root.find_child("D51", true, false), "Join").pressed.emit()
	await process_frame
	ok("join_probes_the_host", shell.play_ctl.switched == 1 and shell.probe.asked == "127.0.0.1:%d" % PORT, "%s %s" % [shell.play_ctl.switched, shell.probe.asked])
	ok("join_unanswered_is_still_alone_while_asking", _alone(shell), _look(shell))
	shell.probe.verdict = "no"
	lobby._poll_reach()
	ok("join_unanswered_is_said", shell.panels_ctl.said.size() == 2 and "Could not reach" in str(shell.panels_ctl.said[-1]), str(shell.panels_ctl.said))
	ok("join_unanswered_stays_alone", _alone(shell) and core.calls.is_empty(), _look(shell))
	s._quiet_until = 0
	for i in 30:
		beacon.poll()
		s.poll(st)
		await create_timer(0.1).timeout
		if _open(root):
			break

	# Join: the same slot learns the host, the running core is told to switch, nothing restarts
	_button(root.find_child("D51", true, false), "Join").pressed.emit()
	await process_frame
	shell.probe.verdict = "yes"
	lobby._poll_reach()
	ok("join_switches_the_room", shell.play_ctl.switched == 2 and shell.server_text == "127.0.0.1:%d" % PORT and shell.probe_room == "ROOM42~KEY1" and not shell.solo_quiet,
		"%s %s" % [shell.play_ctl.switched, _look(shell)])
	ok("join_keeps_the_same_core", shell.core == core and core.calls == [Portal.switch_call("127.0.0.1", PORT, "ROOM42~KEY1")], str(core.calls))
	var got: Dictionary = store.get_slot(SHA, 2, null)
	ok("join_stores_the_host", got.get("role") == "guest" and str(got.get("addr", "")) == "127.0.0.1:%d" % PORT and str(got.get("pair", "")) == PAIR, str(got))
	ok("switch_call", Portal.switch_call("127.0.0.1", PORT, "ROOM42~KEY1") == "coop.switch(\"ROOM42~KEY1\", \"127.0.0.1\", %d)" % PORT, Portal.switch_call("127.0.0.1", PORT, "ROOM42~KEY1"))
	ok("listening_stops_after_join", s._find == null)
	s.stop()
	ok("stop_disarms", not s.armed)

	# the host's game goes away (or is made again) during a battle: the offer is for what is there when the battle ends
	for row: Array in [["gone", ""], ["remade", "ROOM77"]]:
		var room := ["ROOM42"]
		beacon.pair_lookup = func(_p: String) -> Dictionary: return {"room": room[0], "key": "KEY1", "game": "sha", "name": "Ana", "gname": "Duo"} if room[0] != "" else {}
		s.armed = true
		s.pair = PAIR
		s._quiet_until = 0
		st["al"] = {"ms": true, "bt": true}
		for i in 10:
			beacon.poll()
			s.poll(st)
			await create_timer(0.1).timeout
		room[0] = row[1]
		for i in 30:
			beacon.poll()
			s.poll(st)
			await create_timer(0.1).timeout
		st["al"] = {"ms": true, "bt": false}
		for i in 15:
			beacon.poll()
			s.poll(st)
			await create_timer(0.1).timeout
			if _open(root):
				break
		if row[1] == "":
			ok("no_offer_for_a_game_that_is_gone", not _open(root))
		else:
			ok("offer_names_the_room_of_now", _open(root) and s._find != null and s._find.found_room == row[1], s._find.found_room if s._find != null else "no finder")
		if _open(root):
			_button(root.find_child("D51", true, false), "Later").pressed.emit()
			await process_frame
			await process_frame
		s.stop()
	beacon.stop()
	_wipe(ROOT)
	print("SOLO failed=%d" % failed)
	quit(1 if failed > 0 else 0)


func _alone(shell: FakeShell) -> bool:
	return shell.solo_quiet and shell.server_text == "" and shell.probe_room == ""


func _look(shell: FakeShell) -> String:
	return "quiet=%s server=%s room=%s" % [shell.solo_quiet, shell.server_text, shell.probe_room]


func _open(shell: Node) -> bool:
	var d := root.find_child("D51", true, false)
	return d != null and not d.is_queued_for_deletion()


func _texts(n: Node) -> String:
	var out := ""
	for c in n.find_children("*", "Label", true, false):
		out += (c as Label).text + "\n"
	return out


func _button(n: Node, text: String) -> Button:
	if n == null:
		return null
	for c in n.find_children("*", "Button", true, false):
		if (c as Button).text == text:
			return c
	return null


func _wipe(path_: String) -> void:
	if not DirAccess.dir_exists_absolute(path_):
		return
	for d in DirAccess.get_directories_at(path_):
		_wipe(path_.path_join(d))
	for f in DirAccess.get_files_at(path_):
		DirAccess.remove_absolute(path_.path_join(f))
	DirAccess.remove_absolute(path_)
