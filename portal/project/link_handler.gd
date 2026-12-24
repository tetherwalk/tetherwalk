# SPDX-License-Identifier: GPL-3.0-or-later

## Invitation links open Tetherwalk on Windows and Linux (Android has its intent filter): the tetherwalk:// scheme registered for this
## user only, no administrator rights, and the handover of a clicked link to a window that is already open.
## Plain functions over `e`, a Dictionary with every path and the command runner (env()), so the checks never touch the real system
## (tests/ui/check_ui_link_handler.gd). A link is hostile input: the command we register ends the engine's options with "--" before the
## link, a command line with anything besides the link is refused whole (tampered), and no shell is involved anywhere.
extends RefCounted

const Lang := preload("res://lang.gd")
const InviteLink := preload("res://invite_link.gd")

const SCHEME := "tetherwalk"
const MIME := "x-scheme-handler/tetherwalk"
const DESKTOP := "tetherwalk-link.desktop"
const MARK := "X-Tetherwalk-Link=1"
const KEY := "HKCU\\Software\\Classes\\tetherwalk"
const HKEY := "HKEY_CURRENT_USER\\Software\\Classes\\tetherwalk"
const HANDOVER := "link_handover.txt"
const EXPIRY_S := 5       # a handed over link older than this is dropped unread
const WAIT_MS := 1500     # how long a second copy waits for the open one to take its link
const BUSY_AFTER_S := 1   # a window with a game running takes a link only when no other window did

static var override := {} # test seam: entries that replace env()'s (set, then cleared, by the checks)


## Where this app runs and what it may touch
static func env() -> Dictionary:
	var home := OS.get_environment("HOME")
	var data := OS.get_environment("XDG_DATA_HOME")
	var conf := OS.get_environment("XDG_CONFIG_HOME")
	var e := {"os": OS.get_name(), "template": OS.has_feature("template"), "mobile": OS.has_feature("mobile"),
		"exe": OS.get_executable_path(), "appimage": OS.get_environment("APPIMAGE"), "appdir": OS.get_environment("APPDIR"),
		"temp": [OS.get_environment("TMPDIR"), OS.get_environment("TEMP"), OS.get_environment("TMP")],
		"data_home": data if data.is_absolute_path() else home.path_join(".local/share"),
		"config_home": conf if conf.is_absolute_path() else home.path_join(".config"),
		"work": ProjectSettings.globalize_path("user://"),
		# by full path: Windows looks for a bare name beside the running program first
		"reg": OS.get_environment("SystemRoot").path_join("System32/reg.exe"),
		"run": _run}
	e.merge(override, true)
	return e


static func _run(cmd: String, args: PackedStringArray) -> Dictionary:
	var out: Array = []
	var code := OS.execute(cmd, args, out)
	return {"code": code, "out": "" if out.is_empty() else str(out[0])}


## The program a link should start: the AppImage file rather than its mounted inside
static func target(e: Dictionary) -> String:
	var exe := str(e.exe)
	var appimage := str(e.appimage)
	var appdir := str(e.appdir)
	# APPIMAGE is inherited by whatever an AppImage starts: it is ours only when we run from inside its mount
	if e.os == "Linux" and appimage != "" and appdir != "" and exe.begins_with(appdir.trim_suffix("/") + "/"):
		return appimage
	return exe.replace("/", "\\") if e.os == "Windows" else exe


## False where a registration cannot work or would not last: the row is not shown there
static func supported(e: Dictionary) -> bool:
	if not (e.os in ["Linux", "Windows"]) or e.mobile or not e.template:
		return false
	var path := target(e).replace("\\", "/")
	if not path.is_absolute_path():
		return false
	var temps: Array = ["/tmp", "/var/tmp", "/run/user", "/proc"] if e.os == "Linux" else []
	temps.append_array(e.temp)
	var seen := path.to_lower() if e.os == "Windows" else path
	for t: String in temps:
		var dir := t.replace("\\", "/").trim_suffix("/")
		if dir != "" and seen.begins_with((dir.to_lower() if e.os == "Windows" else dir) + "/"):
			return false
	return not (seen.contains("/.mount_") or (e.os == "Windows" and seen.contains("/appdata/local/temp/")))


## "" when the program's path can be written into a registration, else why not
static func path_problem(e: Dictionary) -> String:
	var path := target(e)
	var bad := false
	for i in path.length():
		bad = bad or path.unicode_at(i) < 32
	if e.os == "Linux":
		bad = bad or path.contains("=") # the desktop entry format forbids it in the program's name
	else:
		# "%1" and its like are replaced by Windows inside the command; a double quote cannot be in a file name
		bad = bad or path.contains("\"") or RegEx.create_from_string("%[0-9*lLdDvVsShHiIwW]").search(path) != null
	return Lang.t("The folder Tetherwalk is in has a character in its name that links cannot use. Move it to another folder and try again.") if bad else ""


# ---- the command each system keeps ------------------------------------------------------------------------------

## The Exec line of the desktop entry: quoted by the Exec rules, then escaped as any value of the file is (a backslash twice)
static func desktop_exec(path: String) -> String:
	var q := path.replace("\\", "\\\\").replace("\"", "\\\"").replace("`", "\\`").replace("$", "\\$")
	return "\"%s\" -- %%u" % q.replace("\\", "\\\\").replace("%", "%%")


static func desktop_text(path: String) -> String:
	return "[Desktop Entry]\nType=Application\nName=Tetherwalk\nExec=%s\nTerminal=false\nNoDisplay=true\nMimeType=%s;\n%s\n" % [desktop_exec(path), MIME, MARK]


static func windows_command(path: String) -> String:
	return "\"%s\" -- \"%%1\"" % path


## The .reg file that replaces the scheme's key: a file and not `reg add`, so no quoting depends on how a command line is rebuilt
static func reg_text(path: String) -> String:
	var v := func(s: String) -> String: return s.replace("\\", "\\\\").replace("\"", "\\\"")
	return "\r\n".join(["Windows Registry Editor Version 5.00", "", "[-%s]" % HKEY, "", "[%s]" % HKEY, "@=\"URL:Tetherwalk invitation\"",
		"\"URL Protocol\"=\"\"", "\"TetherwalkLink\"=\"1\"", "", "[%s\\shell\\open\\command]" % HKEY,
		"@=\"%s\"" % v.call(windows_command(path)), ""])


# ---- state, register, unregister ----------------------------------------------------------------------------------

## "on" (this copy opens the links), "other" (another copy or program does) or "off"; read back from the system every time
static func state(e: Dictionary) -> String:
	if e.os == "Windows":
		var command: Variant = _windows_registered(e)
		if command == null:
			return "off"
		return "on" if command == windows_command(target(e)) else "other"
	var file := _desktop_file(e)
	if not FileAccess.file_exists(file):
		return "off" # nothing of ours: no process is started just to open Settings
	var r: Dictionary = e.run.call("xdg-mime", PackedStringArray(["query", "default", MIME]))
	var now := str(r.out).strip_edges()
	if r.code != 0 or now == "":
		return "off"
	var ours := now == DESKTOP and FileAccess.get_file_as_string(file).split("\n").has("Exec=" + desktop_exec(target(e)))
	return "on" if ours else "other"


## "" when done, else a sentence for the player
static func register(e: Dictionary) -> String:
	if not supported(e):
		return Lang.t("This copy of Tetherwalk cannot open links.")
	var problem := path_problem(e)
	if problem != "":
		return problem
	if e.os == "Windows":
		return _register_windows(e)
	var file := _desktop_file(e)
	var before := FileAccess.get_file_as_string(file) if FileAccess.file_exists(file) else ""
	DirAccess.make_dir_recursive_absolute(file.get_base_dir())
	if not _write(file, desktop_text(target(e)).to_utf8_buffer()):
		return Lang.t("The file %s could not be written.") % file
	var r: Dictionary = e.run.call("xdg-mime", PackedStringArray(["default", DESKTOP, MIME]))
	if r.code == 0 and state(e) == "on":
		return ""
	if before == "":
		DirAccess.remove_absolute(file)
	else:
		_write(file, before.to_utf8_buffer())
	return Lang.t("The desktop did not accept the change (%s, code %d).") % ["xdg-mime", r.code]


## Removes what this copy wrote, nothing else: "" when done, else a sentence for the player
static func unregister(e: Dictionary) -> String:
	if e.os == "Windows":
		if state(e) != "on":
			return ""
		var r: Dictionary = e.run.call(e.reg, PackedStringArray(["delete", KEY, "/f"]))
		return "" if r.code == 0 else Lang.t("The desktop did not accept the change (%s, code %d).") % ["reg", r.code]
	var file := _desktop_file(e)
	if not FileAccess.file_exists(file):
		return ""
	var lines := FileAccess.get_file_as_string(file).split("\n")
	if not lines.has(MARK) or not lines.has("Exec=" + desktop_exec(target(e))):
		return ""
	for list: String in [str(e.config_home).path_join("mimeapps.list"), str(e.data_home).path_join("applications/mimeapps.list")]:
		if not _forget(list):
			return Lang.t("The file %s could not be written.") % list
	return "" if DirAccess.remove_absolute(file) == OK else Lang.t("The file %s could not be written.") % file


static func _desktop_file(e: Dictionary) -> String:
	return str(e.data_home).path_join("applications").path_join(DESKTOP)


# Our name out of the scheme's lines of a mimeapps.list; every other byte stays
static func _forget(list: String) -> bool:
	if not FileAccess.file_exists(list):
		return true
	var out := PackedStringArray()
	var changed := false
	for line in FileAccess.get_file_as_string(list).split("\n"):
		if line.begins_with(MIME + "="):
			var names := Array(line.substr(MIME.length() + 1).split(";", false))
			if names.has(DESKTOP):
				changed = true
				names.erase(DESKTOP)
				if names.is_empty():
					continue
				line = "%s=%s;" % [MIME, ";".join(PackedStringArray(names))]
		out.append(line)
	return not changed or _write(list, "\n".join(out).to_utf8_buffer())


static func _write(path: String, data: PackedByteArray) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE) # in place: a mimeapps.list that is a link (dotfiles) stays one
	if f == null:
		return false
	f.store_buffer(data)
	f.flush()
	return f.get_error() == OK


# The command the scheme's key holds now, null when there is no key. Through `reg export`: the console output of `reg query`
# comes in the console's code page, which would break a folder name with other letters
static func _windows_registered(e: Dictionary) -> Variant:
	var file := str(e.work).path_join("link-query.reg")
	DirAccess.remove_absolute(file)
	var r: Dictionary = e.run.call(e.reg, PackedStringArray(["export", KEY, file.replace("/", "\\") if OS.get_name() == "Windows" else file, "/y"]))
	if r.code != 0 or not FileAccess.file_exists(file):
		return null
	var bytes := FileAccess.get_file_as_bytes(file)
	DirAccess.remove_absolute(file)
	var text := bytes.slice(2).get_string_from_utf16() if bytes.size() > 1 and bytes[0] == 0xff and bytes[1] == 0xfe else bytes.get_string_from_utf8()
	var here := false
	for line in text.split("\n"):
		line = line.strip_edges()
		if line.begins_with("["):
			here = line.to_lower() == ("[%s\\shell\\open\\command]" % HKEY).to_lower()
		elif here and line.begins_with("@=\"") and line.ends_with("\""):
			return _unescape(line.substr(3, line.length() - 4))
	return "" # a key without a command of this kind: someone else's


static func _unescape(s: String) -> String:
	var out := ""
	var i := 0
	while i < s.length():
		if s[i] == "\\" and i + 1 < s.length():
			i += 1
		out += s[i]
		i += 1
	return out


static func _register_windows(e: Dictionary) -> String:
	var file := str(e.work).path_join("link-register.reg")
	var bytes := PackedByteArray([0xff, 0xfe])
	bytes.append_array(reg_text(target(e)).to_utf16_buffer())
	if not _write(file, bytes):
		return Lang.t("The file %s could not be written.") % file
	var r: Dictionary = e.run.call(e.reg, PackedStringArray(["import", file.replace("/", "\\") if OS.get_name() == "Windows" else file]))
	DirAccess.remove_absolute(file)
	if r.code == 0 and state(e) == "on":
		return ""
	return Lang.t("The desktop did not accept the change (%s, code %d).") % ["reg", r.code]


# ---- the command line ---------------------------------------------------------------------------------------------

## A registered command passes exactly one argument after "--", the link. More than that means the "link" broke out of its quotes to
## add options of its own: the app must not start at all (any option after "--" is one the app itself may read)
static func tampered(user_args: PackedStringArray) -> bool:
	for a in user_args:
		if a.strip_edges().to_lower().begins_with(SCHEME + ":"):
			return user_args.size() != 1
	return false


## The link when the only purpose of this start is to open it, else ""
static func sole_link(args: PackedStringArray, user_args: PackedStringArray) -> String:
	var all := user_args if not user_args.is_empty() else args
	return all[0] if all.size() == 1 and InviteLink.is_invite(all[0]) else ""


## A link that fills the join form: short, one line, and read by invite_link.gd without complaint
static func valid(link: String) -> bool:
	if link.length() > InviteLink.MAX_LEN + 1 or not InviteLink.is_invite(link):
		return false
	for i in link.length():
		if link.unicode_at(i) < 32:
			return false
	return not InviteLink.parse_far(link).is_empty() or not InviteLink.parse(link).has("error")


# ---- a link clicked while the app is open ------------------------------------------------------------------------

## The second copy's side: leave the link in the app's folder and wait for an open window to take it. True: taken, quit.
## False: nobody took it (the file is gone again), start as usual. `tick` sleeps between looks (the checks take the link there)
static func hand_over(link: String, dir: String, wait_ms := WAIT_MS, tick := Callable()) -> bool:
	if not valid(link):
		return false
	var path := dir.path_join(HANDOVER)
	var tmp := "%s.%d" % [path, OS.get_process_id()]
	if not _write(tmp, link.to_utf8_buffer()) or DirAccess.rename_absolute(tmp, path) != OK:
		DirAccess.remove_absolute(tmp)
		return false
	var waited := 0
	while waited < wait_ms:
		if tick.is_valid():
			tick.call()
		else:
			OS.delay_msec(100)
		waited += 100
		if not FileAccess.file_exists(path):
			return true
	return DirAccess.remove_absolute(path) != OK # gone between the last look and now: taken


## The open window's side: the waiting link, once, "" when there is none. An old or bad one is deleted unused
static func take(dir: String, busy := false, now := -1.0) -> String:
	var path := dir.path_join(HANDOVER)
	if not FileAccess.file_exists(path):
		return ""
	var age := (Time.get_unix_time_from_system() if now < 0 else now) - FileAccess.get_modified_time(path)
	if busy and age < BUSY_AFTER_S:
		return ""
	var mine := "%s.taken%d" % [path, OS.get_process_id()]
	if DirAccess.rename_absolute(path, mine) != OK: # another window was first
		return ""
	var f := FileAccess.open(mine, FileAccess.READ)
	var link := f.get_as_text() if f != null and f.get_length() <= 1024 else ""
	f = null
	DirAccess.remove_absolute(mine)
	return link if age <= EXPIRY_S and valid(link) else ""


## Looks for handed over links while `main` lives; a main hosted by the two-players shell leaves them alone
static func listen(main: Node, dir: String) -> Timer:
	var t := Timer.new()
	t.name = "LinkListener"
	t.wait_time = 0.3
	t.autostart = true
	t.timeout.connect(func():
		if main.seat != 0:
			return
		var link := take(dir, main.core != null)
		if link != "":
			main.get_window().grab_focus()
			main.get_window().request_attention()
			main.play_ctl.open_invite(link))
	main.add_child(t)
	return t
