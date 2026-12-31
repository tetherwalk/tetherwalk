// SPDX-License-Identifier: GPL-3.0-or-later
// "Smooth curves": finds the slopes and curves of the game's pixels and redraws them at the screen's resolution.
// A port to Godot's shading language of Hyllian's xBR level 2 (corner rule C, smooth tips, without the "small details" option),
//   https://github.com/libretro/glsl-shaders/blob/master/xbr/shaders/xbr-lv2.glsl
// Copyright (C) 2011-2016 Hyllian - sergiogdb@gmail.com. Licence: MIT, the text at the head of that file (NOTICE.txt).
// Changed for Tetherwalk: Godot syntax, whole-texel reads, the width of the blend taken from the size on screen, and the blend with
// the plain pixels by the chosen strength.
shader_type canvas_item;

uniform float strength : hint_range(0.0, 1.0) = 0.6;

varying vec4 tint;

void vertex() {
	tint = COLOR;
}

const vec3 LUMA = vec3(14.352, 28.176, 5.472); // 48 times the brightness of a colour
const float SAME = 15.0; // two brightnesses closer than this count as equal
const float LV2 = 2.0;

// a whole texel, the edge one repeated past the picture (a macro: the engine does not pass TEXTURE to a function)
#define TEXEL(at) texelFetch(TEXTURE, clamp(at, ivec2(0), textureSize(TEXTURE, 0) - 1), 0)

vec4 df(vec4 a, vec4 b) {
	return abs(a - b);
}

vec4 diff(vec4 a, vec4 b) {
	return vec4(notEqual(a, b));
}

vec4 eq(vec4 a, vec4 b) {
	return step(df(a, b), vec4(SAME));
}

vec4 neq(vec4 a, vec4 b) {
	return vec4(1.0) - eq(a, b);
}

vec4 wd(vec4 a, vec4 b, vec4 c, vec4 d, vec4 e, vec4 f, vec4 g, vec4 h) {
	return df(a, b) + df(a, c) + df(d, e) + df(d, f) + 4.0 * df(g, h);
}

float apart(vec3 a, vec3 b) {
	vec3 d = abs(a - b);
	return d.r + d.g + d.b;
}

void fragment() {
	vec2 at = UV / TEXTURE_PIXEL_SIZE; // in game pixels
	vec2 size = max(fwidth(at), vec2(0.0001)); // game pixels per screen pixel
	ivec2 cell = ivec2(floor(at));
	vec2 fp = fract(at);

	vec3 A1 = TEXEL(cell + ivec2(-1, -2)).rgb;
	vec3 B1 = TEXEL(cell + ivec2(0, -2)).rgb;
	vec3 C1 = TEXEL(cell + ivec2(1, -2)).rgb;
	vec3 A = TEXEL(cell + ivec2(-1, -1)).rgb;
	vec3 B = TEXEL(cell + ivec2(0, -1)).rgb;
	vec3 C = TEXEL(cell + ivec2(1, -1)).rgb;
	vec3 D = TEXEL(cell + ivec2(-1, 0)).rgb;
	vec3 M = TEXEL(cell).rgb; // "E" in the original
	vec3 F = TEXEL(cell + ivec2(1, 0)).rgb;
	vec3 G = TEXEL(cell + ivec2(-1, 1)).rgb;
	vec3 H = TEXEL(cell + ivec2(0, 1)).rgb;
	vec3 I = TEXEL(cell + ivec2(1, 1)).rgb;
	vec3 G5 = TEXEL(cell + ivec2(-1, 2)).rgb;
	vec3 H5 = TEXEL(cell + ivec2(0, 2)).rgb;
	vec3 I5 = TEXEL(cell + ivec2(1, 2)).rgb;
	vec3 A0 = TEXEL(cell + ivec2(-2, -1)).rgb;
	vec3 D0 = TEXEL(cell + ivec2(-2, 0)).rgb;
	vec3 G0 = TEXEL(cell + ivec2(-2, 1)).rgb;
	vec3 C4 = TEXEL(cell + ivec2(2, -1)).rgb;
	vec3 F4 = TEXEL(cell + ivec2(2, 0)).rgb;
	vec3 I4 = TEXEL(cell + ivec2(2, 1)).rgb;

	vec4 b = vec4(dot(B, LUMA), dot(D, LUMA), dot(H, LUMA), dot(F, LUMA));
	vec4 c = vec4(dot(C, LUMA), dot(A, LUMA), dot(G, LUMA), dot(I, LUMA));
	vec4 d = b.yzwx;
	vec4 e = vec4(dot(M, LUMA));
	vec4 f = b.wxyz;
	vec4 g = c.zwxy;
	vec4 h = b.zwxy;
	vec4 i = c.wxyz;
	vec4 i4 = vec4(dot(I4, LUMA), dot(C1, LUMA), dot(A0, LUMA), dot(G5, LUMA));
	vec4 i5 = vec4(dot(I5, LUMA), dot(C4, LUMA), dot(A1, LUMA), dot(G0, LUMA));
	vec4 h5 = vec4(dot(H5, LUMA), dot(F4, LUMA), dot(B1, LUMA), dot(D0, LUMA));
	vec4 f4 = h5.yzwx;

	// the lines below which the blend happens
	vec4 fx = vec4(1.0, -1.0, -1.0, 1.0) * fp.y + vec4(1.0, 1.0, -1.0, -1.0) * fp.x;
	vec4 fx_l = vec4(1.0, -1.0, -1.0, 1.0) * fp.y + vec4(0.5, 2.0, -0.5, -2.0) * fp.x;
	vec4 fx_u = vec4(1.0, -1.0, -1.0, 1.0) * fp.y + vec4(2.0, 0.5, -2.0, -0.5) * fp.x;

	vec4 irlv0 = diff(e, f) * diff(e, h);
	vec4 irlv1 = irlv0 * (neq(f, b) * neq(f, c) + neq(h, d) * neq(h, g)
			+ eq(e, i) * (neq(f, f4) * neq(f, i4) + neq(h, h5) * neq(h, i5)) + eq(e, g) + eq(e, c));
	vec4 irlv2l = diff(e, g) * diff(d, g);
	vec4 irlv2u = diff(e, c) * diff(b, c);

	// the original's scale factor is the size on screen here: the blend is about one screen pixel wide
	float unit = min(max(size.x, size.y), 1.0);
	vec4 delta = vec4(unit);
	vec4 delta_l = vec4(0.5, 1.0, 0.5, 1.0) * unit;
	vec4 delta_u = delta_l.yxwz;
	vec4 co = vec4(1.5, 0.5, -0.5, 0.5);
	vec4 fx45i = clamp((fx + delta - co - vec4(0.25)) / (2.0 * delta), 0.0, 1.0);
	vec4 fx45 = clamp((fx + delta - co) / (2.0 * delta), 0.0, 1.0);
	vec4 fx30 = clamp((fx_l + delta_l - vec4(1.0, 1.0, -0.5, 0.0)) / (2.0 * delta_l), 0.0, 1.0);
	vec4 fx60 = clamp((fx_u + delta_u - vec4(2.0, 0.0, -1.0, 0.5)) / (2.0 * delta_u), 0.0, 1.0);

	vec4 wd1 = wd(e, c, g, i, h5, f4, h, f);
	vec4 wd2 = wd(h, d, i5, f, i4, b, e, i);

	vec4 edri = step(wd1, wd2) * irlv0;
	vec4 edr = step(wd1 + vec4(0.1), wd2) * step(vec4(0.5), irlv1);
	vec4 edr_l = step(LV2 * df(f, g), df(h, c)) * irlv2l * edr;
	vec4 edr_u = step(LV2 * df(h, c), df(f, g)) * irlv2u * edr;

	vec4 maximos = max(max(edr_l * fx30, edr_u * fx60), max(edr * fx45, edri * fx45i));
	vec4 px = step(df(e, f), df(e, h));

	vec3 res1 = mix(M, mix(H, F, px.x), maximos.x);
	res1 = mix(res1, mix(B, D, px.z), maximos.z);
	vec3 res2 = mix(M, mix(F, B, px.y), maximos.y);
	res2 = mix(res2, mix(D, H, px.w), maximos.w);
	vec3 r = mix(res1, res2, step(apart(M, res1), apart(M, res2)));

	// the plain pixels, even at any size: a blend one screen pixel wide across the two near borders (texels already read)
	vec2 near = clamp(0.5 - min(fp, 1.0 - fp) / size, vec2(0.0), vec2(1.0));
	bvec2 low = lessThan(fp, vec2(0.5));
	vec3 side = low.x ? D : F;
	vec3 up = low.y ? B : H;
	vec3 slant = low.y ? (low.x ? A : C) : (low.x ? G : I);
	vec3 plain = mix(mix(M, side, near.x), mix(up, slant, near.x), near.y);
	// half strength already shows most of the redrawn picture: an even blend with the plain one looks like a double image
	float left = 1.0 - strength;
	COLOR = vec4(mix(r, plain, left * left * left), 1.0) * tint;
}
