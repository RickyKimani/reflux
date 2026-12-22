// Writes test/fixtures/NAME.json: a flowsheet's text, its outline and its
// diagnostics as `reflux serve` gives them, for the tree's and F8's tests
// (which never start the service). Usage, from ui/:
//   node tools/outline.mjs NAME FILE [EDIT_FROM EDIT_TO]
// where the optional pair replaces one string in the text first, to plant a
// problem. Regenerate after the service's outline changes.
import { spawn, execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';

const [name, file, from, to] = process.argv.slice(2);
const host = execFileSync('rustc', ['-vV'], { encoding: 'utf8' })
  .split('\n')
  .find((l) => l.startsWith('host:'))
  .slice(5)
  .trim();
const exe =
  process.env.REFLUX_SERVE_EXE ??
  join('src-tauri', 'binaries', `reflux-${host}${process.platform === 'win32' ? '.exe' : ''}`);
let text = readFileSync(file, 'utf8').replace(/\r\n/g, '\n');
if (from !== undefined) {
  if (!text.includes(from)) throw new Error(`no ${from} in ${file}`);
  text = text.replace(from, to ?? '');
}
const p = spawn(exe, ['serve']);
let buf = '';
const waiting = new Map();
let diagnostics;
p.stdout.setEncoding('utf8');
p.stdout.on('data', (d) => {
  buf += d;
  for (let i = buf.indexOf('\n'); i >= 0; i = buf.indexOf('\n')) {
    const m = JSON.parse(buf.slice(0, i));
    buf = buf.slice(i + 1);
    if (m.id !== undefined && waiting.has(m.id)) waiting.get(m.id)(m);
    else if (m.method === 'textDocument/publishDiagnostics') diagnostics = m.params.diagnostics;
  }
});
let n = 0;
const req = (method, params) =>
  new Promise((r) => {
    const id = ++n;
    waiting.set(id, r);
    p.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, method, params }) + '\n');
  });
const note = (method, params) => p.stdin.write(JSON.stringify({ jsonrpc: '2.0', method, params }) + '\n');
const uri = 'file:///' + resolve(file).replace(/\\/g, '/').replace(/^\//, '');
await req('initialize', { capabilities: { general: { positionEncodings: ['utf-16'] } } });
note('initialized', {});
note('textDocument/didOpen', { textDocument: { uri, languageId: 'toml', version: 1, text } });
const outline = (await req('textDocument/documentSymbol', { textDocument: { uri } })).result;
await req('shutdown', null);
note('exit', null);
writeFileSync(
  join('test', 'fixtures', `${name}.json`),
  JSON.stringify({ file: file.replace(/\\/g, '/'), text, outline, diagnostics }, null, 1) + '\n',
);
console.log(name, outline.length, 'sections,', diagnostics.length, 'diagnostics');
