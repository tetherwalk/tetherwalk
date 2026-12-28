# SPDX-License-Identifier: GPL-3.0-or-later

# the ONLINE rooms of the lobby, end to end on a REAL ROM of any family, hacks included. ONE Godot process
# with the shell (three seats = three portals), real mGBA cores with the real Lua client, and a REAL relay: the Node process the test started
# (server/index.mjs), reached through the test's latency proxy at --server=HOST:PORT. Nothing goes through the portal's own Local relay.
# Covers: the lobby entry is hidden by the flag and shown when online_rooms is on; seat 1 presses "Create a room" (slot list, Play), the code on its
# Room page is the relay's; seat 2 types the code and presses "Join"; both games load, link and run; both Continue from a seeded save to the
# overworld, a walk reaches the partner's ghost, a joint save lands in both; seat 2's connection drops and comes back to the same room by itself;
# seat 2's game closes and it joins again with the code; seat 3 gets the wrong-code and the room-full dialogs; quit.
# Args after "--": --rom=PATH [--patch=PATH --id=HACK_ID] --sav=PATH (a native save in the overworld, bench p460) --server=HOST:PORT
# Prints "ONLINEO name=ok|FAIL detail" and "ONLINEO done failed=N".
extends SceneTree

const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const BetaScope := preload("res://beta_scope.gd")
const Portal := preload("res://portal.gd")
const Settings := preload("res://settings.gd")
const SlotStore := preload("res://slot_store.gd")
const InviteLink := preload("res://invite_link.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const COUNT_LUA := "fe5_frames = 0; fe5_cb = callbacks:add('frame', function() fe5_frames = fe5_frames + 1 end)"
const KEY_A := 1
const KEY_B := 2
const KEY_START := 8
const KEY_RIGHT := 16
const KEY_LEFT := 32
const KEY_UP := 64
const KEY_DOWN := 128

var failed := 0
var args := {}
var shell: Control
var sha := ""


func ok(name: String, cond: bool, detail := "") -> void:
	print("ONLINEO %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func _init() -> void:
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else ""
	run()


func finish() -> void:
	print("ONLINEO done failed=%d" % failed)
	var code := 1 if failed > 0 else 0
	if shell != null:
		shell.quit_both()
		ok("quit_both_released_the_locks", not Seats.taken(1) and not Seats.taken(2) and not Seats.taken(3))
	quit(code)


func run_for(ms: int) -> void:
	var t_end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < t_end:
		await process_frame
		OS.delay_msec(5)


func wait_for(cond: Callable, ms: int) -> bool:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		if cond.call():
			return true
		await process_frame
		OS.delay_msec(5)
	return cond.call()


# a value of the game's own Lua (run_lua only says whether the chunk ran): logged and read back
func lv(m: Node, expr: String) -> String:
	m.core.take_logs()
	m.core.run_lua('console:log("ONLINEVAL " .. tostring(%s))' % expr)
	m.core.run_frame()
	var v := ""
	for line in m.core.take_logs():
		if line.contains("ONLINEVAL "):
			v = line.substr(line.find("ONLINEVAL ") + "ONLINEVAL ".length()).strip_edges()
	return v


func where(m: Node) -> String:
	return lv(m, 'coop.client.save:position() and (coop.client.save:position().group .. "," .. coop.client.save:position().map .. "," .. coop.client.save:position().x .. "," .. coop.client.save:position().y) or "none"')


func ghost(m: Node) -> String:
	return lv(m, 'coop.client.remote and (coop.client.remote.x .. "," .. coop.client.remote.y) or "none"')


func overworld(m: Node) -> bool:
	return lv(m, "coop.client.save:overworld()") == "true"


func free_now(m: Node) -> bool:
	return lv(m, "coop.client:_cp_still()") == "true"


# the game's keys, held by the portal's own loop: the cores run at their own pace, the network in real time
func tap(m: Node, mask: int, hold_ms := 90, wait_ms := 500) -> void:
	m._smoke_keys = mask
	await run_for(hold_ms)
	m._smoke_keys = 0
	await run_for(wait_ms)


func release(m: Node) -> void:
	m._smoke_keys = -1


func in_room(m: Node) -> bool:
	return m.status.get("in_room", false) and m.core != null


func both_in_room(a: Node, b: Node) -> bool:
	return in_room(a) and in_room(b) and a.status.get("partner", false) and b.status.get("partner", false)


func press(m: Node, b: BaseButton) -> void:
	m._as_seat()
	b.pressed.emit()
	Seats.current = 0


# the slot list opened by Create/Join: Play on slot 1 as a game together
func play_slot_one(m: Node) -> bool:
	var got := await wait_for(func(): return m.slots_screen != null and is_instance_valid(m.slots_screen), 5000)
	if not got:
		return false
	m._as_seat()
	m.slots_screen.play_slot.emit(1, SlotStore.KIND_TOGETHER)
	Seats.current = 0
	return true


# a game's way from the title screen to the overworld (the seeded save Continues)
func to_overworld(ms: Array) -> bool:
	for i in 60:
		var all := true
		for m in ms:
			all = all and overworld(m)
		if all:
			return true
		for m in ms:
			if not overworld(m):
				m._smoke_keys = KEY_A if i % 2 == 0 else KEY_START
		await run_for(90)
		for m in ms:
			m._smoke_keys = 0
		await run_for(500)
	return false


func free_games(ms: Array) -> bool:
	for i in 14:
		var all := true
		for m in ms:
			all = all and free_now(m)
		if all:
			return true
		for m in ms:
			m._smoke_keys = KEY_B
		await run_for(90)
		for m in ms:
			m._smoke_keys = 0
		await run_for(500)
	return false


func seed_save(m: Node) -> bool:
	var data := FileAccess.get_file_as_bytes(args.sav)
	if data.size() < 131072:
		return false
	m._as_seat()
	var dst: String = ProjectSettings.globalize_path(m.library.save_path(sha, 1))
	Seats.current = 0
	DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
	var fw := FileAccess.open(dst, FileAccess.WRITE)
	if fw == null:
		return false
	fw.store_buffer(data)
	fw.close()
	return true


# the code shown on the Room page of the game's menu: the label the player copies
func shown_code(m: Node) -> String:
	m._as_seat()
	m.menu_page = "room"
	m._fill_menu()
	Seats.current = 0
	await process_frame
	var out := ""
	var stack: Array = [m.menu_box]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Label and (n as Label).theme_type_variation == "CodeLabel":
			out = (n as Label).text
		stack.append_array(n.get_children())
	m.menu_page = "menu"
	return out


func dialog(_m: Node, id: String) -> Control:
	for d in ChoiceDialog.pending():
		if d.name == id and d.is_inside_tree():
			return d
	return null


func text_of(n: Node) -> String:
	if n == null:
		return ""
	var out := ""
	var stack: Array = [n]
	while not stack.is_empty():
		var c: Node = stack.pop_back()
		if c is Label:
			out += (c as Label).text + " "
		elif c is RichTextLabel:
			out += (c as RichTextLabel).text + " "
		stack.append_array(c.get_children())
	return out


func frames_on(a: Node, b: Node) -> bool:
	for m: Node in [a, b]:
		m.core.run_lua(COUNT_LUA)
	await run_for(1500)
	return await frames_over([a, b])


# every game counted more than 30 frames since COUNT_LUA: waited for in real time (a loaded machine runs the cores slowly), the assertion itself unchanged
func frames_over(ms: Array) -> bool:
	return await wait_for(func(): return counted_frames(ms), 30000)


func counted_frames(ms: Array) -> bool:
	var good := true
	for m: Node in ms:
		good = good and m.core.run_lua("assert(fe5_frames > 30, tostring(fe5_frames))")
	return good


# the newest modification time in a folder (the checkpoint folder rotates its oldest files, so a count can go down)
func newest(dir: String) -> int:
	var t := 0
	for f in DirAccess.get_files_at(dir):
		t = maxi(t, FileAccess.get_modified_time(dir.path_join(f)))
	return t


# An invitation link (invite_link.gd) opened on seat 2: the join step filled in and nothing joined. Left as it was found.
func invitation(h: Node, g: Node) -> void:
	g._as_seat()
	var link := InviteLink.make({"room": "AB23CD", "game": g.play_ctl._game_identity(sha), "players": 2})
	var opened: bool = g.play_ctl.open_invite(link)
	Seats.current = 0
	await process_frame
	var note := g.find_child("InviteNote", true, false) as Label
	ok("invite_fills_the_join_step", opened and g.room_edit.text == "AB23CD" and not g.join_button.disabled and g.selected_rom == sha, "%s | %s" % [link, g.room_edit.text])
	ok("invite_says_room_and_players", note != null and note.visible and note.text.contains("AB23CD") and note.text.contains("2"), note.text if note != null else "no label")
	ok("invite_joins_nothing", g.core == null)
	ok("invite_without_a_server_means_the_default_one", g.play_ctl._invite_server(g.link_invite) == Portal.DEFAULT_SERVER)
	g._as_seat()
	g.room_edit.text = link + "&s=relay.example.org" # pasted in the code field
	g._room_edited()
	Seats.current = 0
	ok("pasted_link_names_its_server", g.room_edit.text == "AB23CD" and note.text.contains("relay.example.org"), note.text)
	g._as_seat()
	g.room_edit.text = "ZZZZ"
	g._room_edited()
	Seats.current = 0
	ok("another_code_drops_the_invitation", g.link_invite.is_empty() and not note.visible)
	g._as_seat()
	g.play_ctl.open_invite(InviteLink.make({"room": "AB23CD", "game": "0".repeat(40), "players": 2}))
	Seats.current = 0
	await process_frame
	ok("invite_to_a_game_not_here_says_so", dialog(g, "JoinMissing") != null)
	ChoiceDialog.reset()
	g._as_seat()
	g.room_edit.text = ""
	g._room_edited()
	g.games_ctl._join_with_code()
	Seats.current = 0
	await process_frame
	g._as_seat()
	g.join_screen._on_scanned(link)
	Seats.current = 0
	await process_frame
	await process_frame
	ok("scanned_link_reaches_the_join_step", g.room_edit.text == "AB23CD" and not is_instance_valid(g.join_screen) and g.lobby.visible, g.room_edit.text)
	h._as_seat()
	h.online_rooms = false
	var answered: bool = h.play_ctl.open_invite(link)
	Seats.current = 0
	await process_frame
	var why := dialog(h, "InviteRefused")
	ok("invite_with_the_flag_off_says_why", answered and why != null and str(why.body_text).contains("online room") and h.link_invite.is_empty())
	ChoiceDialog.reset()
	h._as_seat()
	var far := InviteLink.make_far("100.101.1.2:7777", "AB23", "")
	var far_open: bool = h.play_ctl.open_invite(far)
	Seats.current = 0
	await process_frame
	ok("far_link_opens_the_join_page_filled", far_open and is_instance_valid(h.join_screen) and h.join_screen.room_edit.text == "AB23"
		and h.join_screen.far_edit.text == "100.101.1.2:7777" and not h.lobby.visible, far)
	ok("far_link_connects_to_nothing", h.core == null and not h.join_screen.waiting)
	h._as_seat()
	h.join_screen.closed.emit()
	h.online_rooms = true
	g._as_seat()
	g.room_edit.text = ""
	g._room_edited()
	Seats.current = 0
	await process_frame


func st(m: Node) -> String:
	return str(m.status).substr(0, 140)


func run() -> void:
	var scratch := ProjectSettings.globalize_path("user://fe5o-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	if OS.get_environment("ONLINE_CA") != "": # the test's own authority, for its TLS front on the loopback (ONLINE_TLS=1)
		var ca := X509Certificate.new()
		ca.load(OS.get_environment("ONLINE_CA"))
		first.bridge_roots = ca
	await process_frame
	if args.get("patch", "") != "":
		first._picked_rom(args.get("rom", ""))
		await process_frame
		first._picked_patch(args.patch)
		await process_frame
		var stored: Array = first.hacks.list()
		ok("patch_became_the_selected_hack", stored.size() == 1, str(stored.size()))
		if stored.size() != 1:
			finish()
			return
		first.selected_rom = str(stored[0].get("sha1", stored[0].get("id", "")))
	else:
		var imported: Dictionary = first.library.import_file(args.get("rom", ""))
		ok("rom_imported", imported.has("sha1"), str(imported))
		if not imported.has("sha1"):
			finish()
			return
		first.selected_rom = imported.sha1
	sha = first.selected_rom
	var server: String = args.get("server", "")
	ok("server_given", Portal.parse_server(server).has("host"), server)
	ok("shell_enters", TwoPlayers.enter(first) == "")
	shell = TwoPlayers.active
	await process_frame
	ok("third_seat_joins", shell.add_third_seat() == "" and shell.mains.size() == 3)
	await process_frame
	var h: Node = shell.mains[0]
	var g: Node = shell.mains[1]
	var t: Node = shell.mains[2]
	for m: Node in [h, g, t]:
		m._as_seat()
		m.selected_rom = sha
		m.bridge_roots = first.bridge_roots
		ok("server_stored_seat_%d" % (m.seat + 1), Settings.set_server(m.cfg, server) == "")
		Seats.current = 0
	ok("seeded_saves", seed_save(h) and seed_save(g))
	if failed > 0:
		finish()
		return

	# ---- the lobby entry: hidden by the flag, shown when the online rooms are on ----
	ok("scope_keeps_the_online_rooms_off", BetaScope.ONLINE_ROOMS_OFFERED == false and h.online_rooms == false)
	h._as_seat()
	h._refresh_play()
	Seats.current = 0
	var create := h.find_child("CreateRoom", true, false) as Button
	ok("entry_hidden_by_the_flag", create == null or not create.is_visible_in_tree())
	for m: Node in [h, g, t]:
		m._as_seat()
		m.online_rooms = true
		m._refresh_play()
		Seats.current = 0
	create = h.find_child("CreateRoom", true, false) as Button
	ok("entry_shown_with_the_flag", create != null and create.is_visible_in_tree() and not create.disabled)
	ok("join_waits_for_a_code", g.join_button != null and g.join_button.disabled)

	await invitation(h, g)

	# ---- seat 1 creates the room ----
	press(h, create)
	ok("create_opens_the_slot_list", await play_slot_one(h))
	var made := await wait_for(func(): return in_room(h), 90000)
	ok("host_in_a_new_room", made, st(h))
	if not made:
		finish()
		return
	var code := str(h.status.get("room", ""))
	ok("room_code_is_valid", Portal.valid_room(code), code)
	ok("host_flag_set", h.status.get("host", false) == true)
	var shown := await shown_code(h)
	ok("the_room_page_shows_the_code", shown == code, shown)

	# ---- seat 2 types the code and joins ----
	g._as_seat()
	g.room_edit.text = code.to_lower()
	g._room_edited()
	Seats.current = 0
	ok("join_enabled_by_the_code", not g.join_button.disabled and g.room_edit.text == code, g.room_edit.text)
	press(g, g.join_button)
	ok("join_opens_the_slot_list", await play_slot_one(g))
	var linked := await wait_for(func(): return both_in_room(h, g), 120000)
	ok("guest_joined_the_code_s_room", linked, "%s | %s" % [st(h), st(g)])
	if not linked:
		finish()
		return
	ok("same_room_on_both", str(g.status.get("room", "")) == code and g.status.get("host", false) == false)
	ok("host_counter", h.core.run_lua(COUNT_LUA))
	ok("guest_counter", g.core.run_lua(COUNT_LUA))
	await run_for(2000)
	ok("host_frames_advance", await frames_over([h]))
	ok("guest_frames_advance", await frames_over([g]))

	# ---- the games: the seeded save Continues, a short walk, a joint save ----
	ok("both_reach_the_overworld", await to_overworld([h, g]))
	release(h)
	release(g)
	ok("both_games_free", await free_games([h, g]))
	release(h)
	release(g)
	ok("still_linked_in_the_game", both_in_room(h, g), "%s | %s" % [st(h), st(g)])
	var p0 := where(h)
	var moved := false
	for key in [KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_UP]:
		await tap(h, key, 420, 600)
		if where(h) != p0:
			moved = true
			break
	release(h)
	ok("host_walk_moves_the_player", moved, p0)
	var spot := where(h).split(",")
	var want := "%s,%s" % [spot[2], spot[3]] if spot.size() >= 4 else "?"
	var ghost_ok := await wait_for(func(): return ghost(g) == want, 12000)
	ok("guest_sees_the_walk_through_the_relay", ghost_ok, "ghost %s vs %s" % [ghost(g), want])
	ok("both_free_again_for_the_save", await free_games([h, g]))
	release(h)
	release(g)
	h._as_seat()
	var dir_h := ProjectSettings.globalize_path(h.library.checkpoints_path(sha, 1))
	Seats.current = 0
	g._as_seat()
	var dir_g := ProjectSettings.globalize_path(g.library.checkpoints_path(sha, 1))
	Seats.current = 0
	var before_h := newest(dir_h)
	var before_g := newest(dir_g)
	var asked := false # sticky: once a save was accepted, a later refusal ("already under way", asked while it lands late) must not undo it
	var both_saved := false
	if OS.get_environment("ONLINE_RACE") != "": # regression hook: an autosave of the pair is under way when the ask comes (what the "start" autosave does when load delays it)
		h.core.run_lua("coop.client.cp_due = 'timer'; coop.client.cp_try_at = 0")
		for k in 3:
			h.core.run_frame()
	for round in 4: # a save the game refused (not calm at that frame) is asked again after both settle
		for i in 8:
			if not asked: # the baseline is the folders just before the ask: a checkpoint that landed earlier (the pair's "start" autosave) is not this save
				before_h = newest(dir_h)
				before_g = newest(dir_g)
			var accepted: bool = h.core.run_lua("assert(coop.cp_save(1))")
			asked = asked or accepted
			if accepted:
				break
			# refused: "already under way" is an autosave in flight, which only ends when both games confirm it (real time, a loaded machine is slow); anything else needs both games calm
			await wait_for(func(): return lv(h, "coop.client.cp_out == nil and coop.client.cp_load_out == nil and coop.client.cp_load_now == nil") == "true", 20000)
			await free_games([h, g])
			release(h)
			release(g)
		if not asked: # nothing was accepted: whatever landed in the folders is not the joint save, so there is nothing to wait for
			print("ONLINEO note save_round_%d_not_accepted" % round)
			continue
		both_saved = await wait_for(func(): return newest(dir_h) > before_h and newest(dir_g) > before_g, 12000)
		if both_saved:
			break
		print("ONLINEO note save_round_%d_refused_or_late" % round)
		await free_games([h, g])
		release(h)
		release(g)
	ok("joint_save_asked", asked)
	ok("joint_save_landed_in_both_games", both_saved, "host %d->%d guest %d->%d" % [before_h, newest(dir_h), before_g, newest(dir_g)])

	# ---- the guest's connection drops: it comes back to the same room by itself ----
	g.core.run_lua("coop.client:disconnect('lost', 'fe5 probe')")
	ok("host_sees_the_guest_go", await wait_for(func(): return not h.status.get("partner", false), 20000), st(h))
	var back := await wait_for(func(): return both_in_room(h, g), 120000)
	ok("guest_back_in_the_same_room", back and str(g.status.get("room", "")) == code, "%s | %s" % [st(h), st(g)])
	if back:
		g.core.run_lua(COUNT_LUA)
		await run_for(1500)
		ok("guest_frames_advance_after_the_drop", await frames_over([g]))

	# ---- the guest's game closes and it joins again with the code from the lobby ----
	g._as_seat()
	g._quit_to_lobby()
	Seats.current = 0
	ok("guest_game_is_closed", g.core == null)
	ok("host_sees_the_partner_leave", await wait_for(func(): return not h.status.get("partner", false), 20000), st(h))
	ok("host_game_goes_on", in_room(h))
	g._as_seat()
	g._refresh_play()
	g.room_edit.text = code
	g._room_edited()
	Seats.current = 0
	ok("lobby_join_ready_again", not g.join_button.disabled)
	press(g, g.join_button)
	ok("rejoin_opens_the_slot_list", await play_slot_one(g))
	var again := await wait_for(func(): return both_in_room(h, g), 120000)
	ok("guest_rejoined_the_room_by_the_code", again and str(g.status.get("room", "")) == code, "%s | %s" % [st(h), st(g)])
	if again:
		g.core.run_lua(COUNT_LUA)
		await run_for(1500)
		ok("rejoined_guest_frames_advance", await frames_over([g]))

	# ---- a wrong code, then a full room: the refusals the player sees ----
	t._as_seat()
	t.room_edit.text = "ZZZZ"
	t._room_edited()
	Seats.current = 0
	press(t, t.join_button)
	ok("wrong_code_opens_the_slot_list", await play_slot_one(t))
	var d14 := await wait_for(func(): return dialog(t, "D14") != null, 60000)
	ok("wrong_code_is_refused_with_its_dialog", d14, st(t))
	ok("wrong_code_names_the_code", d14 and text_of(dialog(t, "D14")).contains("ZZZZ"), text_of(dialog(t, "D14")))
	ok("wrong_code_did_not_enter", not t.status.get("partner", false))
	ChoiceDialog.reset()
	await run_for(300)
	t._as_seat()
	t._quit_to_lobby()
	Seats.current = 0
	await run_for(500)
	t._as_seat()
	t._refresh_play()
	t.room_edit.text = code
	t._room_edited()
	Seats.current = 0
	press(t, t.join_button)
	ok("full_room_opens_the_slot_list", await play_slot_one(t))
	var d15 := await wait_for(func(): return dialog(t, "D15") != null, 60000)
	ok("full_room_is_refused_with_its_dialog", d15, "pending %s | %s" % [ChoiceDialog.pending().map(func(d): return str(d.name)), st(t)])
	ok("full_room_names_the_code", d15 and text_of(dialog(t, "D15")).contains(code), text_of(dialog(t, "D15")))
	ok("the_pair_is_untouched_by_the_refusals", both_in_room(h, g), "%s | %s" % [st(h), st(g)])
	ChoiceDialog.reset()
	await run_for(300)
	t._as_seat()
	t._quit_to_lobby()
	Seats.current = 0
	await run_for(500)
	ok("pair_still_frames_after_the_refusals", await frames_on(h, g))
	finish()
