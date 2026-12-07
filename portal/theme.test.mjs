// SPDX-License-Identifier: GPL-3.0-or-later

// the design tokens (project/theme_tokens.gd.md section (c)) checked with the WCAG formula, in dark,
// light and high contrast. Pure JS: it parses the DARK and LIGHT blocks of theme_tokens.gd, so a token edited there is checked here.
// Text pairs must reach 4.5, non-text pairs (component edges, fills, the focus ring) 3. The pairs are the ones the spec's table states
// (a "(decorative)" or "exempt" token, and the pairs the table does not claim, are not asserted).
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const FILE = join(resolve(dirname(fileURLToPath(import.meta.url))), 'project', 'theme_tokens.gd');
const src = readFileSync(FILE, 'utf8');

function block(name) {
  const m = src.match(new RegExp(`const ${name} := \\{([\\s\\S]*?)\\n\\}`));
  assert.ok(m, `${name} block not found in theme_tokens.gd`);
  const out = {};
  for (const [, k, v] of m[1].matchAll(/"(\w+)":\s*"([0-9A-Fa-f]{6})"/g)) out[k] = v.toUpperCase();
  return out;
}
const DARK = block('DARK');
const LIGHT = block('LIGHT');

const lin = (c) => { c /= 255; return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4; };
const lum = (h) => { const n = parseInt(h, 16); return 0.2126 * lin(n >> 16) + 0.7152 * lin((n >> 8) & 255) + 0.0722 * lin(n & 255); };
const ratio = (a, b) => { const x = lum(a), y = lum(b); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); };

// the high-contrast remap of the spec: text-muted = text, border-strong = standard text-muted, border = standard border-strong
function high(p) {
  return { ...p, text_muted: p.text, border_strong: p.text_muted, border: p.border_strong };
}

const SURFACES = ['surface_1', 'surface_2', 'surface_3'];
// [foreground, background, minimum]
const TEXT_PAIRS = [
  ...['bg', 'surface_1', 'surface_2', 'surface_3', 'surface_3_hover'].map((b) => ['text', b, 4.5]),
  ...['bg', 'surface_1', 'surface_2', 'surface_3', 'surface_3_hover'].map((b) => ['text_muted', b, 4.5]),
  ...['bg', 'surface_1', 'surface_2', 'surface_3'].map((b) => ['accent_text', b, 4.5]),
  ...['accent', 'accent_hover', 'accent_pressed'].map((b) => ['on_accent', b, 4.5]),
  ...['surface_1', 'surface_2'].map((b) => ['success', b, 4.5]),
  ...SURFACES.map((b) => ['warning', b, 4.5]),
  ...['bg', ...SURFACES].map((b) => ['danger', b, 4.5]),
  ...['danger_fill', 'danger_fill_hover', 'danger_fill_pressed'].map((b) => ['on_danger', b, 4.5]),
  ...SURFACES.map((b) => ['info', b, 4.5]),
  ...['bg', 'surface_1', 'surface_2'].map((b) => ['highlight', b, 4.5]),
];
const NONTEXT_PAIRS = [
  ...['surface_1', 'surface_2'].map((b) => ['border_strong', b, 3]),
  // the accent fill itself is not asserted: gold on white is 1.4:1, which is why the light theme gives an accent fill a 2 px ink edge
  ...['surface_1', 'surface_2'].map((b) => ['accent_edge', b, 3]),
  ...['surface_1', 'surface_2'].map((b) => ['danger_fill', b, 3]),
  ...['bg', 'surface_1', 'surface_2', 'surface_3', 'surface_3_hover'].map((b) => ['focus', b, 3]),
];
// light theme: the one table row the spec does not claim at 4.5 stays unasserted (success on surface-3: 4.26, used on surface-1/2 only)

function check(name, pal, pairs) {
  for (const [fg, bg, min] of pairs) {
    const r = ratio(pal[fg], pal[bg]);
    assert.ok(r >= min, `${name}: ${fg} on ${bg} is ${r.toFixed(2)}, under ${min}`);
  }
}

test('theme tokens: dark and light define the same names', () => {
  assert.deepEqual(Object.keys(DARK).sort(), Object.keys(LIGHT).sort());
  assert.ok(Object.keys(DARK).length >= 25);
});

test('theme tokens: dark, text pairs reach 4.5 and non-text pairs 3', () => {
  check('dark', DARK, [...TEXT_PAIRS, ...NONTEXT_PAIRS]);
});

test('theme tokens: light, text pairs reach 4.5 and non-text pairs 3', () => {
  check('light', LIGHT, [...TEXT_PAIRS, ...NONTEXT_PAIRS]);
});

test('theme tokens: high contrast (dark and light) keeps every pair and strengthens the edges', () => {
  for (const [name, base] of [['dark', DARK], ['light', LIGHT]]) {
    const h = high(base);
    check(`${name} high`, h, [...TEXT_PAIRS, ...NONTEXT_PAIRS]);
    assert.equal(h.text_muted, h.text);
    for (const b of SURFACES) {
      assert.ok(ratio(h.border_strong, h[b]) >= 3, `${name} high: border-strong on ${b}`);
    }
    assert.ok(ratio(h.border, h.surface_1) >= 3, `${name} high: border on surface-1`);
  }
});

test('theme tokens: the brand figures hold (spot checks against the brand study)', () => {
  const near = (a, b, v) => assert.ok(Math.abs(ratio(a, b) - v) < 0.02, `${a} on ${b} is ${ratio(a, b).toFixed(2)}, expected ${v}`);
  near(DARK.text, DARK.surface_1, 15.57);
  near(LIGHT.text, LIGHT.surface_1, 17.95);
  near(DARK.on_accent, DARK.accent, 13.04);
  near(LIGHT.focus, LIGHT.bg, 17.25);
  near(DARK.danger_fill, DARK.surface_1, 3.43);
  assert.equal(DARK.accent, 'FFD45A', 'the brand accent is the tether gold');
  assert.equal(DARK.bg, '0C0E12');
  assert.equal(DARK.focus, 'FFFFFF', 'the focus ring is white on dark (a gold ring around a gold button marks nothing)');
  assert.equal(LIGHT.focus, '0C0E12');
});

// The accent family of each game: GAME_DARK / GAME_LIGHT hold {game: {six tokens}}; a game may replace only those six.
function games(name) {
  const m = src.match(new RegExp('const ' + name + ' := \\{([\\s\\S]*?)\\n\\}\\n'));
  assert.ok(m, name + ' block not found in theme_tokens.gd');
  const out = {};
  for (const [, g, body] of m[1].matchAll(/"(\w+)": \{([^}]*)\}/g)) {
    out[g] = {};
    for (const [, k, v] of body.matchAll(/"(\w+)":\s*"([0-9A-Fa-f]{6})"/g)) out[g][k] = v.toUpperCase();
  }
  return out;
}
const FAMILY = ['accent', 'accent_hover', 'accent_pressed', 'on_accent', 'accent_text', 'accent_edge'];
const GAMES = ['emerald', 'firered', 'leafgreen', 'radicalred'];

test('theme tokens: every game has the six accent tokens and nothing else, in dark and light', () => {
  for (const [label, g] of [['dark', games('GAME_DARK')], ['light', games('GAME_LIGHT')]]) {
    assert.deepEqual(Object.keys(g).sort(), [...GAMES].sort(), label);
    for (const id of GAMES) assert.deepEqual(Object.keys(g[id]).sort(), [...FAMILY].sort(), label + ' ' + id);
  }
});

test('theme tokens: every game accent family passes in dark, light and high contrast', () => {
  for (const [label, base, g] of [['dark', DARK, games('GAME_DARK')], ['light', LIGHT, games('GAME_LIGHT')]]) {
    for (const id of GAMES) {
      const pal = { ...base, ...g[id] };
      for (const p of [pal, high(pal)]) {
        check(label + ' ' + id, p, [
          ...['bg', 'surface_1', 'surface_2', 'surface_3'].map((b) => ['accent_text', b, 4.5]),
          ...['accent', 'accent_hover', 'accent_pressed'].map((b) => ['on_accent', b, 4.5]),
          ...['surface_1', 'surface_2'].map((b) => ['accent_edge', b, 3]),
        ]);
      }
    }
  }
});

test('theme tokens: the focus ring rule and the chamfer are declared', () => {
  assert.match(src, /const FOCUS_WIDTH := 2/);
  assert.match(src, /const FOCUS_WIDTH_HIGH := 3/);
  assert.match(src, /const FOCUS_GAP := 2/);
  assert.match(src, /const RADIUS := 4/);
});
