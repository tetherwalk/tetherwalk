// SPDX-License-Identifier: GPL-3.0-or-later
// "Smooth outlines": redraws the edges of the game's pixels at the screen's resolution.
// A port to Godot's shading language of OmniScale, from SameBoy by Lior Halphon,
//   https://github.com/LIJI32/SameBoy/blob/master/Shaders/OmniScale.fsh
// Copyright (c) 2015-2026 Lior Halphon. Licence: Expat (MIT), https://github.com/LIJI32/SameBoy/blob/master/LICENSE (NOTICE.txt).
// Changed for Tetherwalk: Godot syntax, whole-texel reads, and the blend with the plain pixels by the chosen strength. The original
// (with SameBoy's Shaders/MasterShader.fsh) applies gamma 2.2 when it reads a pixel; this port does not: it compares and blends the
// stored colour values as they are.
shader_type canvas_item;

#define P(m, r) ((pattern & (m)) == (r))

uniform float strength : hint_range(0.0, 1.0) = 0.6;

varying vec4 tint;

void vertex() {
	tint = COLOR;
}

// a whole texel, the edge one repeated past the picture (a macro: the engine does not pass TEXTURE to a function)
#define TEXEL(at) texelFetch(TEXTURE, clamp(at, ivec2(0), textureSize(TEXTURE, 0) - 1), 0)

// the colour space of the HQ algorithms
bool differ(vec4 a, vec4 b) {
	vec3 d = a.rgb - b.rgb;
	return abs(0.25 * (d.r + d.g + d.b)) > 0.018 || abs(0.25 * (d.r - d.b)) > 0.002 || abs(-0.125 * d.r + 0.25 * d.g - 0.125 * d.b) > 0.005;
}

// 0 before `edge`, 1 after it, a ramp one screen pixel wide across it
float past(float dist, float edge, float width) {
	return clamp((dist - edge) / width + 0.5, 0.0, 1.0);
}

void fragment() {
	vec2 at = UV / TEXTURE_PIXEL_SIZE; // in game pixels
	vec2 d = max(fwidth(at), vec2(0.0001)); // game pixels per screen pixel
	// the pixel, and the quarter of it this point is in, turned so that it is always the top left one
	ivec2 cell = ivec2(floor(at));
	vec2 p = fract(at);
	ivec2 o = ivec2(1, 1);
	if (p.x > 0.5) {
		o.x = -1;
		p.x = 1.0 - p.x;
	}
	if (p.y > 0.5) {
		o.y = -1;
		p.y = 1.0 - p.y;
	}

	vec4 w0 = TEXEL(cell + ivec2(-o.x, -o.y));
	vec4 w1 = TEXEL(cell + ivec2(0, -o.y));
	vec4 w2 = TEXEL(cell + ivec2(o.x, -o.y));
	vec4 w3 = TEXEL(cell + ivec2(-o.x, 0));
	vec4 w4 = TEXEL(cell);
	vec4 w5 = TEXEL(cell + ivec2(o.x, 0));
	vec4 w6 = TEXEL(cell + ivec2(-o.x, o.y));
	vec4 w7 = TEXEL(cell + ivec2(0, o.y));
	vec4 w8 = TEXEL(cell + ivec2(o.x, o.y));

	int pattern = 0;
	if (differ(w0, w4)) { pattern |= 1; }
	if (differ(w1, w4)) { pattern |= 2; }
	if (differ(w2, w4)) { pattern |= 4; }
	if (differ(w3, w4)) { pattern |= 8; }
	if (differ(w5, w4)) { pattern |= 16; }
	if (differ(w6, w4)) { pattern |= 32; }
	if (differ(w7, w4)) { pattern |= 64; }
	if (differ(w8, w4)) { pattern |= 128; }

	float screen = length(d); // one screen pixel, in game pixels
	vec4 r = w4;
	// the corner shared by the branches that round it
	bool apart = differ(w0, w1) || differ(w0, w3);
	vec4 corner = apart ? mix(w1, w3, p.y - p.x + 0.5) : mix(mix(w1 * 0.375 + w0 * 0.25 + w3 * 0.375, w3, p.y * 2.0), w1, p.x * 2.0);

	if ((P(0xBF, 0x37) || P(0xDB, 0x13)) && differ(w1, w5)) {
		r = mix(w4, w3, 0.5 - p.x);
	} else if ((P(0xDB, 0x49) || P(0xEF, 0x6D)) && differ(w7, w3)) {
		r = mix(w4, w1, 0.5 - p.y);
	} else if ((P(0x0B, 0x0B) || P(0xFE, 0x4A) || P(0xFE, 0x1A)) && differ(w3, w1)) {
		r = w4;
	} else if ((P(0x6F, 0x2A) || P(0x5B, 0x0A) || P(0xBF, 0x3A) || P(0xDF, 0x5A) || P(0x9F, 0x8A) || P(0xCF, 0x8A) || P(0xEF, 0x4E) ||
			P(0x3F, 0x0E) || P(0xFB, 0x5A) || P(0xBB, 0x8A) || P(0x7F, 0x5A) || P(0xAF, 0x8A) || P(0xEB, 0x8A)) && differ(w3, w1)) {
		r = mix(w4, mix(w4, w0, 0.5 - p.x), 0.5 - p.y);
	} else if (P(0x0B, 0x08)) {
		r = mix(mix(w0 * 0.375 + w1 * 0.25 + w4 * 0.375, w4 * 0.5 + w1 * 0.5, p.x * 2.0), w4, p.y * 2.0);
	} else if (P(0x0B, 0x02)) {
		r = mix(mix(w0 * 0.375 + w3 * 0.25 + w4 * 0.375, w4 * 0.5 + w3 * 0.5, p.y * 2.0), w4, p.x * 2.0);
	} else if (P(0x2F, 0x2F)) {
		r = mix(w4, corner, past(length(p - vec2(0.5)), 0.5, screen));
	} else if (P(0xBF, 0x37) || P(0xDB, 0x13)) {
		r = mix(mix(w3, w4, p.x + 0.5), w1, past(p.x - 2.0 * p.y, 0.0, screen * sqrt(5.0)));
	} else if (P(0xDB, 0x49) || P(0xEF, 0x6D)) {
		r = mix(mix(w1, w4, p.x + 0.5), w3, past(p.y - 2.0 * p.x, 0.0, screen * sqrt(5.0)));
	} else if (P(0xBF, 0x8F) || P(0x7E, 0x0E)) {
		r = mix(corner, w4, past(p.x + 2.0 * p.y, 1.0, screen * sqrt(5.0)));
	} else if (P(0x7E, 0x2A) || P(0xEF, 0xAB)) {
		r = mix(corner, w4, past(p.y + 2.0 * p.x, 1.0, screen * sqrt(5.0)));
	} else if (P(0x1B, 0x03) || P(0x4F, 0x43) || P(0x8B, 0x83) || P(0x6B, 0x43)) {
		r = mix(w4, w3, 0.5 - p.x);
	} else if (P(0x4B, 0x09) || P(0x8B, 0x89) || P(0x1F, 0x19) || P(0x3B, 0x19)) {
		r = mix(w4, w1, 0.5 - p.y);
	} else if (P(0xFB, 0x6A) || P(0x6F, 0x6E) || P(0x3F, 0x3E) || P(0xFB, 0xFA) || P(0xDF, 0xDE) || P(0xDF, 0x1E)) {
		r = mix(w4, w0, (1.0 - p.x - p.y) / 2.0);
	} else if (P(0x4F, 0x4B) || P(0x9F, 0x1B) || P(0x2F, 0x0B) || P(0xBE, 0x0A) || P(0xEE, 0x0A) || P(0x7E, 0x0A) || P(0xEB, 0x4B) ||
			P(0x3B, 0x1B)) {
		r = mix(corner, w4, past(p.x + p.y, 0.5, screen));
	} else if (P(0x0B, 0x01)) {
		r = mix(mix(w4, w3, 0.5 - p.x), mix(w1, (w1 + w3) / 2.0, 0.5 - p.x), 0.5 - p.y);
	} else if (P(0x0B, 0x00)) {
		r = mix(mix(w4, w3, 0.5 - p.x), mix(w1, w0, 0.5 - p.x), 0.5 - p.y);
	} else if (p.x + p.y <= 0.5 + screen / 2.0) {
		// a diagonal that needs more pixels to be decided: seven more reads, only here
		int far = 0;
		if (differ(TEXEL(cell + ivec2(-2 * o.x, -2 * o.y)), w4)) { far++; }
		if (differ(TEXEL(cell + ivec2(-o.x, -2 * o.y)), w4)) { far++; }
		if (differ(TEXEL(cell + ivec2(0, -2 * o.y)), w4)) { far++; }
		if (differ(TEXEL(cell + ivec2(o.x, -2 * o.y)), w4)) { far++; }
		if (differ(TEXEL(cell + ivec2(-2 * o.x, -o.y)), w4)) { far++; }
		if (differ(TEXEL(cell + ivec2(-2 * o.x, 0)), w4)) { far++; }
		if (differ(TEXEL(cell + ivec2(-2 * o.x, o.y)), w4)) { far++; }
		for (int bit = 0; bit < 8; bit++) {
			far += (pattern >> bit) & 1;
		}
		if (far <= 7) {
			r = mix(mix(w1, w3, p.y - p.x + 0.5), w4, past(p.x + p.y, 0.5, screen));
		}
	}

	// the plain pixels, even at any size: a blend one screen pixel wide across the two near borders
	vec2 near = clamp(0.5 - p / d, vec2(0.0), vec2(1.0));
	vec4 plain = mix(mix(w4, w3, near.x), mix(w1, w0, near.x), near.y);
	// half strength already shows most of the redrawn picture: an even blend with the plain one looks like a double image
	float left = 1.0 - strength;
	COLOR = mix(r, plain, left * left * left) * tint;
}
