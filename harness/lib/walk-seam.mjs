// Two players at the edge between two maps where the way is one tile wide: the one inside stands on the only tile the other can
// come in by (Route 9 in front of its tree, whose cutter is outside), and neither can go on. People sort it out at once: the one
// outside steps back, the one inside comes out, the first goes in and the second follows. Pure, so that it can be tested alone.
const AWAY = 3, FOR = 400; // tiles left free around the way in; ticks before it is given up

const off = (t, p) => Math.abs(t.x - p.x) + Math.abs(t.y - p.y);

// The player at `s` has not moved for a while and the next tile of its way, `to`, is on another map with the partner standing on it.
export function askSeam(ctx, k, s, to, mate) {
  if (to.map === s.map || !mate || mate.map !== to.map || mate.x !== to.x || mate.y !== to.y) return false;
  ctx.seam = { who: k, map: s.map, x: s.x, y: s.y, inside: to.map, until: ctx.tick + FOR };
  return true;
}

// What the seam asks of player k: null (nothing), { wait: true } or { goal } (where to walk). Over once the asker is inside.
export function atSeam(ctx, k, s) {
  const q = ctx.seam;
  if (!q) return null;
  if (ctx.tick > q.until || (k === q.who && s.map === q.inside)) { ctx.seam = null; return null; }
  const out = (t) => t.map === q.map && off(t, q) >= AWAY;
  if (k !== q.who) return out(s) ? { wait: true } : { goal: out };
  if (ctx.me[1 - k].pos?.map === q.map && off(ctx.me[1 - k].pos, q) >= AWAY) return null; // the way in is free
  return out(s) ? { wait: true } : { goal: out };
}
