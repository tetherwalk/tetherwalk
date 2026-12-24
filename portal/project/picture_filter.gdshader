// SPDX-License-Identifier: GPL-3.0-or-later
// The built-in picture filters (picture_filter.gd), written for Tetherwalk. Applied to the game picture only, never to the
// frames the core produces, so saved pictures and clips stay as the game drew them.
shader_type canvas_item;

uniform int mode = 0; // 1 LCD grid, 2 scanlines, 3 softer pixels, 4 GBA screen colours, 5 warm
uniform float strength : hint_range(0.0, 1.0) = 0.6;

varying vec4 tint;

void vertex() {
	tint = COLOR;
}

// The share of the interval [x - d/2, x + d/2] covered by lines `w` wide, one at the end of every unit cell. An exact area
// measure, so lines stay even (no moire) at sizes that are not whole multiples.
float covered(float x, float d, float w) {
	float a = x - d * 0.5 + w;
	float b = x + d * 0.5 + w;
	float upto_a = floor(a) * w + min(fract(a), w);
	float upto_b = floor(b) * w + min(fract(b), w);
	return (upto_b - upto_a) / d;
}

void fragment() {
	vec2 size = 1.0 / TEXTURE_PIXEL_SIZE; // 240 x 160
	vec2 p = UV * size; // in game pixels
	vec2 d = max(fwidth(p), vec2(0.0001)); // game pixels per screen pixel
	vec4 c = texture(TEXTURE, UV);
	if (mode == 1 || mode == 2) {
		// under two screen pixels per game pixel there is no room for a line: it fades out instead of dimming the whole picture
		vec2 room = clamp(1.0 / d - 1.0, 0.0, 1.0);
		if (mode == 1) {
			float gx = covered(p.x, d.x, 0.25) * room.x;
			float gy = covered(p.y, d.y, 0.25) * room.y;
			c.rgb *= 1.0 - strength * 0.7 * (1.0 - (1.0 - gx) * (1.0 - gy));
		} else {
			c.rgb *= 1.0 - strength * 0.7 * covered(p.y, d.y, 0.5) * room.y;
		}
	} else if (mode == 3) {
		// sharp-bilinear: flat inside a game pixel, a blend as wide as `edge` across its border (needs a linear sampler)
		vec2 edge = mix(min(d, vec2(1.0)), vec2(1.0), strength);
		vec2 q = p - 0.5;
		vec2 f = clamp((fract(q) - 0.5) / edge + 0.5, 0.0, 1.0);
		c = texture(TEXTURE, (floor(q) + f + 0.5) / size);
	} else if (mode == 4) {
		// the handheld's own screen: less saturation, the channels bleeding into each other, darker mid tones
		vec3 l = pow(c.rgb, vec3(2.4));
		vec3 m = vec3(
			dot(l, vec3(0.82, 0.16, 0.02)),
			dot(l, vec3(0.08, 0.72, 0.20)),
			dot(l, vec3(0.10, 0.14, 0.76)));
		c.rgb = mix(c.rgb, pow(m, vec3(1.0 / 2.25)), strength);
	} else if (mode == 5) {
		c.rgb *= mix(vec3(1.0), vec3(1.0, 0.90, 0.72), strength);
	}
	COLOR = c * tint;
}
