# SPDX-License-Identifier: GPL-3.0-or-later

## Puts the chosen built-in filter (picture_filter.gdshader) on the node that draws the game, and nowhere else. "none" leaves
## the node without any material: exactly the picture there was before the filters.
extends RefCounted

const SHADER := preload("res://picture_filter.gdshader")
const MODES := {"lcd": 1, "scanlines": 2, "soft": 3, "gba": 4, "warm": 5}


## `strength` in percent; `smooth`: the "Picture edges" choice, the sampler the node keeps ("soft" needs the linear one)
static func apply(node: CanvasItem, filter: String, strength: int, smooth: bool) -> void:
	node.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR if smooth or filter == "soft" else CanvasItem.TEXTURE_FILTER_NEAREST
	if not MODES.has(filter):
		node.material = null
		return
	var m := node.material as ShaderMaterial
	if m == null or m.shader != SHADER:
		m = ShaderMaterial.new()
		m.shader = SHADER
		node.material = m
	m.set_shader_parameter("mode", MODES[filter])
	m.set_shader_parameter("strength", clampf(strength / 100.0, 0.0, 1.0))
