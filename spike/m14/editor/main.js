// M14 step 0's editor spike: Monaco with a semantic-token provider and
// markers on a 105-unit flowsheet (and a ten-times one), timing what a
// keystroke costs on Monaco's side. The tokens stand in for the service's:
// a cheap scan here, since the scanner's own time is spans.v's.
import * as monaco from "monaco-editor";
import editorWorker from "monaco-editor/editor/editor.worker?worker";
import big from "./big.toml?raw";

self.MonacoEnvironment = { getWorker: () => new editorWorker() };

const legend = {
  tokenTypes: ["keyword", "type", "property", "string", "number", "variable", "namespace"],
  tokenModifiers: [],
};
const T = Object.fromEntries(legend.tokenTypes.map((t, i) => [t, i]));

// tokens: table headers, keys, numbers, strings; inside a string, `in` as a
// keyword, a [unit] or a unit after a number as a type, dotted names as variables
function tokens(text) {
  const out = [];
  const lines = text.split("\n");
  for (let ln = 0; ln < lines.length; ln++) {
    const s = lines[ln];
    let m;
    if ((m = /^\s*\[\[?([^\]]+)\]\]?/.exec(s))) { out.push([ln, s.indexOf(m[1]), m[1].length, T.namespace]); continue; }
    if ((m = /^\s*([A-Za-z0-9_\-]+)\s*=/.exec(s))) out.push([ln, s.indexOf(m[1]), m[1].length, T.property]);
    const re = /"([^"]*)"|(-?\d[\d.eE+\-]*)/g;
    while ((m = re.exec(s))) {
      if (m[2] !== undefined) { out.push([ln, m.index, m[2].length, T.number]); continue; }
      const body = m[1], base = m.index + 1;
      const inner = /\b(in)\b(?![^\[]*\])|\[([^\]]+)\]|(\d[\d.eE+\-]*)\s+([A-Za-z%/°]+)|([A-Za-z_]\w*(?:\.\w+)+)/g;
      let k, any = false;
      while ((k = inner.exec(body))) {
        any = true;
        if (k[1]) out.push([ln, base + k.index, 2, T.keyword]);
        else if (k[2]) out.push([ln, base + k.index, k[0].length, T.type]);
        else if (k[3]) {
          out.push([ln, base + k.index, k[3].length, T.number]);
          out.push([ln, base + k.index + k[0].length - k[4].length, k[4].length, T.type]);
        } else out.push([ln, base + k.index, k[5].length, T.variable]);
      }
      if (!any) out.push([ln, m.index, m[0].length, T.string]);
    }
  }
  out.sort((a, b) => a[0] - b[0] || a[1] - b[1]);
  const data = new Uint32Array(out.length * 5);
  let pl = 0, pc = 0;
  out.forEach(([l, c, n, t], i) => {
    data.set([l - pl, l === pl ? c - pc : c, n, t, 0], i * 5);
    pl = l; pc = c;
  });
  return data;
}

monaco.languages.register({ id: "reflux-toml" });
monaco.languages.setMonarchTokensProvider("reflux-toml", {
  tokenizer: { root: [[/#.*$/, "comment"], [/"[^"]*"/, "string"], [/\[[^\]]*\]/, "namespace"]] },
});

let calls = [];
let lastEdit = 0;
monaco.languages.registerDocumentSemanticTokensProvider("reflux-toml", {
  getLegend: () => legend,
  provideDocumentSemanticTokens(model) {
    const t = performance.now();
    const data = tokens(model.getValue());
    calls.push({ sinceEdit: t - lastEdit, compute: performance.now() - t, tokens: data.length / 5 });
    return { data };
  },
  releaseDocumentSemanticTokens() {},
});

monaco.editor.defineTheme("reflux", {
  base: "vs", inherit: true, rules: [
    { token: "keyword", foreground: "7a3e9d", fontStyle: "bold" },
    { token: "type", foreground: "0b6e4f" },
    { token: "property", foreground: "1f4e79" },
    { token: "variable", foreground: "8a4b08" },
    { token: "namespace", foreground: "000000", fontStyle: "bold" },
  ], colors: {}, semanticHighlighting: true,
});

const el = document.getElementById("ed");
const editor = monaco.editor.create(el, {
  value: big, language: "reflux-toml", theme: "reflux",
  "semanticHighlighting.enabled": true, fontSize: 13, minimap: { enabled: false },
});
const model = editor.getModel();
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const frame = () => new Promise((r) => requestAnimationFrame(() => r(performance.now())));
const pct = (a, p) => [...a].sort((x, y) => x - y)[Math.floor(p * (a.length - 1))];

async function typing(label) {
  await sleep(1500);
  calls = [];
  const markerMs = [], keyMs = [];
  // type 40 characters at 80 ms each at the end of line 30, then pause
  for (let k = 0; k < 40; k++) {
    lastEdit = performance.now();
    const pos = { lineNumber: 30, column: model.getLineMaxColumn(30) };
    editor.executeEdits("spike", [{ range: new monaco.Range(pos.lineNumber, pos.column, pos.lineNumber, pos.column), text: "x" }]);
    keyMs.push((await frame()) - lastEdit);
    // diagnostics as the service would send them: 50 markers
    const t = performance.now();
    monaco.editor.setModelMarkers(model, "reflux", Array.from({ length: 50 }, (_, i) => ({
      startLineNumber: 1 + i * 7, startColumn: 1, endLineNumber: 1 + i * 7, endColumn: 6,
      message: "spike", severity: monaco.MarkerSeverity.Error })));
    await frame();
    markerMs.push(performance.now() - t);
    await sleep(80);
  }
  await sleep(1500);
  return {
    label, chars: model.getValueLength(), lines: model.getLineCount(),
    keystroke_to_frame_ms: { median: pct(keyMs, 0.5), max: Math.max(...keyMs) },
    markers_50_to_frame_ms: { median: pct(markerMs, 0.5), max: Math.max(...markerMs) },
    provider_calls: calls.length,
    provider_since_edit_ms: calls.length ? { median: pct(calls.map((c) => c.sinceEdit), 0.5), max: Math.max(...calls.map((c) => c.sinceEdit)) } : null,
    provider_compute_ms: calls.length ? Math.max(...calls.map((c) => c.compute)) : null,
    tokens: calls.length ? calls[calls.length - 1].tokens : null,
  };
}

(async () => {
  const results = [];
  results.push(await typing("105 units"));
  model.setValue(big.repeat(10));
  results.push(await typing("1,050 units"));
  model.setValue(big);
  document.getElementById("out").textContent = "RESULTS " + JSON.stringify(results);
})();
