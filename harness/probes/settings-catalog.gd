# SPDX-License-Identifier: GPL-3.0-or-later

# probe: what the release OFFERS and what the portal SENDS, per game family, as a golden file for the option scenarios.
# For each family (bpee, bpre, bpge = English Emerald, FireRed, LeafGreen; rr41 = Radical Red) it builds a Settings the way main.gd does
# (record's `lacks`, hack scopes, unavailable, together slot, cheat mode on, BetaScope on) and, for every live option the
# screen lists and supports (not hidden, not owned by the hack), lists the values a player can pick. For every non-default value it sets
# the option on a fresh Settings and records the DIFFERENCE between the portal's call for it (for_client: rules, convenience, cheats, free_mode)
# and the portal's call for all defaults: the exact table entries Portal.rules_call / Portal.options_call would send.
# Run: godot --headless --path portal/project --script <this file> -- --out=<json file>
# Output (JSON): { family: { "keys": { id: { group, page, kind, default, alts: [ {value, rules: {..}, convenience: {..}, cheats: {..}, free_mode?} ] } },
#                            "lacks": [..], "unoffered": { id: why } } }
extends SceneTree

const BetaScope := preload("res://beta_scope.gd")
const Portal := preload("res://portal.gd")
const Settings := preload("res://settings.gd")
const RomHacks := preload("res://rom_hacks.gd")
const RomLibrary := preload("res://rom_library.gd")
const HackCfg := preload("res://hack_cfg.gd")

const FAMILIES := {"bpee": ["BPEE", 0], "bpre": ["BPRE", 0], "bpge": ["BPGE", 0], "rr41": ["rr41", 0]}


func _init() -> void:
	var out_path := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out_path = arg.trim_prefix("--out=")
	var all := {}
	for fam in FAMILIES:
		all[fam] = family(fam)
	var text := JSON.stringify(all, " ")
	if out_path != "":
		var f := FileAccess.open(out_path, FileAccess.WRITE)
		f.store_string(text)
		f.close()
	print("catalog families=%d" % all.size())
	quit(0)


func record_of(fam: String) -> Dictionary:
	if fam == "rr41":
		for h in RomHacks.HACKS:
			if str(h.id) == "rr41":
				return {"rec": h, "hack": true}
		return {}
	for r in RomLibrary.SUPPORTED:
		if str(r.code) == str(FAMILIES[fam][0]) and int(r.revision) == int(FAMILIES[fam][1]):
			return {"rec": r, "hack": false}
	return {}


func lacks_of(g: Dictionary) -> Array:
	var out: Array = g.rec.get("lacks", []).duplicate()
	if g.hack:
		for id in Settings.FRLG_ONLY:
			if id == "siblings" and Settings.SIBLINGS_OK.has(str(g.rec.get("id", ""))):
				continue
			if not out.has(id):
				out.append(id)
	return out


func fresh(g: Dictionary) -> Settings:
	var s := Settings.new()
	s.cheats_activated = true
	s.kind = Settings.KIND_TOGETHER
	s.lacks = lacks_of(g)
	var hack_id: String = str(g.rec.id) if g.hack else ""
	s.scopes = Settings.scope_of(str(g.rec.code), hack_id)
	s.game_name = str(g.rec.name)
	s.unavailable = s.with_slot_limits(Settings.unavailable_for(str(g.rec.code), g.hack, hack_id))
	s._set_pair_only()
	return s


func offered(s: Settings, id: String) -> bool:
	var e := s.entry(id)
	if e.is_empty() or not e.live:
		return false
	if HackCfg.KEYS.has(id):
		return false
	return s.is_listed(id) and s.support_of(id).supported and not s.is_owned(id) and not s.is_hidden(id)


func alt_values(of: Variant, e: Dictionary) -> Array: # `of`: the game's Settings, some values exist on one game only
	match str(e.kind):
		"bool":
			return [not bool(e.default)]
		"choice":
			var out := []
			for v in of.offered_values(e):
				if v[0] != e.default:
					out.append(v[0])
			return out
		"number":
			var out := []
			for v in [e.get("min", 0), e.get("max", 0)]:
				if v != e.default and not out.has(v):
					out.append(v)
			return out
	return []


func diff(base: Dictionary, now: Dictionary) -> Dictionary:
	var d := {}
	for k in now:
		if not base.has(k) or base[k] != now[k]:
			d[k] = now[k]
	return d


func family(fam: String) -> Dictionary:
	var g := record_of(fam)
	var res := {"keys": {}, "lacks": [], "unoffered": {}}
	if g.is_empty():
		return res
	res.lacks = lacks_of(g)
	var base_s := fresh(g)
	var base := base_s.for_client()
	for e in base_s.catalog:
		if not e.live:
			continue
		if not offered(base_s, str(e.id)):
			res.unoffered[str(e.id)] = str(base_s.support_of(str(e.id)).kind) + ("/hidden" if base_s.is_hidden(str(e.id)) else "")
			continue
		var alts := []
		for v in alt_values(base_s, e):
			var s := fresh(g)
			s.values[e.id] = v
			var fc := s.for_client()
			var a := {"value": v, "rules": diff(base.rules, fc.rules), "convenience": diff(base.options.convenience, fc.options.convenience),
				"cheats": diff(base.options.cheats, fc.options.cheats)}
			if fc.options.free_mode != base.options.free_mode:
				a["free_mode"] = fc.options.free_mode
			a["rules_call"] = Portal.rules_call(a.rules)
			a["options_call"] = Portal.options_call({"convenience": a.convenience, "cheats": a.cheats, "free_mode": fc.options.free_mode})
			alts.append(a)
		res.keys[str(e.id)] = {"group": str(e.group), "page": str(e.page), "kind": str(e.kind), "default": e.default, "owner": str(e.owner), "alts": alts}
	return res
