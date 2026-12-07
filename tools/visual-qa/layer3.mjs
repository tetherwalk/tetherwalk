// SPDX-License-Identifier: GPL-3.0-or-later

// Layer 3 hook (NOT built, off by default): a cloud model re-judging the few frames layer 2 could not settle. Documented only.
// Contract for whoever wires it: run.mjs calls `judgeCloud(items)` with at most L3_CAP items (frames layer 2 marked "defect" with
// low confidence or answered with an error), only when `--l3` is given; it returns [{id, verdict, summary}] in the layer 2 shape.
// Every call costs money, so the cap is enforced by run.mjs, not here, and the default (no flag) never reaches this file.
export const L3_CAP = 10;
export async function judgeCloud(items) {
  throw new Error(`layer 3 is not built (${items.length} frames asked): see tools/visual-qa/layer3.mjs for the contract`);
}
