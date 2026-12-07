// SPDX-License-Identifier: GPL-3.0-or-later

// Deliberate breakage for the self-review: pure PNG manipulation of one captured frame, so the pipeline can be shown to catch it.
import { scale } from './lib/png.mjs';

export const KINDS = ['black', 'white', 'shift', 'ghost', 'invert', 'cutbox'];
export function inject(kind, img) {
  const { w, h } = img, rgb = Buffer.from(img.rgb);
  const px = (x, y) => (y * w + x) * 3;
  if (kind === 'black') rgb.fill(0);
  else if (kind === 'white') rgb.fill(255);
  else if (kind === 'invert') for (let i = 0; i < rgb.length; i++) rgb[i] = 255 - rgb[i];
  else if (kind === 'shift') { // the whole content pushed 35 % off the right edge (a panel off-screen)
    const dx = Math.floor(w * 0.35), src = Buffer.from(rgb); rgb.fill(0);
    for (let y = 0; y < h; y++) src.copy(rgb, px(dx, y), px(0, y), px(w - dx, y));
  } else if (kind === 'ghost') { // the picture drawn again over itself, half a block lower and wider: texts on top of texts
    const ov = scale(img, Math.floor(w * 0.8), Math.floor(h * 0.8)), ox = Math.floor(w * 0.1), oy = Math.floor(h * 0.1);
    for (let y = 0; y < ov.h; y++) for (let x = 0; x < ov.w; x++) for (let c = 0; c < 3; c++) rgb[px(ox + x, oy + y) + c] = (rgb[px(ox + x, oy + y) + c] + ov.rgb[(y * ov.w + x) * 3 + c]) >> 1;
  } else if (kind === 'cutbox') { // a block where a sprite or a label should be, over the middle of the picture
    const bx = Math.floor(w * 0.3), by = Math.floor(h * 0.3), bw = Math.floor(w * 0.4), bh = Math.floor(h * 0.4);
    for (let y = by; y < by + bh; y++) for (let x = bx; x < bx + bw; x++) { const o = px(x, y); rgb[o] = 255; rgb[o + 1] = 0; rgb[o + 2] = 255; }
  } else throw new Error(`unknown inject kind ${kind}`);
  return { w, h, rgb };
}
