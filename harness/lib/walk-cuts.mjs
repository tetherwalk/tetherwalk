// SPDX-License-Identifier: GPL-3.0-or-later

// WALK_CUTS=<seconds>: the walk with a bad line. About every so many seconds of game time, at any moment (a battle, a menu, a scene, a door),
// one of the two loses the connection: half of the times for an instant, the other half for 5 to 40 seconds with every retry refused.
export function lineCuts(seed, mean = Number(process.env.WALK_CUTS ?? 0)) {
  let r = (seed * 2654435761 + 97) >>> 0, clock = 0, next = 0, up = null;
  const random = () => { r = (r + 0x6D2B79F5) >>> 0; let t = Math.imul(r ^ (r >>> 15), 1 | r); t ^= t + Math.imul(t ^ (t >>> 7), 61 | t); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
  let gaps = 0; // every third gap is a long one: a battle cut starts again, and an early one lasts longer than any short gap
  const wait = () => clock + Math.round(mean * 60 * (0.3 + 1.4 * random()) + (++gaps % 3 ? 0 : mean * 60 * 3));
  if (mean) next = wait();
  // after each step of the walk: `frames` have gone by
  return (d, frames, say = console.log) => {
    if (!mean) return;
    clock += frames;
    if (up && clock >= up.at) { d.net.up(up.e); say(`CUT over: ${up.e.name}'s line is back`); up = null; next = wait(); }
    if (up || clock < next) return;
    const e = random() < 0.5 ? d.A : d.B;
    if (random() < 0.5) { d.net.cut(e); say(`CUT: ${e.name} for an instant`); next = wait(); return; }
    const s = 5 + Math.floor(random() * 36);
    d.net.down(e); up = { e, at: clock + s * 60 }; say(`CUT: ${e.name} for ${s} s`);
  };
}
