# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const BetaScope := preload("res://beta_scope.gd")

const Portal := preload("res://portal.gd")
const Notices := preload("res://notices.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")

var failed := 0
var main: Node = null
var core: Object = null
var notices: Array = [] # every line the notice label showed (polled after each main._process)
var last_notice := ""


func _init() -> void:
	BetaScope.active = false # this check covers what the code keeps, not the public release's offer (BetaScope; the offer is pinned in ui/check_ui_core.gd beta_scope_checks)
	var a := {}
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else ""
	run(a)


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("EV %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func dlg_named(n: String) -> Control:
	for d in ChoiceDialog.pending():
		if d.name == n and d.is_inside_tree():
			return d
	return null


func dialogs() -> String:
	return str(ChoiceDialog.pending().map(func(d): return d.name))


# Runs the real portal loop for up to ms of real time, until stop (a Callable) says true
func spin(ms: int, stop: Callable) -> bool:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		main._process(0.016)
		await process_frame
		if main.notice.visible and main.notice.text != "" and main.notice.text != last_notice:
			notices.append(main.notice.text)
		last_notice = main.notice.text if main.notice.visible else ""
		if stop.call():
			return true
		OS.delay_msec(5)
	return false


func clear() -> void:
	ChoiceDialog.reset()
	main.notice.hide()
	last_notice = ""


func run(a: Dictionary) -> void:
	var srv := Portal.parse_server(a.get("server", ""))
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	core = ClassDB.instantiate("MgbaCore")
	ok("core_loads_rom_and_client", core.load_rom(a.get("rom", ""), a.get("save", "")) and core.load_script(Portal.lua_main()))
	core.run_lua(Portal.GATE_CALL)
	core.run_lua(Portal.SOCKET_CLOSE_FIX)
	main.core = core
	main.local_info = {}
	main._game_screen()
	await spin(1500, func(): return false) # the client boots (the portal's core defines coop_sync_file)
	ok("portal_core_defines_coop_sync_file", core.run_lua("assert(type(coop_sync_file) == 'function')"))
	ok("client_event_hook_is_set", core.run_lua("assert(coop.client.env.event ~= nil)"))
	core.run_lua(Portal.connect_call(srv.host, srv.port, "ZZ99"))
	var got: bool = await spin(15000, func(): return dlg_named("D14") != null)
	ok("wrong_room_opens_d14", got, "dialogs " + dialogs())
	ok("d14_names_the_room", dlg_named("D14") != null and dlg_named("D14").find_children("*", "Label", true, false).any(func(l): return l.text.contains("ZZ99")))
	await spin(500, func(): return false)
	ok("wrong_room_notice_not_shown_twice", notices.filter(func(n): return n.to_lower().contains("room")).is_empty(), str(notices))
	clear()
	core.run_lua("coop.leave()")
	await spin(500, func(): return false)
	notices.clear()
	core.run_lua(Portal.connect_call(srv.host, srv.port, ""))
	got = await spin(20000, func(): return dlg_named("D17") != null)
	ok("dropped_relay_opens_d17_" + a.get("drop", "reset"), got, "dialogs " + dialogs())
	await spin(500, func(): return false)
	ok("dropped_relay_notice_not_shown_twice_" + a.get("drop", "reset"), notices.filter(func(n): return n.to_lower().contains("connection")).is_empty(), str(notices))
	clear()
	# 3. a save the client cannot do (not_possible): a one-line notice worded by the portal, never the client's English line
	notices.clear()
	core.run_lua('coop.client:cp_refused("save", "busy")')
	await spin(300, func(): return false)
	var want := Notices.not_possible("save", "busy")
	ok("not_possible_is_the_portals_notice", notices == [want], "%s vs %s" % [str(notices), want])
	# the control: with no portal event hook the client shows its own one-line notice (so the check can see a notice at all)
	notices.clear()
	core.run_lua('coop.client.env.event = nil; coop.client:cp_refused("save", "busy")')
	await spin(300, func(): return false)
	ok("control_without_portal_the_client_notices", notices.size() == 1 and notices[0] != want, str(notices))
	main.core = null
	core.unload()
	print("EV done failed=%d" % failed)
	quit(1 if failed else 0)
