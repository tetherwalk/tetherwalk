// SPDX-License-Identifier: GPL-3.0-or-later

// docs/settings.md names every setting the app has, by the name the app shows, and names none it does not have.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { runInNewContext } from 'node:vm';

const app = join(import.meta.dirname, '..', 'portal', 'project');
const read = (p) => readFileSync(join(app, p), 'utf8');

/** The literal of `const NAME := [...]` or `{...}` in a GDScript source, evaluated; unknown identifiers become "$name". */
function literal(src, name) {
  const head = new RegExp(`^const ${name}\\b[^=]*=\\s*`, 'm').exec(src);
  assert.ok(head, `const ${name} not found`);
  const start = head.index + head[0].length;
  let depth = 0;
  let out = '';
  for (let i = start; i < src.length; i++) {
    const c = src[i];
    if (c === '"') {
      let j = i + 1;
      while (src[j] !== '"') j += src[j] === '\\' ? 2 : 1;
      out += src.slice(i, j + 1);
      i = j;
    } else if (c === '#') {
      while (src[i + 1] !== '\n') i++;
    } else {
      out += c;
      if (c === '[' || c === '{') depth++;
      if ((c === ']' || c === '}') && --depth === 0) break;
    }
  }
  const js = out.replace(/&"/g, '"');
  const scope = { int: (x) => x };
  for (const word of js.replace(/"(?:\\.|[^"\\])*"/g, '""').match(/\$?\b[A-Za-z_]\w*/g) ?? []) {
    if (!['true', 'false', 'null', 'int'].includes(word)) scope[word] = `$${word}`;
  }
  return runInNewContext(`(${js})`, scope);
}

const CATALOGS = [['', 'settings'], ['touch/', 'touch_prefs'], ['pad/', 'gamepad'], ['partner/', 'partner_prefs'],
  ['overlay/', 'overlay_prefs'], ['extras/', 'extras_prefs'], ['sound/', 'sound_prefs'], ['stream/', 'stream_prefs'],
  ['obs/', 'obs_prefs'], ['video/', 'video_prefs'], ['audio/', 'audio_prefs'], ['voice/', 'voice_prefs']];
// Rows the app builds by hand (no catalog entry): key in the document -> name on screen.
const HAND = {
  'ui/language': 'Language',
  'ui/text_scale': 'UI size',
  'obs/local_theme': 'Also let a theme saved as a file on this device read the OBS view',
};

const catalog = new Map();
const hidden = new Set();
for (const [prefix, file] of CATALOGS) {
  for (const e of literal(read(`${file}.gd`), 'CATALOG')) {
    // A rule that is not "live" is not shown; the achievements switch has a row of its own.
    if (e.live === false && e.id !== 'own_achievements') hidden.add(e.id);
    else catalog.set(prefix + e.id, e.label);
  }
}
const meta = Object.keys(literal(read('option_meta.gd'), 'META')).filter((id) => !hidden.has(id));
const wanted = new Set([...catalog.keys(), ...meta, ...Object.keys(HAND)]);
const english = Object.keys(JSON.parse(read('lang/en.json')));

/** Rows of the tables headed "| Setting | Key |". */
function rows() {
  const out = [];
  let inside = false;
  for (const line of readFileSync(join(app, '..', '..', 'docs', 'settings.md'), 'utf8').split('\n')) {
    if (line.startsWith('| Setting | Key |')) inside = true;
    else if (!line.startsWith('|')) inside = false;
    else if (inside && !/^\|[-| ]+\|$/.test(line)) {
      const [, name, key] = line.split(/(?<!\\)\|/).map((c) => c.trim());
      out.push({ name, key: key.replace(/`/g, '') });
    }
  }
  return out;
}

test('every setting of the app is in the document', () => {
  const have = new Set(rows().map((r) => r.key));
  assert.deepEqual([...wanted].filter((k) => !have.has(k)), []);
});

test('the document names no setting the app does not have', () => {
  assert.deepEqual(rows().map((r) => r.key).filter((k) => !wanted.has(k)), []);
});

test('each setting is called what the app calls it', () => {
  const wrong = [];
  for (const { name, key } of rows()) {
    const shown = HAND[key] ?? catalog.get(key);
    const fits = (label) => label === name || (label.startsWith(name) && /^[ :.(,?]/.test(label.slice(name.length)));
    // A key with no catalog entry is named by a text the app has.
    if (shown ? !fits(shown) : !english.some(fits)) wrong.push(`${key}: "${name}" (app: "${shown ?? '?'}")`);
  }
  assert.deepEqual(wrong, []);
});

// public/PRIVACY.md is the public repository's PRIVACY.md: the test runs in both.
test('the privacy texts say when the picture of a game goes through the server, with two players and with three', () => {
  const root = join(import.meta.dirname, '..');
  const page = readFileSync(join(root, existsSync(join(root, 'public', 'PRIVACY.md')) ? 'public/PRIVACY.md' : 'PRIVACY.md'), 'utf8').replace(/\s+/g, ' ');
  assert.match(page, /With two players, only if you share your screen/);
  assert.match(page, /With three players there is no setting/);
  assert.match(page, /anybody who has the room code/, 'who can see it on a server without the view key');
  assert.doesNotMatch(page, /keeps at most the newest one/);
  const note = read('settings/settings_reports.gd');
  assert.match(note, /with three players, while you are in a battle/);
});
