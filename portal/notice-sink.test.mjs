// SPDX-License-Identifier: GPL-3.0-or-later

// What may reach the notice bubble.
//   1. portal/project/tests/check_notice.gd runs in Godot (no ROM, no emulation, no window): the leak reproduced and refused, a broad corpus of
//      non-user text refused, every translated notice still shown, the length / lines / room-code caps. Skips without Godot.
//   2. static guard (always runs): every path that opens the bubble goes through the one filter. A new code path that draws a raw
//      console line, or opens the bubble without NoticeFilter, fails here.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { mainSource, folderFiles } from './main_source.mjs';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const scratch = scratchEnv('nf');
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';
const read = (f) => readFileSync(join(PROJECT, f), 'utf8');
const shipped = () => readdirSync(PROJECT).filter((f) => f.endsWith('.gd') && !/^(check_|bench_|dump_)/.test(f)).concat(folderFiles('screens'), folderFiles('settings'), folderFiles('local'));
// the text of a GDScript function (from its `func name(` to the next top-level `func`)
const body = (src, name) => {
  // main.gd keeps one-line delegates to the screen controllers (which come after it in mainSource()): the last definition is the real one
  const defs = [...src.matchAll(new RegExp(`^(static )?func ${name}\\(`, 'gm'))];
  assert.ok(defs.length > 0, `func ${name} not found`);
  const i = defs[defs.length - 1].index;
  const rest = src.slice(i + 5);
  const j = rest.search(/^(static )?func /m);
  return j < 0 ? src.slice(i) : src.slice(i, i + 5 + j);
};

test('notice bubble: leak, corpus, real notices, caps (check_notice.gd)', { skip, timeout: 120000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_notice.gd'], { encoding: 'utf8', timeout: 100000, windowsHide: true, env: scratch.env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('NF '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2500));
  assert.ok(lines.length > 40, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-2000));
  assert.equal(r.status, 0, text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('NF done') && l.includes(' 0 failed')), lines.slice(-3).join('\n'));
});

test('notice bubble: only one filtered path opens it', () => {
  const sink = read('overlay_notice.gd');
  assert.match(sink, /set\(v\):\s*\n\s*label\.text = NoticeFilter\.clean\(v\)/, 'the bubble text setter must go through NoticeFilter.clean');
  assert.equal([...sink.matchAll(/label\.text\s*=(?!=)/g)].length, 1, 'overlay_notice.gd sets label.text in one place only (the filtered setter)');

  const files = shipped();
  // the bubble is made once, by the game screen controller (screens/game_screen.gd)
  const makers = files.filter((f) => /OverlayNotice\.new\(\)/.test(read(f)));
  assert.deepEqual(makers, ['screens/game_screen.gd'], 'OverlayNotice.new() outside screens/game_screen.gd: ' + makers);
  const main = mainSource(); // main.gd and the screen controllers it delegates to
  assert.equal([...main.matchAll(/OverlayNotice\.new\(\)/g)].length, 1);
  // nothing writes the bubble's label or text directly, except its own setter and the two functions below
  for (const f of files) {
    const src = read(f);
    assert.ok(!/\bnotice\.label\.text\s*=(?!=)/.test(src), `${f}: notice.label.text is assigned directly`);
    assert.ok(!/\bnotice\.label\.set_text|\bnotice\.label\.append_text/.test(src), `${f}: the bubble's label is written directly`);
  }
  const writers = [...main.matchAll(/\bnotice\.text\s*=(?!=)\s*([^\n]*)/g)].map((m) => m[1].trim());
  assert.deepEqual(writers.sort(), ['""', 'shown'].sort(), 'notice.text is assigned only with the cleaned text or "" (dismiss): ' + writers);
  assert.ok(/var shown := NoticeFilter\.clean\(text\)/.test(body(main, '_panel_notice')));
  assert.equal([...main.matchAll(/\bnotice\.show\(\)/g)].length, 1, 'notice.show() only in _show_notice');
  assert.ok(/notice\.show\(\)/.test(body(main, '_show_notice')));
  // _show_notice takes the text as it comes, so every way in brings a cleaned one: _panel_notice's own, one it kept waiting, or the
  // first game's line about the keys (_tell_keys), cleaned in the call itself
  const shows = [...main.matchAll(/(?<!func )\b_show_notice\(([^\n]*)\)$/gm)].map((m) => m[1]);
  assert.deepEqual(shows.sort(), ['NoticeFilter.clean(text)', 'shell.notice_held.pop_front()', 'shown'], '_show_notice is called with something else: ' + shows);
  assert.ok(/_show_notice\(shown\)/.test(body(main, '_panel_notice')));
  const kept = files.flatMap((f) => [...read(f).matchAll(/\bnotice_held\.(?:append|push_back|push_front|insert|append_array)\(([^\n]*)\)$/gm)].map((m) => m[1]));
  assert.deepEqual(kept, ['shown'], 'a notice waits only with its cleaned text: ' + kept);
  assert.ok(/notice_held\.append\(shown\)/.test(body(main, '_panel_notice')));
  // _panel_notice is reached from _notice (the portal's own texts, through the game's box or back) and from the one console router
  // (counted in the controllers: main.gd only delegates, and its delegate call is not a second route)
  const screens = folderFiles('screens').map(read).join('\n');
  const callers = [...screens.matchAll(/\b_panel_notice\(/g)].length - 1; // minus its definition
  assert.equal(callers, 3, "_panel_notice callers: _notice and the two arms of _on_core_line");
  assert.ok(/_panel_notice\(/.test(body(main, '_notice')) && /_panel_notice\(/.test(body(main, '_on_core_line')));
  // the game's own text box (coop.box) is fed from _notice only, with the cleaned text
  const boxes = [...main.matchAll(/coop\.box\(/g)].length;
  assert.equal(boxes, 1, 'coop.box( outside _notice');
  assert.ok(/coop\.box\(%s\)" % Portal\.to_lua\(shown\)/.test(body(main, '_notice')) && /var shown := NoticeFilter\.clean\(text\)/.test(body(main, '_notice')));
  // every console line goes through the router, which sends only "notice" and "error" kinds to the bubble
  assert.equal([...main.matchAll(/\bcore\.take_logs\(\)/g)].length, 3, 'take_logs: the load failure dialog (details, copy only), the loop, and the modified game, whose lines are thrown away');
  assert.ok(/^\t+core\.take_logs\(\)$/m.test(read('screens/modified_play.gd')), 'the modified game shows none of its core lines');
  assert.ok(/for raw in core\.take_logs\(\):\s*\n\s*(?:flow_ctl\.)?_on_core_line\(raw\)/.test(main));
  const router = body(main, '_on_core_line');
  assert.ok(/Portal\.route_line\(raw(, (?:shell\.)?_lines)?\)/.test(router));
  // the pair key of an online duo is a secret: the router takes it before any other line, so nothing can log it
  const first = router.split('\n').slice(1).map((l) => l.trim()).filter((l) => l !== '' && !l.startsWith('#') && l !== 'shell._as_seat()');
  assert.match(first[0], /^if raw\.contains\(Portal\.PAIR_PREFIX\.strip_edges\(\)\):/, 'the pair key is taken first');
  assert.deepEqual(first.slice(1, 3), ['_on_pair(raw)', 'return']);
  const notice_arms = router.split('\n').filter((l) => /_panel_notice\(/.test(l));
  assert.equal(notice_arms.length, 2, 'only the notice and error arms open the bubble');
  assert.ok(/NoticeFilter\.friendly_error\(/.test(notice_arms.join('\n')) || /"error"/.test(router));
  // the router's default is the log, and the status / notice classification is by prefix, never by "everything else"
  const route = body(read('portal.gd'), 'route_line');
  assert.ok(/return \{"kind": "log", "text": line\}\s*$/.test(route.replace(/(\n(#[^\n]*)?)+$/, '').trimEnd()), 'route_line ends with the log-only kind');
  // _game_notice and _notice only ever take texts of the portal itself: the callers hand a Lang.t(...) or a Notices text
  for (const m of main.matchAll(/\b_(?:game_)?notice\(([^\n]*)\)\s*(?:#.*)?$/gm)) {
    const arg = m[1];
    if (/^text: String/.test(arg) || /^$/.test(arg)) continue;
    assert.ok(/Lang\.t\(|ev\.notice|str\(m\.note\)|said|text$/.test(arg), 'an unexpected argument of _notice: ' + arg);
  }
  // the other boxes that draw text from the client's status are cleaned too
  assert.ok(/NoticeFilter\.clean/.test(body(main, '_invite_text')));
  assert.ok(/NoticeFilter\.clean/.test(read('partner_hint.gd')));
});

test('notice bubble: the Lua side writes a notice only through notify', () => {
  const entry = readFileSync(join(ROOT, 'lua', 'coop_main.lua'), 'utf8');
  const logs = [...entry.matchAll(/console:log\(([^\n]*)\)/g)].map((m) => m[1]);
  const notices = logs.filter((a) => /NOTICE_PREFIX/.test(a));
  assert.equal(notices.length, 1, 'one console:log writes a notice (env.notify)');
  assert.ok(/notify = function\(text\)/.test(entry.split('\n').find((l) => /NOTICE_PREFIX/.test(l)) ?? ''));
  for (const a of logs) {
    assert.ok(/NOTICE_PREFIX|"@@coop-(debug|event|perf|pair) "|STATUS_PREFIX|^l$|^text$|^s$|^s\)|logline\.lines/.test(a) || /^(text|s|l)\b/.test(a), 'an unexpected console:log: ' + a);
  }
  for (const f of readdirSync(join(ROOT, 'lua', 'lib'), { recursive: true }).map((f) => f.split('\\').join('/')).filter((f) => f.endsWith('.lua'))) {
    const src = readFileSync(join(ROOT, 'lua', 'lib', f), 'utf8');
    assert.ok(!/console:(log|error)\(/.test(src.replace(/--[^\n]*/g, '')), `lua/lib/${f} writes to the console directly; use env.notify (a notice) or env.log (debug)`);
  }
});
