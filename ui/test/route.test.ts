// The router on its own (route.ts, D9), its claims checked from scratch:
// each line the cheapest by its costs, against a plain Dijkstra over every
// state on the grid it promises (the blocks' and ends' bounds and a
// margin); leaving its port straight and arriving straight in; through no
// block. Then the grid's bounds where a block reaches past its ends, the
// line drawn across when there's no way, ends with no block, and bends set
// by hand with each leg ending each way. diagram.test.ts runs it on every
// testdata flowsheet (drawings.txt).

import { describe, expect, it } from 'vitest';
import { costs, dedupe, route, type Box, type Cell, type End, type Request } from '../src/lib/route';
import type { Side } from '../src/lib/symbols';

const dx = [1, 0, -1, 0];
const dy = [0, 1, 0, -1];
const outward: Record<Side, number> = { right: 0, bottom: 1, left: 2, top: 3 };
const E = (x: number, y: number, side: Side): End => ({ x, y, side });
const pts = (points: Cell[]) => points.map((p) => [p.x, p.y]);

/** A line's cells, a step apart, from its corners. */
function cellsOf(points: Cell[]): Cell[] {
  const out: Cell[] = [];
  points.forEach((p, i) => {
    const q = points[i + 1];
    if (!q) {
      out.push(p);
      return;
    }
    const sx = Math.sign(q.x - p.x);
    const sy = Math.sign(q.y - p.y);
    for (let x = p.x, y = p.y; x !== q.x || y !== q.y; x += sx, y += sy) out.push({ x, y });
  });
  return out;
}

/** The heading of a step, 0 right, 1 down, 2 left, 3 up. */
const heading = (a: Cell, b: Cell) => (b.x > a.x ? 0 : b.y > a.y ? 1 : b.x < a.x ? 2 : 3);

/**
 * The grid the router promises (the blocks' and ends' bounds and a margin),
 * its blocks' cells, and the streams routed so far on it by orientation (1
 * across, 2 down). Cells by index, so a case's searches are quick even
 * under Stryker's instrumentation.
 */
class Model {
  readonly lo: Cell;
  readonly w: number;
  readonly h: number;
  readonly walls: Uint8Array;
  readonly used: Uint8Array;
  constructor(boxes: Box[], requests: Request[], margin = 6) {
    const xs = [...boxes.flatMap((b) => [b.x, b.x + b.w]), ...requests.flatMap((r) => [r.from.x, r.to.x])];
    const ys = [...boxes.flatMap((b) => [b.y, b.y + b.h]), ...requests.flatMap((r) => [r.from.y, r.to.y])];
    this.lo = { x: Math.min(...xs) - margin, y: Math.min(...ys) - margin };
    this.w = Math.max(...xs) + margin - this.lo.x + 1;
    this.h = Math.max(...ys) + margin - this.lo.y + 1;
    this.walls = new Uint8Array(this.w * this.h);
    this.used = new Uint8Array(this.w * this.h);
    // On a block or its edge.
    for (const b of boxes)
      for (let y = b.y; y <= b.y + b.h; y++) for (let x = b.x; x <= b.x + b.w; x++) this.walls[this.at(x, y)] = 1;
  }
  at(x: number, y: number): number {
    return (y - this.lo.y) * this.w + (x - this.lo.x);
  }
  blocked(x: number, y: number): boolean {
    return this.walls[this.at(x, y)] === 1;
  }
  step(q: number, d: number, e: number): number {
    const along = e % 2 === 0 ? 1 : 2;
    const u = this.used[q] ?? 0;
    return costs.cell + (e !== d ? costs.bend : 0) + (u & along ? costs.along : 0) + (u & ~along & 3 ? costs.cross : 0);
  }
  /** The least cost from `from` to `to` (Dial's buckets over cell × heading), or Infinity. */
  cheapest(from: End, to: End): number {
    const d0 = outward[from.side];
    const d1 = (outward[to.side] + 2) % 4;
    const start = this.at(from.x, from.y);
    const target = this.at(to.x, to.y);
    const best = new Float64Array(this.w * this.h * 4).fill(Infinity);
    const buckets: number[][] = [];
    const put = (c: number, s: number) => {
      if ((best[s] as number) <= c) return;
      best[s] = c;
      (buckets[c] ??= []).push(s);
    };
    put(0, start * 4 + d0);
    for (let c = 0; c < buckets.length; c++)
      for (const s of buckets[c] ?? []) {
        if (best[s] !== c) continue;
        const q = s >> 2;
        const d = s & 3;
        if (q === target && d === d1) return c;
        const x = (q % this.w) + this.lo.x;
        const y = Math.floor(q / this.w) + this.lo.y;
        for (let e = 0; e < 4; e++) {
          if (e === (d + 2) % 4) continue;
          if (q === start && e !== d0) continue;
          const nx = x + (dx[e] as number);
          const ny = y + (dy[e] as number);
          if (nx < this.lo.x || ny < this.lo.y || nx >= this.lo.x + this.w || ny >= this.lo.y + this.h) continue;
          const n = this.at(nx, ny);
          if (this.walls[n] && n !== start && n !== target) continue;
          put(c + this.step(n, d, e), n * 4 + e);
        }
      }
    return Infinity;
  }
  /** A line's cost by the same terms, from its cells. */
  cost(cells: Cell[], d0: number): number {
    let c = 0;
    let d = d0;
    for (let i = 1; i < cells.length; i++) {
      const a = cells[i - 1] as Cell;
      const b = cells[i] as Cell;
      const e = heading(a, b);
      c += this.step(this.at(b.x, b.y), d, e);
      d = e;
    }
    return c;
  }
  /** A routed line's cells marked as the next lines see them. */
  mark(cells: Cell[]): void {
    for (let i = 1; i < cells.length; i++) {
      const a = cells[i - 1] as Cell;
      const b = cells[i] as Cell;
      const q = this.at(b.x, b.y);
      this.used[q] = (this.used[q] as number) | (a.y === b.y ? 1 : 2);
    }
  }
}

/** Mulberry32: the same cases every run. */
function random(seed: number): () => number {
  let s = seed;
  return () => {
    s = (s + 0x6d2b79f5) | 0;
    let t = Math.imul(s ^ (s >>> 15), 1 | s);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

/** Blocks sharing no cell (some side by side, so a port can face a wall), and streams from a port on one to a port on another. */
function caseOf(seed: number): { boxes: Box[]; requests: Request[] } {
  const r = random(seed);
  const int = (a: number, b: number) => a + Math.floor(r() * (b - a + 1));
  const boxes: Box[] = [];
  for (let tries = 0; boxes.length < int(2, 4) && tries < 50; tries++) {
    const b = { x: int(0, 30), y: int(0, 20), w: int(2, 6), h: int(2, 6) };
    if (boxes.every((o) => b.x > o.x + o.w || o.x > b.x + b.w || b.y > o.y + o.h || o.y > b.y + b.h)) boxes.push(b);
  }
  const port = (b: Box): End => {
    const side = (['left', 'right', 'top', 'bottom'] as const)[int(0, 3)] as Side;
    if (side === 'left') return E(b.x, int(b.y + 1, b.y + b.h - 1), side);
    if (side === 'right') return E(b.x + b.w, int(b.y + 1, b.y + b.h - 1), side);
    if (side === 'top') return E(int(b.x + 1, b.x + b.w - 1), b.y, side);
    return E(int(b.x + 1, b.x + b.w - 1), b.y + b.h, side);
  };
  const requests: Request[] = [];
  const n = int(1, 8);
  for (let i = 0; i < n; i++) {
    const a = int(0, boxes.length - 1);
    const b = (a + int(1, boxes.length - 1)) % boxes.length;
    requests.push({ id: `s${i}`, from: port(boxes[a] as Box), to: port(boxes[b] as Box), via: [] });
  }
  return { boxes, requests };
}

describe('the router', () => {
  it('routes nothing when there is nothing to route', () => {
    expect(route([], [])).toEqual([]);
    expect(route([{ x: 0, y: 0, w: 2, h: 2 }], [])).toEqual([]);
  });

  it('gives each line the least cost there is, out of its port straight and in straight, through no block', () => {
    let routed = 0;
    let blocked = 0;
    let shared = 0;
    for (let seed = 1; seed <= 150; seed++) {
      const { boxes, requests } = caseOf(seed);
      const m = new Model(boxes, requests);
      const lines = route(boxes, requests);
      lines.forEach((l, i) => {
        const r = requests[i] as Request;
        const least = m.cheapest(r.from, r.to);
        const at = `seed ${seed}, ${l.id}`;
        expect(l.blocked, at).toBe(least === Infinity);
        if (l.blocked) {
          blocked++;
          return;
        }
        routed++;
        const cells = cellsOf(l.points);
        expect(cells[0], at).toEqual({ x: r.from.x, y: r.from.y });
        expect(cells.at(-1), at).toEqual({ x: r.to.x, y: r.to.y });
        expect(heading(cells[0] as Cell, cells[1] as Cell), at).toBe(outward[r.from.side]);
        expect(heading(cells.at(-2) as Cell, cells.at(-1) as Cell), at).toBe((outward[r.to.side] + 2) % 4);
        for (const c of cells.slice(1, -1)) expect(m.blocked(c.x, c.y), `${at} at ${c.x},${c.y}`).toBe(false);
        if (cells.some((c) => m.used[m.at(c.x, c.y)])) shared++;
        expect(m.cost(cells, outward[r.from.side]), at).toBe(least);
        m.mark(cells);
      });
    }
    // The cases reach every outcome: lines that meet earlier ones, and none.
    // 638, 360 and 22 of them: a cell crossed by three lines among them.
    expect(routed).toBeGreaterThan(500);
    expect(shared).toBeGreaterThan(200);
    expect(blocked).toBeGreaterThan(10);
    // Under a second alone; several under Stryker's instrumentation.
  }, 60_000);

  // A controller's signals (loops.ts) keep to these costs over the streams as they're drawn.
  it('gives lines over a drawing the least cost past every line in it', () => {
    let past = 0;
    for (let seed = 1; seed <= 150; seed++) {
      const { boxes, requests } = caseOf(seed);
      const half = requests.length >> 1;
      const drawn = route(boxes, requests.slice(0, half));
      const before = JSON.stringify(drawn);
      const rest = requests.slice(half);
      const lines = route(boxes, rest, 6, drawn);
      expect(JSON.stringify(drawn)).toBe(before);
      // Its grid takes in the drawing as well, as an end of a line would be.
      const corners = drawn.flatMap((l) => l.points.map((p) => ({ ...p, side: 'top' as const })));
      const m = new Model(boxes, [...rest, ...corners.map((c) => ({ id: '', from: c, to: c, via: [] }))]);
      for (const l of drawn) m.mark(cellsOf(l.points));
      lines.forEach((l, i) => {
        const r = rest[i] as Request;
        if (l.blocked) return;
        const cells = cellsOf(l.points);
        if (cells.some((c) => m.used[m.at(c.x, c.y)])) past++;
        expect(m.cost(cells, outward[r.from.side]), `seed ${seed}, ${l.id}`).toBe(m.cheapest(r.from, r.to));
        m.mark(cells);
      });
    }
    expect(past).toBeGreaterThan(200);
  }, 60_000);

  it('reaches round a block past its ends: the grid takes the blocks in, to the margin and no further', () => {
    // A tall block (at negative cells, so its bounds' signs matter) and a
    // stream from its right side back to its left: over the top where that's
    // nearer, under the foot where that is, on the margin's last cell.
    const tall = [{ x: 3, y: -40, w: 4, h: 30 }];
    const loop = (y: number): Request[] => [{ id: 't', from: E(7, y, 'right'), to: E(3, y, 'left'), via: [] }];
    expect(pts(route(tall, loop(-28), 1)[0]?.points ?? [])).toEqual([
      [7, -28],
      [8, -28],
      [8, -41],
      [2, -41],
      [2, -28],
      [3, -28],
    ]);
    expect(pts(route(tall, loop(-22), 1)[0]?.points ?? [])).toEqual([
      [7, -22],
      [8, -22],
      [8, -9],
      [2, -9],
      [2, -22],
      [3, -22],
    ]);
    // And a wide one, its foot to its top: round its left, or its right.
    const wide = [{ x: -40, y: 3, w: 30, h: 4 }];
    const up = (x: number): Request[] => [{ id: 'w', from: E(x, 7, 'bottom'), to: E(x, 3, 'top'), via: [] }];
    expect(pts(route(wide, up(-28), 1)[0]?.points ?? [])).toEqual([
      [-28, 7],
      [-28, 8],
      [-41, 8],
      [-41, 2],
      [-28, 2],
      [-28, 3],
    ]);
    expect(pts(route(wide, up(-22), 1)[0]?.points ?? [])).toEqual([
      [-22, 7],
      [-22, 8],
      [-9, 8],
      [-9, 2],
      [-22, 2],
      [-22, 3],
    ]);
  });

  it('draws a line with no way clear straight across, two bends at most, marked blocked', () => {
    // A wall over the cell before the inlet: nothing can arrive heading in.
    const s = (to: End, h: number) =>
      route([{ x: 7, y: -5, w: 2, h }], [{ id: 's', from: E(0, 0, 'right'), to, via: [] }])[0];
    expect(s(E(10, 0, 'left'), 10)).toEqual({
      id: 's',
      points: [
        { x: 0, y: 0 },
        { x: 10, y: 0 },
      ],
      blocked: true,
    });
    expect(pts(s(E(10, 3, 'left'), 13)?.points ?? [])).toEqual([
      [0, 0],
      [5, 0],
      [5, 3],
      [10, 3],
    ]);
  });

  it('routes ends with no block, arriving each way it must', () => {
    const lines = route(
      [],
      [
        { id: 'a', from: E(0, 0, 'right'), to: E(10, 3, 'left'), via: [] },
        // A port facing right: round and back in.
        { id: 'b', from: E(0, 10, 'right'), to: E(10, 13, 'right'), via: [] },
        { id: 'c', from: E(0, 20, 'bottom'), to: E(6, 26, 'top'), via: [] },
        // Out a cell before its first turn, though no block's edge is beside it.
        { id: 'd', from: E(0, 30, 'right'), to: E(0, 35, 'top'), via: [] },
      ],
    );
    expect(lines.map((l) => pts(l.points))).toEqual([
      [
        [0, 0],
        [9, 0],
        [9, 3],
        [10, 3],
      ],
      [
        [0, 10],
        [11, 10],
        [11, 13],
        [10, 13],
      ],
      [
        [0, 20],
        [0, 25],
        [6, 25],
        [6, 26],
      ],
      [
        [0, 30],
        [1, 30],
        [1, 34],
        [0, 34],
        [0, 35],
      ],
    ]);
  });

  it('passes through bends set by hand, each leg going on the way the last one ended', () => {
    // Each leg ends heading right, down, left or up, and the next can't turn
    // back on it.
    const cases: [End, Cell[], End, number[][]][] = [
      [
        E(0, 0, 'right'),
        [{ x: 5, y: 0 }],
        E(2, 4, 'bottom'),
        [
          [0, 0],
          [5, 0],
          [5, 5],
          [2, 5],
          [2, 4],
        ],
      ],
      [
        E(0, 10, 'right'),
        [{ x: 5, y: 5 }],
        E(10, 0, 'bottom'),
        [
          [0, 10],
          [5, 10],
          [5, 1],
          [10, 1],
          [10, 0],
        ],
      ],
      [
        // Up into the bend, then right at once: no turning back.
        E(0, 10, 'right'),
        [{ x: 5, y: 5 }],
        E(10, 5, 'left'),
        [
          [0, 10],
          [5, 10],
          [5, 5],
          [10, 5],
        ],
      ],
      [
        E(10, 0, 'left'),
        [{ x: 5, y: 0 }],
        E(8, 4, 'top'),
        [
          [10, 0],
          [5, 0],
          [5, 3],
          [8, 3],
          [8, 4],
        ],
      ],
      [
        E(0, 0, 'bottom'),
        [{ x: 0, y: 5 }],
        E(3, 2, 'bottom'),
        [
          [0, 0],
          [0, 5],
          [3, 5],
          [3, 2],
        ],
      ],
      [
        E(0, 0, 'right'),
        [
          { x: 8, y: 4 },
          { x: 4, y: 4 },
        ],
        E(0, 8, 'top'),
        [
          [0, 0],
          [8, 0],
          [8, 4],
          [0, 4],
          [0, 8],
        ],
      ],
      [
        E(0, 0, 'right'),
        [
          { x: 6, y: 6 },
          { x: 6, y: 2 },
        ],
        E(10, 0, 'left'),
        [
          [0, 0],
          [6, 0],
          [6, 6],
          [7, 6],
          [7, 2],
          [6, 2],
          [6, 0],
          [10, 0],
        ],
      ],
    ];
    for (const [from, via, to, want] of cases)
      expect(pts(route([], [{ id: 'v', from, to, via }])[0]?.points ?? [])).toEqual(want);
  });

  it('drops a cell that repeats the one before', () => {
    expect(
      dedupe([
        { x: 0, y: 0 },
        { x: 0, y: 0 },
        { x: 1, y: 0 },
        { x: 1, y: 1 },
        { x: 1, y: 1 },
      ]),
    ).toEqual([
      { x: 0, y: 0 },
      { x: 1, y: 0 },
      { x: 1, y: 1 },
    ]);
  });
});
