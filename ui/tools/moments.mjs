// Writes test/fixtures/moments.json: what the service answers for a run
// through time, for what sets each flow in one, and for three
// reconciliations, for the tests of what's shown of them (M13 step 17). From
// the sidecar (`pnpm sidecar` first), or REFLUX_SERVE_EXE. Usage:
//   node tools/moments.mjs
import { spawn } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { basename, join, resolve } from 'node:path';
import { createInterface } from 'node:readline';
import { pathToFileURL } from 'node:url';
import { serviceExe } from './bridge.ts';

const ui = resolve(import.meta.dirname, '..');
const data = join(ui, '..', 'testdata');

const child = spawn(serviceExe(), ['serve'], { stdio: ['pipe', 'pipe', 'inherit'] });
const waiting = new Map();
createInterface({ input: child.stdout }).on('line', (line) => {
  const m = JSON.parse(line);
  if (m.id !== undefined && waiting.has(m.id)) {
    waiting.get(m.id)(m);
    waiting.delete(m.id);
  }
});
let next = 1;
const send = (m) => child.stdin.write(JSON.stringify(m) + '\n');
const request = (method, params) =>
  new Promise((ok, fail) => {
    const id = next++;
    waiting.set(id, (m) => (m.error ? fail(new Error(`${method}: ${m.error.message}`)) : ok(m.result)));
    send({ jsonrpc: '2.0', id, method, params });
  });

await request('initialize', { capabilities: {}, initializationOptions: { units: 'engineering' } });
let n = 0;
const open = (path, change = (t) => t) => {
  const uri = pathToFileURL(path.replace('.toml', `${n++ || ''}.toml`)).href;
  send({
    jsonrpc: '2.0',
    method: 'textDocument/didOpen',
    params: { textDocument: { uri, version: 1, text: change(readFileSync(path, 'utf8')) } },
  });
  return { textDocument: { uri } };
};
// The folder it was made in is nobody's business.
const only = ({ report, tables }) => ({ report: { ...report, file: basename(report.file) }, tables });

const separator = join(data, 'm13_dynamic', 'separator.toml');
const drum = open(separator, (t) => t.replaceAll('every = "1 min"', 'every = "5 min"'));
const bare = open(separator, (t) =>
  t.replaceAll(/^record = .*$/gm, '').replaceAll('every = "1 min"', 'every = "10 min"'),
);
const shut = open(separator, (t) =>
  t
    .replace(/\[controller\.pressure\][^[]*\[[^\]]*\][^[]*/, '')
    .replace(/.*controller\.pressure.*\n/, '')
    .replace('opening = 0.4\n', ''),
);
const plant = open(join(data, 'm13_reconcile', 'plant.toml'));
const out = {
  sheet: await request('reflux/flowsheet', drum),
  step: only(await request('reflux/dynamic', { ...drum, name: 'step' })),
  bare: only(await request('reflux/dynamic', { ...bare, name: 'step' })),
  flows: await request('reflux/flows', drum),
  shut: { flows: await request('reflux/flows', shut), sheet: await request('reflux/flowsheet', shut) },
};
for (const name of ['monday', 'tuesday', 'wednesday'])
  out[name] = only(await request('reflux/reconcile', { ...plant, name }));
child.stdin.end();
const text = JSON.stringify(out, null, 1).replace(/\[[^[\]{}]*\]/g, (a) => a.replace(/\s+/g, ' '));
writeFileSync(join(ui, 'test', 'fixtures', 'moments.json'), text + '\n');
console.log(`${Object.keys(out).length} answers`);
