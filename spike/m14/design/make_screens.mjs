// M14 step 0, after the owner's review of 2026-12-15: the reworked main
// window and the basis editors (components, models, reactions), static,
// every number reflux's own: the golden reports, the component files, the
// parameter files, and `reflux kinetics check` and `explain` on the
// reformer (kinetics.json, from their output).
//
//   node make_screens.mjs   ->  main_window.html (and _dark), components.html,
//                               models.html, reactions.html
import fs from "node:fs";

const ref = JSON.parse(fs.readFileSync("../../../testdata/flowsheets/golden/reference.json", "utf8"));
const S = Object.fromEntries(ref.streams.map((s) => [s.name, s]));
const compounds = JSON.parse(fs.readFileSync("compounds.json", "utf8"));

// ---------- numbers
function num(x, sig = 5) {
  if (x === null || x === undefined || Number.isNaN(x)) return "—";
  if (x === 0) return "0";
  const a = Math.abs(x);
  if (a >= 1e-3 && a < 1e6) {
    const d = Math.max(0, sig - 1 - Math.floor(Math.log10(a)));
    return x.toFixed(d).replace("-", "−");
  }
  const e = Math.floor(Math.log10(a));
  return `${(x / 10 ** e).toFixed(sig - 1).replace("-", "−")}×10<sup>${String(e).replace("-", "−")}</sup>`;
}
const frac = (x) => x.toFixed(4);
const sub = (f) => f.replace(/(\d+)/g, "<sub>$1</sub>");
const pretty = (n) => n.replace(/^(N|Sec|Tert|Iso)-/, (m) => m.toLowerCase()).replace(/^([A-Z])(?=[a-z])/, (m) => m.toLowerCase());

// ---------- icons (16 px, 1.25 strokes)
const icon = (d) => `<svg class="i" viewBox="0 0 16 16" aria-hidden="true">${d}</svg>`;
const I = {
  open: icon('<path d="M1.5 4.5v8h11l2-6h-11l-2 6M1.5 4.5v-2h4l1 1.5h6v2.5"/>'),
  save: icon('<path d="M2.5 2.5h9l2 2v9h-11z M5 2.5v3.5h5v-3.5 M5 13.5v-4h6v4"/>'),
  undo: icon('<path d="M5.5 3.5l-3 3 3 3 M2.5 6.5h7a4 4 0 0 1 0 8h-3"/>'),
  redo: icon('<path d="M10.5 3.5l3 3-3 3 M13.5 6.5h-7a4 4 0 0 0 0 8h3"/>'),
  solve: icon('<path d="M4.5 2.5v11l9-5.5z" class="f"/>'),
  stop: icon('<path d="M3.5 3.5h9v9h-9z"/>'),
  auto: icon('<path d="M13 8a5 5 0 1 1-1.5-3.5 M13 2.5v3h-3"/>'),
  grid: icon('<path d="M1.5 5.5h13 M1.5 10.5h13 M5.5 1.5v13 M10.5 1.5v13 M1.5 1.5h13v13h-13z"/>'),
  snap: icon('<path d="M1.5 1.5h13v13h-13z" stroke-dasharray="1 2"/><path d="M5.5 5.5h5v5h-5z"/>'),
  alL: icon('<path d="M2.5 1.5v13 M4.5 4.5h8v2.5h-8z M4.5 9h5v2.5h-5z"/>'),
  alC: icon('<path d="M8 1.5v13 M3.5 4.5h9v2.5h-9z M5 9h6v2.5h-6z"/>'),
  alR: icon('<path d="M13.5 1.5v13 M3.5 4.5h8v2.5h-8z M6.5 9h5v2.5h-5z"/>'),
  alT: icon('<path d="M1.5 2.5h13 M4.5 4.5v8h2.5v-8z M9 4.5v5h2.5v-5z"/>'),
  alM: icon('<path d="M1.5 8h13 M4.5 3.5v9h2.5v-9z M9 5v6h2.5v-6z"/>'),
  alB: icon('<path d="M1.5 13.5h13 M4.5 3.5v8h2.5v-8z M9 6.5v5h2.5v-5z"/>'),
  disH: icon('<path d="M1.5 2.5v11 M14.5 2.5v11 M4.5 5.5h2.5v5h-2.5z M9 5.5h2.5v5h-2.5z"/>'),
  disV: icon('<path d="M2.5 1.5h11 M2.5 14.5h11 M5.5 4.5v2.5h5v-2.5z M5.5 9v2.5h5v-2.5z"/>'),
  layout: icon('<path d="M1.5 3.5h4v3h-4z M10.5 1.5h4v3h-4z M10.5 9.5h4v3h-4z M5.5 5h2.5v-2h2.5 M8 5v6h2.5"/>'),
  fit: icon('<path d="M1.5 5.5v-4h4 M10.5 1.5h4v4 M14.5 10.5v4h-4 M5.5 14.5h-4v-4"/>'),
  chevron: icon('<path d="M6 4l4 4-4 4"/>'),
  down: icon('<path d="M4 6l4 4 4-4"/>'),
  search: icon('<circle cx="7" cy="7" r="4.5"/><path d="M10.5 10.5l4 4"/>'),
  link: icon('<path d="M6.5 3.5h-3v9h9v-3 M9 2.5h4.5v4.5 M13.5 2.5l-6 6"/>'),
  plus: icon('<path d="M8 3v10 M3 8h10"/>'),
  check: icon('<path d="M3 8.5l3 3 7-7"/>'),
  close: icon('<path d="M4 4l8 8 M12 4l-8 8"/>'),
};

// state marks: a dot solved/complete, a ring incomplete, a triangle a warning, a square an error
const mark = (s, title = "") => ({
  ok: `<svg class="mk" viewBox="0 0 8 8"><title>${title || "solved"}</title><circle cx="4" cy="4" r="3.5" fill="var(--ok)"/></svg>`,
  ring: `<svg class="mk" viewBox="0 0 8 8"><title>${title || "incomplete"}</title><circle cx="4" cy="4" r="3" fill="none" stroke="var(--unsolved)" stroke-width="1.25"/></svg>`,
  warn: `<svg class="mk" viewBox="0 0 8 8"><title>${title || "warning"}</title><path d="M4 0.5 L7.6 7.4 H0.4 Z" fill="var(--warn)"/></svg>`,
  error: `<svg class="mk" viewBox="0 0 8 8"><title>${title || "error"}</title><rect x="0.5" y="0.5" width="7" height="7" fill="var(--error)"/></svg>`,
  note: `<svg class="mk" viewBox="0 0 8 8"><title>${title || "note"}</title><rect x="0.5" y="3" width="7" height="2" fill="var(--text-2)"/></svg>`,
  none: `<span class="mk"></span>`,
})[s];

// ---------- palette symbols (20 px)
const P = (d) => `<svg class="sym" viewBox="0 0 20 20" aria-hidden="true">${d}</svg>`;
const palette = [
  ["Mixing and splitting", [["Mixer", P('<path d="M5 4v12l10-6z"/>')], ["Splitter", P('<path d="M5 10l10-6v12z"/>')]]],
  ["Heat transfer", [["Heater", P('<circle cx="10" cy="10" r="6"/><path d="M6 14l8-8 M14 6l-3 .5 M14 6l-.5 3"/>')], ["Heat exchanger", P('<circle cx="10" cy="10" r="6"/><path d="M3 10h3l2-3 4 6 2-3h3"/>')]]],
  ["Pressure change", [["Pump", P('<circle cx="10" cy="10" r="6"/><path d="M14 10l-6-3.5v7z"/>')], ["Compressor", P('<path d="M4 5v10l12-3V8z"/>')], ["Expander", P('<path d="M4 8v4l12 3V5z"/>')], ["Valve", P('<path d="M3 6v8l14-8v8z"/>')]]],
  ["Separation", [["Flash drum", P('<rect x="6" y="2" width="8" height="16" rx="4"/>')], ["Decanter", P('<rect x="2" y="6" width="16" height="8" rx="4"/><path d="M10 6v8"/>')], ["Component separator", P('<rect x="4" y="3" width="12" height="14"/><path d="M4 10h12"/>')]]],
  ["Reactors", [["Conversion", P('<rect x="4" y="3" width="12" height="14" rx="2"/><path d="M7 10h6"/>')], ["Equilibrium", P('<rect x="4" y="3" width="12" height="14" rx="2"/><path d="M7 8.5h6 M7 11.5h6"/>')], ["Gibbs", P('<rect x="4" y="3" width="12" height="14" rx="2"/><path d="M12.5 7a3 3 0 1 0 0 6h-2v-2"/>')], ["CSTR", P('<rect x="4" y="4" width="12" height="13" rx="2"/><path d="M10 1v10 M7 11h6"/>')], ["PFR", P('<rect x="2" y="7" width="16" height="6" rx="3"/><path d="M6 7l4 6 M10 7l4 6"/>')]]],
  ["Columns", [["Column", P('<rect x="6" y="1" width="8" height="18" rx="4"/><path d="M6 7h8 M6 10h8 M6 13h8"/>')], ["Shortcut column", P('<rect x="6" y="1" width="8" height="18" rx="4"/><path d="M6 10h8" stroke-dasharray="2 1.5"/>')]]],
  ["Your own", [["Python unit", P('<rect x="3" y="4" width="14" height="12"/><path d="M7 8l-2 2 2 2 M13 8l2 2-2 2"/>')]]],
];
const paletteHtml = `<div class="palette">${palette.map(([g, items]) =>
  items.map(([n, s]) => `<button title="${g}: ${n}">${s}</button>`).join("")).join('<span class="psep"></span>')}</div>`;

// ---------- the reference flowsheet's diagram
const ink = 'stroke="var(--ink)" stroke-width="var(--stroke-symbol)" fill="var(--bg)"';
const line = (pts, name, lx, ly) => {
  const [a, b] = [pts[pts.length - 2], pts[pts.length - 1]];
  const dx = Math.sign(b[0] - a[0]), dy = Math.sign(b[1] - a[1]);
  return `<polyline points="${pts.map((p) => p.join(",")).join(" ")}" fill="none" stroke="var(--ink)" stroke-width="var(--stroke-stream)"/>` +
    `<path d="M ${b[0]} ${b[1]} l ${-7 * dx - 3 * dy} ${-7 * dy - 3 * dx} l ${6 * dy} ${6 * dx} z" fill="var(--ink)"/>` +
    (name ? `<text x="${lx}" y="${ly}" class="sname" text-anchor="middle">${name}</text>` : "");
};
const tag = (x, y, name) => `<path d="M ${x} ${y - 8} h 48 l 8 8 l -8 8 h -48 z" ${ink}/><text x="${x + 6}" y="${y + 4}" class="tag">${name}</text>`;
const label = (x, y, name) => `<text x="${x}" y="${y}" class="uname" text-anchor="middle">${name}</text>`;
const drum = (x, y, name) => `<rect x="${x}" y="${y}" width="32" height="80" rx="16" ${ink}/><text x="${x + 38}" y="${y + 44}" class="uname">${name}</text>`;
const diagram = `
<svg class="pfd" viewBox="0 0 800 340" width="800" height="340">
  <defs>
    <pattern id="minor" width="8" height="8" patternUnits="userSpaceOnUse"><path d="M 8 0 H 0 V 8" fill="none" stroke="var(--grid-minor)" stroke-width="1"/></pattern>
    <pattern id="major" width="40" height="40" patternUnits="userSpaceOnUse"><rect width="40" height="40" fill="url(#minor)"/><path d="M 40 0 H 0 V 40" fill="none" stroke="var(--grid-major)" stroke-width="1"/></pattern>
  </defs>
  <rect width="800" height="340" fill="url(#major)"/>
  ${line([[80, 112], [120, 112]])}${tag(24, 112, "feed")}
  ${line([[152, 120], [216, 120]], "mixed", 184, 114)}
  ${line([[248, 120], [320, 120]], "cold", 284, 114)}
  ${line([[336, 80], [336, 48], [696, 48]], "gas", 516, 42)}
  ${line([[336, 160], [336, 200], [420, 200]], "liquid", 380, 194)}
  ${line([[452, 192], [512, 192]], "on", 482, 186)}
  ${line([[452, 208], [468, 208], [468, 280], [270, 280]], "back", 400, 274)}
  ${line([[242, 280], [96, 280], [96, 128], [120, 128]], "recycle", 168, 274)}
  ${line([[544, 192], [600, 192]], "let down", 572, 186)}
  ${line([[616, 152], [616, 128], [696, 128]], "flash gas", 656, 122)}
  ${line([[616, 232], [616, 264], [696, 264]], "product", 656, 258)}
  ${tag(696, 48, "gas")}${tag(696, 128, "flash gas")}${tag(696, 264, "product")}
  <path d="M 120 104 V 136 L 152 120 Z" ${ink}/>${label(136, 156, "mixer")}
  <circle cx="232" cy="120" r="16" ${ink}/><path d="M 220 132 L 244 108 M 244 108 l -7 1 M 244 108 l -1 7" stroke="var(--ink)" stroke-width="var(--stroke-symbol)" fill="none"/>${label(232, 152, "cooler")}
  ${drum(320, 80, "drum")}
  <rect x="314" y="74" width="44" height="92" fill="none" stroke="var(--accent)" stroke-width="1" stroke-dasharray="3 2"/>
  <path d="M 420 200 L 452 184 V 216 Z" ${ink}/>${label(440, 232, "split")}
  <path d="M 512 184 V 200 L 544 184 V 200 Z" ${ink}/>${label(528, 216, "valve")}
  ${drum(600, 152, "second")}
  <circle cx="256" cy="280" r="14" ${ink}/><path d="M 266 280 L 249 271 V 289 Z" stroke="var(--ink)" stroke-width="var(--stroke-symbol)" fill="none"/>${label(256, 310, "pump")}
</svg>`;

// ---------- the stream table
function streamTable(r, order) {
  const St = Object.fromEntries(r.streams.map((s) => [s.name, s]));
  const phaseOf = (s) => (s.vapour_fraction >= 1 ? "vapour" : s.vapour_fraction <= 0 ? "liquid" : "two");
  const rows = [
    ["Vapour fraction", "", (s) => frac(s.vapour_fraction)],
    ["Temperature", "K", (s) => num(s.T)],
    ["Pressure", "bar", (s) => num(s.P / 1e5)],
    ["Molar flow", "mol/s", (s) => num(s.molar_flow)],
    ["Mass flow", "kg/s", (s) => num(s.mass_flow)],
    ["Molar enthalpy", "kJ/mol", (s) => num(s.H / 1000)],
    ["Molar entropy", "J/(mol·K)", (s) => num(s.S)],
  ];
  let t = `<table class="grid"><thead><tr><th class="prop">Stream</th><th class="unit"></th>${order.map((n) =>
    `<th class="num"><span class="ph ph-${phaseOf(St[n])}"></span>${n}</th>`).join("")}</tr></thead><tbody>`;
  for (const [name, unit, f] of rows)
    t += `<tr><td class="prop">${name}</td><td class="unit">${unit}</td>${order.map((n) => `<td class="num">${f(St[n])}</td>`).join("")}</tr>`;
  t += `<tr class="group"><td class="prop" colspan="2">Mole fractions</td>${order.map(() => "<td></td>").join("")}</tr>`;
  r.components.forEach((c, k) => {
    t += `<tr><td class="prop indent">${c.name}</td><td class="unit"></td>${order.map((n) => `<td class="num">${frac(St[n].mole_fractions[k])}</td>`).join("")}</tr>`;
  });
  return t + "</tbody></table>";
}

// ---------- shared pieces
const field = (k, v, unit = "", ro = false, line = "") =>
  `<div class="field"><label>${k}</label><span class="value${ro ? " ro" : ""}">${v}</span><span class="u">${unit}</span>${line ? `<span class="ln" title="Go to the file">${line}</span>` : '<span class="ln"></span>'}</div>`;
const tr = (depth, text, { m = "none", count = "", chev = "", cls = "", t = "" } = {}) =>
  `<div class="tr ${cls}" style="padding-left:${4 + depth * 16}px">${chev === "open" ? I.down : chev === "closed" ? I.chevron : '<span class="ci"></span>'}${mark(m)}<span class="nm">${text}</span>${t ? `<span class="t">${t}</span>` : ""}${count !== "" ? `<span class="cnt">${count}</span>` : ""}</div>`;
const sec = (title, m = "none") => `<div class="tsec">${title}${mark(m)}</div>`;

function windowPage({ theme = "light", file, basisChip, tree, docTabs, docBar, doc, inspector, bottomTabs, bottom, status, title }) {
  return `<!doctype html>
<html lang="en" data-theme="${theme}">
<meta charset="utf-8">
<title>${title}</title>
<link rel="stylesheet" href="node_modules/@fontsource/ibm-plex-sans/400.css">
<link rel="stylesheet" href="node_modules/@fontsource/ibm-plex-sans/400-italic.css">
<link rel="stylesheet" href="node_modules/@fontsource/ibm-plex-sans/500.css">
<link rel="stylesheet" href="node_modules/@fontsource/ibm-plex-sans/600.css">
<link rel="stylesheet" href="node_modules/@fontsource/ibm-plex-mono/400.css">
<link rel="stylesheet" href="tokens.css">
<link rel="stylesheet" href="screen.css">
<link rel="stylesheet" href="screens2.css">
<body>
<div class="window w2">
  <nav class="menu"><span>File</span><span>Edit</span><span>View</span><span>Flowsheet</span><span>Basis</span><span>Run</span><span>Tools</span><span>Help</span>
    <span class="grow"></span><span class="goto">${I.search}<span>Go to anything</span><kbd>Ctrl+P</kbd></span><span class="grow"></span><span class="fname">${file}</span></nav>
  <div class="toolbar">
    <button title="Open (Ctrl+O)">${I.open}</button><button title="Save (Ctrl+S)">${I.save}</button>
    <span class="sep"></span>
    <button title="Undo (Ctrl+Z)">${I.undo}</button><button title="Redo (Ctrl+Y)">${I.redo}</button>
    <span class="sep"></span>
    <button class="text primary" title="Solve (F5)">${I.solve}Solve</button><button title="Stop (Shift+F5)" disabled>${I.stop}</button>
    <button class="text on" title="Solve again after every valid edit">${I.auto}Auto-solve</button>
    <span class="sep"></span>
    <button class="text chip" title="The basis: components, models, reactions (Ctrl+B)">${basisChip}${I.down}</button>
    <span class="grow"></span>
    <label class="tlabel">Units</label><button class="text select">SI, bar${I.down}</button>
  </div>
  <div class="main">
    <aside class="pane tree-pane">${tree}</aside>
    <section class="centre c2">
      <div class="tabs doctabs">${docTabs}</div>
      <div class="docbar">${docBar}</div>
      <div class="doc">${doc}</div>
    </section>
    <aside class="pane inspector">${inspector}</aside>
  </div>
  <section class="bottom">
    <div class="tabs">${bottomTabs}</div>
    <div class="tablewrap">${bottom}</div>
  </section>
  <footer class="status">${status}<span class="grow"></span><span>Auto-solve on</span><span>SI, bar</span><span>${theme === "dark" ? "Dark" : "Light"}</span></footer>
</div>
</body>
</html>`;
}

const docTab = (name, active, dirty = false) => `<span class="tab${active ? " active" : ""}">${name}${dirty ? " ●" : ""}${active ? `<span class="x">${I.close}</span>` : ""}</span>`;
const btab = (name, active, count = "") => `<span class="tab${active ? " active" : ""}">${name}${count !== "" ? ` <span class="t">${count}</span>` : ""}</span>`;

// ---------- the reference flowsheet's tree
function refTree(selected) {
  const units = ref.units.map((u) => tr(2, u.name, { m: "ok", t: u.type, cls: selected === u.name ? "sel" : "" })).join("");
  return `<div class="ptitle">reference.toml</div>
    ${sec("Basis")}
    ${tr(1, "Components", { chev: "closed", count: 5, cls: selected === "Components" ? "sel" : "" })}
    ${tr(1, "Models", { chev: "closed", count: 1, t: "Peng–Robinson", cls: selected === "Models" ? "sel" : "" })}
    ${tr(1, "Reactions", { chev: "closed", count: 0 })}
    ${tr(1, "Units of measure", { chev: "closed", t: "SI, bar" })}
    ${sec("Flowsheet", "ok")}
    ${tr(1, "Diagram", { chev: "", cls: selected === "Diagram" ? "sel" : "" })}
    ${tr(1, "Feeds", { chev: "closed", count: 1, m: "ok" })}
    ${tr(1, "Units", { chev: "open", count: 7, m: "ok" })}
    ${units}
    ${tr(1, "Streams", { chev: "closed", count: 11, m: "ok" })}
    ${tr(1, "Specifications", { chev: "closed", count: 0 })}
    ${sec("Analysis")}
    ${tr(1, "Studies", { chev: "closed", count: 0 })}
    ${tr(1, "Optimisations", { chev: "closed", count: 0 })}
    ${tr(1, "Fits", { chev: "closed", count: 0 })}
    ${tr(1, "Plots", { chev: "closed", count: 0 })}`;
}
const refStatus = `<span class="st">${mark("ok")}Solved in 20 ms</span><span>wegstein, 4 passes</span><span>balance ${num(ref.balance.energy, 2)} W</span><span>Peng–Robinson · 5 components · 7 units · 11 streams</span>`;
const refOrder = ["feed", "mixed", "cold", "gas", "liquid", "back", "on", "recycle", "let down", "flash gas", "product"];
const refBottomTabs = (active) => `${btab("Streams", active === "Streams")}${btab("Messages", active === "Messages", 0)}${btab("Convergence", false)}${btab("Plots", false, 0)}<span class="grow"></span><span class="hint">reflux ${ref.reflux} · report format ${ref.format}</span>`;

// ---------- 1. the main window
const drumU = ref.units.find((u) => u.name === "drum");
function mainWindow(theme) {
  return windowPage({
    theme, title: "reflux — reference.toml", file: "reference.toml",
    basisChip: "Peng–Robinson · 5 components",
    tree: refTree("drum"),
    docTabs: docTab("Diagram", true) + docTab("Text", false) + docTab("Components", false),
    docBar: `<button class="on" title="Show grid (Ctrl+')">${I.grid}</button><button class="on" title="Snap to grid">${I.snap}</button><span class="sep"></span>
      <button title="Align left">${I.alL}</button><button title="Align centres">${I.alC}</button><button title="Align right">${I.alR}</button>
      <button title="Align tops">${I.alT}</button><button title="Align middles">${I.alM}</button><button title="Align bottoms">${I.alB}</button>
      <button title="Distribute horizontally">${I.disH}</button><button title="Distribute vertically">${I.disV}</button><span class="sep"></span>
      <button class="text" title="Lay out again">${I.layout}Auto-layout</button>
      <span class="grow"></span><span class="hint">8 px grid · snap on</span><button title="Fit to window">${I.fit}</button><button class="text select">100%${I.down}</button>`,
    doc: `<div class="withpal">${paletteHtml}<div class="canvas">${diagram}</div></div>`,
    inspector: `<div class="ptitle">drum <span class="t">flash drum</span><span class="grow"></span><button class="mini text">Open</button></div>
      <div class="crumbs">reference.toml › Units › drum</div>
      <div class="section">Specification<span class="grow"></span><span class="ln">:31</span></div>
      ${field("Duty", "0", "W", false, ":35")}
      ${field("Pressure drop", "0", "Pa")}
      <div class="section">Connections</div>
      ${field("Inlet", "cold", "", true, ":32")}
      ${field("Vapour", "gas", "", true, ":33")}
      ${field("Liquid", "liquid", "", true, ":34")}
      <div class="section">Results</div>
      ${field("Temperature", num(S.gas.T), "K", true)}
      ${field("Pressure", num(S.gas.P / 1e5), "bar", true)}
      ${field("Vapour fraction", frac(S.cold.vapour_fraction), "", true)}
      ${field("Mole balance", num(drumU.balance.component, 2), "", true)}
      ${field("Energy balance", num(drumU.balance.energy, 2), "W", true)}`,
    bottomTabs: refBottomTabs("Streams"),
    bottom: streamTable(ref, refOrder),
    status: refStatus,
  });
}

// ---------- 2. components
const inSheet = ["74-82-8", "74-84-0", "74-98-6", "106-97-8", "109-66-0"].map((cas) => compounds.find((c) => c.cas === cas));
const q = "butan";
const found = compounds.filter((c) => c.name.toLowerCase().includes(q)).sort((a, b) =>
  (b.name.toLowerCase().startsWith("n-" + q) - a.name.toLowerCase().startsWith("n-" + q)) || a.name.length - b.name.length || a.name.localeCompare(b.name)).slice(0, 14);
const yes = (b) => (b ? `<span class="yes" title="has parameters">●</span>` : `<span class="no" title="no parameters">–</span>`);
const selCas = "71-36-3"; // 1-butanol
function componentsPage() {
  // One list, as DWSIM's: the flowsheet's compounds ticked and pinned at the
  // top in their order, the database's matches below; a tick adds or removes.
  const row = (c, i, on) => `<tr class="${c.cas === selCas ? "selrow" : ""}"><td class="ctr"><span class="cb${on ? " on" : ""}">${on ? I.check : ""}</span></td><td class="lnum">${on ? i + 1 : ""}</td><td class="prop">${pretty(c.name)}</td><td class="prop">${sub(c.structure ?? "")}</td><td class="prop mono">${c.cas}</td><td class="num">${num(c.mw * 1000)}</td><td class="num">${num(c.tc)}</td><td class="num">${num(c.pc / 1e5)}</td><td class="num">${c.omega.toFixed(4)}</td><td class="ctr">${yes(c.unifac)}</td><td class="ctr">${yes(c.dortmund)}</td><td class="ctr">${yes(c.pcsaft)}</td><td class="ctr">${yes(c.cpa)}</td></tr>`;
  const nFound = compounds.filter((c) => c.name.toLowerCase().includes(q)).length;
  const head = `<thead><tr><th class="ctr"></th><th class="lnum">#</th><th class="prop">Name</th><th class="prop">Formula</th><th class="prop">CAS</th><th class="num">M<br><span class="uh">g/mol</span></th><th class="num">T<sub>c</sub><br><span class="uh">K</span></th><th class="num">P<sub>c</sub><br><span class="uh">bar</span></th><th class="num">ω<br><span class="uh">&nbsp;</span></th><th class="ctr cov" colspan="4">Parameters for<br><span class="uh">UNIFAC · Dortmund · PC-SAFT · CPA</span></th></tr></thead>`;
  const list = `<div class="complist">
    <div class="searchrow"><span class="search">${I.search}<span class="typed">${q}</span><span class="caret"></span></span><span class="hint">${nFound} of ${compounds.length} · name, synonym, formula or CAS</span></div>
    <table class="grid full comp">${head}<tbody>
    <tr class="group"><td colspan="13">In this flowsheet · 5 · drag to reorder</td></tr>
    ${inSheet.map((c, i) => row(c, i, true)).join("")}
    <tr class="group"><td colspan="13">Database · matching “${q}”</td></tr>
    ${found.filter((c) => !inSheet.some((s) => s.cas === c.cas)).slice(0, 10).map((c, i) => row(c, i, false)).join("")}
    </tbody></table>
    <div class="note">${mark("ok")}<span>Peng–Robinson: every compound has T<sub>c</sub>, P<sub>c</sub> and ω; 10 of 10 pairs from ChemSep's <span class="mono">pr.ipd</span>. All five from ChemSep 8.49.</span></div></div>`;
  const c = compounds.find((x) => x.cas === selCas);
  return windowPage({
    title: "reflux — reference.toml — Components", file: "reference.toml",
    basisChip: "Peng–Robinson · 5 components",
    tree: refTree("Components"),
    docTabs: docTab("Diagram", false) + docTab("Text", false) + docTab("Components", true),
    docBar: `<span class="hint">The flowsheet's compounds, written to <span class="mono">[components] names</span></span><span class="grow"></span><span class="ln">reference.toml:5</span>`,
    doc: list,
    inspector: `<div class="ptitle">${pretty(c.name)} <span class="t">database</span><span class="grow"></span><button class="mini text">${I.plus}Add</button></div>
      <div class="section">Identity</div>
      ${field("Formula", sub(c.structure), "", true)}${field("CAS", c.cas, "", true)}${field("SMILES", c.smiles, "", true)}
      <div class="section">Constants</div>
      ${field("Molar mass", num(c.mw * 1000), "g/mol", true)}${field("Critical T", num(c.tc), "K", true)}${field("Critical P", num(c.pc / 1e5), "bar", true)}
      ${field("Acentric factor", c.omega.toFixed(4), "", true)}${field("Boiling point", num(c.tb), "K", true)}
      <div class="section">Models it has parameters for</div>
      <div class="cover">${[["PR, SRK, LKP", true], ["UNIFAC", c.unifac], ["Dortmund", c.dortmund], ["PC-SAFT", c.pcsaft], ["CPA", c.cpa]].map(([n, h]) =>
        `<div>${h ? mark("ok", "has parameters") : mark("ring", "none")} ${n}</div>`).join("")}</div>
      <div class="section">Source</div><div class="srcline">ChemSep 8.49, <span class="mono">data/components/${c.cas}.toml</span></div>`,
    bottomTabs: refBottomTabs("Streams"),
    bottom: streamTable(ref, refOrder),
    status: refStatus,
  });
}

// ---------- 3. models
const names = ref.components.map((c) => c.name);
const kij = {};
for (const p of ref.model.pairs) kij[`${p.a}|${p.b}`] = kij[`${p.b}|${p.a}`] = { k: +p.parameters[0].text, src: p.source };
function modelsPage() {
  const fam = ["Equation of state", "Activity coefficients", "EoS/Gᴱ mixing", "Water"];
  let matrix = `<table class="grid matrix"><thead><tr><th class="prop">k<sub>ij</sub></th>${names.map((n) => `<th class="num">${n}</th>`).join("")}</tr></thead><tbody>`;
  for (const a of names) {
    matrix += `<tr><td class="prop">${a}</td>${names.map((b) => {
      if (a === b) return `<td class="num diag">—</td>`;
      const v = kij[`${a}|${b}`];
      const lower = names.indexOf(b) < names.indexOf(a);
      const sel = a === "methane" && b === "ethane";
      return `<td class="num${lower ? " mirror" : ""}${sel ? " selcell" : ""}" title="${v.src}">${v.k.toFixed(4).replace("-", "−")}</td>`;
    }).join("")}</tr>`;
  }
  matrix += "</tbody></table>";
  const doc = `<div class="models">
    <div class="mlist"><div class="phead">Models</div>
      <div class="mrow sel"><div><b>Default</b> <span class="t">[model]</span></div><div class="t">Peng–Robinson · every unit (7)</div></div>
      <div class="mrow add">${I.plus} Add a model for some units</div></div>
    <div class="mbody">
      <div class="form">
        <div class="frow"><label>Family</label><span class="seg">${fam.map((f, i) => `<span class="${i === 0 ? "on" : ""}">${f}</span>`).join("")}</span></div>
        <div class="frow"><label>Equation</label><span class="value sel">Peng–Robinson (PR)${I.down}</span><span class="why">Hydrocarbons and gases at any pressure; not polar liquids.</span></div>
        <div class="frow"><label>α function</label><span class="value sel">The equation's own${I.down}</span><span class="why">Mathias–Copeman for polar compounds' vapour pressures.</span></div>
        <div class="frow"><label>k<sub>ij</sub></label><span class="value sel">ChemSep's bank${I.down}</span><span class="why">Each pair's first listing in <span class="mono">pr.ipd</span>; a missing pair is 0.</span></div>
      </div>
      <div class="phead">Coverage for this flowsheet</div>
      <div class="note">${mark("ok")}All 5 compounds have T<sub>c</sub>, P<sub>c</sub> and ω (Peng–Robinson needs no more).</div>
      <div class="note">${mark("ok")}10 of 10 pairs from <span class="mono">pr.ipd</span>; none at 0, none set by hand.</div>
      <div class="phead">Binary parameters<span class="grow"></span><button class="mini text">Set by hand…</button><button class="mini text">Fit…</button></div>
      ${matrix}
      <div class="hint pad">Hover a cell for its source; the lower triangle mirrors the upper. A pair set by hand is written to <span class="mono">kij_overrides</span>.</div>
    </div></div>`;
  const p = kij["methane|ethane"];
  return windowPage({
    title: "reflux — reference.toml — Models", file: "reference.toml",
    basisChip: "Peng–Robinson · 5 components",
    tree: refTree("Models"),
    docTabs: docTab("Diagram", false) + docTab("Text", false) + docTab("Components", false) + docTab("Models", true),
    docBar: `<span class="hint">The flowsheet's thermodynamic models, written to <span class="mono">[model]</span></span><span class="grow"></span><span class="ln">reference.toml:8</span>`,
    doc,
    inspector: `<div class="ptitle">methane – ethane <span class="t">pair</span></div>
      <div class="section">Peng–Robinson</div>
      ${field("k<sub>ij</sub>", p.k.toFixed(4).replace("-", "−"), "", false)}
      <div class="section">Source</div><div class="srcline mono">${p.src}</div>
      <div class="srcline">ChemSep's bank, its first listing for the pair; the range is the data's it was fitted to.</div>
      <div class="section">Change it</div>
      <div class="srcline">Type a value here to set it by hand, or Fit… to fit it to bubble points (M8's fits).</div>`,
    bottomTabs: refBottomTabs("Streams"),
    bottom: streamTable(ref, refOrder),
    status: refStatus,
  });
}

// ---------- the chart style (D13): K(T) of the reformer's reactions, each
// value from `reflux kinetics explain` at that T (Keq·p°² in Pa² over 10¹⁰
// for the two with Δn = 2), log axis, direct labels, the selection in the
// accent, a dashed rule at the state's T.
const KT = {
  T: [600, 650, 700, 750, 800, 850, 900, 950, 1000, 1050, 1100, 1150, 1200],
  reforming: [5139.5, 148920, 2.7163e6, 3.4111e7, 3.1559e8, 2.2661e9, 1.3155e10, 6.3769e10, 2.6496e11, 9.6391e11, 3.1244e12, 9.1561e12, 2.4555e13].map((v) => v / 1e10),
  shift: [28.199, 15.539, 9.388, 6.1028, 4.209, 3.0467, 2.2955, 1.7882, 1.4329, 1.176, 0.98509, 0.83989, 0.72714],
  overall: [144930, 2.3141e6, 2.5501e7, 2.0817e8, 1.3283e9, 6.9043e9, 3.0197e10, 1.1403e11, 3.7966e11, 1.1335e12, 3.0779e12, 7.6901e12, 1.7855e13].map((v) => v / 1e10),
};
function kPlot() {
  const W = 300, H = 150, L = 44, R = 16, Tp = 8, B = 30;
  const x = (t) => L + ((t - 600) / 600) * (W - L - R);
  const y = (k) => Tp + ((4 - Math.log10(k)) / 11) * (H - Tp - B); // 10⁴ down to 10⁻⁷
  const path = (ks) => ks.map((k, i) => `${i ? "L" : "M"} ${x(KT.T[i]).toFixed(1)} ${y(k).toFixed(1)}`).join(" ");
  let s = `<svg class="plot" viewBox="0 0 ${W} ${H}" width="${W}" height="${H}">`;
  for (const e of [-6, -3, 0, 3]) {
    s += `<line x1="${L}" x2="${W - R}" y1="${y(10 ** e)}" y2="${y(10 ** e)}" class="gl"/><line x1="${L - 4}" x2="${L}" y1="${y(10 ** e)}" y2="${y(10 ** e)}" class="ax"/>`;
    s += `<text x="${L - 6}" y="${y(10 ** e) + 4}" class="tl" text-anchor="end">10${e ? `<tspan dy="-5" font-size="8">${String(e).replace("-", "−")}</tspan>` : '<tspan dy="-5" font-size="8">0</tspan>'}</text>`;
  }
  for (const t of [600, 800, 1000, 1200]) s += `<line x1="${x(t)}" x2="${x(t)}" y1="${H - B}" y2="${H - B + 4}" class="ax"/><text x="${x(t)}" y="${H - B + 15}" class="tl" text-anchor="middle">${t}</text>`;
  s += `<line x1="${L}" x2="${L}" y1="${Tp}" y2="${H - B}" class="ax"/><line x1="${L}" x2="${W - R}" y1="${H - B}" y2="${H - B}" class="ax"/>`;
  s += `<line x1="${x(900)}" x2="${x(900)}" y1="${Tp}" y2="${H - B}" class="state"/><text x="${x(900) + 3}" y="${Tp + 9}" class="tl">900 K</text>`;
  s += `<path d="${path(KT.overall)}" class="cv"/><path d="${path(KT.shift)}" class="cv"/><path d="${path(KT.reforming)}" class="cv sel"/>`;
  s += `<text x="${x(700) - 6}" y="${y(KT.overall[2]) - 6}" class="dl" text-anchor="end">overall</text>`;
  s += `<text x="${x(700) + 2}" y="${y(KT.reforming[2]) + 13}" class="dl sel">reforming</text>`;
  s += `<text x="${x(1150)}" y="${y(KT.shift[11]) - 5}" class="dl" text-anchor="middle">shift</text>`;
  s += `<text x="${L + (W - L - R) / 2}" y="${H - 2}" class="al" text-anchor="middle">T / K</text>`;
  s += `<text transform="translate(10 ${Tp + (H - Tp - B) / 2}) rotate(-90)" class="al" text-anchor="middle">K</text>`;
  return s + "</svg>";
}

// ---------- 4. reactions (the reformer)
const rf = JSON.parse(fs.readFileSync("../../../testdata/flowsheets/golden/reactors/reformer.json", "utf8"));
const kin = JSON.parse(fs.readFileSync("kinetics.json", "utf8"));
function reactionsPage() {
  const tree = `<div class="ptitle">reformer.toml</div>
    ${sec("Basis", "warn")}
    ${tr(1, "Components", { chev: "closed", count: 5 })}
    ${tr(1, "Models", { chev: "closed", count: 1, t: "Peng–Robinson" })}
    ${tr(1, "Reactions", { chev: "open", count: 3, m: "warn" })}
    ${tr(2, "Ni", { m: "warn", t: "site" })}
    ${tr(2, "reforming", { m: "ok", t: "LHHW", cls: "sel" })}
    ${tr(2, "shift", { m: "ok", t: "LHHW" })}
    ${tr(2, "overall", { m: "ok", t: "LHHW" })}
    ${tr(1, "Units of measure", { chev: "closed", t: "SI, bar" })}
    ${sec("Flowsheet", "ok")}
    ${tr(1, "Diagram")}
    ${tr(1, "Feeds", { chev: "closed", count: 1, m: "ok" })}
    ${tr(1, "Units", { chev: "open", count: 1, m: "ok" })}
    ${tr(2, "reformer", { m: "ok", t: "pfr" })}
    ${tr(1, "Streams", { chev: "closed", count: 2, m: "ok" })}
    ${sec("Analysis")}
    ${tr(1, "Studies", { chev: "closed", count: 0 })}
    ${tr(1, "Plots", { chev: "closed", count: 1, t: "reformer profile" })}`;
  const r = kin.reactions.reforming;
  const orders = [["CH₄", "1"], ["H₂O", "1"], ["H₂", "−2.5"]];
  const rate = `<div class="math"><i>r</i> = <span class="frac"><span><i>k</i><sub>1</sub></span><span><i>p</i><sub>H₂</sub><sup>2.5</sup></span></span>
    · <span class="frac"><span><i>p</i><sub>CH₄</sub><i>p</i><sub>H₂O</sub> − <span class="frac in"><span><i>p</i><sub>CO</sub><i>p</i><sub>H₂</sub><sup>3</sup></span><span><i>K</i><sub>reforming</sub> <i>p</i>°<sup>2</sup></span></span></span><span>DEN<sup>2</sup></span></span></div>`;
  const matrix = `<table class="grid"><thead><tr><th class="prop">Runs it</th>${["reforming", "shift", "overall"].map((n) => `<th class="ctr">${n}</th>`).join("")}<th class="prop">set by</th></tr></thead><tbody>
    <tr><td class="prop">reformer <span class="t">pfr</span></td>${["reforming", "shift", "overall"].map(() => `<td class="ctr"><span class="cb on">${I.check}</span></td>`).join("")}<td class="prop t">default: every reaction with a rate</td></tr></tbody></table>`;
  const doc = `<div class="rx">
    <div class="rxlist"><div class="phead">Sites</div>
      <div class="rrow">${mark("warn")}Ni <span class="t">4 terms · DEN</span></div>
      <div class="phead">Reactions</div>
      ${["reforming", "shift", "overall"].map((n) => `<div class="rrow${n === "reforming" ? " sel" : ""}">${mark("ok")}${n} <span class="t">${kin.reactions[n].equation}</span></div>`).join("")}
      <div class="rrow add">${I.plus} Add a reaction</div>
      <div class="phead">Definitions</div><div class="rrow t">none</div></div>
    <div class="rxbody">
      <div class="form">
        <div class="frow"><label>Equation</label><span class="value eq mono">CH4 + H2O = CO + 3 H2</span><span class="ok">${I.check}Balanced: C, H, O</span></div>
        <div class="frow"><label></label><span class="thermo">ΔH°<sub>298</sub> ${num(r.dH)} kJ/mol · ΔG°<sub>298</sub> ${num(r.dG)} kJ/mol · K at 900 K ${num(r.K900)} <span class="t">(1 bar)</span></span></div>
        <div class="frow"><label>Rate law</label><span class="value sel">LHHW${I.down}</span><label class="l2">Site</label><span class="value sel">Ni, squared${I.down}</span></div>
        <div class="frow"><label>k</label><span class="value">4.225×10<sup>15</sup></span><span class="u">kmol·bar<sup>0.5</sup>/(kg·h)</span><label class="l2">E<sub>a</sub></label><span class="value">240.1</span><span class="u">kJ/mol</span></div>
        <div class="frow"><label>Orders</label><span class="orders">${orders.map(([s, o]) => `<span>${s} <b>${o}</b></span>`).join("")}<span class="t">others 0</span></span></div>
        <div class="frow"><label>K</label><span class="value sel">From the Gibbs energies${I.down}</span><label class="l2">Driving</label><span class="value sel">Difference${I.down}</span></div>
        <div class="frow"><label>Basis</label><span class="value sel">Partial pressures${I.down}</span><label class="l2">Per</label><span class="value sel">Catalyst mass${I.down}</span></div>
      </div>
      <div class="rxpair">
        <div><div class="phead">The rate, as reflux reads it<span class="grow"></span><span class="ln">reformer.toml:37</span></div>${rate}</div>
        <div><div class="phead">K against T <span class="t">at 1 bar, from the Gibbs energies</span></div>${kPlot()}</div>
      </div>
      <div class="phead">Reaction sets: which reactor runs which</div>
      ${matrix}
    </div></div>`;
  const ex = kin.explain;
  return windowPage({
    title: "reflux — reformer.toml — Reactions", file: "reformer.toml",
    basisChip: "Peng–Robinson · 5 components · 3 reactions",
    tree,
    docTabs: docTab("Diagram", false) + docTab("Text", false) + docTab("Reactions", true) + docTab("reformer profile", false),
    docBar: `<span class="hint">Sites, reactions and definitions: <span class="mono">[site.*]</span>, <span class="mono">[reaction.*]</span>, <span class="mono">[definitions]</span></span><span class="grow"></span><button class="mini text">Check (F7)</button>`,
    doc,
    inspector: `<div class="ptitle">reforming <span class="t">at a state</span></div>
      ${field("T", "900", "K")}${field("P", "15", "bar")}
      <div class="ycomp"><span class="cl">y</span>${[["CH₄", "0.2"], ["H₂O", "0.45"], ["H₂", "0.2"], ["CO", "0.1"], ["CO₂", "0.05"]].map(([s, v]) => `<span class="cs"><span>${s}</span><span class="value">${v}</span></span>`).join("")}</div>
      <div class="section">Its factors</div>
      ${ex.map(([k, v, u]) => field(k, v, u, true)).join("")}
      <div class="section">Rate</div>
      ${field("r", kin.reactions.reforming.r, "mol/(kg·s)", true)}
      <div class="srcline t">From <span class="mono">reflux kinetics explain</span> at this state.</div>`,
    bottomTabs: `${btab("Streams", false)}${btab("Messages", true, 3)}${btab("Convergence", false)}${btab("Plots", false, 1)}<span class="grow"></span><span class="hint">reflux ${rf.reflux}</span>`,
    bottom: `<table class="grid msgs"><tbody>${kin.check.map(([sev, text, where]) =>
      `<tr><td class="ctr">${mark(sev === "warning" ? "warn" : "note", sev)}</td><td class="prop sev">${sev}</td><td class="prop wrap">${text}</td><td class="prop ln">${where}</td></tr>`).join("")}</tbody></table>`,
    status: `<span class="st">${mark("ok")}Solved in 13 ms</span><span>PFR, ${rf.units[0].profile?.length ?? "—"} steps</span><span>1 warning</span><span>Peng–Robinson · 5 components · 3 reactions · 1 unit</span>`,
  });
}

fs.writeFileSync("main_window.html", mainWindow("light"));
fs.writeFileSync("main_window_dark.html", mainWindow("dark"));
fs.writeFileSync("components.html", componentsPage());
fs.writeFileSync("models.html", modelsPage());
fs.writeFileSync("reactions.html", reactionsPage());
console.log("written: main_window(.html, _dark), components, models, reactions;", found.length, "database rows");
