// SPDX-License-Identifier: GPL-3.0-or-later
// Names a script uses and never declares: `node --check` accepts them and they throw only when that line runs, so a bench scenario nobody
// runs stays broken unseen. A name declared anywhere in the file counts as declared (no scopes: no false alarms, a few misses).
//   node tools/undeclared-names.mjs [file...]     (default: harness, tools, portal and server scripts)
import { readFileSync, readdirSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const PARSER = join(ROOT, 'web/node_modules/rolldown/dist/parse-ast-index.mjs');
const PAGE = ['window', 'document', 'location', 'localStorage', 'sessionStorage', 'getComputedStyle', 'matchMedia', 'requestAnimationFrame', 'innerWidth',
  'innerHeight', 'scrollTo', 'scrollX', 'scrollY', 'NodeFilter', 'HTMLElement', 'Image', 'MutationObserver', 'history', 'self', 'caches', 'visualViewport',
  'PerformanceObserver', 'CSS', 'Node', 'Element', 'frames', 'parent', 'addEventListener', 'XMLHttpRequest']; // code handed to a browser page
const NODE = ['undefined', 'NaN', 'Infinity', 'arguments', 'require', 'module', 'exports', '__dirname', '__filename'];
const KNOWN = new Set([...Object.getOwnPropertyNames(globalThis), ...PAGE, ...NODE]);

export const parserHere = () => existsSync(PARSER);

function pattern(n, add) {
  if (!n) return;
  if (n.type === 'Identifier') add(n.name);
  else if (n.type === 'ObjectPattern') n.properties.forEach((p) => pattern(p.type === 'RestElement' ? p.argument : p.value, add));
  else if (n.type === 'ArrayPattern') n.elements.forEach((e) => pattern(e, add));
  else if (n.type === 'AssignmentPattern') pattern(n.left, add);
  else if (n.type === 'RestElement') pattern(n.argument, add);
}

export async function undeclared(text) {
  const { parseAst } = await import(pathToFileURL(PARSER));
  const declared = new Set(), used = new Map();
  const add = (n) => declared.add(n);
  const walk = (n, parent, key) => {
    if (Array.isArray(n)) { n.forEach((c) => walk(c, parent, key)); return; }
    if (!n || typeof n.type !== 'string') return;
    if (n.type === 'VariableDeclarator') pattern(n.id, add);
    if (/Function/.test(n.type)) { if (n.id) add(n.id.name); (n.params.items ?? n.params).forEach((p) => pattern(p, add)); }
    if (/^Class/.test(n.type) && n.id) add(n.id.name);
    if (n.type === 'CatchClause') pattern(n.param, add);
    if (/^Import.*Specifier$/.test(n.type)) add(n.local.name);
    if (n.type === 'Identifier') {
      const label = /^(Labeled|Break|Continue)Statement$/.test(parent?.type) && key === 'label';
      const name = !parent?.computed && ((parent?.type === 'MemberExpression' && key === 'property')
        || (/^(Property|MethodDefinition|PropertyDefinition)$/.test(parent?.type) && key === 'key'));
      const meta = parent?.type === 'MetaProperty' || /^(Import|Export).*Specifier$/.test(parent?.type ?? '');
      if (!label && !name && !meta && !used.has(n.name)) used.set(n.name, n.start);
    }
    for (const k in n) if (k !== 'type' && n[k] && typeof n[k] === 'object') walk(n[k], n, k);
  };
  walk(parseAst(text), null, '');
  return [...used].filter(([n]) => !declared.has(n) && !KNOWN.has(n)).map(([name, at]) => ({ name, line: text.slice(0, at).split('\n').length }));
}

export function scripts() {
  const out = [];
  for (const d of ['harness', 'harness/lib', 'harness/scenarios', 'tools', 'tools/nightly', 'portal', 'server']) {
    if (existsSync(join(ROOT, d))) for (const f of readdirSync(join(ROOT, d))) if (f.endsWith('.mjs')) out.push(join(d, f));
  }
  return out;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  if (!parserHere()) { console.log('SKIP: web/node_modules is not installed'); process.exit(0); }
  let n = 0;
  for (const f of process.argv.length > 2 ? process.argv.slice(2) : scripts()) {
    for (const u of await undeclared(readFileSync(join(ROOT, f), 'utf8'))) { n++; console.log(`${f}:${u.line} ${u.name}`); }
  }
  console.log(n ? `${n} undeclared name(s)` : 'every name is declared');
  process.exit(n ? 1 : 0);
}
