// SPDX-License-Identifier: GPL-3.0-or-later

(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.Obs = factory();
})(typeof self !== 'undefined' ? self : this, function () {
  'use strict';

  // The same values as portal/project/obs_prefs.gd CATALOG (a Node test compares them). Keys are the URL parameter names.
  var DEFAULTS = {
    skin: 'default', frame: 'over', style: 'broadcast', palette: 'textbox', theme: 'none', tone: 'a', scale: '1', bg: true, layout: 'column', slots: 'auto', slot: 'auto',
    hero: 'off', vertical: false, badges: 'gems', grave: 'list', lives: 'burst', screen: 'gba', mirror: false, format: 'landscape', cam: 'side',
    title: '', name: '', name2: '', cta: '', side: 'both',
    nick: true, level: true, hp: true, status: true, area: true,
    look: 'smooth', pxtext: '1', pxborder: 'step', pxfg: '', pxshadow: '', pxbg: '', pxedge: '',
    pn_progress: true, pn_leaders: true, pn_lives: true, pn_party: true, pn_links: true, pn_grave: true
  };
  var CHOICES = {
    frame: ['over', 'instead'], style: ['broadcast', 'card', 'orb', 'pixel', 'modern'], palette: ['textbox', 'emerald', 'night', 'sky', 'rose', 'amber'],
    theme: ['none', 'carbon', 'blueprint', 'parchment', 'minimal', 'casino'], tone: ['a', 'b'],
    scale: ['0.75', '1', '1.5', '2'], layout: ['column', 'row'], slots: ['auto', '6x1', '1x6', '3x2', '2x3'],
    slot: ['auto', 'capsule', 'card', 'sticker', 'tag', 'playing', 'portrait', 'bowl', 'art'], hero: ['off', 'outline', 'shadow', 'gradient'],
    badges: ['gems', 'emblems', 'chips'], grave: ['list', 'wall'], lives: ['burst', 'star', 'diamond', 'tile', 'heart'], screen: ['gba', 'ds'], format: ['landscape', 'vertical'], cam: ['side', 'top-left', 'top-right', 'bottom-left', 'bottom-right', 'off'],
    side: ['both', 'me', 'partner'], look: ['smooth', 'pixel'], pxtext: ['1', '2', '3', '4'], pxborder: ['step', 'double', 'plain', 'none']
  };
  // Skins (phase): a built-in skin bundles the options below (SKIN_BUNDLED) into one choice; a URL parameter still wins over it. The
  // colours are the table the in-app streamer panel reads (obs_prefs.gd SKINS; portal/obs.test.mjs pins the two equal). "neon" and "paper"
  // are drawn by obs.css (body.skin-<name>) with these colours as --sk-*. Any other valid name is the streamer's own skin: the default
  // bundle plus the stylesheet /skin/<name>/skin.css, added after ours.
  var SKIN_BUNDLED = ['style', 'look', 'palette', 'theme', 'tone', 'slot', 'slots'];
  var SKIN_NAME = /^[a-z0-9-]{1,24}$/;
  var SKINS = {
    'default': { style: 'broadcast', look: 'smooth', palette: 'textbox', theme: 'none', tone: 'a', slot: 'auto', slots: 'auto',
      colours: { panel: '#1c2230', text: '#f4f6ff', team1: '#3d8bfd', team2: '#ff5d5d', hp_ok: '#3fcf6a', hp_mid: '#f2c12e', hp_low: '#ee4b4b' } },
    retro: { style: 'pixel', look: 'pixel', palette: 'textbox', theme: 'none', tone: 'a', slot: 'portrait', slots: 'auto',
      colours: { panel: '#f7f7f2', text: '#30343c', team1: '#3d8bfd', team2: '#ff5d5d', hp_ok: '#40c060', hp_mid: '#e0b020', hp_low: '#d84040' } },
    studio: { style: 'broadcast', look: 'smooth', palette: 'night', theme: 'minimal', tone: 'a', slot: 'capsule', slots: 'auto',
      colours: { panel: '#0a0d22', text: '#eef0ff', team1: '#8a94f0', team2: '#f07ab0', hp_ok: '#3fcf6a', hp_mid: '#f2c12e', hp_low: '#ee4b4b' } },
    casino: { style: 'card', look: 'smooth', palette: 'amber', theme: 'casino', tone: 'a', slot: 'playing', slots: 'auto',
      colours: { panel: '#2a1c06', text: '#fff6dc', team1: '#e0a82a', team2: '#6a8af0', hp_ok: '#3fcf6a', hp_mid: '#f2c12e', hp_low: '#ee4b4b' } },
    neon: { style: 'broadcast', look: 'smooth', palette: 'night', theme: 'none', tone: 'a', slot: 'auto', slots: 'auto',
      colours: { panel: '#0b0f1a', text: '#e8fbff', team1: '#00e5ff', team2: '#ff2bd6', hp_ok: '#39ff88', hp_mid: '#ffe14a', hp_low: '#ff4d6d' } },
    paper: { style: 'card', look: 'smooth', palette: 'amber', theme: 'none', tone: 'a', slot: 'auto', slots: 'auto',
      colours: { panel: '#fff6dc', text: '#4a3410', team1: '#c8501e', team2: '#2a5aa0', hp_ok: '#4a9a3a', hp_mid: '#d49a22', hp_low: '#c8261e' } }
  };
  var BOOLS = ['vertical', 'mirror', 'nick', 'level', 'hp', 'status', 'area', 'pn_progress', 'pn_leaders', 'pn_lives', 'pn_party', 'pn_links', 'pn_grave'];
  var COLOURS = ['pxfg', 'pxshadow', 'pxbg', 'pxedge'];
  var GLYPH_CELL = 16; // the game's font: a glyph is a 16x16 cell of the atlas the portal serves (/font/ink.png, /font/shadow.png)
  var PX = null; // set while render() draws the pixel look: { glyphs, cols, u, badges, leaders }
  // Free text the streamer types (the scene's title, name plate and call to action): plain text only, drawn with textContent
  var TEXTS = ['title', 'name', 'name2', 'cta'];
  var TEXT_MAX = 32;
  // The 5e styles: sans-serif, tabular numbers, a team colour per player, six slots in a grid
  var SANS = { broadcast: true, card: true, orb: true };
  var PARTY_SIZE = 6;
  var VIEWS = ['all', 'party', 'links', 'graveyard', 'progress', 'scene', 'guide'];
  // The streamer's own pictures the portal may serve (/art/<name>.png from the portal's user folder; never shipped by us)
  var ART = ['logo', 'art1', 'art2'];
  // Theme packs: one data entry each (CSS variables; obs.css draws the pack's decorations from the body class theme-<id>), and
  // a second colourway (tone b) as variable overrides. All drawn with CSS of our own: no image, no third-party art.
  var THEMES = {
    carbon: {
      vars: { base: '#4a0d12', texture: 'repeating-linear-gradient(45deg, rgba(255,255,255,0.05) 0 2px, transparent 2px 6px), repeating-linear-gradient(-45deg, rgba(0,0,0,0.28) 0 2px, transparent 2px 6px)',
        panel: 'rgba(20,6,8,0.82)', ink: '#fff4f0', title: '#ffd2c8', frame: '#e8e2dc', 'frame-w': '3px', radius: '0.9rem', corner: '#ffffff',
        plate: '#d8242c', 'plate-ink': '#ffffff', 'plate-edge': '#120304', lives: '#ffd23f', 'lives-ink': '#2a0505', heart: '#ff3b3b', 'heart-lost': '#2a1416', heart2: '#ffc31f',
        cta: '#d8242c', tape: '#f4ece0', tag: '#d8242c', suit: '#c8102e', bowl: '#8a5a33', hero: '#ffffff', 'hero-edge': '#1a0204', 'grad-a': '#fff6b0', 'grad-b': '#ff9a3d', 'grad-c': '#d8242c' },
      b: { base: '#0d1e4a', panel: 'rgba(6,10,24,0.82)', title: '#c8d8ff', plate: '#2f6bff', cta: '#2f6bff', tag: '#2f6bff', heart: '#4aa8ff', 'grad-b': '#5ab0ff', 'grad-c': '#2f6bff' }
    },
    blueprint: {
      vars: { base: '#1f6fd6', texture: 'linear-gradient(rgba(255,255,255,0.16) 1px, transparent 1px), linear-gradient(90deg, rgba(255,255,255,0.16) 1px, transparent 1px), linear-gradient(rgba(255,255,255,0.07) 1px, transparent 1px), linear-gradient(90deg, rgba(255,255,255,0.07) 1px, transparent 1px)',
        'texture-size': '4rem 4rem, 4rem 4rem, 1rem 1rem, 1rem 1rem, auto',
        panel: 'rgba(10,40,96,0.55)', ink: '#ffffff', title: '#ffffff', frame: '#ffffff', 'frame-w': '4px', radius: '1.1rem', corner: '#ffe14a',
        plate: '#f4f1e8', 'plate-ink': '#10203a', 'plate-edge': '#10203a', lives: '#ffffff', 'lives-ink': '#10203a', heart: '#ff3b4a', 'heart-lost': '#8a9bb8', heart2: '#ffe14a',
        cta: '#ff3b4a', tape: '#f4f1e8', tag: '#ff3b4a', suit: '#ff3b4a', bowl: '#b07a48', hero: '#ffffff', 'hero-edge': '#0b2a5c', 'grad-a': '#ffffff', 'grad-b': '#bfe0ff', 'grad-c': '#6aa8ff' },
      b: { base: '#1f8f6a', panel: 'rgba(8,60,44,0.55)', 'hero-edge': '#0b3d2c', 'grad-c': '#4ad0a0' }
    },
    parchment: {
      vars: { base: '#f1e2c0', texture: 'radial-gradient(circle, rgba(200,90,20,0.22) 0.12rem, transparent 0.14rem)', 'texture-size': '0.7rem 0.7rem, auto',
        panel: 'rgba(250,240,215,0.92)', ink: '#3a2410', title: '#7a3a10', frame: '#6a3d1a', 'frame-w': '3px', radius: '0.3rem', corner: '#6a3d1a',
        plate: '#c8501e', 'plate-ink': '#fff6e0', 'plate-edge': '#3a2410', lives: '#c8501e', 'lives-ink': '#fff6e0', heart: '#c8261e', 'heart-lost': '#5a4630', heart2: '#e09a1e',
        cta: '#7a3a10', tape: '#e9d6a8', tag: '#c8501e', suit: '#8a1e10', bowl: '#7a4a22', hero: '#fff6e0', 'hero-edge': '#3a2410', 'grad-a': '#ffe9a8', 'grad-b': '#e09a1e', 'grad-c': '#a8400e' },
      b: { base: '#e6e0d0', texture: 'radial-gradient(circle, rgba(40,90,150,0.2) 0.12rem, transparent 0.14rem)', title: '#1e3a6a', frame: '#2a3a5a', plate: '#2a5aa0', lives: '#2a5aa0', cta: '#1e3a6a' }
    },
    minimal: {
      vars: { base: '#15171d', texture: 'none', panel: 'rgba(32,35,44,0.92)', ink: '#f2f3f6', title: '#ff4655', frame: '#ff4655', 'frame-w': '2px', radius: '0.2rem', corner: '#ffffff',
        plate: 'rgba(32,35,44,0.95)', 'plate-ink': '#ffffff', 'plate-edge': '#000000', lives: '#ff4655', 'lives-ink': '#ffffff', heart: '#ff4655', 'heart-lost': '#3a3d48', heart2: '#f2f3f6',
        cta: '#ff4655', tape: '#f2f3f6', tag: '#ff4655', suit: '#ff4655', bowl: '#5a5e6a', hero: '#ffffff', 'hero-edge': '#000000', 'grad-a': '#ffffff', 'grad-b': '#ffb0b8', 'grad-c': '#ff4655' },
      b: { title: '#3ad0c0', frame: '#3ad0c0', lives: '#3ad0c0', heart: '#3ad0c0', cta: '#3ad0c0', tag: '#3ad0c0', 'grad-c': '#3ad0c0' }
    },
    casino: {
      vars: { base: '#0f5a32', texture: 'radial-gradient(ellipse at 50% 40%, rgba(255,255,255,0.1), transparent 70%), repeating-radial-gradient(circle at 30% 30%, rgba(0,0,0,0.06) 0 1px, transparent 1px 3px)',
        panel: 'rgba(6,40,22,0.8)', ink: '#fff8e8', title: '#f2c94c', frame: '#d4a537', 'frame-w': '3px', radius: '0.6rem', corner: '#f2c94c',
        plate: '#a8102a', 'plate-ink': '#fff8e8', 'plate-edge': '#2a0208', lives: '#ffffff', 'lives-ink': '#a8102a', heart: '#e0203a', 'heart-lost': '#123020', heart2: '#f2c94c',
        cta: '#a8102a', tape: '#fff8e8', tag: '#a8102a', suit: '#c8102e', bowl: '#6a4a1a', hero: '#ffffff', 'hero-edge': '#0a2a16', 'grad-a': '#fff6c0', 'grad-b': '#f2c94c', 'grad-c': '#a87a1a' },
      b: { base: '#4a0f5a', panel: 'rgba(30,6,40,0.8)', suit: '#1a1a2a', plate: '#1a1a2a', cta: '#1a1a2a' }
    }
  };
  // The palettes of the portal's overlays (overlay_style.gd PALETTES), as CSS colours
  var PALETTES = {
    textbox: { fill: '#f7f7f2', text: '#30343c', shade: '#c0c4cc', edge: '#20242c', line: '#5870a8', hi: '#dfe6f4', mfill: '#1c2230', mtext: '#f4f6ff', a1: '#3d8bfd', a2: '#ff5d5d' },
    emerald: { fill: '#0f2a22', text: '#ebfff4', shade: '#04100b', edge: '#04100b', line: '#2fd37a', hi: '#1e5a45', mfill: '#07130f', mtext: '#ebfff4', a1: '#2fd37a', a2: '#f2b33d' },
    night: { fill: '#141a3a', text: '#eef0ff', shade: '#05071a', edge: '#05071a', line: '#8a94f0', hi: '#2c3670', mfill: '#0a0d22', mtext: '#eef0ff', a1: '#8a94f0', a2: '#f07ab0' },
    sky: { fill: '#eaf5ff', text: '#1a3050', shade: '#b6cde6', edge: '#14283e', line: '#3a84d4', hi: '#cfe6fb', mfill: '#0c2036', mtext: '#eaf5ff', a1: '#3a9ff0', a2: '#f08a3a' },
    rose: { fill: '#fff0f4', text: '#4a1e2c', shade: '#e6bccb', edge: '#3a1420', line: '#d4587a', hi: '#fbd6e0', mfill: '#2c0f1a', mtext: '#fff0f4', a1: '#e0607f', a2: '#3fb5c9' },
    amber: { fill: '#fff6dc', text: '#4a3410', shade: '#e6d3a0', edge: '#3a280a', line: '#d49a22', hi: '#fbe6b0', mfill: '#2a1c06', mtext: '#fff6dc', a1: '#e0a82a', a2: '#6a8af0' }
  };
  // Eight generic badge gems (colours only: no art of the games)
  var BADGE_COLORS = ['#b0b0b8', '#4aa0e8', '#f0c020', '#58b848', '#d84848', '#a868d0', '#e88830', '#38c0b0'];
  var STATUS_TEXT = { slp: 'SLP', psn: 'PSN', brn: 'BRN', frz: 'FRZ', par: 'PAR', tox: 'TOX' };
  var MAX_SPECIES = 1023;

  function parseBool(v, fallback) {
    if (v === undefined || v === null) return fallback;
    var s = String(v).toLowerCase();
    if (s === '1' || s === 'true' || s === 'on' || s === 'yes') return true;
    if (s === '0' || s === 'false' || s === 'off' || s === 'no') return false;
    return fallback;
  }

  // A streamer's text: control characters dropped, spaces folded, at most TEXT_MAX characters (the same rule as obs_prefs.gd clean_text)
  function cleanText(v) {
    if (typeof v !== 'string') return '';
    return v.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, TEXT_MAX);
  }

  // A colour of the pixel editor: 6 hex digits (a leading # allowed), lower case; anything else is '' (the palette's own colour)
  function cleanColour(v) {
    var s = typeof v === 'string' ? v.trim().replace(/^#/, '').toLowerCase() : '';
    return /^[0-9a-f]{6}$/.test(s) ? s : '';
  }

  // The size of one game pixel in screen pixels: the editor's 1-4 times the page scale, rounded so the pixels stay square
  function unitOf(opts) {
    var u = Math.round(Number(opts.pxtext) * Number(opts.scale));
    return u >= 1 ? Math.min(u, 4) : 1;
  }

  // "?style=modern&scale=2&hp=0" -> the options, every bad value replaced by its default
  function parseParams(search) {
    var out = {};
    for (var k in DEFAULTS) out[k] = DEFAULTS[k];
    out.refresh = 1000;
    var q = String(search || '').replace(/^\?/, '');
    if (!q) return out;
    var raw = {};
    q.split('&').forEach(function (pair) {
      if (!pair) return;
      var i = pair.indexOf('=');
      var key = i < 0 ? pair : pair.slice(0, i);
      var val = i < 0 ? '' : pair.slice(i + 1);
      try { key = decodeURIComponent(key); val = decodeURIComponent(val.replace(/\+/g, ' ')); } catch (e) { return; }
      raw[key] = val;
    });
    if (typeof raw.skin === 'string' && SKIN_NAME.test(raw.skin)) out.skin = raw.skin;
    var preset = SKINS[out.skin];
    Object.keys(CHOICES).forEach(function (k) {
      if (raw[k] !== undefined && CHOICES[k].indexOf(raw[k]) >= 0) out[k] = raw[k];
      else if (preset && SKIN_BUNDLED.indexOf(k) >= 0) out[k] = preset[k]; // the skin's value, when the URL does not carry a valid one
    });
    if (raw.bg !== undefined) out.bg = !(String(raw.bg).toLowerCase() === 'solid' || parseBool(raw.bg, true) === false);
    BOOLS.forEach(function (k) { out[k] = parseBool(raw[k], DEFAULTS[k]); });
    TEXTS.forEach(function (k) { if (raw[k] !== undefined) out[k] = cleanText(raw[k]); });
    COLOURS.forEach(function (k) { if (raw[k] !== undefined) out[k] = cleanColour(raw[k]); });
    if (raw.refresh !== undefined) {
      var n = parseInt(raw.refresh, 10);
      if (n >= 250 && n <= 10000) out.refresh = n;
    }
    var pl = plParams(raw);
    if (pl) out.pl = pl;
    return out;
  }

  // The Pokelink themes' places, as the app's Prepare OBS computed them (obs_setup.gd page_params): plf_<side> our frame around a theme,
  // plp_<side> the light plate behind one that writes in black, plo_<side> where our own panel moves,
  // (all "x,y,w,h" in layout pixels), plcol a theme stands in the side column
  function plRect(v) {
    var m = /^(\d{1,4}),(\d{1,4}),(\d{1,4}),(\d{1,4})$/.exec(String(v === undefined ? '' : v));
    return m ? { x: Number(m[1]), y: Number(m[2]), w: Number(m[3]), h: Number(m[4]) } : null;
  }
  function plParams(raw) {
    var out = { frame: {}, plate: {}, own: {}, column: raw.plcol === 'true' };
    ['me', 'partner'].forEach(function (side) {
      var f = plRect(raw['plf_' + side]), p = plRect(raw['plp_' + side]), o = plRect(raw['plo_' + side]);
      if (f) out.frame[side] = f;
      if (p) out.plate[side] = p;
      if (o) out.own[side] = o;
    });
    return Object.keys(out.frame).length ? out : null;
  }

  // "/view/links" -> "links"; anything else -> "all"
  function viewFromPath(path) {
    var m = /^\/view\/([a-z]+)\/?$/.exec(String(path || ''));
    return m && VIEWS.indexOf(m[1]) >= 0 ? m[1] : 'all';
  }

  function fmtTime(min) {
    min = Math.max(0, Math.floor(Number(min) || 0));
    var h = Math.floor(min / 60), m = min % 60;
    return h + 'h ' + (m < 10 ? '0' : '') + m + 'm';
  }

  // ---- DOM helpers (textContent only) ----
  function el(doc, tag, cls, text) {
    if (PX && text !== undefined && text !== null && String(text) !== '') return pixelText(doc, tag, cls, String(text));
    var e = doc.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined && text !== null) e.textContent = String(text);
    return e;
  }
  function pixelText(doc, tag, cls, text) {
    var e = doc.createElement(tag);
    e.className = (cls ? cls + ' ' : '') + 'px-text';
    Array.from(text).forEach(function (ch) {
      var g = PX.glyphs[ch];
      var s = doc.createElement('span');
      s.textContent = ch;
      if (Array.isArray(g) && g.length === 2) {
        var i = Math.floor(Number(g[0])), w = Math.floor(Number(g[1]));
        s.className = 'px-g';
        s.style.setProperty('--gx', (-(i % PX.cols) * GLYPH_CELL * PX.u) + 'px');
        s.style.setProperty('--gy', (-Math.floor(i / PX.cols) * GLYPH_CELL * PX.u) + 'px');
        s.style.setProperty('--gw', (w * PX.u) + 'px');
      } else {
        s.className = 'px-g px-fb';
      }
      e.appendChild(s);
    });
    return e;
  }

  function add(parent) {
    for (var i = 1; i < arguments.length; i++) if (arguments[i]) parent.appendChild(arguments[i]);
    return parent;
  }
  function L(feed, key) { return (feed.labels && feed.labels[key]) || key; }
  function pageLang(doc, feed) { if (feed.lang && doc.documentElement) doc.documentElement.lang = feed.lang; }
  function obj(v) { return v && typeof v === 'object' && !Array.isArray(v) ? v : {}; }
  function arr(v) { return Array.isArray(v) ? v : []; }

  // The grid of a party: "6x1" (a bar), "1x6" (a column) or "3x2" (a block). auto: the orb style and any slot shape are a bar, the other
  // 5e styles a column, and the 5d styles keep their own list ("" = no grid).
  function slotsOf(opts) {
    if (opts.slots && opts.slots !== 'auto') return opts.slots;
    if (opts.style === 'orb') return '6x1';
    // a slot shape (a playing card, a capsule...) is a tall piece: stacked in a column it would stretch over the whole width, so it
    // gets a bar of six, in every style
    if (opts.slot && opts.slot !== 'auto') return '6x1';
    return SANS[opts.style] ? '1x6' : '';
  }

  function speciesOf(v) {
    var n = Math.floor(Number(v));
    return n > 0 && n <= MAX_SPECIES ? n : 0;
  }

  // The Pokémon's picture: its party icon when the portal has it (read from the player's own ROM, served from memory at
  // /icon/<n>.png: the address is built from a number only), else a monogram disc: the species' initial on a colour of its own.
  function tile(doc, feed, species, name, egg) {
    var sp = speciesOf(species);
    if (!egg && sp && arr(feed.icons).indexOf(sp) >= 0) {
      var t = el(doc, 'div', 'tile has-icon');
      var img = doc.createElement('img');
      img.className = 'icon';
      img.alt = '';
      img.src = '/icon/' + sp + '.png';
      t.appendChild(img);
      return t;
    }
    var initial = egg ? '?' : (name ? String(name).charAt(0).toUpperCase() : (sp ? '#' + sp : '?'));
    var m = el(doc, 'div', 'tile mono', initial);
    m.style.setProperty('--tile', 'hsl(' + ((sp * 47) % 360) + ',48%,46%)');
    return m;
  }

  function hpBar(doc, m) {
    var pct = Math.max(0, Math.min(100, Math.round(100 * m.hp / m.max)));
    // the games' own thresholds: green above half, yellow above a fifth, red below
    var bar = el(doc, 'div', 'hp' + (pct <= 20 ? ' low' : pct <= 50 ? ' mid' : ''));
    var fill = el(doc, 'div', 'fill');
    fill.style.setProperty('width', pct + '%');
    bar.appendChild(fill);
    return bar;
  }

  // The Pokémon's own colour (the capsule and card slot styles tint by it): the main colour of its icon when the portal measured it
  // (feed.tints, "#rrggbb" only), else the monogram's hue
  function tintOf(feed, species) {
    var sp = speciesOf(species);
    var t = obj(feed.tints)[String(sp)];
    return typeof t === 'string' && /^#[0-9a-fA-F]{6}$/.test(t) ? t : 'hsl(' + ((sp * 47) % 360) + ',48%,46%)';
  }

  function monCard(doc, feed, m, opts) {
    var fainted = m.hp === 0 && !m.egg;
    var unknown = m.egg || !speciesOf(m.species);
    var card = el(doc, 'div', 'mon' + (fainted ? ' fainted' : '') + (m.shiny ? ' shiny' : '') + (unknown ? ' unknown' : ''));
    var title = m.egg ? 'Egg' : ((opts.nick && m.nick) ? m.nick : (m.name || '?'));
    card.style.setProperty('--mon', tintOf(feed, m.species));
    // the slot styles that carry a printed part of their own: the name tag's header, the playing card's corners
    if (opts.slot === 'tag') card.appendChild(add(el(doc, 'div', 'tag-head'), el(doc, 'span', 'hello', L(feed, 'hello')), el(doc, 'span', 'myname', L(feed, 'my_name'))));
    if (opts.slot === 'playing' && !m.egg) {
      add(card, el(doc, 'span', 'pip tl', m.level || ''), el(doc, 'span', 'pip br', m.level || ''));
    }
    card.appendChild(tile(doc, feed, m.species, m.name, m.egg));
    var info = el(doc, 'div', 'info');
    var top = el(doc, 'div', 'top');
    add(top, el(doc, 'span', 'name', title));
    if (m.shiny && !m.egg) add(top, el(doc, 'span', 'shiny-mark', '\u2605'));
    if (opts.level && !m.egg) add(top, el(doc, 'span', 'lv', 'Lv' + m.level));
    info.appendChild(top);
    if (opts.nick && m.nick && m.name && !m.egg) info.appendChild(el(doc, 'div', 'species', m.name));
    if (opts.hp && !m.egg && m.max > 0) {
      info.appendChild(hpBar(doc, m));
      info.appendChild(el(doc, 'div', 'hptext', m.hp + '/' + m.max));
    }
    var st = arr(m.status).filter(function (x) { return STATUS_TEXT[x]; });
    if (opts.status && (st.length || fainted)) {
      var chips = el(doc, 'div', 'chips');
      if (fainted) chips.appendChild(el(doc, 'span', 'chip fnt', L(feed, 'fainted')));
      else st.forEach(function (x) { chips.appendChild(el(doc, 'span', 'chip ' + x, STATUS_TEXT[x])); });
      info.appendChild(chips);
    }
    card.appendChild(info);
    return card;
  }

  // An empty party slot, so a 5e grid always shows six places (like the games' party screen)
  function emptySlot(doc) {
    return add(el(doc, 'div', 'slot open'), el(doc, 'div', 'tile blank'));
  }

  function sides(feed, opts) {
    var out = [];
    if (opts.side !== 'partner' && feed.me && feed.me.party) out.push({ key: 'me', d: feed.me });
    if (opts.side !== 'me' && feed.partner && feed.partner.party) out.push({ key: 'partner', d: feed.partner });
    return out;
  }

  function sideTitle(doc, s, opts, feed) {
    var t = el(doc, 'div', 'side-title', s.d.label || (s.key === 'me' ? L(feed, 'you') : L(feed, 'partner')));
    if (opts.area && s.d.area) add(t, el(doc, 'span', 'area', ' - ' + s.d.area));
    return t;
  }

  // The class of a party's grid: the slots, the slot style, the hero text. Nothing is added for the defaults.
  function cardsClass(opts) {
    var grid = slotsOf(opts);
    var c = 'cards' + (grid ? ' g' + grid : '');
    if (opts.slot && opts.slot !== 'auto') c += ' slot-' + opts.slot;
    if (opts.hero && opts.hero !== 'off') c += ' hero-' + opts.hero;
    if (opts.vertical) c += ' vertical';
    return c;
  }

  function partyPanel(doc, feed, opts, s) {
    var col = el(doc, 'section', 'panel side ' + s.key);
    col.appendChild(sideTitle(doc, s, opts, feed));
    var party = arr(s.d.party);
    var cards = el(doc, 'div', cardsClass(opts));
    party.forEach(function (m) { cards.appendChild(monCard(doc, feed, obj(m), opts)); });
    for (var i = party.length; i < PARTY_SIZE; i++) cards.appendChild(emptySlot(doc));
    col.appendChild(cards);
    return col;
  }

  function partyView(doc, feed, opts) {
    var wrap = el(doc, 'div', 'view party');
    var list = sides(feed, opts);
    if (!list.length) return add(wrap, el(doc, 'div', 'empty', L(feed, 'nothing')));
    list.forEach(function (s) { wrap.appendChild(partyPanel(doc, feed, opts, s)); });
    return wrap;
  }

  function half(doc, feed, h, opts, key) {
    var d = el(doc, 'div', 'half ' + key + (h && h.fallen ? ' fallen' : '') + (h && h.species ? '' : ' none'));
    if (!h || !h.species) return add(d, el(doc, 'span', 'dash', '-'));
    var txt = el(doc, 'div', 'htext');
    add(txt, el(doc, 'span', 'name', h.name || '?'));
    if (opts.level && h.level) add(txt, el(doc, 'span', 'lv', 'Lv' + h.level));
    if (h.fallen) add(txt, el(doc, 'span', 'chip fnt', L(feed, 'fallen')));
    return add(d, tile(doc, feed, h.species, h.name, false), txt);
  }

  // Soul Link pairs: your half, the link, your partner's half, in two aligned columns. A pair with a fallen half is broken: drawn
  // crossed out and grey, still readable.
  function linksView(doc, feed, opts) {
    var wrap = el(doc, 'div', 'view links');
    var panel = el(doc, 'section', 'panel');
    var rows = arr(feed.links);
    if (SANS[opts.style] && rows.length) {
      var me = obj(feed.me).label || L(feed, 'you');
      var pa = obj(feed.partner).label || L(feed, 'partner');
      panel.appendChild(add(el(doc, 'div', 'link-head'), el(doc, 'span', 'who me', me), el(doc, 'span', 'tie-head'), el(doc, 'span', 'who partner', pa)));
    }
    if (!rows.length) panel.appendChild(el(doc, 'div', 'empty', L(feed, 'nothing')));
    rows.forEach(function (r) {
      r = obj(r);
      var broken = (obj(r.me).fallen || obj(r.partner).fallen);
      var row = el(doc, 'div', 'link' + (broken ? ' broken' : ''));
      if (opts.area) row.appendChild(el(doc, 'div', 'where', r.area || '?'));
      add(row, half(doc, feed, obj(r.me), opts, 'me'), el(doc, 'span', 'tie', SANS[opts.style] ? '' : '<>'), half(doc, feed, obj(r.partner), opts, 'partner'));
      panel.appendChild(row);
    });
    wrap.appendChild(panel);
    return wrap;
  }

  function graveyardView(doc, feed, opts, limit) {
    var wrap = el(doc, 'div', 'view graveyard');
    var panel = el(doc, 'section', 'panel');
    var all = arr(feed.graveyard).filter(function (g) { return opts.side === 'both' || g.side === opts.side; });
    var list = limit ? all.slice(-limit) : all;
    if (opts.grave === 'wall') return add(wrap, wallPanel(doc, feed, opts, all, list));
    add(panel, add(el(doc, 'div', 'side-title'), el(doc, 'span', 'k', L(feed, 'deaths') + ': '), el(doc, 'span', 'v', all.length)));
    if (!list.length) panel.appendChild(el(doc, 'div', 'empty', L(feed, 'nothing')));
    list.forEach(function (g) {
      g = obj(g);
      var row = el(doc, 'div', 'grave ' + (g.side === 'partner' ? 'partner' : 'me'));
      add(row, tile(doc, feed, g.species, g.name, false));
      var name = (opts.nick && g.nick) ? g.nick + ' (' + (g.name || '?') + ')' : (g.name || '?');
      add(row, el(doc, 'span', 'name', name));
      if (opts.level && g.level) add(row, el(doc, 'span', 'lv', 'Lv' + g.level));
      if (opts.area && g.area) add(row, el(doc, 'span', 'area', g.area));
      panel.appendChild(row);
    });
    wrap.appendChild(panel);
    return wrap;
  }

  // The wall of the fallen: one headstone per Pokémon lost, with a halo, its picture, its name and where it fell
  function wallPanel(doc, feed, opts, all, list) {
    var panel = el(doc, 'section', 'panel wall');
    add(panel, add(el(doc, 'div', 'side-title'), el(doc, 'span', 'k', L(feed, 'wall') + ' '), el(doc, 'span', 'v', all.length)));
    if (!list.length) return add(panel, el(doc, 'div', 'empty', L(feed, 'nothing')));
    var grid = el(doc, 'div', 'wall-grid');
    list.forEach(function (g) {
      g = obj(g);
      var stone = el(doc, 'div', 'grave stone ' + (g.side === 'partner' ? 'partner' : 'me'));
      add(stone, el(doc, 'span', 'halo'), tile(doc, feed, g.species, g.name, false),
        el(doc, 'span', 'name', (opts.nick && g.nick) ? g.nick : (g.name || '?')));
      if (opts.level && g.level) stone.appendChild(el(doc, 'span', 'lv', 'Lv' + g.level));
      if (opts.area && g.area) stone.appendChild(el(doc, 'span', 'area', g.area));
      grid.appendChild(stone);
    });
    return add(panel, grid);
  }

  // The eight badges: lit when won. gems (round stones), emblems (eight shapes of our own: a dark silhouette until won) or chips
  // (poker chips with the badge's number)
  function badgeRow(doc, mask, look) {
    if (PX && PX.badges >= 0) { // the trainer card's own badges, from the player's ROM; a dark, dim one until won
      var prow = el(doc, 'div', 'badges px-badges');
      for (var j = 0; j < 8; j++) prow.appendChild(el(doc, 'span', 'badge px-badge pb' + j + ((mask >> j) & 1 ? ' on' : '')));
      return prow;
    }
    var row = el(doc, 'div', 'badges' + (look && look !== 'gems' ? ' b-' + look : ''));
    for (var i = 0; i < 8; i++) {
      var on = (mask >> i) & 1;
      var b = el(doc, 'span', 'badge' + (look === 'emblems' ? ' e' + i : '') + (on ? ' on' : ''), look === 'chips' ? i + 1 : undefined);
      b.style.setProperty('--gem', BADGE_COLORS[i]);
      row.appendChild(b);
    }
    return row;
  }

  // Lives (a challenge with lives: the feed's lives and lives_max per player; nothing is drawn without them): a big number in a
  // shape, and a grid of hearts, the remaining ones in colour and the lost ones dark
  var HEARTS_MAX = 60;
  function livesOf(d) {
    d = obj(d);
    var n = Math.floor(Number(d.lives)), max = Math.floor(Number(d.lives_max));
    if (!(max > 0) || !(n >= 0) || d.lives === null || d.lives === undefined || d.lives_max === null) return null;
    max = Math.min(max, HEARTS_MAX);
    return { n: Math.min(n, max), max: max };
  }
  function livesBlock(doc, feed, opts, key, d) {
    var lv = livesOf(d);
    if (!lv) return null;
    var box = el(doc, 'div', 'lives ' + key + ' shape-' + opts.lives);
    add(box, add(el(doc, 'div', 'lives-num'), el(doc, 'span', 'n', lv.n), el(doc, 'span', 'k', L(feed, 'lives'))));
    var right = el(doc, 'div', 'lives-side');
    right.appendChild(el(doc, 'div', 'lives-who', obj(d).label || ''));
    var hearts = el(doc, 'div', 'hearts');
    for (var i = 0; i < lv.max; i++) hearts.appendChild(el(doc, 'span', 'heart' + (i < lv.n ? '' : ' lost')));
    return add(box, add(right, hearts));
  }

  // The Gym Leaders of the player's game (pixel look only; names and pictures read from the ROM): lit when the badge is won, a silhouette
  // before. Leader n gives badge n.
  function leadersRow(doc, mask) {
    if (!PX || !PX.leaders.length) return null;
    var row = el(doc, 'div', 'leaders');
    PX.leaders.forEach(function (l) {
      var n = Math.floor(Number(obj(l).n));
      if (!(n >= 1 && n <= 8)) return;
      var won = (mask >> (n - 1)) & 1;
      var cell = el(doc, 'span', 'leader l' + n + (won ? ' on' : ''));
      var img = doc.createElement('img');
      img.className = 'leader-img';
      img.alt = '';
      img.src = '/leader/' + n + '.png'; // a number 1-8 only
      cell.appendChild(img);
      if (won) cell.appendChild(el(doc, 'span', 'leader-name', obj(l).name));
      row.appendChild(cell);
    });
    return row;
  }

  // "Badges 3/8": a label and a value, so the 5e styles can set the value apart
  function stat(doc, k, v, kind) {
    return add(el(doc, 'span', 'stat ' + kind), el(doc, 'span', 'k', k + ' '), el(doc, 'span', 'v', v));
  }

  function progressView(doc, feed, opts) {
    var wrap = el(doc, 'div', 'view progress');
    var list = sides(feed, opts);
    if (!list.length) return add(wrap, el(doc, 'div', 'empty', L(feed, 'nothing')));
    list.forEach(function (s) {
      var p = el(doc, 'section', 'panel side ' + s.key);
      p.appendChild(el(doc, 'div', 'side-title', s.d.label || ''));
      add(p, badgeRow(doc, s.d.badge_mask || 0, opts.badges), opts.pn_leaders ? leadersRow(doc, s.d.badge_mask || 0) : null);
      var stats = el(doc, 'div', 'stats');
      add(stats, stat(doc, L(feed, 'badges'), (s.d.badges || 0) + '/8', 'num'), stat(doc, L(feed, 'time'), fmtTime(s.d.minutes), 'num'),
        stat(doc, L(feed, 'deaths'), s.d.deaths || 0, 'num'));
      if (opts.area && s.d.area) stats.appendChild(stat(doc, L(feed, 'area'), s.d.area, 'where'));
      p.appendChild(stats);
      if (opts.pn_lives) add(p, livesBlock(doc, feed, opts, s.key, s.d));
      wrap.appendChild(p);
    });
    if (feed.room) wrap.appendChild(el(doc, 'div', 'room', feed.room));
    return wrap;
  }

  function allView(doc, feed, opts) {
    var wrap = el(doc, 'div', 'view all');
    if (opts.pn_progress) wrap.appendChild(progressView(doc, feed, opts));
    if (opts.pn_party) wrap.appendChild(partyView(doc, feed, opts));
    if (opts.pn_links && feed.challenge && feed.challenge.soul_link) wrap.appendChild(linksView(doc, feed, opts));
    if (opts.pn_grave && arr(feed.graveyard).length) wrap.appendChild(graveyardView(doc, feed, opts, 6));
    return wrap;
  }

  function hasArt(feed, name) { return ART.indexOf(name) >= 0 && arr(feed.art).indexOf(name) >= 0; }
  function artImg(doc, name, cls) {
    var img = doc.createElement('img');
    img.className = cls;
    img.alt = '';
    img.src = '/art/' + name + '.png'; // a fixed name from ART: nothing from the feed or the URL reaches the address
    return img;
  }

  // A capture zone: transparent inside (OBS shows the game, the second screen or the webcam behind it), a frame and corner marks
  function zone(doc, feed, cls, label) {
    var z = el(doc, 'div', 'zone ' + cls);
    add(z, el(doc, 'span', 'corner c1'), el(doc, 'span', 'corner c2'), el(doc, 'span', 'corner c3'), el(doc, 'span', 'corner c4'), el(doc, 'span', 'zone-k', L(feed, label)));
    return z;
  }

  // Puts `node` on a rectangle of the scene (layout pixels; 16 to the rem)
  function at(node, r) {
    // through the style object: the page's content policy refuses a style attribute
    node.style.left = r.x / 16 + 'rem';
    node.style.top = r.y / 16 + 'rem';
    node.style.width = r.w / 16 + 'rem';
    node.style.height = r.h / 16 + 'rem';
    return node;
  }

  // The places a Pokelink theme takes (OBS draws the theme itself above this page): the player's own team strip makes way, we draw our
  // frame with the name (and the light plate), a theme in the side column hides what stood under the webcam, and in the vertical scene
  // the other player's panel moves to its band
  function placeThemes(doc, feed, wrap, team, pl) {
    var panels = {};
    Array.prototype.slice.call(team.childNodes).forEach(function (n) {
      var m = /(^| )(me|partner)( |$)/.exec(n.className || '');
      if (m) panels[m[2]] = n;
    });
    if (Object.keys(pl.frame).length) wrap.className += ' pl-on';
    if (pl.column) wrap.className += ' pl-column';
    ['me', 'partner'].forEach(function (side) {
      var p = panels[side];
      if (pl.frame[side]) {
        if (p) p.className += ' pl-gone';
        var frame = at(el(doc, 'section', 'panel pl-slot ' + side), pl.frame[side]);
        frame.appendChild(el(doc, 'span', 'pl-name', obj(obj(feed)[side]).label || ''));
        wrap.appendChild(frame);
        if (pl.plate[side]) wrap.appendChild(at(el(doc, 'div', 'pl-plate'), pl.plate[side]));
      } else if (p && pl.own[side]) {
        p.className += ' pl-own';
        wrap.appendChild(at(p, pl.own[side]));
      }
    });
  }

  // The scene: one 1920x1080 source with every element. The title and logo with the badges on top; the game's zone; beside it the
  // webcam with the name plate (two names for a collab), the second screen (DS layout), the lives and the fallen; the team below;
  // a call-to-action band and the streamer's own decorative pictures when there are any.
  // With format=vertical (phase) the same elements are laid out for a 1080x1920 canvas: the game's zone (1080x720) on top, then
  // the title row, the webcam (beside it the plate and the lives; the second screen takes the webcam's neighbour in the DS layout),
  // the fallen, the team as two 3x2 panels and the call-to-action band at the foot. obs.css draws the grid (.view.scene.vertical).
  function sceneView(doc, feed, opts) {
    var o = {};
    for (var k in opts) o[k] = opts[k];
    var vert = o.format === 'vertical';
    if (o.slots === 'auto') o.slots = vert ? '3x2' : '6x1';
    // The webcam's hole sits in the side column (side), over a corner of the game's zone (top-left ... bottom-right) or is not drawn (off)
    var camCorner = /^(top|bottom)-(left|right)$/.test(o.cam);
    var wrap = el(doc, 'div', 'view scene' + (vert ? ' vertical' : '') + (o.screen === 'ds' ? ' layout-ds' : '') + (o.mirror ? ' mirror' : '')
      + (camCorner ? ' cam-corner cam-' + o.cam : '') + (o.cam === 'off' ? ' cam-off' : ''));
    var me = obj(feed.me), pa = obj(feed.partner);
    var top = el(doc, 'div', 'top-bar');
    var logo = el(doc, 'div', 'logo');
    if (hasArt(feed, 'logo')) logo.appendChild(artImg(doc, 'logo', 'logo-img'));
    if (o.title) logo.appendChild(el(doc, 'span', 'title-text', o.title));
    top.appendChild(logo);
    var pl = o.pl || null;
    if (me.party && o.pn_progress) add(top, el(doc, 'span', 'badges-k', L(feed, 'badges')), badgeRow(doc, me.badge_mask || 0, o.badges));
    var game = zone(doc, feed, 'game', 'game');
    if (vert) wrap.appendChild(game); // the game's zone is the first row, edge to edge
    wrap.appendChild(top);
    if (!vert) wrap.appendChild(game);
    var side = el(doc, 'div', 'side-col');
    var cam = o.cam === 'off' ? null : zone(doc, feed, 'cam', 'camera');
    if (cam && camCorner) { game.appendChild(cam); cam = null; } // the hole is inside the game's zone, so it can never leave the game's frame
    var screen2 = o.screen === 'ds' ? zone(doc, feed, 'screen2', 'screen2') : null;
    var plate = null;
    if (o.name) {
      plate = add(el(doc, 'div', 'plate'), el(doc, 'span', 'pname', o.name));
      if (o.name2) add(plate, el(doc, 'span', 'amp', '&'), el(doc, 'span', 'pname', o.name2));
    }
    var l1 = o.pn_lives && o.side !== 'partner' ? livesBlock(doc, feed, o, 'me', me) : null;
    var l2 = o.pn_lives && o.side !== 'me' ? livesBlock(doc, feed, o, 'partner', pa) : null;
    var lives = l1 || l2 ? add(el(doc, 'div', 'lives-box'), l1, l2) : null;
    var grave = o.pn_grave && arr(feed.graveyard).length ? graveyardView(doc, feed, o, 8).firstChild : null;
    var cta = o.cta ? add(el(doc, 'div', 'cta'), el(doc, 'span', 'star', '★'), el(doc, 'span', 'cta-text', o.cta), el(doc, 'span', 'star', '★')) : null;
    if (vert) {
      // the media row: the webcam (and the second screen) with the plate and the lives beside or under it
      add(side, plate, lives);
      var media = add(el(doc, 'div', 'media-row'), cam, screen2, side);
      wrap.appendChild(media);
      if (grave) wrap.appendChild(grave);
    } else {
      add(side, cam, plate, screen2, lives, grave, cta);
      wrap.appendChild(side);
    }
    var team = el(doc, 'div', 'team-row');
    if (o.pn_party) sides(feed, o).forEach(function (s) { team.appendChild(partyPanel(doc, feed, o, s)); });
    wrap.appendChild(team);
    if (vert && cta) wrap.appendChild(cta);
    ['art1', 'art2'].forEach(function (a) { if (hasArt(feed, a)) wrap.appendChild(artImg(doc, a, 'deco ' + a)); });
    if (pl) placeThemes(doc, feed, wrap, team, pl);
    return wrap;
  }

  function guideView(doc, feed, opts) {
    var wrap = el(doc, 'div', 'view guide');
    var g = obj(feed.guide);
    var p = el(doc, 'section', 'panel guide-card');
    wrap.appendChild(p);
    if (!g.area && !arr(g.wild).length && !g.items_n) {
      p.appendChild(el(doc, 'div', 'empty', L(feed, 'nothing')));
      return wrap;
    }
    var head = add(el(doc, 'div', 'guide-head'), el(doc, 'span', 'guide-area', g.area || ''));
    if (g.spent === true) head.appendChild(el(doc, 'span', 'guide-spent', L(feed, 'guide_spent')));
    p.appendChild(head);
    var items = add(el(doc, 'div', 'guide-sec'), el(doc, 'div', 'guide-k', L(feed, 'guide_items') + ' ' + (g.items_got || 0) + '/' + (g.items_n || 0)));
    arr(g.items).forEach(function (it) {
      it = obj(it);
      var row = el(doc, 'div', 'guide-row item' + (it.got ? ' got' : ''));
      add(row, el(doc, 'span', 'mark', it.got ? '✓' : '•'), el(doc, 'span', 'gname', (it.name || '') + (it.qty > 1 ? ' x' + it.qty : '')));
      if (it.hidden) row.appendChild(el(doc, 'span', 'gnote', L(feed, 'guide_hidden')));
      items.appendChild(row);
    });
    p.appendChild(items);
    if (g.gifts_n) {
      var gifts = add(el(doc, 'div', 'guide-sec'), el(doc, 'div', 'guide-k', L(feed, 'guide_gifts') + ' ' + (g.gifts_got || 0) + '/' + g.gifts_n));
      arr(g.gifts).forEach(function (it) {
        it = obj(it);
        var row = el(doc, 'div', 'guide-row gift' + (it.got ? ' got' : ''));
        add(row, el(doc, 'span', 'mark', it.got ? '✓' : '•'),
          el(doc, 'span', 'gname', (it.name || '') + (it.qty > 1 ? ' x' + it.qty : '') + (it.lv ? ' · ' + it.lv : '')));
        if (it.may === true) row.appendChild(el(doc, 'span', 'gnote', L(feed, 'guide_may')));
        gifts.appendChild(row);
      });
      p.appendChild(gifts);
    }
    if (g.shops_n) {
      var shops = add(el(doc, 'div', 'guide-sec'), el(doc, 'div', 'guide-k', L(feed, 'guide_shops') + ' ' + arr(g.shops).length + '/' + g.shops_n));
      arr(g.shops).forEach(function (it) {
        it = obj(it);
        add(shops, add(el(doc, 'div', 'guide-row shop'), el(doc, 'span', 'gname', it.name || ''), el(doc, 'span', 'glv', it.bp ? (it.price || 0) + ' BP' : '$' + (it.price || 0))));
      });
      p.appendChild(shops);
    }
    arr(g.wild).forEach(function (w) {
      w = obj(w);
      var sec = add(el(doc, 'div', 'guide-sec'), el(doc, 'div', 'guide-k', (w.label || '') + ' ' + arr(w.mons).length + '/' + (w.n || 0)));
      arr(w.mons).forEach(function (m) {
        m = obj(m);
        var row = el(doc, 'div', 'guide-row wild');
        if (speciesOf(m.s)) row.appendChild(tile(doc, feed, m.s, m.name, false));
        add(row, el(doc, 'span', 'gname', m.name || ''), el(doc, 'span', 'glv', m.lv || ''), el(doc, 'span', 'gpct', (m.p || 0) + '%'));
        sec.appendChild(row);
      });
      p.appendChild(sec);
    });
    return wrap;
  }

  var RENDER = { all: allView, party: partyView, links: linksView, graveyard: function (d, f, o) { return graveyardView(d, f, o, 0); }, progress: progressView, scene: sceneView, guide: guideView };

  // Clears `host` and draws the view
  function render(doc, host, feed, opts, view) {
    while (host.firstChild) host.removeChild(host.firstChild);
    feed = obj(feed);
    pageLang(doc, feed);
    PX = pixelOf(doc, feed, opts);
    try {
      if (!feed.live) {
        host.appendChild(add(el(doc, 'div', 'view'), add(el(doc, 'section', 'panel'), el(doc, 'div', 'empty', L(feed, 'waiting')))));
        return;
      }
      host.appendChild((RENDER[view] || allView)(doc, feed, opts));
    } finally {
      PX = null;
    }
  }

  // What the pixel look draws with: null for the smooth look, or when the game has not sent its font yet (then the text stays plain). The
  // atlas pictures are put in CSS variables (CSSOM only: a strict CSP forbids inline styles), their address carrying the scale and the
  // version, so a changed atlas is fetched again.
  function pixelOf(doc, feed, opts) {
    if (opts.look !== 'pixel') return null;
    var px = obj(feed.pixel), glyphs = obj(px.glyphs);
    if (!Object.keys(glyphs).length) return null;
    var u = unitOf(opts), v = Math.floor(Number(px.v)) || 0;
    var de = doc.documentElement;
    de.style.setProperty('--px-ink', 'url(/font/ink.png?u=' + u + '&v=' + v + ')');
    de.style.setProperty('--px-shadow-img', 'url(/font/shadow.png?u=' + u + '&v=' + v + ')');
    var cols = Math.floor(Number(px.cols));
    return { glyphs: glyphs, cols: cols >= 1 && cols <= 64 ? cols : 16, u: u, badges: Math.floor(Number(px.badges)) >= 0 ? Math.floor(Number(px.badges)) : -1,
      leaders: arr(px.leaders) };
  }

  // Theme: palette variables, style class, scale, background. Only CSSOM calls (a strict CSP forbids inline style attributes)
  function applyTheme(doc, opts, view) {
    var p = PALETTES[opts.palette] || PALETTES.textbox;
    var de = doc.documentElement;
    Object.keys(p).forEach(function (k) { de.style.setProperty('--' + k, p[k]); });
    de.style.setProperty('--scale', opts.scale);
    var cls = ['style-' + opts.style, 'layout-' + opts.layout, opts.bg ? 'bg-clear' : 'bg-solid'];
    if (SANS[opts.style]) cls.push('sans');
    var th = THEMES[opts.theme];
    if (th) {
      var vars = {};
      Object.keys(th.vars).forEach(function (k) { vars[k] = th.vars[k]; });
      if (opts.tone === 'b') Object.keys(th.b).forEach(function (k) { vars[k] = th.b[k]; });
      Object.keys(vars).forEach(function (k) { de.style.setProperty('--th-' + k, vars[k]); });
      cls.push('theme-' + opts.theme);
      if (opts.tone === 'b') cls.push('tone-b');
    }
    if (opts.look === 'pixel') {
      cls.push('look-pixel', 'pxb-' + opts.pxborder);
      var u = unitOf(opts);
      de.style.setProperty('--gu', u + 'px');
      de.style.setProperty('--px-fg', opts.pxfg ? '#' + opts.pxfg : p.text);
      de.style.setProperty('--px-shade', opts.pxshadow ? '#' + opts.pxshadow : p.shade);
      de.style.setProperty('--px-bg', opts.pxbg ? '#' + opts.pxbg : p.fill);
      de.style.setProperty('--px-edge', opts.pxedge ? '#' + opts.pxedge : p.edge);
    }
    if (view === 'scene') cls.push('view-scene'); // the canvas is the whole page: no body padding (obs.css)
    if (view === 'scene' && opts.format === 'vertical') cls.push('format-vertical');
    if (opts.skin && opts.skin !== 'default') {
      cls.push('skin-' + opts.skin);
      var sk = SKINS[opts.skin];
      if (sk) Object.keys(sk.colours).forEach(function (k) { de.style.setProperty('--sk-' + k.replace('_', '-'), sk.colours[k]); });
      else {
        addSkinSheet(doc, opts.skin);
        if (view === 'scene') addSkinFrame(doc, opts);
      }
    }
    doc.body.className = cls.join(' ');
  }

  // A streamer's own frame picture (no CSS needed): /skin/<name>/frame.png (frame-vertical.png for the vertical scene, and none if that file is
  // absent) is drawn as a layer over the whole scene, sized to the scene (obs.css .skin-frame). With frame=instead our own frame (the zones'
  // borders, corner marks and labels, and the solid background) is hidden, but only once the picture loaded: a missing file leaves ours.
  function addSkinFrame(doc, opts) {
    if (!SKIN_NAME.test(opts.skin) || !doc.body || !doc.createElement) return;
    var img = doc.createElement('img');
    img.className = 'skin-frame';
    img.alt = '';
    img.src = '/skin/' + opts.skin + '/' + (opts.format === 'vertical' ? 'frame-vertical.png' : 'frame.png'); // a fixed name: nothing from the feed reaches the address
    img.onload = function () { doc.body.className += ' has-frame' + (opts.frame === 'instead' ? ' frame-instead' : ''); };
    img.onerror = function () { if (img.parentNode) img.parentNode.removeChild(img); };
    doc.body.appendChild(img);
  }

  // A streamer's own skin: its stylesheet goes into the head after ours (applyTheme runs once per page; the server serves it only if it passes its caps; the CSP
  // keeps it a stylesheet: no script, no remote address). A missing folder is a 404 the browser ignores.
  function addSkinSheet(doc, name) {
    if (!SKIN_NAME.test(name) || !doc.head || !doc.createElement) return;
    var href = '/skin/' + name + '/skin.css';
    var link = doc.createElement('link');
    link.rel = 'stylesheet';
    link.href = href;
    doc.head.appendChild(link);
  }

  // Browser entry: theme, then poll the feed. A failed poll keeps what is drawn and tries again
  function start(win) {
    var doc = win.document;
    var opts = parseParams(win.location.search);
    var view = viewFromPath(win.location.pathname);
    var host = doc.getElementById('obs-root');
    applyTheme(doc, opts, view);
    var busy = false;
    var last = null;
    function tick() {
      if (busy) return;
      busy = true;
      // redraw only when the feed changed: the icons are not fetched again every second and nothing flickers
      win.fetch('/api/' + view, { cache: 'no-store' }).then(function (r) { return r.text(); }).then(function (body) {
        if (body !== last) {
          render(doc, host, JSON.parse(body), opts, view);
          last = body;
        }
        busy = false;
      }, function () { busy = false; });
    }
    tick();
    return win.setInterval(tick, opts.refresh);
  }

  // In the browser the page starts itself (a strict CSP forbids an inline script to do it)
  if (typeof window !== "undefined" && window.document && window.document.getElementById && window.document.getElementById("obs-root")) start(window);

  return {
    DEFAULTS: DEFAULTS, SKINS: SKINS, SKIN_BUNDLED: SKIN_BUNDLED, CHOICES: CHOICES, VIEWS: VIEWS, PALETTES: PALETTES, THEMES: THEMES, TEXTS: TEXTS, cleanText: cleanText,
    cleanColour: cleanColour, addSkinFrame: addSkinFrame, unitOf: unitOf, parseParams: parseParams, slotsOf: slotsOf, viewFromPath: viewFromPath, fmtTime: fmtTime, render: render, applyTheme: applyTheme, start: start
  };
});
