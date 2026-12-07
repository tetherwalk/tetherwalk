#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Visual QA, layers 1 and 2 (layer 0 is `node portal/check.mjs gate`, inside check.sh). One command, hard caps, one report.
//   node tools/visual-qa/run.mjs                    capture (portal + emulator), hash against the baselines, judge the changed frames
//   --accept <id...>|all|all-ok                      promote the current captures to baselines (all-ok: every frame the model did not flag)
//   --inject=kind[:id-part]                          self-review: break one captured frame on purpose and show it is caught (kinds: inject.mjs)
//   --l2-all (judge every frame, to measure false positives)   --layers=1|1,2   --only=<id-part,...>   --reuse (skip capturing)   --no-portal   --no-emu   --l3   --strict (exit 1 on defects)
// Everything lives under .local-vqa/ (git-ignored): baselines/, current/, history.json, report-<date>.md. Read
import { existsSync, mkdirSync, readFileSync, writeFileSync, readdirSync, copyFileSync, rmSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { ROOT } from '../../harness/lib/emu.mjs';
import { decodePng, encodePng, scale, phash, hamming, diffMetrics, dominantShare } from './lib/png.mjs';
import { captureEmu } from './capture-emu.mjs';
import { capturePortal, renderPortal } from './capture-portal.mjs';
import { inject, KINDS } from './inject.mjs';
import { L3_CAP, judgeCloud } from './layer3.mjs';

const L2_CAP = 30, REPORT_IMAGES = 3;
const args = process.argv.slice(2);
const flag = (n) => args.includes(`--${n}`);
const opt = (n) => (args.find((a) => a.startsWith(`--${n}=`)) ?? '').slice(n.length + 3);
const VQA = join(ROOT, '.local-vqa'), BASE = join(VQA, 'baselines'), CUR = join(VQA, 'current'), HIST = join(VQA, 'history.json');
const day = new Date().toISOString().slice(0, 10);
const log = (m) => console.log(m);

// re-run under flock: the renders and the emulator share the machine with every other bench job
if (!process.env.VQA_NO_LOCK && spawnSync('which', ['flock']).status === 0) {
  const r = spawnSync('flock', [join(ROOT, '.local-vqa.lock'), process.execPath, ...process.argv.slice(1)], { stdio: 'inherit', env: { ...process.env, VQA_NO_LOCK: '1' } });
  process.exit(r.status ?? 1);
}

mkdirSync(BASE, { recursive: true }); mkdirSync(CUR, { recursive: true });
const hist = existsSync(HIST) ? JSON.parse(readFileSync(HIST, 'utf8')) : {};
const idFile = (dir, id) => join(dir, `${id.replaceAll('/', '__')}.png`);

// --- accept ---------------------------------------------------------------------------------------------------------
const ai = args.indexOf('--accept');
if (ai >= 0) {
  const want = args.slice(ai + 1).filter((a) => !a.startsWith('--'));
  const last = existsSync(join(VQA, 'last.json')) ? JSON.parse(readFileSync(join(VQA, 'last.json'), 'utf8')) : [];
  const pick = last.filter((r) => r.file && (want.includes('all') || (want.includes('all-ok') && r.state !== 'blank' && r.l2?.verdict !== 'defect') || want.some((w) => r.id === w || r.id.includes(w))));
  for (const r of pick) { copyFileSync(r.file, idFile(BASE, r.id)); delete hist[r.id]; log(`accepted ${r.id}`); }
  writeFileSync(HIST, JSON.stringify(hist, null, 1));
  log(`${pick.length} baseline(s) promoted (${BASE})`); process.exit(0);
}

const layers = (opt('layers') || '1,2').split(',');
const only = (opt('only') || '').split(',').filter(Boolean);
const timing = {};
const T = async (name, fn) => { const t0 = Date.now(); try { return await fn(); } finally { timing[name] = ((Date.now() - t0) / 1000).toFixed(1); } };
const injectSpec = opt('inject');
const reuse = flag('reuse') || !!injectSpec;

// --- capture --------------------------------------------------------------------------------------------------------
let caps = [];
if (reuse) {
  const last = existsSync(join(VQA, 'last.json')) ? JSON.parse(readFileSync(join(VQA, 'last.json'), 'utf8')) : [];
  caps = last.filter((r) => r.file && existsSync(r.file) && (!only.length || only.some((o) => r.id.includes(o)))).map((r) => ({ id: r.id, file: r.file, kind: r.kind, later: r.later }));
  if (!caps.length) { log('nothing to reuse: run once without --reuse'); process.exit(2); }
} else {
  rmSync(CUR, { recursive: true, force: true }); mkdirSync(CUR, { recursive: true });
  if (!flag('no-portal')) {
    await T('portal render', async () => { const p = renderPortal(log); if (!p.ok) log(`portal render skipped: ${p.why}`); });
    caps.push(...capturePortal(CUR, { only }));
  }
  if (!flag('no-emu')) caps.push(...await T('emulator frames', () => captureEmu(CUR, { only, log })));
}
const skipped = caps.filter((c) => c.skipped);
caps = caps.filter((c) => c.file);

// --- self-review injection ------------------------------------------------------------------------------------------
if (injectSpec) {
  const [kind, part = ''] = injectSpec.split(':');
  if (!KINDS.includes(kind)) { log(`inject kind is one of ${KINDS.join(', ')}`); process.exit(2); }
  const victims = [caps.find((c) => c.kind === 'emu' && c.id.includes(part)), caps.find((c) => c.kind === 'portal' && c.id.includes(part))].filter(Boolean);
  const dir = join(VQA, 'inject'); rmSync(dir, { recursive: true, force: true }); mkdirSync(dir, { recursive: true });
  caps = victims.map((c) => { const f = idFile(dir, `${c.id}@${kind}`); writeFileSync(f, encodePng(inject(kind, decodePng(readFileSync(c.file))))); return { id: c.id, file: f, kind: c.kind, injected: kind }; });
}

// --- layer 1: hashes ------------------------------------------------------------------------------------------------
const results = [];
await T('layer 1 hashes', async () => {
  for (const c of caps) {
    const img = decodePng(readFileSync(c.file));
    const r = { ...c, w: img.w, h: img.h, sha: createHash('sha256').update(img.rgb).digest('hex').slice(0, 16), phash: phash(img) };
    const dom = dominantShare(img);
    const bf = idFile(BASE, c.id);
    if (dom.share >= 0.98) { r.state = 'blank'; r.why = `${(dom.share * 100).toFixed(0)} % of the frame is one colour (#${dom.color})`; }
    else if (!existsSync(bf)) { r.state = 'new'; r.why = 'no baseline yet'; }
    else {
      const bimg = decodePng(readFileSync(bf)), d = diffMetrics(img, bimg), hd = hamming(r.phash, phash(bimg));
      r.score = Math.max(d.cells, d.pixels * 4) + hd / 64;
      const same = createHash('sha256').update(bimg.rgb).digest('hex').slice(0, 16) === r.sha;
      if (same) r.state = 'same';
      // emulator frames are deterministic (any real change counts); portal renders carry small animation noise (a blinking cursor, a fading panel)
      else if (d.sameSize && (r.kind === 'emu' ? d.cells < 0.01 && d.pixels < 0.002 : d.cells < 0.02 && d.pixels < 0.02)) r.state = 'same', r.why = 'within tolerance';
      else { r.state = 'changed'; r.why = `phash distance ${hd}, ${(d.cells * 100).toFixed(1)} % of the 32x32 cells differ, ${(d.pixels * 100).toFixed(1)} % of the pixels`; }
    }
    if (c.later && !c.injected) { // a title screen is animated: two frames 60 apart that are identical mean the game hung
      const same = createHash('sha256').update(decodePng(readFileSync(c.later)).rgb).digest('hex').slice(0, 16) === r.sha;
      if (same) { r.state = 'blank'; r.why = 'frozen: two frames 60 frames apart are identical'; }
    }
    results.push(r);
  }
});

// --- layer 2: the local vision model --------------------------------------------------------------------------------
let model = null, l2Note = '';
const cand = results.filter((r) => flag('l2-all') || r.state !== 'same').sort((a, b) => (b.state === 'blank') - (a.state === 'blank') || (b.score ?? 9) - (a.score ?? 9));
if (layers.includes('2') && cand.length) {
  const { ensureServer, pickModel, judge } = await import('./lib/vision.mjs');
  await T('layer 2 vision', async () => {
    if (!(await ensureServer(log))) { l2Note = 'LM Studio server not reachable: layer 2 skipped'; return; }
    model = await pickModel();
    if (!model) { l2Note = 'no vision model found: layer 2 skipped'; return; }
    for (const r of cand.slice(0, L2_CAP)) {
      const prep = (img) => (r.kind === 'emu' ? scale(img, img.w * 3, img.h * 3, 'nearest') : (Math.max(img.w, img.h) > 900 ? scale(img, Math.round(img.w * 900 / Math.max(img.w, img.h)), Math.round(img.h * 900 / Math.max(img.w, img.h))) : img));
      const bf = idFile(BASE, r.id); // with a baseline the model sees both: measured on 8 frames, healthy ones flagged 4/8 alone vs 1/8 with the reference
      const ref = existsSync(bf) ? encodePng(prep(decodePng(readFileSync(bf)))) : null;
      r.l2 = await judge(model, encodePng(prep(decodePng(readFileSync(r.file)))), `${r.kind === 'emu' ? 'a Game Boy Advance game frame' : 'a portal screen'}: ${r.id}`, ref);
      log(`  L2 ${r.id}: ${r.l2.verdict ?? 'ERROR'} (${r.l2.ms} ms)`);
    }
    for (const r of cand.slice(L2_CAP)) r.l2 = { verdict: 'deferred', summary: `over the cap of ${L2_CAP} images per run` };
  });
}
if (flag('l3')) {
  const items = results.filter((r) => r.l2?.verdict === 'defect' || r.l2?.error).slice(0, L3_CAP);
  try { await judgeCloud(items); } catch (e) { l2Note += ` | layer 3: ${e.message}`; }
}

// --- history, report ------------------------------------------------------------------------------------------------
const flagged = (r) => r.state === 'blank' || r.l2?.verdict === 'defect' || !!r.l2?.error; // a frame the model could not judge is not cleared
if (!injectSpec) {
  for (const r of results) { const h = hist[r.id] ?? { streak: 0 }; h.streak = flagged(r) ? h.streak + 1 : 0; h.last = day; hist[r.id] = h; r.streak = h.streak; }
  writeFileSync(HIST, JSON.stringify(hist, null, 1));
  writeFileSync(join(VQA, 'last.json'), JSON.stringify(results.map(({ id, file, kind, later, state, l2 }) => ({ id, file, kind, later, state, l2 })), null, 1));
}
const count = (s) => results.filter((r) => r.state === s).length;
const defects = results.filter(flagged);
const L = [`# Visual QA report ${day}${injectSpec ? ` (self-review, inject ${injectSpec})` : ''}`, '',
  `Layer 1 (hashes, ${timing['layer 1 hashes']} s): ${results.length} frames: ${count('same')} same, ${count('changed')} changed, ${count('new')} new, ${count('blank')} blank/frozen${skipped.length ? `, ${skipped.length} skipped` : ''}.`,
  `Layer 2 (${model ?? 'not run'}, ${timing['layer 2 vision'] ?? 0} s): ${cand.filter((r) => r.l2?.verdict && r.l2.verdict !== 'deferred').length} judged of ${cand.length} candidates (cap ${L2_CAP}), ${results.filter((r) => r.l2?.verdict === 'defect').length} defect, ${results.filter((r) => r.l2?.error).length} errors, ${results.filter((r) => r.l2?.verdict === 'deferred').length} deferred.${l2Note ? ` ${l2Note}` : ''}`,
  `Layer 3: off${flag('l3') ? ' (flag given, hook not built)' : ''}. Timings: ${Object.entries(timing).map(([k, v]) => `${k} ${v} s`).join(', ')}.`, ''];
const top = [...defects].sort((a, b) => (b.streak ?? 0) - (a.streak ?? 0) || (b.score ?? 0) - (a.score ?? 0)).slice(0, REPORT_IMAGES);
if (!defects.length) L.push('Nothing to look at: no frame was flagged.');
else {
  L.push(`${defects.length} flagged; the ${top.length} to look at first${injectSpec ? '' : ' (repeated = flagged in several runs in a row)'}:`, '');
  for (const r of top) L.push(`- **${r.id}** [${r.state}${r.streak > 1 ? `, repeated x${r.streak}` : ''}]: ${r.why ?? ''}`, `  - model: ${r.l2 ? `${r.l2.verdict}${r.l2.summary ? ` - ${r.l2.summary}` : ''}${(r.l2.defects ?? []).map((d) => ` [${d.kind}: ${d.where}]`).join('')}` : 'not judged'}`, `  - image: ${r.file}`);
  if (defects.length > top.length) L.push('', `Others flagged (not shown): ${defects.filter((r) => !top.includes(r)).map((r) => r.id).join(', ')}`);
}
if (skipped.length) L.push('', 'Skipped:', ...skipped.map((s) => `- ${s.id}: ${s.skipped}`));
const rep = join(VQA, `report-${day}${injectSpec ? '-inject' : ''}.md`);
writeFileSync(rep, L.join('\n') + '\n');
log(L.join('\n')); log(`\nreport: ${rep}`);
process.exit(flag('strict') && defects.length ? 1 : 0);
