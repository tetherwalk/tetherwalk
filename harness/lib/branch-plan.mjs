// SPDX-License-Identifier: GPL-3.0-or-later

// Which ways to play next, from the coverage record. Pure.
// A record line: { point, kind, way, game, commit, result, seconds, cause? } (cause, on a FAIL: 'mod' or 'robot').
// Points of one kind of script share their ways, spread over them, pairs (kind, way) never tried first, then the least tried.
// A `full` point (its script is unique, or it opens the road) gets all of its ways. A way that showed a fault of the mod is
// not played again while the line is in the record; a FAIL of the robot's counts as not tried.
const counted = (r) => !(r.result === 'FAIL' && r.cause !== 'mod');

export function plan(points, record, game = 'bpre') {
  const lines = record.filter((r) => r.game === game && counted(r));
  const tried = new Map(), faulty = new Set(), done = new Set(), byPoint = new Map(), where = new Map();
  const note = (kind, way, point) => {
    const k = `${kind}|${way}`;
    tried.set(k, (tried.get(k) ?? 0) + 1);
    byPoint.set(point, (byPoint.get(point) ?? 0) + 1);
    if (!where.has(k)) where.set(k, point);
  };
  for (const r of lines) {
    done.add(`${r.point}|${r.way}`);
    note(r.kind, r.way, r.point);
    if (r.result === 'FAIL') faulty.add(`${r.kind}|${r.way}`);
  }
  const chosen = [];
  const take = (p, n) => { chosen.push({ point: p.id, n }); done.add(`${p.id}|${p.ways[n].name}`); note(p.kind, p.ways[n].name, p.id); };
  const open = (p, n) => !done.has(`${p.id}|${p.ways[n].name}`) && !faulty.has(`${p.kind}|${p.ways[n].name}`);
  for (const p of points.filter((x) => x.full)) p.ways.forEach((w, n) => { if (open(p, n)) take(p, n); });
  const rest = points.filter((x) => !x.full);
  for (const kind of new Set(rest.map((p) => p.kind))) {
    const same = rest.filter((p) => p.kind === kind);
    const names = [...new Set(same.flatMap((p) => p.ways.map((w) => w.name)))];
    const least = (p) => byPoint.get(p.id) ?? 0;
    for (const name of names) {
      if (tried.has(`${kind}|${name}`)) continue;
      const [p] = same.filter((x) => x.ways.some((w, n) => w.name === name && open(x, n))).sort((a, b) => least(a) - least(b));
      if (p) take(p, p.ways.findIndex((w) => w.name === name));
    }
    // a point nothing has visited still gets one way, the one its kind has tried least
    for (const p of same.filter((x) => !least(x))) {
      const [n] = p.ways.map((w, i) => i).filter((i) => open(p, i)).sort((a, b) => (tried.get(`${kind}|${p.ways[a].name}`) ?? 0) - (tried.get(`${kind}|${p.ways[b].name}`) ?? 0));
      if (n !== undefined) take(p, n);
    }
  }
  chosen.sort((a, b) => points.findIndex((p) => p.id === a.point) - points.findIndex((p) => p.id === b.point) || a.n - b.n);
  const covered = [];
  for (const p of points) {
    for (const [n, w] of p.ways.entries()) {
      if (done.has(`${p.id}|${w.name}`)) continue;
      const k = `${p.kind}|${w.name}`;
      covered.push({ point: p.id, n, way: w.name, by: where.get(k), fault: faulty.has(k) });
    }
  }
  return { chosen, covered };
}
