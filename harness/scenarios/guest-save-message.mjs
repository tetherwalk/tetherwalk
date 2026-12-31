// SPDX-License-Identifier: GPL-3.0-or-later

// guest-save-message: the game's own START > SAVE in the GUEST's game ends with the game's success message ("<player> saved the
// game."), never with the save error, whichever player saves. It samples gStringVar4 (the text the game prints) while the save runs.
// Invented memory setup (it does not exist in the game): as in pair-trade.
import { tradeDuo, SHINY, ZIG, FILLER } from './pair-trade.mjs';
import { saveFromMenu, synced } from './joint-save.mjs';
import { sym } from '../lib/addr.mjs';
import { msgAny, msgRe } from '../lib/msg.mjs';

export const title = 'joint save: the guest\'s START > SAVE ends with the game\'s "saved" message, not its save error';
export const unlocked = true;

const STRVAR4 = sym('gStringVar4');
// Gen 3 characters, enough to read the save messages (an unknown one shows as '~')
const dec = (b) => {
  let s = '';
  for (const c of b) {
    if (c === 0xFF) break;
    s += c >= 0xBB && c <= 0xD4 ? String.fromCharCode(65 + c - 0xBB) : c >= 0xD5 && c <= 0xEE ? String.fromCharCode(97 + c - 0xD5)
      : c >= 0xA1 && c <= 0xAA ? String(c - 0xA1) : c === 0 ? ' ' : c === 0xAD ? '.' : c === 0xAB ? '!' : c === 0xAC ? '?'
      : c === 0xFE || c === 0xFA || c === 0xFB ? ' ' : c === 0xB4 ? "'" : '~';
  }
  return s;
};

// The game's two messages in the ROM's language, as `dec` reads them (an accented letter is a '~')
const asRead = (re) => new RegExp(re.source.replace(/[^\x00-\x7f]/g, '~'), 'i');
const SAVED = asRead(msgRe('save.saved')), NOT_SAVED = asRead(msgAny(['save.error'], ['error', 'erreur', 'fehler', 'problem']));

// Runs `save` while sampling the text the game prints; returns the distinct texts seen, in order
async function watched(d, e, save) {
  const seen = [];
  const step = d.step.bind(d);
  d.step = async (n) => {
    await step(n);
    const s = dec(await e.rr(STRVAR4, 64)).replace(/\s+/g, ' ').trim();
    if (s && seen[seen.length - 1] !== s) seen.push(s);
  };
  try { const r = await save(); return { r, seen }; } finally { d.step = step; }
}

export default async function (t, states) {
  const d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)]);
  try {
    const ok = await d.until(() => synced(d), { max: 900 });
    t.check('both games together', ok >= 0, `${ok} frames`);
    for (const [k, e] of (process.env.GSM_ORDER === "B" ? [[2, d.B], [1, d.A]] : [[1, d.A], [2, d.B]])) {
      const { r, seen } = await watched(d, e, () => saveFromMenu(d, e));
      const joined = seen.join(' | ');
      t.note(`${e.name} saves: ${JSON.stringify(r)}; texts: ${joined}`);
      t.check(`(${k}) ${e.name}'s START > SAVE shows "saved" and no save error`,
        r.asked && r.frames >= 0 && SAVED.test(joined) && !NOT_SAVED.test(joined), joined);
    }
  } finally { await d.close(); }
}
