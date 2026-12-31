# SPDX-License-Identifier: GPL-3.0-or-later

## The invitation to an online room, as a link or a QR: plain functions, no scene (tests/check_invite_link.gd).
##   https://tetherwalk.com/join#v=1&r=CODE&g=<game>&n=<players>[&s=host[:port]]
## Everything follows "#", so no web server receives the room code. APP_PREFIX carries the same payload for the web page to hand
## over to the app. `s` is there only when the relay is not the default one, and it can only mean a TLS relay: it has no scheme.
## Never in a link: a seat secret, a pair key, a player's name. The text is read as hostile (parse).
## A query before "#" (an app that passes the link on may add one) is dropped unread (plain).
## A game on a virtual network has its own link, `v=1&r=CODE&a=host:port[&g=<game>]` (make_far / parse_far): the host's address there
## and the room code, which only that network's members can use. An IPv6 host goes as `a=<address>&p=<port>`: brackets are not link
## characters, and a chat app may cut a link at one.
extends RefCounted

const Portal := preload("res://portal.gd")
const Lang := preload("res://lang.gd")

const VERSION := 1
const MAX_LEN := 213 # qr.gd MAX_BYTES: every link fits its QR
const SITE := "https://tetherwalk.com" # the website's address (web/vite.config.js); invite-link.test.mjs pins them together
const WEB_PREFIX := SITE + "/join#"
const APP_PREFIX := "tetherwalk://join#"


## True for a text that claims to be an invitation (it may still be a broken one)
static func is_invite(text: String) -> bool:
	var t := text.strip_edges()
	return t.begins_with(SITE + "/join") or t.begins_with("tetherwalk:")


## The link of a room, "" when none can be made: info {room, relay (as the settings keep it), game, players}. A relay that is
## neither the default one nor "tls://" cannot be named: a link without it would take the partner to another server.
static func make(info: Dictionary) -> String:
	var relay := str(info.get("relay", "")).strip_edges()
	var out := "%sv=%d&r=%s&g=%s&n=%d" % [WEB_PREFIX, VERSION, str(info.get("room", "")), str(info.get("game", "")), int(info.get("players", 2))]
	if relay != "" and relay != Portal.DEFAULT_SERVER:
		var srv := Portal.parse_server(relay)
		if srv.has("error") or not srv.tls:
			return ""
		out += "&s=%s" % srv.host if srv.port == 443 else "&s=%s:%d" % [srv.host, srv.port]
	if info.get("own", false) == true: # Each player in their own language; an older app leaves the field unread
		out += "&l=1"
	return "" if parse(out).has("error") else out


## The link of a Local game on a virtual network, "" when the address or the code cannot be named
static func make_far(addr: String, room: String, game: String) -> String:
	var a := addr
	if addr.begins_with("["):
		a = addr.get_slice("]", 0).substr(1) + "&p=" + addr.get_slice("]", 1).trim_prefix(":")
	var out := "%sv=%d&r=%s&a=%s" % [WEB_PREFIX, VERSION, room, a]
	if _whole("[a-z0-9][a-z0-9._-]{0,63}", game) and out.length() + game.length() + 3 <= MAX_LEN:
		out += "&g=%s" % game
	return "" if parse_far(out).is_empty() else out


## -> {addr, room}, {} when the text holds no such link. It may come with the words of a message around it.
static func parse_far(text: String) -> Dictionary:
	var found := RegEx.create_from_string("(%s|tetherwalk://join)/?(\\?[^#\\s]*)?#\\S+" % (SITE + "/join").replace(".", "\\.")).search(text)
	if found == null:
		return {}
	var f := _fields(found.get_string().rstrip(".,;:!?)]>\"'»”"))
	var room := str(f.get("r", ""))
	var addr := str(f.get("a", ""))
	var named := _whole("[A-Za-z0-9.-]+(:[0-9]{1,5})?", addr)
	if not named and _whole("[0-9A-Fa-f:]+", addr) and _whole("[0-9]{1,5}", str(f.get("p", ""))):
		addr = "[%s]:%s" % [addr, f.p]
		named = true
	if str(f.get("v", "")) != str(VERSION) or not _whole("[A-Z0-9]{1,8}", room) or not named or Portal.parse_server(addr).has("error"):
		return {}
	return {"addr": addr, "room": room}


# The link without what does not change it (and counts for nothing in its length): the slash of the web page's address (/join/, as a
# link copied from the address bar has it) and a query before "#" ("?fbclid=..."). Any other text is returned as it came
static func _plain(text: String) -> String:
	for prefix: String in [WEB_PREFIX, APP_PREFIX]:
		var head := prefix.trim_suffix("#")
		var hash_at := text.find("#", head.length())
		if text.begins_with(head) and hash_at >= 0 and _whole("/?(\\?\\S*)?", text.substr(head.length(), hash_at - head.length())):
			return prefix + text.substr(hash_at + 1)
	return text


# The "name=value" pairs after the prefix, {} when the text is not a well formed link
static func _fields(text: String) -> Dictionary:
	text = _plain(text)
	if text.length() > MAX_LEN:
		return {}
	var payload := ""
	for prefix: String in [WEB_PREFIX, APP_PREFIX]:
		if text.begins_with(prefix):
			payload = text.substr(prefix.length())
	if payload == "":
		return {}
	var f := {}
	for part in payload.split("&"):
		var kv := part.split("=")
		if kv.size() != 2 or f.has(kv[0]):
			return {}
		f[kv[0]] = kv[1]
	return f


## -> {room, game, players, relay ("" = the default one, else "tls://host[:port]")}, or {error} (a sentence for the player)
static func parse(text: String) -> Dictionary:
	var junk := {"error": Lang.t("That is not a Tetherwalk invitation.") + " " + Lang.t("Ask your friend to send the link again.")}
	var f := _fields(text.strip_edges())
	if f.is_empty():
		return junk
	# the version before anything else: a newer one may carry fields this one does not know
	var v := str(f.get("v", ""))
	if not _whole("[0-9]{1,4}", v):
		return junk
	if int(v) != VERSION:
		return {"error": Lang.t("This invitation needs a newer version of Tetherwalk. Update the app.") + " " + Portal.newest_line()}
	if f.has("a"):
		return {"error": Lang.t("This invitation is for a game on a virtual network. Open Join with a code and paste it there.")}
	# a field this version does not know is left unread (a later optional one must not break an older app); only its name is checked
	for k: String in f:
		if not _whole("[a-z]{1,8}", k):
			return junk
	var room := str(f.get("r", ""))
	var game := str(f.get("g", ""))
	var players := str(f.get("n", ""))
	if not _whole("[A-Z0-9]{1,8}", room) or not _whole("[a-z0-9][a-z0-9._-]{0,63}", game) or not _whole("[23]", players):
		return junk
	var relay := ""
	if f.has("s"):
		var s := str(f.s)
		if not _whole("[A-Za-z0-9.-]+(:[0-9]{1,5})?", s) or Portal.parse_server("tls://" + s).has("error"):
			return junk
		relay = "tls://" + s
	var out := {"room": room, "game": game, "players": int(players), "relay": relay}
	if str(f.get("l", "")) == "1":
		out["own"] = true
	return out


## The first argument of a command line that claims to be an invitation, "" when none does
static func from_args(args: PackedStringArray) -> String:
	for a in args:
		if is_invite(a):
			return a
	return ""


# the whole of `value` matches: "$" alone would let a final line break through
static func _whole(pattern: String, value: String) -> bool:
	var m := RegEx.create_from_string(pattern).search(value)
	return m != null and m.get_string() == value
