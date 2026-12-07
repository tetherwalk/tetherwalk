// SPDX-License-Identifier: GPL-3.0-or-later

// COOP_CHAIN_RULES: the rules a credits-chain stretch plays under. Set before the story case starts
// (right after the pair connects), in every stretch: a rule the savestate's save already carries is left alone, one that differs is
// set on A and answered "yes" on B like the portal's guest would. Values: "rnd" (a randomizer set), "nuzlocke" (the Nuzlocke profile's
// rules, the ids of harness/probes/data/profiles-rr41.json) or a JSON object {"<rule>": value}.
export const RULESETS = {
  rnd: { rnd_seed: 123, rnd_wild: 'scaled', rnd_starters: 'total', rnd_trainers: 'similar', rnd_moves: 'total', rnd_abilities: 'total' },
  nuzlocke: { dupes_clause: true, first_encounter: true, nickname: true, permadeath: true, shiny_clause: true },
};
export const chainRules = () => {
  const v = process.env.COOP_CHAIN_RULES;
  if (!v) return null;
  return RULESETS[v] ?? JSON.parse(v);
};
const lit = (v) => (typeof v === 'string' ? `"${v}"` : String(v));
const read = (e, ks) => e.lua(`local r, out = coop.client:_rules(), {}
  for _, k in ipairs({ ${ks.map((k) => `"${k}"`).join(', ')} }) do out[#out + 1] = k .. "=" .. tostring(r[k]) end
  return table.concat(out, " ")`);

export async function applyChainRules(d, rules, log = console.error) {
  const ks = Object.keys(rules);
  const want = ks.map((k) => `${k}=${rules[k]}`).join(' ');
  const refused = [];
  for (const k of ks) { // Randomizer keys of a hack with its own randomizer need rnd_ours first; a no-op on the others
    const ok = await d.A.lua(`local r = coop.client:set_rule("${k}", ${lit(rules[k])}) return tostring((r))`);
    if (ok !== 'true') refused.push(k);
    for (let i = 0; i < 40; i++) { // the guest answers every request of a locked rule
      const n = Number(await d.B.lua('return tostring(#coop.client.reqs)'));
      if (n === 0) { if (i > 3) break; await d.step(6); continue; }
      await d.B.lua('return tostring((coop.client:answer_request(coop.client.reqs[1].id, true)))');
      await d.step(8);
    }
  }
  await d.step(40);
  const a = await read(d.A, ks), b = await read(d.B, ks);
  const ok = a === want && b === want;
  log(`chain rules: want ${want}\n  A ${a}\n  B ${b}\n  refused [${refused}] ${ok ? 'OK' : 'MISMATCH'}`);
  return { ok, a, b, want, refused };
}
