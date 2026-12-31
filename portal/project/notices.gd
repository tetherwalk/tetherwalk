# SPDX-License-Identifier: GPL-3.0-or-later

## Every message of the portal that asks the player something or says that something failed, as a choice dialog
## One place holds the words: spec(id, payload) gives title, body and the buttons;
## open shows it as a UI.choice named after its dialog id, each button wired to the handler the screen passes under its key.
## The plugin's and the client's reasons arrive as codes (hotspot_code, join_code, from_event) and are worded here, in the
## player's language; the raw text goes only to the crash log and to the dialog's "Copy the details".
extends RefCounted

const FailSteps := preload("res://fail_steps.gd")
const CodeCover := preload("res://code_cover.gd")
const UI := preload("res://ui.gd")
const Lang := preload("res://lang.gd")
const Portal := preload("res://portal.gd")
const Catalog := preload("res://achievements_catalog.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const RomHacks := preload("res://rom_hacks.gd")
const HackLibrary := preload("res://hack_library.gd")
const BetaScope := preload("res://beta_scope.gd")

# News of the connection: a second one of the same kind takes the place of the first
const REPLACED := ["D13", "D14", "D15", "D16", "D17", "D54"]

# The codes LocalHotspot.java sends (portal/android/local_hotspot); anything else counts as "other".
const REASONS := ["no_activity", "permission", "incompatible", "timeout", "declined", "no_host", "lost", "cancelled", "other"]
# The dialogs by id, for the checks
const IDS := ["N1", "N2", "N3", "D1", "D2", "D3", "D4", "D5", "D6", "D7", "D8", "D9", "D10", "D11", "D12", "D13", "D14", "D15", "D16", "D17", "D18", "D19", "D20",
	"D21", "D22", "D23", "D24", "D25", "D26", "D27", "D28", "D29", "D30", "D31", "D32", "D33", "D34", "D35", "D36", "D37", "D38", "D39", "D40", "D41", "D42", "D43", "D45", "D46", "D47", "D48", "D49", "D50", "D51", "D52", "D53", "D54", "D55", "D56", "D57", "D58"]


## "Is this <name>?", in the dialog and in the Menu's requests
static func who_title(who: String, back := false) -> String:
	if back:
		return Lang.t("Go back to the older saves with %s?") % who if who != "" else Lang.t("Go back to your older saves together?")
	return Lang.t("Is this %s?") % who if who != "" else Lang.t("Is this the partner you have saves with?")


## back: the question is about going back to the saves of before; risk: this device has the proof of the saves, and the other could not
## show it (docs/protocol.md "Pair proof", "The way back")
static func who_body(risk := false, back := false) -> String:
	var said := back_body() if back else Lang.t("The app could not check who this is. That can happen after an update. If this is the partner you share these saves with, press Yes and you both go on with them. Nothing is saved together until you answer.")
	if not risk:
		return said
	var careful := Lang.t("Careful: the other device could not show the proof of these saves. It may be an old copy of your partner's device, or somebody else. Say yes only after you have checked with your partner by voice or chat.")
	return careful + "\n\n" + said if back else careful


static func back_body() -> String:
	return Lang.t("If everybody says yes, all games load the newest of those saves. The game you play now is saved first, and you can come back to it.")


## Its answers: [yes, no]
static func who_answers(back := false) -> Array:
	return [Lang.t("Yes, go back"), Lang.t("No, stay here")] if back else [Lang.t("Yes, it is them"), Lang.t("No, somebody else")]


static func _a(key: String, text: String, kind := "", cancel := false) -> Dictionary:
	return {"key": key, "text": text, "kind": kind, "cancel": cancel}


# ---- the emulator library that did not load ------------------------------------------------------------------------------

# The names the desktop builds ship beside the program (mgba.gdextension). Android keeps its library inside the APK.
const CORE_FILES := {"Windows": ["libmgba_godot.windows.template_release.x86_64.dll"],
	"Linux": ["libmgba_godot.linux.template_release.x86_64.so", "libmgba_godot.linux.template_release.arm64.so"]}


## Why the emulator is not there, from what `dir` (the program's folder) holds: "missing" (the library is not beside the program),
## "blocked" (it is there and the system did not load it) or "other" (a system where there is no file to look for).
static func core_fault(dir: String, os_name: String) -> String:
	if not CORE_FILES.has(os_name):
		return "other"
	for f: String in CORE_FILES[os_name]:
		if FileAccess.file_exists(dir.path_join(f)):
			return "blocked"
	return "missing"


static func core_steps(dir: String, os_name: String) -> Array:
	match [os_name, core_fault(dir, os_name)]:
		["Windows", "missing"]:
			return [Lang.t("A part of the app is not beside the program. Close the app, unzip the whole folder and open Tetherwalk.exe inside it."),
				Lang.t("Still not there? A security program may have taken it: look in Windows Security, under Protection history."),
				Lang.t("Download the zip again from the Releases page and unzip it to a new folder. Your saved games stay.")]
		["Windows", "blocked"]:
			return [Lang.t("A part of the app is there, but Windows did not load it. Download the zip again and unzip the whole folder."),
				Lang.t("Windows may have blocked it: this version is not signed, and Smart App Control cannot let one program through. Do not turn off any protection."),
				Lang.t("If it goes on, play on another PC, on Linux or on Android, and report it on the project's GitHub page.")]
		["Linux", "missing"]:
			return [Lang.t("A part of the app is not beside the program. Close the app and unpack the whole archive with tar -xzf."),
				Lang.t("Keep its files together and open Tetherwalk.sh inside that folder.")]
		["Linux", "blocked"]:
			return [Lang.t("A part of the app is there, but this computer did not load it. It needs a 64-bit Linux with glibc 2.31 or newer."),
				Lang.t("Download the archive again from the Releases page and unpack the whole folder.")]
	return []


# ---- the plugin's reasons -----------------------------------------------------------------------------------------------

## "code" or "code|raw text" (the plugin's signal argument) -> the code, "other" when it is not one the contract knows
static func reason_code(signal_text: String) -> String:
	var code := signal_text.get_slice("|", 0).strip_edges()
	return code if REASONS.has(code) else "other"


## The raw text after the "|" (what Android said), for the crash log and "Copy the details"
static func reason_raw(signal_text: String) -> String:
	return signal_text.get_slice("|", 1) if signal_text.contains("|") else ""


## The sentence under a hotspot dialog for a reason code
static func hotspot_body(code: String) -> String:
	match code:
		"permission":
			return Lang.t("Allow the location (nearby devices) permission: Android needs it to open a local Wi-Fi.")
		"incompatible":
			return Lang.t("Turn off the phone's hotspot or tethering first.")
		"no_activity":
			return Lang.t("The app was not in front. Open it and try again.")
	return Lang.t("Android did not say why. Turning Wi-Fi off and on usually helps.")


## The dialog for what the bridge to a tls:// server ran into (online_bridge.gd reasons); {} for an ordinary end of a connection
static func bridge_notice(reason: String) -> Dictionary:
	match reason:
		"tls_failed":
			return {"id": "D54", "p": {"why": "tls"}}
		"dns_failed":
			return {"id": "D13", "p": {"online": true, "why": "dns"}}
		"connect_failed", "connect_timeout", "tls_timeout":
			return {"id": "D13", "p": {"online": true, "why": "no_answer"}}
	return {}


## The sentence under a join dialog for a reason code
static func join_body(code: String) -> String:
	match code:
		"declined":
			return Lang.t("Accept Android's prompt to join it.")
		"timeout", "no_host", "lost":
			return Lang.t("Stay close to the other phone and check that it still shows the code.")
		"no_activity":
			return Lang.t("The app was not in front. Open it and try again.")
	return Lang.t("Android did not say why. Turning Wi-Fi off and on usually helps.")


# ---- the server's refusals ----------------------------------------------------------------------------------------------

## One line for a refusal of the server that has no dialog of its own, with what to do next (lua/lib/coop/messages.lua: which of
## them the client retries by itself).
static func refusal_text(reason: String) -> String:
	match reason:
		"too_many_attempts":
			return Lang.t("Too many wrong room codes. Wait a few minutes and try again.")
		"too_many_connections":
			return Lang.t("Too many connections from your network. Close other games and wait a moment.")
		"too_many_rooms":
			return Lang.t("Too many rooms from your network. Join one or wait a few minutes.")
		"queue_full":
			return Lang.t("Too much was waiting for your partner. Join the room again.")
		"room_idle":
			return Lang.t("Nobody played for a long time. Come back: your room is waiting.")
		"rate_limited":
			return Lang.t("Too many messages at once. It will reconnect by itself.")
	return Lang.t("The server did not accept the connection. Try again in a moment.")


# ---- the client's events ------------------------------------------------------------------------------------------------

## What a parsed event (Portal.parse_event) becomes: {id, p} for a dialog (p is its payload), {note} for a one-line notice, {} for none.
static func from_event(ev: Dictionary) -> Dictionary:
	match str(ev.get("code", "")):
		"no_room":
			return {"id": "D14", "p": {"room": str(ev.get("room", ""))}}
		"room_full":
			return {"id": "D15", "p": {"room": str(ev.get("room", ""))}}
		"server_full":
			return {"id": "D16", "p": {}}
		"server_refused":
			var reason := str(ev.get("reason", ""))
			if reason == "update_required" or reason == "maintenance":
				return {"id": "D54", "p": {"why": reason}}
			return {"note": refusal_text(reason)}
		"lost_server":
			return {"id": "D17", "p": {}}
		"peer_busy":
			return {"id": "D18", "p": {"slot": int(ev.get("slot", 0))}}
		"load_failed":
			return {"id": "D19", "p": {"why": str(ev.get("why", "")), "save": str(ev.get("id", ""))}}
		"lost_no_save":
			return {"id": "D20", "p": {"fail": ev.get("fail", false) == true}}
		"saves_differ":
			return {"id": "D21", "p": {"mine": int(ev.get("mine", 0)), "theirs": int(ev.get("theirs", 0))}}
		"load_asked":
			return {"id": "D22", "p": {"who": str(ev.get("who", "")), "label": str(ev.get("label", ""))}}
		"who_asked":
			return {"id": "D57", "p": {"who": str(ev.get("who", "")), "risk": ev.get("risk", false) == true, "back": ev.get("back", false) == true}}
		"not_possible":
			return {"note": not_possible(str(ev.get("op", "")), str(ev.get("why", "")))}
		"achievement": # An unlock (achievements_store.gd), told in the one-line notice that goes with the others
			return {"note": achievement_text(str(ev.get("id", "")), ev.get("assisted", false) == true)}
		"refused":
			var said := refused_text(str(ev.get("why", "")), str(ev.get("name", Lang.t("that setting"))))
			return {"note": said} if said != "" else {}
	return {}


## "Achievement unlocked: <title>", with "(Assisted)" after it where the cheat mode was on
static func achievement_text(id: String, assisted: bool) -> String:
	var said := Lang.t("Achievement unlocked: %s") % Catalog.title(id)
	return said + " (" + Lang.t("Assisted") + ")" if assisted else said


## The sentence for a refused setting change, from the client's code ("" for a code this build does not know)
static func refused_text(code: String, name: String) -> String:
	match code:
		"host_only":
			return Lang.t("Only the host can change %s.") % name
		"rnd_fixed":
			return Lang.t("The randomizer options are closed once the game has started.")
		"reunite_first":
			return Lang.t("Your stories are different. Talk to your partner in the game and pick Reunite, then choose Together.")
		"new_partner":
			return Lang.t("Screen sharing is off. Turn it on while your partner is in your game: it only stays on for the partner you turned it on for.")
	return ""


static func not_possible(op: String, why: String) -> String:
	match why: # why a joint save did not happen (lua/lib/coop/save.lua)
		"partner_busy":
			return Lang.t("Your partner is busy, so nothing was saved.")
		"no_answer":
			return Lang.t("Your partner's game did not answer, so nothing was saved.")
		"lost":
			return Lang.t("The connection with your partner was lost, so nothing was saved.")
	if why == "no_save" or why == "":
		return Lang.t("There is nothing to load yet.") if op == "load" else Lang.t("There is nothing to save yet.")
	return Lang.t("That is not possible right now.")


# ---- the dialogs --------------------------------------------------------------------------------------------------------

## { title, body, actions: [{key, text, kind, cancel}] } of a dialog. Payload keys, per dialog, are named where they are read.
static func spec(id: String, p := {}) -> Dictionary:
	var t := ""
	var b := ""
	var steps: Array = []
	var acts: Array = []
	match id:
		"N1":
			t = Lang.t("That hack is not supported")
			b = str(p.get("text", Lang.t("The app plays only the hacks it lists. Choose another patch.")))
			acts = [_a("other", Lang.t("Choose another patch..."), "primary"), _a("cancel", Lang.t("Cancel"), "", true)]
		"N2":
			t = Lang.t("This app cannot run the game")
			steps = core_steps(str(p.get("dir", OS.get_executable_path().get_base_dir())), str(p.get("os", OS.get_name())))
			b = "\n".join(PackedStringArray(steps)) if not steps.is_empty() else Lang.t("A part of the app is missing or broken. Install the app over this one, without removing it first, so your saved games stay.")
			acts = [_a("ok", Lang.t("OK"), "primary", true)]
		"N3":
			t = Lang.t("The server address is not valid")
			b = str(p.get("text", ""))
			acts = [_a("settings", Lang.t("Open Settings"), "primary"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D56": # A join that could not be made (join_game.gd join): p.text says why
			t = Lang.t("Could not join the game")
			b = str(p.get("text", ""))
			acts = [_a("ok", Lang.t("OK"), "primary", true)]
		"D1":
			t = Lang.t("Add your ROM first")
			b = Lang.t("You need your own dump of the cartridge. The app keeps a private copy and never changes it.")
			acts = [_a("add", Lang.t("Add a ROM..."), "primary"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D2":
			t = Lang.t("The game could not start")
			b = Lang.t("The emulator could not open this ROM. It may be damaged: add it again from your dump.")
			acts = [_a("again", Lang.t("Add the ROM again..."), "primary"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D3":
			t = Lang.t("Another app is in the way")
			b = Lang.t("Tetherwalk may already be open. Close the other copy, or restart this device, then try again.")
			acts = [_a("retry", Lang.t("Try again"), "primary"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D4":
			t = Lang.t("That file is not a ROM this app plays")
			b = Lang.t("It needs Pokémon Emerald, FireRed or LeafGreen, from your own cartridge.")
			if str(p.get("why", "")) != "": # what the file is and what to do (file_guess.gd)
				b = str(p.why)
			acts = [_a("other", Lang.t("Choose another file..."), "primary"), _a("list", Lang.t("See the supported dumps")), _a("cancel", Lang.t("Cancel"), "", true)]
		"D5":
			t = Lang.t("That file could not be read")
			b = Lang.t("It may still be downloading, or be on a card that was removed.") + " " + Lang.t("Copy it to this device, then choose it again.")
			acts = [_a("other", Lang.t("Choose another file..."), "primary"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D6":
			t = Lang.t("There is no room to keep it")
			b = Lang.t("The device may be out of space. Free some space and try again.")
			acts = [_a("retry", Lang.t("Try again"), "primary"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D7":
			t = Lang.t("That file is not a ROM hack patch")
			b = Lang.t("The app takes IPS, UPS and BPS patches.") + " " + Lang.t("Choose the hack's own patch file; one that did not finish downloading is refused too.")
			if str(p.get("why", "")) != "": # a zip without one (file_guess.gd)
				b = str(p.why)
			acts = [_a("other", Lang.t("Choose another file..."), "primary"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D8":
			t = Lang.t("Add the original ROM first")
			b = Lang.t("A patch changes a ROM you already added. Add the original, then the patch.")
			acts = [_a("add", Lang.t("Add a ROM..."), "primary"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D9":
			t = Lang.t("This patch is for another ROM")
			if p.has("needs"):
				b = Lang.t("It needs %s, which is not in the app.") % str(p.needs)
			else: # the patch does not say which one: name the original of every hack the app plays
				var lines := PackedStringArray([Lang.t("It was not made for any ROM you added.")])
				for h in RomHacks.HACKS:
					if h.get("playable", true) and BetaScope.hack_offered(h):
						lines.append(Lang.t("%s needs %s.") % [h.name, HackLibrary.label_of(h.base)])
				b = " ".join(lines)
			acts = [_a("add", Lang.t("Add that ROM..."), "primary"), _a("other", Lang.t("Choose another patch...")), _a("cancel", Lang.t("Cancel"), "", true)]
			if str(p.get("why", "")) != "": # every original is in the app already (hack_library.gd)
				b = str(p.why)
				acts = [_a("other", Lang.t("Choose another patch..."), "primary"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D10":
			t = Lang.t("This hack's original ROM is gone")
			b = Lang.t("Add %s again to play it.") % str(p.get("base", Lang.t("the original ROM")))
			acts = [_a("add", Lang.t("Add a ROM..."), "primary"), _a("delete", Lang.t("Delete the hack")), _a("cancel", Lang.t("Cancel"), "", true)]
		"D11":
			t = Lang.t("This hack's patch file is gone")
			b = Lang.t("Add the patch again to play it.")
			acts = [_a("add", Lang.t("Add the patch..."), "primary"), _a("delete", Lang.t("Delete the hack")), _a("cancel", Lang.t("Cancel"), "", true)]
		"D12":
			t = Lang.t("Delete %s from this app?") % str(p.get("name", ""))
			b = Lang.t("The app's copy and its cover are removed; your save stays. To play it again, add the ROM file again.")
			if p.get("hack", false):
				b = Lang.t("The app's copy of the patch and its cover are removed; your save stays. To play it again, add the patch again.")
			acts = [_a("delete", Lang.t("Delete"), "danger"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D13":
			if str(p.get("why", "")) == "offline":
				t = Lang.t("No network")
				b = Lang.t("This device is not connected to a network. Connect to Wi-Fi or mobile data and try again.")
			elif p.get("online", false): # a server on the internet, not the partner's device
				t = Lang.t("Could not reach the server")
				match str(p.get("why", "")):
					"no_server":
						t = Lang.t("No game server set")
						b = Lang.t("Games over the internet meet on a game server. Write its address in Settings > Network, or play a Local game without internet.")
					"dns":
						b = Lang.t("The server's name was not found. Check the server address and your internet connection.")
					"no_answer":
						b = Lang.t("The server does not answer. Check your internet connection and try again in a few minutes.")
					_:
						b = Lang.t("Check your internet connection and try again in a few minutes.")
			else:
				t = Lang.t("Could not reach the other device")
				b = Lang.t("%s did not answer. Check that it is hosting and that both are on the same network.") % str(p.get("where", ""))
			acts = [_a("retry", Lang.t("Try again"), "primary"), _a("change", Lang.t("Change the address")), _a("cancel", Lang.t("Cancel"), "", true)]
		"D14":
			t = Lang.t("There is no room %s") % CodeCover.plain(p.get("room", ""))
			b = Lang.t("The code may be mistyped, or the room was closed.")
			acts = [_a("retype", Lang.t("Type the code again"), "primary"), _a("create", Lang.t("Create a room")), _a("cancel", Lang.t("Cancel"), "", true)]
		"D15":
			t = Lang.t("Room %s is full") % CodeCover.plain(p.get("room", ""))
			b = Lang.t("Ask your partner for the right code, or create your own room.")
			acts = [_a("create", Lang.t("Create a room"), "primary"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D16":
			t = Lang.t("The server is full right now")
			b = Lang.t("The app tries again by itself. You can also play a Local game without internet.")
			acts = [_a("retry", Lang.t("Try again"), "primary"), _a("local", Lang.t("Local game")), _a("cancel", Lang.t("Cancel"), "", true)]
		"D17":
			t = Lang.t("Lost the connection to the server")
			b = Lang.t("The app keeps trying; you can also go back to the menu.") + " " + Lang.t("What you have not saved in the game (START > SAVE) may be lost.")
			if p.get("local", false): # a Local game has no server: what dropped is the partner
				t = Lang.t("Lost the connection to your partner")
				b = Lang.t("A short network cut mends itself. If your partner closed the app, quit to the menu; then you both choose Continue and go back to your last save together.")
			acts = [_a("wait", Lang.t("Keep trying"), "primary", true), _a("quit", Lang.t("Quit to menu"))]
			if p.get("report", false): # a game is running: the report holds its picture and these words
				acts.insert(1, _a("report", Lang.t("Report a problem")))
		"D18":
			t = Lang.t("Nothing was saved")
			b = Lang.t("Your partner's game was busy (a battle or a menu).")
			acts = [_a("retry", Lang.t("Try again"), "primary"), _a("cancel", Lang.t("Not now"), "", true)]
		"D19":
			t = Lang.t("That save was not loaded")
			var why := Lang.t("The save could not be read")
			if str(p.get("why", "")) == "peer_failed":
				why = Lang.t("Your partner's game could not load it")
			elif str(p.get("why", "")) == "no_answer":
				why = Lang.t("Your partner's game did not answer")
			b = Lang.t("%s. Both games stay as they were.") % why
			acts = [_a("retry", Lang.t("Try again"), "primary"), _a("saves", Lang.t("Choose another save")), _a("cancel", Lang.t("Cancel"), "", true)]
		"D20":
			t = Lang.t("There is no shared save to go back to")
			b = Lang.t("You can go on from here, or load another save.")
			acts = [_a("go", Lang.t("Go on"), "primary", true), _a("saves", Lang.t("Saves"))]
		"D21":
			t = Lang.t("Your shared saves do not match")
			b = Lang.t("Yours is number %d, your partner's %d. The host's save is the one both games use.") % [int(p.get("mine", 0)), int(p.get("theirs", 0))]
			acts = [_a("saves", Lang.t("Saves"), "primary"), _a("ok", Lang.t("OK"), "", true)]
		"D22":
			t = Lang.t("%s wants to go back to a save") % str(p.get("who", ""))
			b = Lang.t("If you load %s, both games, yours too, go back to that point. What you did after it is undone.") % str(p.get("label", ""))
			acts = [_a("load", Lang.t("Load it"), "primary"), _a("cancel", Lang.t("Not now"), "", true)]
		"D57": # the partner could not show to be the one of these saves (docs/protocol.md "Pair proof"): only the player knows
			var back: bool = p.get("back", false) == true
			t = who_title(str(p.get("who", "")), back)
			b = who_body(p.get("risk", false) == true, back)
			acts = [_a("yes", who_answers(back)[0], "primary"), _a("no", who_answers(back)[1]), _a("cancel", Lang.t("Not now"), "", true)]
		"D58":
			t = Lang.t("Start new saves with this player?")
			b = Lang.t("You will not go on from your shared saves now. They stay on this device. If this was your partner after all, you can both go back to them later: Menu, Saves.")
			acts = [_a("no", Lang.t("Start new saves"), "primary"), _a("cancel", Lang.t("Back"), "", true)]
		"D23":
			t = Lang.t("This phone could not open its Wi-Fi")
			b = hotspot_body(str(p.get("code", "other")))
			acts = [_a("retry", Lang.t("Try again"), "primary"), _a("settings", Lang.t("Open Android settings")), _a("cancel", Lang.t("Cancel"), "", true)]
		"D24":
			t = Lang.t("This phone's Wi-Fi closed")
			b = Lang.t("Android closed the game's Wi-Fi. Open it again and your partner scans the new code.")
			acts = [_a("again", Lang.t("Open it again"), "primary"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D25":
			t = Lang.t("This device is not on a network")
			b = Lang.t("Connect it to the Wi-Fi or the router your partner uses.")
			acts = [_a("settings", Lang.t("Open Wi-Fi settings"), "primary"), _a("retry", Lang.t("Try again")), _a("cancel", Lang.t("Cancel"), "", true)]
		"D26": # the camera scanner did not open; typing the code is always offered
			t = Lang.t("The camera scanner did not open")
			b = Lang.t("Check that the app may use the camera, then try again, or type the code instead.")
			acts = [_a("retry", Lang.t("Try again"), "primary"), _a("type", Lang.t("Type the code")), _a("cancel", Lang.t("Cancel"), "", true)]
		"D27":
			t = Lang.t("That is not the game's code")
			b = Lang.t("Scan the QR code shown on the other phone's screen.")
			acts = [_a("scan", Lang.t("Scan again"), "primary"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D28":
			t = Lang.t("Could not join the other phone's Wi-Fi")
			b = join_body(str(p.get("code", "other")))
			if p.get("rejoin", false) == true:
				b += " " + Lang.t("The host may have started a new game: scan its new code.")
			acts = [_a("retry", Lang.t("Try again"), "primary"), _a("scan", Lang.t("Scan again")), _a("cancel", Lang.t("Cancel"), "", true)]
		"D29":
			t = Lang.t("The other device did not answer")
			steps = [Lang.t("Check that the other device still shows the game."), Lang.t("Check that both are on the same Wi-Fi."),
				Lang.t("Some home routers keep the devices on them apart (often the case on a guest network): then join the host phone's own Wi-Fi by scanning its code."),
				Portal.firewall_step()]
			b = "\n".join(PackedStringArray(steps))
			acts = [_a("retry", Lang.t("Look again"), "primary"), _a("scan", Lang.t("Scan its code again")), _a("cancel", Lang.t("Cancel"), "", true)]
		"D30":
			t = Lang.t("A local game is running on this phone")
			b = Lang.t("Scanning joins another phone's game, so the game you created here ends and your partner is disconnected.")
			acts = [_a("end", Lang.t("End the local game and scan"), "danger"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D31":
			t = Lang.t("End the local game?")
			b = Lang.t("Your partner is disconnected and this phone's Wi-Fi closes.")
			acts = [_a("end", Lang.t("End the game"), "danger"), _a("cancel", Lang.t("Keep hosting"), "", true)]
		"D32":
			t = Lang.t("Lost the host's Wi-Fi")
			b = join_body(str(p.get("code", "lost")))
			acts = [_a("retry", Lang.t("Try again"), "primary", true), _a("quit", Lang.t("Quit and scan again"))]
		"D33":
			t = Lang.t("This phone's Wi-Fi did not come back")
			b = hotspot_body(str(p.get("code", "other"))) + " " + Lang.t("What you have not saved in the game (START > SAVE) may be lost.")
			acts = [_a("retry", Lang.t("Try again"), "primary", true), _a("quit", Lang.t("Quit and create the game again"))]
		"D34":
			if p.get("menu", false) == true: # the app goes, the room stays: a drop, to the relay
				t = Lang.t("Quit to the menu?")
				b = Lang.t("Your partner plays on. To come back, choose Continue on this game.") if p.get("local", false) else Lang.t("Your partner's game waits for you; you can come back with the same code.")
				b += "\n" + Lang.t("What you have not saved in the game (START > SAVE) may be lost.") # the same words as quitting alone (game_flow.gd)
			else: # "leave" to the relay: the pair is over, the partner plays on
				t = Lang.t("Leave the room?")
				b = Lang.t("Your partner is told and does not wait. To play together again, quit to the menu and choose Continue.") if p.get("local", false) else Lang.t("Your partner is told and does not wait; you can come back with the same code.")
			acts = [_a("leave", Lang.t("Leave"), "danger"), _a("cancel", Lang.t("Stay"), "", true)]
		"D35":
			t = Lang.t("Cheat mode")
			b = str(p.get("warning", ""))
			acts = [_a("on", Lang.t("Turn on cheats"), "danger"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D36":
			t = Lang.t("Reset %s?") % str(p.get("page", ""))
			b = Lang.t("Every option on this page goes back to its default.")
			acts = [_a("reset", Lang.t("Reset"), "danger"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D37":
			t = Lang.t("Apply %s?") % str(p.get("name", ""))
			b = Lang.t("%d options change.") % int(p.get("count", 0))
			if int(p.get("shared", 0)) > 0: # A guest is told here too, not only in the list behind "See the changes"
				b += Lang.t(" (%d of them are shared: as a guest you send the host a request for each)") % int(p.shared)
			acts = [_a("apply", Lang.t("Apply"), "primary"), _a("see", Lang.t("See the changes")), _a("cancel", Lang.t("Cancel"), "", true)]
		"D38":
			t = Lang.t("This configuration needs a newer Tetherwalk")
			b = Lang.t("Update the app, then import it again.") + " " + Portal.newest_line()
			acts = [_a("ok", Lang.t("OK"), "primary", true)]
		"D39":
			t = Lang.t("This hack could not be rebuilt")
			b = Lang.t("The original ROM and the patch no longer give the game that was added. Add the patch again, or delete the hack.")
			acts = [_a("add", Lang.t("Add the patch..."), "primary"), _a("delete", Lang.t("Delete the hack")), _a("cancel", Lang.t("Cancel"), "", true)]
		"D40":
			t = Lang.t("Carry your saved game over to %s?") % str(p.get("to", ""))
			b = Lang.t("%s has a saved game on this device. This is a new version of the same hack, so the saved game can come along. The joint checkpoints stay with the old version. A backup of the old save is kept.") % str(p.get("from", ""))
			acts = [_a("carry", Lang.t("Carry it over"), "primary"), _a("fresh", Lang.t("Start fresh"), "", true)]
		"D41":
			t = Lang.t("Start your own game")
			b = Lang.t("Your own game is empty. Start from nothing, or from a copy of the pair's game. The pair's game stays as it is: nothing you do alone changes it.")
			acts = [_a("fresh", Lang.t("Start from scratch"), "primary"), _a("copy", Lang.t("Copy the pair's game")), _a("cancel", Lang.t("Cancel"), "", true)]
		"D42": # Delete the game of one slot (the library card's "Delete game"); p.kind "alone" / "together" (no kind: slot 2 is alone); p.name the game
			if str(p.get("kind", "alone" if int(p.get("slot", 1)) == 2 else "together")) == "alone":
				t = Lang.t("Delete your own game?")
				b = Lang.t("The game you play alone in %s and its autosave are removed from this device. The game together, the ROM and the settings stay. A copy is kept: in Save files, use Get a save back.") % str(p.get("name", ""))
			else:
				t = Lang.t("Delete your Together save file?")
				b = Lang.t("The game together in %s and its shared saves are removed from this device only. Your own game, the ROM and the settings stay. Your partner keeps their copy: their game starts over only if they pick NEW GAME too. A copy is kept: in Save files, use Get a save back.") % str(p.get("name", ""))
			acts = [_a("delete", Lang.t("Delete game"), "danger"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D43": # "Delete game" while a game or a room is open on this device
			t = Lang.t("Close the game first")
			b = Lang.t("A saved game cannot be deleted while a game or a room is open on this device.")
			acts = [_a("ok", Lang.t("OK"), "primary", true)]
		"D45": # A limited option or value was picked; p.title names the option and the game, p.body is the Settings.WHY text (translated)
			t = str(p.get("title", Lang.t("Not available in this game")))
			b = str(p.get("body", Lang.t("This game does not offer this option, so the game plays its own way.")))
			acts = [_a("ok", Lang.t("OK"), "primary", true)]
		"D46": # Delete one game slot; p.game true = it holds a game (the saved game and its checkpoints go), false = only the settings place
			var which := str(p.get("name", ""))
			if bool(p.get("game", true)):
				t = Lang.t("Delete this save file?")
				b = Lang.t("The save and the checkpoints of save file %d in %s are removed from this device, and so are its rules. The other save files and the ROM stay. A copy is kept: choose Get a save back on this save file's place.") % [int(p.get("slot", 1)), which]
				acts = [_a("delete", Lang.t("Delete this save file"), "danger"), _a("cancel", Lang.t("Cancel"), "", true)]
			else:
				t = Lang.t("Delete this save file?")
				b = Lang.t("The rules of save file %d in %s are removed. Nothing was saved in it. This cannot be undone.") % [int(p.get("slot", 1)), which]
				acts = [_a("delete", Lang.t("Delete this save file"), "danger"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D47": # "New game with the same settings": the game goes, the settings stay
			t = Lang.t("Start this save file over?")
			b = Lang.t("The save and the checkpoints of save file %d in %s are removed from this device. Its rules stay, and a random seed is drawn again. A copy is kept: Get a save back, in this save file's menu, brings it back.") % [int(p.get("slot", 1)), str(p.get("name", ""))]
			acts = [_a("reset", Lang.t("New game with the same settings"), "danger"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D48": # The place that takes the copy is picked from buttons built by the slot screen; this text is the title it shows
			t = Lang.t("Copy the rules to which save file?")
			b = Lang.t("Only empty save files can take them. The save and the cheat log do not travel.")
			acts = [_a("cancel", Lang.t("Cancel"), "", true)]
		"D49": # A copy onto a place that already has settings of its own
			t = Lang.t("Replace the settings of game %d?") % int(p.get("slot", 1))
			b = Lang.t("That save file has rules of its own: the copy replaces them. No save is lost.")
			acts = [_a("replace", Lang.t("Replace the settings"), "danger"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D50": # The partner's game is another started run; p.details = the two digests (support only)
			t = Lang.t("This is not your partner's game")
			b = Lang.t("Your partner's game started with other settings than yours, so it is another run. You can't play these two games together: pick the game you share on both devices, or start a new one.")
			acts = [_a("games", Lang.t("Choose another game"), "primary"), _a("ok", Lang.t("OK"), "", true)]
		"D51": # The host's room is on this Wi-Fi while the guest plays alone; p.who = the host's name ("" = unknown)
			var who := str(p.get("who", ""))
			t = Lang.t("%s is connected") % (who if who != "" else Lang.t("Player 1"))
			b = Lang.t("Join now and keep playing: your game goes on where it is, nothing is saved or restarted.")
			acts = [_a("join", Lang.t("Join"), "primary"), _a("later", Lang.t("Later"), "", true)]
		"D52": # Put a kept save back; p.when and p.what name it, p.game true = the slot holds a game now,
			# p.shared true = the partners have saves in common, which win over this copy when they meet (_cp_on_hello)
			t = Lang.t("Get this save back?")
			b = "%s · %s\n\n" % [str(p.get("when", "")), str(p.get("what", ""))]
			if bool(p.get("game", false)):
				b += Lang.t("It replaces the game in save file %d of %s. The current game is kept as a copy: you can get it back the same way.") % [int(p.get("slot", 1)), str(p.get("name", ""))]
			else:
				b += Lang.t("It comes back in save file %d of %s, which holds no game now.") % [int(p.get("slot", 1)), str(p.get("name", ""))]
			if bool(p.get("shared", false)):
				b += "\n\n" + Lang.t("You play this one together: when you and your partner meet, both games go on from the newest save you have in common, not from this copy. To go back together, choose a save under Saves.")
			acts = [_a("restore", Lang.t("Get it back"), "primary"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D53": # The disk is full or the saves folder cannot be written: the game does not start (portal.gd can_write)
			t = Lang.t("There is no room to save your game")
			b = Lang.t("The device may be out of space. Free some space and try again. The game has not started, so nothing was lost.")
			if str(p.get("why", "")) == "busy": # the slot's save exists and cannot be read (rom_library.gd save_busy)
				t = Lang.t("Your saved game cannot be opened now")
				b = Lang.t("Another program may be using the file. Close it, or restart this device, then try again. Your saved game was not changed.")
			acts = [_a("retry", Lang.t("Try again"), "primary"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D54": # An online server this device cannot use: p.why = update_required, maintenance or tls (online_bridge.gd)
			match str(p.get("why", "")):
				"maintenance":
					t = Lang.t("The server is under maintenance")
					b = Lang.t("No new rooms for now. The app tries again by itself; you can also play a Local game.")
				"tls":
					t = Lang.t("No secure connection to the server")
					b = Lang.t("This device does not trust the server. Check the date and time on this device and the server address, or try another network.")
				_:
					t = Lang.t("Update the app")
					b = Lang.t("This version is too old for the server. Install the newest version and try again.") + " " + Portal.newest_line()
			acts = [_a("quit", Lang.t("Quit to menu"), "primary"), _a("cancel", Lang.t("Cancel"), "", true)]
		"D55":
			t = Lang.t("Your saved game is damaged")
			b = Lang.t("The save file can no longer be read. This happens when the device turns off or runs out of space while saving.") + "\n\n"
			b += Lang.t("The app has a complete copy from %s. If you use it, what you played after that copy is lost. The damaged file is kept too.") % str(p.get("when", ""))
			if bool(p.get("shared", false)):
				b += "\n\n" + Lang.t("You play this one together: when you and your partner meet, both games go on from the newest save you have in common, not from this copy. To go back together, choose a save under Saves.")
			acts = [_a("use", Lang.t("Use the copy"), "primary"), _a("anyway", Lang.t("Start anyway")), _a("cancel", Lang.t("Cancel"), "", true)]
	return {"title": t, "body": b, "steps": steps, "actions": acts}


## Shows dialog `id` as a UI.choice named `id`. handlers: button key -> Callable (a key without one just closes the dialog);
## a "help" handler adds a Help button, payload.start names the button the focus starts on,
## payload.details is the raw reason behind "Copy the details", payload.hide lists button keys to leave out (an action that cannot
## work here, such as Android's settings without the plugin).
static func open(id: String, owner: Variant, p := {}, handlers := {}) -> Control:
	var sp := spec(id, p)
	if sp.title == "":
		return null
	var acts: Array = []
	var hide: Array = p.get("hide", [])
	for a: Dictionary in sp.actions:
		if hide.has(a.key):
			continue
		var act := {"text": a.text, "kind": a.kind, "cancel": a.cancel, "name": a.key}
		if handlers.has(a.key) and handlers[a.key] is Callable:
			act["on"] = handlers[a.key]
		acts.append(act)
	if handlers.has("help"): # a refused file (rom_screen.gd), a friend not found (local_game.gd): the door to Help's topic about it, before Cancel
		var at := acts.size()
		for i in acts.size():
			if acts[i].cancel:
				at = i
		acts.insert(at, {"text": Lang.t("Help"), "kind": "", "cancel": false, "name": "help", "on": handlers["help"]})
	if REPLACED.has(id): # news of the connection: the newest says it, never a pile of the same question
		for d in ChoiceDialog.pending():
			if str(d.opts.get("name", "")) == id:
				d.dismiss()
	var opts := {"name": id}
	if p.has("start"): # the button the focus starts on
		opts["start"] = str(p.start)
	if owner != null:
		opts["owner"] = owner
	if str(p.get("details", "")) != "":
		opts["details"] = str(p.details)
	if p.get("interrupts", false) == true: # it comes up in the middle of a game
		opts["interrupts"] = true
	if id == "D22" or id == "D57" or id == "D58": # its main answer undoes what both played since that save; or hands the friend's saves to whoever is here
		opts["start"] = "cancel"
	var body: String = sp.body
	if not sp.steps.is_empty():
		opts["content"] = FailSteps.new()
		opts.content.show_steps(sp.steps)
		body = ""
	return UI.choice(sp.title, body, acts, opts)

