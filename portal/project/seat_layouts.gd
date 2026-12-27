# SPDX-License-Identifier: GPL-3.0-or-later

## Spike: where each seat goes in the one window. Pure functions, no nodes: they return one
## Rect2 per seat (in window pixels; an empty rect = the seat is not shown but keeps running). The shell applies them to its seat views
## (a SubViewportContainer each), so every layout and every switch between them is only a change of rectangles: nothing is re-created.
## 
## Three layout families serve three needs:
## - split(view, n): the window divided into n equal views (side by side / stacked for two, the three-way split for the trio);
## - one_view(view, n, insets): player 1's picture as large as fits, and a small view for each seat that needs its own screen
## ;
## - the pair battle of One view is split(view, 2) (or 3 with the trio), so it is the same function.
extends RefCounted

const GBA := Vector2(240, 160)
const RATIO := 1.5
const COLUMN_KEEP := 0.85 # the side column is used when player 1 keeps at least this share of the scale it has alone
const INSET_MIN_W := 480.0 # an inset is at least x2 (480x320) when it sits in a column
const CORNER_SHARE := 0.3 # a corner inset is this share of the window's width ...
const CORNER_MIN_W := 360.0 # ... and never under x1.5 ...
const CORNER_MAX_W := 480.0 # ... nor over x2
const MARGIN := 8.0


## The GBA scale a rect of this size gives the picture (as large as fits, centred: game_layout.gd without touch keys)
static func pic_scale(size: Vector2) -> float:
	return minf(size.x / GBA.x, size.y / GBA.y)


## n equal views. Two: side by side when the window is at least 3:2, else stacked. Three: of three
## columns, three rows and a 2+1 grid (two on top, one centred below), the one whose smallest picture is largest.
static func split(view: Vector2, n: int, orient := "auto") -> Array:
	if n <= 1:
		return [Rect2(Vector2.ZERO, view)]
	if n == 2:
		var side := orient == "side" or (orient == "auto" and view.x / view.y >= RATIO)
		if side:
			return [Rect2(0, 0, view.x / 2.0, view.y), Rect2(view.x / 2.0, 0, view.x / 2.0, view.y)]
		return [Rect2(0, 0, view.x, view.y / 2.0), Rect2(0, view.y / 2.0, view.x, view.y / 2.0)]
	var cands := {
		"columns": [Rect2(0, 0, view.x / 3.0, view.y), Rect2(view.x / 3.0, 0, view.x / 3.0, view.y), Rect2(2.0 * view.x / 3.0, 0, view.x / 3.0, view.y)],
		"rows": [Rect2(0, 0, view.x, view.y / 3.0), Rect2(0, view.y / 3.0, view.x, view.y / 3.0), Rect2(0, 2.0 * view.y / 3.0, view.x, view.y / 3.0)],
		"grid": [Rect2(0, 0, view.x / 2.0, view.y / 2.0), Rect2(view.x / 2.0, 0, view.x / 2.0, view.y / 2.0),
			Rect2(view.x / 4.0, view.y / 2.0, view.x / 2.0, view.y / 2.0)],
	}
	if cands.has(orient):
		return cands[orient]
	var best := "grid"
	for k in cands:
		if pic_scale(cands[k][0].size) > pic_scale(cands[best][0].size) + 0.001:
			best = k
	return cands[best]


## Which arrangement split picked for three (the checks and the notes name it)
static func split_kind(view: Vector2, n: int) -> String:
	var r := split(view, n)
	if n == 2:
		return "side" if is_equal_approx(r[0].size.y, view.y) else "stacked"
	if n == 3:
		if is_equal_approx(r[0].size.y, view.y):
			return "columns"
		return "rows" if is_equal_approx(r[0].size.x, view.x) else "grid"
	return "full"


## Player 1 (seat 0) as large as fits; every seat listed in insets gets a small view; the other seats are not shown (empty rect).
## Returns {rects: [...], kind: "alone" | "column" | "corner"}.
static func one_view(view: Vector2, n: int, insets: Array) -> Dictionary:
	var rects := []
	for i in n:
		rects.append(Rect2())
	var shown := insets.filter(func(s): return s > 0 and s < n)
	if shown.is_empty():
		rects[0] = Rect2(Vector2.ZERO, view)
		return {"rects": rects, "kind": "alone"}
	var alone := pic_scale(view)
	var col_w := maxf(INSET_MIN_W, view.x / 4.0)
	var with_col := pic_scale(Vector2(view.x - col_w, view.y))
	var inset_h := col_w / RATIO
	if with_col >= alone * COLUMN_KEEP and inset_h * shown.size() <= view.y:
		rects[0] = Rect2(0, 0, view.x - col_w, view.y)
		var top := (view.y - inset_h * shown.size()) / 2.0
		for k in shown.size():
			rects[shown[k]] = Rect2(view.x - col_w, top + k * inset_h, col_w, inset_h)
		return {"rects": rects, "kind": "column"}
	# corners over player 1's picture: top right first, then bottom right (player 1 stands near the centre of the 15x10 view)
	rects[0] = Rect2(Vector2.ZERO, view)
	var w := clampf(view.x * CORNER_SHARE, CORNER_MIN_W, CORNER_MAX_W)
	var h := w / RATIO
	var spots := [Vector2(view.x - w - MARGIN, MARGIN), Vector2(view.x - w - MARGIN, view.y - h - MARGIN), Vector2(MARGIN, MARGIN)]
	for k in shown.size():
		rects[shown[k]] = Rect2(spots[mini(k, spots.size() - 1)], Vector2(w, h))
	return {"rects": rects, "kind": "corner"}


const TOUCH := 1.5 # pictures this close (window pixels) to each other read as one


## The lines that tell two pictures apart: one along the edge two seats share, only where their game pictures both reach it (nothing
## between them). rects: every seat's rectangle (empty: not shown); pics: every seat's game picture in window pixels (empty: none);
## width: the line's. Seats that do not share an edge (hidden, or a small view over another) get none.
static func dividers(rects: Array, pics: Array, width: float) -> Array:
	var out := []
	for i in rects.size():
		for j in rects.size():
			var a: Rect2 = rects[i]
			var b: Rect2 = rects[j]
			if i == j or not a.has_area() or not b.has_area() or not (pics[i] as Rect2).has_area() or not (pics[j] as Rect2).has_area():
				continue
			for axis in 2: # 0: a is left of b; 1: a is above b
				var other := 1 - axis
				if absf(a.end[axis] - b.position[axis]) > TOUCH or (pics[j] as Rect2).position[axis] - (pics[i] as Rect2).end[axis] > TOUCH:
					continue
				var from := maxf(a.position[other], b.position[other])
				var to := minf(a.end[other], b.end[other])
				if to - from <= TOUCH:
					continue
				var line := Rect2()
				line.position[axis] = roundf(a.end[axis] - width / 2.0)
				line.position[other] = roundf(from)
				line.size[axis] = width
				line.size[other] = roundf(to) - roundf(from)
				out.append(line)
	return out


# A trio battle. The two fighters get the big tiles (the top RESERVE_SPLIT of the window: side by side in a wide window, stacked
# in a tall one) and the reserve a smaller tile centred under them, at its own 3:2 shape. fighters: the two seats that fight (in
# order); reserve: the seat that watches. Seats not named stay empty (not shown). Returns {rects: [...], kind: "top_side" | "top_stacked"}.
const RESERVE_SHARE := 0.32 # the reserve's tile is this share of the window's height

static func trio_battle(view: Vector2, n: int, fighters: Array, reserve: int) -> Dictionary:
	var rects := []
	for i in n:
		rects.append(Rect2())
	var rh := view.y * RESERVE_SHARE
	var rw := minf(rh * RATIO, view.x)
	rh = rw / RATIO
	var top := view.y - rh # the big tiles share everything above the reserve's tile
	var side := view.x / view.y >= RATIO
	if side:
		rects[fighters[0]] = Rect2(0, 0, view.x / 2.0, top)
		rects[fighters[1]] = Rect2(view.x / 2.0, 0, view.x / 2.0, top)
	else:
		rects[fighters[0]] = Rect2(0, 0, view.x, top / 2.0)
		rects[fighters[1]] = Rect2(0, top / 2.0, view.x, top / 2.0)
	rects[reserve] = Rect2((view.x - rw) / 2.0, top, rw, rh)
	return {"rects": rects, "kind": "top_side" if side else "top_stacked"}
