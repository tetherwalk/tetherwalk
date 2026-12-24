# SPDX-License-Identifier: GPL-3.0-or-later

## What changed, told once to who updated: one short card over the lobby, with a link to the full list. A first install never sees it.
## A player from before is told apart by the alpha notice (beta_notice.gd), which every published version showed at its first start:
## already seen = an update; not seen = a newcomer, marked here so the card never comes. ONE flag, [portal] `whats_new` = the NEWS
## number last shown. For a release with news: raise NEWS and rewrite body() (four lines at most, only what is true in that build).
## Suppressed like the alpha notice: joining guest, open game, headless run or faked device (unless force_headless / COOP_WHATS_NEW).
extends RefCounted

const UI := preload("res://ui.gd")
const Lang := preload("res://lang.gd")
const BetaNotice := preload("res://beta_notice.gd")
const ReportLink := preload("res://report_link.gd")

const KEY := "whats_new"
const NEWS := "1" # the version after 0.1.0-alpha.2, the first one with this card
const LIST_URL := "https://github.com/" + ReportLink.REPO + "/blob/main/CHANGELOG.md"

static var force_headless := false # the checks that show the card on purpose set this


static func mark(cfg: ConfigFile) -> void:
	cfg.set_value("portal", KEY, NEWS)


## Whether this device used an earlier version and has not been told yet. Ask before the alpha notice marks itself.
static func due(cfg: ConfigFile) -> bool:
	return BetaNotice.seen(cfg) and str(cfg.get_value("portal", KEY, "")) != NEWS


static func body() -> String:
	return Lang.t("When joining fails, the app shows numbered steps for that case. A \"We are stuck\" page in the game's Menu lists things to try.\nA game or a patch can be added straight from a .zip file.\nFixed: a duel or a pair battle in Radical Red no longer leaves you a tile away, and on Linux a wireless keyboard no longer counts as a controller.\nShared saves need the same version on both devices.").replace("\n", "\n\n") # a gap between the lines: on a phone each one takes several


static func open(owner: Node) -> Control:
	return UI.choice(Lang.t("What's new"), body(), [
		{"text": Lang.t("OK"), "kind": "primary", "cancel": true, "name": "ok"},
		{"text": Lang.t("Full list"), "name": "full_list", "on": func(): OS.shell_open(LIST_URL)},
	], {"name": "whats_new_dialog", "owner": owner})


## The lobby's one call: opens the card when it is due (true: the caller saves cfg). A newcomer is only marked.
static func offer(cfg: ConfigFile, owner: Node, in_game := false) -> bool:
	if in_game:
		return false
	if not BetaNotice.seen(cfg):
		mark(cfg) # the alpha notice saves cfg when it shows
		return false
	if not due(cfg) or (not force_headless and OS.get_environment("COOP_WHATS_NEW") == "" and (DisplayServer.get_name() == "headless" or OS.get_environment("COOP_UI_FAKE") != "")):
		return false
	mark(cfg)
	open(owner)
	return true
