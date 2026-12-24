# SPDX-License-Identifier: GPL-3.0-or-later

## How big the UI is on a device. The project stretches a 720x480 canvas to the window ("canvas_items", "expand"); the window's
## content scale factor then sets how many screen pixels one UI unit takes. The theme's numbers (body text 16 units, buttons 56,
## headings 24) are designed for one unit = one dp (1/160 inch, as Android counts), so that is the rule on a phone or tablet: px_per_unit = the density (dpi / 160) times the "UI size" setting, rounded to the nearest 0.5 so that a font pixel (2 units:
## the pixel font is drawn at 2x its 8 px base) is a whole number of device pixels. The 720x480 base no longer decides the size: a phone
## held upright shows 360-430 units across , sideways 800-960 x 360-432, a 10"
## tablet 800 x 1280. Android's own "display size" setting changes densityDpi, so it keeps working.
## A PC window has its own rule, desktop_factor: the UI keeps one size in screen pixels per unit (DESKTOP_PX_PER_UNIT,
## times the "UI size" setting) multiplied by the monitor's density (dpi / 96), instead of growing with the window. Without it a
## 1920x1080 window would scale x2.25 (853x480 units shown) and every screen would scroll.
## Screens choose their layout by the size class of what they show (size_class), not by the kind of device.
extends RefCounted

const DESIGN := Vector2(720, 480) # project.godot's viewport size
const DP_PER_UNIT := 1.0 # a handheld: one UI unit is about one dp
const PX_STEP := 0.5 # handheld pixels per unit come in steps of 0.5: the 2-unit font pixel is then whole device pixels
const SIZE_SMALL := 0.75 # the "UI size" multipliers of Small and Large (Settings.UI_SIZES holds the same numbers; Normal is 1.0)
const SIZE_LARGE := 1.5
const SMALL_FLOOR := 1.0 # Small never goes under 1 device pixel per unit
const NORMAL_FLOOR := 2.0 # Normal never drops under 2.0 px per unit to be distinct from Large: the touch keys' layout is not made for the 480-unit
                          # wide view that 1.5 gives a 720 px phone (tests/ui check game_screen_per_class), so there Normal and Large stay equal
const MIN_PX_PER_UNIT := 0.5 # the smallest step (a very low density, or a tiny window)
const HANDHELD_MIN_UNITS := 320.0 # the short side of a handheld never shows fewer units than this (Android's own smallest phone width
                                  # in dp): the rounding up and the "UI size" setting stop there
const DESKTOP_PX_PER_UNIT := 1.0 # a PC: one UI unit is one screen pixel at 96 dpi (x2 at 192 dpi ...): the pixel font (2x its 8 px base) is crisp
const DESKTOP_DPI := 96.0 # the density a PC reports when it reports none
const DESKTOP_MIN_UNITS := Vector2(1366, 768) # the UI never shows fewer units than this when the window has the pixels (so the screens fit without scrolling)
const TV_LINES := 1080.0 # a television shows one pixel per unit at this many lines (before the "UI size" setting)
const DESKTOP_MIN_FACTOR := 0.1 # a PC window can be 4K or more: the floor stops a broken report from making the UI microscopic

# The width classes (Material 3 window size classes), by the width the screen shows in units: [name, from]. And "short" below
# SHORT_BELOW units of height (a phone held sideways).
const COMPACT := "compact"
const MEDIUM := "medium"
const EXPANDED := "expanded"
const LARGE := "large"
const XLARGE := "xlarge"
const WIDTH_CLASSES: Array = [[COMPACT, 0.0], [MEDIUM, 600.0], [EXPANDED, 840.0], [LARGE, 1200.0], [XLARGE, 1600.0]]
const SHORT_BELOW := 480.0


## x rounded to the nearest step of 0.5 (2.25 -> 2.5, 2.2 -> 2.0)
static func round_half(x: float) -> float:
	return roundf(x / PX_STEP) * PX_STEP


## The three "UI size" steps on a phone or tablet, in device pixels per UI unit: {small, normal, large}. Each is density x its setting
## multiplier (SIZE_SMALL, 1.0, SIZE_LARGE), in steps of 0.5; large never shows fewer than HANDHELD_MIN_UNITS on the short side. On a
## 360 dp phone at 3.0 dp/px that limit holds "Large" and "Normal" at the same 3.0 (they looked identical), so Large stays as it is
## and Normal goes one step below it, Small one step below Normal (never under SMALL_FLOOR, and Normal never under NORMAL_FLOOR): three distinct sizes, evenly spaced.
static func handheld_steps(window_px: Vector2, density: float) -> Dictionary:
	var room := floorf(minf(window_px.x, window_px.y) / HANDHELD_MIN_UNITS / PX_STEP) * PX_STEP
	var large := maxf(minf(round_half(density * DP_PER_UNIT * SIZE_LARGE), room), MIN_PX_PER_UNIT)
	var normal := maxf(minf(round_half(density * DP_PER_UNIT), large), MIN_PX_PER_UNIT)
	if normal >= large and large - PX_STEP >= NORMAL_FLOOR: # held at Large's limit: one step below it (a 720 px phone cannot: see NORMAL_FLOOR)
		normal = large - PX_STEP
	var small := maxf(minf(round_half(density * DP_PER_UNIT * SIZE_SMALL), normal - PX_STEP), minf(SMALL_FLOOR, normal))
	return {"small": small, "normal": normal, "large": large}


## Device pixels per UI unit on a phone or tablet: density (dpi / 160) x DP_PER_UNIT x size_mult (the "UI size" setting), in steps of
## 0.5; the three settings' own multipliers (SIZE_SMALL, 1.0, SIZE_LARGE) take handheld_steps; any other multiplier takes the plain
## rule: never so many that the short side shows fewer than HANDHELD_MIN_UNITS (then the step below that limit), never under 0.5.
static func handheld_px_per_unit(window_px: Vector2, density: float, size_mult := 1.0) -> float:
	for k in [["small", SIZE_SMALL], ["normal", 1.0], ["large", SIZE_LARGE]]:
		if is_equal_approx(size_mult, k[1]):
			return handheld_steps(window_px, density)[k[0]]
	var wanted := round_half(density * DP_PER_UNIT * size_mult)
	var room := floorf(minf(window_px.x, window_px.y) / HANDHELD_MIN_UNITS / PX_STEP) * PX_STEP
	return maxf(minf(wanted, room), MIN_PX_PER_UNIT)


## How big the touch keys are drawn sideways relative to the units of the UI size in use: at Large a unit is bigger on the
## screen, so the keys shrink in units to keep the device size they have at Normal (never bigger than at Normal: Small keeps its units).
## Upright it is 1: the keys keep their own room under the picture.
static func key_comp(window_px: Vector2, density: float, size_mult := 1.0) -> float:
	if density <= 0.0 or window_px.x <= window_px.y:
		return 1.0
	return clampf(handheld_steps(window_px, density).normal / handheld_px_per_unit(window_px, density, size_mult), 0.5, 1.0)


## The content scale factor (1.0 = the project's own 720x480 fit) for a handheld window of window_px pixels on a screen of this density
## (density = dpi / 160; 0 or less = unknown, no change). No upper clamp: a phone upright is zoomed in past the 720-unit fit.
static func factor(window_px: Vector2, density: float, size_mult := 1.0) -> float:
	if density <= 0.0 or window_px.x <= 0.0 or window_px.y <= 0.0:
		return 1.0
	var base := minf(window_px.x / DESIGN.x, window_px.y / DESIGN.y)
	return handheld_px_per_unit(window_px, density, size_mult) / base


## The size of the UI, in its own units, that a handheld window of window_px pixels shows (what get_viewport_rect.size will be).
static func logical_size(window_px: Vector2, density: float, size_mult := 1.0) -> Vector2:
	var s := minf(window_px.x / DESIGN.x, window_px.y / DESIGN.y) * factor(window_px, density, size_mult)
	return window_px / s


## Applies the factor to a window; call it again when the window changes size (a phone turned over) or the UI size changes.
static func apply(window: Window, window_px: Vector2, density: float, size_mult := 1.0) -> void:
	var f := factor(window_px, density, size_mult)
	if not is_equal_approx(window.content_scale_factor, f):
		window.content_scale_factor = f


## At a window size that is not a whole multiple of the design, a line of text often lands exactly on half a pixel; the hard pixel filter
## then rounds each letter by the noise of its own sum, and letters hop up or down along the line (and a box can lose its top edge). A
## shift of the whole picture far too small to see makes every such half round the same way.
const OFF_THE_HALF := Vector2(0.03, 0.03) # window pixels: well over the float noise, well under what a filter shows

static func level_text(window: Window) -> void:
	window.global_canvas_transform = Transform2D(0.0, OFF_THE_HALF)


## The device's density: Android's densityDpi / 160, which follows the user's "display size" setting too.
static func device_density() -> float:
	if fake.has("dpi"):
		return float(fake.dpi) / 160.0
	return float(DisplayServer.screen_get_dpi()) / 160.0


## The layout class of a view of `view` units (get_viewport_rect.size): {width: COMPACT.. XLARGE, short: height < 480 units}.
## Screens read this for their layout; is_handheld answers only what the device can do (hotspot, scanner, touch keys).
static func size_class(view: Vector2) -> Dictionary:
	var width: String = COMPACT
	for c in WIDTH_CLASSES:
		if view.x >= c[1]:
			width = c[0]
	return {"width": width, "short": view.y < SHORT_BELOW}


## True for a width class at least as wide as `at_least` (size_class(view).width compared by its order in WIDTH_CLASSES)
static func wide_as(view: Vector2, at_least: String) -> bool:
	var names: Array = WIDTH_CLASSES.map(func(c): return c[0])
	return names.find(size_class(view).width) >= names.find(at_least)


# ---- PC window -----------------------------------------------------------------------------------------------

## The monitor's density relative to 96 dpi: the larger of dpi / 96 and the OS scale factor (Windows and macOS report both for the
## same setting, so they are not multiplied), 1.0 when the system reports neither.
static func desktop_density(dpi: float, os_scale: float) -> float:
	var d := dpi / DESKTOP_DPI if dpi > 0.0 else 0.0
	return maxf(d, os_scale) if maxf(d, os_scale) > 0.0 else 1.0


## Screen pixels per UI unit on a PC window: DESKTOP_PX_PER_UNIT * density * size_mult (size_mult: the "UI size" setting), but never so
## many that the window shows fewer than DESKTOP_MIN_UNITS (a 1366x768 screen at 144 dpi would show 910x512), and never fewer than
## one pixel per unit (or the wanted size if that is smaller): a window too small for 1280 legible units just shows less.
static func desktop_px_per_unit(window_px: Vector2, density: float, size_mult := 1.0) -> float:
	var wanted := DESKTOP_PX_PER_UNIT * density * size_mult
	var room := minf(window_px.x / DESKTOP_MIN_UNITS.x, window_px.y / DESKTOP_MIN_UNITS.y)
	return maxf(minf(wanted, room), minf(wanted, 1.0))


## The content scale factor of a PC window (never zoomed in past the project's own scale: a small window keeps the base scale it always had)
static func desktop_factor(window_px: Vector2, density: float, size_mult := 1.0) -> float:
	if window_px.x <= 0.0 or window_px.y <= 0.0:
		return 1.0
	var base := minf(window_px.x / DESIGN.x, window_px.y / DESIGN.y)
	return clampf(desktop_px_per_unit(window_px, density, size_mult) / base, DESKTOP_MIN_FACTOR, 1.0)


## The size of the UI, in units, that a PC window of window_px pixels shows
static func desktop_logical_size(window_px: Vector2, density: float, size_mult := 1.0) -> Vector2:
	var s := minf(window_px.x / DESIGN.x, window_px.y / DESIGN.y) * desktop_factor(window_px, density, size_mult)
	return window_px / s


static func apply_desktop(window: Window, window_px: Vector2, density: float, size_mult := 1.0) -> void:
	var f := desktop_factor(window_px, density, size_mult)
	if not is_equal_approx(window.content_scale_factor, f):
		window.content_scale_factor = f


static func desktop_density_now() -> float:
	var d := desktop_density(float(DisplayServer.screen_get_dpi()), DisplayServer.screen_get_scale())
	if fake.has("dpi"):
		d = desktop_density(float(fake.dpi), float(fake.get("os_scale", 0.0)))
	return maxf(d, tv_density(screen_px())) if is_tv() else d


## The least density of a television: its dpi says how close its pixels are, not how far the sofa is, so the UI keeps the same share of
## the picture at any resolution (one unit is one pixel at 1080 lines, two at 2160)
static func tv_density(px: Vector2) -> float:
	return minf(px.x, px.y) / TV_LINES


## A television, or a monitor used as one: Steam's big picture mode (or a docked Steam Deck) on a screen bigger than the Deck's own
static func is_tv() -> bool:
	var px := screen_px()
	return is_console() and minf(px.x, px.y) > 0.0 and not small_screen(px)


static func screen_px() -> Vector2:
	return window_px() if not fake.is_empty() else Vector2(DisplayServer.screen_get_size())


# A PC played like a console: Steam's own mark for a Steam Deck or its big picture mode, or a whole screen no bigger than a Steam Deck's
# (1280x800). It only decides the UI size a new player starts with; the PC rule of the scale stays. The checks force it like the one below.
static var console_forced := -1


static func is_console() -> bool:
	if console_forced >= 0:
		return console_forced == 1
	if not fake.is_empty(): # a faked device says what it is; the real screen under it says nothing
		return float(fake.get("console", 0)) > 0.0
	for mark in ["SteamDeck", "SteamGamepadUI", "SteamTenfoot"]:
		if OS.get_environment(mark) == "1":
			return true
	return small_screen(Vector2(DisplayServer.screen_get_size()))


static func small_screen(px: Vector2) -> bool:
	return px.x > 0.0 and px.y > 0.0 and maxf(px.x, px.y) <= 1280.0 and minf(px.x, px.y) <= 800.0


# A phone or tablet: what the device can do and how its scale is computed (the hotspot, the QR scanner, the touch keys, the UI size
# rule). Not for layout: a screen's layout follows size_class. The checks can force it with `handheld_forced` = 1 to build a
# tablet's screens on a PC, 0 for a PC, -1 = what the platform says.
static var handheld_forced := -1


static func is_handheld() -> bool:
	if handheld_forced >= 0:
		return handheld_forced == 1
	return fake.handheld == 1 if fake.has("handheld") else OS.has_feature("mobile")


# ---- check-only device faking (portal/shots.mjs, the screenshot tool) ---------------------------------------------------------
# COOP_UI_FAKE="dpi=420,handheld=1" (or "dpi=120,os_scale=1.25,handheld=0") makes a window on a PC take a phone's or a monitor's
# scale and layouts: the density the OS would report (Android's densityDpi, or Windows' 96 x its scaling), its OS scale factor and
# whether it is a phone or tablet. Read once here, the only place; the real app never sets it, and without it nothing changes.
static var fake: Dictionary = parse_fake(OS.get_environment("COOP_UI_FAKE"))


## The window's pixel size: the real one, or the faked "w=...,h=..." (a --headless measure run has no window to ask)
## window: a seat's own (nested) window when several seats share the process; omitted or the root, the OS window as always
static func window_px(window: Window = null) -> Vector2:
	if fake.has("w") and fake.has("h"):
		return Vector2(float(fake.w), float(fake.h))
	if window != null and window != (Engine.get_main_loop() as SceneTree).root:
		return Vector2(window.size)
	return Vector2(DisplayServer.window_get_size())


static func parse_fake(text: String) -> Dictionary:
	var out := {}
	for part in text.split(",", false):
		var kv := part.split("=")
		if kv.size() == 2 and kv[0].strip_edges() in ["dpi", "os_scale", "handheld", "console", "w", "h"] and kv[1].strip_edges().is_valid_float():
			out[kv[0].strip_edges()] = float(kv[1]) if kv[0].strip_edges() != "handheld" else int(kv[1])
	return out
