// SPDX-License-Identifier: GPL-3.0-or-later

export const unlocked = true;
import { REC, FAMILY, FAMILY_BASE } from '../lib/addr.mjs';
import { runCase, ORDERS, NETS } from '../lib/story-case.mjs';
import { loadGame } from '../../tools/story-lib.mjs';
import { scan } from '../../tools/story-scan.mjs';
import { planRow } from '../../tools/story-pre.mjs';

export const title = 'siblings pages: the start beats show the same pages, from the same slots, in both games (0 ms and 80/30)';

const ROWS = {
  bpee: ['LittlerootTown_EventScript_StepOffTruckMale', 'Route101_EventScript_BirchsBag'],
  bpre: ['PalletTown_ProfessorOaksLab_EventScript_ProfOak'],
};

// Per game: for every beat of the record, the state ("ours"/"orig"), the slot address, the page count of the slot's text and whether
// the slot's last page is exactly sibtext.page(beat, {the partner's name}) (the names come from each game's own `hi` of the partner)
const probeLua = `
  local c = coop.client
  local sib = c.sib
  if not sib then return "nosib" end
  local sibtext = require("lib.sibtext")
  local out = {}
  local nm = c.peer_hi and c.peer_hi.nm
  local b = nm and sibtext.name_ok(nm)
  for i, beat in ipairs(sib.data.beats) do
    local st = sib:state(i) or "bad"
    local at = sibtext.slot_of(sib.data, i)
    local pages, same = 0, false
    if st == "ours" then
      local want = b and sibtext.page(beat.id, { b })
      if want and sibtext.LEAGUE[beat.id] and c:_rules().final_duel then want = want .. sibtext.league_hint(c:_home_town()) end
      local raw = c.env.mem.readRange(at, sib.data.slot)
      local text = raw:match("^[^\\255]*")
      local _, fb = text:gsub("\\251", "")
      pages = fb + 1
      same = want ~= nil and text:sub(-#want) == want
    end
    out[#out + 1] = beat.id .. ":" .. st .. ":" .. string.format("%x", at) .. ":" .. pages .. ":" .. tostring(same)
  end
  return table.concat(out, ",")`;

export default async function (t, states) {
  const labels = process.env.COOP_SIBLINGS_PAGES_STORY_BEATS_ROWS ? process.env.COOP_SIBLINGS_PAGES_STORY_BEATS_ROWS.split(',') : ROWS[FAMILY_BASE];
  if (!labels) { t.note(`no start-beat row for ${REC.id} (${FAMILY_BASE})`); return; }
  const g = loadGame(REC.id);
  const rows = scan(g).rows;
  // as the sweep does (harness/story-sweep.mjs): a frame row's var is held at a value that starts no frame script of its map and var;
  // without the list, Littleroot's step-off (value 1) was held at 2, the value of the female step-off, and the scene ran at the start
  for (const r of rows) if (r.src === 'frame') r.busy = rows.filter((q) => q.src === 'frame' && q.mapKey === r.mapKey && q.var === r.var).map((q) => q.val);
  for (const label of labels) {
    const row = rows.find((r) => r.label === label);
    if (!row) throw new Error(`the row ${label} is not in the scan`);
    for (const netKey of ['0', '80']) {
      if (netKey !== '0' && !NETS[netKey]) continue;
      const seen = {};
      const tag = `${label.split('_').pop()} @${netKey === '0' ? '0 ms' : '80/30'}`;
      const out = await runCase({
        g, row, plan: planRow(g, row), order: ORDERS[0], netKey, states,
        check: async ({ d }) => {
          await d.step(300);
          seen.a = await d.A.lua(probeLua);
          seen.b = await d.B.lua(probeLua);
          return [];
        },
      });
      if (out.status === 'skip') { t.note(`${tag}: the sweep skips the case (${out.code}${out.detail ? `: ${out.detail}` : ''})`); continue; }
      t.check(`${tag}: the sweep case itself passes`, out.status === 'pass', `${out.status} ${out.code} at frame ${out.frames}${out.detail ? ` (${out.detail})` : ''}`);
      if (!seen.a) { t.check(`${tag}: the case reached the check`, false, `${out.status} ${out.code}`); continue; }
      t.check(`${tag}: both games have a siblings module`, seen.a !== 'nosib' && seen.b !== 'nosib', `A ${seen.a} B ${seen.b}`);
      if (seen.a === 'nosib' || seen.b === 'nosib') continue;
      const pa = seen.a.split(',').map((x) => x.split(':')), pb = seen.b.split(',').map((x) => x.split(':'));
      t.check(`${tag}: every beat shows our page in both games`, pa.every((p) => p[1] === 'ours') && pb.every((p) => p[1] === 'ours'), `A ${seen.a} | B ${seen.b}`);
      t.check(`${tag}: the same slot addresses and the same page counts in A and B`,
        pa.length === pb.length && pa.every((p, i) => p[0] === pb[i][0] && p[2] === pb[i][2] && p[3] === pb[i][3]), `A ${seen.a} | B ${seen.b}`);
      t.check(`${tag}: each page is the partner's-name page of its key`, pa.every((p) => p[4] === 'true') && pb.every((p) => p[4] === 'true'), `A ${seen.a} | B ${seen.b}`);
    }
  }
}
