// The diagram (M14 step 12, D9): a flowsheet drawn from the service's
// `reflux/flowsheet`, its units and its feeds' and products' tags placed by
// the file's [diagram] (D6) or the automatic layout (D10), its streams
// routed between their ports (route.ts). What a selection's moves, aligning
// and distributing make, and the edits that write them to the file (D5).
// Plain functions over plain data, so Vitest runs them.

import type { Operation } from './basis';
import { loopRadius, type Controller, type Loop } from './loops';
import { corners as cornersOf, dedupe, route, type Box, type Cell, type End, type Routed } from './route';
import { cell, flipped, symbolOf, tagOf, type Drawn, type Flip, type PortPlace, type Side } from './symbols';

/** A port as the service gives it: its stream and where the file names it. */
export interface SheetPort {
  name: string;
  dir: 'in' | 'out';
  /** '' for an open port (file format 9: the owner's notes of 2026-12-23). */
  stream: string;
  key: string;
  index: number | null;
}

export interface SheetUnit {
  name: string;
  type: string;
  ports: SheetPort[];
}

export interface Layout {
  units: { name: string; at: [number, number]; flip: Flip }[];
  streams: { name: string; bends: [number, number][]; at: [number, number] | null }[];
}

/** `reflux/flowsheet`'s answer (docs/service.md). */
export interface Sheet {
  units: SheetUnit[] | null;
  feeds: string[];
  products: string[];
  layout: Layout;
  /** Its controllers (file format 10). */
  controllers?: Controller[];
  stale: boolean;
  why?: string;
}

/** A sheet of a file that loaded: its units known, the only kind drawn or edited. */
export type LoadedSheet = Sheet & { units: SheetUnit[] };
export const isLoaded = (s: Sheet | null | undefined): s is LoadedSheet => !!s?.units;

/** A message as a sentence: its first letter a capital, one full stop at its end. */
export const sentence = (s: string): string => `${s.charAt(0).toUpperCase()}${s.slice(1).replace(/\.+$/, '')}.`;

export type NodeKind = 'unit' | 'feed' | 'product';

/** A block on the diagram: a unit, or a feed's or product's tag. */
export interface Node {
  /** `unit:NAME`, `feed:NAME`, `product:NAME`. */
  id: string;
  kind: NodeKind;
  name: string;
  d: Drawn;
  /** Its top-left cell. */
  x: number;
  y: number;
}

/** A stream between two blocks' ports, and its bends set by hand. */
export interface Wire {
  stream: string;
  from: { node: string; port: string };
  to: { node: string; port: string };
  bends: Cell[];
}

/** A unit's port with no stream yet: drawn always, and joined by a drag. */
export interface OpenEnd {
  node: string;
  port: string;
}

export interface Drawing {
  nodes: Node[];
  wires: Wire[];
  /** Each open port, in the units' and ports' order; none where every port has its stream. */
  open?: OpenEnd[];
}

export const nodeId = (kind: NodeKind, name: string): string => `${kind}:${name}`;

/**
 * The tree's rows a block is: a unit's or a feed's own, and a feed's or a
 * product's stream. The first is the one chosen when the block is.
 */
export function rowsOf(id: string): string[] {
  const [kind, ...rest] = id.split(':');
  const name = rest.join(':');
  if (kind === 'unit') return [`unit.${name}`];
  return kind === 'feed' ? [`feed.${name}`, `stream.${name}`] : [`stream.${name}`];
}

/**
 * The block a tree row is, by id, or null for a row the diagram doesn't draw:
 * a group, a study, a stream between two units. A unit's or feed's is known
 * by its name, drawn yet or not; a stream's is the tag it's drawn with.
 */
export function blockOfRow(nodes: readonly Node[], row: string): string | null {
  const [kind, ...rest] = row.split('.');
  if (kind === 'unit' || kind === 'feed') return `${kind}:${rest.join('.')}`;
  return nodes.find((n) => rowsOf(n.id).includes(row))?.id ?? null;
}

/** Each block's place, by id: its top-left cell. */
export type Places = ReadonlyMap<string, Cell>;

/** No places: a file with every block placed takes nothing from the automatic layout. */
export const noPlaces: Places = new Map();

/** A selection of blocks by id, each once. */
export type Selection = ReadonlySet<string>;
export const noSelection: Selection = new Set();
export const selectionOf = (ids: Iterable<string>): Selection => new Set(ids);

/** A selection with an id added, or taken out if it was there (Shift and a click). */
export function toggled(sel: Selection, id: string): Selection {
  const out = new Set(sel);
  if (!out.delete(id)) out.add(id);
  return out;
}

/** The places that move a block from where the drawing has it. */
export function changedPlaces(dr: Drawing, places: Places): Places {
  return new Map([...places].filter(([id, c]) => dr.nodes.some((n) => n.id === id && (n.x !== c.x || n.y !== c.y))));
}

/** Places over others: b's where both have a block. */
export const mergedPlaces = (a: Places, b: Places): Places => new Map([...a, ...b]);

/**
 * The flowsheet as blocks and wires, each block where the file's layout
 * puts it, else where `auto` does, else at the origin. A tag's place in the
 * file is its port's cell (D6: a feed's or product's open end).
 */
export function drawingOf(sheet: LoadedSheet, auto: Places = noPlaces): Drawing {
  const units = sheet.units;
  const placed = new Map(sheet.layout.units.map((u) => [u.name, u]));
  const ends = new Map(sheet.layout.streams.map((s) => [s.name, s]));
  const nodes: Node[] = [];
  for (const u of units) {
    const at = placed.get(u.name);
    const d = symbolOf(
      u.type,
      u.ports.filter((p) => p.dir === 'in').map((p) => p.name),
      u.ports.filter((p) => p.dir === 'out').map((p) => p.name),
      at?.flip,
    );
    const id = nodeId('unit', u.name);
    const c = at ? { x: at.at[0], y: at.at[1] } : (auto.get(id) ?? { x: 0, y: 0 });
    nodes.push({ id, kind: 'unit', name: u.name, d, ...c });
  }
  const tag = (kind: 'feed' | 'product', name: string) => {
    const d = tagOf(name, kind);
    const id = nodeId(kind, name);
    const end = ends.get(name)?.at;
    const p = d.ports[0] as PortPlace;
    const c = end ? { x: end[0] - p.x, y: end[1] - p.y } : (auto.get(id) ?? { x: 0, y: 0 });
    nodes.push({ id, kind, name, d, ...c });
  };
  for (const f of sheet.feeds) tag('feed', f);
  for (const p of sheet.products) tag('product', p);

  // Each stream from what makes it (a unit's outlet or a feed) to what
  // takes it (a unit's inlet or a product), in the units' and ports' order.
  const source = new Map<string, Wire['from']>();
  for (const f of sheet.feeds) source.set(f, { node: nodeId('feed', f), port: f });
  for (const u of units)
    for (const p of u.ports)
      if (p.dir === 'out' && p.stream) source.set(p.stream, { node: nodeId('unit', u.name), port: p.name });
  const wires: Wire[] = [];
  const open: OpenEnd[] = [];
  const bendsOf = (s: string) => (ends.get(s)?.bends ?? []).map(([x, y]) => ({ x, y }));
  for (const u of units)
    for (const p of u.ports) {
      if (!p.stream) {
        open.push({ node: nodeId('unit', u.name), port: p.name });
        continue;
      }
      const from = p.dir === 'in' ? source.get(p.stream) : undefined;
      if (from)
        wires.push({
          stream: p.stream,
          from,
          to: { node: nodeId('unit', u.name), port: p.name },
          bends: bendsOf(p.stream),
        });
    }
  for (const p of sheet.products) {
    const from = source.get(p);
    if (from) wires.push({ stream: p, from, to: { node: nodeId('product', p), port: p }, bends: bendsOf(p) });
  }
  // A feed no unit takes yet (format 9, after step 18): its tag's end open.
  // No outlet has a feed's name in a file that loads (two sources), so any
  // port naming it is an inlet taking it.
  const taken = new Set(units.flatMap((u) => u.ports.map((p) => p.stream)));
  for (const f of sheet.feeds) if (!taken.has(f)) open.push({ node: nodeId('feed', f), port: f });
  return open.length ? { nodes, wires, open } : { nodes, wires };
}

/** The blocks the file's layout places, by id. */
export function placedIds(sheet: LoadedSheet): Set<string> {
  const out = new Set(sheet.layout.units.map((u) => nodeId('unit', u.name)));
  const ends = new Set(sheet.layout.streams.filter((s) => s.at).map((s) => s.name));
  for (const f of sheet.feeds) if (ends.has(f)) out.add(nodeId('feed', f));
  for (const p of sheet.products) if (ends.has(p)) out.add(nodeId('product', p));
  return out;
}

/** Whether the file's layout places every block: else the automatic layout is wanted. */
export function placedWhole(sheet: LoadedSheet): boolean {
  const placed = placedIds(sheet);
  return (
    sheet.units.every((u) => placed.has(nodeId('unit', u.name))) &&
    sheet.feeds.every((f) => placed.has(nodeId('feed', f))) &&
    sheet.products.every((p) => placed.has(nodeId('product', p)))
  );
}

export const boxOf = (n: Node): Box => ({ x: n.x, y: n.y, w: n.d.w, h: n.d.h });

/** A port's cell on the grid and its side. */
export function endOf(n: Node, port: string): End | null {
  const p = n.d.ports.find((q) => q.name === port);
  return p ? { x: n.x + p.x, y: n.y + p.y, side: p.side } : null;
}

/** Every stream's line, in the wires' order: the same drawing, the same lines. */
export function linesOf(dr: Drawing): Routed[] {
  const byId = new Map(dr.nodes.map((n) => [n.id, n]));
  const requests = dr.wires.flatMap((w) => {
    const a = byId.get(w.from.node);
    const b = byId.get(w.to.node);
    const from = a && endOf(a, w.from.port);
    const to = b && endOf(b, w.to.port);
    return from && to ? [{ id: w.stream, from, to, via: w.bends }] : [];
  });
  return route(dr.nodes.map(boxOf), requests);
}

/** The drawing with some blocks moved. */
export function placedAt(dr: Drawing, places: Places): Drawing {
  return { ...dr, nodes: dr.nodes.map((n) => ({ ...n, ...places.get(n.id) })) };
}

/** The selection moved by (dx, dy) cells: a nudge, or a drag's. */
export function nudged(dr: Drawing, ids: Selection, dx: number, dy: number): Places {
  return new Map(dr.nodes.filter((n) => ids.has(n.id)).map((n) => [n.id, { x: n.x + dx, y: n.y + dy }]));
}

export type Align = 'left' | 'centre' | 'right' | 'top' | 'middle' | 'bottom';

/** The selection aligned on its bounds' edge or centre (a centre to the whole cell). */
export function aligned(dr: Drawing, ids: Selection, how: Align): Places {
  const sel = dr.nodes.filter((n) => ids.has(n.id));
  if (sel.length < 2) return new Map();
  const left = Math.min(...sel.map((n) => n.x));
  const right = Math.max(...sel.map((n) => n.x + n.d.w));
  const top = Math.min(...sel.map((n) => n.y));
  const bottom = Math.max(...sel.map((n) => n.y + n.d.h));
  const cx = (left + right) / 2;
  const cy = (top + bottom) / 2;
  return new Map(
    sel.map((n) => {
      const at = { x: n.x, y: n.y };
      if (how === 'left') at.x = left;
      else if (how === 'right') at.x = right - n.d.w;
      else if (how === 'centre') at.x = Math.round(cx - n.d.w / 2);
      else if (how === 'top') at.y = top;
      else if (how === 'bottom') at.y = bottom - n.d.h;
      else at.y = Math.round(cy - n.d.h / 2);
      return [n.id, at];
    }),
  );
}

/**
 * The selection spaced evenly across or down between its first and last
 * blocks (by their centres), the gaps between them equal to the cell.
 */
export function distributed(dr: Drawing, ids: Selection, axis: 'across' | 'down'): Places {
  const sel = dr.nodes.filter((n) => ids.has(n.id));
  if (sel.length < 3) return new Map();
  const across = axis === 'across';
  const pos = (n: Node) => (across ? n.x : n.y);
  const size = (n: Node) => (across ? n.d.w : n.d.h);
  const sorted = [...sel].sort((a, b) => pos(a) + size(a) / 2 - (pos(b) + size(b) / 2) || a.id.localeCompare(b.id));
  const first = sorted[0] as Node;
  const last = sorted.at(-1) as Node;
  const span = pos(last) + size(last) - pos(first);
  const gap = (span - sorted.reduce((t, n) => t + size(n), 0)) / (sorted.length - 1);
  const out = new Map<string, Cell>();
  let at = pos(first);
  for (const n of sorted) {
    out.set(n.id, across ? { x: Math.round(at), y: n.y } : { x: n.x, y: Math.round(at) });
    at += size(n) + gap;
  }
  return out;
}

/**
 * The edits that write blocks' places to the file (D6): a unit's `at`, a
 * tag's port cell. With `whole`, every block's, so that a file laid out
 * automatically keeps the drawing it was shown as.
 */
export function moveOps(dr: Drawing, places: Places, whole: boolean): Operation[] {
  return dr.nodes.flatMap((n): Operation[] => {
    const at = places.get(n.id) ?? (whole ? { x: n.x, y: n.y } : null);
    if (!at) return [];
    if (n.kind === 'unit') return [{ op: 'move', unit: n.name, at: [at.x, at.y] }];
    const p = n.d.ports[0] as PortPlace;
    return [{ op: 'move', stream: n.name, at: [at.x + p.x, at.y + p.y] }];
  });
}

/** Two boxes share a cell, edges included: blocks too close for a stream between. */
export const touching = (a: Box, b: Box): boolean =>
  a.x <= b.x + b.w && b.x <= a.x + a.w && a.y <= b.y + b.h && b.y <= a.y + a.h;

/** A guide shown while dragging: a line across (y) or down (x) at a cell. */
export interface Guide {
  axis: 'x' | 'y';
  at: number;
}

/**
 * Where a dragged block settles, its own place (dx, dy) from where it was:
 * within a cell of lining up a port with the port it's wired to, or its
 * centre with another block's, it's pulled there and the guide shown.
 */
export function guided(dr: Drawing, id: string, dx: number, dy: number): { dx: number; dy: number; guides: Guide[] } {
  const n = dr.nodes.find((m) => m.id === id);
  if (!n) return { dx, dy, guides: [] };
  const byId = new Map(dr.nodes.map((m) => [m.id, m]));
  const pull = { x: Infinity, y: Infinity };
  const take = (axis: 'x' | 'y', delta: number) => {
    if (Math.abs(delta) <= 1 && Math.abs(delta) < Math.abs(pull[axis])) pull[axis] = delta;
  };
  const mine = (p: PortPlace) => ({ x: n.x + dx + p.x, y: n.y + dy + p.y });
  for (const w of dr.wires) {
    const ends: [Wire['from'], Wire['from']][] = [
      [w.from, w.to],
      [w.to, w.from],
    ];
    for (const [a, b] of ends) {
      if (a.node !== id || b.node === id) continue;
      const p = n.d.ports.find((q) => q.name === a.port);
      const other = byId.get(b.node);
      const e = other && endOf(other, b.port);
      if (!p || !e) continue;
      const at = mine(p);
      const across = (s: Side) => s === 'left' || s === 'right';
      if (across(p.side) && across(e.side)) take('y', e.y - at.y);
      else if (!across(p.side) && !across(e.side)) take('x', e.x - at.x);
    }
  }
  for (const m of dr.nodes) {
    if (m.id === id) continue;
    take('x', (m.x * 2 + m.d.w - ((n.x + dx) * 2 + n.d.w)) / 2);
    take('y', (m.y * 2 + m.d.h - ((n.y + dy) * 2 + n.d.h)) / 2);
  }
  const guides: Guide[] = [];
  const ox = Number.isInteger(pull.x) ? pull.x : 0;
  const oy = Number.isInteger(pull.y) ? pull.y : 0;
  if (Number.isInteger(pull.x)) guides.push({ axis: 'x', at: n.x + dx + ox + n.d.w / 2 });
  if (Number.isInteger(pull.y)) guides.push({ axis: 'y', at: n.y + dy + oy + n.d.h / 2 });
  return { dx: dx + ox, dy: dy + oy, guides };
}

/** A routed line in px, for a path's `d`. */
export const pathOfLine = (points: Cell[]): string =>
  points.map((p, i) => `${i ? 'L' : 'M'}${p.x * cell},${p.y * cell}`).join('');

/** A name's place, px: its baseline's start, middle or end. */
export interface Label {
  x: number;
  y: number;
  anchor: 'start' | 'middle' | 'end';
}

/**
 * The px box a name takes at its place: 11 px text, about 6 px a character
 * (Plex Sans averages under it), 9 px above the baseline to 2 below.
 */
export function textBox(l: Label, chars: number): Box {
  const w = chars * 6;
  const x = l.anchor === 'start' ? l.x : l.anchor === 'end' ? l.x - w : l.x - w / 2;
  return { x, y: l.y - 9, w, h: 11 };
}

/** Two px boxes overlap: sharing an edge isn't overlapping. */
export const overlapping = (a: Box, b: Box): boolean =>
  a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;

/**
 * The places a unit's name tries in turn, px: where its symbol puts it, then
 * below, above, above and clear of its state's mark, beside its middle, its
 * top or its foot, further below or above.
 */
export function unitTries(n: Node): Label[] {
  const x = n.x * cell;
  const y = n.y * cell;
  const W = n.d.w * cell;
  const H = n.d.h * cell;
  return [
    { x: x + n.d.label.x, y: y + n.d.label.y, anchor: n.d.label.anchor },
    { x: x + W / 2, y: y + H + 12, anchor: 'middle' },
    { x: x + W / 2, y: y - 5, anchor: 'middle' },
    { x: x + W, y: y - 5, anchor: 'end' },
    { x: x + W + 5, y: y + H / 2 + 4, anchor: 'start' },
    { x: x - 5, y: y + H / 2 + 4, anchor: 'end' },
    { x: x + W + 5, y: y + 12, anchor: 'start' },
    { x: x - 5, y: y + 12, anchor: 'end' },
    { x: x + W + 5, y: y + H - 4, anchor: 'start' },
    { x: x - 5, y: y + H - 4, anchor: 'end' },
    { x: x + W / 2, y: y + H + 24, anchor: 'middle' },
    { x: x + W / 2, y: y - 17, anchor: 'middle' },
    { x: x + W + 5, y: y + H + 12, anchor: 'start' },
    { x: x - 5, y: y + H + 12, anchor: 'end' },
    { x: x + W / 2, y: y + H + 36, anchor: 'middle' },
  ];
}

/**
 * Every name's place, px, none on a line, a block or another name (the
 * owner's note, 2026-12-22: names were on lines where blocks crowd). A
 * unit's goes at the first of its tries that's free (unitTries); a
 * stream's above a run across of three cells or more, the longest first,
 * else below it, else beside a run down. A stream whose name finds no free
 * place has none drawn (its line says it on hover); a unit's takes its
 * symbol's place regardless.
 */
export function namesOf(
  dr: Drawing,
  lines: Routed[],
  untold: ReadonlySet<string> = new Set(),
  loops: readonly Loop[] = [],
): { units: Map<string, Label>; streams: Map<string, Label>; loops: Map<string, Label> } {
  const taken: Box[] = dr.nodes.map((n) => ({ x: n.x * cell, y: n.y * cell, w: n.d.w * cell, h: n.d.h * cell }));
  // Each unit's and feed's state is marked at its corner, 6 px of it.
  for (const n of dr.nodes)
    if (n.kind !== 'product') taken.push({ x: (n.x + n.d.w) * cell + 2, y: n.y * cell - 8, w: 6, h: 6 });
  for (const l of loops) {
    const r = loopRadius;
    taken.push({ x: l.x * cell - r, y: l.y * cell - r, w: 2 * r, h: 2 * r });
  }
  for (const l of [...lines, ...loops.flatMap((x) => x.signals)])
    for (let i = 1; i < l.points.length; i++) {
      const a = l.points[i - 1] as Cell;
      const b = l.points[i] as Cell;
      taken.push({
        x: Math.min(a.x, b.x) * cell - 1,
        y: Math.min(a.y, b.y) * cell - 1,
        w: Math.abs(b.x - a.x) * cell + 2,
        h: Math.abs(b.y - a.y) * cell + 2,
      });
    }
  const free = (l: Label, chars: number) => {
    const box = textBox(l, chars);
    return !taken.some((t) => overlapping(t, box));
  };
  const units = new Map<string, Label>();
  for (const n of dr.nodes) {
    if (n.kind !== 'unit') continue;
    const tries = unitTries(n);
    const own = tries[0] as Label;
    const at = tries.find((t) => free(t, n.name.length)) ?? own;
    units.set(n.id, at);
    taken.push(textBox(at, n.name.length));
  }
  const circles = new Map<string, Label>();
  for (const l of loops) {
    const [x, y, r] = [l.x * cell, l.y * cell, loopRadius];
    const tries: Label[] = [
      { x: x + r, y: y - r + 2, anchor: 'start' },
      { x: x + r + 4, y: y + 4, anchor: 'start' },
      { x: x - r, y: y - r + 2, anchor: 'end' },
      { x: x - r - 4, y: y + 4, anchor: 'end' },
      { x, y: y - r - 4, anchor: 'middle' },
      { x, y: y + r + 12, anchor: 'middle' },
      { x: x - r, y: y + r + 6, anchor: 'end' },
    ];
    const at = tries.find((t) => free(t, l.name.length)) ?? (tries[0] as Label);
    circles.set(l.name, at);
    taken.push(textBox(at, l.name.length));
  }
  const streams = new Map<string, Label>();
  for (const l of lines) {
    if (untold.has(l.id)) continue;
    const runs: { a: Cell; b: Cell; across: boolean; len: number }[] = [];
    for (let i = 1; i < l.points.length; i++) {
      const a = l.points[i - 1] as Cell;
      const b = l.points[i] as Cell;
      runs.push({ a, b, across: a.y === b.y, len: Math.abs(b.x - a.x) + Math.abs(b.y - a.y) });
    }
    // A run across of three cells or more first, the longest first; then runs down.
    const rank = (r: (typeof runs)[number]) => (r.across && r.len >= 3 ? 1000 : 0) + r.len;
    runs.sort((p, q) => rank(q) - rank(p));
    const tries: Label[] = [];
    for (const r of runs) {
      const x0 = Math.min(r.a.x, r.b.x) * cell;
      const y0 = Math.min(r.a.y, r.b.y) * cell;
      const span = r.len * cell;
      if (r.across) {
        for (const f of [0.5, 0.3, 0.7]) {
          tries.push({ x: x0 + span * f, y: y0 - 4, anchor: 'middle' });
          tries.push({ x: x0 + span * f, y: y0 + 12, anchor: 'middle' });
        }
      } else {
        for (const f of [0.5, 0.3, 0.7]) {
          tries.push({ x: x0 + 4, y: y0 + span * f + 4, anchor: 'start' });
          tries.push({ x: x0 - 4, y: y0 + span * f + 4, anchor: 'end' });
        }
      }
    }
    const at = tries.find((t) => free(t, l.id.length));
    if (!at) continue;
    streams.set(l.id, at);
    taken.push(textBox(at, l.id.length));
  }
  return { units, streams, loops: circles };
}

/** The drawing's bounds, cells: its blocks and its lines, a controller's too. */
export function boundsOf(dr: Drawing, lines: Routed[], loops: readonly Loop[] = []): Box {
  const xs: number[] = [];
  const ys: number[] = [];
  for (const n of dr.nodes) {
    xs.push(n.x, n.x + n.d.w);
    ys.push(n.y, n.y + n.d.h);
  }
  for (const l of [...lines, ...loops.flatMap((x) => x.signals)])
    for (const p of l.points) {
      xs.push(p.x);
      ys.push(p.y);
    }
  for (const l of loops) {
    xs.push(l.x - 2, l.x + 2);
    ys.push(l.y - 2, l.y + 2);
  }
  if (!xs.length) return { x: 0, y: 0, w: 0, h: 0 };
  const x = Math.min(...xs);
  const y = Math.min(...ys);
  return { x, y, w: Math.max(...xs) - x, h: Math.max(...ys) - y };
}

export { cornersOf as corners };

/**
 * A line drawn plainly while its block is dragged: out of each port a cell,
 * then across and down between them. The router draws it once it's dropped.
 */
export function previewLine(from: End, to: End): Cell[] {
  const step: Record<Side, Cell> = {
    left: { x: -1, y: 0 },
    right: { x: 1, y: 0 },
    top: { x: 0, y: -1 },
    bottom: { x: 0, y: 1 },
  };
  const a = { x: from.x + step[from.side].x, y: from.y + step[from.side].y };
  const b = { x: to.x + step[to.side].x, y: to.y + step[to.side].y };
  const m = Math.round((a.x + b.x) / 2);
  return cornersOf(dedupe([{ x: from.x, y: from.y }, a, { x: m, y: a.y }, { x: m, y: b.y }, b, { x: to.x, y: to.y }]));
}

// --- Editing on the diagram (step 14): each change a `reflux/edit` (D5) ---

/** Every stream's name in the flowsheet: its feeds and its units' ports'. */
export function streamNames(sheet: LoadedSheet): Set<string> {
  return new Set([...sheet.feeds, ...sheet.units.flatMap((u) => u.ports.map((p) => p.stream).filter((x) => x))]);
}

/** A name like `base`, numbered, that no unit or stream has: heater1, heater2, … */
export function freshName(sheet: LoadedSheet, base: string, taken: Set<string> = new Set()): string {
  const used = new Set([...sheet.units.map((u) => u.name), ...streamNames(sheet), ...taken]);
  for (let i = 1; ; i++) if (!used.has(`${base}${i}`)) return `${base}${i}`;
}

/** Where a stream is taken: the unit's port as the file names it, or none (a product, or no stream). */
export function takerOf(sheet: LoadedSheet, stream: string): Joined | null {
  return endWith(sheet, stream, 'in');
}

/** Which outlet makes a stream, or none (a feed, or no stream). */
export function makerOf(sheet: LoadedSheet, stream: string): Joined | null {
  return endWith(sheet, stream, 'out');
}

/** A unit's port, at one end of a stream. */
export interface Joined {
  unit: string;
  port: SheetPort;
}

function endWith(sheet: LoadedSheet, stream: string, dir: 'in' | 'out'): Joined | null {
  if (!stream) return null;
  for (const u of sheet.units)
    for (const p of u.ports) if (p.dir === dir && p.stream === stream) return { unit: u.name, port: p };
  return null;
}

export const connectOp = (unit: string, port: SheetPort, stream: string): Operation => ({
  op: 'connect',
  unit,
  port: port.key,
  stream,
  ...(port.index === null ? {} : { index: port.index }),
});

/** A node's kind and name: the name is the whole of the id after the kind, colons and all. */
function nodeOf(id: string): { kind: string; name: string } {
  // A split always has a first part.
  const [kind, ...rest] = id.split(':');
  return { kind: kind as string, name: rest.join(':') };
}

/**
 * Blocks removed: a unit with its tables, a feed. A unit with one inlet and
 * one outlet that a unit takes goes with the connect that bridges it (D5:
 * the file must still load).
 */
export function removeOps(sheet: LoadedSheet, ids: Iterable<string>): Operation[] {
  const ops: Operation[] = [];
  const all = new Set(ids);
  for (const id of all) {
    const { kind, name } = nodeOf(id);
    if (kind === 'feed') ops.push({ op: 'remove', key: ['feed', name] });
    if (kind !== 'unit') continue;
    const u = sheet.units.find((x) => x.name === name);
    if (!u) continue;
    ops.push({ op: 'remove', key: ['unit', name] });
    const ins = u.ports.filter((p) => p.dir === 'in');
    const outs = u.ports.filter((p) => p.dir === 'out');
    const taker = ins.length === 1 && outs.length === 1 ? takerOf(sheet, (outs[0] as SheetPort).stream) : null;
    if (taker && !all.has(nodeId('unit', taker.unit)))
      ops.push(connectOp(taker.unit, taker.port, (ins[0] as SheetPort).stream));
  }
  return ops;
}

/**
 * Two ports joined: the inlet takes the outlet's stream; a product's tag
 * names the unit's outlet. An open outlet gives the two a new stream, named
 * for it; an inlet dropped on a product's tag takes that product. Null where
 * the two can't be joined (both out, an inlet to an inlet, a tag to a tag).
 */
export function connectOps(
  sheet: LoadedSheet,
  a: { node: string; port: string },
  b: { node: string; port: string },
): Operation[] | null {
  const portOf = (e: { node: string; port: string }) => {
    const { kind, name } = nodeOf(e.node);
    if (kind === 'feed') return { kind, name, port: null, dir: 'out' as const, stream: name };
    if (kind === 'product') return { kind, name, port: null, dir: 'in' as const, stream: name };
    const p = sheet.units.find((u) => u.name === name)?.ports.find((q) => q.name === e.port);
    return p ? { kind, name, port: p, dir: p.dir, stream: p.stream } : null;
  };
  const x = portOf(a);
  const y = portOf(b);
  if (!x || !y) return null;
  // A unit's port and a product's tag: the port takes the product's stream
  // (an inlet what went nowhere; an outlet that name).
  const tagged = x.kind === 'product' ? ([y, x] as const) : y.kind === 'product' ? ([x, y] as const) : null;
  if (tagged?.[0].port) return [connectOp(tagged[0].name, tagged[0].port, tagged[1].stream)];
  if (x.dir === y.dir) return null;
  const [out, inn] = x.dir === 'out' ? [x, y] : [y, x];
  if (out.port && !out.stream && inn.port) {
    const s = freshName(sheet, `${out.name}_${out.port.name}`.replace(/[^A-Za-z0-9_]/g, '_'));
    return [connectOp(out.name, out.port, s), connectOp(inn.name, inn.port, s)];
  }
  if (inn.port) return [connectOp(inn.name, inn.port, out.stream)];
  return null;
}

/**
 * An open outlet given a stream of its own, a new product, named for it:
 * the drag from it let go on nothing. Null for a port that isn't an open
 * outlet: an inlet has to take a stream something makes.
 */
export function productOps(sheet: LoadedSheet, end: { node: string; port: string }): Operation[] | null {
  const { kind, name } = nodeOf(end.node);
  const p = kind === 'unit' ? sheet.units.find((u) => u.name === name)?.ports.find((q) => q.name === end.port) : null;
  if (!p || p.dir !== 'out' || p.stream) return null;
  return [connectOp(name, p, freshName(sheet, `${name}_${p.name}`.replace(/[^A-Za-z0-9_]/g, '_')))];
}

/** The stream whose line passes nearest a cell, within `reach` cells: where a dropped unit goes. */
export function lineNear(lines: Routed[], c: Cell, reach = 2): string | null {
  let best: { id: string; d: number } | null = null;
  for (const l of lines)
    for (let i = 1; i < l.points.length; i++) {
      const a = l.points[i - 1] as Cell;
      const b = l.points[i] as Cell;
      const x = Math.min(Math.max(c.x, Math.min(a.x, b.x)), Math.max(a.x, b.x));
      const y = Math.min(Math.max(c.y, Math.min(a.y, b.y)), Math.max(a.y, b.y));
      const d = Math.abs(c.x - x) + Math.abs(c.y - y);
      if (d <= reach && (!best || d < best.d)) best = { id: l.id, d };
    }
  return best?.id ?? null;
}

/**
 * Where a unit put from the keyboard goes (criterion 11: the palette by
 * Enter): on the stream leaving the selected block, or reaching it if none
 * leaves (a product's tag), its symbol `d` centred on the middle of that
 * line's longest run, as if dropped there. None for a block with no stream.
 */
export function keyPlace(
  dr: Drawing,
  lines: Routed[],
  id: string,
  d: { w: number; h: number },
): { stream: string; at: Cell } | null {
  const w = dr.wires.find((x) => x.from.node === id) ?? dr.wires.find((x) => x.to.node === id);
  const pts = w && lines.find((l) => l.id === w.stream)?.points;
  if (!w || !pts || pts.length < 2) return null;
  // The first run to start with: any `most` at or below its length picks the same.
  let run = 1;
  let most = -1;
  for (let i = 1; i < pts.length; i++) {
    const a = pts[i - 1] as Cell;
    const b = pts[i] as Cell;
    const n = Math.abs(b.x - a.x) + Math.abs(b.y - a.y);
    if (n > most) [run, most] = [i, n];
  }
  const a = pts[run - 1] as Cell;
  const b = pts[run] as Cell;
  const c = { x: Math.round((a.x + b.x) / 2), y: Math.round((a.y + b.y) / 2) };
  return { stream: w.stream, at: { x: c.x - Math.floor(d.w / 2), y: c.y - Math.floor(d.h / 2) } };
}

/** Each unit's and feed's state as the tree has it, by the diagram's id (`unit.X` is `unit:X`). */
export function blockStates<T extends { id: string }>(rows: T[]): ReadonlyMap<string, T> {
  return new Map(rows.filter((n) => /^(unit|feed)\./.test(n.id)).map((n) => [n.id.replace('.', ':'), n]));
}

/**
 * The selected units flipped one way more, each from its own flip: one
 * edit. A file without every block's place gets them first, so the drawing
 * it was shown as is kept and the flip has a block to belong to (D6).
 */
export function flipOps(sheet: LoadedSheet, dr: Drawing, ids: Selection, axis: 'horizontal' | 'vertical'): Operation[] {
  const units = dr.nodes.filter((n) => n.kind === 'unit' && ids.has(n.id));
  if (!units.length) return [];
  const flips = units.map((n): Operation => ({ op: 'flip', unit: n.name, flip: flipped(n.d.flip, axis) }));
  return [...(placedWhole(sheet) ? [] : moveOps(dr, noPlaces, true)), ...flips];
}

/**
 * A flowsheet opens in its diagram, its main view (the owner, 2026-12-22),
 * when it has a unit to draw; a file with none (a new flowsheet, a file of
 * reactions or a fit) in its text. Decided as a tab opens, never after, so
 * typing the first unit doesn't take the text away.
 */
export const opensAsDiagram = (text: string): boolean => /^[ \t]*\[[ \t]*unit[ \t]*\./m.test(text);
