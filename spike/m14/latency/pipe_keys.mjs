// Criterion 13 through reflux serve's pipe: open the 1,050-unit file, then
// 22 edits, each timed from its didChange to its publishDiagnostics.
// Usage: node spike/m14/latency/pipe_keys.mjs REFLUX_EXE spike/m14/editor/big.toml 150
// (REFLUX_EXE built by `v -cc gcc -cflags -O2 -o REFLUX_EXE .`; 150 copies are
// 1,050 units). M14 step 3 kept it for step 17, step 2's harness lost.
import { spawn } from "node:child_process";
import { readFileSync } from "node:fs";

const [exe, bigPath, copiesArg] = process.argv.slice(2);
const big = readFileSync(bigPath, "utf8");
const head = big.split("[feed.feed0]")[0];
const tmpl = "[feed.feed0]" + big.split("[feed.feed0]")[1].split("[feed.feed1]")[0];
const names = ["feed", "mixer", "recycle", "mixed", "cooler", "cold", "drum", "gas", "liquid",
  "split", "back", "on", "pump", "valve", "let down", "second", "flash gas", "product"];
let parts = [head];
for (let k = 0; k < Number(copiesArg); k++) {
  let t = tmpl;
  for (const n of names) t = t.split(`${n}0"`).join(`${n}${k}"`).split(`${n}0]`).join(`${n}${k}]`);
  parts.push(t);
}
const text = parts.join("");

const c = spawn(exe, ["serve"], { cwd: "C:/Users/Ricky/dev/reflux" });
let buf = "";
let waiting = null;
c.stdout.on("data", (d) => {
  buf += d.toString();
  let i;
  while ((i = buf.indexOf("\n")) >= 0) {
    const line = buf.slice(0, i);
    buf = buf.slice(i + 1);
    if (!line.trim()) continue;
    const m = JSON.parse(line);
    if (waiting && waiting.test(m)) { const w = waiting; waiting = null; w.done(m); }
  }
});
c.stderr.on("data", (d) => process.stderr.write(d));
const send = (m) => c.stdin.write(JSON.stringify(m) + "\n");
const until = (test) => new Promise((done) => { waiting = { test, done }; });
const diagnostics = (m) => m.method === "textDocument/publishDiagnostics";

const uri = "file:///C:/Users/Ricky/dev/reflux/testdata/flowsheets/big.toml";
let p = until((m) => m.id === 0);
send({ jsonrpc: "2.0", id: 0, method: "initialize", params: { capabilities: {} } });
await p;
send({ jsonrpc: "2.0", method: "initialized", params: {} });
let t0 = performance.now();
p = until(diagnostics);
send({ jsonrpc: "2.0", method: "textDocument/didOpen", params: { textDocument: { uri, languageId: "toml", version: 1, text } } });
let m = await p;
console.log(`${Number(copiesArg) * 7} units: open to diagnostics ${(performance.now() - t0).toFixed(1)} ms (${m.params.diagnostics.length})`);

// Edits as step 2 made them: a unit's setting, a feed's T, a typo and its mend.
const edits = [];
for (let k = 0; k < 22; k++) {
  const kind = k % 4;
  let e = text;
  if (kind === 0) e = text.replace('outlet_T = "', `outlet_T = "${k % 9}`);
  else if (kind === 1) e = text.replace(/T = "(\d+)/, (s, d) => `T = "${Number(d) + k}`);
  else if (kind === 2) e = text.replace('type = "', 'type = "x');
  edits.push(e);
}
const times = [];
for (let k = 0; k < edits.length; k++) {
  t0 = performance.now();
  p = until(diagnostics);
  send({ jsonrpc: "2.0", method: "textDocument/didChange", params: { textDocument: { uri, version: k + 2 }, contentChanges: [{ text: edits[k] }] } });
  m = await p;
  const ms = performance.now() - t0;
  times.push(ms);
  console.log(`edit ${k} (${["setting", "feed T", "typo", "mend"][k % 4]}): ${ms.toFixed(1)} ms, ${m.params.diagnostics.length} diagnostics`);
}
times.sort((a, b) => a - b);
console.log(`median ${times[Math.floor(times.length / 2)].toFixed(1)} ms, worst ${times.at(-1).toFixed(1)} ms of ${times.length}`);
send({ jsonrpc: "2.0", id: 9, method: "shutdown" });
send({ jsonrpc: "2.0", method: "exit" });
c.stdin.end();
