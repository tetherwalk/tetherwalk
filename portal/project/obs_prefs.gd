# SPDX-License-Identifier: GPL-3.0-or-later

## The OBS view's preferences: whether the local page is served, on which port, and how the views look
## and what they show. Personal to this player and this device, in the [obs] section of user://portal.cfg like [extras] and
## [overlay]: nothing here is a rule of the pair and nothing is sent to the partner. OFF by default.
## The view's own labels are portal UI text (not in-game messages): they live in LABELS, English first, ready to translate.
extends RefCounted

const Lang := preload("res://lang.gd")
const PL := preload("res://pokelink_feed.gd")
const ObsThemes := preload("res://obs_themes.gd")

const SECTION := "obs"
const HOST := "127.0.0.1" # the only address the server ever binds (obs_server.gd refuses anything else)
const DEFAULT_PORT := 38125 # above the well-known ports and below the ephemeral range; free in the usual developer and streaming setups
const PORT_MIN := 1024
const PORT_MAX := 49151
const VIEWS: Array[String] = ["all", "party", "links", "graveyard", "progress", "scene", "guide"]
const FORMAT_DEFAULT := "landscape" # the scene's `format` URL choice (obs/obs.js CHOICES.format): a per-address choice, not a setting
const FORMAT_VERTICAL := "vertical"
const VERTICAL_SIZE := "1080 x 1920" # the vertical scene's canvas, the size the page tells the streamer to give the Browser Source
const ART: Array[String] = ["logo", "art1", "art2"] # the streamer's own pictures the scene may show (user://obs-art/<name>.png)
const ART_DIR := "user://obs-art"
const ART_MAX := 2 * 1024 * 1024 # bytes: a bigger file is not served
const SKIN_DIR := "user://obs-skins" # the streamer's own skins: <SKIN_DIR>/<name>/skin.css + PNG files, served at /skin/<name>/<file> (obs_server.gd)
const SKIN_CSS_MAX := 64 * 1024 # bytes: a bigger skin.css is not served
const SKIN_PNG_MAX := 2 * 1024 * 1024 # bytes: a bigger PNG is not served
const SKIN_PNG_COUNT := 16 # PNG files served per skin (the first 16 by name); the rest are 404
const SKIN_MAX_LISTED := 32 # skins the settings page lists
const FRAME_FILE := "frame.png" # a skin's own frame picture: drawn over the whole scene, transparent in the middle; served like any skin PNG
const FRAME_FILE_VERTICAL := "frame-vertical.png" # the same for the vertical scene (without it the vertical scene gets no frame picture)
const POKELINK_SITE := "https://assets.pokelink.xyz" # where Pokélink hosts its themes (the Origin obs_server.gd WS_ORIGINS allows)
const POKELINK_ONE := "basic-card" # the theme for one player: one source per player
const POKELINK_MASS := "mass-multiplayer" # the theme that draws every user listed in `users`
const WS_PORT_DEFAULT := 4455 # obs-websocket's own default port
const CAM_DEFAULT := "side" # the scene's `cam` URL choice (obs/obs.js CHOICES.cam): where the webcam's hole is
const THEME_URL_MAX := 500
const TEXT_MAX := 32 # the streamer's own texts (title, name plate, call to action): obs/obs.js cleanText keeps the same rule

# The labels of the OBS view and of its settings page
const LABELS := {
	"page": "OBS view",
	"intro": "A page for the streaming program (OBS Browser Source). It is served on this computer only (127.0.0.1) and shows the game; it is read-only, sends nothing out and is off until you turn it on.",
	"enabled": "Serve the OBS view on this computer",
	"url_title": "Addresses to paste into OBS (Browser Source > URL)",
	"copy": "Copy",
	"copied": "Copied",
	"running": "Serving at %s",
	"stopped": "Off. Nothing is served.",
	"failed": "Could not start on port %d (in use?). Pick another port.",
	"port": "Port (change it only if another program uses it)",
	"look": "Look",
	"fields": "What the views show",
	"privacy": "Privacy",
	"privacy_note": "The room code, your names and your partner's name are never shown unless you turn them on here.",
	"name_me": "Name shown for you",
	"name_partner": "Name shown for your partner",
	"setup": "In OBS: Sources > + > Browser, paste an address, set the size (for example 400 x 700) and leave 'Shutdown source when not visible' off.",
	"other_apps": "Any other streaming program with a browser source (Streamlabs, XSplit, Twitch Studio, Meld) works too: paste the same address as its browser source. Copy puts an address on the clipboard.",
	"view_all": "Everything in one",
	"view_party": "Parties",
	"view_links": "Soul Link pairs",
	"view_graveyard": "Graveyard",
	"view_progress": "Progress",
	"view_scene": "Whole scene (1920 x 1080: frames for the game and the webcam, team, lives, badges)",
	"obs_vertical_view": "Whole scene, vertical (%s: the game on top, then the webcam, lives, the fallen, both teams and the call to action; for a vertical canvas)",
	"obs_vertical_note": "For a vertical stream (TikTok LIVE Studio through OBS, or any 1080 x 1920 canvas): add a Browser Source with this address at 1080 x 1920, put your game capture over the framed area at the top (1080 x 720) and your webcam over the second frame. Every style, theme and skin above applies; 'Webcam on the left' and the two-screen frame work here too.",
	"view_guide": "Route guide (the map you stand on: only what you revealed in the app's Route guide)",
	"guide_items": "Items",
	"guide_spent": "Spent",
	"guide_hidden": "hidden",
	"guide_shops": "Shops",
	"guide_gifts": "Gifts",
	"guide_may": "may give",
	"art_note": "Your own pictures (optional): put logo.png, art1.png and art2.png (PNG, up to 2 MB each) in the folder below; the scene view shows them. Nothing is uploaded.",
	"px_ready": "Pixel assets read from your game: %d characters, the badges, %d Gym Leaders",
	"px_nobadges": "Pixel assets read from your game: %d characters, no badges, %d Gym Leaders",
	"px_wait": "Pixel assets: not received yet (they come from your own game once it runs with the OBS view on; until then the text stays plain)",
	"waiting": "Waiting for the game...",
	"nothing": "Nothing yet",
	"deaths": "Deaths",
	"badges": "Badges",
	"time": "Time",
	"area": "Area",
	"you": "You",
	"partner": "Partner",
	"fainted": "FNT",
	"fallen": "Fallen",
	"wall": "Wall of the fallen",
	"lives": "Lives",
	"hello": "Hello",
	"my_name": "my name is",
	"game": "Game",
	"camera": "Camera",
	"screen2": "Second screen",
	"obs_skin_own": "Your own skins",
	"obs_skin_none_found": "No skin of your own found in the folder below.",
	"obs_skin_note": "Your own skins: a folder with skin.css (up to 64 KB) and up to 16 PNG files (2 MB each) per skin, in the folder below. What you put there is yours to have the right to use. It stays on your computer and is never sent to your partner.",
	"import_button": "Import a theme (.zip or .png)...",
	"import_folder_button": "Import a theme folder...",
	"import_open_folder": "Open the themes folder",
	"import_title": "Import a theme",
	"import_done": "Theme %s imported and selected. Copy the OBS addresses again if you pasted them before.",
	"import_dialog_file": "Pick a theme (.zip) or a frame picture (.png)",
	"import_dialog_dir": "Pick a theme folder",
	"import_note": "Import a theme: a .zip or a folder with skin.css and PNG pictures, or one .png that becomes your frame. It is checked first and nothing is saved if anything is wrong. A theme made by someone else is yours to have the right to use.",
	"import_err_read": "Could not read %s.",
	"import_err_kind": "Pick a .zip file, a .png picture or a folder.",
	"import_err_zip_big": "That .zip is bigger than %d MB.",
	"import_err_zip_bad": "That is not a valid .zip file (or it is protected by a password).",
	"import_err_many_files": "It holds more than %d files.",
	"import_err_path": "The theme has an unsafe path (%s). Nothing was imported.",
	"import_err_subfolder": "The theme has a file inside a sub-folder (%s). Put every file at the top.",
	"import_err_bad_file": "%s is not allowed. A theme holds only skin.css and PNG pictures (names with letters, digits, - and _).",
	"import_err_dup": "The file %s appears twice.",
	"import_err_css_size": "skin.css is empty or bigger than %d KB.",
	"import_err_png_size": "%s is too small or bigger than %d MB.",
	"import_err_png_count": "A theme has at most %d PNG pictures.",
	"import_err_png_bad": "%s is not a real PNG picture.",
	"import_err_empty": "Nothing to import: a theme needs a skin.css or a frame.png.",
	"import_err_write": "Could not save the theme on this computer.",
	"import_refused": "Nothing was imported. %s",
	"frame_note": "Your own frame without CSS: put frame.png (1920 x 1080, transparent in the middle) in your skin's folder, and frame-vertical.png (1080 x 1920) for the vertical scene. The scene view draws it over everything.",
	"pokelink_title": "Pokélink themes",
	"pokelink_credit": "Pokélink themes: Pokélink (pokelink.app) is a free fan-made streaming tool by the Pokélink team. Tetherwalk can send your co-op game to its browser-source themes. The themes, their art and the Pokélink name belong to their authors; Tetherwalk is not made by the Pokélink team and includes none of their code or art.",
	"pokelink_switch": "Let Pokélink themes read the OBS view (off until you turn it on)",
	"local_theme_switch": "Also let a theme saved as a file on this device read the OBS view (off: any web page open in a sandbox could ask)",
	"pokelink_need_obs": "Pokélink themes are served by the OBS view: turn the OBS view on above to get the addresses.",
	"pokelink_setup": "In OBS: Sources > + > Browser, paste one address below, set the size and leave 'Shutdown source when not visible' off. Use one address per player, or the last one to show both players in a single source.",
	"pokelink_one": "Basic card theme, one player (%s)",
	"pokelink_both": "Mass multiplayer theme, both players (%s and %s)",
	"pokelink_names_note": "The player names in these addresses follow 'Show names for the players' below. If you change them, copy the addresses again. Pokélink's server receives the address, names included.",
	"pokelink_privacy": "A Pokélink theme is a page from Pokélink's own server; it loads its own scripts (fonts, analytics, error reporting). Tetherwalk sends it only what the OBS view shows, on your own computer, and never the room code.",
	"pokelink_live": "Themes connected now: %d",
	"pokelink_refresh": "Refresh",
	"pokelink_last": "Last refused: %s",
	"pokelink_r_version": "The theme speaks a newer Pokélink format (version %s); this version of the app speaks 2. Pick another theme, or update Tetherwalk.",
	"pokelink_r_origin": "A page from %s tried to read the feed and was refused. Only Pokélink's site and saved themes may. For a theme saved as a file, turn on \"Also let a theme saved as a file on this device read the OBS view\".",
	"pokelink_r_full": "Too many sources are open (%s). Close the sources you do not use in OBS.",
	"pokelink_r_off": "A theme is trying to connect, but Pokélink themes are off.",
	"pokelink_r_host": "A request for the address %s was refused. Use 127.0.0.1 or localhost with the port above.",
	"pokelink_r_format": "A theme asked for a data format this app does not send (%s). Pick another theme.",
	"pokelink_r_handshake": "A theme connected but did not introduce itself in a way the app understands. Paste one of the addresses above into the source again.",
	"pokelink_r_protocol": "A connection that is not a valid Pokélink theme was refused. Paste one of the addresses above into the source again.",
	"capture_note": "Your game capture shows everything in the app window. Before the game, and in its menu, that can be the room code, the QR code, your address and the Wi-Fi password: put the capture on air only while the game itself is on screen.",
	"choices_note": "The choices below change what your viewers see, not your game. Most travel inside the address: after changing one, press Copy again and paste the new address in OBS, or press Prepare OBS again.",
	"auto_onair": "Your viewers see what this captures: your whole app window and, if you pick one, your camera. If the scene is already live in OBS, Prepare OBS puts them on air at once.",
	"mix_own": "Our own team",
	"mix_theme_me": "Your team",
	"mix_theme_partner": "Your partner's team",
	"auto_note_no_room_me": "Your theme does not fit this layout, so your own team stays there.",
	"auto_note_no_room_partner": "Your partner's theme does not fit this layout, so our team view stays there.",
	"auto_note_next": "In OBS, click that scene in the Scenes list to show it. Its game capture shows the whole app window, room code included: put it on air only while the game itself is on screen.",
	"auto_err_no_camera": "No camera was found. Plug it in and press Find cameras again.",
	"auto_title": "Prepare OBS",
	"auto_info_title": "About Prepare OBS",
	"auto_info": "Sets up a scene in OBS for you, so you do not place anything by hand. In OBS turn on Tools > WebSocket Server Settings > Enable WebSocket server, and type here its port and its password (if it has one). Then pick a camera and where it goes, and press Prepare OBS. It makes or updates the scene (\"Tetherwalk\", or \"Tetherwalk vertical\"): the game capture fitted to the Game frame, the Tetherwalk overlay, your camera fitted to its frame and, if you give an address, a Pokélink theme on top. Running it again only updates those sources and never makes copies; your own sources in OBS are never touched. The password is kept only until you close the app.",
	"auto_need_obs": "Turn the OBS view on above to prepare OBS.",
	"auto_port": "OBS WebSocket port",
	"auto_password": "OBS WebSocket password (empty if OBS has none)",
	"auto_camera": "Camera",
	"auto_no_camera": "No camera",
	"auto_find_cameras": "Find cameras",
	"auto_cameras_found": "Cameras found: %d",
	"auto_position": "Camera position",
	"auto_format": "Canvas",
	"auto_format_landscape": "Landscape (1920 x 1080)",
	"auto_format_vertical": "Vertical (1080 x 1920)",
	"auto_theme": "Another overlay page over the whole picture (optional, empty = none)",
	"auto_button": "Prepare OBS",
	"auto_done_title": "OBS is ready",
	"auto_done": "The scene \"%s\" is ready in OBS.\n\nCreated: %s\nUpdated: %s",
	"auto_none": "nothing",
	"auto_note_window": "No window titled Tetherwalk was found, so pick the game window in the game capture's properties in OBS.",
	"auto_note_camera_size": "OBS did not know the camera's picture size yet, so OBS cuts the picture to its frame by itself. If it looks off, open the scene once and press Prepare OBS again.",
	"auto_err_title": "Prepare OBS did not work",
	"auto_err_unreachable": "Tetherwalk cannot reach OBS. Open OBS, turn on Tools > WebSocket Server Settings > Enable WebSocket server and check the port. (OBS older than version 28 has no WebSocket 5.)",
	"auto_err_old_obs": "This OBS is too old: it needs obs-websocket 5 (OBS 28 or newer). Update OBS and try again.",
	"auto_err_password_needed": "OBS asks for a WebSocket password. Type it in the password field and try again.",
	"auto_err_bad_password": "OBS refused the WebSocket password. Check it in OBS (Tools > WebSocket Server Settings > Show Connect Info) and type it again.",
	"auto_err_theme": "The Pokélink theme address must start with http:// or https:// and have no spaces. Correct it, or empty the field to use no theme, and press Prepare OBS again.",
	"auto_err_closed": "OBS closed the connection. Try again.",
	"auto_err_timeout": "OBS did not answer in time. Try again.",
	"auto_err_canvas": "The OBS canvas is %s, but this layout needs %s. Change the canvas in OBS (Settings > Video) or pick the other layout.",
	"auto_err_no_kind_game": "This OBS has no window capture source for this system, so the game capture could not be made. Add the sources in OBS by hand, with the addresses above.",
	"auto_err_no_kind_camera": "This OBS has no camera source for this system, so no camera could be listed. Add your camera in OBS (Sources > + > Video Capture Device) and leave \"No camera\" here.",
	"auto_err_name_taken": "OBS already has a source of your own named \"%s\". Rename it in OBS and press Prepare OBS again; Tetherwalk does not touch it.",
	"auto_err_request": "OBS refused a request (%s, code %s): %s Update OBS and try again, or add the sources by hand with the addresses above.",
}

# The built-in skins: each bundles a style, a look, a palette, a theme pack and a slot shape, so one choice changes the whole
# look; "default" is today's look. Every preset also names its colours (panel, text, the two team colours, the HP colours): the one table
# the in-app streamer panel reads. obs/obs.js SKINS holds the same values and portal/obs.test.mjs pins the two equal, so keep the
# lines below in this exact shape. The CSS of "neon" and "paper" (obs.css, body.skin-<name>) draws with these colours as --sk-*.
# A streamer's own skin (a folder in SKIN_DIR) is any other valid name: it takes the default bundle and adds its stylesheet.
const SKIN_ORDER: Array[String] = ["default", "retro", "studio", "casino", "neon", "paper"]
const SKIN_BUNDLED: Array[String] = ["style", "look", "palette", "theme", "tone", "slot", "slots"] # the options a skin sets (their ids and URL parameters)
const SKINS := {
	"default": {"label": "Default: the look as it always was", "style": "broadcast", "look": "smooth", "palette": "textbox", "theme": "none", "tone": "a", "slot": "auto", "slots": "auto",
		"colours": {"panel": "#1c2230", "text": "#f4f6ff", "team1": "#3d8bfd", "team2": "#ff5d5d", "hp_ok": "#3fcf6a", "hp_mid": "#f2c12e", "hp_low": "#ee4b4b"}},
	"retro": {"label": "Retro: pixel art like the game", "style": "pixel", "look": "pixel", "palette": "textbox", "theme": "none", "tone": "a", "slot": "portrait", "slots": "auto",
		"colours": {"panel": "#f7f7f2", "text": "#30343c", "team1": "#3d8bfd", "team2": "#ff5d5d", "hp_ok": "#40c060", "hp_mid": "#e0b020", "hp_low": "#d84040"}},
	"studio": {"label": "Studio: dark broadcast with capsules", "style": "broadcast", "look": "smooth", "palette": "night", "theme": "minimal", "tone": "a", "slot": "capsule", "slots": "auto",
		"colours": {"panel": "#0a0d22", "text": "#eef0ff", "team1": "#8a94f0", "team2": "#f07ab0", "hp_ok": "#3fcf6a", "hp_mid": "#f2c12e", "hp_low": "#ee4b4b"}},
	"casino": {"label": "Casino: green felt and playing cards", "style": "card", "look": "smooth", "palette": "amber", "theme": "casino", "tone": "a", "slot": "playing", "slots": "auto",
		"colours": {"panel": "#2a1c06", "text": "#fff6dc", "team1": "#e0a82a", "team2": "#6a8af0", "hp_ok": "#3fcf6a", "hp_mid": "#f2c12e", "hp_low": "#ee4b4b"}},
	"neon": {"label": "Neon: glowing outlines on dark glass", "style": "broadcast", "look": "smooth", "palette": "night", "theme": "none", "tone": "a", "slot": "auto", "slots": "auto",
		"colours": {"panel": "#0b0f1a", "text": "#e8fbff", "team1": "#00e5ff", "team2": "#ff2bd6", "hp_ok": "#39ff88", "hp_mid": "#ffe14a", "hp_low": "#ff4d6d"}},
	"paper": {"label": "Paper: stitched cream cards", "style": "card", "look": "smooth", "palette": "amber", "theme": "none", "tone": "a", "slot": "auto", "slots": "auto",
		"colours": {"panel": "#fff6dc", "text": "#4a3410", "team1": "#c8501e", "team2": "#2a5aa0", "hp_ok": "#4a9a3a", "hp_mid": "#d49a22", "hp_low": "#c8261e"}},
}
const SKIN_COLOUR_KEYS: Array[String] = ["panel", "text", "team1", "team2", "hp_ok", "hp_mid", "hp_low"]

# The colours of every palette, in the shape of a skin's: the in-app streamer panel reads these when the skin has no colours of its
# own. "smooth" is the dark panel the page draws (the palette's mfill / mtext, the page's HP colours from obs.css :root); "pixel" is the light
# one of the pixel look and style (the palette's fill / text, the HP colours of obs.css's pixel rules). The team colours are the palette's a1
# (you) and a2 (partner). obs/obs.js PALETTES and obs.css hold the same values and portal/obs.test.mjs pins them equal, so keep the lines in
# this exact shape. Shapes may differ between the page and the panel; these colours may not.
const PALETTE_COLOURS := {
	"textbox": {"smooth": {"panel": "#1c2230", "text": "#f4f6ff", "team1": "#3d8bfd", "team2": "#ff5d5d", "hp_ok": "#3fcf6a", "hp_mid": "#f2c12e", "hp_low": "#ee4b4b"},
		"pixel": {"panel": "#f7f7f2", "text": "#30343c", "team1": "#3d8bfd", "team2": "#ff5d5d", "hp_ok": "#40c060", "hp_mid": "#e0b020", "hp_low": "#d84040"}},
	"emerald": {"smooth": {"panel": "#07130f", "text": "#ebfff4", "team1": "#2fd37a", "team2": "#f2b33d", "hp_ok": "#3fcf6a", "hp_mid": "#f2c12e", "hp_low": "#ee4b4b"},
		"pixel": {"panel": "#0f2a22", "text": "#ebfff4", "team1": "#2fd37a", "team2": "#f2b33d", "hp_ok": "#40c060", "hp_mid": "#e0b020", "hp_low": "#d84040"}},
	"night": {"smooth": {"panel": "#0a0d22", "text": "#eef0ff", "team1": "#8a94f0", "team2": "#f07ab0", "hp_ok": "#3fcf6a", "hp_mid": "#f2c12e", "hp_low": "#ee4b4b"},
		"pixel": {"panel": "#141a3a", "text": "#eef0ff", "team1": "#8a94f0", "team2": "#f07ab0", "hp_ok": "#40c060", "hp_mid": "#e0b020", "hp_low": "#d84040"}},
	"sky": {"smooth": {"panel": "#0c2036", "text": "#eaf5ff", "team1": "#3a9ff0", "team2": "#f08a3a", "hp_ok": "#3fcf6a", "hp_mid": "#f2c12e", "hp_low": "#ee4b4b"},
		"pixel": {"panel": "#eaf5ff", "text": "#1a3050", "team1": "#3a9ff0", "team2": "#f08a3a", "hp_ok": "#40c060", "hp_mid": "#e0b020", "hp_low": "#d84040"}},
	"rose": {"smooth": {"panel": "#2c0f1a", "text": "#fff0f4", "team1": "#e0607f", "team2": "#3fb5c9", "hp_ok": "#3fcf6a", "hp_mid": "#f2c12e", "hp_low": "#ee4b4b"},
		"pixel": {"panel": "#fff0f4", "text": "#4a1e2c", "team1": "#e0607f", "team2": "#3fb5c9", "hp_ok": "#40c060", "hp_mid": "#e0b020", "hp_low": "#d84040"}},
	"amber": {"smooth": {"panel": "#2a1c06", "text": "#fff6dc", "team1": "#e0a82a", "team2": "#6a8af0", "hp_ok": "#3fcf6a", "hp_mid": "#f2c12e", "hp_low": "#ee4b4b"},
		"pixel": {"panel": "#fff6dc", "text": "#4a3410", "team1": "#e0a82a", "team2": "#6a8af0", "hp_ok": "#40c060", "hp_mid": "#e0b020", "hp_low": "#d84040"}},
}
# The built-in skins whose colours are their own (obs.css draws them with body.skin-<name>); every other skin shows its palette's colours
const SKIN_OWN_CSS := {"neon": true, "paper": true}

## A streamer's skin name (also the folder name): lower-case letters, digits and dashes, 1 to 24 characters
static func skin_name_ok(name: Variant) -> bool:
	if not (name is String) or name.length() < 1 or name.length() > 24:
		return false
	for ch in name:
		if not ((ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") or ch == "-"):
			return false
	return true


## A file a skin may serve: skin.css, or a PNG whose name is letters, digits, dashes and underscores (no dot but the extension, no slash)
static func skin_file_ok(file: Variant) -> bool:
	if not (file is String):
		return false
	if file == "skin.css":
		return true
	if not file.ends_with(".png"):
		return false
	var stem: String = file.trim_suffix(".png")
	if stem.length() < 1 or stem.length() > 40:
		return false
	for ch in stem:
		if not ((ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9") or ch == "-" or ch == "_"):
			return false
	return true


## The built-in preset of a skin (the default bundle for any other name, which is a streamer's own skin)
static func skin_preset(name: String) -> Dictionary:
	return SKINS[name] if SKINS.has(name) else SKINS["default"]


## The colours of a skin (SKIN_COLOUR_KEYS): the table the streamer panel reads
static func skin_colours(name: String) -> Dictionary:
	return skin_preset(name).colours

## The colours the streamer panel draws with (SKIN_COLOUR_KEYS, as "#rrggbb"): a skin with its own CSS keeps its own; any other skin (and a
## streamer's own skin, whose stylesheet the panel cannot read) shows the chosen palette, light in the pixel look or style and dark otherwise
static func panel_colours(skin: String, palette: String, pixel: bool) -> Dictionary:
	if SKIN_OWN_CSS.has(skin):
		return SKINS[skin].colours
	var p: Dictionary = PALETTE_COLOURS[palette] if PALETTE_COLOURS.has(palette) else PALETTE_COLOURS["textbox"]
	return p["pixel" if pixel else "smooth"]


## LABELS in the chosen language (the OBS feed and the portal pages read this, never LABELS directly)
static func labels() -> Dictionary:
	var out := {}
	for k in LABELS:
		out[k] = Lang.t(LABELS[k])
	return out

# id; kind: bool / choice (values: [[value, label], ...]) / text; default; heading: a title above the row; url: the URL parameter
# that carries it ("" = not carried). The web page's own defaults (obs/obs.js DEFAULTS) are the same values: a Node test compares them.
const CATALOG: Array[Dictionary] = [
	{"id": "skin", "kind": "skin", "default": "default", "url": "skin", "heading": "Skin", "label": "Skin (one choice sets the style, drawing, colors, theme pack and slot shape; the options below then refine it)"},
	{"id": "style", "kind": "choice", "default": "broadcast", "url": "style", "heading": "Look", "label": "Style",
		"values": [["broadcast", "Broadcast: dark panels, a color per player"], ["card", "Cards: one light card per Pokémon"], ["orb", "Orbs: round slots, little text (a bar under the camera)"], ["pixel", "Pixel art, like the game"], ["modern", "Modern: flat translucent boxes"]]},
	{"id": "palette", "kind": "choice", "default": "textbox", "url": "palette", "label": "Colors",
		"values": [["textbox", "Game text box"], ["emerald", "Emerald"], ["night", "Night"], ["sky", "Sky"], ["rose", "Rose"], ["amber", "Amber"]]},
	{"id": "scale", "kind": "choice", "default": "1", "url": "scale", "label": "Size",
		"values": [["0.75", "Small"], ["1", "Normal"], ["1.5", "Large"], ["2", "Extra large"]]},
	{"id": "theme", "kind": "choice", "default": "none", "url": "theme", "label": "Theme pack (texture, frames, fonts, colors)",
		"values": [["none", "None: the style alone"], ["carbon", "Carbon fiber"], ["blueprint", "Blueprint: graph paper and tape"], ["parchment", "Parchment and halftone"], ["minimal", "Minimal dark"], ["casino", "Casino: felt, gold and cards"]]},
	{"id": "tone", "kind": "choice", "default": "a", "url": "tone", "label": "Colorway of the theme pack",
		"values": [["a", "First colorway"], ["b", "Second colorway"]]},
	{"id": "look", "kind": "choice", "default": "smooth", "url": "look", "label": "Drawing (pixel: the game's own font, badges and Gym Leaders read from your ROM, stepped borders)",
		"values": [["smooth", "Smooth: the style as designed"], ["pixel", "Pixel: the same style in pixel art"]]},
	{"id": "pxtext", "kind": "choice", "default": "1", "url": "pxtext", "label": "Pixel look: size of one game pixel",
		"values": [["1", "1 (small)"], ["2", "2 (normal for a 1080p scene)"], ["3", "3 (large)"], ["4", "4 (extra large)"]]},
	{"id": "pxborder", "kind": "choice", "default": "step", "url": "pxborder", "label": "Pixel look: border",
		"values": [["step", "Stepped corners"], ["double", "Double line"], ["plain", "Square, one line"], ["none", "No border"]]},
	{"id": "pxfg", "kind": "colour", "default": "", "url": "pxfg", "label": "Pixel look: text color (6 hex digits, empty: the palette's)"},
	{"id": "pxshadow", "kind": "colour", "default": "", "url": "pxshadow", "label": "Pixel look: text shadow color (empty: the palette's)"},
	{"id": "pxbg", "kind": "colour", "default": "", "url": "pxbg", "label": "Pixel look: panel color (empty: the palette's)"},
	{"id": "pxedge", "kind": "colour", "default": "", "url": "pxedge", "label": "Pixel look: border color (empty: the palette's)"},
	{"id": "transparent", "kind": "bool", "default": true, "url": "bg", "label": "Transparent background (off: a solid dark background)"},
	{"id": "layout", "kind": "choice", "default": "column", "url": "layout", "label": "Layout",
		"values": [["column", "One under the other"], ["row", "Side by side"]]},
	{"id": "slots", "kind": "choice", "default": "auto", "url": "slots", "label": "Party slots",
		"values": [["auto", "Automatic (by style)"], ["6x1", "A bar of six"], ["1x6", "A column of six"], ["3x2", "Three by two"], ["2x3", "Two by three"]]},
	{"id": "slot", "kind": "choice", "default": "auto", "url": "slot", "heading": "Team", "label": "Slot style",
		"values": [["auto", "The style's own"], ["capsule", "Capsule in the Pokémon's color"], ["card", "Card"], ["sticker", "Die-cut sticker"], ["tag", "Name tag"], ["playing", "Playing card"], ["portrait", "Pixel portrait card"], ["bowl", "Bowl"], ["art", "Big overlapping art"]]},
	{"id": "hero", "kind": "choice", "default": "off", "url": "hero", "label": "Nickname as big text",
		"values": [["off", "Off"], ["outline", "Thick outline"], ["shadow", "Drop shadow"], ["gradient", "Gradient fill"]]},
	{"id": "vertical", "kind": "bool", "default": false, "url": "vertical", "label": "Nickname written top to bottom"},
	{"id": "badges", "kind": "choice", "default": "gems", "url": "badges", "heading": "Progress", "label": "Badges",
		"values": [["gems", "Gems"], ["emblems", "Emblems (a silhouette until won)"], ["chips", "Chips with the number"]]},
	{"id": "grave", "kind": "choice", "default": "list", "url": "grave", "label": "Graveyard",
		"values": [["list", "A list"], ["wall", "Wall of the fallen (headstones)"]]},
	{"id": "lives", "kind": "choice", "default": "burst", "url": "lives", "label": "Lives counter shape (shown when the challenge has lives)",
		"values": [["burst", "Burst"], ["star", "Star"], ["diamond", "Diamond"], ["tile", "Tile"], ["heart", "Heart"]]},
	{"id": "screen", "kind": "choice", "default": "gba", "url": "screen", "heading": "Scene", "label": "Game frame",
		"values": [["gba", "One screen (GBA)"], ["ds", "Two screens (a second frame beside the webcam)"]]},
	{"id": "mirror", "kind": "bool", "default": false, "url": "mirror", "label": "Webcam on the left"},
	{"id": "cam", "kind": "choice", "default": "side", "url": "cam", "label": "Camera position",
		"values": [["side", "Beside the game"], ["top-left", "Over the game, top left"], ["top-right", "Over the game, top right"], ["bottom-left", "Over the game, bottom left"], ["bottom-right", "Over the game, bottom right"], ["off", "No camera frame"]]},
	{"id": "frame", "kind": "choice", "default": "over", "url": "frame", "label": "Your frame picture (frame.png of your own skin)",
		"values": [["over", "On top of our frame"], ["instead", "Instead of our frame (ours is hidden, the data panels stay)"]]},
	{"id": "title", "kind": "text", "default": "", "url": "title", "label": "Title (for example Soul Link Nuzlocke)"},
	{"id": "name", "kind": "text", "default": "", "url": "name", "label": "Name on the webcam plate"},
	{"id": "name2", "kind": "text", "default": "", "url": "name2", "label": "Second name on the plate (a collab)"},
	{"id": "cta", "kind": "text", "default": "", "url": "cta", "label": "Call-to-action band (for example Subscribe)"},
	{"id": "side", "kind": "choice", "default": "both", "url": "side", "label": "Whose game",
		"values": [["both", "Both players"], ["me", "Only mine"], ["partner", "Only my partner's"]]},
	{"id": "f_nick", "kind": "bool", "default": true, "url": "nick", "heading": "What the views show", "label": "Nicknames"},
	{"id": "f_level", "kind": "bool", "default": true, "url": "level", "label": "Levels"},
	{"id": "f_hp", "kind": "bool", "default": true, "url": "hp", "label": "HP bars"},
	{"id": "f_status", "kind": "bool", "default": true, "url": "status", "label": "Status (asleep, poisoned...)"},
	{"id": "f_area", "kind": "bool", "default": true, "url": "area", "label": "Areas (current, and where each Pokémon was met)"},
	{"id": "pn_progress", "kind": "bool", "default": true, "url": "pn_progress", "heading": "Panels (the combined view and the scene)", "label": "Progress: badges, time, deaths"},
	{"id": "pn_leaders", "kind": "bool", "default": true, "url": "pn_leaders", "label": "Gym Leaders under the badges (pixel look)"},
	{"id": "pn_lives", "kind": "bool", "default": true, "url": "pn_lives", "label": "Lives"},
	{"id": "pn_party", "kind": "bool", "default": true, "url": "pn_party", "label": "Parties"},
	{"id": "pn_links", "kind": "bool", "default": true, "url": "pn_links", "label": "Soul Link pairs"},
	{"id": "pn_grave", "kind": "bool", "default": true, "url": "pn_grave", "label": "Graveyard"},
	{"id": "show_room", "kind": "bool", "default": false, "url": "", "heading": "Privacy", "label": "Show the room code (everyone watching can read it)"},
	{"id": "show_names", "kind": "bool", "default": false, "url": "", "label": "Show names for the players (the two names below)"},
	{"id": "show_achievement", "kind": "bool", "default": false, "url": "", "heading": "Achievements", "label": "Show my last achievement"},
]

var values := {}
var enabled := false # the master switch: nothing is served while false
# Pokélink themes: the server also answers a Pokélink v2 browser source's WebSocket on "/" (obs_server.gd). Off by default;
# no row in CATALOG (it is not a URL parameter of the page); its switch and addresses are the Pokélink section of the OBS page.
var pokelink := false
var local_theme := false # also let a Pokélink theme saved as a file on this device read the feed (its origin is "null"); off by default
var port := DEFAULT_PORT
var name_me := ""
var name_partner := ""
# "Prepare OBS": obs-websocket's port, the camera picked ("" = No camera; its device value and its shown name), the canvas shape and the
# Pokélink theme address. The WebSocket password is NOT here: nothing in portal.cfg is a secret, so it lives in memory only (obs_control.gd ws_password).
var ws_port := WS_PORT_DEFAULT
var cam_device := ""
var cam_name := ""
var setup_format := FORMAT_DEFAULT
var theme_url := ""
# The stream view's mix: a Pokelink theme (obs_themes.gd) in each player's slot ("" = our own team)
var theme_me := ""
var theme_partner := ""


func _init() -> void:
	for e in CATALOG:
		values[e.id] = e.default


func value(id: String) -> Variant:
	return values[id]


func set_value(id: String, v: Variant) -> void:
	for e in CATALOG:
		if e.id == id:
			values[id] = _clean(e, v)


## Choosing a skin: a built-in one writes its bundle into the options it sets (so the settings page shows them and the URL needs only
## `skin=`); a streamer's own skin keeps the options as they are and only adds its stylesheet. An unknown value becomes the default skin.
func set_skin(name: Variant) -> void:
	var n: String = name if (name is String and (SKINS.has(name) or skin_name_ok(name))) else "default"
	values["skin"] = n
	if SKINS.has(n):
		for id in SKIN_BUNDLED:
			values[id] = SKINS[n][id]


## What the page uses for an option when the URL does not carry it: the built-in skin's value, else the default
func base(e: Dictionary) -> Variant:
	var sk: String = values["skin"]
	return SKINS[sk][e.id] if (SKINS.has(sk) and SKIN_BUNDLED.has(e.id)) else e.default


## The colours the streamer panel draws with under the options as they stand now (panel_colours)
func panel_look() -> Dictionary:
	return panel_colours(values["skin"], values["palette"], values["look"] == "pixel" or values["style"] == "pixel")


static func clean_port(v: Variant) -> int:
	var p := int(v) if (v is int or v is float) else DEFAULT_PORT
	return p if p >= PORT_MIN and p <= PORT_MAX else DEFAULT_PORT


## The streamer's own text: control characters become spaces, runs of spaces fold, at most TEXT_MAX characters
static func clean_text(v: Variant) -> String:
	var s := str(v) if v is String else ""
	var out := ""
	var space := false
	for ch in s:
		var u := ch.unicode_at(0)
		if u < 32 or u == 127 or ch == " " or ch == "	":
			space = true
			continue
		if space and out != "":
			out += " "
		space = false
		out += ch
	return out.left(TEXT_MAX)


## A colour typed in the editor: 6 hex digits (a leading # is allowed), lower case; anything else is "" (the palette's own colour)
static func clean_colour(v: Variant) -> String:
	var s := str(v).strip_edges().trim_prefix("#").to_lower() if v is String else ""
	return s if (s.length() == 6 and s.is_valid_hex_number(false)) else ""


## obs-websocket's port: any port a program can listen on, else its default
static func clean_ws_port(v: Variant) -> int:
	var p := int(v) if (v is int or v is float) else WS_PORT_DEFAULT
	return p if p >= 1 and p <= 65535 else WS_PORT_DEFAULT


## One line of text without control characters, at most `max` characters (a camera's device value or name)
static func clean_line(v: Variant, max: int) -> String:
	var s := str(v) if v is String else ""
	var out := ""
	for ch in s:
		if ch.unicode_at(0) >= 32 and ch.unicode_at(0) != 127:
			out += ch
	return out.left(max)


## The Pokélink theme address: http or https only, no spaces, at most THEME_URL_MAX characters; anything else is "" (no theme)
static func clean_theme_url(v: Variant) -> String:
	var s := clean_line(v, THEME_URL_MAX + 1).strip_edges()
	if s.length() > THEME_URL_MAX or s.contains(" ") or not (s.begins_with("http://") or s.begins_with("https://")):
		return ""
	return s


static func clean_name(v: Variant) -> String:
	var s := str(v) if v is String else ""
	return s.strip_edges().left(20)


## The URL parameters that differ from the web page's defaults: "style=modern&scale=2". The view comes from the path.
func query(only_side := "") -> String:
	var parts: Array[String] = []
	for e in CATALOG:
		if e.url == "":
			continue
		var v: Variant = values[e.id]
		if e.id == "transparent":
			if v == false:
				parts.append("bg=solid")
			continue
		if e.id == "side" and only_side != "":
			v = only_side
		if e.kind == "text" or e.kind == "colour":
			if v != "":
				parts.append("%s=%s" % [e.url, str(v).uri_encode()])
			continue
		if v != base(e) or (e.id == "side" and only_side != ""):
			parts.append("%s=%s" % [e.url, str(v).to_lower() if v is bool else str(v)])
	return "&".join(parts)


## The address of a Pokélink theme: Pokélink's own hosted page, told to read this computer's server. `sides` are "me" and/or
## "partner"; the user names are the ones the feed uses (PL.username), so a theme's `users` list matches the messages.
func pokelink_url(theme: String, sides: Array) -> String:
	var users: Array[String] = []
	for s in sides:
		users.append(PL.username(s, self).uri_encode())
	return "%s/v2/themes/%s/?server=%s&port=%d&users=%s&useLocalSprites=true" % [POKELINK_SITE, theme, HOST, port, ",".join(users)]


## A theme address of Pokelink's site: the theme's id, else ""
static func pokelink_theme_of(url: String) -> String:
	if not url.begins_with(POKELINK_SITE + "/"):
		return ""
	var at := url.find("/themes/")
	if at < 0:
		return ""
	return url.substr(at + 8).split("?")[0].split("/")[0]


## What goes into the slots (obs_setup.gd place): nothing of Pokelink's while the switch is off
func picks() -> Dictionary:
	return {"me": theme_me if pokelink else "", "partner": theme_partner if pokelink else ""}


## The addresses of those sources ("" = none)
func pick_urls() -> Dictionary:
	var p := picks()
	var out := {}
	for side in p:
		out[side] = pokelink_url(p[side], [side]) if p[side] != "" else ""
	return out


## The refusal the server kept (obs_server.gd ws_last_refusal: {why, detail}) in words; "" when there is none
static func pokelink_refusal(r: Dictionary) -> String:
	if r.is_empty():
		return ""
	var L := labels()
	var key := "pokelink_r_" + str(r.get("why", ""))
	if not L.has(key):
		return ""
	var detail := str(r.get("detail", ""))
	return (L[key] % detail) if L[key].contains("%s") else L[key]


## The URL of a view on this device
func url(view: String) -> String:
	var q := query()
	return "http://%s:%d/view/%s%s" % [HOST, port, view, "?" + q if q != "" else ""]


## The vertical scene: the scene's address with `format=vertical` (the landscape scene carries no format: it is the default)
func url_vertical() -> String:
	var q := query()
	return "http://%s:%d/view/scene?format=%s%s" % [HOST, port, FORMAT_VERTICAL, "&" + q if q != "" else ""]


## A hand-edited cfg: an unknown value is replaced by the default
func load_from(cfg: ConfigFile) -> void:
	for e in CATALOG:
		values[e.id] = _clean(e, cfg.get_value(SECTION, e.id, e.default))
	var en: Variant = cfg.get_value(SECTION, "enabled", false)
	enabled = en is bool and en
	var pl: Variant = cfg.get_value(SECTION, "pokelink", false)
	pokelink = pl is bool and pl
	var lt: Variant = cfg.get_value(SECTION, "local_theme", false)
	local_theme = lt is bool and lt
	port = clean_port(cfg.get_value(SECTION, "port", DEFAULT_PORT))
	name_me = clean_name(cfg.get_value(SECTION, "name_me", ""))
	name_partner = clean_name(cfg.get_value(SECTION, "name_partner", ""))
	ws_port = clean_ws_port(cfg.get_value(SECTION, "ws_port", WS_PORT_DEFAULT))
	cam_device = clean_line(cfg.get_value(SECTION, "cam_device", ""), 400)
	cam_name = clean_line(cfg.get_value(SECTION, "cam_name", ""), 120)
	setup_format = cfg.get_value(SECTION, "setup_format", FORMAT_DEFAULT) if cfg.get_value(SECTION, "setup_format", FORMAT_DEFAULT) in [FORMAT_DEFAULT, FORMAT_VERTICAL] else FORMAT_DEFAULT
	theme_url = clean_theme_url(cfg.get_value(SECTION, "theme_url", ""))
	var tm: Variant = cfg.get_value(SECTION, "theme_me", "")
	theme_me = tm if ObsThemes.offered(tm) else ""
	var tp: Variant = cfg.get_value(SECTION, "theme_partner", "")
	theme_partner = tp if ObsThemes.offered(tp) else ""
	# A Pokelink address saved in the old single field covered the whole canvas: that theme moves into both players' slots (one that is not
	# offered leaves our own teams). Any other address stays as it was.
	var old := pokelink_theme_of(theme_url)
	if old != "":
		if ObsThemes.offered(old) and not cfg.has_section_key(SECTION, "theme_me") and not cfg.has_section_key(SECTION, "theme_partner"):
			theme_me = old
			theme_partner = old
		theme_url = ""


func save_to(cfg: ConfigFile) -> void:
	for id in values:
		cfg.set_value(SECTION, id, values[id])
	cfg.set_value(SECTION, "enabled", enabled)
	cfg.set_value(SECTION, "pokelink", pokelink)
	cfg.set_value(SECTION, "local_theme", local_theme)
	cfg.set_value(SECTION, "theme_me", theme_me)
	cfg.set_value(SECTION, "theme_partner", theme_partner)
	cfg.set_value(SECTION, "port", port)
	cfg.set_value(SECTION, "name_me", name_me)
	cfg.set_value(SECTION, "name_partner", name_partner)
	cfg.set_value(SECTION, "ws_port", ws_port)
	cfg.set_value(SECTION, "cam_device", cam_device)
	cfg.set_value(SECTION, "cam_name", cam_name)
	cfg.set_value(SECTION, "setup_format", setup_format)
	cfg.set_value(SECTION, "theme_url", theme_url)


static func _clean(e: Dictionary, v: Variant) -> Variant:
	if e.kind == "bool":
		return v if v is bool else e.default
	if e.kind == "text":
		return clean_text(v)
	if e.kind == "colour":
		return clean_colour(v)
	if e.kind == "skin":
		return v if (v is String and (SKINS.has(v) or skin_name_ok(v))) else e.default
	for pair in e.values:
		if typeof(pair[0]) == typeof(v) and pair[0] == v: # a hand-edited cfg may hold any type
			return v
	return e.default
