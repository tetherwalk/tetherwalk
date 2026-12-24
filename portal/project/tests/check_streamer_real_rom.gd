# SPDX-License-Identifier: GPL-3.0-or-later

# The streamer side of the alpha on a REAL ROM, a real core in the real portal shell:
#  1. Pokelink: the portal's WebSocket (obs_server.gd / pokelink_feed.gd) is read by a raw client that speaks the v2 handshake; the Party it
#     serves must carry the lead's species, level and HP as the game's RAM holds them, and a new Party must follow when the test writes
#     another level and HP into the party in RAM.
#  2. Achievements: the unlock the game's Lua client reports on its status line (x.ach) reaches the store (achievements_store.gd), the
#     Achievements screen lists it unlocked, and a store read back from the file (a portal restart) still has it.
#  3. Streamer panel (stream_panel.gd) built with the real feed (its rows follow the lead), and the one-window view: a partner seat joins,
#     both seats' frames keep advancing, and the log has no SCRIPT ERROR (the Node test greps it).
# The game runs on the portal's own loop (no app_paused: the status lines are read there); the keys come from the _smoke_keys seam.
# Args after "--": --rom=PATH [--patch=PATH --id=NAME] --sav=PATH (a native save in the overworld, harness/scenarios/play-alone-seed-game.mjs).
# Prints "STREAMER name=ok|FAIL detail" and "STREAMER done failed=N". COOP_PORTAL_ROMS is a scratch library, COOP_PORTAL_CFG is unset.
extends SceneTree

const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const BetaScope := preload("res://beta_scope.gd")
const Portal := preload("res://portal.gd")
const AchStore := preload("res://achievements_store.gd")
const AchScreen := preload("res://achievements_screen.gd")
const KEY_A := 1
const KEY_B := 2
const KEY_START := 8
const NEW_LEVEL := 77

var failed := 0
var args := {}
var shell: Control
var ws_peer: StreamPeerTCP
var ws_buf := PackedByteArray()
var ws_party := {} # the latest Party the socket carried: {user, species, level, hp, max, change, n}
var ws_parties := 0


func ok(name: String, cond: bool, detail := "") -> void:
	print("STREAMER %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func _init() -> void:
	BetaScope.active = false
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else ""
	run()


func finish() -> void:
	print("STREAMER done failed=%d" % failed)
	if shell != null:
		shell.quit_both()
	quit(1 if failed > 0 else 0)


func wait_ms(ms: int) -> void:
	var t_end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < t_end:
		await process_frame
		OS.delay_msec(4)


# keys held on the portal's own loop for ms, then released for the same time again
func hold(m: Node, mask: int, ms := 120, rest := 500) -> void:
	m._smoke_keys = mask
	await wait_ms(ms)
	m._smoke_keys = -1
	await wait_ms(rest)


# a value of the game's own Lua (run_lua only says whether the chunk ran): logged and read back
func lv(m: Node, expr: String) -> String:
	m.core.take_logs()
	m.core.run_lua('console:log("STREAMERVAL " .. tostring(%s))' % expr)
	m.core.run_frame()
	var v := ""
	for line in m.core.take_logs():
		if line.contains("STREAMERVAL "):
			v = line.substr(line.find("STREAMERVAL ") + "STREAMERVAL ".length()).strip_edges()
	return v


func overworld(m: Node) -> bool:
	return lv(m, "coop.client.save:overworld()") == "true"


# ---- a raw WebSocket client (the theme's side) and a small protobuf reader --------------------------------------------------------

static func varint(b: PackedByteArray, at: int) -> Array:
	var v := 0
	var shift := 0
	var i := at
	while i < b.size():
		var c := b[i]
		i += 1
		v |= (c & 0x7f) << shift
		shift += 7
		if c < 0x80:
			break
	return [v, i]


static func pb(b: PackedByteArray) -> Dictionary:
	var out := {}
	var i := 0
	while i < b.size():
		var k := varint(b, i)
		i = k[1]
		var field: int = k[0] >> 3
		var wire: int = k[0] & 7
		var val: Variant = null
		if wire == 0:
			var v := varint(b, i)
			val = v[0]
			i = v[1]
		elif wire == 2:
			var n := varint(b, i)
			i = n[1]
			val = b.slice(i, i + n[0])
			i += n[0]
		elif wire == 1:
			val = b.slice(i, i + 8)
			i += 8
		elif wire == 5:
			val = b.slice(i, i + 4)
			i += 4
		else:
			return out
		if not out.has(field):
			out[field] = []
		out[field].append(val)
	return out


static func first(d: Dictionary, field: int, fallback: Variant) -> Variant:
	return d[field][0] if d.has(field) and not d[field].is_empty() else fallback


func ws_open(port: int) -> bool:
	ws_peer = StreamPeerTCP.new()
	if ws_peer.connect_to_host("127.0.0.1", port) != OK:
		return false
	var t_end := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < t_end:
		ws_peer.poll()
		if ws_peer.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			break
		await process_frame
	if ws_peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return false
	var key := Marshalls.raw_to_base64(PackedByteArray([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16]))
	var req := "GET / HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nOrigin: https://assets.pokelink.xyz\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n\r\n" % [port, key]
	ws_peer.put_data(req.to_utf8_buffer())
	var head := ""
	t_end = Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < t_end and not head.contains("\r\n\r\n"):
		await process_frame
		ws_peer.poll()
		var n := ws_peer.get_available_bytes()
		if n > 0:
			head += ws_peer.get_data(n)[1].get_string_from_utf8()
	if not head.begins_with("HTTP/1.1 101"):
		print("STREAMER ws handshake answer: %s" % head.substr(0, 120))
		return false
	var hs := JSON.stringify({"handshake": {"version": 2, "client": "WebSource", "dataType": "Protobuf", "gzip": false}}).to_utf8_buffer()
	var mask := PackedByteArray([9, 8, 7, 6])
	var frame := PackedByteArray([0x81, 0x80 | hs.size()])
	frame.append_array(mask)
	for k in hs.size():
		frame.append(hs[k] ^ mask[k % 4])
	ws_peer.put_data(frame)
	return true


# Read what arrived: every whole server frame (never masked) that is binary is a v2 message; a Party updates ws_party
func ws_read() -> void:
	if ws_peer == null:
		return
	ws_peer.poll()
	var n := ws_peer.get_available_bytes()
	if n > 0:
		ws_buf.append_array(ws_peer.get_data(n)[1])
	while ws_buf.size() >= 2:
		var op := ws_buf[0] & 0x0f
		var len := ws_buf[1] & 0x7f
		var i := 2
		if len == 126:
			if ws_buf.size() < 4:
				return
			len = (ws_buf[2] << 8) | ws_buf[3]
			i = 4
		elif len == 127:
			if ws_buf.size() < 10:
				return
			len = 0
			for k in 8:
				len = (len << 8) | ws_buf[2 + k]
			i = 10
		if ws_buf.size() < i + len:
			return
		var payload := ws_buf.slice(i, i + len)
		ws_buf = ws_buf.slice(i + len)
		if op != 2:
			continue
		var m := pb(payload)
		if first(m, 1, PackedByteArray()).get_string_from_utf8() != "client:party:updated":
			continue
		var user: String = first(m, 2, PackedByteArray()).get_string_from_utf8()
		if ws_party.has("user") and ws_party.user != user:
			continue # one side is enough: the first user seen
		var objs: Array = m.get(3, [])
		if objs.is_empty():
			continue
		var po := pb(objs[0])
		var mon := pb(first(po, 1, PackedByteArray()))
		var hp := pb(first(mon, 7, PackedByteArray()))
		ws_parties += 1
		ws_party = {"user": user, "species": first(mon, 2, 0), "level": first(mon, 3, 0), "hp": first(hp, 2, 0), "max": first(hp, 1, 0),
			"change": first(po, 2, 0), "n": objs.size()}


func wait_for(cond: Callable, ms: int) -> bool:
	var t_end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < t_end:
		await process_frame
		OS.delay_msec(4)
		ws_read()
		if cond.call():
			return true
	return false


# the lead's struct in the game's RAM: [address, level, hp, max hp]; the level and HP bytes are the game's own battle stats
func lead(m: Node) -> Array:
	var a := int(lv(m, 'require("data.symbols").addr.gPlayerParty'))
	return [a, int(lv(m, "emu:read8(%d)" % (a + 84))), int(lv(m, "emu:read16(%d)" % (a + 86))), int(lv(m, "emu:read16(%d)" % (a + 88)))]


func labels_of(n: Node, into: Array) -> void:
	if n is Label:
		into.append(n.text)
	for c in n.get_children():
		labels_of(c, into)


func unlocked_line(screen: Node) -> String:
	var l := screen.find_child("progress", true, false)
	return (l as Label).text if l is Label else ""


func run() -> void:
	var scratch := ProjectSettings.globalize_path("user://bl9c-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	Seats.proc_dir = ""

	var b: Node = load("res://main.tscn").instantiate()
	root.add_child(b)
	await process_frame
	var sha := ""
	if args.get("patch", "") != "":
		b._picked_rom(args.rom)
		await process_frame
		b._picked_patch(args.patch)
		await process_frame
		var stored: Array = b.hacks.list()
		sha = stored[0].sha1 if stored.size() == 1 else ""
	else:
		var imported: Dictionary = b.library.import_file(args.rom)
		sha = imported.get("sha1", "")
	ok("rom_ready", sha != "")
	if sha == "":
		finish()
		return
	b.selected_rom = sha
	# the slot is seeded with the native save of the bench (a character in the overworld) and Continue takes it, as a player's next session does
	var why: String = TwoPlayers.enter(b)
	ok("shell_enters", why == "", why)
	shell = TwoPlayers.active
	await process_frame
	b._as_seat()
	b._play_alone(true)
	var slot: int = b.playing_slot
	b._quit_to_lobby()
	var seed := FileAccess.get_file_as_bytes(args.sav)
	ok("seed_save_read", seed.size() >= 131072, str(seed.size()))
	var dst: String = ProjectSettings.globalize_path(b.library.save_path(sha, slot))
	DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
	var fw := FileAccess.open(dst, FileAccess.WRITE)
	fw.store_buffer(seed)
	fw.close()
	ok("seeded_slot_has_a_save", b.library.save_info(sha, slot).saved)

	# the streamer's side on: the OBS server with the Pokelink switch, the streamer panel
	var oc: Node = b.obs_ctl
	oc.set_pokelink(true)
	var port := 41000 + (OS.get_process_id() % 4000)
	for i in 20:
		oc.set_port(port + i)
		oc.set_enabled(true)
		if oc.is_on():
			break
	ok("obs_server_listens_with_pokelink", oc.is_on() and oc.server.pokelink, "on %s" % oc.is_on())
	b.stream_prefs.set_value("on", true)
	b.stream_prefs.save_to(b.cfg)
	b._stream_changed()
	ok("the_game_is_asked_for_the_snapshot", oc.wants_data())

	b._as_seat()
	b._play_alone(true)
	Seats.current = 0
	ok("play_alone_starts", b.core != null and b.playing_slot == slot)
	if b.core == null:
		finish()
		return
	b.core.run_lua("bl9_frames = 0; callbacks:add('frame', function() bl9_frames = bl9_frames + 1 end)")
	var reached := false
	for i in 40:
		if overworld(b):
			reached = true
			break
		await hold(b, KEY_A if i % 2 == 0 else KEY_START, 120, 600)
	ok("continue_reaches_the_overworld", reached)
	for j in 12: # B skips FireRed's Quest Log recap: nothing is told from the save while it plays
		await hold(b, KEY_B, 120, 600)
	await wait_ms(2500)

	# ---- 1. Pokelink: the socket carries the party the game holds ----
	var connected: bool = await ws_open(oc.server.port)
	ok("ws_connects_and_handshakes", connected)
	if not connected:
		finish()
		return
	var got: bool = await wait_for(func() -> bool: return ws_parties > 0, 15000)
	ok("ws_serves_a_party", got, "no Party in 15 s")
	var ram := lead(b)
	print("STREAMER info ram lead=%s ws=%s" % [str(ram), str(ws_party)])
	ok("ws_lead_level_is_the_games", int(ws_party.get("level", -1)) == ram[1], "ws %s ram %d" % [str(ws_party), ram[1]])
	ok("ws_lead_hp_is_the_games", int(ws_party.get("hp", -1)) == ram[2] and int(ws_party.get("max", -1)) == ram[3], "ws %s ram %s" % [str(ws_party), str(ram)])
	ok("ws_lead_has_a_species", int(ws_party.get("species", 0)) > 0, str(ws_party))
	var species0: int = int(ws_party.get("species", 0))
	var change0: int = int(ws_party.get("change", 0))
	# the party changes (a level and HP the test writes where the game keeps them): a new Party follows
	var new_hp := maxi(1, ram[3] / 2)
	b.core.run_lua("emu:write8(%d, %d); emu:write16(%d, %d)" % [ram[0] + 84, NEW_LEVEL, ram[0] + 86, new_hp])
	var follows: bool = await wait_for(func() -> bool: return int(ws_party.get("level", 0)) == NEW_LEVEL and int(ws_party.get("hp", -1)) == new_hp, 15000)
	ok("ws_follows_a_party_change", follows, "ws %s want level %d hp %d" % [str(ws_party), NEW_LEVEL, new_hp])
	ok("ws_change_counter_moves", int(ws_party.get("change", 0)) != change0, "%d vs %d" % [change0, int(ws_party.get("change", 0))])
	ok("ws_species_is_unchanged", int(ws_party.get("species", 0)) == species0)
	var feed_me: Dictionary = oc.feed().get("me", {})
	var feed_party: Array = feed_me.get("party", [])
	var feed_lead: Dictionary = feed_party[0] if not feed_party.is_empty() else {}
	ok("portal_feed_agrees_with_the_socket", int(feed_lead.get("level", 0)) == NEW_LEVEL and int(feed_lead.get("hp", -1)) == new_hp, str(feed_lead))

	# ---- 3a. the streamer panel follows the same lead ----
	await wait_ms(500)
	var rows: Array = b.stream_panel.last_rows
	ok("panel_has_rows", b.stream_shown and not rows.is_empty(), "shown %s rows %d" % [b.stream_shown, rows.size()])
	var slots: Array = rows[0].slots if not rows.is_empty() else []
	ok("panel_lead_follows_the_game", not slots.is_empty() and int(slots[0].level) == NEW_LEVEL and absf(float(slots[0].frac) - float(new_hp) / ram[3]) < 0.02, str(slots.slice(0, 1)))
	ok("panel_is_visible", b.stream_panel.visible and b.stream_panel.size.x > 20.0, "visible %s size %s" % [b.stream_panel.visible, b.stream_panel.size])

	# ---- 2. achievements: what the game's client unlocked reached the store, the screen and the file ----
	ok("nothing_is_unlocked_yet", b.ach_store.count() == 0, str(b.ach_store.entries.keys()))
	# the cheapest unlock to trigger: the game's own "got the first Pokemon" flag (what the starter's script sets), written through the game's
	# save API; the client's next look (every 60 frames) sees it, reports story_starter on the status line and the portal stores it
	var flag_ok := lv(b, 'coop.client.save:write_flag(require("data.symbols").const.FLAG_SYS_POKEMON_GET, 1)')
	ok("the_flag_was_written", flag_ok == "true", flag_ok)
	var in_store: bool = await wait_for(func() -> bool: return b.ach_store.has(str(b.status.get("x", {}).get("ach", {}).get("fam", "?")), "story_starter"), 30000)
	ok("an_achievement_reached_the_store", in_store, "x.ach %s store %s" % [str(b.status.get("x", {}).get("ach", {})).substr(0, 200), str(b.ach_store.entries.keys())])
	if in_store:
		var e: Dictionary = b.ach_store.last_entry()
		print("STREAMER info unlocked %s" % str(e))
		b._open_achievements()
		await process_frame
		ok("achievements_screen_opens", b.ach_screen != null)
		b.ach_screen.show_family(e.fam)
		await process_frame
		var line := unlocked_line(b.ach_screen)
		ok("screen_lists_it_unlocked", line != "" and not line.begins_with("Unlocked 0 "), line)
		b._close_achievements()
		b.ach_store.save()
		# a portal restart: the store is read back from its file, a screen built on it lists the same
		var again := AchStore.new(b.ach_store.path)
		ok("restart_reads_the_file", again.load_file() == "" and again.has(e.fam, e.id) and again.count() == b.ach_store.count(), "%d vs %d" % [again.count(), b.ach_store.count()])
		var scr := AchScreen.new()
		scr.setup(again, e.fam, true)
		root.add_child(scr)
		await process_frame
		var line2 := unlocked_line(scr)
		ok("restart_screen_lists_it_unlocked", line2 != "" and line2 == line, "%s vs %s" % [line2, line])
		scr.queue_free()

	# ---- 3b. one window: a partner seat joins, both seats' frames advance ----
	b._as_seat()
	b._join_from_menu("")
	Seats.current = 0
	var host_up := false
	var t_end := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < t_end and not host_up:
		await process_frame
		OS.delay_msec(5)
		host_up = b.status.get("in_room", false)
	ok("seat_1_hosts_a_room", host_up, str(b.status).substr(0, 160))
	var c: Node = shell.mains[1]
	c._as_seat()
	c.selected_rom = sha
	c._play(Portal.ANY_ROOM, "127.0.0.1:%d" % Portal.LOCAL_PORT, true, false)
	Seats.current = 0
	ok("seat_2_starts", c.core != null)
	var paired := false
	t_end = Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < t_end and not paired:
		await process_frame
		OS.delay_msec(5)
		paired = b.status.get("partner", false) and c.status.get("in_room", false)
	ok("the_partner_joined", paired, "%s | %s" % [str(b.status).substr(0, 120), str(c.status).substr(0, 120)])
	c.core.run_lua("bl9_frames = 0; callbacks:add('frame', function() bl9_frames = bl9_frames + 1 end)")
	var f1a := int(lv(b, "bl9_frames"))
	var f2a := int(lv(c, "bl9_frames"))
	await wait_ms(3000)
	var f1b := int(lv(b, "bl9_frames"))
	var f2b := int(lv(c, "bl9_frames"))
	ok("one_window_seat_1_frames_advance", f1b > f1a + 60, "%d -> %d" % [f1a, f1b])
	ok("one_window_seat_2_frames_advance", f2b > f2a + 60, "%d -> %d" % [f2a, f2b])
	ok("two_cores_one_window", b.core != null and c.core != null and b.core != c.core and TwoPlayers.active == shell)
	ws_read()
	ok("socket_alive_in_the_pair_game", ws_peer.get_status() == StreamPeerTCP.STATUS_CONNECTED)
	b._refresh_stream()
	ok("panel_still_built_in_the_pair_game", b.stream_panel != null and is_instance_valid(b.stream_panel) and b.stream_shown, "shown %s" % b.stream_shown)
	finish()
