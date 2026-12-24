# SPDX-License-Identifier: GPL-3.0-or-later

extends RefCounted

const CrashLog := preload("res://crash_log.gd")
const JoinGame := preload("res://join_game.gd")
const LanFind := preload("res://lan_find.gd")
const Lang := preload("res://lang.gd")
const NoticeFilter := preload("res://notice_filter.gd")
const Notices := preload("res://notices.gd")
const Portal := preload("res://portal.gd")
const SlotStore := preload("res://slot_store.gd")

const LATER_MS := 180000 # "Later" hides the notice this long
const AFTER_JOIN_MS := 15000 # the finder stays quiet while the new room's status arrives

var shell: Variant
var armed := false # a game of this kind is running: the listening is on whenever the guest has no partner
var pair := ""
var find_port := 0 # 0 = Portal.FIND_PORT, the beacons' UDP port (a check sets its own)
var relay_port := 0 # 0 = Portal.LOCAL_PORT, the host relay's TCP port
var find_to := PackedStringArray() # empty = the Wi-Fi's broadcast addresses
var _find: LanFind = null
var _dialog: Control = null
var _quiet_until := 0
var told := {} # slot -> true: its milestone is already stored

func _init(p_shell: Variant) -> void:
	shell = p_shell


## The entry is for a together game this device guests, once its milestone is stored, and only when the pair is known
static func unlocked(rec: Dictionary) -> bool:
	return str(rec.get("kind", "")) == SlotStore.KIND_TOGETHER and str(rec.get("role", "")) == "guest" \
		and rec.get("alone_ok", false) == true and JoinGame.clean_pair(str(rec.get("pair", ""))) != ""


## What the client's status says of the milestone: true the first time for a slot (it is stored by the caller)
func note_status(st: Dictionary, slot: int) -> bool:
	var al: Variant = st.get("al", {})
	if slot <= 0 or not (al is Dictionary) or al.get("ms", false) != true or told.has(slot):
		return false
	told[slot] = true
	return true


func decide(st: Dictionary, found: String, found_room: String, now: int) -> String:
	var al: Variant = st.get("al", {})
	if found == "" or found_room == "" or now < _quiet_until:
		return ""
	if st.get("partner", false) or st.get("reconnecting", false) or (al is Dictionary and al.get("bt", false) == true):
		return ""
	if st.get("in_room", false) and str(st.get("room", "")) == found_room and not st.get("host", false):
		return ""
	return "offer"


## Called every frame from main.gd while a game runs
func poll(st: Dictionary, now := Time.get_ticks_msec()) -> void:
	if not armed or shell.core == null or pair == "":
		stop()
		return
	if is_instance_valid(_dialog):
		return
	if _dialog != null: # closed without a button: the same as Later
		_dialog = null
		later(now)
	if st.get("partner", false):
		_close_find()
		return
	if now < _quiet_until: # Later, or just joined: no asking meanwhile
		return
	if _find == null:
		_find = LanFind.new(find_port if find_port > 0 else Portal.FIND_PORT, _relay_port(),
			find_to if not find_to.is_empty() else LanFind.targets(Portal.lan_addresses()), "", pair)
		_find.alone = true
	var found := _find.poll(now)
	if decide(st, found, _find.found_room, now) == "offer":
		_offer()


func _relay_port() -> int:
	return relay_port if relay_port > 0 else Portal.LOCAL_PORT


func _offer() -> void:
	var f := _find
	_dialog = Notices.open("D51", shell, {"who": SlotStore.clean_name(f.found_name)}, {"join": _join, "later": func(): later()})


func later(now := Time.get_ticks_msec()) -> void:
	_quiet_until = now + LATER_MS
	_dialog = null
	_close_find()


func _close_find() -> void:
	if _find != null:
		_find.close()
		_find = null


func stop() -> void:
	armed = false
	pair = ""
	_dialog = null
	_close_find()


## The entry: the guest's own relay and the game of its together slot played alone (story blocked, the host's digest kept)
func play_alone(slot: int) -> void:
	var store: SlotStore = shell.roms_ctl._slot_store()
	var rec: Dictionary = store.get_slot(shell.selected_rom, slot, shell.cfg)
	if not unlocked(rec):
		return
	if shell.play_ctl.start_relay() != "":
		shell.play_ctl._port_busy(play_alone.bind(slot))
		return
	shell.slot_pick = slot
	shell.play_ctl._play("", "127.0.0.1:%d" % Portal.own_port, true, false, "", func():
		shell.solo_quiet = true # no partner box or waiting notice until the host is there
		pair = JoinGame.clean_pair(str(rec.get("pair", "")))
		armed = true
		_quiet_until = 0)


## Join pressed: the host's room is the game's room from now on, the running emulator keeps its progress
func _join() -> void:
	_dialog = null
	var f := _find
	if f == null or f.found == "" or shell.core == null:
		return
	var server := "%s:%d" % [f.found, f.found_port]
	var info := JoinGame.found(server, f.found_room, f.found_key, f.found_pair, f.found_name, f.found_game, "", f.found_gname)
	var made := JoinGame.join(shell.roms_ctl._slot_store(), shell.cfg, shell.settings.sha1, shell.settings.game_name, info,
		func(_n: int, _kind: String) -> String: return "no slot") # this game's slot exists; a missing one aborts
	if made.has("error") or int(made.slot) != shell.playing_slot:
		CrashLog.note("game", "live join refused: " + str(made.get("error", "another slot")))
		later()
		shell.panels_ctl._game_notice(Lang.t("Could not join your partner's game. You are still playing on your own."))
		return
	shell.server_text = server
	shell.probe_room = Portal.with_key(f.found_room, f.found_key)
	shell.solo_quiet = false
	shell.had_partner = false
	NoticeFilter.remember_room(f.found_room)
	_quiet_until = Time.get_ticks_msec() + AFTER_JOIN_MS
	_close_find()
	shell.play_ctl.start_switch()


## The host's beacon heard an alone guest: once per session the host is told
func partner_alone_asked() -> bool:
	if shell.alone_told or shell.core == null:
		return false
	shell.alone_told = true
	shell.panels_ctl._game_notice(Lang.t("Your partner is playing on their own. We have let them know."))
	return true
