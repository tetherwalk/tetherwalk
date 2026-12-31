# SPDX-License-Identifier: GPL-3.0-or-later

# The Menu's "Remove ... from the game" (screens/game_menu.gd _fill_remove, screens/game_flow.gd _remove_player): the host of a Local
# game has one button per guest, asks first, and the pair id is remembered; a guest has no button. Also the removed player's notice
# (game_flow.gd _removed_by_host) and discovery after a removal (screens/lobby_play.gd start_relay, asked through
# lan_beacon.gd answer; its sockets open but nothing is sent). Run portal/remove-player.test.mjs.
extends SceneTree

const GameFlow := preload("res://screens/game_flow.gd")
const GameMenu := preload("res://screens/game_menu.gd")
const Relay := preload("res://relay.gd")
const TrioRoom := preload("res://trio_room.gd")
const LobbyPlay := preload("res://screens/lobby_play.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const JoinGame := preload("res://join_game.gd")
const LanFind := preload("res://lan_find.gd")
const Qr := preload("res://qr.gd")
const SlotStore := preload("res://slot_store.gd")
const RomLibrary := preload("res://rom_library.gd")
const ObsControl := preload("res://obs_control.gd")
const VoiceFallback := preload("res://voice_fallback.gd")

var fails := 0


class Ctl:
	var noticed := ""
	var saved := 0
	func _partner_name() -> String:
		return "Sam"
	func _button(text: String, on: Callable) -> Button:
		var b := Button.new()
		b.text = text
		b.pressed.connect(on)
		return b
	func _notice(text: String) -> void:
		noticed = text
	func _save_cfg() -> void:
		saved += 1
	func partner_alone_asked() -> void:
		pass


class Core:
	var ran: Array = []
	func run_lua(code: String) -> void:
		ran.append(code)


class Flow extends "res://screens/game_flow.gd":
	var quits := 0
	func _quit_to_lobby() -> void:
		quits += 1


class Games extends RefCounted:
	func _own_language() -> bool:
		return false


class Shell extends Control:
	var games_ctl := Games.new() # the beacon's answer asks it (lobby_play.gd _hosted_answer)
	var core := Core.new()
	var connect_started := 5
	var beacon: RefCounted
	var solo_ctl := Ctl.new()
	var status := {}
	var relay: RefCounted
	var trio_room := TrioRoom.new()
	var hosted := {}
	var cfg := ConfigFile.new()
	var menu := Control.new()
	var menu_box := VBoxContainer.new()
	var boxes_ctl := Ctl.new()
	var roms_ctl := Ctl.new()
	var panels_ctl := Ctl.new()
	var flow_ctl: RefCounted
	var playing_local := true # every case here is a Local game


func _row(name: String, ok: bool) -> void:
	print("RP %s=%s" % [name, "PASS" if ok else "FAIL"])
	if not ok:
		fails += 1


func _init() -> void:
	await process_frame
	var shell := Shell.new()
	root.add_child(shell)
	shell.add_child(shell.menu)
	shell.menu.add_child(shell.menu_box)
	var relay := Relay.new()
	shell.relay = relay
	var room: String = relay.reserve_room()
	relay.rooms[room]["vk"] = {1: "guestsecret"} # a guest that is away: its seat is still held
	shell.hosted[room] = {"pair": "PAIR1"}
	shell.status = {"in_room": true, "host": false, "room": room}
	var flow: RefCounted = GameFlow.new(shell)
	shell.flow_ctl = flow
	var menu_ctl: RefCounted = GameMenu.new(shell)

	menu_ctl._fill_remove()
	_row("guest_no_button", shell.menu_box.get_child_count() == 0)
	shell.status.host = true
	menu_ctl._fill_remove()
	var b: Button = shell.menu_box.get_node_or_null("Remove1")
	_row("host_button", b != null and b.text == "Remove Sam from the game")
	b.pressed.emit()
	await process_frame
	var confirm: Node = root.find_child("remove_player", true, false)
	_row("asks_first", confirm != null and relay.invite_code(room) == room)
	if confirm != null:
		relay.rooms[room]["looked"] = {"at": Time.get_ticks_msec(), "name": "Sam"} # they looked a moment before
		(confirm as Button).pressed.emit()
	await process_frame
	_row("no_longer_ready", relay.looker(room).is_empty())
	var now: String = flow._code_of(room)
	_row("new_code", now != room and relay.door(room) == "" and relay.door(now) == room)
	var words: Dictionary = shell.cfg.get_value("portal", "find_words", {})
	_row("word_made", words.keys() == ["PAIR1"] and str(words.get("PAIR1", "")).length() == 8 and str(words.get("PAIR1", "")).is_valid_hex_number() and shell.roms_ctl.saved == 1)
	_invitations(shell, menu_ctl, room, now)
	_row("told", shell.panels_ctl.noticed != "")
	await _removed_side()
	_discovery()
	_guest()
	quit(1 if fails > 0 else 0)


# The removed player: one dialog of its own (no generic "server refused" notice), the mod is told to leave once, and nothing else
func _removed_side() -> void:
	ChoiceDialog.reset()
	var shell := Shell.new()
	root.add_child(shell)
	var flow := Flow.new(shell)
	shell.flow_ctl = flow
	flow._on_event({"code": "server_refused", "reason": "removed"})
	await process_frame
	var d: Control = ChoiceDialog.current()
	_row("notice_text", d != null and d.title_text == "You are no longer in this game"
			and d.body_text == "The host closed this game for you. Your own save stays as it is.")
	_row("leaves_once", shell.core.ran == ["coop.leave()"] and shell.connect_started == 0 and shell.panels_ctl.noticed == "")
	var quit_button: Button = root.find_child("removed_quit", true, false)
	_row("offers_menu", quit_button != null and flow.quits == 0)
	if quit_button != null:
		quit_button.pressed.emit()
	await process_frame
	_row("goes_to_menu", flow.quits == 1 and shell.core.ran == ["coop.leave()"])


# Every invitation the host hands out after a removal carries the code that works: the message for another app and the stream overlay
func _invitations(shell: Shell, menu_ctl: RefCounted, room: String, now: String) -> void:
	VoiceFallback.record = true
	VoiceFallback.opened.clear()
	menu_ctl._voice_outside()
	var wa: Button = root.find_child("voice_outside_whatsapp", true, false)
	if wa != null:
		wa.pressed.emit()
	var said := str(VoiceFallback.opened[0]).uri_decode() if not VoiceFallback.opened.is_empty() else ""
	_row("voice_new_code", said.contains(now) and not said.contains(room))
	ChoiceDialog.reset()
	var obs := ObsControl.new()
	obs.prefs.set_value("show_room", true)
	obs.status = {"in_room": true, "room": room}
	obs.set("code_of", shell.flow_ctl._code_of) # main.gd wires this
	_row("overlay_new_code", obs.feed().room == now and obs.status.room == room)
	obs.free()


# Discovery as start_relay wires it: before the removal the code and the pair id lead to the host; after it the pair id alone and the
# older word lead nowhere, and only the new code or the pair id with the current word do
func _discovery() -> void:
	var shell := Shell.new()
	root.add_child(shell)
	var flow := Flow.new(shell)
	var lobby: RefCounted = LobbyPlay.new(shell)
	if lobby.start_relay() != "":
		_row("discovery_starts", false)
		return
	var relay: RefCounted = shell.relay
	var room: String = relay.reserve_room()
	relay.rooms[room]["vk"] = {1: "guestsecret"}
	shell.hosted[room] = {"pair": "PAIR1"}
	var n := [0]
	var ask := func(msg: Dictionary) -> Dictionary: # a fresh address each time: no backoff
		n[0] += 1
		return shell.beacon.answer(msg, "10.0.0.%d" % n[0])
	var word := func() -> String: return str(shell.cfg.get_value("portal", "find_words", {}).get("PAIR1", ""))
	var before: Dictionary = ask.call({"pair": "PAIR1"})
	_row("found_before", str(ask.call({"room": room}).get("room", "")) == room and str(before.get("room", "")) == room and not before.has("find"))
	var old_key: String = relay.room_key(room)
	flow._remove_player(room, 1)
	var now: String = relay.invite_code(room)
	var first: String = word.call()
	_row("old_code_silent", now != room and ask.call({"room": room}).is_empty() and ask.call({"room": room.to_lower()}).is_empty())
	_row("pair_alone_silent", ask.call({"pair": "PAIR1"}).is_empty())
	var got: Dictionary = ask.call({"pair": "PAIR1", "find": first})
	_row("word_found", first != "" and str(got.get("room", "")) == now and str(got.get("key", "")) == relay.room_key(room) and relay.room_key(room) != old_key and got.get("find") == first)
	got = ask.call({"room": now})
	_row("new_code_found", str(got.get("key", "")) == relay.room_key(room) and got.get("find") == first)
	_row("bare_ask_no_word", not ask.call({}).has("find"))
	relay.rooms[room]["vk"] = {1: "othersecret"}
	flow._remove_player(room, 1)
	var second: String = word.call()
	_row("first_word_dies", second != first and ask.call({"pair": "PAIR1", "find": first}).is_empty()
			and str(ask.call({"pair": "PAIR1", "find": second}).get("room", "")) == relay.invite_code(room))
	var open: String = relay.reserve_room() # the host left and opened the game again: the open room wins over the closed one
	shell.hosted[open] = {"pair": "PAIR1"}
	_row("open_room_first", str(ask.call({"pair": "PAIR1", "find": second}).get("room", "")) == open)
	shell.hosted = {open: {"pair": "PAIR1"}} # a later room of the same pair (the app was closed and opened again)
	_row("word_kept_later", ask.call({"pair": "PAIR1"}).is_empty() and ask.call({"pair": "PAIR1", "find": first}).is_empty()
			and str(ask.call({"pair": "PAIR1", "find": second}).get("room", "")) == open)
	shell.hosted = {open: {"pair": "PAIR3"}}
	var other: Dictionary = ask.call({"pair": "PAIR3"})
	_row("others_found", str(other.get("room", "")) == open and not other.has("find") and str(ask.call({"pair": "PAIR3", "find": second}).get("room", "")) == open)
	shell.beacon.stop()
	relay.stop()


# The guest's side: the word is stored with the slot, goes out with every ask by pair, and travels in the join QR
func _guest() -> void:
	var pair := "0a1b2c3d"
	var sha := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"
	var f := LanFind.new(0, 7777, PackedStringArray(), "", pair)
	_row("ask_without_word", f._ask() == JSON.stringify({"t": "find", "pair": pair}))
	f.set("find_word", "11223344")
	_row("ask_with_word", JSON.parse_string(f._ask()).get("find") == "11223344")
	f._take({"t": "here", "port": 7777, "id": "x", "pair": pair, "room": "ABCD", "find": "55667788"}, "10.0.0.9")
	_row("answer_gives_word", f.get("found_find") == "55667788")
	f.close()
	var full := {"ssid": "DIRECT-ab", "password": "password1", "server": "192.168.49.1:7777", "room": "ABCD", "key": "K".repeat(16), "pair": pair, "game": sha, "name": "Ana", "gname": "Duo"}
	var plain := Qr.join_text(full)
	full["find"] = "11223344"
	var worded := Qr.join_text(full)
	_row("qr_with_word", worded.contains("F:11223344;") and str(Qr.join_parse(worded).get("find", "")) == "11223344" and worded.to_utf8_buffer().size() <= 213)
	_row("qr_without_word", not plain.contains("F:") and str(Qr.join_parse(plain).get("find", "none")) == "" and str(Qr.join_parse(plain + "F:zz;").get("find", "none")) == "")
	var lib := RomLibrary.new()
	lib.dir = "user://rp_find/roms"
	lib.saves_dir = "user://rp_find/saves"
	lib.checkpoints_dir = "user://rp_find/cps"
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	var store: RefCounted = SlotStore.new(lib)
	var cfg := ConfigFile.new()
	var make := func(n: int, kind: String) -> String: return str(store.create(sha, kind, n, {}).get("error", ""))
	var base := {"name": "Ana", "server": "10.0.0.2:7777", "pair": pair, "room": "ABCD"}
	var answered := func(w: String) -> Dictionary:
		var info := base.duplicate()
		info["find"] = w
		return info
	var made: Dictionary = JoinGame.join(store, cfg, sha, "Emerald", answered.call("11223344"), make)
	var rec := func() -> Dictionary: return store.get_slot(sha, int(made.slot), cfg)
	_row("join_stores_word", rec.call().get("find") == "11223344" and JoinGame.continue_plan(rec.call()).get("find") == "11223344")
	JoinGame.join(store, cfg, sha, "Emerald", answered.call("55667788"), make)
	_row("join_replaces_word", rec.call().get("find") == "55667788")
	JoinGame.join(store, cfg, sha, "Emerald", base, make) # nothing came from the host about a word
	_row("unanswered_keeps_word", rec.call().get("find") == "55667788")
	JoinGame.join(store, cfg, sha, "Emerald", answered.call(""), make)
	_row("answer_without_word_clears", str(rec.call().get("find", "")) == "")
	_row("rejoin_carries_word", JoinGame.rejoin_plan({"pair": pair, "find": "11223344"}).get("find") == "11223344")
