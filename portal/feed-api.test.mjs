// SPDX-License-Identifier: GPL-3.0-or-later

// Feed API v1: the contract file is well formed and the documentation covers it.
// The values themselves are checked against a real feed in portal/project/tests/check_obs.gd.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const here = dirname(fileURLToPath(import.meta.url));
const contract = JSON.parse(readFileSync(join(here, "feed-api-v1.json"), "utf8"));
const doc = readFileSync(join(here, "..", "docs", "feed-api.md"), "utf8");
const TYPES = new Set(["string", "number", "boolean", "array", "object"]);

test("contract file is version 1 and well formed", () => {
  assert.equal(contract.version, 1);
  assert.ok(Object.keys(contract.feed).length > 100);
  for (const [path, type] of [...Object.entries(contract.feed), ...Object.entries(contract.idle)]) {
    assert.ok(TYPES.has(type), `${path}: unknown type ${type}`);
  }
  assert.ok(contract.routes.length >= 8);
  for (const r of contract.routes) {
    assert.match(r.sample, /^\//);
    assert.equal(typeof r.status, "number");
    assert.ok(r.content_type);
  }
});

test("top-level keys and idle keys agree", () => {
  const top = new Set(Object.keys(contract.feed).map((p) => p.split(/[.[]/)[0]));
  for (const k of Object.keys(contract.idle)) assert.ok(top.has(k), `idle key ${k} not in feed`);
  for (const k of ["v", "live", "me", "partner", "links", "graveyard", "deaths", "icons"]) {
    assert.ok(k in contract.idle, `${k} must be in the idle set`);
  }
});

test("every pinned path is documented", () => {
  for (const path of Object.keys(contract.feed)) {
    assert.ok(doc.includes("`" + path + "`"), `docs/feed-api.md lacks \`${path}\``);
  }
});

test("every pinned route is documented", () => {
  for (const r of contract.routes) {
    assert.ok(doc.includes(r.sample), `docs/feed-api.md lacks route ${r.sample}`);
  }
});

test("v1.1 additions are pinned, documented, and the v1 keys stayed", () => {
  assert.match(doc, /## Added in v1\.1/);
  for (const side of ["me", "partner"]) {
    for (const [k, t] of [["types", "array"], ["types[]", "string"], ["type_ids", "array"], ["type_ids[]", "number"], ["nature", "string"], ["nature_id", "number"], ["item_name", "string"]]) {
      assert.equal(contract.feed[`${side}.party[].${k}`], t, `${side}.party[].${k}`);
    }
    assert.equal(contract.feed[`${side}.party[].held_item`], "number");
  }
  assert.ok(doc.includes("formName"), "formName is documented as not sent");
  assert.ok(!Object.keys(contract.feed).some((p) => p.includes("formName")), "formName is not pinned");
});
