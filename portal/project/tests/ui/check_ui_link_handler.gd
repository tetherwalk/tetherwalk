# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "link_handler" (run by `node portal/check.mjs ui`; no ROM): registering tetherwalk:// with a made-up home
# and a made-up command runner on both systems (nothing real is touched), the Settings row, a hostile link on a command line (also
# against the engine itself), and the handover of a clicked link to an open window.
extends "res://tests/ui/ui_base.gd"

const LinkHandler := preload("res://link_handler.gd")
const InviteLink := preload("res://invite_link.gd")
const BASE := "user://check_link_handler"
const LINK := "tetherwalk://join#v=1&r=AB23CD&g=abc&n=2"
const AWKWARD := "/srv/a b/ñ é/it's \"q\" $HOME `x` 100% \\z/Tetherwalk.x86_64"
const WIN := "D:/Juegos/José García/My Games (x)/100%/Tetherwalk.exe"

var root_dir := ""
var calls: Array = []
var xdg_default := "" # what the made-up desktop answers
var fail_code := 0    # != 0: every command fails with it
var hive := ""        # the made-up registry: the last imported .reg text, "" = no key


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	root_dir = ProjectSettings.globalize_path(BASE)
	clean(root_dir)
	DirAccess.make_dir_recursive_absolute(root_dir)
	supported_where()
	quoting()
	linux()
	windows()
	await settings_row()
	hostile()
	engine_keeps_options_out()
	handover()
	await open_window_takes_it()
	await long_paste()
	LinkHandler.override = {}
	clean(root_dir)
	finish_run()


func clean(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	var d := DirAccess.open(dir)
	d.include_hidden = true
	for sub in d.get_directories():
		clean(dir.path_join(sub))
	for f in d.get_files():
		DirAccess.remove_absolute(dir.path_join(f))
	DirAccess.remove_absolute(dir)


func fake(cmd: String, args: PackedStringArray) -> Dictionary:
	calls.append([cmd, Array(args)])
	if fail_code != 0:
		return {"code": fail_code, "out": ""}
	if cmd == "xdg-mime":
		if args[0] == "default":
			xdg_default = args[1]
			return {"code": 0, "out": ""}
		return {"code": 0, "out": xdg_default + "\n"}
	match args[0]:
		"import":
			hive = FileAccess.get_file_as_bytes(args[1]).slice(2).get_string_from_utf16()
		"delete":
			hive = ""
		"export":
			if hive == "":
				return {"code": 1, "out": ""}
			var f := FileAccess.open(args[2], FileAccess.WRITE)
			f.store_buffer(PackedByteArray([0xff, 0xfe]))
			f.store_buffer(hive.to_utf16_buffer())
	return {"code": 0, "out": ""}


func env_of(os: String, exe: String) -> Dictionary:
	LinkHandler.override = {"os": os, "template": true, "mobile": false, "exe": exe, "appimage": "", "appdir": "", "temp": [],
		"data_home": root_dir.path_join("data"), "config_home": root_dir.path_join("config"), "work": root_dir, "reg": "reg.exe", "run": fake}
	return LinkHandler.env()


func reset() -> void:
	calls = []
	xdg_default = ""
	fail_code = 0
	hive = ""
	clean(root_dir)
	DirAccess.make_dir_recursive_absolute(root_dir)


func supported_where() -> void:
	LinkHandler.override = {}
	ok("not_from_the_editor", not LinkHandler.supported(LinkHandler.env())) # this very run
	var e := env_of("Linux", "/opt/tw/Tetherwalk.x86_64")
	ok("supported_linux", LinkHandler.supported(e))
	ok("supported_windows", LinkHandler.supported(env_of("Windows", WIN)))
	for os in ["Android", "macOS", "Web"]:
		ok("unsupported_%s" % os, not LinkHandler.supported(env_of(os, "/opt/tw/t")))
	ok("unsupported_tmp", not LinkHandler.supported(env_of("Linux", "/tmp/x/t")))
	ok("unsupported_mount", not LinkHandler.supported(env_of("Linux", "/media/u/.mount_abc/t")))
	ok("unsupported_win_temp", not LinkHandler.supported(env_of("Windows", "D:/u/AppData/Local/Temp/Rar$1/t.exe")))
	e = env_of("Linux", "/tmp/.mount_Tw/usr/bin/t")
	e.appimage = "/srv/u/Apps/Tw.AppImage"
	e.appdir = "/tmp/.mount_Tw"
	ok("appimage_file_is_registered", LinkHandler.supported(e) and LinkHandler.target(e) == "/srv/u/Apps/Tw.AppImage")
	e = env_of("Linux", "/opt/tw/t")
	e.appimage = "/srv/u/Other.AppImage" # inherited from whatever started us
	e.appdir = "/tmp/.mount_Other"
	ok("another_appimage_env_ignored", LinkHandler.target(e) == "/opt/tw/t")


# What the desktop does with a value of the entry: the file's string escapes, then the Exec quoting, then %% (GLib's order)
func read_exec(line: String) -> PackedStringArray:
	var s := ""
	var i := 0
	while i < line.length():
		if line[i] == "\\" and i + 1 < line.length():
			i += 1
		s += line[i]
		i += 1
	var out := PackedStringArray()
	var word := ""
	var quoted := false
	i = 0
	while i < s.length():
		var c := s[i]
		if quoted and c == "\\" and s[i + 1] in "\"`$\\":
			i += 1
			word += s[i]
		elif c == "\"":
			quoted = not quoted
		elif c == " " and not quoted:
			out.append(word)
			word = ""
		else:
			word += c
		i += 1
	out.append(word)
	for k in out.size():
		out[k] = out[k].replace("%%", "%")
	return out


func quoting() -> void:
	var words := read_exec(LinkHandler.desktop_exec(AWKWARD))
	ok("exec_awkward_path_round_trip", words == PackedStringArray([AWKWARD, "--", "%u"]), str(words))
	ok("exec_dollar_twice_escaped", LinkHandler.desktop_exec("/a$b") == "\"/a\\\\$b\" -- %u", LinkHandler.desktop_exec("/a$b"))
	ok("exec_percent", LinkHandler.desktop_exec("/100%/t") == "\"/100%%/t\" -- %u")
	var w := WIN.replace("/", "\\")
	ok("windows_command", LinkHandler.windows_command(w) == "\"%s\" -- \"%%1\"" % w)
	ok("reg_escapes", LinkHandler.reg_text("C:\\a b\\t.exe").contains("@=\"\\\"C:\\\\a b\\\\t.exe\\\" -- \\\"%1\\\"\""))
	ok("linux_equals_refused", LinkHandler.path_problem(env_of("Linux", "/a=b/t")) != "")
	ok("windows_placeholder_refused", LinkHandler.path_problem(env_of("Windows", "C:/100%1/t.exe")) != "")
	ok("windows_plain_percent_fine", LinkHandler.path_problem(env_of("Windows", WIN)) == "")
	ok("newline_refused", LinkHandler.path_problem(env_of("Linux", "/a\nb/t")) != "")


func linux() -> void:
	reset()
	var e := env_of("Linux", AWKWARD)
	var desktop := root_dir.path_join("data/applications/tetherwalk-link.desktop")
	ok("linux_off", LinkHandler.state(e) == "off" and calls.is_empty())
	ok("linux_register", LinkHandler.register(e) == "" and LinkHandler.state(e) == "on")
	var text := FileAccess.get_file_as_string(desktop)
	ok("linux_entry", text.contains("MimeType=x-scheme-handler/tetherwalk;\n") and text.contains("Exec=" + LinkHandler.desktop_exec(AWKWARD) + "\n"))
	ok("linux_argument_list", calls.has(["xdg-mime", ["default", "tetherwalk-link.desktop", "x-scheme-handler/tetherwalk"]]), str(calls))
	# another copy of the app is the registered one, then this one takes it over
	var other := env_of("Linux", "/opt/other/Tetherwalk.x86_64")
	ok("linux_other_copy", LinkHandler.state(other) == "other")
	ok("linux_off_leaves_the_other", LinkHandler.unregister(other) == "" and FileAccess.file_exists(desktop))
	ok("linux_take_over", LinkHandler.register(env_of("Linux", AWKWARD)) == "" and LinkHandler.state(LinkHandler.env()) == "on")
	xdg_default = "else.desktop"
	ok("linux_other_program", LinkHandler.state(LinkHandler.env()) == "other")
	xdg_default = "tetherwalk-link.desktop"
	DirAccess.make_dir_recursive_absolute(root_dir.path_join("config"))
	var list := root_dir.path_join("config/mimeapps.list")
	var kept := "[Default Applications]\ntext/plain=ed.desktop\n%s\nx-scheme-handler/http=web.desktop\n"
	store(list, kept % "x-scheme-handler/tetherwalk=tetherwalk-link.desktop;")
	ok("linux_unregister", LinkHandler.unregister(LinkHandler.env()) == "" and not FileAccess.file_exists(desktop))
	ok("linux_only_our_line_gone", FileAccess.get_file_as_string(list) == kept.replace("%s\n", ""), FileAccess.get_file_as_string(list))
	store(list, "x-scheme-handler/tetherwalk=tetherwalk-link.desktop;else.desktop;\n")
	LinkHandler.register(env_of("Linux", AWKWARD))
	LinkHandler.unregister(LinkHandler.env())
	ok("linux_other_name_stays", FileAccess.get_file_as_string(list) == "x-scheme-handler/tetherwalk=else.desktop;\n")
	store(desktop, "[Desktop Entry]\nName=not ours\n")
	LinkHandler.unregister(LinkHandler.env())
	ok("linux_foreign_file_stays", FileAccess.file_exists(desktop))
	reset()
	fail_code = 127
	var why := LinkHandler.register(env_of("Linux", AWKWARD))
	ok("linux_failure_says_why", why.contains("xdg-mime") and why.contains("127"), why)
	ok("linux_failure_leaves_nothing", not FileAccess.file_exists(desktop))


func store(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)


func windows() -> void:
	reset()
	var e := env_of("Windows", WIN)
	ok("windows_off", LinkHandler.state(e) == "off")
	ok("windows_register", LinkHandler.register(e) == "" and LinkHandler.state(e) == "on", hive)
	ok("windows_key", hive.contains("[HKEY_CURRENT_USER\\Software\\Classes\\tetherwalk\\shell\\open\\command]") and hive.contains("\"URL Protocol\"=\"\"")
		and not hive.contains("HKEY_LOCAL_MACHINE"))
	ok("windows_argument_list", calls.all(func(c): return c[0] == "reg.exe" and c[1][0] in ["export", "import", "delete"]))
	var other := env_of("Windows", "D:/old/Tetherwalk.exe")
	ok("windows_other_copy", LinkHandler.state(other) == "other")
	calls = []
	ok("windows_off_leaves_the_other", LinkHandler.unregister(other) == "" and hive != "" and calls.all(func(c): return c[1][0] == "export"))
	ok("windows_take_over", LinkHandler.register(other) == "" and LinkHandler.state(other) == "on")
	ok("windows_unregister", LinkHandler.unregister(other) == "" and hive == "")
	ok("windows_delete_is_ours_only", calls.has(["reg.exe", ["delete", "HKCU\\Software\\Classes\\tetherwalk", "/f"]]))
	fail_code = 5
	var why := LinkHandler.register(env_of("Windows", WIN))
	ok("windows_failure_says_why", why.contains("reg") and why.contains("5"), why)


# the screen's own deferred work runs before it goes
func close(sc: Node) -> void:
	for i in 4:
		await process_frame
	sc.free()


func settings_row() -> void:
	reset()
	var open := func() -> Node:
		var sc := SettingsScreen.new()
		root.add_child(sc)
		sc.setup(Settings.new(), ConfigFile.new(), "user://check_link_handler_set.cfg", {}, false)
		sc.show_page("General")
		return sc
	LinkHandler.override = {}
	var sc: Node = open.call()
	await process_frame
	ok("row_hidden_where_it_cannot_work", sc.find_child("ctl_open_links", true, false) == null)
	await close(sc)
	env_of("Linux", "/opt/tw/Tetherwalk.x86_64")
	sc = open.call()
	await process_frame
	var cb: CheckBox = sc.find_child("ctl_open_links", true, false)
	var note: Label = sc.find_child("link_handler_note", true, false)
	ok("row_off_by_default", cb != null and not cb.button_pressed and not note.visible)
	cb.button_pressed = true
	ok("row_on", cb.button_pressed and LinkHandler.state(LinkHandler.env()) == "on" and not note.visible)
	cb.button_pressed = false
	ok("row_off_again", not cb.button_pressed and LinkHandler.state(LinkHandler.env()) == "off")
	fail_code = 4
	cb.button_pressed = true
	ok("row_failure_stays_off_and_says_why", not cb.button_pressed and note.visible and note.text.contains("xdg-mime"), note.text)
	await close(sc)
	fail_code = 0
	LinkHandler.register(env_of("Linux", "/opt/other/t"))
	env_of("Linux", "/opt/tw/Tetherwalk.x86_64")
	sc = open.call()
	await process_frame
	cb = sc.find_child("ctl_open_links", true, false)
	note = sc.find_child("link_handler_note", true, false)
	ok("row_says_another_copy_has_it", not cb.button_pressed and note.visible and note.text.contains("another copy"), note.text)
	cb.button_pressed = true
	ok("row_takes_it_over", cb.button_pressed and not note.visible)
	await close(sc)


func hostile() -> void:
	var broke := PackedStringArray(["tetherwalk://join#", "--script", "x", ""])
	ok("tampered_extra_options", LinkHandler.tampered(broke))
	ok("tampered_any_case", LinkHandler.tampered(PackedStringArray(["TetherWalk:", "--smoke=save-make"])))
	ok("one_link_is_not_tampered", not LinkHandler.tampered(PackedStringArray([LINK])))
	ok("own_options_are_not_tampered", not LinkHandler.tampered(PackedStringArray(["--seat=2"])))
	ok("no_sole_link_with_company", LinkHandler.sole_link([], broke) == "" and LinkHandler.sole_link(["--x", LINK], []) == "")
	ok("sole_link_registered", LinkHandler.sole_link([], PackedStringArray([LINK])) == LINK)
	ok("sole_link_by_hand", LinkHandler.sole_link(PackedStringArray([LINK]), []) == LINK)
	ok("valid_link", LinkHandler.valid(LINK))
	for bad in ["tetherwalk://join#\" --foo", "tetherwalk://join#v=1&r=AB\nCD&g=abc&n=2", "tetherwalk://join#v=1&r=$(id)&g=abc&n=2",
			"--script", "file:///etc/passwd", "tetherwalk://join#v=1&r=AB23CD&g=abc&n=2" + "&x=1".repeat(80)]:
		ok("invalid_%d" % (hash(bad) % 100000), not LinkHandler.valid(bad), bad)


# The registered commands put "--" before the link: the engine must leave whatever follows to the app
func engine_keeps_options_out() -> void:
	var probe := root_dir.path_join("probe.gd")
	var evil := root_dir.path_join("evil.gd")
	store(probe, "extends SceneTree\nfunc _initialize():\n\tprint('PROBE ', OS.get_cmdline_user_args().size())\n\tquit()\n")
	store(evil, "extends SceneTree\nfunc _initialize():\n\tprint('EVIL')\n\tquit()\n")
	var out: Array = []
	OS.execute(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script", probe, "--",
		"tetherwalk://join#", "--script", evil, "--path", "/nonexistent", "++", "--quit"], out, true)
	var text := str(out)
	ok("engine_takes_nothing_after_the_separator", text.contains("PROBE 7") and not text.contains("EVIL"), text.right(300))


func handover() -> void:
	reset()
	var dir := root_dir
	var file := dir.path_join(LinkHandler.HANDOVER)
	var got: Array = []
	ok("handed_over", LinkHandler.hand_over(LINK, dir, 1000, func(): got.append(LinkHandler.take(dir))))
	ok("taken_once", got == [LINK] and not FileAccess.file_exists(file), str(got))
	ok("nobody_takes_it", not LinkHandler.hand_over(LINK, dir, 200, func(): pass) and not FileAccess.file_exists(file))
	ok("bad_link_not_left", not LinkHandler.hand_over("tetherwalk://join#\" --foo", dir, 200) and DirAccess.get_files_at(dir).is_empty())
	store(file, LINK)
	ok("busy_window_waits", LinkHandler.take(dir, true) == "" and FileAccess.file_exists(file))
	ok("busy_window_takes_it_later", LinkHandler.take(dir, true, FileAccess.get_modified_time(file) + 2.0) == LINK)
	store(file, LINK)
	ok("expired_dropped", LinkHandler.take(dir, false, FileAccess.get_modified_time(file) + 30.0) == "" and not FileAccess.file_exists(file))
	store(file, "tetherwalk://join#\" --foo")
	ok("hostile_file_dropped", LinkHandler.take(dir) == "" and not FileAccess.file_exists(file))
	store(file, "A".repeat(5000))
	ok("huge_file_dropped", LinkHandler.take(dir) == "" and not FileAccess.file_exists(file))


# The listener on the app's real main screen: the handed over link lands in the join page, filled in and not joined
func open_window_takes_it() -> void:
	reset()
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	for i in 5:
		await process_frame
	ok("no_listener_without_a_seat", main.get_node_or_null("LinkListener") == null)
	clear_dialogs()
	LinkHandler.listen(main, root_dir)
	store(root_dir.path_join(LinkHandler.HANDOVER), InviteLink.make_far("100.101.1.2:7777", "AB23", ""))
	await create_timer(1.0).timeout
	var join: Node = main.join_screen
	ok("open_window_fills_the_join_form", is_instance_valid(join) and join.room_edit.text == "AB23" and main.core == null)
	clear_dialogs()
	main.queue_free()
	for i in 5:
		await process_frame


# A field never cuts a pasted link short: a query an app added before "#" counts for nothing in the link's length, so the text is longer
# than a link may be, and what a field cut off its end would leave another address, or another relay's port
func long_paste() -> void:
	reset()
	var join := LocalGame.new()
	join.join_only = true
	join.net_file = "user://check_link_handler_net.cfg"
	join.find_port = 0
	join.setup(func(): return "", func(_i): pass, "")
	root.add_child(join)
	for i in 3:
		await process_frame
	var far := InviteLink.make_far("100.101.102.103:7777", "AB23", "")
	join.room_edit.text = far.replace("/join#", "/join?fbclid=" + "a".repeat(400) + "#")
	join._room_edited()
	ok("long_link_keeps_the_whole_address", join.far_edit.text == "100.101.102.103:7777" and join.room_edit.text == "AB23", "%s | %s" % [join.far_edit.text, join.room_edit.text])
	join.queue_free()
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	for i in 5:
		await process_frame
	clear_dialogs()
	main.online_rooms = true
	var own := InviteLink.make({"room": "AB23CD", "relay": "tls://relay.example.org:8443", "game": "abc", "players": 2})
	var query := "?fbclid=" + "a".repeat(216 - own.length() - 8)
	main.room_edit.text = own.replace("/join#", "/join" + query + "#")
	main.lobby_ctl._room_edited()
	ok("long_link_keeps_the_whole_relay", str(main.link_invite.get("relay", "")) == "tls://relay.example.org:8443", str(main.link_invite))
	clear_dialogs()
	main.queue_free()
	for i in 5:
		await process_frame
