// Writes test/fixtures/sheets.json: `reflux/flowsheet`'s answer for every
// flowsheet in testdata/flowsheets, from the sidecar (`pnpm sidecar` first),
// for the layout and router tests (M14 step 13, criterion 6). Usage:
//   node tools/sheets.mjs
import { spawn } from 'node:child_process';
import { readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { createInterface } from 'node:readline';
import { pathToFileURL } from 'node:url';
import { serviceExe } from './bridge.ts';

const ui = resolve(import.meta.dirname, '..');
const dir = join(ui, '..', 'testdata', 'flowsheets');
const names = readdirSync(dir)
  .filter((f) => f.endsWith('.toml'))
  .sort();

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

await request('initialize', { capabilities: {} });
const out = {};
for (const name of names) {
  const path = join(dir, name);
  const uri = pathToFileURL(path).href;
  send({
    jsonrpc: '2.0',
    method: 'textDocument/didOpen',
    params: { textDocument: { uri, version: 1, text: readFileSync(path, 'utf8') } },
  });
  const r = await request('reflux/flowsheet', { textDocument: { uri } });
  if (!r?.units) throw new Error(`${name} doesn't load: ${r?.why ?? 'no answer'}`);
  out[name] = r;
}
child.stdin.end();
writeFileSync(join(ui, 'test', 'fixtures', 'sheets.json'), JSON.stringify(out, null, 1) + '\n');
console.log(`${names.length} flowsheets`);
