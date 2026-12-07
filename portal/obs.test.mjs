// SPDX-License-Identifier: GPL-3.0-or-later

// Tests of the OBS view's page script (portal/project/obs/obs.js): URL parameters and rendering from a JSON feed, with a small DOM stub
// (no browser). Run by `node --test portal/*.test.mjs` (check.sh). Also keeps the page's defaults equal to the portal's (obs_prefs.gd).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import zlib from 'node:zlib';

const here = dirname(fileURLToPath(import.meta.url));
const require = createRequire(import.meta.url);
const Obs = require('./project/obs/obs.js');

// ---- a DOM stub: elements with children, class names, text and a style that records custom properties ----
class El {
  constructor(tag) {
    this.tagName = tag; this.className = ''; this._text = ''; this.children = [];
    this.props = {};
    this.style = { setProperty: (k, v) => { this.props[k] = v; } };
  }
  set textContent(v) { this._text = String(v); this.children = []; }
  get textContent() { return this._text + this.children.map((c) => c.textContent).join(''); }
  appendChild(c) { this.children.push(c); return c; }
  removeChild(c) { this.children = this.children.filter((x) => x !== c); return c; }
  get firstChild() { return this.children[0] ?? null; }
}
const doc = () => ({ createElement: (t) => new El(t), documentElement: new El('html'), body: new El('body'), getElementById: () => new El('div') });
const walk = (n, out = []) => { out.push(n); n.children.forEach((c) => walk(c, out)); return out; };
const byClass = (n, cls) => walk(n).filter((e) => e.className.split(' ').includes(cls));
function draw(feed, params = '', view = 'all') {
  const d = doc(); const host = new El('div');
  Obs.render(d, host, feed, Obs.parseParams(params), view);
  return host;
}

const feed = {
  v: 1, live: true, challenge: { soul_link: true, permadeath: true }, room: '',
  labels: { waiting: 'Waiting for the game...', nothing: 'Nothing yet', deaths: 'Deaths', badges: 'Badges', time: 'Time', area: 'Area', you: 'You', partner: 'Partner' },
  me: { label: 'You', badges: 2, badge_mask: 5, minutes: 125, area: 'Route 101', deaths: 1,
    party: [{ species: 12, name: 'Butterfree', nick: 'Wing', level: 14, hp: 5, max: 40, status: ['psn'], shiny: false, egg: false },
      { species: 25, name: 'Pikachu', nick: '', level: 9, hp: 0, max: 22, status: [], shiny: true, egg: false }] },
  partner: { label: 'Partner', badges: 1, badge_mask: 1, minutes: 80, area: 'Route 102', deaths: 0,
    party: [{ species: 25, name: 'Pikachu', nick: '', level: 7, hp: 22, max: 22, status: [], shiny: false, egg: false }] },
  links: [{ area: 'Route 102', me: { species: 12, name: 'Butterfree', level: 3, fallen: false }, partner: { species: 25, name: 'Pikachu', level: 5, fallen: false } },
    { area: 'Route 103', me: { species: 25, name: 'Pikachu', level: 4, fallen: true }, partner: {} }],
  graveyard: [{ side: 'me', species: 25, name: 'Pikachu', level: 4, area: 'Route 103', nick: 'Zap' }],
  deaths: { me: 1, partner: 0, total: 1 },
};

test('parseParams: defaults, good values, bad values', () => {
  const d = Obs.parseParams('');
  assert.deepEqual({ ...d, refresh: undefined }, { ...Obs.DEFAULTS, refresh: undefined });
  assert.equal(d.refresh, 1000);
  const p = Obs.parseParams('?style=modern&palette=night&scale=1.5&bg=solid&layout=row&side=me&hp=0&nick=off&status=false&refresh=500');
  assert.deepEqual([p.style, p.palette, p.scale, p.bg, p.layout, p.side, p.hp, p.nick, p.status, p.refresh], ['modern', 'night', '1.5', false, 'row', 'me', false, false, false, 500]);
  const bad = Obs.parseParams('style=neon&scale=9&side=all&hp=maybe&refresh=5&bg=1&%E0%A4%A=x&level');
  assert.deepEqual([bad.style, bad.scale, bad.side, bad.hp, bad.refresh, bad.bg], ['broadcast', '1', 'both', true, 1000, true]);
  assert.equal(Obs.parseParams('bg=transparent').bg, true);
});

test('viewFromPath: the view of the URL, anything else is all', () => {
  assert.equal(Obs.viewFromPath('/view/links'), 'links');
  assert.equal(Obs.viewFromPath('/view/graveyard/'), 'graveyard');
  assert.equal(Obs.viewFromPath('/view/nope'), 'all');
  assert.equal(Obs.viewFromPath('/'), 'all');
  assert.equal(Obs.viewFromPath('/view/../x'), 'all');
});

test('fmtTime', () => {
  assert.equal(Obs.fmtTime(125), '2h 05m');
  assert.equal(Obs.fmtTime(0), '0h 00m');
  assert.equal(Obs.fmtTime('x'), '0h 00m');
});

test('party view: both parties, nicknames, levels, hp bars, status chips', () => {
  const h = draw(feed, '', 'party');
  assert.equal(byClass(h, 'side').length, 2);
  assert.equal(byClass(h, 'mon').length, 3);
  const text = h.textContent;
  assert.ok(text.includes('Wing') && text.includes('Lv14') && text.includes('5/40') && text.includes('PSN'));
  assert.equal(byClass(h, 'fainted').length, 1);
  assert.equal(byClass(h, 'low').length, 2); // 13% and 0%
  assert.equal(byClass(h, 'fill')[0].props.width, '13%');
});

test('party view: the field switches and the side filter', () => {
  const h = draw(feed, 'nick=0&level=0&hp=0&status=0&area=0&side=partner', 'party');
  assert.equal(byClass(h, 'side').length, 1);
  const t = h.textContent;
  assert.ok(!t.includes('Lv') && byClass(h, 'hp').length === 0 && byClass(h, 'chips').length === 0 && !t.includes('Route 102'));
  const me = draw(feed, 'nick=0&side=me', 'party').textContent;
  assert.ok(!me.includes('Wing') && me.includes('Butterfree'));
});

test('links view: pairs, a one-sided area, a broken link', () => {
  const h = draw(feed, '', 'links');
  assert.equal(byClass(h, 'link').length, 2);
  assert.equal(byClass(h, 'broken').length, 1);
  assert.equal(byClass(h, 'none').length, 1);
  assert.ok(h.textContent.includes('Route 102') && h.textContent.includes('Butterfree'));
});

test('graveyard view: counts and lists the fallen, honours the side', () => {
  const h = draw(feed, '', 'graveyard');
  assert.ok(h.textContent.includes('Deaths: 1') && h.textContent.includes('Zap (Pikachu)') && h.textContent.includes('Route 103'));
  assert.ok(draw(feed, 'side=partner', 'graveyard').textContent.includes('Nothing yet'));
});

test('progress view: badges lit by the mask, time, deaths, area; the room only when the feed has it', () => {
  const h = draw(feed, '', 'progress');
  const rows = byClass(h, 'badges');
  assert.equal(rows.length, 2);
  assert.deepEqual(rows[0].children.map((b) => b.className.includes(' on')), [true, false, true, false, false, false, false, false]);
  assert.ok(h.textContent.includes('Badges 2/8') && h.textContent.includes('Time 2h 05m') && h.textContent.includes('Deaths 1') && h.textContent.includes('Area Route 101'));
  assert.equal(byClass(h, 'room').length, 0);
  assert.equal(byClass(draw({ ...feed, room: 'ABCD1234' }, '', 'progress'), 'room').length, 1);
});

test('all view: progress, parties, links when Soul Link is on, a short graveyard', () => {
  const h = draw(feed, '', 'all');
  assert.ok(byClass(h, 'progress').length === 1 && byClass(h, 'party').length === 1 && byClass(h, 'links').length === 1 && byClass(h, 'graveyard').length === 1);
  const off = draw({ ...feed, challenge: { soul_link: false } }, '', 'all');
  assert.equal(byClass(off, 'links').length, 0);
});

test('waiting and empty feeds draw something, never throw', () => {
  assert.ok(draw({ live: false, labels: feed.labels }, '', 'party').textContent.includes('Waiting'));
  assert.ok(draw({}, '', 'all').textContent.length > 0);
  assert.ok(draw({ live: true, me: { party: [] }, partner: [], links: [], graveyard: [] }, '', 'all').textContent.length > 0);
  assert.doesNotThrow(() => draw({ live: true, me: { party: [{}] }, links: [{}], graveyard: [{}] }, '', 'all'));
});

test('text from the game is only ever text: no markup is built from a nickname', () => {
  const evil = structuredClone(feed);
  evil.me.party[0].nick = '<img src=x onerror=alert(1)>';
  for (const style of Obs.CHOICES.style) {
    const h = draw(evil, 'style=' + style, 'all');
    assert.ok(walk(h).every((e) => e.tagName !== 'img'), style); // no icons in the feed: no image at all
    assert.ok(h.textContent.includes('<img src=x'), style);
  }
});

// ---- the broadcast, card and orb styles, the party grid, icons and monograms ----
test('parseParams: the 5e styles and the party slots', () => {
  const p = Obs.parseParams('style=orb&slots=3x2');
  assert.deepEqual([p.style, p.slots], ['orb', '3x2']);
  assert.equal(Obs.parseParams('slots=7x1').slots, 'auto');
  assert.equal(Obs.parseParams('').style, 'broadcast');
  const s = (q) => Obs.slotsOf(Obs.parseParams(q));
  assert.deepEqual([s('style=orb'), s(''), s('style=card'), s('style=pixel'), s('style=modern'), s('style=pixel&slots=3x2'), s('style=orb&slots=1x6')],
    ['6x1', '1x6', '1x6', '', '', '3x2', '1x6']);
});

// defect 1: a slot shape with slots=auto must not be stacked in a column (or a plain list): a tall card would stretch over the
// whole width and only the first one would show
test('a slot shape with slots=auto is a bar of six in every style and view; an explicit grid still wins', () => {
  for (const slot of Obs.CHOICES.slot.filter((x) => x !== 'auto')) for (const style of Obs.CHOICES.style) {
    assert.equal(Obs.slotsOf(Obs.parseParams(`slot=${slot}&style=${style}`)), '6x1', `${slot} ${style}`);
    assert.equal(Obs.slotsOf(Obs.parseParams(`slot=${slot}&style=${style}&slots=2x3`)), '2x3', `${slot} ${style} explicit`);
    for (const view of ['party', 'all']) {
      const grids = byClass(draw(feed, `slot=${slot}&style=${style}`, view), 'cards');
      assert.ok(grids.length === 2 && grids.every((g) => g.className.split(' ').includes('g6x1') && g.className.includes('slot-' + slot)), `${slot} ${style} ${view}`);
    }
  }
});

test('every style draws every view and every grid from the sample feed', () => {
  for (const style of Obs.CHOICES.style) for (const slots of Obs.CHOICES.slots) for (const view of Obs.VIEWS) {
    const h = draw(feed, `style=${style}&slots=${slots}`, view);
    assert.ok(h.textContent.length > 0, `${style} ${slots} ${view}`);
  }
});

test('every style shows six places per party; the 5e styles in the chosen grid, the 5d ones in their list', () => {
  for (const [q, grid] of [['', 'g1x6'], ['style=orb', 'g6x1'], ['style=card&slots=3x2', 'g3x2'], ['style=broadcast&slots=6x1', 'g6x1']]) {
    const h = draw(feed, q, 'party');
    const grids = byClass(h, 'cards');
    assert.ok(grids.length === 2 && grids.every((g) => g.className === 'cards ' + grid), q);
    assert.equal(byClass(grids[0], 'mon').length + byClass(grids[0], 'open').length, 6, q);
    assert.equal(byClass(grids[1], 'open').length, 5, q);
  }
  for (const style of ['pixel', 'modern']) {
    const old = draw(feed, 'style=' + style, 'party');
    const lists = byClass(old, 'cards');
    assert.ok(lists.length === 2 && lists.every((g) => g.className === 'cards'), style);
    assert.ok(lists.every((g) => byClass(g, 'mon').length + byClass(g, 'open').length === 6), style + ': six places, filled or open');
  }
});

test('a fainted Pokémon gets the FNT chip, a shiny one its mark', () => {
  const h = draw({ ...feed, labels: { ...feed.labels, fainted: 'FNT' } }, '', 'party');
  const fainted = byClass(h, 'fainted')[0];
  assert.equal(byClass(fainted, 'fnt')[0].textContent, 'FNT');
  assert.equal(byClass(h, 'shiny-mark').length, 1);
  assert.ok(byClass(byClass(h, 'shiny')[0], 'shiny-mark').length === 1);
  assert.equal(byClass(draw(feed, 'status=0', 'party'), 'fnt').length, 0);
});

test('icons only for the species the feed lists, from a number only; a monogram otherwise', () => {
  const h = draw({ ...feed, icons: [12] }, '', 'party');
  const imgs = walk(h).filter((e) => e.tagName === 'img');
  assert.equal(imgs.length, 1);
  assert.equal(imgs[0].src, '/icon/12.png');
  const mono = byClass(h, 'mono');
  assert.deepEqual(mono.map((m) => m.textContent), ['P', 'P']); // Pikachu twice
  assert.ok(mono[0].props['--tile'].startsWith('hsl('));
  const odd = { ...feed, icons: ['12', '../x', 25.5, -1, 99999, null], me: { ...feed.me, party: [{ ...feed.me.party[0], species: '../../etc' }] } };
  assert.equal(walk(draw(odd, '', 'all')).filter((e) => e.tagName === 'img').length, 0);
});

test('links view in the 5e styles: a head with both players, a fallen half marked and still named', () => {
  const h = draw({ ...feed, labels: { ...feed.labels, fallen: 'Fallen' } }, 'style=broadcast', 'links');
  assert.equal(byClass(h, 'link-head').length, 1);
  assert.ok(byClass(h, 'link-head')[0].textContent.includes('You') && byClass(h, 'link-head')[0].textContent.includes('Partner'));
  const broken = byClass(h, 'broken')[0];
  assert.ok(broken.textContent.includes('Pikachu') && broken.textContent.includes('Fallen'));
  assert.equal(byClass(broken, 'me')[0].className, 'half me fallen');
  assert.equal(byClass(draw(feed, 'style=pixel', 'links'), 'link-head').length, 0);
});

test('applyTheme: the 5e styles get the sans class and the team colours', () => {
  const d = doc();
  Obs.applyTheme(d, Obs.parseParams('style=card&palette=sky'));
  assert.equal(d.body.className, 'style-card layout-column bg-clear sans');
  assert.equal(d.documentElement.props['--a1'], '#3a9ff0');
  assert.ok(Object.values(Obs.PALETTES).every((p) => p.a1 && p.a2 && p.a1 !== p.a2));
});

test('applyTheme sets the palette variables, scale and classes', () => {
  const d = doc();
  Obs.applyTheme(d, Obs.parseParams('palette=emerald&style=modern&scale=2&bg=solid&layout=row'));
  assert.equal(d.documentElement.props['--line'], '#2fd37a');
  assert.equal(d.documentElement.props['--scale'], '2');
  assert.equal(d.body.className, 'style-modern layout-row bg-solid');
});

test('the page defaults equal the portal defaults (obs_prefs.gd CATALOG)', () => {
  const gd = readFileSync(join(here, 'project', 'obs_prefs.gd'), 'utf8');
  const entries = [...gd.matchAll(/\{"id": "(\w+)", "kind": "(\w+)", "default": ("[^"]*"|true|false), "url": "(\w*)"/g)];
  assert.ok(entries.length >= 10);
  for (const [, id, kind, def, url] of entries) {
    if (!url) continue;
    const value = def === 'true' ? true : def === 'false' ? false : def.slice(1, -1);
    assert.deepEqual(Obs.DEFAULTS[url], value, `${id} (${url})`);
  }
  // `format` is the scene address's own choice: the portal builds that address (obs_prefs.gd url_vertical), it is not a stored setting
  assert.equal(Object.keys(Obs.DEFAULTS).filter((k) => k !== 'format').length, entries.filter((e) => e[4]).length, 'every page option has a portal setting');
  // the choices the settings page offers are the ones the page accepts
  for (const [, id, , , url] of entries.filter((e) => e[2] === 'choice')) {
    const block = gd.slice(gd.indexOf(`{"id": "${id}"`)).split('\n').slice(0, 3).join('\n');
    const vals = [...block.matchAll(/\["([\w.-]+)", "/g)].map((m) => m[1]);
    assert.deepEqual(vals, Obs.CHOICES[url], id);
  }
  const views = [...gd.matchAll(/const VIEWS: Array\[String\] = \[([^\]]*)\]/g)][0][1].match(/"(\w+)"/g).map((s) => s.slice(1, -1));
  assert.deepEqual(views, Obs.VIEWS);
});

test('the shipped page uses no inline script and only local assets', () => {
  const html = readFileSync(join(here, 'project', 'obs', 'index.html'), 'utf8');
  assert.ok(!/<script>/i.test(html) && !/https?:\/\//i.test(html) && html.includes('src="/obs.js"') && html.includes('href="/obs.css"'));
  const js = readFileSync(join(here, 'project', 'obs', 'obs.js'), 'utf8').replace(/\/\/.*$/gm, ''); // without the comments
  assert.ok(!js.includes('innerHTML') && !js.includes('eval(') && !/https?:\/\//.test(js));
});

// ---- themes, slot styles, hero text, wall of the fallen, badge looks, lives, the scene ----
const lived = { ...feed, me: { ...feed.me, lives: 4, lives_max: 20 }, partner: { ...feed.partner, lives: 30, lives_max: 6 },
  labels: { ...feed.labels, lives: 'Lives', wall: 'Wall of the fallen', hello: 'Hello', my_name: 'my name is', game: 'Game', camera: 'Camera', screen2: 'Second screen' } };

test('cleanText and the text params: plain text, folded, capped; markup stays text', () => {
  assert.equal(Obs.cleanText('  Soul\n\tLink  '), 'Soul Link');
  assert.equal(Obs.cleanText('x'.repeat(80)).length, 32);
  assert.equal(Obs.cleanText(42), '');
  const p = Obs.parseParams('title=%3Cimg%20src%3Dx%20onerror%3Dalert(1)%3E&name=Ana&name2=Bea&cta=Subscribe');
  assert.equal(p.title, '<img src=x onerror=alert(1)>');
  const h = draw(feed, '?' + 'title=%3Cimg%20src%3Dx%3E&name=Ana&name2=Bea&cta=Subscribe', 'scene');
  assert.equal(walk(h).filter((e) => e.tagName === 'img').length, 0, 'a title is never an element');
  assert.equal(byClass(h, 'title-text')[0].textContent, '<img src=x>');
  assert.deepEqual(byClass(h, 'pname').map((e) => e.textContent), ['Ana', 'Bea']);
  assert.equal(byClass(h, 'cta-text')[0].textContent, 'Subscribe');
});

test('themes: CSS variables only through the CSSOM, tone b overrides, an unknown theme draws the plain look', () => {
  assert.ok(Object.keys(Obs.THEMES).length >= 3);
  for (const id of Object.keys(Obs.THEMES)) {
    const t = Obs.THEMES[id];
    for (const v of [...Object.values(t.vars), ...Object.values(t.b)]) assert.ok(!/expression|javascript:|@import|;|https?:/i.test(v), `${id}: ${v}`);
    const d = doc();
    Obs.applyTheme(d, Obs.parseParams(`theme=${id}&tone=b`));
    assert.ok(d.body.className.includes('theme-' + id) && d.body.className.includes('tone-b'), id);
    for (const k of Object.keys(t.b)) assert.equal(d.documentElement.props['--th-' + k], t.b[k], `${id} ${k}`);
  }
  const d = doc();
  Obs.applyTheme(d, Obs.parseParams('theme=neon'));
  assert.ok(!d.body.className.includes('theme-') && !Object.keys(d.documentElement.props).some((k) => k.startsWith('--th-')));
});

test('slot styles, hero text, vertical names and the 2x3 grid set their classes; tag and playing card print their parts', () => {
  const g = byClass(draw(feed, 'slot=capsule&hero=outline&vertical=1&slots=2x3', 'party'), 'cards')[0];
  assert.equal(g.className, 'cards g2x3 slot-capsule hero-outline vertical');
  assert.equal(byClass(g, 'mon').length + byClass(g, 'open').length, 6);
  const tag = draw(lived, 'slot=tag', 'party');
  assert.equal(byClass(tag, 'tag-head').length, 3);
  assert.ok(byClass(tag, 'tag-head')[0].textContent.includes('Hello') && byClass(tag, 'tag-head')[0].textContent.includes('my name is'));
  const card = draw(feed, 'slot=playing', 'party');
  assert.deepEqual(byClass(card, 'pip').slice(0, 2).map((e) => e.textContent), ['14', '14']);
  for (const slot of Obs.CHOICES.slot) for (const view of Obs.VIEWS) assert.ok(draw(lived, `slot=${slot}&theme=carbon`, view).textContent.length > 0, `${slot} ${view}`);
});

test('the slot colour: a measured tint only when it is #rrggbb, else the monogram hue; an egg is an unknown slot', () => {
  const h = draw({ ...feed, tints: { 12: '#a0c040', 25: 'red;background:url(x)' } }, 'slot=capsule', 'party');
  const mons = byClass(h, 'mon');
  assert.equal(mons[0].props['--mon'], '#a0c040');
  assert.ok(mons[1].props['--mon'].startsWith('hsl('));
  const egg = draw({ ...feed, me: { ...feed.me, party: [{ species: 25, egg: true, level: 1, hp: 10, max: 10 }] } }, 'slot=card', 'party');
  assert.equal(byClass(egg, 'unknown').length, 1);
});

test('the wall of the fallen: one stone each, with its name and area; the list stays the default', () => {
  const h = draw(lived, 'grave=wall', 'graveyard');
  assert.equal(byClass(h, 'wall').length, 1);
  const stones = byClass(h, 'stone');
  assert.equal(stones.length, 1);
  assert.ok(stones[0].textContent.includes('Zap') && stones[0].textContent.includes('Route 103') && byClass(stones[0], 'halo').length === 1);
  assert.ok(byClass(h, 'wall')[0].textContent.includes('Wall of the fallen'));
  assert.equal(byClass(draw(lived, '', 'graveyard'), 'wall').length, 0);
});

test('badge looks: gems by default, emblems with their shapes, chips with the number', () => {
  const rowOf = (q) => byClass(draw(feed, q, 'progress'), 'badges')[0];
  assert.equal(rowOf('').className, 'badges');
  const em = rowOf('badges=emblems');
  assert.equal(em.className, 'badges b-emblems');
  assert.deepEqual(em.children.map((b) => b.className).slice(0, 3), ['badge e0 on', 'badge e1', 'badge e2 on']);
  assert.deepEqual(rowOf('badges=chips').children.map((b) => b.textContent), ['1', '2', '3', '4', '5', '6', '7', '8']);
});

test('lives: shown only when the feed has them, clamped, one heart per life, the lost ones dark', () => {
  assert.equal(byClass(draw(feed, '', 'progress'), 'lives').length, 0);
  const h = draw(lived, 'lives=star', 'progress');
  const boxes = byClass(h, 'lives');
  assert.equal(boxes.length, 2);
  assert.equal(boxes[0].className, 'lives me shape-star');
  assert.equal(byClass(boxes[0], 'n')[0].textContent, '4');
  assert.equal(byClass(boxes[0], 'heart').length, 20);
  assert.equal(byClass(boxes[0], 'lost').length, 16);
  assert.equal(byClass(boxes[1], 'n')[0].textContent, '6', 'more lives than the most is clamped');
  for (const bad of [{ lives: 3 }, { lives: -1, lives_max: 5 }, { lives: 'x', lives_max: 5 }, { lives: 2, lives_max: 0 }, { lives: null, lives_max: 5 }]) {
    assert.equal(byClass(draw({ ...feed, me: { ...feed.me, ...bad }, partner: {} }, '', 'progress'), 'lives').length, 0, JSON.stringify(bad));
  }
  assert.equal(byClass(draw({ ...feed, me: { ...feed.me, lives: 5, lives_max: 9999 } }, '', 'progress'), 'heart').length, 60);
});

test('the scene: zones, the team, the lives and the fallen; DS adds a second screen; pictures only when the feed lists them', () => {
  const h = draw(lived, '', 'scene');
  assert.equal(byClass(h, 'scene')[0].className, 'view scene');
  assert.deepEqual(byClass(h, 'zone').map((z) => z.className), ['zone game', 'zone cam']);
  assert.equal(byClass(byClass(h, 'zone')[0], 'corner').length, 4);
  assert.equal(byClass(h, 'cards')[0].className, 'cards g6x1');
  assert.equal(byClass(h, 'lives').length, 2);
  assert.equal(byClass(h, 'grave').length, 1);
  assert.equal(byClass(h, 'plate').length + byClass(h, 'cta').length + byClass(h, 'title-text').length, 0, 'nothing the streamer did not write');
  assert.equal(walk(h).filter((e) => e.tagName === 'img').length, 0);
  const ds = draw({ ...lived, art: ['logo', 'art2', '../x', 'evil'] }, 'screen=ds&mirror=1', 'scene');
  assert.equal(byClass(ds, 'scene')[0].className, 'view scene layout-ds mirror');
  assert.equal(byClass(ds, 'screen2').length, 1);
  assert.deepEqual(walk(ds).filter((e) => e.tagName === 'img').map((e) => e.src), ['/art/logo.png', '/art/art2.png']);
});

test('the stylesheet loads only its own pixel font file and nothing from outside', () => {
  const css = readFileSync(join(here, 'project', 'obs', 'obs.css'), 'utf8');
  assert.ok(!/@import|https?:/i.test(css));
  // the one font file is the pixel look's own fallback, served by the portal from /obs-pixel.woff2 (see the pixel font test below)
  assert.deepEqual(css.match(/@font-face/g), ['@font-face'], 'one @font-face');
  assert.ok(/@font-face \{[^}]*src: url\(\/obs-pixel\.woff2\) format\("woff2"\)/.test(css));
  assert.ok(![...css.matchAll(/url\(([^)]*)\)/g)].some((m) => !/^\s*["']?(data:image\/svg\+xml|\/(badges|leader\/\d)\.png|\/obs-pixel\.woff2|var\(--px-)/.test(m[1])), 'only inline SVG textures and the portal\'s own pixel pictures');
});

// ---- the route guide card. It draws what the feed holds: the header, the counts, and the rows the player revealed ----
test('the route guide card: gifts and shops, counts always, rows only for what the feed revealed, received and may-give marks', () => {
  const guide = { area: 'Test Road', items_n: 0, items_got: 0, items: [], wild: [], shops_n: 4, shops: [{ name: 'Item S', price: 200 }],
    gifts_n: 3, gifts_got: 1, gifts: [{ name: 'Item G', qty: 3, got: true, may: false }, { name: 'Mon G', lv: 'Lv. 5', may: true }] };
  const labels = { ...feed.labels, guide_items: 'Items', guide_shops: 'Shops', guide_gifts: 'Gifts', guide_may: 'may give' };
  const h = draw({ ...feed, labels, guide }, '', 'guide');
  assert.deepEqual(byClass(h, 'guide-k').map((e) => e.textContent), ['Items 0/0', 'Gifts 1/3', 'Shops 1/4']);
  const gifts = byClass(h, 'gift');
  assert.equal(gifts.length, 2);
  assert.ok(gifts[0].className.includes('got') && gifts[0].textContent.startsWith('✓') && gifts[0].textContent.includes('Item G x3') && !gifts[0].textContent.includes('may give'));
  assert.ok(!gifts[1].className.includes('got') && gifts[1].textContent.includes('Mon G') && gifts[1].textContent.includes('Lv. 5') && gifts[1].textContent.includes('may give'));
  const shop = byClass(h, 'shop');
  assert.equal(shop.length, 1);
  assert.ok(shop[0].textContent.includes('Item S') && shop[0].textContent.includes('$200'));
  // no shops or gifts in the feed (an older portal): no sections, never a throw
  const none = draw({ ...feed, labels, guide: { area: 'Test Road', items_n: 1, items: [], wild: [] } }, '', 'guide');
  assert.deepEqual(byClass(none, 'guide-k').map((e) => e.textContent), ['Items 0/1']);
  assert.doesNotThrow(() => draw({ ...feed, guide: { area: 'X', gifts_n: 1, gifts: [{}], shops_n: 1, shops: [{}] } }, '', 'guide'));
});

test('the route guide card: the header and counts always, rows only for what the feed revealed, the spent and collected marks', () => {
  const guide = { area: 'Test Road', spent: true, items_n: 3, items_got: 1, items: [{ name: 'Item A', qty: 2, hidden: false, got: true }, { name: 'Item B', qty: 1, hidden: true, got: false }],
    wild: [{ label: 'Grass and caves', n: 4, mons: [{ s: 25, name: 'Mon A', lv: 'Lv. 2-4', p: 55 }] }, { label: 'Old Rod', n: 1, mons: [] }] };
  const labels = { ...feed.labels, guide_items: 'Items', guide_spent: 'Spent', guide_hidden: 'hidden' };
  const h = draw({ ...feed, labels, guide, icons: [25] }, '', 'guide');
  assert.equal(byClass(h, 'guide-area')[0].textContent, 'Test Road');
  assert.equal(byClass(h, 'guide-spent').length, 1);
  assert.deepEqual(byClass(h, 'guide-k').map((e) => e.textContent), ['Items 1/3', 'Grass and caves 1/4', 'Old Rod 0/1']);
  const items = byClass(h, 'item');
  assert.equal(items.length, 2);
  assert.ok(items[0].className.includes('got') && items[0].textContent.includes('Item A x2') && items[0].textContent.startsWith('✓'));
  assert.ok(!items[1].className.includes('got') && items[1].textContent.includes('hidden'));
  const mons = byClass(h, 'wild');
  assert.equal(mons.length, 1);
  assert.ok(mons[0].textContent.includes('Mon A') && mons[0].textContent.includes('Lv. 2-4') && mons[0].textContent.includes('55%'));
  assert.equal(byClass(mons[0], 'tile').length, 1);
  // nothing revealed: no rows, the counts stay; no spent mark when the feed has none
  const bare = draw({ ...feed, labels, guide: { ...guide, spent: undefined, items: [], wild: [{ label: 'Old Rod', n: 1, mons: [] }] } }, '', 'guide');
  assert.equal(byClass(bare, 'guide-row').length, 0);
  assert.equal(byClass(bare, 'guide-spent').length, 0);
  assert.ok(bare.textContent.includes('Items 1/3'));
  // no guide yet: the empty line, never a throw
  assert.ok(draw({ ...feed, guide: {} }, '', 'guide').textContent.includes('Nothing yet'));
  assert.doesNotThrow(() => draw({ ...feed, guide: { area: 'X', items: [{}], wild: [{}, { mons: [{}] }] } }, '', 'guide'));
  assert.equal(Obs.viewFromPath('/view/guide'), 'guide');
});

// ---- the pixel look. Every style, every view, the glyph text, the ROM badges and Gym Leaders, the editor's options ----
const glyphs = {};
[...' !"#%&\'()*+,-./0123456789:;<=>?ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz'].forEach((c, i) => { glyphs[c] = [i, c === ' ' ? 4 : 7]; });
const pixel = { v: 3, cols: 16, cell: 16, glyphs, badges: 0, leaders: [1, 2, 3, 4, 5, 6, 7, 8].map((n) => ({ n, name: 'Leader' + n })) };
const guideData = { area: 'Test Road', spent: true, items_n: 3, items_got: 1, items: [{ name: 'Item A', qty: 2, hidden: false, got: true }],
  wild: [{ label: 'Grass', n: 4, mons: [{ s: 25, name: 'Mon A', lv: 'Lv. 2-4', p: 55 }] }] };
const pfeed = { ...lived, pixel, guide: guideData, icons: [12, 25], labels: { ...lived.labels, guide_items: 'Items', guide_spent: 'Spent', guide_hidden: 'hidden' } };
function drawPx(f, params = '', view = 'all') {
  const d = doc(); const host = new El('div');
  const opts = Obs.parseParams(params);
  Obs.applyTheme(d, opts);
  Obs.render(d, host, f, opts, view);
  return { host, d, opts };
}

test('pixel look: the options parse, are cleaned, and the defaults stay smooth', () => {
  const d = Obs.parseParams('');
  assert.deepEqual([d.style, d.look, d.pxtext, d.pxborder, d.pxfg, d.pn_party, d.pn_leaders], ['broadcast', 'smooth', '1', 'step', '', true, true]);
  const p = Obs.parseParams('look=pixel&pxtext=3&pxborder=double&pxfg=%23FFAA00&pxbg=102030&pxedge=zzzzzz&pxshadow=12&pn_grave=0&pn_leaders=false');
  assert.deepEqual([p.look, p.pxtext, p.pxborder, p.pxfg, p.pxbg, p.pxedge, p.pxshadow, p.pn_grave, p.pn_leaders], ['pixel', '3', 'double', 'ffaa00', '102030', '', '', false, false]);
  const bad = Obs.parseParams('look=neon&pxtext=9&pxborder=wavy');
  assert.deepEqual([bad.look, bad.pxtext, bad.pxborder], ['smooth', '1', 'step']);
  assert.equal(Obs.cleanColour('#ABCDEF'), 'abcdef');
  assert.equal(Obs.cleanColour(42), '');
  assert.deepEqual([1, 2, 3, 4].map((t) => Obs.unitOf({ pxtext: String(t), scale: '1' })), [1, 2, 3, 4]);
  assert.equal(Obs.unitOf({ pxtext: '4', scale: '2' }), 4, 'capped');
  assert.equal(Obs.unitOf({ pxtext: '1', scale: '0.75' }), 1, 'never below one pixel');
});

test('pixel look: every style in both variants and every view draws the same text', () => {
  for (const style of Obs.CHOICES.style) {
    for (const view of Obs.VIEWS) {
      const smooth = drawPx(pfeed, `style=${style}`, view);
      const pix = drawPx(pfeed, `style=${style}&look=pixel&pxtext=2&pn_leaders=0`, view);
      assert.equal(pix.host.textContent, smooth.host.textContent, `${style}/${view}: the text is the same text`);
      assert.equal(byClass(smooth.host, 'px-text').length, 0, `${style}/${view}: smooth has no glyph text`);
      assert.ok(byClass(pix.host, 'px-text').length > 0, `${style}/${view}: pixel draws glyph text`);
      assert.ok(pix.d.body.className.split(' ').includes('look-pixel') && pix.d.body.className.includes(`style-${style}`), `${style}: the class`);
      assert.ok(!smooth.d.body.className.includes('look-pixel'));
    }
  }
});

test('pixel look: a glyph span holds its character and its place on the atlas; a character the ROM lacks falls back to plain text', () => {
  const { host, d } = drawPx({ ...pfeed, me: { ...pfeed.me, label: 'A★' } }, 'look=pixel&pxtext=2&style=card', 'progress');
  const t = byClass(host, 'side-title')[0];
  const gs = t.children;
  assert.deepEqual(gs.map((g) => g.textContent), ['A', '★']);
  assert.equal(gs[0].className, 'px-g');
  assert.equal(gs[0].props['--gx'], -(glyphs.A[0] % 16) * 16 * 2 + 'px');
  assert.equal(gs[0].props['--gy'], -Math.floor(glyphs.A[0] / 16) * 16 * 2 + 'px');
  assert.equal(gs[0].props['--gw'], glyphs.A[1] * 2 + 'px');
  assert.equal(gs[1].className, 'px-g px-fb');
  assert.equal(d.documentElement.props['--px-ink'], 'url(/font/ink.png?u=2&v=3)');
  assert.equal(d.documentElement.props['--px-shadow-img'], 'url(/font/shadow.png?u=2&v=3)');
  assert.equal(d.documentElement.props['--gu'], '2px');
});

test('pixel look: without the game\'s font the text stays plain and nothing throws', () => {
  for (const f of [{ ...pfeed, pixel: undefined }, { ...pfeed, pixel: {} }, { ...pfeed, pixel: { glyphs: {} } }, { ...pfeed, pixel: { glyphs: 'x', leaders: 3, badges: 'q' } }]) {
    for (const view of Obs.VIEWS) {
      const h = drawPx(f, 'look=pixel', view).host;
      assert.equal(byClass(h, 'px-text').length, 0);
      assert.equal(byClass(h, 'px-badge').length, 0, 'gem badges without the ROM ones');
      assert.equal(byClass(h, 'leaders').length, 0);
    }
  }
});

test('pixel look: the badges come from the ROM when it sent them, the Gym Leaders show won ones named', () => {
  const h = drawPx(pfeed, 'look=pixel&style=broadcast', 'progress').host;
  const rows = byClass(h, 'px-badges');
  assert.equal(rows.length, 2);
  assert.deepEqual(rows[0].children.map((b) => b.className.includes(' on')), [true, false, true, false, false, false, false, false]); // mask 5
  assert.deepEqual(rows[0].children.map((b) => b.className.match(/pb(\d)/)[1]), ['0', '1', '2', '3', '4', '5', '6', '7']);
  const lead = byClass(h, 'leaders');
  assert.equal(lead.length, 2);
  assert.equal(lead[0].children.length, 8);
  assert.deepEqual(lead[0].children.map((c) => c.className.includes(' on')), [true, false, true, false, false, false, false, false]);
  const imgs = walk(lead[0]).filter((e) => e.tagName === 'img').map((e) => e.src);
  assert.deepEqual(imgs, [1, 2, 3, 4, 5, 6, 7, 8].map((n) => `/leader/${n}.png`));
  assert.deepEqual(byClass(lead[0], 'leader-name').map((e) => e.textContent), ['Leader1', 'Leader3']);
  assert.equal(byClass(drawPx(pfeed, 'look=pixel&pn_leaders=0', 'progress').host, 'leaders').length, 0);
  assert.equal(byClass(drawPx(pfeed, 'look=smooth', 'progress').host, 'leaders').length, 0);
  // a feed whose badge set is not there yet keeps the gems, a leader with a bad number is skipped
  const none = drawPx({ ...pfeed, pixel: { ...pixel, badges: -1, leaders: [{ n: 99, name: 'x' }, { n: 2, name: 'Two' }] } }, 'look=pixel', 'progress').host;
  assert.equal(byClass(none, 'px-badge').length, 0);
  assert.equal(byClass(none, 'badge').length, 16);
  assert.equal(byClass(none, 'leader').length, 2);
});

test('pixel look: lives, the guide card and the scene draw in pixels too', () => {
  const lv = drawPx(pfeed, 'look=pixel', 'progress').host;
  assert.equal(byClass(lv, 'heart').length, 20 + 6);
  assert.equal(byClass(lv, 'lost').length, 16);
  assert.ok(lv.textContent.includes('Lives'));
  const g = drawPx(pfeed, 'look=pixel&style=orb', 'guide').host;
  assert.equal(byClass(g, 'guide-card').length, 1);
  assert.ok(byClass(g, 'guide-area')[0].className.includes('px-text') && g.textContent.includes('Test Road') && g.textContent.includes('Item A x2'));
  const sc = drawPx(pfeed, 'look=pixel&title=Soul&name=Ana&cta=Subscribe', 'scene').host;
  assert.ok(byClass(sc, 'title-text')[0].className.includes('px-text') && byClass(sc, 'title-text')[0].textContent === 'Soul');
  assert.equal(byClass(sc, 'zone').length, 2);
});

test('pixel look: the panels switches filter the combined view and the scene', () => {
  const all = (p) => drawPx(pfeed, 'look=pixel' + p, 'all').host;
  assert.equal(byClass(all(''), 'progress').length, 1);
  assert.equal(byClass(all('&pn_progress=0'), 'progress').length, 0);
  assert.equal(byClass(all('&pn_party=0'), 'party').length, 0);
  assert.equal(byClass(all('&pn_links=0'), 'links').length, 0);
  assert.equal(byClass(all('&pn_grave=0'), 'graveyard').length, 0);
  assert.equal(byClass(all('&pn_lives=0'), 'lives').length, 0);
  assert.ok(byClass(all(''), 'lives').length > 0);
  const sc = (p) => drawPx(pfeed, 'look=pixel' + p, 'scene').host;
  assert.equal(byClass(sc('&pn_party=0'), 'mon').length, 0);
  assert.equal(byClass(sc('&pn_lives=0'), 'lives-box').length, 0);
  assert.equal(byClass(sc('&pn_progress=0'), 'badges').length, 0);
  assert.equal(byClass(sc(''), 'badges').length, 1);
  // a single view is the streamer's own choice of panel: the switches leave it alone
  assert.equal(byClass(drawPx(pfeed, 'pn_party=0', 'party').host, 'mon').length, 3);
});

test('pixel look: the editor sets the classes and the colours; the palette\'s own colours are the default', () => {
  const dflt = drawPx(pfeed, 'look=pixel&palette=emerald').d.documentElement.props;
  assert.deepEqual([dflt['--px-fg'], dflt['--px-shade'], dflt['--px-bg'], dflt['--px-edge']], [Obs.PALETTES.emerald.text, Obs.PALETTES.emerald.shade, Obs.PALETTES.emerald.fill, Obs.PALETTES.emerald.edge]);
  const custom = drawPx(pfeed, 'look=pixel&pxfg=ffaa00&pxshadow=000000&pxbg=102030&pxedge=ff0000&pxborder=plain&pxtext=3');
  assert.deepEqual([custom.d.documentElement.props['--px-fg'], custom.d.documentElement.props['--px-shade'], custom.d.documentElement.props['--px-bg'], custom.d.documentElement.props['--px-edge']],
    ['#ffaa00', '#000000', '#102030', '#ff0000']);
  assert.ok(custom.d.body.className.includes('pxb-plain') && custom.d.documentElement.props['--gu'] === '3px');
  for (const b of ['step', 'double', 'plain', 'none']) assert.ok(drawPx(pfeed, `look=pixel&pxborder=${b}`).d.body.className.includes('pxb-' + b));
  const smooth = drawPx(pfeed, 'pxfg=ffaa00&pxborder=plain').d;
  assert.ok(!smooth.body.className.includes('pxb-') && smooth.documentElement.props['--px-fg'] === undefined, 'the editor options do nothing in the smooth look');
});

test('pixel look: nothing from the feed becomes markup, in glyphs or in addresses', () => {
  const evil = '<img src=x onerror=alert(1)>';
  const f = { ...pfeed, me: { ...pfeed.me, label: evil, party: [{ species: 12, name: evil, nick: evil, level: 3, hp: 1, max: 2 }] },
    pixel: { ...pixel, leaders: [{ n: 1, name: evil }], glyphs: { ...glyphs, '<': 'x', '>': [1] } }, icons: [12] };
  const h = drawPx(f, 'look=pixel&pxfg=%22%3E%3Cscript%3E', 'all').host;
  const imgs = walk(h).filter((e) => e.tagName === 'img').map((e) => e.src);
  assert.ok(imgs.every((s) => /^\/(icon|leader)\/\d+\.png$/.test(s)), imgs.join());
  assert.ok(h.textContent.includes(evil));
  const spans = walk(h).filter((e) => e.className.split(' ').includes('px-g'));
  assert.ok(spans.every((s) => Object.values(s.props).every((v) => /^-?\d+(\.\d+)?px$/.test(v))), 'only numbers reach the style');
});

test('pixel look: the stylesheet draws it, the script ships no address and the atlas is read through CSS masks', () => {
  const css = readFileSync(join(here, 'project', 'obs', 'obs.css'), 'utf8');
  for (const sel of ['.px-g', 'body.look-pixel .panel', 'body.look-pixel.pxb-double', 'body.look-pixel.pxb-plain', 'body.look-pixel.pxb-none', 'body.look-pixel .badge.px-badge', 'body.look-pixel .leader-img', 'body.look-pixel .heart::before', 'body.look-pixel .hp .fill']) {
    assert.ok(css.includes(sel), sel);
  }
  for (let i = 0; i < 8; i++) assert.ok(css.includes(`.pb${i} {`), 'badge ' + i);
  assert.ok(css.includes('var(--px-ink)') && css.includes('var(--px-shadow-img)') && css.includes('url(/badges.png)'));
  assert.ok(!/https?:\/\//.test(css));
  // every pixel option the page accepts is in the portal's settings
  const gd = readFileSync(join(here, 'project', 'obs_prefs.gd'), 'utf8');
  for (const k of ['look', 'pxtext', 'pxborder', 'pxfg', 'pxshadow', 'pxbg', 'pxedge', 'pn_progress', 'pn_leaders', 'pn_lives', 'pn_party', 'pn_links', 'pn_grave']) {
    assert.ok(gd.includes(`"url": "${k}"`) && k in Obs.DEFAULTS, k);
  }
});

// defects 2-4: the pixel look's title row, Gym Leader names and unearned badges (the DOM stub has no layout, so the stylesheet is read)
const ruleOf = (css, sel) => { const m = css.match(new RegExp('(?:^|\\n)' + sel.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + ' \\{([^}]*)\\}')); assert.ok(m, 'rule ' + sel); return m[1]; };

test('pixel look: a title is the name and the area side by side, glyphs with no gap, on one middle line', () => {
  const css = readFileSync(join(here, 'project', 'obs', 'obs.css'), 'utf8');
  const r = ruleOf(css, 'body.look-pixel .px-text, body.look-pixel .side-title');
  assert.match(r, /gap:\s*0\b/);
  assert.match(r, /align-items:\s*center/);
  // the title in the feed is "name" + " - area", both drawn by the pixel font inside one side-title
  const t = byClass(drawPx(pfeed, 'look=pixel&pxtext=2', 'party').host, 'side-title')[0];
  assert.equal(t.textContent, 'You - Route 101');
  assert.equal(byClass(t, 'area').length, 1);
});

test('pixel look: a Gym Leader cell grows with its name instead of clipping it to the picture', () => {
  const css = readFileSync(join(here, 'project', 'obs', 'obs.css'), 'utf8');
  const cell = ruleOf(css, 'body.look-pixel .leader');
  assert.ok(!/(^|[\s;])width:/.test(cell) && /min-width:/.test(cell), 'a minimum, not a fixed width');
  const name = ruleOf(css, 'body.look-pixel .leader-name');
  assert.ok(!/max-width:\s*100%/.test(name) && /overflow:\s*visible/.test(name));
});

test('pixel look: a badge not won is a dark silhouette, a won one keeps the ROM art untouched', () => {
  const css = readFileSync(join(here, 'project', 'obs', 'obs.css'), 'utf8');
  const off = ruleOf(css, 'body.look-pixel .badge.px-badge');
  assert.match(off, /filter:\s*brightness\(0\) invert\(0\.5\)/); // flat mid-grey: it shows on a light and on a dark panel
  assert.ok(!/grayscale/.test(off), 'the ROM sheet is already grey: dimming it to grey is not a difference');
  assert.match(ruleOf(css, 'body.look-pixel .badge.px-badge.on'), /opacity:\s*1;\s*filter:\s*none/);
  // mask 0x1F: five won, three not
  const f = { ...pfeed, me: { ...pfeed.me, badge_mask: 0x1f } };
  const row = byClass(drawPx(f, 'look=pixel', 'progress').host, 'px-badges')[0];
  assert.deepEqual(row.children.map((b) => / on\b/.test(b.className)), [true, true, true, true, true, false, false, false]);
});

// ---- the page labels in every language (the portal sends them already translated in feed.labels) ----
import { readTable, CODES as LANG_CODES } from './lang.mjs';

// The English LABELS of obs_prefs.gd, parsed from the source: the keys the feed carries
function englishLabels() {
  const gd = readFileSync(join(here, 'project', 'obs_prefs.gd'), 'utf8');
  const block = gd.slice(gd.indexOf('const LABELS'), gd.indexOf('\n}\n', gd.indexOf('const LABELS')));
  const out = {};
  for (const m of block.matchAll(/^\t"(\w+)": "((?:[^"\\]|\\.)*)",?$/gm)) out[m[1]] = JSON.parse(`"${m[2]}"`);
  return out;
}
// What the portal would send: each label through the language's table (English where the table has no entry, as Lang.t does)
const labelsIn = (code) => {
  const table = code === 'en' ? {} : readTable(code) ?? {};
  return Object.fromEntries(Object.entries(englishLabels()).map(([k, v]) => [k, table[v] ?? v]));
};
const pageText = (f) => Obs.VIEWS.map((v) => walk(draw(f, '', v)).map((e) => e._text).join(' | ')).join(' || ');
const PAGE_KEYS = ['nothing', 'deaths', 'badges', 'time', 'area', 'you', 'partner', 'fallen'];

test('the OBS labels the page reads exist in obs_prefs.gd LABELS (a key the page asks for and the portal does not send would show raw)', () => {
  const have = englishLabels();
  const js = readFileSync(join(here, 'project', 'obs', 'obs.js'), 'utf8').replace(/\/\/.*$/gm, '');
  const asked = new Set([...js.matchAll(/\bL\(feed,\s*'(\w+)'\)/g)].map((m) => m[1]));
  const missing = [...asked].filter((k) => !(k in have));
  assert.deepEqual(missing, []);
});

for (const code of ['en', ...LANG_CODES]) {
  test(`OBS page in ${code}: every label comes from the feed, translated, and nothing is left in English`, () => {
    const labels = labelsIn(code);
    const en = englishLabels();
    assert.ok(Object.keys(en).length >= 30);
    const withLabels = { ...feed, labels, me: { ...feed.me, label: '' }, partner: { ...feed.partner, label: '' } };
    const text = pageText(withLabels);
    for (const k of PAGE_KEYS) {
      assert.ok(text.includes(labels[k]), `${code}: label ${k} ("${labels[k]}") is not drawn`);
      if (code !== 'en' && labels[k] !== en[k]) {
        assert.ok(!new RegExp(`(^|[^\\p{L}])${en[k]}([^\\p{L}]|$)`, 'u').test(text.replace(/Pikachu|Butterfree|Route \d+/g, '')), `${code}: the English "${en[k]}" is drawn`);
      }
    }
    if (code !== 'en') {
      const same = Object.keys(en).filter((k) => labels[k] === en[k]);
      assert.ok(same.length <= 6, `${code}: ${same.length} labels are still English: ${same.join(', ')}`);
    }
  });
}

test('OBS page: a label the feed lacks falls back to its key and the page draws with textContent only', () => {
  const t = pageText({ ...feed, labels: {} });
  assert.ok(t.includes('nothing') || t.includes('deaths'));
  const js = readFileSync(join(here, 'project', 'obs', 'obs.js'), 'utf8').replace(/\/\/.*$/gm, '');
  assert.ok(!/innerHTML|outerHTML|insertAdjacentHTML|document\.write/.test(js));
});

// ---- skins ----
const skinGd = () => {
  const gd = readFileSync(join(here, 'project', 'obs_prefs.gd'), 'utf8');
  const block = gd.slice(gd.indexOf('const SKINS := {'), gd.indexOf('const SKIN_COLOUR_KEYS'));
  const out = {};
  for (const m of block.matchAll(/"([\w-]+)": \{"label": "[^"]*", ((?:"\w+": "[^"]*",? ?)+)\s*"colours": \{([^}]*)\}\}/g)) {
    const pairs = (t) => Object.fromEntries([...t.matchAll(/"(\w+)": "([^"]*)"/g)].map((p) => [p[1], p[2]]));
    out[m[1]] = { ...pairs(m[2]), colours: pairs(m[3]) };
  }
  return out;
};

test('skin: the default reproduces today\'s look, old URLs and the explicit default render the same', () => {
  const d = Obs.parseParams('');
  assert.equal(d.skin, 'default');
  for (const k of Obs.SKIN_BUNDLED) assert.equal(d[k], Obs.DEFAULTS[k], k);
  assert.deepEqual(Obs.parseParams('skin=default'), d);
  const a = doc(); Obs.applyTheme(a, d);
  assert.equal(a.body.className, 'style-broadcast layout-column bg-clear sans');
  assert.ok(!Object.keys(a.documentElement.props).some((k) => k.startsWith('--sk-')), 'no skin variables for the default');
  assert.deepEqual(draw(feed, '', 'all').children.length, draw(feed, 'skin=default', 'all').children.length);
});

test('skin: each built-in skin applies its bundle, the colours, and a URL parameter still wins', () => {
  for (const name of Object.keys(Obs.SKINS)) {
    const o = Obs.parseParams('skin=' + name);
    assert.equal(o.skin, name);
    for (const k of Obs.SKIN_BUNDLED) assert.equal(o[k], Obs.SKINS[name][k], name + ' ' + k);
    const d = doc(); Obs.applyTheme(d, o);
    if (name === 'default') continue;
    assert.ok(d.body.className.split(' ').includes('skin-' + name), name);
    for (const [k, v] of Object.entries(Obs.SKINS[name].colours)) assert.equal(d.documentElement.props['--sk-' + k.replace('_', '-')], v, name + ' ' + k);
    // every view draws under every skin
    for (const view of Obs.VIEWS) assert.doesNotThrow(() => draw(feed, 'skin=' + name, view), name + ' ' + view);
  }
  const r = Obs.parseParams('skin=retro');
  assert.deepEqual([r.style, r.look, r.slot], ['pixel', 'pixel', 'portrait']);
  const o = Obs.parseParams('skin=retro&style=modern&look=smooth&slot=bad');
  assert.deepEqual([o.style, o.look, o.slot], ['modern', 'smooth', 'portrait'], 'a valid parameter wins, a bad one falls back to the skin');
  const c = Obs.parseParams('skin=casino'); const d = doc(); Obs.applyTheme(d, c);
  assert.ok(d.body.className.includes('theme-casino') && d.body.className.includes('skin-casino'));
});

test('skin: a streamer\'s own skin links its stylesheet after ours; a bad name is the default skin', () => {
  const d = { ...doc(), head: new El('head') };
  const o = Obs.parseParams('skin=my-skin1');
  assert.equal(o.skin, 'my-skin1');
  for (const k of Obs.SKIN_BUNDLED) assert.equal(o[k], Obs.DEFAULTS[k]);
  Obs.applyTheme(d, o);
  assert.equal(d.head.children.length, 1);
  const link = d.head.children[0];
  assert.equal(link.tagName, 'link');
  assert.equal(link.rel, 'stylesheet');
  assert.equal(link.href, '/skin/my-skin1/skin.css');
  assert.ok(d.body.className.includes('skin-my-skin1'));
  for (const bad of ['', 'My', 'a_b', '../x', 'a/b', 'x'.repeat(25), 'a b', '%2e%2e']) {
    assert.equal(Obs.parseParams('skin=' + encodeURIComponent(bad)).skin, 'default', JSON.stringify(bad));
  }
  assert.equal(Obs.parseParams('skin=' + 'x'.repeat(24)).skin, 'x'.repeat(24));
  // a built-in skin links no file; neither does the default
  const e = { ...doc(), head: new El('head') };
  Obs.applyTheme(e, Obs.parseParams('skin=neon'));
  Obs.applyTheme(e, Obs.parseParams(''));
  assert.equal(e.head.children.length, 0);
});

test('skin: the portal\'s table (obs_prefs.gd SKINS) and the page\'s (obs.js SKINS) are equal', () => {
  const gd = skinGd();
  assert.deepEqual(Object.keys(gd), Object.keys(Obs.SKINS), 'same skins in the same order');
  const gdFile = readFileSync(join(here, 'project', 'obs_prefs.gd'), 'utf8');
  assert.ok(gdFile.includes('const SKIN_ORDER: Array[String] = ["' + Object.keys(Obs.SKINS).join('", "') + '"]'));
  for (const [name, js] of Object.entries(Obs.SKINS)) {
    assert.deepEqual(gd[name], js, name);
    assert.deepEqual(Object.keys(js.colours), ['panel', 'text', 'team1', 'team2', 'hp_ok', 'hp_mid', 'hp_low'], name);
    for (const v of Object.values(js.colours)) assert.match(v, /^#[0-9a-f]{6}$/);
    // the bundle names choices the page accepts
    for (const k of Obs.SKIN_BUNDLED) assert.ok(k === 'tone' || k === 'slots' ? true : Obs.CHOICES[k].includes(js[k]), name + ' ' + k);
    assert.ok(Obs.CHOICES.tone.includes(js.tone) && Obs.CHOICES.slots.includes(js.slots), name);
  }
  assert.ok(gdFile.includes('const SKIN_BUNDLED: Array[String] = ["' + Obs.SKIN_BUNDLED.join('", "') + '"]'));
  // the skins made of existing parts name the palette's own team colours
  for (const name of ['retro', 'studio', 'casino']) {
    const p = Obs.PALETTES[Obs.SKINS[name].palette];
    assert.deepEqual([Obs.SKINS[name].colours.team1, Obs.SKINS[name].colours.team2], [p.a1, p.a2], name);
  }
  assert.deepEqual(Obs.SKINS.default, gd.default);
  for (const k of Obs.SKIN_BUNDLED) assert.equal(Obs.SKINS.default[k], Obs.DEFAULTS[k], 'the default skin is today\'s defaults: ' + k);
});

test('skin: the two new skins are drawn by our stylesheet, with no address and no image', () => {
  const css = readFileSync(join(here, 'project', 'obs', 'obs.css'), 'utf8');
  for (const sel of ['body.skin-neon .panel', 'body.skin-neon .hp .fill', 'body.skin-paper .mon', 'body.skin-paper .hp .fill']) assert.ok(css.includes(sel), sel);
  const skinCss = css.slice(css.indexOf('skins ====='));
  assert.ok(!/https?:\/\/|url\(|@import|@font-face/.test(skinCss));
  // the page links no script or stylesheet of a skin except through the one function, and the server's caps are the plan's
  const gd = readFileSync(join(here, 'project', 'obs_prefs.gd'), 'utf8');
  assert.ok(gd.includes('SKIN_CSS_MAX := 64 * 1024') && gd.includes('SKIN_PNG_MAX := 2 * 1024 * 1024') && gd.includes('SKIN_PNG_COUNT := 16'));
});

// ---- a streamer's own frame picture (frame.png) over the scene, "on top of" or "instead of" our frame ----
const frameImgs = (d) => d.body.children.filter((c) => c.tagName === 'img');

test('frame: the option is on top by default, instead is a choice, a bad value is on top, and the address carries it', () => {
  assert.equal(Obs.DEFAULTS.frame, 'over');
  assert.deepEqual(Obs.CHOICES.frame, ['over', 'instead']);
  assert.equal(Obs.parseParams('').frame, 'over');
  assert.equal(Obs.parseParams('frame=instead').frame, 'instead');
  assert.equal(Obs.parseParams('frame=bad').frame, 'over');
  const gd = readFileSync(join(here, 'project', 'obs_prefs.gd'), 'utf8');
  assert.ok(gd.includes('{"id": "frame", "kind": "choice", "default": "over", "url": "frame"'));
});

test('frame: an own skin on the scene adds one picture, /skin/<name>/frame.png (frame-vertical.png for the vertical scene), in the body and never in the head', () => {
  const mk = () => ({ ...doc(), head: new El('head') });
  const d = mk();
  Obs.applyTheme(d, Obs.parseParams('skin=mine'), 'scene');
  const imgs = frameImgs(d);
  assert.equal(imgs.length, 1);
  assert.equal(imgs[0].className, 'skin-frame');
  assert.equal(imgs[0].src, '/skin/mine/frame.png');
  assert.equal(d.head.children.length, 1, 'the stylesheet link is the only thing in the head');
  const v = mk();
  Obs.applyTheme(v, Obs.parseParams('skin=mine&format=vertical'), 'scene');
  assert.equal(frameImgs(v)[0].src, '/skin/mine/frame-vertical.png');
  // no picture for: another view, a built-in skin, the default skin
  for (const [q, view] of [['skin=mine', 'all'], ['skin=mine', 'party'], ['skin=neon', 'scene'], ['', 'scene'], ['skin=default', 'scene']]) {
    const e = mk();
    Obs.applyTheme(e, Obs.parseParams(q), view);
    assert.equal(frameImgs(e).length, 0, q + ' ' + view);
  }
});

test('frame: "instead" hides our frame only once the picture loaded; a missing picture is removed and ours stays', () => {
  for (const [q, want] of [['skin=mine', ''], ['skin=mine&frame=instead', ' frame-instead']]) {
    const d = { ...doc(), head: new El('head') };
    Obs.applyTheme(d, Obs.parseParams(q), 'scene');
    assert.ok(!d.body.className.includes('frame-instead') && !d.body.className.includes('has-frame'), 'nothing before the picture loaded: ' + q);
    const img = frameImgs(d)[0];
    img.onload();
    assert.ok(d.body.className.endsWith(' has-frame' + want), q + ' -> ' + d.body.className);
  }
  const m = { ...doc(), head: new El('head') };
  Obs.applyTheme(m, Obs.parseParams('skin=mine&frame=instead'), 'scene');
  const img = frameImgs(m)[0];
  img.parentNode = m.body;
  img.onerror();
  assert.equal(frameImgs(m).length, 0, 'a 404 removes the picture');
  assert.ok(!m.body.className.includes('frame-instead'));
});

test('frame: the stylesheet lays it over the scene at the scene\'s size, lets clicks through and, with "instead", hides the zone frames and the solid background only', () => {
  const css = readFileSync(join(here, 'project', 'obs', 'obs.css'), 'utf8');
  const r = (sel) => ruleOf(css, sel);
  const f = r('.skin-frame');
  assert.ok(f.includes('position: absolute') && f.includes('width: 120rem') && f.includes('height: 67.5rem') && f.includes('pointer-events: none') && /z-index: \d\d/.test(f));
  assert.ok(r('body.format-vertical .skin-frame').includes('width: 67.5rem') && r('body.format-vertical .skin-frame').includes('height: 120rem'));
  assert.ok(r('body.frame-instead .zone').includes('box-shadow: none !important'), 'also over the pixel look, which sets !important');
  assert.ok(r('body.frame-instead .zone .corner, body.frame-instead .zone .zone-k').includes('display: none'));
  assert.ok(r('body.frame-instead.bg-solid .view.scene').includes('transparent'));
  assert.ok(!/body\.frame-instead [^{]*(panel|top-bar|plate|lives|cta|mon|team)/.test(css), 'the data panels stay');
  assert.ok(!/url\(|@import|https?:/.test(css.slice(css.indexOf('frame picture: /skin'))));
});

// ---- the vertical scene (format=vertical) ----
const kids = (n) => n.children.map((c) => c.className);
const vscene = (f, params = '') => byClass(draw(f, 'format=vertical' + (params ? '&' + params : ''), 'scene'), 'scene')[0];
const texts = '&title=Soul&name=Ana&name2=Bea&cta=Follow';

test('vertical scene: format is a URL choice, landscape by default, and a bad value is landscape', () => {
  assert.deepEqual(Obs.CHOICES.format, ['landscape', 'vertical']);
  assert.equal(Obs.DEFAULTS.format, 'landscape');
  assert.equal(Obs.parseParams('').format, 'landscape');
  assert.equal(Obs.parseParams('format=vertical').format, 'vertical');
  assert.equal(Obs.parseParams('format=sideways').format, 'landscape');
  const gd = readFileSync(join(here, 'project', 'obs_prefs.gd'), 'utf8');
  assert.ok(gd.includes('const FORMAT_DEFAULT := "landscape"') && gd.includes('const FORMAT_VERTICAL := "vertical"'), 'the portal builds the two values the page accepts');
  assert.ok(gd.includes('/view/scene?format=%s%s'), 'the portal\'s vertical address is the scene with format first');
  assert.ok(!gd.includes('"url": "format"'), 'it is not a stored setting');
});

test('vertical scene: the elements in order, the media row, two 3x2 teams, the call to action last', () => {
  const v = vscene(lived, texts.slice(1));
  assert.equal(v.className, 'view scene vertical');
  assert.deepEqual(kids(v), ['zone game', 'top-bar', 'media-row', 'panel', 'team-row', 'cta']);
  const media = byClass(v, 'media-row')[0];
  assert.deepEqual(kids(media), ['zone cam', 'side-col']);
  assert.deepEqual(kids(byClass(media, 'side-col')[0]), ['plate', 'lives-box']);
  assert.deepEqual(byClass(media, 'plate')[0].children.map((c) => c.textContent), ['Ana', '&', 'Bea']);
  const team = byClass(v, 'team-row')[0];
  assert.equal(team.children.length, 2, 'both teams');
  assert.deepEqual(byClass(team, 'cards').map((c) => c.className), ['cards g3x2', 'cards g3x2']);
  assert.deepEqual(byClass(team, 'cards').map((c) => c.children.length), [6, 6], 'six places each, empty ones included');
  assert.equal(byClass(v, 'title-text')[0].textContent, 'Soul');
  assert.equal(byClass(v, 'cta-text')[0].textContent, 'Follow');
  // an explicit grid still wins over the vertical default
  assert.equal(byClass(byClass(vscene(lived, 'slots=2x3'), 'team-row')[0], 'cards')[0].className, 'cards g2x3');
  // a slot shape under slots=auto is a 3x2 here too (the landscape scene makes it a bar of six)
  assert.equal(byClass(vscene(lived, 'slot=capsule'), 'cards')[0].className.split(' ')[1], 'g3x2');
  // nothing the streamer did not write, nothing the feed does not have
  const bare = vscene({ ...lived, graveyard: [] });
  assert.deepEqual(kids(bare), ['zone game', 'top-bar', 'media-row', 'team-row']);
  assert.deepEqual(kids(byClass(bare, 'media-row')[0]), ['zone cam', 'side-col']);
  assert.deepEqual(kids(byClass(bare, 'side-col')[0]), ['lives-box']);
});

test('vertical scene: screen=ds adds the second screen beside the webcam, mirror and ds are classes, side filters the team', () => {
  const ds = vscene(lived, 'screen=ds&mirror=1' + texts);
  assert.equal(ds.className, 'view scene vertical layout-ds mirror');
  assert.deepEqual(kids(byClass(ds, 'media-row')[0]), ['zone cam', 'zone screen2', 'side-col']);
  assert.deepEqual(kids(ds).filter((c) => c.startsWith('zone')), ['zone game']);
  assert.equal(vscene(lived, 'mirror=1').className, 'view scene vertical mirror');
  assert.equal(byClass(vscene(lived, 'side=me'), 'team-row')[0].children.length, 1);
  // pictures only when the feed lists them, as in the landscape scene
  const art = draw({ ...lived, art: ['logo', 'art1', '../x'] }, 'format=vertical', 'scene');
  assert.deepEqual(walk(art).filter((e) => e.tagName === 'img').map((e) => e.src), ['/art/logo.png', '/art/art1.png']);
  // the panels switches still filter it
  const off = vscene(lived, 'pn_party=0&pn_lives=0&pn_grave=0&pn_progress=0');
  assert.deepEqual(kids(off), ['zone game', 'top-bar', 'media-row', 'team-row']);
  assert.equal(byClass(off, 'team-row')[0].children.length, 0);
});

test('vertical scene: every style, palette, theme, tone, skin and look draws it and keeps its classes', () => {
  const grid = (h) => byClass(h, 'cards').map((c) => c.className.split(' ')[1]);
  for (const style of Obs.CHOICES.style) for (const look of Obs.CHOICES.look) {
    const h = vscene(lived, `style=${style}&look=${look}` + texts);
    assert.equal(h.className, 'view scene vertical');
    assert.ok(h.textContent.length > 0, style + look);
    assert.ok(grid(h).every((g) => g === 'g3x2') || SANS_OR_LIST(style), style);
  }
  for (const theme of Obs.CHOICES.theme) for (const tone of Obs.CHOICES.tone) for (const palette of Obs.CHOICES.palette) {
    const o = Obs.parseParams(`format=vertical&theme=${theme}&tone=${tone}&palette=${palette}`);
    const d = doc(); Obs.applyTheme(d, o, 'scene');
    const cls = d.body.className.split(' ');
    assert.ok(cls.includes('format-vertical') && cls.includes('style-broadcast'), theme + tone + palette);
    if (theme !== 'none') assert.ok(cls.includes('theme-' + theme), theme);
    assert.doesNotThrow(() => draw(lived, `format=vertical&theme=${theme}&tone=${tone}&palette=${palette}` + texts, 'scene'));
  }
  for (const name of Object.keys(Obs.SKINS)) {
    const q = `format=vertical&skin=${name}` + texts;
    const o = Obs.parseParams(q);
    const d = doc(); Obs.applyTheme(d, o, 'scene');
    const cls = d.body.className.split(' ');
    assert.ok(cls.includes('format-vertical'), name);
    if (name !== 'default') assert.ok(cls.includes('skin-' + name), name);
    for (const [k, v] of Object.entries(Obs.SKINS[name].colours)) if (name !== 'default') assert.equal(d.documentElement.props['--sk-' + k.replace('_', '-')], v, name + k);
    const h = vscene(lived, q.replace('format=vertical&', ''));
    assert.equal(h.className, 'view scene vertical', name);
    assert.deepEqual(kids(h), ['zone game', 'top-bar', 'media-row', 'panel', 'team-row', 'cta'], name);
    assert.deepEqual(byClass(h, 'cards').map((c) => c.className.split(' ')[1]), ['g3x2', 'g3x2'], name + ' keeps 3x2 (a skin sets slots=auto)');
  }
  // a streamer's own skin links its sheet and still draws the vertical scene
  const d2 = { ...doc(), head: new El('head') };
  Obs.applyTheme(d2, Obs.parseParams('format=vertical&skin=my-skin1'), 'scene');
  assert.equal(d2.head.children[0].href, '/skin/my-skin1/skin.css');
  assert.ok(d2.body.className.includes('format-vertical') && d2.body.className.includes('skin-my-skin1'));
});
const SANS_OR_LIST = (style) => style === 'pixel' || style === 'modern'; // the 5d styles keep their list unless a grid is asked; the vertical scene asks for 3x2 anyway

test('vertical scene: format only reaches the scene; the body loses its padding class only there', () => {
  const o = Obs.parseParams('format=vertical');
  for (const view of Obs.VIEWS.filter((v) => v !== 'scene')) {
    const d = doc(); Obs.applyTheme(d, o, view);
    assert.ok(!d.body.className.includes('format-vertical'), view);
    assert.ok(!draw(feed, 'format=vertical', view).textContent.includes('Camera'), view);
  }
  const a = doc(); Obs.applyTheme(a, o); assert.ok(!a.body.className.includes('format-vertical'), 'no view given');
  const l = doc(); Obs.applyTheme(l, Obs.parseParams(''), 'scene'); assert.ok(!l.body.className.includes('format-vertical'));
});

test('landscape scene: unchanged (same elements in the same order, same classes, same grid rule)', () => {
  const h = byClass(draw(lived, 'title=Soul&name=Ana&cta=Follow', 'scene'), 'scene')[0];
  assert.equal(h.className, 'view scene');
  assert.deepEqual(kids(h), ['top-bar', 'zone game', 'side-col', 'team-row']);
  assert.deepEqual(kids(byClass(h, 'side-col')[0]), ['zone cam', 'plate', 'lives-box', 'panel', 'cta']);
  assert.equal(byClass(h, 'cards')[0].className, 'cards g6x1');
  assert.equal(draw(lived, 'format=landscape', 'scene').children.length, 1);
  assert.deepEqual(kids(byClass(draw(lived, 'format=landscape&screen=ds', 'scene'), 'side-col')[0]), ['zone cam', 'zone screen2', 'lives-box', 'panel']);
  const css = readFileSync(join(here, 'project', 'obs', 'obs.css'), 'utf8');
  const base = ruleOf(css, '.view.scene');
  assert.ok(base.includes('width: 120rem') && base.includes('height: 67.5rem') && base.includes('grid-template-columns: 80rem minmax(0, 1fr)')
    && base.includes('grid-template-areas: "top side" "game side" "team side"'), 'the landscape grid is as it was');
  assert.ok(ruleOf(css, '.view.scene.mirror').includes('"side top" "side game" "side team"'));
  assert.ok(ruleOf(css, '.view.scene.layout-ds').includes('grid-template-columns: 64rem minmax(0, 1fr)'));
  assert.ok(ruleOf(css, '.scene .team-row').includes('display: flex') && ruleOf(css, '.scene .side-col').includes('grid-area: side'));
});

test('vertical scene: the stylesheet gives it a 1080x1920 canvas, a 1080x720 game zone on top, no body padding and no outside address', () => {
  const css = readFileSync(join(here, 'project', 'obs', 'obs.css'), 'utf8');
  const px = (rem) => rem * 16;
  const num = (rule, prop) => parseFloat(new RegExp('(?:^|[ ;])' + prop + ': (-?[\\d.]+)rem').exec(rule)[1]);
  const canvas = ruleOf(css, '.view.scene.vertical');
  assert.equal(px(num(canvas, 'width')), 1080);
  assert.equal(px(num(canvas, 'height')), 1920);
  assert.ok(canvas.includes('display: flex') && canvas.includes('flex-direction: column'));
  const game = ruleOf(css, '.scene.vertical > .zone.game');
  assert.equal(px(num(game, 'height')), 720);
  // the zone is the canvas width: the canvas's side paddings are taken back by the negative margins
  const pad = parseFloat(/padding: 0 ([\d.]+)rem/.exec(canvas)[1]);
  assert.ok(game.includes(`margin: 0 -${pad}rem`), 'edge to edge');
  assert.equal(px(num(ruleOf(css, '.scene.vertical > .top-bar'), 'height')), 57.6);
  assert.ok(ruleOf(css, 'body.view-scene, body.format-vertical').includes('padding: 0'));
  assert.ok(ruleOf(css, '.scene.vertical > .team-row').includes('align-items: flex-start') && ruleOf(css, '.scene.vertical > .cta').includes('margin-top: auto'), 'the band sits at the foot, the panels keep their height');
  assert.ok(ruleOf(css, '.scene.vertical.mirror .media-row').includes('minmax(0, 1fr) minmax(0, 1.9fr)'));
  assert.ok(ruleOf(css, '.scene.vertical.layout-ds .media-row').includes('minmax(0, 1fr) minmax(0, 1fr)'));
  // the whole block adds no address, picture or font
  assert.ok(!/url\(|@import|@font-face|https?:/.test(css.slice(css.indexOf('.view.scene.vertical'), css.indexOf('.scene.vertical.layout-ds .plate') + 100)));
});

// ---- the streamer panel's colours (one look, two renderers: shapes may differ, colours may not) ----
const COLOUR_KEYS = ['panel', 'text', 'team1', 'team2', 'hp_ok', 'hp_mid', 'hp_low'];
const palettesGd = () => {
  const gd = readFileSync(join(here, 'project', 'obs_prefs.gd'), 'utf8');
  const block = gd.slice(gd.indexOf('const PALETTE_COLOURS := {'), gd.indexOf('const SKIN_OWN_CSS'));
  const pairs = (t) => Object.fromEntries([...t.matchAll(/"(\w+)": "([^"]*)"/g)].map((p) => [p[1], p[2]]));
  const out = {};
  for (const m of block.matchAll(/"(\w+)": \{"smooth": \{([^}]*)\},\s*"pixel": \{([^}]*)\}\}/g)) out[m[1]] = { smooth: pairs(m[2]), pixel: pairs(m[3]) };
  return out;
};
const hpOf = (css, selectors) => selectors.map((s) => new RegExp('^' + s.replace(/[.\s]/g, (c) => (c === ' ' ? ' ' : '\\' + c)) + ' \\{[^}]*?background: (#[0-9a-f]{6})', 'm').exec(css)[1]);

test('panel colours: every palette has a full entry, smooth and pixel, equal to what the page draws it with', () => {
  const gd = palettesGd();
  const css = readFileSync(join(here, 'project', 'obs', 'obs.css'), 'utf8');
  assert.deepEqual(Object.keys(gd), Object.keys(Obs.PALETTES), 'same palettes in the same order');
  assert.deepEqual(Object.keys(gd), Obs.CHOICES.palette, 'and every palette the page accepts');
  const root = /--hp-ok: (#[0-9a-f]{6}); --hp-mid: (#[0-9a-f]{6}); --hp-low: (#[0-9a-f]{6});/.exec(css).slice(1);
  const pixel = hpOf(css, ['.hp .fill', '.hp.mid .fill', '.hp.low .fill']);
  assert.deepEqual(pixel, hpOf(css, ['body.look-pixel .hp .fill', 'body.look-pixel .hp.mid .fill', 'body.look-pixel .hp.low .fill']), 'the pixel look keeps the base bars');
  for (const [name, p] of Object.entries(Obs.PALETTES)) {
    for (const v of ['smooth', 'pixel']) {
      assert.deepEqual(Object.keys(gd[name][v]), COLOUR_KEYS, name + ' ' + v);
      for (const c of Object.values(gd[name][v])) assert.match(c, /^#[0-9a-f]{6}$/);
    }
    // smooth: the dark box (mfill / mtext); pixel: the light box (fill / text); the team colours are the palette's a1 (you) and a2 (partner)
    const want = (panel, text, hp) => ({ panel, text, team1: p.a1, team2: p.a2, hp_ok: hp[0], hp_mid: hp[1], hp_low: hp[2] });
    assert.deepEqual(gd[name].smooth, want(p.mfill, p.mtext, root), name + ' smooth');
    assert.deepEqual(gd[name].pixel, want(p.fill, p.text, pixel), name + ' pixel');
  }
});

test('panel colours: every skin has a full entry, equal to the colours its page look gets', () => {
  const gdSkins = skinGd();
  const gdPal = palettesGd();
  const css = readFileSync(join(here, 'project', 'obs', 'obs.css'), 'utf8');
  const gdFile = readFileSync(join(here, 'project', 'obs_prefs.gd'), 'utf8');
  const own = Object.keys(Obs.SKINS).filter((n) => css.includes('body.skin-' + n + ' '));
  assert.deepEqual(own, ['neon', 'paper'], 'the skins the stylesheet draws itself');
  assert.ok(gdFile.includes('const SKIN_OWN_CSS := {' + own.map((n) => '"' + n + '": true').join(', ') + '}'));
  for (const [name, sk] of Object.entries(Obs.SKINS)) {
    assert.deepEqual(Object.keys(sk.colours), COLOUR_KEYS, name);
    assert.deepEqual(gdSkins[name].colours, sk.colours, name + ': the two tables');
    // a skin made of existing parts shows its palette's colours (pixel when its look or style is)
    if (!own.includes(name)) assert.deepEqual(sk.colours, gdPal[sk.palette][sk.look === 'pixel' || sk.style === 'pixel' ? 'pixel' : 'smooth'], name + ' = its palette');
  }
  // the panel's pick, as panel_colours() writes it: own CSS keeps its colours; any other skin follows the palette
  const fn = gdFile.slice(gdFile.indexOf('static func panel_colours'), gdFile.indexOf('# LABELS in the chosen language'));
  assert.ok(fn.includes('if SKIN_OWN_CSS.has(skin):\n\t\treturn SKINS[skin].colours'));
  assert.ok(fn.includes('return p["pixel" if pixel else "smooth"]'));
  assert.ok(gdFile.includes('panel_colours(values["skin"], values["palette"], values["look"] == "pixel" or values["style"] == "pixel")'));
});

// ---- seven defects of the view in a 640x360 / 1920x1080 Browser source ----
// Every defect has a stylesheet / script assertion (always run, the DOM stub has no layout) and, when a headless Chromium can be started, a measurement of
// the rendered page (set PLAYWRIGHT_DIR to a folder whose node_modules holds playwright and its chromium; without one the measurements are skipped).
const OBS_DIR = join(here, 'project', 'obs');
const CSS = readFileSync(join(OBS_DIR, 'obs.css'), 'utf8');
const rule = (sel) => ruleOf(CSS, sel);

test('defect 1: the page never scrolls (no scrollbar in the Browser source) and the scene has no body padding', () => {
  assert.ok(/(?:^|\n)html, body \{ overflow: hidden; \}/.test(CSS), 'overflow hidden on html and body');
  assert.ok(rule('body.view-scene, body.format-vertical').includes('padding: 0'), 'a scene is the whole canvas');
  for (const [q, view, cls] of [['', 'scene', 'view-scene'], ['format=vertical', 'scene', 'view-scene'], ['', 'all', null], ['', 'party', null]]) {
    const d = doc(); Obs.applyTheme(d, Obs.parseParams(q), view);
    assert.equal(d.body.className.split(' ').includes('view-scene'), cls !== null, q + view);
  }
});

test('defect 2: no text is drawn in the page ink on a dark fill in the pixel look (orb header, card graveyard pill, scene header)', () => {
  const px2 = 'body.look-pixel.look-pixel';
  // the pixel look's fill and ink reach every panel and the scene's header bar whatever the style set (the style rules are one class shorter)
  const surf = rule(px2 + ' .panel, ' + px2 + ' .top-bar, ' + px2 + ' .plate, ' + px2 + ' .cta, ' + px2 + ' .lives-box');
  assert.ok(surf.includes('background: var(--px-bg) !important') && surf.includes('color: var(--px-fg) !important'));
  // the 5e styles' pill and dark glass are removed in the pixel look
  assert.ok(rule(px2 + ' .side-title').includes('background: none !important'));
  assert.ok(CSS.includes(px2 + ' :is(.side-title, .side-title .area, .side-title .v, .lives-who, .link-head .who, .badges-k, .guide-k'), 'text roles take the ink');
  assert.ok(rule(px2 + ' .lv, ' + px2 + ' .cta .star').includes('background: none !important'), 'the orb\'s dark level pill');
  // the room code sits on its own plate; the guide card has its own panel in the card and orb styles
  assert.ok(rule('.room').includes('background: var(--fill)') && rule('.sans .room').includes('background:'));
  assert.ok(CSS.includes('.style-card .guide .panel') && CSS.includes('.style-orb .guide .panel'));
  assert.ok(rule('.lives-who').includes('var(--team, currentColor)'), 'a lives caption outside a 5e style takes the panel\'s ink, not white');
});

test('defect 3: the orb\'s team dot keeps clear of the name (also when the pixel look removes the title gap)', () => {
  assert.ok(/\.style-orb \.side-title::before \{ flex: none; margin-right: [\d.]+rem; \}/.test(CSS));
  assert.ok(rule('body.look-pixel.look-pixel.style-orb .side-title::before').includes('margin-right: calc(var(--gu) * 3)'));
});

test('defect 4: the landscape scene\'s team row is a compact strip that fits the 7.3rem the 1920x1080 scene leaves it', () => {
  const grid = rule('.view.scene');
  assert.ok(grid.includes('grid-template-rows: 3.6rem 53.33rem minmax(0, 1fr)') && grid.includes('width: 120rem') && grid.includes('height: 67.5rem'), 'the capture zones keep their size');
  const left = 67.5 - 2 * 0.9 - 3.6 - 53.33 - 2 * 0.75;
  const pad = parseFloat(/\.view\.scene:not\(\.vertical\) \.team-row > \.panel \{ padding: ([\d.]+)rem/.exec(CSS)[1]);
  const tile = parseFloat(/\.view\.scene:not\(\.vertical\) \.team-row \.tile \{ width: ([\d.]+)rem/.exec(CSS)[1]);
  assert.ok(left > 7.2 && left < 7.3);
  assert.ok(2 * pad + 1 /* title */ + tile + 1.6 /* name, bar, chips */ < left, 'the arithmetic of one panel fits');
  assert.ok(rule('.view.scene:not(.vertical) .team-row :is(.species, .hptext)').includes('display: none'));
});

test('defect 5: the pixel look has a pixel font: the game\'s, else the bundled Pixelify Sans (OFL), never Courier New', () => {
  assert.ok(rule(':root').includes('--pixel: "Pixelify Sans"'), 'the fallback stack starts with the pixel font');
  assert.ok(rule('body.look-pixel').includes('font-family: var(--pixel)'));
  assert.ok(/\.px-g\.px-fb \{[^}]*font-family: var\(--pixel\)/.test(CSS));
  assert.ok(!/body\.look-pixel \{[^}]*Courier/.test(CSS) && !/\.px-g\.px-fb \{[^}]*Courier/.test(CSS), 'no Courier in the pixel look any more');
  assert.ok(CSS.includes('body.look-pixel.look-pixel *::after { font-family: var(--pixel) !important; }'), 'the styles\' own fonts do not leak in');
  const font = readFileSync(join(OBS_DIR, 'pixelify-sans-latin.woff2.bin'));
  assert.equal(font.subarray(0, 4).toString('latin1'), 'wOF2', 'a real WOFF2 file');
  assert.ok(font.length > 4000 && font.length < 60000);
  const lic = readFileSync(join(OBS_DIR, 'pixelify-sans-OFL.txt'), 'utf8');
  assert.ok(lic.includes('SIL OPEN FONT LICENSE Version 1.1') && lic.includes('Pixelify Sans Project Authors') && !lic.includes('\r'));
  const notice = readFileSync(join(here, 'NOTICE.txt'), 'utf8'), exp = readFileSync(join(here, 'export.sh'), 'utf8');
  assert.ok(notice.includes('Pixelify Sans') && notice.includes('licenses/Pixelify-Sans-OFL.txt'), 'the notice names the font and its licence');
  assert.ok(exp.includes('pixelify-sans-OFL.txt') && exp.includes('Pixelify-Sans-OFL.txt'), 'the export ships the licence');
  const srv = readFileSync(join(here, 'project', 'obs_server.gd'), 'utf8');
  assert.ok(srv.includes('"/obs-pixel.woff2": ["pixelify-sans-latin.woff2.bin", "font/woff2"]'), 'the portal serves it');
});

test('defect 6: an empty team is six empty slots in every style (it was "Nothing yet" in the pixel and modern ones)', () => {
  const none = { ...feed, me: { ...feed.me, party: [] }, partner: { ...feed.partner, party: [] } };
  for (const style of ['broadcast', 'card', 'orb', 'pixel', 'modern']) for (const view of ['party', 'all', 'scene']) {
    const h = draw(none, 'style=' + style + (view === 'scene' ? '&name=A' : ''), view);
    const grids = byClass(h, 'cards');
    assert.equal(grids.length, 2, style + view);
    for (const g of grids) assert.equal(byClass(g, 'open').length, 6, style + view);
    assert.equal(byClass(h, 'empty').filter((e) => e.textContent === 'Nothing yet').length, view === 'all' ? byClass(h, 'empty').length : 0, 'no "Nothing yet" in the party: ' + style + view);
  }
  const slotted = draw(none, 'style=pixel&slot=card', 'party');
  assert.equal(byClass(slotted, 'open').length, 12);
  // a team that is filling up keeps its six places
  const one = draw({ ...feed, partner: { ...feed.partner, party: feed.partner.party.slice(0, 1) } }, 'style=modern&side=partner', 'party');
  assert.equal(byClass(one, 'mon').length + byClass(one, 'open').length, 6);
});

test('defect 7: the pixel card style is square with solid borders (no dashed outline, no rounded name pill, no round dots)', () => {
  const px2 = 'body.look-pixel.look-pixel';
  assert.ok(CSS.includes(px2 + ' *, ' + px2 + ' *::before, ' + px2 + ' *::after { border-radius: 0 !important; }'), 'nothing round in the pixel look');
  const slot = rule(px2 + ' .slot.open');
  assert.ok(slot.includes('border: 0') && slot.includes('inset 0 0 0 calc(var(--gu) * 2) var(--px-edge)'), 'an open slot is a solid frame of the look\'s edge colour');
  assert.ok(rule(px2 + ' .side-title').includes('background: none !important') && rule(px2 + ' .side-title').includes('box-shadow: none'), 'no pill behind the name');
  assert.ok(rule(px2 + '.style-card .mon').includes('border: 0'), 'no coloured top edge in a CSS border');
});

// ---- the rendered page, in a headless Chromium (skipped when none can be started) ----
async function startBrowser() {
  const dirs = [process.env.PLAYWRIGHT_DIR, null].filter((d) => d !== undefined);
  for (const dir of dirs) {
    try {
      const req = dir ? createRequire(join(dir, 'package.json')) : require;
      // a real scrollbar is the thing under test, and headless Chromium hides it by default
      return await req('playwright').chromium.launch({ ignoreDefaultArgs: ['--hide-scrollbars'] });
    } catch { /* try the next */ }
  }
  return null;
}
const browser = await startBrowser();
const SKIP = browser ? false : 'no headless Chromium (set PLAYWRIGHT_DIR to a folder with playwright installed)';
if (browser) test.after(() => browser.close());

const MONS = [
  { species: 12, name: 'Butterfree', nick: 'Wing', level: 14, hp: 5, max: 40, status: ['psn'], shiny: false, egg: false },
  { species: 25, name: 'Pikachu', nick: '', level: 9, hp: 0, max: 22, status: [], shiny: true, egg: false },
  { species: 1, name: 'Bulbasaur', nick: 'Bulby', level: 12, hp: 30, max: 30, status: [], shiny: false, egg: false },
  { species: 4, name: 'Charmander', nick: '', level: 11, hp: 20, max: 33, status: ['brn'], shiny: false, egg: false },
  { species: 7, name: 'Squirtle', nick: 'Squirt', level: 10, hp: 28, max: 28, status: [], shiny: false, egg: false },
  { species: 0, name: '', nick: '', level: 1, hp: 0, max: 0, status: [], shiny: false, egg: true }];
// a team of one Pokémon (one Squirtle nicknamed AA, Lv5, HP 20/20) and a 32x32 icon for each species, like the party icons the portal serves
const ONE_MON = { species: 7, name: 'Squirtle', nick: 'AA', level: 5, hp: 20, max: 20, status: [], shiny: false, egg: false };
function pagePng() { // a 32x32 RGBA picture with a chequered body, made here so the test needs no file
  const raw = Buffer.alloc(32 * (1 + 32 * 4));
  for (let y = 0; y < 32; y++) for (let x = 0; x < 32; x++) { const o = y * (1 + 128) + 1 + x * 4; raw[o] = 60 + 7 * x; raw[o + 1] = ((x >> 2) + (y >> 2)) % 2 ? 200 : 120; raw[o + 2] = 40 + 7 * y; raw[o + 3] = 255; }
  const chunk = (type, data) => { const b = Buffer.alloc(12 + data.length); b.writeUInt32BE(data.length, 0); b.write(type, 4, 'latin1'); data.copy(b, 8); b.writeUInt32BE(zlib.crc32(b.subarray(4, 8 + data.length)), 8 + data.length); return b; };
  const ihdr = Buffer.alloc(13); ihdr.writeUInt32BE(32, 0); ihdr.writeUInt32BE(32, 4); ihdr[8] = 8; ihdr[9] = 6;
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', ihdr), chunk('IDAT', zlib.deflateSync(raw)), chunk('IEND', Buffer.alloc(0))]);
}
const PAGE_PNG = pagePng();
function pageFeed(full, icons = false) {
  const party = typeof full === 'number' ? Array(full).fill(ONE_MON) : full ? MONS : []; // a number: that many of Squirtle; true: the six different ones
  const side = (label, area) => ({ label, badges: 3, badge_mask: 7, minutes: 125, area, deaths: 1, lives: 3, lives_max: 5, party });
  return { v: 1, live: true, challenge: { soul_link: true, permadeath: true }, room: 'ROOM-1', labels: feed.labels, me: side('You', 'Route 101'), partner: side('Partner', 'Route 102'),
    links: [{ area: 'Route 102', me: { species: 12, name: 'Butterfree', level: 3, fallen: false }, partner: { species: 25, name: 'Pikachu', level: 5, fallen: false } }],
    graveyard: [{ side: 'me', species: 25, name: 'Pikachu', level: 4, area: 'Route 103', nick: 'Zap' }], deaths: { me: 1, partner: 0, total: 1 }, icons: icons ? [1, 4, 7, 12, 25] : [], art: [],
    guide: { area: 'Route 101', spent: true, items_n: 2, items_got: 1, items: [{ name: 'Potion', got: true }, { name: 'Berries', got: false, qty: 2 }], wild: [] } };
}
async function withPages(run) {
  const state = { feed: pageFeed(true), skin: {} }; // skin: file name -> bytes, served at /skin/mine/<file>
  const files = { '/obs.css': ['obs.css', 'text/css'], '/obs.js': ['obs.js', 'text/javascript'], '/obs-pixel.woff2': ['pixelify-sans-latin.woff2.bin', 'font/woff2'] };
  const srv = (await import('node:http')).createServer((req, res) => {
    const p = new URL(req.url, 'http://x').pathname;
    if (p.startsWith('/icon/')) { res.setHeader('content-type', 'image/png'); return res.end(PAGE_PNG); }
    if (p.startsWith('/skin/mine/') && state.skin[p.slice(11)]) { res.setHeader('content-type', 'image/png'); return res.end(state.skin[p.slice(11)]); }
    if (p.startsWith('/skin/')) { res.statusCode = 404; return res.end('Not found'); }
    if (p.startsWith('/api/')) { res.setHeader('content-type', 'application/json'); return res.end(JSON.stringify(state.feed)); }
    const f = files[p] || ['index.html', 'text/html'];
    res.setHeader('content-type', f[1]); res.end(readFileSync(join(OBS_DIR, f[0])));
  });
  await new Promise((r) => srv.listen(0, '127.0.0.1', r));
  const ctx = await browser.newContext({ viewport: { width: 640, height: 360 } });
  const page = await ctx.newPage();
  const port = srv.address().port;
  const open = async (view, query, w, h, full = true, icons = false) => {
    state.feed = pageFeed(full, icons);
    await page.setViewportSize({ width: w, height: h });
    await page.goto(`http://127.0.0.1:${port}/view/${view}?${query}`);
    await page.waitForSelector('#obs-root > *');
    await page.evaluate(() => document.fonts.ready);
    return page;
  };
  try { await run(open, page, state); } finally { await ctx.close(); await new Promise((r) => srv.close(r)); }
}
const STYLES = ['broadcast', 'card', 'orb', 'pixel', 'modern'];

test('defect 1 (rendered): no view of any style has a scrollbar in a 640x360 or 1920x1080 source', { skip: SKIP }, async () => {
  await withPages(async (open) => {
    const bad = [];
    for (const [view, w, h, extra] of [['all', 640, 360, ''], ['party', 640, 360, ''], ['progress', 640, 360, ''], ['links', 640, 360, ''], ['graveyard', 640, 360, ''], ['guide', 640, 360, ''],
      ['all', 1920, 1080, ''], ['scene', 1920, 1080, '&name=A&cta=Follow'], ['scene', 1080, 1920, '&format=vertical&name=A&cta=Follow']]) {
      for (const style of STYLES) for (const look of ['smooth', 'pixel']) {
        const page = await open(view, `style=${style}&look=${look}&bg=solid${extra}`, w, h);
        const r = await page.evaluate(() => { const de = document.documentElement; return [de.clientWidth - innerWidth, de.clientHeight - innerHeight, getComputedStyle(de).overflowY, getComputedStyle(document.body).overflowY]; });
        if (r[0] || r[1] || r[2] !== 'hidden' || r[3] !== 'hidden') bad.push(`${view} ${style} ${look} ${w}x${h}: ${r}`);
      }
    }
    assert.deepEqual(bad, []);
  });
});

test('defect 2 (rendered): every text of the pixel look reads on its fill (contrast of at least 4.5)', { skip: SKIP }, async () => {
  await withPages(async (open) => {
    const bad = [];
    const probe = () => {
      const cv = document.createElement('canvas'); cv.width = cv.height = 1; const cx = cv.getContext('2d', { willReadFrequently: true });
      const rgba = (s) => { cx.clearRect(0, 0, 1, 1); cx.fillStyle = '#000'; cx.fillStyle = s; cx.fillRect(0, 0, 1, 1); const d = cx.getImageData(0, 0, 1, 1).data; return d[3] === 0 ? [0, 0, 0, 0] : [d[0], d[1], d[2], d[3] / 255]; };
      const lum = (c) => { const f = (v) => { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); }; return 0.2126 * f(c[0]) + 0.7152 * f(c[1]) + 0.0722 * f(c[2]); };
      const over = (fg, bg) => [0, 1, 2].map((i) => fg[i] * fg[3] + bg[i] * (1 - fg[3])).concat([1]);
      const out = []; const seen = new Set(); const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
      while (w.nextNode()) {
        const t = w.currentNode; const e = t.parentElement;
        if (!t.nodeValue.trim() || seen.has(e)) continue; seen.add(e);
        // a chip carries its own colour pair, a zone's label sits on the transparent capture area, a tile's letter on the Pokémon's colour, a fainted one is dimmed on purpose
        if (e.closest('.chip, .zone, .tile, .lives-num, .fainted, .fallen, .broken, .got')) continue;
        const cs = getComputedStyle(e); const fg = rgba(cs.color); if (fg[3] === 0) continue;
        const layers = []; let a = e; let op = 1; let base = null;
        for (; a && a !== document.documentElement; a = a.parentElement) {
          const c = getComputedStyle(a); op *= Number(c.opacity); const bc = rgba(c.backgroundColor);
          if (bc[3] > 0) layers.push(bc);
          if (bc[3] >= 1) { base = layers.pop(); break; }
        }
        if (!base) base = [16, 20, 24, 1]; // the solid background
        let bg = base; for (let i = layers.length - 1; i >= 0; i--) bg = over(layers[i], bg);
        const f = over([fg[0], fg[1], fg[2], fg[3] * op], bg); const l1 = lum(f), l2 = lum(bg);
        const ratio = (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
        if (ratio < 4.5) out.push(e.className + ' "' + t.nodeValue.trim().slice(0, 12) + '" ' + ratio.toFixed(2));
      }
      return out;
    };
    for (const [view, w, h, extra] of [['all', 640, 360, ''], ['party', 640, 360, ''], ['links', 640, 360, ''], ['graveyard', 640, 360, ''], ['progress', 640, 360, ''], ['guide', 640, 360, ''],
      ['scene', 1920, 1080, '&name=A&name2=B&cta=Follow&title=Run']]) {
      for (const style of STYLES) for (const full of [true, false]) {
        const page = await open(view, `style=${style}&look=pixel&bg=solid${extra}`, w, h, full);
        for (const m of await page.evaluate(probe)) bad.push(`${view} ${style} ${full ? 'full' : 'empty'}: ${m}`);
      }
    }
    assert.deepEqual(bad, []);
  });
});

test('defect 3 (rendered): the orb dot does not overlap the name, in either look', { skip: SKIP }, async () => {
  await withPages(async (open) => {
    for (const look of ['smooth', 'pixel']) for (const view of ['party', 'all']) {
      const page = await open(view, `style=orb&look=${look}&bg=solid`, 640, 360);
      const r = await page.evaluate(() => [...document.querySelectorAll('.side-title')].map((st) => {
        const b = getComputedStyle(st, '::before'); const sr = st.getBoundingClientRect();
        const left = sr.left + (parseFloat(getComputedStyle(st).paddingLeft) || 0) + (parseFloat(b.marginLeft) || 0);
        const ring = parseFloat((b.boxShadow.match(/(\d+)px/g) || ['0px']).slice(-1)[0]) || 0; // the dot's outer ring, when it has one
        const dotRight = left + (parseFloat(b.width) || 0) + ring;
        const rg = document.createRange(); const tw = document.createTreeWalker(st, NodeFilter.SHOW_TEXT); let first = null;
        while (tw.nextNode()) if (tw.currentNode.nodeValue.trim()) { first = tw.currentNode; break; }
        rg.selectNodeContents(first); return [b.content, dotRight, rg.getBoundingClientRect().left];
      }));
      assert.ok(r.length >= 2, look + view);
      for (const [content, dotRight, nameLeft] of r) assert.ok(content !== 'none' && dotRight <= nameLeft - 1, `${look} ${view}: dot ends at ${dotRight}, the name starts at ${nameLeft}`);
    }
  });
});

test('defect 4 (rendered): in a 1920x1080 and a 1080x1920 scene nothing hangs out of the source or its panels, for every style and look', { skip: SKIP }, async () => {
  await withPages(async (open) => {
    const bad = [];
    for (const [w, h, extra] of [[1920, 1080, ''], [1080, 1920, '&format=vertical']]) for (const style of STYLES) for (const look of ['smooth', 'pixel']) for (const full of [true, false]) {
      const page = await open('scene', `style=${style}&look=${look}&bg=solid&name=Alice&name2=Bob&cta=Follow&title=Run${extra}`, w, h, full);
      const r = await page.evaluate(() => {
        const sc = document.querySelector('.view.scene'); const sr = sc.getBoundingClientRect(); const out = [];
        if (sr.right > innerWidth + 0.5 || sr.bottom > innerHeight + 0.5 || sr.left < -0.5 || sr.top < -0.5) out.push(['scene past the source', sr.right, sr.bottom]);
        sc.querySelectorAll('.panel, .mon, .slot, .tile, .plate, .cta, .lives-box, .top-bar, .team-row').forEach((e) => {
          const b = e.getBoundingClientRect(); if (!b.width) return;
          if (b.bottom > sr.bottom + 0.5 || b.right > sr.right + 0.5 || b.left < sr.left - 0.5 || b.top < sr.top - 0.5) out.push([e.className, Math.round(b.right), Math.round(b.bottom)]);
        });
        sc.querySelectorAll('.team-row .panel').forEach((e) => { if (e.scrollHeight > e.clientHeight + 1) out.push(['team panel cut: ' + e.scrollHeight + ' in ' + e.clientHeight]); });
        return out;
      });
      for (const m of r) bad.push(`${style} ${look} ${w}x${h} ${full ? 'full' : 'empty'}: ${m}`);
    }
    assert.deepEqual(bad, []);
  });
});

test('defect 5 (rendered): the pixel look is set in a pixel font that was loaded, not in Courier New', { skip: SKIP }, async () => {
  await withPages(async (open) => {
    for (const style of STYLES) for (const view of ['party', 'all', 'scene']) {
      const page = await open(view, `style=${style}&look=pixel&bg=solid&name=A&cta=Go&title=T`, view === 'scene' ? 1920 : 640, view === 'scene' ? 1080 : 360);
      const r = await page.evaluate(() => ({ loaded: document.fonts.check('16px "Pixelify Sans"') && [...document.fonts].some((f) => f.family.includes('Pixelify') && f.status === 'loaded'),
        fams: [...new Set([...document.querySelectorAll('body, body *')].filter((e) => [...e.childNodes].some((n) => n.nodeType === 3 && n.nodeValue.trim())).map((e) => getComputedStyle(e).fontFamily))] }));
      assert.ok(r.loaded, `${style} ${view}: Pixelify Sans loaded`);
      assert.deepEqual(r.fams, ['"Pixelify Sans", "Courier New", Consolas, monospace'], `${style} ${view}: every text in the pixel font`);
    }
    // the smooth look keeps its own fonts and never asks for the file
    const page = await open('party', 'style=broadcast&look=smooth&bg=solid', 640, 360);
    assert.ok(!(await page.evaluate(() => getComputedStyle(document.body).fontFamily)).includes('Pixelify'));
  });
});

test('defect 6 (rendered): an empty team looks the same in every style: six empty slots, no words', { skip: SKIP }, async () => {
  await withPages(async (open) => {
    for (const style of STYLES) for (const look of ['smooth', 'pixel']) {
      const page = await open('party', `style=${style}&look=${look}&bg=solid`, 640, 360, false);
      const r = await page.evaluate(() => ({ slots: document.querySelectorAll('.cards .slot.open').length, words: document.querySelectorAll('.cards .empty').length, text: document.querySelector('.view.party').innerText }));
      assert.equal(r.slots, 12, `${style} ${look}`);
      assert.equal(r.words, 0, `${style} ${look}`);
      assert.ok(!/nothing yet/i.test(r.text), `${style} ${look}`);
    }
  });
});

test('defect 7 (rendered): the pixel card style draws no dashed line, no rounded corner and no curved dot', { skip: SKIP }, async () => {
  await withPages(async (open) => {
    for (const style of ['card', 'broadcast', 'orb']) for (const [view, full] of [['party', true], ['party', false], ['all', true], ['graveyard', true]]) {
      const page = await open(view, `style=${style}&look=pixel&bg=solid`, 640, 360, full);
      const r = await page.evaluate(() => {
        const out = [];
        for (const e of document.querySelectorAll('body *')) for (const pseudo of [null, '::before', '::after']) {
          const c = getComputedStyle(e, pseudo); if (pseudo && (c.content === 'none' || c.content === 'normal')) continue;
          const radius = [c.borderTopLeftRadius, c.borderTopRightRadius, c.borderBottomLeftRadius, c.borderBottomRightRadius].some((v) => parseFloat(v) > 0);
          const dashed = ['Top', 'Right', 'Bottom', 'Left'].some((s) => /dashed|dotted/.test(c['border' + s + 'Style']) && parseFloat(c['border' + s + 'Width']) > 0);
          if (radius || dashed) out.push((e.className || e.tagName) + (pseudo || '') + (radius ? ' round' : '') + (dashed ? ' dashed' : ''));
        }
        return out;
      });
      assert.deepEqual(r, [], `${style} ${view}`);
    }
  });
});


// ---- a team of one Pokémon, in real OBS 33 ----
const boxOf = (e) => { const r = e.getBoundingClientRect(); return [r.left, r.top, r.right, r.bottom]; };

test('rendered: the orb style\'s level pill never sits on the HP bar (or the name), in either look, in every grid and view', { skip: SKIP }, async () => {
  await withPages(async (open) => {
    const bad = [];
    for (const look of ['smooth', 'pixel']) for (const view of ['party', 'all']) for (const slots of ['auto', '6x1', '3x2', '2x3', '1x6']) for (const n of [1, true]) {
      const page = await open(view, `style=orb&look=${look}&bg=solid&slots=${slots}`, 1920, 1080, n, true);
      const r = await page.evaluate(() => {
        const hit = (a, b) => a[0] < b[2] - 0.5 && b[0] < a[2] - 0.5 && a[1] < b[3] - 0.5 && b[1] < a[3] - 0.5;
        const box = (e) => { const q = e.getBoundingClientRect(); return [q.left, q.top, q.right, q.bottom]; };
        const out = []; let seen = 0;
        for (const m of document.querySelectorAll('.mon')) {
          const lv = m.querySelector('.lv'), hp = m.querySelector('.hp'), name = m.querySelector('.name'); if (!lv || !hp) continue;
          seen++;
          if (hit(box(lv), box(hp))) out.push('lv on the bar');
          if (name && hit(box(lv), box(name))) out.push('lv on the name');
        }
        return [seen, out];
      });
      if (r[0] < (n === true ? 5 : n)) bad.push(`${view} ${look} ${slots} n=${n}: only ${r[0]} cards measured`);
      for (const m of new Set(r[1])) bad.push(`${view} ${look} ${slots} n=${n}: ${m}`);
    }
    assert.deepEqual(bad, []);
  });
});

test('rendered: a card-style empty slot is a compact placeholder (at most half a filled card) and the panel keeps its height from 1 to 6 Pokémon', { skip: SKIP }, async () => {
  await withPages(async (open) => {
    const bad = [];
    for (const look of ['smooth', 'pixel']) for (const slots of ['auto', '6x1', '1x6', '3x2', '2x3']) {
      const heights = [];
      for (const n of [1, 6]) {
        const page = await open('party', `style=card&look=${look}&bg=solid&slots=${slots}`, 1920, 1080, n, true);
        heights.push(await page.evaluate(() => ({
          panel: [...document.querySelectorAll('.view.party .panel')].map((p) => Math.round(p.getBoundingClientRect().height * 10) / 10),
          mon: [...document.querySelectorAll('.mon')].map((e) => e.getBoundingClientRect().height),
          slot: [...document.querySelectorAll('.slot.open')].map((e) => e.getBoundingClientRect().height) })));
      }
      const [one, six] = heights;
      if (one.slot.length !== 10 || six.slot.length !== 0 || one.mon.length !== 2) { bad.push(`${look} ${slots}: slots ${one.slot.length}/${six.slot.length}, cards ${one.mon.length}`); continue; }
      const filled = Math.min(...one.mon);
      for (const h of one.slot) if (h > filled / 2 + 1) bad.push(`${look} ${slots}: an empty slot is ${h}px, a filled card ${filled}px`);
      if (JSON.stringify(one.panel) !== JSON.stringify(six.panel)) bad.push(`${look} ${slots}: panel height ${one.panel} with 1, ${six.panel} with 6`);
    }
    assert.deepEqual([...new Set(bad)], []);
  });
});

test('rendered: in the 1920x1080 scene the team row\'s sprite is a pixelated whole multiple of the 32 px icon, at least 48 px, and its text is legible and not clipped', { skip: SKIP }, async () => {
  await withPages(async (open) => {
    const bad = [];
    for (const style of STYLES) for (const look of ['smooth', 'pixel']) for (const n of [1, true]) {
      const page = await open('scene', `style=${style}&look=${look}&bg=solid&name=A&cta=Follow`, 1920, 1080, n, true);
      const r = await page.evaluate(() => {
        const out = []; const vw = innerWidth, vh = innerHeight;
        const icons = [...document.querySelectorAll('.team-row .tile .icon')];
        if (icons.length < 2) out.push('only ' + icons.length + ' icons');
        for (const i of icons) {
          const w = i.getBoundingClientRect().width, h = i.getBoundingClientRect().height;
          if (w < 48 || h < 48) out.push('sprite ' + w + 'x' + h);
          if (w % 32 !== 0) out.push('sprite ' + w + ' is not a whole multiple of 32');
          if (getComputedStyle(i).imageRendering !== 'pixelated') out.push('sprite is ' + getComputedStyle(i).imageRendering);
        }
        for (const e of document.querySelectorAll('.team-row .name')) if (parseFloat(getComputedStyle(e).fontSize) < 16) out.push('name ' + getComputedStyle(e).fontSize);
        for (const e of document.querySelectorAll('.team-row .top .lv')) if (parseFloat(getComputedStyle(e).fontSize) < 13) out.push('lv ' + getComputedStyle(e).fontSize);
        // nothing hangs out of the row's panel or the source (the earlier check), the text included
        for (const p of document.querySelectorAll('.team-row > .panel')) {
          const pb = p.getBoundingClientRect();
          if (p.scrollHeight > p.clientHeight + 1 || p.scrollWidth > p.clientWidth + 1) out.push('panel scrolls ' + p.scrollHeight + '/' + p.clientHeight);
          for (const e of p.querySelectorAll('*')) {
            const b = e.getBoundingClientRect(); if (!b.width && !b.height) continue;
            if (b.bottom > pb.bottom + 0.5 || b.top < pb.top - 0.5 || b.right > pb.right + 0.5 || b.left < pb.left - 0.5) { out.push((e.className || e.tagName) + ' leaves the panel'); break; }
          }
          if (pb.bottom > vh || pb.right > vw) out.push('panel leaves the source');
        }
        return out;
      });
      for (const m of new Set(r)) bad.push(`${style} ${look} n=${n}: ${m}`);
    }
    assert.deepEqual(bad, []);
  });
});

test('the stylesheet has the three fixes (level pill in the flow, compact card placeholders, a 2x sprite in the scene team row)', () => {
  assert.ok(rule('.style-orb .g6x1 .lv, .style-orb .g3x2 .lv, .style-orb .g2x3 .lv').includes('position: static'), 'the orb level pill is not placed over the bar');
  assert.ok(!/\.style-orb [^{]*\.lv[^{]*\{[^}]*top: 3\.45rem/.test(CSS), 'no fixed-height level pill left');
  assert.ok(rule('.style-card .cards:not([class*="slot-"]) .slot.open').includes('height: 1.75rem'), 'a card placeholder is compact');
  assert.ok(rule('.style-card .cards:not([class*="slot-"]):is(.g6x1, .g1x6, .g3x2, .g2x3)').includes('grid-auto-rows: 1fr'), 'rows keep the height of the tallest card');
  assert.ok(rule('.view.scene:not(.vertical) .team-row .tile .icon').includes('width: 4rem') && rule('.view.scene:not(.vertical) .team-row .tile .icon').includes('image-rendering: pixelated'), 'the scene sprite is 64 px, pixelated');
});

// ---- the frame picture of a streamer's own skin ----
// A frame made here: w x h, a solid red border of `edge` pixels, fully transparent in the middle
function framePng(w, h, edge) {
  const raw = Buffer.alloc(h * (1 + w * 4));
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
    if (x < edge || y < edge || x >= w - edge || y >= h - edge) { const o = y * (1 + w * 4) + 1 + x * 4; raw[o] = 255; raw[o + 3] = 255; }
  }
  const chunk = (type, data) => { const b = Buffer.alloc(12 + data.length); b.writeUInt32BE(data.length, 0); b.write(type, 4, 'latin1'); data.copy(b, 8); b.writeUInt32BE(zlib.crc32(b.subarray(4, 8 + data.length)), 8 + data.length); return b; };
  const ihdr = Buffer.alloc(13); ihdr.writeUInt32BE(w, 0); ihdr.writeUInt32BE(h, 4); ihdr[8] = 8; ihdr[9] = 6;
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', ihdr), chunk('IDAT', zlib.deflateSync(raw)), chunk('IEND', Buffer.alloc(0))]);
}
// the colour of one screen pixel, read from a screenshot of that pixel alone (kept in memory)
async function pixelAt(page, x, y) {
  const png = await page.screenshot({ clip: { x, y, width: 1, height: 1 } });
  let off = 8; const idat = [];
  while (off < png.length) { const len = png.readUInt32BE(off); const type = png.toString('latin1', off + 4, off + 8); if (type === 'IDAT') idat.push(png.subarray(off + 8, off + 8 + len)); off += 12 + len; }
  const px = zlib.inflateSync(Buffer.concat(idat));
  return [px[1], px[2], px[3]];
}
const FRAME_WAIT = () => document.querySelector('.skin-frame') && document.querySelector('.skin-frame').complete && document.querySelector('.skin-frame').naturalWidth > 0;

test('frame (rendered): frame.png is drawn over the whole 1920x1080 scene at the scene\'s size, above everything, and clicks pass through', { skip: SKIP }, async () => {
  await withPages(async (open, page, state) => {
    state.skin['frame.png'] = framePng(1920, 1080, 24);
    await open('scene', 'skin=mine&bg=solid&name=Ann&cta=Follow', 1920, 1080);
    await page.waitForFunction(FRAME_WAIT);
    const r = await page.evaluate(() => {
      const f = document.querySelector('.skin-frame'); const b = f.getBoundingClientRect(); const s = document.querySelector('.view.scene').getBoundingClientRect(); const cs = getComputedStyle(f);
      return { x: b.x, y: b.y, w: b.width, h: b.height, sx: s.x, sy: s.y, sw: s.width, sh: s.height, nat: [f.naturalWidth, f.naturalHeight], pe: cs.pointerEvents, z: Number(cs.zIndex), pos: cs.position,
        maxZ: Math.max(...[...document.querySelectorAll('.view.scene *')].map((e) => Number(getComputedStyle(e).zIndex) || 0)),
        scroll: [document.documentElement.scrollWidth, document.documentElement.scrollHeight], parent: f.parentNode.tagName };
    });
    assert.deepEqual([r.x, r.y, r.w, r.h], [0, 0, 1920, 1080], 'full size');
    assert.deepEqual([r.x, r.y, r.w, r.h], [r.sx, r.sy, r.sw, r.sh], 'the scene\'s own box');
    assert.deepEqual(r.nat, [1920, 1080]);
    assert.equal(r.pe, 'none');
    assert.equal(r.pos, 'absolute');
    assert.ok(r.z > r.maxZ, `above every element of the scene (${r.z} > ${r.maxZ})`);
    assert.deepEqual(r.scroll, [1920, 1080], 'the page does not grow');
    // painted: the red border is on screen at the corner and in the middle of an edge; the transparent centre shows the scene (solid dark background)
    assert.deepEqual(await pixelAt(page, 3, 3), [255, 0, 0]);
    assert.deepEqual(await pixelAt(page, 960, 1077), [255, 0, 0]);
    assert.notDeepEqual(await pixelAt(page, 960, 400), [255, 0, 0]);
    // the page without an own skin has no such picture
    await open('scene', 'skin=neon&bg=solid', 1920, 1080);
    assert.equal(await page.evaluate(() => document.querySelectorAll('.skin-frame').length), 0);
  });
});

test('frame (rendered): the vertical scene uses frame-vertical.png at 1080x1920, and without that file it gets no picture', { skip: SKIP }, async () => {
  await withPages(async (open, page, state) => {
    state.skin['frame.png'] = framePng(1920, 1080, 24); // the landscape one must not be used for the vertical scene
    await open('scene', 'skin=mine&format=vertical&bg=solid', 1080, 1920);
    await page.waitForFunction(() => document.body.querySelector('.view.scene.vertical'));
    await page.waitForTimeout(400);
    assert.equal(await page.evaluate(() => document.querySelectorAll('.skin-frame').length), 0, 'no frame-vertical.png: no picture');
    state.skin['frame-vertical.png'] = framePng(1080, 1920, 30);
    await open('scene', 'skin=mine&format=vertical&bg=solid', 1080, 1920);
    await page.waitForFunction(FRAME_WAIT);
    const r = await page.evaluate(() => { const b = document.querySelector('.skin-frame').getBoundingClientRect(); const s = document.querySelector('.view.scene').getBoundingClientRect(); return [b.x, b.y, b.width, b.height, s.x, s.y, s.width, s.height, document.querySelector('.skin-frame').src.split('/').pop()]; });
    assert.deepEqual(r, [0, 0, 1080, 1920, 0, 0, 1080, 1920, 'frame-vertical.png']);
    assert.deepEqual(await pixelAt(page, 2, 1000), [255, 0, 0]);
  });
});

test('frame (rendered): "instead" hides our zone frames, corner marks, labels and solid background, keeps the data panels, and "on top" keeps ours', { skip: SKIP }, async () => {
  await withPages(async (open, page, state) => {
    state.skin['frame.png'] = framePng(1920, 1080, 24);
    const probe = () => page.evaluate(() => {
      const sh = (sel) => getComputedStyle(document.querySelector(sel)).boxShadow;
      const corner = document.querySelector('.zone.game .corner'); const label = document.querySelector('.zone.game .zone-k');
      return { game: sh('.zone.game'), cam: sh('.zone.cam'), corner: getComputedStyle(corner).display, label: getComputedStyle(label).display, scene: getComputedStyle(document.querySelector('.view.scene')).backgroundColor,
        panel: sh('.team-row > .panel'), topbar: sh('.top-bar'), cls: document.body.className };
    });
    for (const extra of ['', '&look=pixel', '&style=card&theme=carbon']) {
      await open('scene', 'skin=mine&bg=solid&name=Ann' + extra, 1920, 1080);
      await page.waitForFunction(() => document.body.classList.contains('has-frame'));
      const over = await probe();
      assert.notEqual(over.game, 'none', 'on top of ours: our zone frame stays ' + extra);
      if (extra !== '&look=pixel') assert.notEqual(over.corner, 'none', 'corner marks stay (the pixel look has none of its own)');
      assert.notEqual(over.scene, 'rgba(0, 0, 0, 0)', 'solid background stays');
      await open('scene', 'skin=mine&bg=solid&name=Ann&frame=instead' + extra, 1920, 1080);
      await page.waitForFunction(() => document.body.classList.contains('frame-instead'));
      const ins = await probe();
      assert.equal(ins.game, 'none', 'instead: the game zone frame is hidden ' + extra);
      assert.equal(ins.cam, 'none');
      assert.equal(ins.corner, 'none');
      assert.equal(ins.label, 'none');
      assert.equal(ins.scene, 'rgba(0, 0, 0, 0)', 'the solid background is hidden');
      assert.equal(ins.panel, over.panel, 'the data panels keep their frame');
      assert.equal(ins.topbar, over.topbar);
    }
    // a picture that is not there (404): "instead" leaves our frame alone
    delete state.skin['frame.png'];
    await open('scene', 'skin=mine&bg=solid&frame=instead', 1920, 1080);
    await page.waitForTimeout(500);
    const none = await probe();
    assert.ok(!none.cls.includes('frame-instead') && none.game !== 'none', 'no picture, so our frame stays: ' + none.cls);
    assert.equal(await page.evaluate(() => document.querySelectorAll('.skin-frame').length), 0);
  });
});
