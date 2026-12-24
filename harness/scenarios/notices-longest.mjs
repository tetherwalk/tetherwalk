// SPDX-License-Identifier: GPL-3.0-or-later

// notices-longest: the two longest notices of each language (lua/data/text/*.lua) in the game's own box (coop.textbox on).
// Pass = every word of the notice is in the box's pages, in order (nothing cut), every line fits the box by the ROM's own glyph
// widths, a page holds at most two lines, A closes it and the player is in free control again. Frames of each page of the longest
// French and German ones go to .local/<...>/notice-shots/ (never committed).
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { Duo } from '../lib/duo.mjs';
import { KEY, LOCAL } from '../lib/emu.mjs';
import { A } from '../lib/game.mjs';
import { REC } from '../lib/addr.mjs';

export const unlocked = true;
// measured on Emerald and FireRed; a hack's charset and box are its own
export const skip = () => (REC.id.startsWith('bp') ? undefined : 'the box texts are measured on the official games only');
export const title = 'the longest notices of each language in the game\'s own box: whole, inside the box, controls back';

// the tables are read from the source tree: a client's folder holds only its ROM's language
const TEXT = fileURLToPath(new URL('../../lua/data/text/', import.meta.url));
const table = (lang) => `dofile([==[${TEXT}${lang}.lua]==])`;

const free = async (e) => (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;

// the two longest of a language: "key|key"
const LONGEST = (lang) => `local a = {} for k, v in pairs(${table(lang)}) do a[#a + 1] = { k, #v } end
  table.sort(a, function(x, y) if x[2] == y[2] then return x[1] < y[1] end return x[2] > y[2] end) return a[1][1] .. "|" .. a[2][1]`;
// what the box holds against the whole text: "whole|widest line|lines of the fullest page|pages|biggest step"
const MEASURE = `local gb = require("lib.gamebox") local c = coop.client local e = c.gbox.showing
  if not e or not e.steps then return "-" end
  local width = c.gbox:_width()
  local function words(s) local w = {} for x in s:gmatch("[^%z\\250\\251\\254]+") do w[#w + 1] = x end return table.concat(w, " ") end
  local got, widest, most, pages, big = {}, 0, 0, 0, 0
  for _, st in ipairs(e.steps) do
    got[#got + 1], big = words(st), math.max(big, #st)
    for page in (st .. "\\251"):gmatch("([^\\251]*)\\251") do
      pages = pages + 1
      local n = 0
      for line in (page .. "\\254"):gmatch("([^\\254]*)\\254") do
        n = n + 1
        local px = 0 for i = 1, #line do px = px + width(line:byte(i)) end
        widest = math.max(widest, px)
      end
      most = math.max(most, n)
    end
  end
  return table.concat({ tostring(table.concat(got, " ") == words(gb.encode(e.text))), widest, most, pages, big }, "|")`;

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const shots = join(LOCAL, 'notice-shots');
  try {
    await d.connect();
    await d.step(600);
    await d.A.lua('coop.textbox(true)');
    for (const lang of ['de', 'fr', 'es', 'it', 'en']) {
      for (const [k, key] of (await d.A.lua(LONGEST(lang))).split('|').entries()) {
        const tag = `${lang} ${key}`;
        t.check(`${tag}: free before`, (await d.until(() => free(d.A), { max: 600 })) >= 0);
        await d.A.lua(`local s = ${table(lang)}["${key}"]:gsub("%%s", "Player 2"):gsub("%%d", "12")
          coop.client:notify(s) return "ok"`);
        const open = await d.until(async () => (await d.A.lua(MEASURE)) !== '-', { max: 300 });
        const m = open >= 0 ? await d.A.lua(MEASURE) : '-';
        const [whole, widest, lines, pages, big] = m.split('|');
        t.check(`${tag}: in the box, whole, every line inside 208 px, two lines a page`, whole === 'true' && Number(widest) <= 208 && Number(lines) <= 2,
          `whole ${whole}, widest ${widest} px, ${lines} lines, ${pages} pages, biggest step ${big} bytes`);
        const shoot = k === 0 && (lang === 'fr' || lang === 'de') && open >= 0;
        let presses = 0;
        for (; presses < 14 && (await d.A.lua('return tostring(coop.client.gbox.showing)')) !== 'nil'; presses++) {
          await d.step(shoot || presses === 0 ? 400 : 200);
          if (shoot) await d.A.shot(join(shots, `${REC.id}-${lang}-${presses}.png`));
          await d.A.press(KEY.A, 4, 10);
        }
        await d.step(30);
        t.check(`${tag}: A closes it and the controls come back`, open >= 0 && presses < 14 && (await free(d.A)), `${presses} presses`);
      }
    }
  } finally { await d.close(); }
}
