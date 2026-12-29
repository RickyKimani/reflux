// The diagram's streams routed (M14 step 13, D9): orthogonal paths on the
// grid's points by A*, around every block, leaving a port straight out of
// its side and arriving straight in, a cost for each cell, more for each
// bend, more again for running along another stream and a little for
// crossing one. Streams are routed one after another in the order given, so
// the same drawing gives the same lines. A stream's bends set by hand are
// cells it passes through in order. Plain functions, so Vitest runs them.

import type { Side } from './symbols';

export interface Cell {
  x: number;
  y: number;
}

/** A block: its top-left cell and size, cells. No stream passes over it or along its edge. */
export interface Box {
  x: number;
  y: number;
  w: number;
  h: number;
}

/** A stream's end: a port's cell, on its block's edge, and the side it's on. */
export interface End extends Cell {
  side: Side;
}

export interface Request {
  id: string;
  from: End;
  to: End;
  /** Cells it passes through, in order: bends set by hand. */
  via: Cell[];
}

export interface Routed {
  id: string;
  /** Its ends and every corner between, in order. */
  points: Cell[];
  /** No path kept clear of the blocks: drawn straight across them, to be seen and moved. */
  blocked: boolean;
}

export const costs = { cell: 1, bend: 6, along: 8, cross: 2 };

// Directions: right, down, left, up.
const dx = [1, 0, -1, 0];
const dy = [0, 1, 0, -1];
const outward: Record<Side, number> = { right: 0, bottom: 1, left: 2, top: 3 };

/**
 * A binary heap of state indexes by cost. It's deterministic, so a search is
 * the same every time; ties go as the heap has them (an order of arrival
 * kept to break them moved no line of the 24 flowsheets: step 14).
 */
class Heap {
  private keys: number[] = [];
  private items: number[] = [];
  get size(): number {
    return this.items.length;
  }
  push(item: number, key: number): void {
    this.items.push(item);
    this.keys.push(key);
    let i = this.items.length - 1;
    while (i > 0) {
      const p = (i - 1) >> 1;
      if (!this.less(i, p)) break;
      this.swap(i, p);
      i = p;
    }
  }
  pop(): number {
    const top = this.items[0] as number; // never popped empty: the search checks its size
    const last = this.items.length - 1;
    this.swap(0, last);
    this.items.pop();
    this.keys.pop();
    let i = 0;
    for (;;) {
      const l = 2 * i + 1;
      const r = l + 1;
      let m = i;
      if (l < this.items.length && this.less(l, m)) m = l;
      if (r < this.items.length && this.less(r, m)) m = r;
      if (m === i) break;
      this.swap(i, m);
      i = m;
    }
    return top;
  }
  private less(a: number, b: number): boolean {
    const ka = this.keys[a] ?? 0;
    const kb = this.keys[b] ?? 0;
    return ka < kb;
  }
  private swap(a: number, b: number): void {
    for (const arr of [this.items, this.keys]) {
      const t = arr[a] ?? 0;
      arr[a] = arr[b] ?? 0;
      arr[b] = t;
    }
  }
}

/** The grid the search runs on: the blocks' and ends' bounds and a margin, the blocks' cells marked. */
class Grid {
  readonly x0: number;
  readonly y0: number;
  readonly w: number;
  readonly h: number;
  readonly blocked: Uint8Array;
  /** Cells a stream runs through, by orientation: 1 across, 2 up and down. */
  readonly used: Uint8Array;
  /** A search's costs and steps by state (cell × heading), valid where `stamp` is the search's. */
  readonly best: Float64Array;
  readonly came: Int32Array;
  readonly stamp: Int32Array;
  searches = 0;
  constructor(boxes: Box[], cells: Cell[], margin: number) {
    let x0 = Infinity;
    let y0 = Infinity;
    let x1 = -Infinity;
    let y1 = -Infinity;
    for (const b of boxes) {
      x0 = Math.min(x0, b.x);
      y0 = Math.min(y0, b.y);
      x1 = Math.max(x1, b.x + b.w);
      y1 = Math.max(y1, b.y + b.h);
    }
    for (const c of cells) {
      x0 = Math.min(x0, c.x);
      y0 = Math.min(y0, c.y);
      x1 = Math.max(x1, c.x);
      y1 = Math.max(y1, c.y);
    }
    this.x0 = x0 - margin;
    this.y0 = y0 - margin;
    this.w = x1 - x0 + 2 * margin + 1;
    this.h = y1 - y0 + 2 * margin + 1;
    this.blocked = new Uint8Array(this.w * this.h);
    this.used = new Uint8Array(this.w * this.h);
    this.best = new Float64Array(this.w * this.h * 4);
    this.came = new Int32Array(this.w * this.h * 4);
    this.stamp = new Int32Array(this.w * this.h * 4);
    for (const b of boxes)
      for (let y = b.y; y <= b.y + b.h; y++) for (let x = b.x; x <= b.x + b.w; x++) this.blocked[this.at(x, y)] = 1;
  }
  inside(x: number, y: number): boolean {
    return x >= this.x0 && y >= this.y0 && x < this.x0 + this.w && y < this.y0 + this.h;
  }
  at(x: number, y: number): number {
    return (y - this.y0) * this.w + (x - this.x0);
  }
}

/**
 * The cheapest path from a cell, heading d0 there (a turn from it costs a
 * bend; `straight`, none allowed), to a cell, arriving heading d1 (or any,
 * −1): its cells in order, or null. The ends may be on a block's edge
 * (`free`); every cell between must be clear.
 */
function search(
  g: Grid,
  from: Cell,
  d0: number,
  straight: boolean,
  to: Cell,
  d1: number,
  free: Set<number>,
): Cell[] | null {
  const id = ++g.searches;
  const { best, came, stamp } = g;
  const cost0 = (t: number) => (stamp[t] === id ? (best[t] ?? Infinity) : Infinity);
  const heap = new Heap();
  const target = g.at(to.x, to.y);
  const h = (x: number, y: number) => Math.abs(x - to.x) + Math.abs(y - to.y);
  const start = g.at(from.x, from.y);
  const s0 = start * 4 + d0;
  stamp[s0] = id;
  best[s0] = 0;
  came[s0] = -1;
  heap.push(s0, h(from.x, from.y));
  while (heap.size) {
    const s = heap.pop();
    const d = s & 3;
    const p = s >> 2;
    const x = (p % g.w) + g.x0;
    const y = Math.floor(p / g.w) + g.y0;
    const c = cost0(s);
    if (p === target && (d1 < 0 || d === d1)) {
      const cells: Cell[] = [];
      for (let t = s; t >= 0; t = came[t] as number) {
        const q = t >> 2;
        cells.push({ x: (q % g.w) + g.x0, y: Math.floor(q / g.w) + g.y0 });
      }
      return cells.reverse();
    }
    for (let e = 0; e < 4; e++) {
      if (e === (d + 2) % 4) continue;
      // Out of a port straight: no turn before the first cell.
      if (straight && p === start && e !== d0) continue;
      const nx = x + (dx[e] ?? 0);
      const ny = y + (dy[e] ?? 0);
      if (!g.inside(nx, ny)) continue;
      const q = g.at(nx, ny);
      if (g.blocked[q] && !free.has(q)) continue;
      const along = e % 2 === 0 ? 1 : 2;
      const u = g.used[q] ?? 0;
      const cost =
        c +
        costs.cell +
        (e !== d ? costs.bend : 0) +
        (u & along ? costs.along : 0) +
        (u & ~along & 3 ? costs.cross : 0);
      const t = q * 4 + e;
      if (cost < cost0(t)) {
        stamp[t] = id;
        best[t] = cost;
        came[t] = s;
        heap.push(t, cost + h(nx, ny));
      }
    }
  }
  return null;
}

/** A path's corners: its ends and each cell where it turns. */
export function corners(cells: Cell[]): Cell[] {
  const out: Cell[] = [];
  cells.forEach((c, i) => {
    const a = cells[i - 1];
    const b = cells[i + 1];
    if (!a || !b || (a.x === c.x) !== (c.x === b.x)) out.push(c);
  });
  return out;
}

/**
 * Each stream's line, routed in the order given around the blocks and the
 * lines before it: those routed here, and any `drawn` already, which stay.
 */
export function route(boxes: Box[], requests: Request[], margin = 6, drawn: readonly Routed[] = []): Routed[] {
  // No stream, no grid: its bounds need an end.
  if (!requests.length) return [];
  const ends = [...requests.flatMap((r) => [r.from, r.to, ...r.via]), ...drawn.flatMap((l) => l.points)];
  const g = new Grid(boxes, ends, margin);
  for (const l of drawn)
    for (let i = 1; i < l.points.length; i++) {
      const a = l.points[i - 1] as Cell;
      const b = l.points[i] as Cell;
      const [dx, dy] = [Math.sign(b.x - a.x), Math.sign(b.y - a.y)];
      for (let c = a; c.x !== b.x || c.y !== b.y; c = { x: c.x + dx, y: c.y + dy }) {
        const q = g.at(c.x + dx, c.y + dy);
        g.used[q] = (g.used[q] ?? 0) | (dy === 0 ? 1 : 2);
      }
    }
  return requests.map((r) => {
    const free = new Set([g.at(r.from.x, r.from.y), g.at(r.to.x, r.to.y)]);
    const stops: Cell[] = [r.from, ...r.via, r.to];
    const cells: Cell[] = [];
    let d = outward[r.from.side];
    let ok = true;
    for (let i = 0; i + 1 < stops.length && ok; i++) {
      const a = stops[i] as Cell;
      const b = stops[i + 1] as Cell;
      const last = i + 2 === stops.length;
      const leg = search(g, a, d, i === 0, b, last ? (outward[r.to.side] + 2) % 4 : -1, free);
      if (!leg) {
        ok = false;
        break;
      }
      const tail = leg.at(-1) as Cell;
      const prev = leg.at(-2) ?? a;
      d = tail.x > prev.x ? 0 : tail.y > prev.y ? 1 : tail.x < prev.x ? 2 : 3;
      cells.push(...(cells.length ? leg.slice(1) : leg));
    }
    if (!ok) {
      // Straight across, two bends at most: seen, and moved by hand.
      const m = Math.round((r.from.x + r.to.x) / 2);
      const pts = [
        { x: r.from.x, y: r.from.y },
        { x: m, y: r.from.y },
        { x: m, y: r.to.y },
        { x: r.to.x, y: r.to.y },
      ];
      return { id: r.id, points: corners(dedupe(pts)), blocked: true };
    }
    // Each cell a line enters, marked across or down. Its first, a port on
    // its block's edge, no other line can enter: only a line's own ends are free.
    for (let i = 1; i < cells.length; i++) {
      const a = cells[i - 1] as Cell;
      const b = cells[i] as Cell;
      const q = g.at(b.x, b.y);
      g.used[q] = (g.used[q] ?? 0) | (a.y === b.y ? 1 : 2);
    }
    return { id: r.id, points: corners(cells), blocked: false };
  });
}

/** Cells without a repeat of the one before. */
export function dedupe(cells: Cell[]): Cell[] {
  return cells.filter((c, i) => {
    const p = cells[i - 1];
    return !p || p.x !== c.x || p.y !== c.y;
  });
}
