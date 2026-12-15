// M14 step 0's layout spike: the golden reports' flowsheets laid out by
// elkjs (layered, its own orthogonal routing) and by dagre (layered) with
// our own A* orthogonal router on an 8 px grid. Writes layouts.html (every
// drawing, for the owner's eye) and layout_report.json (the measures).
//
//   node layout.mjs
import fs from "node:fs";
import path from "node:path";
import ELK from "elkjs/lib/elk.bundled.js";
import dagre from "@dagrejs/dagre";

const GRID = 8;
const ROOT = "../../../testdata/flowsheets/golden";

function reports(dir) {
  const out = [];
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) out.push(...reports(p));
    else if (e.name.endsWith(".json")) out.push(p);
  }
  return out.sort();
}

// The graph: units, a source for each feed, a sink for each product.
function graph(report) {
  const nodes = [];
  const edges = [];
  for (const u of report.units) {
    const tall = u.type === "column" || u.type === "shortcut_column";
    nodes.push({ id: "u:" + u.name, label: u.name, type: u.type,
                 w: 6 * GRID, h: (tall ? 20 : 6) * GRID });
  }
  for (const s of report.streams) {
    const from = s.from === null ? "f:" + s.name : "u:" + s.from;
    const to = s.to === null ? "p:" + s.name : "u:" + s.to;
    if (s.from === null) nodes.push({ id: from, label: s.name, type: "feed", w: 2 * GRID, h: 2 * GRID });
    if (s.to === null) nodes.push({ id: to, label: s.name, type: "product", w: 2 * GRID, h: 2 * GRID });
    edges.push({ id: "s:" + s.name, label: s.name, from, to });
  }
  return { nodes, edges };
}

const snap = (v) => Math.round(v / GRID) * GRID;

// ---------- elkjs
const elk = new ELK();
async function byElk(g) {
  const t = performance.now();
  const res = await elk.layout({
    id: "root",
    layoutOptions: {
      "elk.algorithm": "layered",
      "elk.direction": "RIGHT",
      "elk.edgeRouting": "ORTHOGONAL",
      "elk.layered.spacing.nodeNodeBetweenLayers": "48",
      "elk.spacing.nodeNode": "32",
      "elk.layered.spacing.edgeNodeBetweenLayers": "16",
      "elk.spacing.edgeEdge": "8",
      "elk.layered.nodePlacement.strategy": "BRANDES_KOEPF",
      "elk.layered.cycleBreaking.strategy": "DEPTH_FIRST",
      "elk.randomSeed": "1",
    },
    children: g.nodes.map((n) => ({ id: n.id, width: n.w, height: n.h })),
    edges: g.edges.map((e) => ({ id: e.id, sources: [e.from], targets: [e.to] })),
  });
  const ms = performance.now() - t;
  const pos = new Map(res.children.map((c) => [c.id, { x: c.x, y: c.y }]));
  const routes = new Map();
  for (const e of res.edges) {
    const s = e.sections?.[0];
    if (!s) continue;
    routes.set(e.id, [s.startPoint, ...(s.bendPoints ?? []), s.endPoint]);
  }
  return { pos, routes, ms };
}

// ---------- dagre, then our router
function byDagre(g) {
  const t = performance.now();
  const d = new dagre.graphlib.Graph({ multigraph: true });
  d.setGraph({ rankdir: "LR", nodesep: 32, ranksep: 64, marginx: 16, marginy: 16 });
  d.setDefaultEdgeLabel(() => ({}));
  for (const n of g.nodes) d.setNode(n.id, { width: n.w, height: n.h });
  for (const e of g.edges) d.setEdge(e.from, e.to, {}, e.id);
  dagre.layout(d);
  const pos = new Map();
  for (const n of g.nodes) {
    const v = d.node(n.id);
    pos.set(n.id, { x: snap(v.x - n.w / 2), y: snap(v.y - n.h / 2) });
  }
  const layoutMs = performance.now() - t;
  const t2 = performance.now();
  const routes = route(g, pos);
  return { pos, routes, ms: layoutMs, routeMs: performance.now() - t2 };
}

// A* on the grid's cells: state (cell, direction), cost one a cell, BEND a
// turn, CROSS a cell another stream already runs through; blocks inflated
// by a cell are walls. Ports: inlets on a block's left side, outlets on its
// right, spread down the side.
const BEND = 6, CROSS = 4;
function route(g, pos) {
  const byId = new Map(g.nodes.map((n) => [n.id, n]));
  let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
  for (const n of g.nodes) {
    const p = pos.get(n.id);
    minX = Math.min(minX, p.x); minY = Math.min(minY, p.y);
    maxX = Math.max(maxX, p.x + n.w); maxY = Math.max(maxY, p.y + n.h);
  }
  const ox = Math.floor(minX / GRID) - 6, oy = Math.floor(minY / GRID) - 6;
  const W = Math.ceil(maxX / GRID) - ox + 7, H = Math.ceil(maxY / GRID) - oy + 7;
  const wall = new Uint8Array(W * H);
  const used = new Uint8Array(W * H);
  for (const n of g.nodes) {
    const p = pos.get(n.id);
    const x0 = Math.floor(p.x / GRID) - ox, y0 = Math.floor(p.y / GRID) - oy;
    for (let y = y0; y <= y0 + n.h / GRID; y++)
      for (let x = x0; x <= x0 + n.w / GRID; x++) wall[y * W + x] = 1;
  }
  const outs = new Map(), ins = new Map();
  for (const e of g.edges) {
    (outs.get(e.from) ?? outs.set(e.from, []).get(e.from)).push(e.id);
    (ins.get(e.to) ?? ins.set(e.to, []).get(e.to)).push(e.id);
  }
  const port = (nodeId, edgeId, side) => {
    const n = byId.get(nodeId), p = pos.get(nodeId);
    const list = (side === "out" ? outs : ins).get(nodeId);
    const k = list.indexOf(edgeId);
    const cells = n.h / GRID;
    const yCell = Math.round(((k + 1) * cells) / (list.length + 1));
    const x = side === "out" ? p.x + n.w : p.x;
    return { x: Math.floor(x / GRID) - ox, y: Math.floor(p.y / GRID) - oy + yCell };
  };
  const DX = [1, 0, -1, 0], DY = [0, 1, 0, -1];
  const routes = new Map();
  // route longer streams first: they have fewer choices
  const order = [...g.edges].sort((a, b) => {
    const la = Math.abs(pos.get(a.to).x - pos.get(a.from).x);
    const lb = Math.abs(pos.get(b.to).x - pos.get(b.from).x);
    return lb - la || (a.id < b.id ? -1 : 1);
  });
  for (const e of order) {
    const s = port(e.from, e.id, "out"), t = port(e.to, e.id, "in");
    const start = { x: s.x + 1, y: s.y }, goal = { x: t.x - 1, y: t.y };
    const key = (x, y, d) => (y * W + x) * 4 + d;
    const dist = new Float64Array(W * H * 4).fill(Infinity);
    const prev = new Int32Array(W * H * 4).fill(-1);
    const heap = [];
    const push = (f, k) => { heap.push([f, k]); let i = heap.length - 1;
      while (i > 0) { const j = (i - 1) >> 1; if (heap[j][0] <= heap[i][0]) break; [heap[i], heap[j]] = [heap[j], heap[i]]; i = j; } };
    const pop = () => { const top = heap[0]; const last = heap.pop();
      if (heap.length) { heap[0] = last; let i = 0;
        for (;;) { const l = 2 * i + 1, r = l + 1; let m = i;
          if (l < heap.length && heap[l][0] < heap[m][0]) m = l;
          if (r < heap.length && heap[r][0] < heap[m][0]) m = r;
          if (m === i) break; [heap[i], heap[m]] = [heap[m], heap[i]]; i = m; } }
      return top; };
    const h = (x, y) => Math.abs(x - goal.x) + Math.abs(y - goal.y);
    const k0 = key(start.x, start.y, 0);
    dist[k0] = 0; push(h(start.x, start.y), k0);
    let found = -1;
    while (heap.length) {
      const [, k] = pop();
      const d = k & 3, cell = k >> 2, x = cell % W, y = (cell / W) | 0;
      if (x === goal.x && y === goal.y && d === 0) { found = k; break; }
      for (let nd = 0; nd < 4; nd++) {
        if (nd === ((d + 2) & 3)) continue;
        const nx = x + DX[nd], ny = y + DY[nd];
        if (nx < 0 || ny < 0 || nx >= W || ny >= H) continue;
        const atEnd = (nx === goal.x && ny === goal.y);
        if (wall[ny * W + nx] && !atEnd) continue;
        const c = dist[k] + 1 + (nd !== d ? BEND : 0) + (used[ny * W + nx] ? CROSS : 0);
        const nk = key(nx, ny, nd);
        if (c < dist[nk]) { dist[nk] = c; prev[nk] = k; push(c + h(nx, ny), nk); }
      }
    }
    if (found < 0) { routes.set(e.id, null); continue; }
    const cells = [];
    for (let k = found; k >= 0; k = prev[k]) cells.push(k >> 2);
    cells.reverse();
    for (const c of cells) used[c] = 1;
    const pts = [{ x: s.x, y: s.y }, ...cells.map((c) => ({ x: c % W, y: (c / W) | 0 })), { x: t.x, y: t.y }];
    // keep the corners only, in pixels
    const out = [pts[0]];
    for (let i = 1; i < pts.length - 1; i++) {
      const a = pts[i - 1], b = pts[i], c = pts[i + 1];
      if ((a.x === b.x) !== (b.x === c.x)) out.push(b);
    }
    out.push(pts[pts.length - 1]);
    routes.set(e.id, out.map((p) => ({ x: (p.x + ox) * GRID, y: (p.y + oy) * GRID })));
  }
  return routes;
}

// ---------- measures
function measure(g, L) {
  let bends = 0, length = 0, missing = 0, throughBlocks = 0, crossings = 0;
  const segs = [];
  for (const e of g.edges) {
    const r = L.routes.get(e.id);
    if (!r) { missing++; continue; }
    bends += r.length - 2;
    for (let i = 0; i + 1 < r.length; i++) {
      length += Math.abs(r[i + 1].x - r[i].x) + Math.abs(r[i + 1].y - r[i].y);
      segs.push({ e: e.id, a: r[i], b: r[i + 1] });
    }
  }
  for (let i = 0; i < segs.length; i++)
    for (let j = i + 1; j < segs.length; j++) {
      const s = segs[i], t = segs[j];
      if (s.e === t.e) continue;
      const sh = s.a.y === s.b.y, th = t.a.y === t.b.y;
      if (sh === th) continue;
      const [h, v] = sh ? [s, t] : [t, s];
      const x = v.a.x, y = h.a.y;
      if (x > Math.min(h.a.x, h.b.x) && x < Math.max(h.a.x, h.b.x) &&
          y > Math.min(v.a.y, v.b.y) && y < Math.max(v.a.y, v.b.y)) crossings++;
    }
  for (const s of segs)
    for (const n of g.nodes) {
      const p = L.pos.get(n.id);
      const x0 = p.x + 1, y0 = p.y + 1, x1 = p.x + n.w - 1, y1 = p.y + n.h - 1;
      const sx0 = Math.min(s.a.x, s.b.x), sx1 = Math.max(s.a.x, s.b.x);
      const sy0 = Math.min(s.a.y, s.b.y), sy1 = Math.max(s.a.y, s.b.y);
      if (sx1 > x0 && sx0 < x1 && sy1 > y0 && sy0 < y1) { throughBlocks++; break; }
    }
  return { bends, length: Math.round(length), crossings, throughBlocks, missing };
}

// ---------- drawing
function svg(g, L, title) {
  let maxX = 0, maxY = 0;
  for (const n of g.nodes) { const p = L.pos.get(n.id); maxX = Math.max(maxX, p.x + n.w); maxY = Math.max(maxY, p.y + n.h); }
  const W = maxX + 80, H = maxY + 40;
  let s = `<figure><figcaption>${title}</figcaption><svg width="${W}" height="${H}" viewBox="-20 -20 ${W} ${H}">`;
  s += `<defs><pattern id="g" width="${GRID}" height="${GRID}" patternUnits="userSpaceOnUse"><path d="M ${GRID} 0 L 0 0 0 ${GRID}" fill="none" stroke="#eef0f3" stroke-width="0.5"/></pattern></defs>`;
  s += `<rect x="-20" y="-20" width="${W}" height="${H}" fill="url(#g)"/>`;
  for (const e of g.edges) {
    const r = L.routes.get(e.id);
    if (!r) continue;
    s += `<polyline points="${r.map((p) => `${p.x},${p.y}`).join(" ")}" fill="none" stroke="#1f2933" stroke-width="1"/>`;
    const end = r[r.length - 1], b = r[r.length - 2];
    const dx = Math.sign(end.x - b.x), dy = Math.sign(end.y - b.y);
    s += `<path d="M ${end.x} ${end.y} l ${-6 * dx - 3 * dy} ${-6 * dy - 3 * dx} l ${6 * dy} ${6 * dx} z" fill="#1f2933"/>`;
  }
  for (const n of g.nodes) {
    const p = L.pos.get(n.id);
    const unit = n.type !== "feed" && n.type !== "product";
    s += unit
      ? `<rect x="${p.x}" y="${p.y}" width="${n.w}" height="${n.h}" fill="#fff" stroke="#1f2933" stroke-width="1.25"/>`
      : `<rect x="${p.x}" y="${p.y}" width="${n.w}" height="${n.h}" fill="#fff" stroke="#52606d" stroke-dasharray="2 2"/>`;
    s += `<text x="${p.x + n.w / 2}" y="${p.y + n.h + 11}" font-size="10" text-anchor="middle" fill="#3e4c59">${n.label}</text>`;
  }
  return s + "</svg></figure>";
}

const results = [];
let html = `<!doctype html><meta charset="utf-8"><title>M14 layout spike</title>
<style>body{font:12px 'Segoe UI',sans-serif;margin:16px;color:#1f2933}
h2{font-size:13px;margin:24px 0 4px;border-bottom:1px solid #cbd2d9}
.row{display:flex;gap:24px;align-items:flex-start;flex-wrap:wrap}
figure{margin:0;border:1px solid #e4e7eb}figcaption{font-size:11px;padding:2px 6px;background:#f5f7fa;border-bottom:1px solid #e4e7eb}</style>
<h1 style="font-size:14px">Layout spike: elkjs layered (orthogonal) against dagre with our A* router</h1>`;
for (const f of reports(ROOT)) {
  const report = JSON.parse(fs.readFileSync(f, "utf8"));
  if (!report.units) continue;
  const g = graph(report);
  const name = path.relative(ROOT, f).replaceAll("\\", "/");
  const e1 = await byElk(g), e2 = await byElk(g);
  const d1 = byDagre(g), d2 = byDagre(g);
  const same = (a, b) => JSON.stringify([...a.pos], null) === JSON.stringify([...b.pos]) &&
    JSON.stringify([...a.routes]) === JSON.stringify([...b.routes]);
  const r = {
    file: name, units: report.units.length, streams: g.edges.length,
    elk: { ms: +e1.ms.toFixed(1), deterministic: same(e1, e2), ...measure(g, e1) },
    dagre_astar: { ms: +d1.ms.toFixed(1), route_ms: +d1.routeMs.toFixed(1), deterministic: same(d1, d2), ...measure(g, d1) },
  };
  results.push(r);
  const m = (x) => `bends ${x.bends}, crossings ${x.crossings}, through blocks ${x.throughBlocks}, unrouted ${x.missing}`;
  html += `<h2>${name}: ${r.units} units, ${r.streams} streams</h2><div class="row">` +
    svg(g, e1, `elkjs, ${r.elk.ms} ms: ${m(r.elk)}`) +
    svg(g, d1, `dagre + A*, ${r.dagre_astar.ms} + ${r.dagre_astar.route_ms} ms: ${m(r.dagre_astar)}`) + `</div>`;
}
fs.writeFileSync("layouts.html", html);
fs.writeFileSync("layout_report.json", JSON.stringify(results, null, 1) + "\n");
const sum = (k, f) => results.reduce((a, r) => a + r[k][f], 0);
for (const k of ["elk", "dagre_astar"])
  console.log(k, "bends", sum(k, "bends"), "crossings", sum(k, "crossings"), "through", sum(k, "throughBlocks"),
    "unrouted", sum(k, "missing"), "ms", sum(k, "ms").toFixed(0), "deterministic", results.every((r) => r[k].deterministic));
const big = results.reduce((a, r) => (r.units > a.units ? r : a));
console.log("largest:", big.file, big.units, "units", big.streams, "streams");
