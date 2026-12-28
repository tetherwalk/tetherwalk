# SPDX-License-Identifier: GPL-3.0-or-later

extends RefCounted

const AndroidPlugin := preload("res://android_plugin.gd")

const SECTION := "portal"
const KEY_SOURCE := "update_source"
const KEY_URL := "update_url"
const KEY_KEY := "update_key"
const SOURCES := ["off", "local", "github", "supabase"]
const BAKED := "res://update.txt"
const MAX_MANIFEST := 262144
const TIMEOUT_S := 8.0
const STALL_S := 30.0 # a download with nothing new for this long has stopped; there is no limit on its whole length
static var stall_s := STALL_S # the checks shorten it
const PLATFORMS := ["android", "windows"] # those with a file in the manifest (and in the signed bytes)
const NOTICE_ONLY := "linux" # told of a new version and sent to the download page: nothing is downloaded or installed there

# Signed updates: an update is offered only when the manifest carries an Ed25519 signature that verifies
# against this public key (64 hex chars, the release update key; its private seed never enters a repository).
# A missing or bad signature is refused (fail closed). An all-zero key would mean "unsigned": no signature required,
# size and sha256 checks only; tests use it through public_key_override.
const PUBLIC_KEY_HEX := "bd1dce6b7711f7aa61909b73ba0bb22cac389ab6ffe78f4f53958c7344aa4cdc"
const SIGNED_PREFIX := "tetherwalk-manifest-v1"
# Tests set this to a throwaway key; the build never does.
static var public_key_override := ""
static var _warned_unsigned := false

# check states
const NONE := "none"          # the same version or an older one: nothing to say
const DISABLED := "disabled"  # no source set, a dev run, or a platform with no file: nothing to say
const OFFLINE := "offline"    # the source did not answer: nothing to say (a manual check says so)
const BROKEN := "broken"      # it answered something unreadable: nothing to say (a manual check says so)
const NEWER := "newer"


# ---- versions ------------------------------------------------------------------------------------------------------------------------

## "2410" / "2410.1" -> [2410] / [2410, 1]; [] when it is not a dotted run of numbers (an empty or odd version is never "newer")
static func segments(v: Variant) -> Array:
	var s := version_text(v).trim_prefix("v").trim_prefix("V")
	var out := []
	if s == "":
		return out
	for part in s.split("."):
		if not part.is_valid_int() or part.begins_with("-") or part.begins_with("+"):
			return []
		out.append(int(part))
	return out


## -1, 0 or 1; null when either side is not a version
static func compare(a: Variant, b: Variant) -> Variant:
	var x := segments(a)
	var y := segments(b)
	if x.is_empty() or y.is_empty():
		return null
	for i in maxi(x.size(), y.size()):
		var p: int = x[i] if i < x.size() else 0
		var q: int = y[i] if i < y.size() else 0
		if p != q:
			return 1 if p > q else -1
	return 0


static func is_newer(candidate: Variant, current: Variant) -> bool:
	return compare(candidate, current) == 1


# ---- reading what a source answers ---------------------------------------------------------------------------------------------------

static func _bad(why: String) -> Dictionary:
	return {"ok": false, "error": why}


static func is_sha256(s: String) -> bool:
	return s.length() == 64 and s.is_valid_hex_number(false) and s == s.to_lower()


## `base` is the address the document came from (relative file urls are resolved against it). `https_only`: the public adapters refuse a plain
## http file; the local source allows it (a LAN address has no certificate).
static func parse_manifest(text: String, base := "", https_only := false) -> Dictionary:
	if text.length() > MAX_MANIFEST:
		return _bad("too big")
	var data: Variant = JSON.parse_string(text)
	if data is Array and not (data as Array).is_empty():
		data = (data as Array)[0]
	if not (data is Dictionary):
		return _bad("not a manifest")
	return _from_dict(data, base, https_only)


## 2410 (a JSON number reads as the float 2410.0) and "2410" are the same version text
static func version_text(v: Variant) -> String:
	if v is float and float(v) == floorf(float(v)):
		return str(int(v))
	return str(v).strip_edges()


static func _from_dict(data: Dictionary, base: String, https_only: bool) -> Dictionary:
	if not data.has("version") or segments(data.version).is_empty():
		return _bad("no valid version")
	var files_in: Variant = data.get("files", {})
	if not (files_in is Dictionary):
		return _bad("no files")
	var files := {}
	for p in PLATFORMS:
		if not (files_in as Dictionary).has(p):
			continue
		var e: Variant = files_in[p]
		if not (e is Dictionary):
			return _bad("bad file entry for %s" % p)
		var url := resolve_url(str(e.get("url", "")), base)
		var sha := str(e.get("sha256", "")).strip_edges().to_lower()
		if url == "" or not (url.begins_with("https://") or (not https_only and url.begins_with("http://"))):
			return _bad("bad file address for %s" % p)
		if not is_sha256(sha):
			return _bad("no valid sha256 for %s" % p) # a file with no checksum is never offered
		files[p] = {"url": url, "sha256": sha, "size": maxi(0, _whole(e.get("size", 0)))}
	return {"ok": true, "error": "", "version": version_text(data.version), "name": str(data.get("name", "")).left(80),
		"notes": str(data.get("notes", "")).left(600), "files": files}


## An absolute http(s) address stays; a relative one is joined to the folder of `base`; "" when it cannot be made
static func resolve_url(u: String, base: String) -> String:
	u = u.strip_edges()
	if u.begins_with("http://") or u.begins_with("https://"):
		return u
	if u == "" or u.contains("://") or base == "" or u.contains(".."):
		return ""
	var b := base.get_slice("?", 0)
	var root := b.get_base_dir() if b.count("/") > 2 else b
	if u.begins_with("/"):
		var m := RegEx.create_from_string("^(https?://[^/]+)").search(b)
		return m.get_string(1) + u if m != null else ""
	return root.path_join(u)


# ---- the manifest signature ---------------------------------------------------------------------------------------------------------

## The bytes that are signed: one line per fact, the same text tools/sign-manifest.mjs builds. Only the version and each platform's checksum and
## size are in it (the file address is not: a file is accepted only by its checksum, so a redirected address cannot swap the file).
static func signed_message(version: String, files: Dictionary) -> PackedByteArray:
	var t := "%s\nversion=%s\n" % [SIGNED_PREFIX, version]
	for p in PLATFORMS:
		if files.has(p):
			t += "%s=%s:%d\n" % [p, files[p].sha256, int(files[p].size)]
	return t.to_utf8_buffer()


static func active_public_key() -> String:
	return public_key_override if public_key_override != "" else PUBLIC_KEY_HEX


## false only for an all-zero key (no real key): signatures are then not required
static func signing_enforced() -> bool:
	return active_public_key().strip_edges().to_lower() != "0".repeat(64)


## "" when `sig_hex` (128 hex chars) is a valid signature of the parsed manifest under the active public key; else the reason
static func verify_manifest(parsed: Dictionary, sig_hex: String) -> String:
	sig_hex = sig_hex.strip_edges().to_lower()
	if sig_hex == "":
		return "unsigned"
	var key_hex := active_public_key().to_lower()
	if sig_hex.length() != 128 or not sig_hex.is_valid_hex_number(false) or key_hex.length() != 64 or not key_hex.is_valid_hex_number(false):
		return "bad signature"
	if key_hex == "0".repeat(64):
		return "no public key in this build"
	if not ClassDB.class_exists("ManifestSig"):
		return "no signature support in this build"
	var msg := signed_message(str(parsed.version), parsed.files)
	if not ManifestSig.verify(sig_hex.hex_decode(), key_hex.hex_decode(), msg):
		return "bad signature"
	return ""


static func signature_of(text: String, github := false) -> String:
	var data: Variant = JSON.parse_string(text)
	if data is Array and not (data as Array).is_empty():
		data = (data as Array)[0]
	if not (data is Dictionary):
		return ""
	if github: # the line of the same release parse_github reads
		var m := RegEx.create_from_string("(?m)^signature:\\s*([0-9a-fA-F]{128})\\s*$").search(str(github_release(text).get("body", "")))
		return m.get_string(1) if m != null else ""
	return str(data.get("signature", ""))


## {platform, build} of a release asset named as the release script names it ("Tetherwalk-build2410.apk", "Tetherwalk-build2410-windows.zip");
## {} for any other file
static func _github_asset(a: Variant) -> Dictionary:
	if not (a is Dictionary):
		return {}
	var m := RegEx.create_from_string("-build(\\d+)(\\.apk|-windows\\.zip)$").search(str(a.get("name", "")).to_lower())
	if m == null:
		return {}
	return {"platform": "android" if m.get_string(2) == ".apk" else "windows", "build": int(m.get_string(1))}


# What a wrong answer may hold in these places is another type: a value that is not what it should be counts as absent
static func _assets(rel: Dictionary) -> Array:
	var a: Variant = rel.get("assets", [])
	return (a as Array).filter(func(x): return x is Dictionary) if a is Array else []


static func _whole(v: Variant) -> int:
	return int(v) if v is int or v is float or v is String else 0


## The build number a release carries in its file names; 0 when it carries none
static func github_build(rel: Dictionary) -> int:
	var best := 0
	for a in _assets(rel):
		best = maxi(best, int(_github_asset(a).get("build", 0)))
	return best


## The release to judge in what GitHub answered: of a list, the one with the highest build number, drafts left out and pre-releases counted
## (the alpha is published as pre-releases); a single release object is itself. {} when there is none.
static func github_release(text: String) -> Dictionary:
	var data: Variant = JSON.parse_string(text)
	if data is Dictionary:
		return data if is_same(data.get("draft", false), false) else {}
	var best := {}
	if data is Array:
		for rel in data:
			if rel is Dictionary and is_same(rel.get("draft", false), false) and github_build(rel) > github_build(best):
				best = rel
	return best


## GitHub Releases. The version is the build number in the file names, never the tag ("v0.1.0-alpha.1" is for people): it only grows, so a later
## alpha and the final release after it both compare as newer. The checksum is the asset's own `digest` ("sha256:..."); an asset with no digest
## is left out, so it is never offered.
static func parse_github(text: String) -> Dictionary:
	var rel := github_release(text)
	var build := github_build(rel)
	if build <= 0:
		return _bad("no release")
	var files := {}
	for a in _assets(rel):
		var info := _github_asset(a)
		if info.get("build", 0) == build and str(a.get("digest", "")).begins_with("sha256:"):
			files[info.platform] = {"url": str(a.get("browser_download_url", "")), "sha256": str(a.get("digest", "")).trim_prefix("sha256:"), "size": _whole(a.get("size", 0))}
	return _from_dict({"version": build, "name": str(rel.get("name", "")), "notes": release_summary(str(rel.get("body", ""))), "files": files}, "", true)


## What the update question shows of a release's text: the summary release.sh puts before the first "---" line, without its Markdown marks.
## A release with no such line has only install steps there, which nobody needs here: nothing is shown.
static func release_summary(body: String) -> String:
	var lines := body.replace("\r\n", "\n").split("\n")
	var end := lines.find("---")
	if end < 0:
		return ""
	return "\n".join(lines.slice(0, end)).replace("**", "").replace("`", "").strip_edges()


# ---- which source ----------------------------------------------------------------------------------------------------------------------

## {source, url, key}: the cfg wins, then the build's own update.txt ("source url" on one line), else off
static func settings(cfg: ConfigFile, baked_file := BAKED) -> Dictionary:
	var src := str(cfg.get_value(SECTION, KEY_SOURCE, "")).strip_edges().to_lower()
	var url := str(cfg.get_value(SECTION, KEY_URL, "")).strip_edges()
	if src == "" and FileAccess.file_exists(baked_file):
		var parts := FileAccess.get_file_as_string(baked_file).strip_edges().split(" ", false)
		if parts.size() >= 2:
			src = parts[0].to_lower()
			url = parts[1] if url == "" else url
	if not (src in SOURCES) or src == "off" or url == "":
		return {"source": "off", "url": "", "key": ""}
	return {"source": src, "url": url, "key": str(cfg.get_value(SECTION, KEY_KEY, "")).strip_edges()}


## The address to GET and the headers to send for a source; "" when the setting cannot name one
static func request_for(s: Dictionary) -> Dictionary:
	var url: String = s.get("url", "")
	match s.get("source", "off"):
		"local":
			if url.begins_with("http://") or url.begins_with("https://"):
				return {"url": url, "headers": []}
		"github":
			if RegEx.create_from_string("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$").search(url) != null:
				# not releases/latest, which skips pre-releases; five entries stay well under MAX_MANIFEST
				return {"url": "https://api.github.com/repos/%s/releases?per_page=5" % url,"headers": ["Accept: application/vnd.github+json", "User-Agent: Tetherwalk"]}
		"supabase":
			if url.begins_with("https://") and str(s.get("key", "")) != "":
				var k: String = s.key
				return {"url": url.rstrip("/") + "/rest/v1/app_releases?select=version,name,notes,files,signature&order=version.desc&limit=1",
					"headers": ["apikey: " + k, "Authorization: Bearer " + k]}
	return {"url": "", "headers": []}


static func platform_id() -> String:
	if OS.has_feature("android"):
		return "android"
	if OS.has_feature("windows"):
		return "windows"
	if OS.has_feature("linux"):
		return NOTICE_ONLY
	return ""


## Pure decision. `answer` is {ok, ...manifest} or {unreachable: true}. Returns {state, version, name, notes, file}.
static func decide(answer: Dictionary, current_build: int, platform: String) -> Dictionary:
	if current_build <= 0 or platform == "":
		return {"state": DISABLED}
	if answer.get("unreachable", false):
		return {"state": OFFLINE}
	if not answer.get("ok", false):
		return {"state": BROKEN, "error": answer.get("error", "")}
	if not is_newer(answer.version, current_build):
		return {"state": NONE, "version": answer.version}
	var told := {"state": NEWER, "version": answer.version, "name": answer.name, "notes": answer.notes}
	if platform == NOTICE_ONLY:
		return told # no file of its own is needed: the card only links the download page
	if not (answer.files as Dictionary).has(platform):
		return {"state": DISABLED, "version": answer.version}
	told["file"] = answer.files[platform]
	return told


# ---- network ---------------------------------------------------------------------------------------------------------------------------

## GET a small text. {"ok": bool, "code": int, "body": String}; ok only for a 2xx. Awaits, so call it with `await`.
static func fetch_text(tree: SceneTree, url: String, headers: Array) -> Dictionary:
	if not tree.root.is_node_ready(): # the check of a launch starts inside main.gd's _ready: the root takes no child until its own children are up
		await tree.process_frame
	var req := HTTPRequest.new()
	req.timeout = TIMEOUT_S
	req.body_size_limit = MAX_MANIFEST
	req.max_redirects = 4
	tree.root.add_child(req)
	if req.request(url, PackedStringArray(headers)) != OK:
		req.queue_free()
		return {"ok": false, "code": 0, "body": ""}
	var r: Array = await req.request_completed
	req.queue_free()
	var code := int(r[1])
	return {"ok": int(r[0]) == HTTPRequest.RESULT_SUCCESS and code >= 200 and code < 300, "code": code, "body": (r[3] as PackedByteArray).get_string_from_utf8()}


## The whole check against the configured source: {state, ...}. Never throws, never asks the player anything.
static func check(tree: SceneTree, cfg: ConfigFile, current_build: int, platform: String) -> Dictionary:
	var s := settings(cfg)
	if s.source == "off":
		return {"state": DISABLED}
	var req := request_for(s)
	if req.url == "":
		return {"state": DISABLED}
	var got := await fetch_text(tree, req.url, req.headers)
	if not got.ok:
		return decide({"unreachable": true}, current_build, platform)
	var https_only: bool = s.source != "local"
	var parsed := parse_github(got.body) if s.source == "github" else parse_manifest(got.body, req.url, https_only)
	if parsed.get("ok", false) and not signing_enforced():
		if not _warned_unsigned:
			_warned_unsigned = true
			print("update_check: no release public key in this build, updates are unsigned (size and sha256 checks only)")
	elif parsed.get("ok", false):
		var why := verify_manifest(parsed, signature_of(got.body, s.source == "github"))
		if why != "":
			return {"state": BROKEN, "error": "manifest not trusted: " + why}
	return decide(parsed, current_build, platform)


# ---- the file ---------------------------------------------------------------------------------------------------------------------------

## The folder the downloads go to (user://update/)
static func dir() -> String:
	return "user://update"


## "" when the file at `path` is exactly what the manifest promised, else "missing", "size" or "bad_sha"
static func verify(path: String, sha256: String, size := 0) -> String:
	if not FileAccess.file_exists(path):
		return "missing"
	if size > 0:
		var f := FileAccess.open(path, FileAccess.READ)
		var n := f.get_length() if f != null else -1
		if n != size:
			return "size"
	if FileAccess.get_sha256(path).to_lower() != sha256.to_lower():
		return "bad_sha"
	return ""


## Downloads `file` ({url, sha256, size}) to dir/<name> and checks it. {"ok", "path", "error": "" | "download" | "missing" | "size" | "bad_sha"}.
## A file that fails the check is deleted: nothing unverified stays on disk. One already here that passes it is not downloaded again. Awaits.
## `on_progress(received, total)` is called as bytes arrive (total 0 when nobody says it).
static func download(tree: SceneTree, file: Dictionary, name: String, cancel_holder: Dictionary = {}, on_progress := Callable()) -> Dictionary:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir()))
	var path := dir().path_join(name.get_file())
	if verify(path, str(file.sha256), int(file.get("size", 0))) == "":
		return {"ok": true, "path": path, "error": ""} # downloaded before and never installed: Android may close the app when the player allows installs
	var tmp := path + ".part"
	var req := HTTPRequest.new()
	req.max_redirects = 6
	req.download_file = tmp
	tree.root.add_child(req)
	cancel_holder["request"] = req
	if req.request(str(file.url)) != OK:
		req.queue_free()
		return {"ok": false, "path": "", "error": "download"}
	var r: Array = await _await_unless_stalled(tree, req, int(file.get("size", 0)), on_progress)
	cancel_holder.erase("request")
	req.queue_free()
	if int(r[0]) != HTTPRequest.RESULT_SUCCESS or int(r[1]) < 200 or int(r[1]) >= 300:
		DirAccess.remove_absolute(tmp)
		return {"ok": false, "path": "", "error": "download"}
	var why := verify(tmp, str(file.sha256), int(file.get("size", 0)))
	if why != "":
		DirAccess.remove_absolute(tmp)
		return {"ok": false, "path": "", "error": why}
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	DirAccess.rename_absolute(tmp, path)
	return {"ok": true, "path": path, "error": ""}


## [result, code] of a running download; a stall ends it. The request also completes when the dialog's Cancel emits the signal.
static func _await_unless_stalled(tree: SceneTree, req: HTTPRequest, size: int, on_progress: Callable) -> Array:
	var done := []
	req.request_completed.connect(func(result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray): done.assign([result, code]))
	var got := -1
	var since := Time.get_ticks_msec()
	while done.is_empty():
		await tree.process_frame
		var n := req.get_downloaded_bytes()
		if n != got:
			got = n
			since = Time.get_ticks_msec()
			if on_progress.is_valid():
				on_progress.call(n, size if size > 0 else maxi(0, req.get_body_size()))
		elif done.is_empty() and Time.get_ticks_msec() - since > stall_s * 1000.0:
			req.cancel_request()
			return [HTTPRequest.RESULT_TIMEOUT, 0]
	return done


# ---- hand-offs ---------------------------------------------------------------------------------------------------------------------------

## Android: hands the verified APK to the system installer through the LocalHotspot plugin's install_apk. "" = the installer (or the
## "allow installs from this app" settings page) is on its way; else a code: "no_plugin", "need_permission", "missing", "no_activity", "old_android", "other|..."
static func install_android(path: String, plugin: Object = null) -> String:
	var p: Object = plugin
	if p == null and Engine.has_singleton("LocalHotspot"):
		p = Engine.get_singleton("LocalHotspot")
	if not AndroidPlugin.has(p, "install_apk"):
		return "no_plugin"
	return str(p.call("install_apk", ProjectSettings.globalize_path(path)))


## A zip entry that stays inside the folder it is extracted to
static func safe_entry(p: String) -> bool:
	return p != "" and not p.begins_with("/") and not p.contains("..") and not p.contains("\\") and not p.contains(":")


## The entries of a Windows zip with the one top-level folder removed when every entry sits in it ("Tetherwalk/x.exe" -> "x.exe")
static func flatten(entries: Array) -> Dictionary:
	var files := entries.filter(func(e): return not str(e).ends_with("/"))
	var prefix := ""
	if not files.is_empty():
		var first := str(files[0]).get_slice("/", 0)
		var all_in := str(files[0]).contains("/")
		for e in files:
			if not str(e).begins_with(first + "/"):
				all_in = false
		if all_in:
			prefix = first + "/"
	var out := {}
	for e in files:
		out[str(e)] = str(e).trim_prefix(prefix)
	return out


## Windows: extracts the verified zip into dir/staged (nothing of the running app is touched yet). {"ok", "count", "error"}
static func stage_windows(zip_path: String) -> Dictionary:
	var z := ZIPReader.new()
	if z.open(zip_path) != OK:
		return {"ok": false, "count": 0, "error": "unreadable"}
	var map := flatten(Array(z.get_files()))
	var root := ProjectSettings.globalize_path(dir()).path_join("staged")
	_wipe(root)
	DirAccess.make_dir_recursive_absolute(root)
	var n := 0
	for entry in map:
		var rel: String = map[entry]
		if not safe_entry(rel):
			z.close()
			return {"ok": false, "count": 0, "error": "unsafe entry"}
		var to := root.path_join(rel)
		DirAccess.make_dir_recursive_absolute(to.get_base_dir())
		if preload("res://portal.gd").write_whole(to, z.read_file(entry)) != OK: # a cut file would replace a good one of the app
			z.close()
			return {"ok": false, "count": 0, "error": "cannot write"}
		n += 1
	z.close()
	if n == 0 or not FileAccess.file_exists(root.path_join(exe_name())):
		return {"ok": false, "count": n, "error": "no executable in the zip"}
	return {"ok": true, "count": n, "error": ""}


static func exe_name() -> String:
	return OS.get_executable_path().get_file() if OS.has_feature("windows") else "Tetherwalk.exe"


static func _wipe(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	for sub in d.get_directories():
		_wipe(path.path_join(sub))
		DirAccess.remove_absolute(path.path_join(sub))
	for f in d.get_files():
		DirAccess.remove_absolute(path.path_join(f))


## The PowerShell that swaps the staged files in once the app has exited, then starts the app again, copied or not: a
## copy that failed must not leave the player without the app. Pure text (tests read it; no PowerShell runs it on Linux).
static func windows_script(pid: int, staged: String, install_dir: String, exe: String) -> String:
	var q := func(s: String) -> String: return "'" + s.replace("'", "''") + "'"
	return "\n".join([
		"# Written by Tetherwalk's updater: waits for the app to exit, copies the staged update over it, starts it again.",
		"$ErrorActionPreference = 'Stop'",
		"try { Wait-Process -Id %d -Timeout 60 -ErrorAction SilentlyContinue } catch {}" % pid,
		"Start-Sleep -Milliseconds 500",
		"$done = $false",
		"for ($i = 0; ($i -lt 20) -and (-not $done); $i++) {", # a file still in use (another window closing, an antivirus): again, for 30 s
		"  try { Copy-Item -Path (Join-Path %s '*') -Destination %s -Recurse -Force; $done = $true }" % [q.call(staged), q.call(install_dir)],
		"  catch { Start-Sleep -Milliseconds 1500 }",
		"}",
		"if ($done) { Remove-Item -Path %s -Recurse -Force -ErrorAction SilentlyContinue }" % q.call(staged),
		"Start-Process -FilePath (Join-Path %s %s)" % [q.call(install_dir), q.call(exe)],
		""])


## Windows: writes the script and starts it hidden. The caller quits the app right after. "" or a reason.
static func apply_windows() -> String:
	var base := ProjectSettings.globalize_path(dir())
	var staged := base.path_join("staged")
	if not FileAccess.file_exists(staged.path_join(exe_name())):
		return "nothing staged"
	var script := base.path_join("apply-update.ps1")
	var text := windows_script(OS.get_process_id(), staged, OS.get_executable_path().get_base_dir(), exe_name())
	if preload("res://portal.gd").write_whole(script, text.to_utf8_buffer()) != OK:
		return "cannot write the script"
	var pid := OS.create_process("powershell.exe", ["-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File", script])
	return "" if pid > 0 else "cannot start the script"
