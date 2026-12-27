# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "fail_steps" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files): every way Join, Join with a
# code and Continue fail reads as a title and two to four numbered steps, left aligned, inside a phone upright (a narrow one too) and a 640x480 window, with
# the buttons in sight and the first one focused.
extends "res://tests/ui/ui_base.gd"

const VIEWS := {"phone": Vector2(720, 1600), "small": Vector2(640, 480), "handset": Vector2(360, 800)}
const VPN := {"name": "tailscale0", "friendly": "tailscale0", "addresses": ["100.101.102.103"]}
const WIFI := {"name": "wlan0", "friendly": "wlan0", "addresses": ["192.168.1.20"]}
const FailSteps := preload("res://fail_steps.gd")
const JoinGame := preload("res://join_game.gd")
const InviteLink := preload("res://invite_link.gd")

var nets: Array = [WIFI]


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	for v: String in VIEWS:
		for code in ["en", "de", "ru"]:
			Lang.set_code(code)
			await every_failure("%s_%s" % [v, code], VIEWS[v])
			await dialogs("%s_%s" % [v, code], VIEWS[v])
			says_where_the_newest_is(v + "_" + code)
		await lone_button(v, VIEWS[v])
	Lang.set_code("en")
	finish_run()


func screen(view: Vector2, plan := {}) -> Array:
	var pv := probe_view(view)
	var s := LocalGame.new()
	s.join_only = true
	s.ifaces_of = func() -> Array: return nets
	s.open_help = func(_back: Callable): pass # as in the app: its button counts in what has to fit
	s.net_file = "user://check_fail_steps_net.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(s.net_file))
	s.find_port = 0
	s.setup(func(): return "", func(_i): pass, "")
	s.continue_plan = plan
	s.continue_guest = not plan.is_empty()
	pv[1].add_child(s)
	return [pv[0], s]


func every_failure(tag: String, view: Vector2) -> void:
	var ana := {"role": "guest", "partner": "Ana", "pair": "", "addr": "", "hotspot": false, "game": ""}
	var far_ana := ana.duplicate()
	far_ana.addr = "100.64.0.9:7777"
	var cases := {
		"code_nobody": [{}, func(s): s._search_code("AB12")],
		"code_over_network": [{}, func(s): nets = [WIFI, VPN]; s._search_code("AB12")],
		"not_here_yet": [ana, func(s): s._cont._begin_continue(); s._continue_failed()],
		"continue_far": [far_ana, func(s): nets = [WIFI, VPN]; s._cont._begin_continue(); s._continue_failed()],
		"network_off": [far_ana, func(s): nets = [WIFI]; s._cont._begin_continue(); s._continue_failed()],
		"other_game": [ana, func(s): s.continue_plan["game"] = "a"; s._proceed({"game": "b", "pair": ""})],
	}
	for seen in ["refused", "denied", "old", ""]:
		cases["far_%s" % ("silent" if seen == "" else seen)] = [{}, func(s):
			nets = [WIFI, VPN]
			s._search_code("AB12")
			s._far_host = "100.64.0.9"
			s._search_failed()
			var why := Portal.far_fail("100.64.0.9", seen, nets)
			s.fail.show_steps(why.steps)
			s.wait_title.text = why.title]
	for state in ["waiting", "full", "unreachable"]:
		cases["wait_%s" % state] = [{}, func(s):
			s._look_host = {"host": "", "port": 1, "room": "", "key": ""}
			s._pair = {"ssid": "x" if state == "unreachable" else ""}
			s._last_look = {"state": state}
			s.wait_box.show()
			s.main_box.hide()
			s._give_up()
			for d in open_dialogs():
				d.dismiss()]
	for id: String in cases:
		nets = [WIFI]
		var pv := screen(view, cases[id][0])
		var s: Node = pv[1]
		await settle_layout()
		cases[id][1].call(s)
		await settle_layout()
		await settle_layout()
		judge("%s_%s" % [tag, id], s, view)
		pv[0].queue_free()
		await process_frame


# "Update the app" is no help without the place the new one is at: the site's address, the same the invitations carry
func says_where_the_newest_is(tag: String) -> void:
	var site := InviteLink.SITE.trim_prefix("https://")
	ok("old_app_says_where_" + tag, str(Portal.far_fail("100.64.0.9", "old", [VPN]).steps).contains(site))
	ok("d54_says_where_" + tag, str(Notices.spec("D54", {"why": "update_required"}).body).contains(site))
	ok("d38_says_where_" + tag, str(Notices.spec("D38", {}).body).contains(site))
	ok("unknown_game_says_where_" + tag, str(JoinGame.missing_steps("no-such-game")).contains(site))
	ok("newer_link_says_where_" + tag, str(InviteLink.parse(InviteLink.WEB_PREFIX + "v=9999").get("error", "")).contains(site))
	for why in ["maintenance", "tls"]:
		ok("d54_%s_does_not_%s" % [why, tag], not str(Notices.spec("D54", {"why": why}).body).contains(site))


# While it looks for the game there is only Cancel: it takes the card's width, not one of the two columns a short view has
func lone_button(tag: String, view: Vector2) -> void:
	Lang.set_code("en")
	nets = [WIFI]
	var pv := screen(view)
	var s: Node = pv[1]
	await settle_layout()
	s.find_port = 47183 # nobody answers there: it keeps looking
	s.find_limit_s = 60.0
	s._search_code("AB12")
	await settle_layout()
	await settle_layout()
	var shown: Array = s.wait_buttons.get_children().filter(func(b: Control) -> bool: return b.is_visible_in_tree())
	ok(tag + "_lone_button_full_width", shown.size() == 1 and shown[0].size.x >= s.wait_buttons.size.x - 1.0,
		"%d buttons, %d of %d px" % [shown.size(), shown[0].size.x if not shown.is_empty() else 0.0, s.wait_buttons.size.x])
	pv[0].queue_free()
	await process_frame


func judge(name: String, s: Node, view: Vector2) -> void:
	var fail: Control = s.fail
	var rows: Array = fail._list.get_children()
	ok(name + "_has_steps", fail.is_visible_in_tree() and rows.size() >= 2 and rows.size() <= 4 and not s.wait_note.visible and s.wait_title.text != "",
		"%d steps, title %s" % [rows.size(), s.wait_title.text])
	var left := rows.all(func(r: Node) -> bool: return (r.get_child(1) as Label).horizontal_alignment == HORIZONTAL_ALIGNMENT_LEFT)
	ok(name + "_left_aligned_and_numbered", left and range(rows.size()).all(func(i: int) -> bool: return (rows[i].get_child(0) as Label).text == "%d." % (i + 1)))
	var box := Rect2(Vector2.ZERO, view).grow(0.5)
	var out := []
	for b: Control in s.wait_buttons.get_children():
		if b.is_visible_in_tree() and not box.encloses(b.get_global_rect()):
			out.append([b.text, b.get_global_rect()])
	ok(name + "_buttons_in_sight", out.is_empty(), str(out))
	var r := fail.get_global_rect()
	ok(name + "_steps_inside", box.encloses(r) and r.size.y >= minf(60.0, fail._list.get_combined_minimum_size().y), str(r))
	var fits: bool = r.size.y + 0.5 >= fail._list.get_combined_minimum_size().y
	ok(name + "_says_there_is_more", fits or r.size.y <= fail.MIN_H + 0.5 or cuts_a_line(rows, r.end.y), "ends at %d" % r.end.y)
	var end := 0.0
	for b: Control in s.wait_buttons.get_children():
		end = maxf(end, b.get_global_rect().end.y) if b.is_visible_in_tree() else end
	var a_line := 25.0 # what ending halfway through a line may take
	ok(name + "_no_room_wasted", fits or view.y - end <= 64.0 + a_line, "%d of %d steps px, %d px empty under the buttons" % [r.size.y, fail._list.get_combined_minimum_size().y, view.y - end])
	var cut := clipped(s.wait_box)
	ok(name + "_nothing_cut", cut.is_empty() and too_wide(s.wait_box, view.x, view.x, view.x).is_empty(), str(cut))
	var focus: Control = s.get_viewport().gui_get_focus_owner()
	ok(name + "_first_button_focused", focus != null and focus.get_parent() == s.wait_buttons, str(focus))


# The height `y` goes through the middle of a line of the steps, so the eye sees that they go on
func cuts_a_line(rows: Array, y: float) -> bool:
	for row in rows:
		var what := row.get_child(1) as Label
		var line := (what.size.y + what.get_theme_constant("line_spacing")) / maxi(1, what.get_line_count())
		var from_top := y - what.global_position.y
		if from_top > 0.0 and from_top < what.size.y:
			var part := fposmod(from_top, line) / line
			return part > 0.25 and part < 0.75
	return false


func dialogs(tag: String, view: Vector2) -> void:
	var said := []
	for at_home: Array in [Notices.spec("D29").steps, JoinGame.not_found_steps("Ana")]:
		ok(tag + "_same_home_names_the_windows_firewall", at_home.has(Portal.firewall_step()), str(at_home))
	said.append(Notices.spec("D29").steps)
	for game in ["deadbeef", str(RomLibrary.SUPPORTED[0].sha1)]:
		said.append(JoinGame.missing_steps(game))
	for steps: Array in said:
		var pv := probe_view(view)
		var f := FailSteps.new()
		f.set_anchors_preset(Control.PRESET_FULL_RECT)
		pv[1].add_child(f)
		f.show_steps(steps)
		await settle_layout()
		ok("%s_dialog_steps_%d" % [tag, steps.size()], steps.size() >= 2 and steps.size() <= 4 and clipped(f).is_empty())
		pv[0].queue_free()
		await process_frame
