# SPDX-License-Identifier: GPL-3.0-or-later

## Puts the chosen built-in filter on the node that draws the game, and nowhere else. "none" leaves the node without any material:
## exactly the picture there was before the filters. A filter this device cannot run draws the same way as "none" (the saved choice
## is kept: another device, or a newer driver, may run it).
extends RefCounted

const SHADER := preload("res://picture_filter.gdshader")
const MODES := {"lcd": 1, "scanlines": 2, "soft": 3, "gba": 4, "warm": 5} # the modes of SHADER
## The ones that redraw the pixels at the screen's resolution: a shader of their own each, so a device that refuses one keeps the rest
const REDRAWN := {
	"outlines": preload("res://picture_filter_outlines.gdshader"),
	"curves": preload("res://picture_filter_curves.gdshader"),
}

static var _refused := {} # shader -> true: this device drew nothing with it, so it is left out for the rest of the run
static var _seen := {} # shader -> true: drawn once and seen


static func shader_for(filter: String) -> Shader:
	return SHADER if MODES.has(filter) else REDRAWN.get(filter)


## `strength` in percent; `smooth`: the "Picture edges" choice, the sampler the node keeps. "soft" needs the linear one, and takes it
## only while its shader draws: without the shader that sampler would leave the picture just blurred
static func apply(node: CanvasItem, filter: String, strength: int, smooth: bool) -> void:
	var edges := CanvasItem.TEXTURE_FILTER_LINEAR if smooth else CanvasItem.TEXTURE_FILTER_NEAREST
	var shader := shader_for(filter)
	var draws := usable(shader)
	node.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR if draws and filter == "soft" else edges
	if not draws:
		node.material = null
		return
	var m := node.material as ShaderMaterial
	if m == null or m.shader != shader:
		m = ShaderMaterial.new()
		m.shader = shader
		node.material = m
	if shader == SHADER:
		m.set_shader_parameter("mode", MODES[filter])
	m.set_shader_parameter("strength", clampf(strength / 100.0, 0.0, 1.0))
	if not _seen.has(shader) and node.is_inside_tree() and DisplayServer.get_name() != "headless":
		try_out(node, m, edges)


## A shader the engine could not compile has no uniforms; one the device's driver refused is in _refused (try_out)
static func usable(shader: Shader) -> bool:
	return shader != null and not _refused.has(shader) and not shader.get_shader_uniform_list().is_empty()


## A driver that rejects a shader tells a script nothing: it just draws nothing. So the first use of one draws it in a tiny picture
## of its own, next to a plain square; if the plain one is there and the filtered one is not, the node goes back to no filter and to
## the sampler `edges`.
## Returns false only then (a picture that was not drawn at all proves nothing).
static func try_out(node: CanvasItem, material: ShaderMaterial, edges: CanvasItem.TextureFilter) -> bool:
	var shader := material.shader
	var view := SubViewport.new()
	view.size = Vector2i(16, 8)
	view.transparent_bg = true
	view.render_target_update_mode = SubViewport.UPDATE_ONCE
	var plain := ColorRect.new()
	plain.size = Vector2(8, 8)
	view.add_child(plain)
	var white := Image.create_empty(4, 4, false, Image.FORMAT_RGBA8)
	white.fill(Color.WHITE)
	var filtered := TextureRect.new()
	filtered.texture = ImageTexture.create_from_image(white)
	filtered.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	filtered.position = Vector2(8, 0)
	filtered.size = Vector2(8, 8)
	filtered.material = material.duplicate()
	view.add_child(filtered)
	node.add_child(view, false, Node.INTERNAL_MODE_BACK)
	await RenderingServer.frame_post_draw
	if not is_instance_valid(view):
		return true # the game was left meanwhile
	var shot := view.get_texture().get_image()
	view.queue_free()
	if shot == null or shot.is_empty() or shot.get_pixel(4, 4).a < 0.5:
		return true
	if shot.get_pixel(12, 4).a >= 0.5:
		_seen[shader] = true
		return true
	_refused[shader] = true
	print("picture filter: this device cannot draw ", shader.resource_path, ", the picture is drawn without it")
	if is_instance_valid(node) and node.material is ShaderMaterial and (node.material as ShaderMaterial).shader == shader:
		node.material = null
		node.texture_filter = edges
	return false
