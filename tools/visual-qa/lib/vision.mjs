// SPDX-License-Identifier: GPL-3.0-or-later

// Layer 2: the local vision model behind LM Studio's OpenAI-compatible server (http://127.0.0.1:1234). Nothing leaves the machine.
import { spawn } from 'node:child_process';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { existsSync } from 'node:fs';

export const BASE = process.env.VQA_LM_URL ?? 'http://127.0.0.1:1234';
// Vision-capable models already on disk (each has an mmproj file next to it). Order = preference.
// Measured on a 16 GB machine: the 27B models never answered one image in 260 s (the load alone swaps), the 0.8B answers in 2-7 s.
// So the small one is the default; set VQA_MODEL=unsloth/qwen3.8-27b to try the big one on a machine with room for it.
export const PREFERRED = ['qwen3.5-0.8b', 'unsloth/qwen3.8-27b'];

export const PROMPT = `You are a QA screener for a game portal and a Game Boy Advance game. The picture is ONE screen. Report ONLY defects that anybody would notice at a glance:
- text_cut: a word or label cut off at an edge, clipped by its box, or running out of its box
- overlap: texts or controls drawn on top of each other
- offscreen: a panel, button or label partly or fully outside the picture, or a large empty area where a panel should be
- black_or_frozen: the picture is entirely or mostly one flat colour (black, white), or shows a loading or broken state
- wrong_colors: obviously wrong colours (inverted, tinted, missing a channel, garbled palette)
- missing_sprite: a character, icon or image that should be there is absent or shows as a block or garbage
Do NOT comment on style, taste, art, spelling, language or game design. If you see nothing wrong, answer "ok". When unsure, answer "ok" with low confidence.
Answer with JSON only, exactly this shape: {"verdict":"ok"|"defect","summary":"one sentence","defects":[{"kind":"text_cut|overlap|offscreen|black_or_frozen|wrong_colors|missing_sprite","where":"short place","confidence":0.0-1.0}]}`;

// with a reference: the approved baseline first, the new frame second; only what is broken in the new one counts, never what merely changed
export const PROMPT_REF = PROMPT.replace('The picture is ONE screen. Report ONLY', 'There are TWO pictures of the same screen: the FIRST is the approved reference, the SECOND is the new frame to check. Report ONLY, in the SECOND picture and not in the first,');

async function get(path) {
  const r = await fetch(`${BASE}${path}`, { signal: AbortSignal.timeout(5000) });
  return r.json();
}

// Starts LM Studio's server when it is down (headless: the daemon needs an X display, a throwaway Xvfb gives it one).
export async function ensureServer(log = () => {}) {
  try { await get('/v1/models'); return true; } catch { /* not running */ }
  const lms = join(homedir(), '.lmstudio', 'bin', 'lms');
  if (!existsSync(lms)) return false;
  log('LM Studio server is down: starting it (headless, on a private Xvfb display)');
  const x = spawn('Xvfb', [':97', '-screen', '0', '800x600x24'], { stdio: 'ignore', detached: true });
  x.on('error', () => {}); x.unref();
  await new Promise((r) => setTimeout(r, 2000));
  await new Promise((r) => { const p = spawn(lms, ['server', 'start'], { stdio: 'ignore', env: { ...process.env, DISPLAY: ':97' } }); p.on('exit', r); p.on('error', r); });
  try { await get('/v1/models'); return true; } catch { return false; }
}

export async function pickModel() {
  if (process.env.VQA_MODEL) return process.env.VQA_MODEL;
  const ids = (await get('/v1/models')).data.map((m) => m.id);
  return PREFERRED.find((p) => ids.includes(p)) ?? null;
}

// the first JSON object in a text, tolerant of code fences and stray trailing braces (small models write them)
function parseLoose(text) {
  const a = text.indexOf('{');
  if (a < 0) return null;
  for (let e = text.lastIndexOf('}'); e > a; e = text.lastIndexOf('}', e - 1)) { try { return JSON.parse(text.slice(a, e + 1)); } catch { /* shorter */ } }
  return null;
}

// One image -> { verdict, defects, summary, ms } or { error }. temperature 0.
export async function judge(model, pngBuf, extra = '', refBuf = null) {
  const t0 = Date.now();
  const body = {
    model, temperature: 0, max_tokens: 1500, reasoning_effort: 'none', // measured: without it the 0.8B thinks until max_tokens and answers nothing; with it, 0.6 s
    messages: [{ role: 'user', content: [
      { type: 'text', text: (refBuf ? PROMPT_REF : PROMPT) + (extra ? `\nContext: ${extra}` : '') },
      ...(refBuf ? [{ type: 'image_url', image_url: { url: `data:image/png;base64,${refBuf.toString('base64')}` } }] : []),
      { type: 'image_url', image_url: { url: `data:image/png;base64,${pngBuf.toString('base64')}` } },
    ] }],
  };
  try {
    const r = await fetch(`${BASE}/v1/chat/completions`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body), signal: AbortSignal.timeout(120_000) });
    const j = await r.json();
    const text = j.choices?.[0]?.message?.content ?? '';
    const v = parseLoose(text);
    if (!v) return { error: `no JSON in the answer: ${text.slice(0, 120) || JSON.stringify(j.choices?.[0] ?? j).slice(0, 700)}`, ms: Date.now() - t0 };
    // tolerant: small models rename fields (type/location/description); the verdict follows the defect list
    const defects = (v.defects ?? []).map((d) => ({ kind: d.kind ?? d.type ?? 'unknown', where: String(d.where ?? d.location ?? d.description ?? '').slice(0, 160), confidence: d.confidence ?? null }));
    const verdict = defects.length ? 'defect' : (v.verdict === 'defect' ? 'defect' : 'ok');
    return { verdict, summary: v.summary ?? defects.map((d) => d.where).join('; '), defects, ms: Date.now() - t0 };
  } catch (e) { return { error: String(e.message ?? e), ms: Date.now() - t0 }; }
}
