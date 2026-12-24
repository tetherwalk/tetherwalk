# SPDX-License-Identifier: GPL-3.0-or-later

## The text source of the first-run guidance: ten short screens, as data. The slideshow that showed them is gone:
## setup.gd (the assistant) takes its control lines and help_page.gd (Help, in the options menu) lists them all. Whether the old
## tutorial was seen is the [portal] tutorial_seen flag; setup.gd migrates it. The controls it names come from the code that reads them:
## main.gd KEYS (the keyboard), gamepad.gd (the Guide button, Select + Start held MENU_HOLD_S), touch_pad.gd (double tap, the handle) and
## touch_prefs.gd (the back gesture): never typed from memory. Only the controls of the devices in use are shown.
extends RefCounted


const Lang := preload("res://lang.gd")
const Gamepad := preload("res://gamepad.gd")
const Settings := preload("res://settings.gd")
const BetaScope := preload("res://beta_scope.gd")

const SEEN_KEY := "tutorial_seen"
const ARROWS := {KEY_RIGHT: 16, KEY_LEFT: 32, KEY_UP: 64, KEY_DOWN: 128} # the arrow keys and the direction each one presses by default


static func seen(cfg: ConfigFile) -> bool:
	return is_same(cfg.get_value("portal", SEEN_KEY, false), true)


static func mark_seen(cfg: ConfigFile) -> void:
	cfg.set_value("portal", SEEN_KEY, true)


## The devices in use: a touch screen (a handheld, or a PC with one), a controller that is connected now, and the keyboard on any PC, or on a
## phone with a hardware keyboard attached (the last two arguments are the checks' seams).
static func detect_kinds(has_pad: bool, mobile := OS.has_feature("mobile"), hw_keyboard := DisplayServer.has_hardware_keyboard()) -> Array:
	var out: Array = []
	var touch := mobile or DisplayServer.is_touchscreen_available()
	if not mobile or hw_keyboard:
		out.append("keyboard")
	if has_pad:
		out.append("gamepad")
	if touch:
		out.append("touch")
	if out.is_empty():
		out.append("keyboard")
	return out


# ---- the ten screens ------------------------------------------------------------------------------------------------------------

## [{id, title, lines}] for the devices in `device_kinds`; key_map is main.gd KEYS
static func build_screens(device_kinds: Array, key_map: Dictionary, online_rooms: bool = BetaScope.ONLINE_ROOMS_OFFERED) -> Array:
	var menu: Array = []
	var game_keys: Array = []
	if "keyboard" in device_kinds:
		menu.append(Lang.t("Keyboard: press Esc."))
		game_keys.append(key_line(key_map))
	if "gamepad" in device_kinds:
		menu.append(Lang.t("Controller: press the Guide button, or hold Select and Start together. B closes the menu."))
		game_keys.append(Lang.t("Controller: its buttons act as the game's. Change them in Settings > Controller."))
	if "touch" in device_kinds:
		menu.append(Lang.t("Touch: double-tap the game picture, or tap the small Menu handle at the top. The Android back button or gesture opens it too."))
		game_keys.append(Lang.t("Touch: the on-screen pad. Move and resize it in Settings > Touch controls."))
	var together: String = Lang.t("When you are close together (%d tiles or less, set in Settings), story scenes play in both games at once and trainer battles are fought as a pair. Farther apart you can still explore on your own.") % Settings.default_of("together_tiles")
	var rooms_lines: Array = [Lang.t("Player 1 creates a room and shares its code. Player 2 joins with that code."),
		Lang.t("On the same Wi-Fi, or with no internet at all, use New game and Join with a code.")]
	return [
		{"id": "welcome", "title": Lang.t("Welcome"), "lines": [Lang.t("Two players, two copies of the game, one adventure.")]},
		{"id": "game", "title": Lang.t("Your ROM"), "lines": [Lang.t("Use your own dump of a cartridge you own. The app keeps a private copy and never changes it.")]},
		{"id": "rooms", "title": Lang.t("Rooms") if online_rooms else Lang.t("How to play"), "lines": rooms_lines if online_rooms else [
			Lang.t("Your games are under My games: choose Continue to go back into one. Choose New game to start one, alone or with a partner. A partner joins with Join with a code, on the same Wi-Fi or with no internet at all. A game played alone is yours only, and its story waits for nobody.")]},
		{"id": "family", "title": Lang.t("Family"), "lines": [Lang.t("Player 2 and Player 1 are siblings and co-protagonists: same home, same journey. Player 2 is drawn a little smaller.")]},
		{"id": "menu", "title": Lang.t("The menu"), "lines": menu},
		{"id": "keys", "title": Lang.t("Game keys"), "lines": game_keys},
		{"id": "together", "title": Lang.t("Together"), "lines": [Lang.t("Each of you has your own team, PC boxes, bag and money. Badges and the story move forward for both."), together]},
		{"id": "decides", "title": Lang.t("Who decides"), "lines": [Lang.t("Player 1 sets the shared rules (Settings > Rules). Player 2 can ask for a change from the same screen, and Player 1 accepts or refuses it.")]},
		{"id": "settings", "title": Lang.t("Settings and cheats"), "lines": [Lang.t("Rules and Convenience never mark your save."),
			Lang.t("Cheats do, for good, and ask you to type a phrase first.")]},
		{"id": "before", "title": Lang.t("Before you play"), "lines": [Lang.t(DISCLAIMER_USE), Lang.t(DISCLAIMER_AFFILIATION)]},
	]


## The keyboard line, from the keys the game reads (gamepad.gd key_masks: the player's map): while the four directions are the arrows they are
## one phrase, otherwise each key names the GBA button it presses, like the others. with_menu: Esc closes the list (always the menu)
static func key_line(key_map: Dictionary, with_menu := false) -> String:
	var arrows := true
	for code in ARROWS:
		arrows = arrows and (int(key_map.get(code, 0)) & ARROWS[code]) != 0
	var parts: Array = [Lang.t("arrow keys move")] if arrows else []
	var codes := key_map.keys()
	codes.sort_custom(func(a, b): return int(key_map[a]) < int(key_map[b]) if int(key_map[a]) != int(key_map[b]) else a < b)
	for code in codes:
		for key in Gamepad.GBA:
			var mask: int = Gamepad.BITS[key]
			if key_map[code] & mask == 0 or (arrows and mask >= 16 and mask <= 128):
				continue
			parts.append(Lang.t("%s is %s") % [key_name(code), key])
	if with_menu:
		parts.append(Lang.t("Esc opens the menu"))
	return Lang.t("Keyboard: %s.") % ", ".join(parts)


static func key_name(code: int) -> String:
	return Gamepad.key_label(code) # Backspace and Enter are translated there


# The project's two disclaimer paragraphs. The second one is the single non-affiliation text:
# the home screen and Settings > About show it, and public/DISCLAIMER.md carries its English.
const DISCLAIMER_USE := "Tetherwalk is an unofficial, fan-made co-op mod. It runs alongside your own copy of the game and keeps it as close to the original as it can: it only adds what playing together needs, and many of those changes can be adjusted in Settings."
const DISCLAIMER_AFFILIATION := "Tetherwalk is not affiliated with, sponsored or endorsed by Nintendo, Game Freak, Creatures or The Pokémon Company. It includes no game files or game content: you play with a copy you dumped yourself from a cartridge you own. Game names are used only to say which games it works with."
