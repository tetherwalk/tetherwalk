// SPDX-License-Identifier: GPL-3.0-or-later

// Check collector: each one passes or fails with its evidence (log lines, memory values).
export class Checks {
  constructor(scenario) { this.scenario = scenario; this.items = []; }
  check(label, ok, evidence = '') {
    const it = { label, ok: !!ok, evidence: String(evidence) };
    this.items.push(it);
    console.log(`  ${it.ok ? 'PASS' : 'FAIL'}  ${label}${evidence !== '' ? `  -> ${evidence}` : ''}`);
    return it.ok;
  }
  note(text) { console.log(`  note: ${text}`); this.items.push({ label: text, ok: true, note: true, evidence: '' }); }
  get failed() { return this.items.filter((i) => !i.ok).length; }
}
