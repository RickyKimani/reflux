import { describe, expect, it } from 'vitest';
import {
  aligned,
  blockOfRow,
  rowsOf,
  boxOf,
  changedPlaces,
  mergedPlaces,
  noPlaces,
  noSelection,
  selectionOf,
  toggled,
  blockStates,
  connectOps,
  flipOps,
  opensAsDiagram,
  freshName,
  productOps,
  keyPlace,
  lineNear,
  previewLine,
  removeOps,
  distributed,
  drawingOf,
  guided,
  linesOf,
  moveOps,
  namesOf,
  textBox,
  type Label,
  nudged,
  placedAt,
  placedWhole,
  touching,
  boundsOf,
  isLoaded,
  sentence,
  overlapping,
  pathOfLine,
  unitTries,
  type Drawing,
  type Layout,
  type Node,
  type Places,
  type LoadedSheet,
  type SheetUnit,
  streamNames,
} from '../src/lib/diagram';
import { insertOps } from '../src/lib/unitform';
import { autoLayout, fillPlaces, spacing, warmLayout } from '../src/lib/layout';
import { cell, type Flip } from '../src/lib/symbols';
import type { Box, Cell, Routed } from '../src/lib/route';
import sheets from './fixtures/sheets.json';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { root } from './root';

// The diagram on every flowsheet in testdata/flowsheets (criterion 6), the
// service's answers in test/fixtures/sheets.json (tools/sheets.mjs).
const all = Object.entries(sheets as unknown as Record<string, LoadedSheet>);

async function laidOut(sheet: LoadedSheet): Promise<Drawing> {
  const dr = drawingOf(sheet);
  return drawingOf(sheet, await autoLayout(dr));
}

/** Every cell a line passes through, its corners and the cells between. */
function cellsOf(points: Cell[]): Cell[] {
  const out: Cell[] = [];
  points.forEach((p, i) => {
    const q = points[i + 1];
    if (!q) return out.push(p);
    const sx = Math.sign(q.x - p.x);
    const sy = Math.sign(q.y - p.y);
    for (let c = { ...p }; c.x !== q.x || c.y !== q.y; c = { x: c.x + sx, y: c.y + sy }) out.push(c);
  });
  return out;
}

const inside = (c: Cell, b: Box) => c.x > b.x && c.x < b.x + b.w && c.y > b.y && c.y < b.y + b.h;
const onEdge = (c: Cell, b: Box) => c.x >= b.x && c.x <= b.x + b.w && c.y >= b.y && c.y <= b.y + b.h && !inside(c, b);

/** A line's faults: a run neither across nor down, a corner off the grid, a cell in or on a block but its own ends. */
function faults(dr: Drawing, l: Routed): string[] {
  const out: string[] = [];
  l.points.forEach((p, i) => {
    if (!Number.isInteger(p.x) || !Number.isInteger(p.y)) out.push(`corner ${i} off the grid`);
    const q = l.points[i + 1];
    if (q && p.x !== q.x && p.y !== q.y) out.push(`run ${i} not orthogonal`);
  });
  const cells = cellsOf(l.points);
  cells.forEach((c, i) => {
    for (const n of dr.nodes) {
      const b = boxOf(n);
      if (inside(c, b)) out.push(`through ${n.id} at ${c.x},${c.y}`);
      else if (onEdge(c, b) && i !== 0 && i !== cells.length - 1) out.push(`along ${n.id}'s edge at ${c.x},${c.y}`);
    }
  });
  return out;
}

/** The streams a feed's or product's tag names: not named again by their lines. */
const untoldOf = (dr: Drawing) =>
  new Set(
    dr.wires.filter((w) => !w.from.node.startsWith('unit:') || !w.to.node.startsWith('unit:')).map((w) => w.stream),
  );

/** Each name on a line, a block or another name, px boxes as namesOf takes them. */
function clashes(dr: Drawing, lines: Routed[], names: ReturnType<typeof namesOf>): string[] {
  const boxes: [string, Box][] = [
    ...[...names.units].map(([id, l]): [string, Box] => [id, textBox(l, id.length - 5)]),
    ...[...names.streams].map(([id, l]): [string, Box] => [`stream ${id}`, textBox(l, id.length)]),
  ];
  const over = (a: Box, b: Box) => a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;
  const out: string[] = [];
  boxes.forEach(([id, b], i) => {
    for (const n of dr.nodes)
      if (over(b, { x: n.x * 8, y: n.y * 8, w: n.d.w * 8, h: n.d.h * 8 })) out.push(`${id} on ${n.id}`);
    for (const l of lines)
      for (let k = 1; k < l.points.length; k++) {
        const p = l.points[k - 1] as Cell;
        const q = l.points[k] as Cell;
        const seg = {
          x: Math.min(p.x, q.x) * 8 - 0.5,
          y: Math.min(p.y, q.y) * 8 - 0.5,
          w: Math.abs(q.x - p.x) * 8 + 1,
          h: Math.abs(q.y - p.y) * 8 + 1,
        };
        if (over(b, seg)) out.push(`${id} on the line ${l.id}`);
      }
    for (const [other, c] of boxes.slice(i + 1)) if (over(b, c)) out.push(`${id} on ${other}'s name`);
  });
  return out;
}

/**
 * A flowsheet's layout and routing, twice: well under a second alone, but
 * the first loads elkjs (about 2 s) while every test file runs at once.
 */
const layoutTime = 30_000;

describe('the automatic layout and the router on every testdata flowsheet', () => {
  it('has the 24 flowsheets', () => {
    expect(all.length).toBe(24);
  });

  it.each(all)(
    '%s: laid out the same every time, no blocks touching, every stream routed clear',
    async (_, sheet) => {
      const dr = await laidOut(sheet);
      const again = await laidOut(sheet);
      expect(again).toEqual(dr);
      for (const [i, a] of dr.nodes.entries())
        for (const b of dr.nodes.slice(i + 1)) expect(touching(boxOf(a), boxOf(b)), `${a.id} and ${b.id}`).toBe(false);
      const lines = linesOf(dr);
      expect(linesOf(again)).toEqual(lines);
      expect(lines.length).toBe(dr.wires.length);
      for (const l of lines) {
        expect(l.blocked, l.id).toBe(false);
        expect(faults(dr, l), l.id).toEqual([]);
      }
    },
    layoutTime,
  );

  it.each(all)(
    '%s: every name off every line, block and other name',
    async (_, sheet) => {
      const dr = await laidOut(sheet);
      const lines = linesOf(dr);
      const names = namesOf(dr, lines, untoldOf(dr));
      expect(clashes(dr, lines, names)).toEqual([]);
      // Every unit named; a stream unnamed only where a tag names it, or no place is free.
      expect(names.units.size).toBe(dr.nodes.filter((n) => n.kind === 'unit').length);
    },
    layoutTime,
  );

  it.each(all)('%s: every stream is a wire from its maker to its taker', (_, sheet) => {
    const dr = drawingOf(sheet);
    const taken = (sheet.units ?? []).flatMap((u) => u.ports.filter((p) => p.dir === 'in').map((p) => p.stream));
    expect(dr.wires.length).toBe(taken.length + sheet.products.length);
    for (const w of dr.wires) {
      const from = dr.nodes.find((n) => n.id === w.from.node) as Node;
      const to = dr.nodes.find((n) => n.id === w.to.node) as Node;
      expect(from.d.ports.find((p) => p.name === w.from.port)?.dir).toBe('out');
      expect(to.d.ports.find((p) => p.name === w.to.port)?.dir).toBe('in');
    }
  });

  // The drawings themselves, held: each block's cell and size, each line's
  // corners, each name's place. A change to the layout's options, the
  // router's costs or the names' places shows here as the drawing it makes;
  // `vitest -u` writes it again, to be looked at before it's kept.
  it('lays out, routes and names every one as test/fixtures/drawings.txt has it', async () => {
    const out: string[] = [];
    for (const [name, sheet] of all) {
      const dr = await laidOut(sheet);
      const lines = linesOf(dr);
      const names = namesOf(dr, lines, untoldOf(dr));
      const at = (l: Label) => `${l.x},${l.y} ${l.anchor}`;
      out.push(`# ${name}`);
      for (const n of dr.nodes) out.push(`${n.id} at ${n.x},${n.y} size ${n.d.w}x${n.d.h}`);
      for (const l of lines)
        out.push(`${l.id} ${l.points.map((q) => `${q.x},${q.y}`).join(' ')}${l.blocked ? ' blocked' : ''}`);
      for (const [id, l] of names.units) out.push(`name ${id} ${at(l)}`);
      for (const [id, l] of names.streams) out.push(`name ${id} ${at(l)}`);
    }
    await expect(out.join('\n') + '\n').toMatchFileSnapshot('fixtures/drawings.txt');
  }, 120_000);

  it.each(all)(
    '%s: its layout written and read back is the same, cell for cell',
    async (_, sheet) => {
      const dr = await laidOut(sheet);
      expect(placedWhole(sheet)).toBe(false);
      const layout = layoutOf(dr);
      const read = drawingOf({ ...sheet, layout });
      expect(placedWhole({ ...sheet, layout })).toBe(true);
      expect(read.nodes.map((n) => [n.id, n.x, n.y])).toEqual(dr.nodes.map((n) => [n.id, n.x, n.y]));
    },
    layoutTime,
  );
});

/** The layout a file would have after the moves that write every block's place. */
function layoutOf(dr: Drawing, flips: Record<string, Flip> = {}): Layout {
  const ops = moveOps(dr, new Map(), true);
  return {
    units: ops
      .filter((o) => 'unit' in o)
      .map((o) => ({ name: String(o.unit), at: o.at as [number, number], flip: flips[String(o.unit)] ?? 'none' })),
    streams: ops
      .filter((o) => 'stream' in o)
      .map((o) => ({ name: String(o.stream), bends: [], at: o.at as [number, number] })),
  };
}

const reference = (sheets as unknown as Record<string, LoadedSheet>)['reference.toml'] as LoadedSheet;

describe('the drawing', () => {
  it('places each block where the file does, a tag by its port cell', () => {
    const layout: Layout = {
      units: [{ name: 'cooler', at: [24, 10], flip: 'both' }],
      streams: [{ name: 'feed', bends: [[5, 10]], at: [2, 10] }],
    };
    const dr = drawingOf({ ...reference, layout });
    const cooler = dr.nodes.find((n) => n.id === 'unit:cooler') as Node;
    expect([cooler.x, cooler.y, cooler.d.flip]).toEqual([24, 10, 'both']);
    const feed = dr.nodes.find((n) => n.id === 'feed:feed') as Node;
    const p = feed.d.ports[0] as { x: number; y: number };
    expect([feed.x + p.x, feed.y + p.y]).toEqual([2, 10]);
    expect(dr.wires.find((w) => w.stream === 'feed')?.bends).toEqual([{ x: 5, y: 10 }]);
    // A unit turned half round has its inlet on its right.
    expect(cooler.d.ports.find((q) => q.dir === 'in')?.side).toBe('right');
    // Not placed: at the automatic layout's place, else the origin.
    const mixer = dr.nodes.find((n) => n.id === 'unit:mixer') as Node;
    expect([mixer.x, mixer.y]).toEqual([0, 0]);
    const auto = drawingOf({ ...reference, layout }, new Map([['unit:mixer', { x: 7, y: 9 }]]));
    expect(auto.nodes.find((n) => n.id === 'unit:mixer')).toMatchObject({ x: 7, y: 9 });
    expect(auto.nodes.find((n) => n.id === 'unit:cooler')).toMatchObject({ x: 24, y: 10 });
  });

  it('routes a stream through its bends set by hand', () => {
    const base = drawingOf(reference, new Map());
    const dr = placedAt(
      base,
      new Map(base.nodes.map((n, i) => [n.id, { x: (i % 4) * 20, y: Math.floor(i / 4) * 16 }])),
    );
    const w = dr.wires[0];
    if (!w) throw new Error('no wire');
    const bent = { ...dr, wires: dr.wires.map((x, i) => (i === 0 ? { ...x, bends: [{ x: 70, y: 40 }] } : x)) };
    const line = linesOf(bent)[0] as Routed;
    expect(cellsOf(line.points)).toContainEqual({ x: 70, y: 40 });
    expect(faults(bent, line)).toEqual([]);
  });

  it('a stream with no way clear is drawn across, marked blocked', () => {
    // A valve's inlet behind a wall two cells thick that covers the cell
    // before it: no line can arrive there heading in.
    const heater = node('unit:a', 0, 0, 'heater');
    const valve = node('unit:b', 20, 0, 'valve');
    const wall = { ...node('wall', 17, -10, 'valve'), d: { ...valve.d, w: 2, h: 20, ports: [] } };
    const wire = { stream: 's', from: { node: 'unit:a', port: 'out' }, to: { node: 'unit:b', port: 'in' }, bends: [] };
    const [l] = linesOf({ nodes: [heater, valve, wall], wires: [wire] });
    expect(l?.blocked).toBe(true);
    // Drawn across, ends at the ports, two bends at most, orthogonal.
    expect(l?.points[0]).toEqual({ x: 4, y: 2 });
    expect(l?.points.at(-1)).toEqual({ x: 20, y: 1 });
    expect(l?.points.length).toBeLessThanOrEqual(4);
    // The wall gone, a way clear.
    const [ok] = linesOf({ nodes: [heater, valve], wires: [wire] });
    expect(ok?.blocked).toBe(false);
    expect(ok?.points[0]).toEqual({ x: 4, y: 2 });
    expect(ok?.points.at(-1)).toEqual({ x: 20, y: 1 });
    expect(ok?.points.length).toBe(4);
    expect(faults({ nodes: [heater, valve], wires: [wire] }, ok as Routed)).toEqual([]);
  });
});

function node(id: string, x: number, y: number, type: string): Node {
  return {
    ...(drawingOf({
      units: [
        {
          name: id,
          type,
          ports: [
            { name: 'in', dir: 'in', stream: 'x', key: 'in', index: null },
            { name: 'out', dir: 'out', stream: 'y', key: 'out', index: null },
          ],
        },
      ],
      feeds: [],
      products: [],
      layout: { units: [], streams: [] },
      stale: false,
    }).nodes[0] as Node),
    id,
    x,
    y,
  };
}

describe('moving, aligning and distributing', () => {
  const dr = placedAt(
    drawingOf(reference),
    new Map([
      ['unit:mixer', { x: 0, y: 0 }],
      ['unit:cooler', { x: 10, y: 3 }],
      ['unit:drum', { x: 30, y: 9 }],
    ]),
  );
  const sel = new Set(['unit:mixer', 'unit:cooler', 'unit:drum']);
  const at = (p: Places, id: string) => p.get(id);
  const n = (id: string) => dr.nodes.find((m) => m.id === id) as Node;

  it('nudges the selection alone', () => {
    const p = nudged(dr, new Set(['unit:cooler']), 1, -2);
    expect([...p]).toEqual([['unit:cooler', { x: 11, y: 1 }]]);
  });

  it("aligns each way on the selection's bounds", () => {
    expect(at(aligned(dr, sel, 'left'), 'unit:drum')?.x).toBe(0);
    expect(at(aligned(dr, sel, 'top'), 'unit:drum')?.y).toBe(0);
    const right = 30 + n('unit:drum').d.w;
    expect(at(aligned(dr, sel, 'right'), 'unit:mixer')?.x).toBe(right - n('unit:mixer').d.w);
    const bottom = Math.max(...[...sel].map((id) => n(id).y + n(id).d.h));
    expect(at(aligned(dr, sel, 'bottom'), 'unit:cooler')?.y).toBe(bottom - n('unit:cooler').d.h);
    const centre = aligned(dr, sel, 'centre');
    const cx = (0 + right) / 2;
    for (const id of sel) expect(Math.abs((at(centre, id)?.x ?? 0) + n(id).d.w / 2 - cx)).toBeLessThanOrEqual(0.5);
    const middle = aligned(dr, sel, 'middle');
    const cy = (0 + bottom) / 2;
    for (const id of sel) expect(Math.abs((at(middle, id)?.y ?? 0) + n(id).d.h / 2 - cy)).toBeLessThanOrEqual(0.5);
    // Aligning keeps the other axis.
    expect(at(aligned(dr, sel, 'left'), 'unit:drum')?.y).toBe(9);
    // One block: nothing to align with.
    expect(aligned(dr, new Set(['unit:drum']), 'left').size).toBe(0);
  });

  it('distributes with equal gaps, its ends kept', () => {
    const p = distributed(dr, sel, 'across');
    expect(at(p, 'unit:mixer')?.x).toBe(0);
    expect(at(p, 'unit:drum')?.x).toBe(30);
    const gap1 = (at(p, 'unit:cooler')?.x ?? 0) - n('unit:mixer').d.w;
    const gap2 = 30 - ((at(p, 'unit:cooler')?.x ?? 0) + n('unit:cooler').d.w);
    expect(Math.abs(gap1 - gap2)).toBeLessThanOrEqual(1);
    const down = distributed(dr, sel, 'down');
    expect(at(down, 'unit:mixer')?.y).toBe(0);
    expect(at(down, 'unit:drum')?.y).toBe(9);
    expect(at(down, 'unit:drum')?.x).toBe(30);
    expect(distributed(dr, new Set(['unit:mixer', 'unit:drum']), 'across').size).toBe(0);
  });

  it('aligns two; distributes blocks given out of order, from anywhere, on its axis alone', () => {
    const a = node('unit:a', 5, 2, 'heater');
    const b = node('unit:b', 40, 30, 'heater');
    const c = node('unit:c', 20, 7, 'heater');
    const { w, h } = a.d;
    const three: Drawing = { nodes: [a, b, c], wires: [] };
    expect([...aligned(three, new Set(['unit:a', 'unit:c']), 'left')]).toEqual([
      ['unit:a', { x: 5, y: 2 }],
      ['unit:c', { x: 5, y: 7 }],
    ]);
    // a, c, b by place: c spaced between, its y kept; then down, its x kept.
    const ids = new Set(['unit:b', 'unit:c', 'unit:a']);
    expect(distributed(three, ids, 'across').get('unit:c')).toEqual({
      x: Math.round(5 + w + (35 + w - 3 * w) / 2),
      y: 7,
    });
    expect(distributed(three, ids, 'down').get('unit:c')).toEqual({
      x: 20,
      y: Math.round(2 + h + (28 + h - 3 * h) / 2),
    });
    expect(distributed(three, ids, 'across').get('unit:b')).toEqual({ x: 40, y: 30 });
  });

  it("distributes by centres: blocks of different sizes go in their centres' order", () => {
    const sized = (id: string, x: number, w: number): Node => {
      const m = node(id, x, 0, 'heater');
      return { ...m, d: { ...m.d, w } };
    };
    // Left edges in the order X, Y, Z; centres X (1), Z (13), Y (15).
    const [x, y, z] = [sized('X', 0, 2), sized('Y', 10, 10), sized('Z', 12, 2)];
    // In either order in the file: the wide block's left edge is left of Z's centre.
    for (const nodes of [
      [x, y, z],
      [x, z, y],
    ])
      expect([...distributed({ nodes, wires: [] }, new Set(['X', 'Y', 'Z']), 'across')]).toEqual([
        ['X', { x: 0, y: 0 }],
        ['Z', { x: 5, y: 0 }],
        ['Y', { x: 10, y: 0 }],
      ]);
  });

  it('calls two blocks touching when they share a cell, edges included', () => {
    const box = (x: number, y: number) => ({ x, y, w: 2, h: 2 });
    for (const [b, near] of [
      [box(0, 0), true],
      [box(2, 0), true],
      [box(-2, 0), true],
      [box(0, 2), true],
      [box(0, -2), true],
      [box(3, 0), false],
      [box(-3, 0), false],
      [box(0, 3), false],
      [box(0, -3), false],
    ] as const)
      expect(touching(box(0, 0), b), JSON.stringify(b)).toBe(near);
  });

  it("writes a move as the unit's cell, a tag's as its port's", () => {
    const ops = moveOps(
      dr,
      new Map([
        ['unit:drum', { x: 3, y: 4 }],
        ['feed:feed', { x: 1, y: 1 }],
      ]),
      false,
    );
    const feed = n('feed:feed');
    const p = feed.d.ports[0] as Cell;
    expect(ops).toEqual([
      { op: 'move', unit: 'drum', at: [3, 4] },
      { op: 'move', stream: 'feed', at: [1 + p.x, 1 + p.y] },
    ]);
    // A whole layout: every block, the moved at their new places.
    const whole = moveOps(dr, new Map([['unit:drum', { x: 3, y: 4 }]]), true);
    expect(whole.length).toBe(dr.nodes.length);
    expect(whole).toContainEqual({ op: 'move', unit: 'drum', at: [3, 4] });
    expect(whole).toContainEqual({ op: 'move', unit: 'mixer', at: [0, 0] });
  });

  it("a drag pulls a port in line with the port it's wired to", () => {
    // The cooler's inlet one cell below the mixer's outlet: pulled level.
    const mixer = n('unit:mixer');
    const out = mixer.d.ports.find((p) => p.dir === 'out') as Cell;
    const cooler = n('unit:cooler');
    const inlet = cooler.d.ports.find((p) => p.dir === 'in') as Cell;
    const dy = mixer.y + out.y - (cooler.y + inlet.y) + 1;
    const g = guided(dr, 'unit:cooler', 0, dy);
    expect(cooler.y + g.dy + inlet.y).toBe(mixer.y + out.y);
    expect(g.guides.some((x) => x.axis === 'y')).toBe(true);
    // Far off: left alone.
    const far = guided(dr, 'unit:cooler', 0, dy + 5);
    expect(far.dy).toBe(dy + 5);
  });
});

describe('placed in part', () => {
  it("wants the automatic layout while a block isn't placed: a feed's end without a cell isn't", () => {
    const units = (reference.units ?? []).map((u, i) => ({
      name: u.name,
      at: [i * 10, 0] as [number, number],
      flip: 'none' as const,
    }));
    const ends = (at: [number, number] | null) =>
      [...reference.feeds, ...reference.products].map((name) => ({ name, bends: [], at }));
    const all = { ...reference, layout: { units, streams: ends([0, 0]) } };
    expect(placedWhole(all)).toBe(true);
    expect(placedWhole({ ...all, layout: { units, streams: ends(null) } })).toBe(false);
    expect(placedWhole({ ...all, layout: { units: units.slice(1), streams: ends([0, 0]) } })).toBe(false);
    // One of its three products unplaced, or one of two feeds, is enough.
    const noProduct = ends([0, 0]).map((e) => (e.name === reference.products[0] ? { ...e, at: null } : e));
    expect(placedWhole({ ...all, layout: { units, streams: noProduct } })).toBe(false);
    expect(placedWhole({ ...all, feeds: [...reference.feeds, 'more'] })).toBe(false);
  });

  it('draws no line for a wire whose block is gone', () => {
    const dr = drawingOf(reference);
    const gone = { ...dr, nodes: dr.nodes.filter((n) => n.id !== 'unit:drum') };
    const lines = linesOf(gone);
    expect(lines.length).toBe(dr.wires.filter((w) => w.from.node !== 'unit:drum' && w.to.node !== 'unit:drum').length);
    expect(lines.length).toBeLessThan(linesOf(dr).length);
  });

  it('puts a block neither the file nor the layout places at the origin', () => {
    const dr = drawingOf(reference, new Map());
    expect(dr.nodes.map((n) => [n.x, n.y])).toEqual(dr.nodes.map(() => [0, 0]));
  });

  it('draws a product nothing makes as its tag alone, with no wire', () => {
    const dr = drawingOf({ ...reference, products: [...reference.products, 'orphan'] });
    expect(dr.nodes.some((n) => n.id === 'product:orphan')).toBe(true);
    expect(dr.wires.filter((w) => w.stream === 'orphan')).toEqual([]);
    expect(dr.wires).toEqual(drawingOf(reference).wires);
  });

  it('draws only a sheet whose file loaded', () => {
    expect(isLoaded(reference)).toBe(true);
    expect(isLoaded({ ...reference, units: null })).toBe(false);
    expect(isLoaded(null)).toBe(false);
    expect(isLoaded(undefined)).toBe(false);
  });
});

describe('guides', () => {
  // Two heaters, the same size, and no wires: only their centres guide.
  const a = node('unit:a', 0, 0, 'heater');
  const { w, h } = a.d;
  const two = (b: Node): Drawing => ({ nodes: [a, b], wires: [] });

  it("a drag pulls a block's centre level with another's, one cell or less away", () => {
    // A cell below: pulled up, the guide through both centres.
    expect(guided(two(node('unit:b', 20, 1, 'heater')), 'unit:b', 0, 0)).toEqual({
      dx: 0,
      dy: -1,
      guides: [{ axis: 'y', at: h / 2 }],
    });
    // Level already: the guide alone.
    expect(guided(two(node('unit:b', 20, 0, 'heater')), 'unit:b', 0, 0)).toEqual({
      dx: 0,
      dy: 0,
      guides: [{ axis: 'y', at: h / 2 }],
    });
    // Two cells off: left alone, and no guide.
    expect(guided(two(node('unit:b', 20, 2, 'heater')), 'unit:b', 0, 0)).toEqual({ dx: 0, dy: 0, guides: [] });
    // Brought a cell above level by the drag itself: pulled down.
    expect(guided(two(node('unit:b', 20, 3, 'heater')), 'unit:b', 0, -4)).toEqual({
      dx: 0,
      dy: -3,
      guides: [{ axis: 'y', at: h / 2 }],
    });
    // Below it, a cell to the right: pulled across, the guide upright.
    expect(guided(two(node('unit:b', 1, 20, 'heater')), 'unit:b', 0, 0)).toEqual({
      dx: -1,
      dy: 0,
      guides: [{ axis: 'x', at: w / 2 }],
    });
  });

  it('a centre half a cell off pulls nothing: blocks of odd and even heights', () => {
    const b = node('unit:b', 20, 0, 'heater');
    const taller = { ...b, d: { ...b.d, h: h + 1 } };
    expect(guided(two(taller), 'unit:b', 0, 0)).toEqual({ dx: 0, dy: 0, guides: [] });
  });

  it("a port on a block's top or foot pulls across to the port it's wired to", () => {
    const foot = {
      ...a,
      d: { ...a.d, ports: [{ name: 'out', dir: 'out' as const, x: 1, y: h, side: 'bottom' as const }] },
    };
    const b = node('unit:b', 2, 20, 'heater');
    const top = { ...b, d: { ...b.d, ports: [{ name: 'in', dir: 'in' as const, x: 0, y: 0, side: 'top' as const }] } };
    const wire = { stream: 's', from: { node: 'unit:a', port: 'out' }, to: { node: 'unit:b', port: 'in' }, bends: [] };
    const dr: Drawing = { nodes: [foot, top], wires: [wire] };
    // b's port a cell right of a's (their centres two apart): pulled left,
    // whichever end is dragged.
    expect(guided(dr, 'unit:b', 0, 0)).toEqual({ dx: -1, dy: 0, guides: [{ axis: 'x', at: 1 + w / 2 }] });
    expect(guided(dr, 'unit:a', 0, 0)).toEqual({ dx: 1, dy: 0, guides: [{ axis: 'x', at: 1 + w / 2 }] });
    // A port on a side wired to one on a top: neither level nor in line, no pull.
    const side = {
      ...a,
      d: { ...a.d, ports: [{ name: 'out', dir: 'out' as const, x: w, y: 1, side: 'right' as const }] },
    };
    expect(guided({ nodes: [side, top], wires: [wire] }, 'unit:b', 0, 0)).toEqual({ dx: 0, dy: 0, guides: [] });
    // A wire from a block to itself pulls nothing.
    const loop = { ...wire, to: { node: 'unit:a', port: 'out' } };
    expect(guided({ nodes: [foot], wires: [loop] }, 'unit:a', 0, 1)).toEqual({ dx: 0, dy: 1, guides: [] });
  });

  it('the nearer of two pulls wins, and a block not drawn is moved as asked', () => {
    // A centre one cell off and another level: the level one.
    const b = node('unit:b', 20, 0, 'heater');
    const c = node('unit:c', 40, 1, 'heater');
    expect(guided({ nodes: [a, b, c], wires: [] }, 'unit:c', 0, 0).dy).toBe(-1);
    expect(guided({ nodes: [a, b, c], wires: [] }, 'unit:b', 0, 0)).toEqual({
      dx: 0,
      dy: 0,
      guides: [{ axis: 'y', at: h / 2 }],
    });
    expect(guided(two(b), 'unit:nothing', 3, 4)).toEqual({ dx: 3, dy: 4, guides: [] });
  });

  // Ports off their blocks' middles, so no centre lines up with another.
  type P = Node['d']['ports'][number];
  const withPorts = (n: Node, ports: P[]): Node => ({ ...n, d: { ...n.d, ports } });
  const A = withPorts(node('unit:a', 2, 5, 'heater'), [{ name: 'out', dir: 'out', x: w, y: 1, side: 'right' }]);
  const B = withPorts(node('unit:b', 20, 0, 'heater'), [
    { name: 'in1', dir: 'in', x: 0, y: 1, side: 'left' },
    { name: 'in2', dir: 'in', x: 0, y: 3, side: 'left' },
    { name: 'top', dir: 'in', x: 1, y: 0, side: 'top' },
  ]);
  const wire = (port: string) => ({
    stream: 's',
    from: { node: 'unit:a', port: 'out' },
    to: { node: 'unit:b', port },
    bends: [],
  });

  it("a port on a side pulls level with the side port it's wired to, by its own name, wherever the drag took it", () => {
    // a's outlet at row 6; b dragged by (3, 2) puts its in2 at row 5: pulled
    // down a row. Its in1 (row 3 then) is three rows off.
    expect(guided({ nodes: [A, B], wires: [wire('in2')] }, 'unit:b', 3, 2)).toEqual({
      dx: 3,
      dy: 3,
      guides: [{ axis: 'y', at: 3 + h / 2 }],
    });
  });

  it("a side port and a top one don't pull, a cell off each way; nor does a wire whose other end is gone", () => {
    // b's top port a cell right of a's outlet and a cell below it.
    const near = { ...B, x: 2 + w, y: 7 };
    expect(guided({ nodes: [A, near], wires: [wire('top')] }, 'unit:b', 0, 0)).toEqual({ dx: 0, dy: 0, guides: [] });
    // A wire to a block not drawn, and one from a port a has no longer.
    const gone = { ...wire('in1'), to: { node: 'unit:gone', port: 'in1' } };
    const stale = { ...wire('in1'), from: { node: 'unit:a', port: 'nothing' } };
    expect(guided({ nodes: [A, B], wires: [gone, stale] }, 'unit:a', 0, 0)).toEqual({ dx: 0, dy: 0, guides: [] });
  });

  it('a top or foot port pulls across wherever the drag took it', () => {
    // b dragged by (-20, 9): its top port at column 1, a cell left of a's
    // foot port at 2; their centres two apart.
    const foot = withPorts(A, [{ name: 'out', dir: 'out', x: 0, y: h, side: 'bottom' }]);
    expect(guided({ nodes: [foot, B], wires: [wire('top')] }, 'unit:b', -20, 9)).toEqual({
      dx: -19,
      dy: 9,
      guides: [{ axis: 'x', at: 1 + w / 2 }],
    });
  });

  it('a centre pulls reckoning with where both blocks were and how far the drag went, each way', () => {
    const p = node('unit:p', 7, 9, 'heater');
    const q = node('unit:q', 30, 40, 'heater');
    // Dragged to column 8: pulled to 7, p's.
    expect(guided({ nodes: [p, q], wires: [] }, 'unit:q', -22, -10)).toEqual({
      dx: -23,
      dy: -10,
      guides: [{ axis: 'x', at: 7 + w / 2 }],
    });
    // Dragged to row 10: pulled to 9.
    expect(guided({ nodes: [p, q], wires: [] }, 'unit:q', 0, -30)).toEqual({
      dx: 0,
      dy: -31,
      guides: [{ axis: 'y', at: 9 + h / 2 }],
    });
  });

  it('of two centres a cell off either way, the first block wins; half a cell across pulls nothing', () => {
    const b = node('unit:b', 20, 1, 'heater');
    const c = node('unit:c', 40, 2, 'heater');
    expect(guided({ nodes: [a, b, c], wires: [] }, 'unit:b', 0, 0).dy).toBe(-1);
    const wider = { ...node('unit:d', 0, 20, 'heater'), d: { ...a.d, w: w + 1 } };
    expect(guided(two(wider), 'unit:d', 0, 0)).toEqual({ dx: 0, dy: 0, guides: [] });
  });
});

describe('the rest', () => {
  it('names a stream above its longest run across, else below it, else beside a run down', () => {
    const empty: Drawing = { nodes: [], wires: [] };
    const line = (id: string, ...points: [number, number][]): Routed => ({
      id,
      points: points.map(([x, y]) => ({ x, y })),
      blocked: false,
    });
    const one = (l: Routed, d: Drawing = empty) => namesOf(d, [l]).streams.get(l.id);
    expect(one(line('s', [0, 0], [10, 0], [10, 4]))).toEqual({ x: 40, y: -4, anchor: 'middle' });
    // A run across shorter than three cells gives way to a longer run down.
    expect(one(line('s', [0, 0], [0, 10], [2, 10]))).toEqual({ x: 4, y: 44, anchor: 'start' });
    expect(one(line('s', [0, 0]))).toBe(undefined);
    // A line a cell above: the first name goes below its own run, the second above its.
    const two = namesOf(empty, [line('a', [0, 0], [10, 0]), line('b', [0, -1], [10, -1])]);
    expect(two.streams.get('a')).toEqual({ x: 40, y: 12, anchor: 'middle' });
    expect(two.streams.get('b')).toEqual({ x: 40, y: -12, anchor: 'middle' });
    // Two lines two cells apart: each name its own place, neither on the other.
    const crowd = namesOf(empty, [line('aaaa', [0, 0], [10, 0]), line('bbbb', [0, 2], [10, 2])]);
    const boxes = [...crowd.streams.entries()].map(([id, l]) => textBox(l, id.length));
    expect(boxes.length).toBe(2);
    expect(boxes[0] && boxes[1] && boxes[0].y + boxes[0].h <= boxes[1].y).toBe(true);
    // Untold (a tag says it): none.
    expect(namesOf(empty, [line('s', [0, 0], [10, 0])], new Set(['s'])).streams.size).toBe(0);
    // A run across of three cells exactly outranks a longer run down.
    expect(one(line('s', [0, 0], [3, 0], [3, 5]))).toEqual({ x: 12, y: -4, anchor: 'middle' });
    // Two lines on one run: the second name finds the first's place taken.
    const same = namesOf(empty, [line('a', [0, 0], [10, 0]), line('b', [0, 0], [10, 0])]);
    expect([same.streams.get('a'), same.streams.get('b')]).toEqual([
      { x: 40, y: -4, anchor: 'middle' },
      { x: 40, y: 12, anchor: 'middle' },
    ]);
  });

  it("tries a unit's name in its symbol's place, then below, above, beside, further off, each the first free", () => {
    const n = { ...node('unit:ab', 2, 3, 'heater'), name: 'ab' };
    const tries = unitTries(n);
    // A heater (4 × 4 cells, its name below) at cell (2, 3): px (16, 24), 32 across and down.
    expect(tries).toEqual([
      { x: 32, y: 70, anchor: 'middle' },
      { x: 32, y: 68, anchor: 'middle' },
      { x: 32, y: 19, anchor: 'middle' },
      { x: 53, y: 44, anchor: 'start' },
      { x: 11, y: 44, anchor: 'end' },
      { x: 53, y: 36, anchor: 'start' },
      { x: 11, y: 36, anchor: 'end' },
      { x: 53, y: 52, anchor: 'start' },
      { x: 11, y: 52, anchor: 'end' },
      { x: 32, y: 80, anchor: 'middle' },
      { x: 32, y: 7, anchor: 'middle' },
      { x: 53, y: 68, anchor: 'start' },
      { x: 11, y: 68, anchor: 'end' },
      { x: 32, y: 92, anchor: 'middle' },
    ]);
    // Each try taken in turn by a point of a line (a 2 px box) on it and off
    // the next: the name goes to the first free, its symbol's place if none.
    const dot = (id: string, x: number, y: number): Routed => ({
      id,
      points: [
        { x, y },
        { x, y },
      ],
      blocked: false,
    });
    const box = (x: number, y: number): Box => ({ x: x * cell - 1, y: y * cell - 1, w: 2, h: 2 });
    const on = (t: Label, off: Label | undefined): [number, number] | null => {
      const b = textBox(t, 2);
      for (let x = Math.floor(b.x / cell); x <= Math.ceil((b.x + b.w) / cell); x++)
        for (let y = Math.floor(b.y / cell); y <= Math.ceil((b.y + b.h) / cell); y++)
          if (overlapping(box(x, y), b) && !(off && overlapping(box(x, y), textBox(off, 2)))) return [x, y];
      return null;
    };
    for (let k = 0; k <= tries.length; k++) {
      const dots = tries.slice(0, k).map((t, j) => {
        const at = on(t, tries[k]);
        if (!at) throw new Error(`no point on try ${j} off try ${k}`);
        return dot(`d${j}`, ...at);
      });
      expect(namesOf({ nodes: [n], wires: [] }, dots).units.get(n.id), `try ${k}`).toEqual(tries[k] ?? tries[0]);
    }
  });

  it('tells overlapping from touching: sharing an edge is neither for names', () => {
    const a = { x: 0, y: 0, w: 2, h: 2 };
    expect(overlapping(a, { x: 2, y: 0, w: 2, h: 2 })).toBe(false);
    expect(overlapping(a, { x: 0, y: 2, w: 2, h: 2 })).toBe(false);
    expect(overlapping(a, { x: 1, y: 1, w: 2, h: 2 })).toBe(true);
    expect(overlapping({ x: 2, y: 0, w: 2, h: 2 }, a)).toBe(false);
    expect(overlapping({ x: 0, y: 2, w: 2, h: 2 }, a)).toBe(false);
  });

  it('bounds a drawing by its blocks and lines, nothing at all as nothing', () => {
    const h = node('unit:h', 25, 3, 'heater');
    const l: Routed = {
      id: 's',
      points: [
        { x: 0, y: 10 },
        { x: 20, y: 10 },
        { x: 20, y: 12 },
      ],
      blocked: false,
    };
    expect(boundsOf({ nodes: [h], wires: [] }, [l])).toEqual({ x: 0, y: 3, w: 25 + h.d.w, h: 12 - 3 });
    expect(boundsOf({ nodes: [h], wires: [] }, [])).toEqual({ x: 25, y: 3, w: h.d.w, h: h.d.h });
    expect(boundsOf({ nodes: [], wires: [] }, [])).toEqual({ x: 0, y: 0, w: 0, h: 0 });
  });

  it("draws a line as its path's corners, px", () => {
    expect(
      pathOfLine([
        { x: 0, y: 1 },
        { x: 2, y: 1 },
        { x: 2, y: 3 },
      ]),
    ).toBe('M0,8L16,8L16,24');
  });

  it("places each unit's name where its symbol puts it, else off what's there", async () => {
    const dr = await laidOut(reference);
    const lines = linesOf(dr);
    const names = namesOf(dr, lines);
    const cooler = dr.nodes.find((n) => n.id === 'unit:cooler') as Node;
    const own = {
      x: cooler.x * 8 + cooler.d.label.x,
      y: cooler.y * 8 + cooler.d.label.y,
      anchor: cooler.d.label.anchor,
    };
    expect(names.units.get('unit:cooler')).toEqual(own);
    // A line through its own place: it moves below, above or beside.
    const across = Math.round(cooler.y + cooler.d.label.y / 8);
    const blocked = namesOf(dr, [
      ...lines,
      {
        id: 'x',
        points: [
          { x: cooler.x - 20, y: across },
          { x: cooler.x + 20, y: across },
        ],
        blocked: false,
      },
    ]);
    const moved = blocked.units.get('unit:cooler') as Label;
    expect(moved).not.toEqual(own);
    expect(clashes(dr, [...lines], { units: new Map([['unit:cooler', moved]]), streams: new Map() })).toEqual([]);
    // Blocks all round it: its symbol's place regardless.
    const walled = {
      ...dr,
      nodes: [
        ...dr.nodes,
        ...[-6, 6].flatMap((dx) =>
          [-6, 0, 6].map((dy, i) => ({
            ...cooler,
            id: `unit:w${dx}${i}`,
            name: 'w',
            x: cooler.x + dx,
            y: cooler.y + dy,
          })),
        ),
      ],
    };
    expect(namesOf(walled, []).units.get('unit:cooler')).toEqual(own);
  });

  it('lays out the same after the warm-up as before it (step 17)', async () => {
    const dr = drawingOf(reference);
    const before = await autoLayout(dr);
    await warmLayout();
    expect(await autoLayout(dr)).toEqual(before);
  });

  it('places the blocks a file leaves out below the ones it places', async () => {
    const dr = drawingOf(reference);
    const auto = await autoLayout(dr);
    const placed = new Set(['unit:mixer', 'unit:cooler']);
    const fixed = placedAt(
      dr,
      new Map([
        ['unit:mixer', { x: 0, y: 0 }],
        ['unit:cooler', { x: 20, y: 0 }],
      ]),
    );
    const fill = fillPlaces(fixed, placed, auto);
    expect(fill.size).toBe(dr.nodes.length - 2);
    const bottom = Math.max(...fixed.nodes.filter((m) => placed.has(m.id)).map((m) => m.y + m.d.h));
    for (const c of fill.values()) expect(c.y).toBeGreaterThan(bottom);
    expect(fillPlaces(fixed, new Set(), auto)).toBe(auto);
  });

  it("keeps the layout's shape for them, its top-left corner at the placed blocks' left, the layers' gap below them", () => {
    const dr = drawingOf(reference);
    const placed = new Set(['unit:mixer', 'unit:cooler']);
    const fixed = placedAt(
      dr,
      new Map([
        ['unit:mixer', { x: 4, y: 30 }],
        ['unit:cooler', { x: 24, y: 33 }],
      ]),
    );
    const size = (id: string) => (dr.nodes.find((m) => m.id === id) as Node).d;
    const left = 4;
    const bottom = Math.max(30 + size('unit:mixer').h, 33 + size('unit:cooler').h);
    const loose = dr.nodes.filter((m) => !placed.has(m.id)).map((m) => m.id);
    // A layout of the rest that misses one (a layout older than the file): that one starts at the origin.
    const auto = new Map(loose.slice(1).map((id, k) => [id, { x: 50 + 3 * k, y: 40 + (k % 3) }]));
    const at = (id: string) => auto.get(id) ?? { x: 0, y: 0 };
    const fill = fillPlaces(fixed, placed, auto);
    expect([...fill.keys()]).toEqual(loose);
    for (const id of loose)
      expect(fill.get(id), id).toEqual({ x: left + at(id).x, y: bottom + spacing.layers + at(id).y });
    // The layout whole, its corner off the origin: moved to the same corner.
    const whole = new Map(loose.map((id, k) => [id, { x: 50 + 3 * k, y: 40 + (k % 3) }]));
    for (const [id, c] of fillPlaces(fixed, placed, whole))
      expect(c, id).toEqual({
        x: left + (whole.get(id)?.x ?? NaN) - 50,
        y: bottom + spacing.layers + (whole.get(id)?.y ?? NaN) - 40,
      });
    // Every block placed: nothing to fill.
    expect(fillPlaces(fixed, new Set(dr.nodes.map((m) => m.id)), whole).size).toBe(0);
  });
});

describe('editing on the diagram: the edits it sends', () => {
  const dr = drawingOf(reference);

  it('puts a heater on a stream: it takes the stream, its outlet goes where the stream went', () => {
    const made = insertOps(reference, dr, 'heater', 'cold', { x: 30, y: 4 }, false);
    expect(made.name).toBe('heater1');
    expect(made?.ops).toEqual([
      {
        op: 'add',
        table: ['unit', 'heater1'],
        // No setting made up: its form asks for them (the owner's review of 2026-12-23).
        values: { type: 'heater', in: 'cold', out: 'heater1_out' },
      },
      { op: 'connect', unit: 'drum', port: 'in', stream: 'heater1_out' },
      { op: 'move', unit: 'heater1', at: [30, 4] },
    ]);
    // A file with no layout gets every block's place too, the new one last.
    const whole = insertOps(reference, dr, 'heater', 'cold', { x: 30, y: 4 }, true);
    expect(whole?.ops.length).toBe(2 + dr.nodes.length + 1);
    expect(whole?.ops.at(-1)).toEqual({ op: 'move', unit: 'heater1', at: [30, 4] });
  });

  it('a mixer takes its stream as a list, its second inlet open; a drum its two outlets, the second a new product', () => {
    // Two inlets: a mixer of one doesn't load, and the second is open
    // (format 9: the owner's notes of 2026-12-23).
    expect(insertOps(reference, dr, 'mixer', 'mixed', { x: 0, y: 0 }, false)?.ops[0]).toEqual({
      op: 'add',
      table: ['unit', 'mixer1'],
      values: { type: 'mixer', in: ['mixed', ''], out: 'mixer1_out' },
    });
    const drum = insertOps(reference, dr, 'flash_drum', 'gas', { x: 0, y: 0 }, false);
    // `gas` is a product: nothing takes it, so nothing is connected.
    expect(drum?.ops.map((o) => o.op)).toEqual(['add', 'move']);
    expect(drum?.ops[0]).toMatchObject({
      values: { type: 'flash_drum', in: 'gas', vapour: 'drum1_vapour', liquid: 'drum1_liquid' },
    });
    // A list port's place is kept: the mixer's second inlet is `in` at 1.
    expect(insertOps(reference, dr, 'valve', 'recycle', { x: 0, y: 0 }, false)?.ops[1]).toEqual({
      op: 'connect',
      unit: 'mixer',
      port: 'in',
      index: 1,
      stream: 'valve1_out',
    });
    for (const t of ['valve', 'pump', 'compressor', 'expander', 'cstr', 'python'])
      expect(insertOps(reference, dr, t, 'cold', { x: 0, y: 0 }, false)?.ops[0]).toEqual({
        op: 'add',
        table: ['unit', `${t}1`],
        values: { type: t, in: 'cold', out: `${t}1_out` },
      });
  });

  it('names what it adds so nothing clashes', () => {
    expect(freshName(reference, 'heater')).toBe('heater1');
    // Every stream's name counts: the feeds' and every unit's ports'.
    expect([...streamNames(reference)].sort()).toEqual(
      [...new Set([...reference.feeds, ...reference.units.flatMap((u) => u.ports.map((q) => q.stream))])].sort(),
    );
    expect(streamNames(reference).has('mixed')).toBe(true);
    const taken = { ...reference, units: [...(reference.units ?? []), { name: 'heater1', type: 'heater', ports: [] }] };
    expect(freshName(taken, 'heater')).toBe('heater1'.replace('1', '2'));
    expect(freshName(reference, 'cold')).toBe('cold1');
    expect(freshName(reference, 'x', new Set(['x1']))).toBe('x2');
    const out = { ...reference, feeds: [...reference.feeds, 'heater1_out'] };
    expect(insertOps(out, dr, 'heater', 'cold', { x: 0, y: 0 }, false)?.ops[0]).toMatchObject({
      values: { out: 'heater1_out_1' },
    });
  });

  it('removes a unit between two with the connect that bridges it', () => {
    expect(removeOps(reference, ['unit:cooler'])).toEqual([
      { op: 'remove', key: ['unit', 'cooler'] },
      { op: 'connect', unit: 'drum', port: 'in', stream: 'mixed' },
    ]);
    // Two inlets, or what takes its outlet going too: no bridge.
    expect(removeOps(reference, ['unit:mixer'])).toEqual([{ op: 'remove', key: ['unit', 'mixer'] }]);
    expect(removeOps(reference, ['unit:cooler', 'unit:drum'])).toEqual([
      { op: 'remove', key: ['unit', 'cooler'] },
      { op: 'remove', key: ['unit', 'drum'] },
    ]);
    expect(removeOps(reference, ['feed:feed'])).toEqual([{ op: 'remove', key: ['feed', 'feed'] }]);
    // A product's tag goes with its unit.
    expect(removeOps(reference, ['product:gas', 'unit:nothing'])).toEqual([]);
    // One inlet and two outlets, or two and one: nothing to bridge, whatever takes its first outlet.
    const port = (name: string, dir: 'in' | 'out', stream: string) => ({ name, dir, stream, key: name, index: null });
    const sheet = (drum: SheetUnit): LoadedSheet => ({
      units: [drum, { name: 'next', type: 'heater', ports: [port('in', 'in', 'v'), port('out', 'out', 'w')] }],
      feeds: ['f', 'g'],
      products: ['l', 'w'],
      layout: { units: [], streams: [] },
      stale: false,
    });
    const drum = {
      name: 'd:1',
      type: 'flash_drum',
      ports: [port('in1', 'in', 'f'), port('vapour', 'out', 'v'), port('liquid', 'out', 'l')],
    };
    expect(removeOps(sheet(drum), ['unit:d:1'])).toEqual([{ op: 'remove', key: ['unit', 'd:1'] }]);
    const mixer = {
      name: 'm',
      type: 'mixer',
      ports: [port('in', 'in', 'f'), port('in', 'in', 'g'), port('out', 'out', 'v')],
    };
    expect(removeOps(sheet(mixer), ['unit:m'])).toEqual([{ op: 'remove', key: ['unit', 'm'] }]);
    // A name with a colon in it is the whole name after the kind; a generator's ids are read once.
    const heater = { name: 'h:1', type: 'heater', ports: [port('in', 'in', 'f'), port('out', 'out', 'v')] };
    expect(
      removeOps(
        sheet(heater),
        (function* () {
          yield 'unit:h:1';
        })(),
      ),
    ).toEqual([
      { op: 'remove', key: ['unit', 'h:1'] },
      { op: 'connect', unit: 'next', port: 'in', stream: 'f' },
    ]);
    // An open outlet bridges nothing, though another unit's inlet is open too.
    const open = { name: 'o', type: 'heater', ports: [port('in', 'in', 'f'), port('out', 'out', '')] };
    const waiting = { name: 'next', type: 'heater', ports: [port('in', 'in', ''), port('out', 'out', 'w')] };
    expect(removeOps({ ...sheet(open), units: [open, waiting] }, ['unit:o'])).toEqual([
      { op: 'remove', key: ['unit', 'o'] },
    ]);
    // A feed named as a unit is removes the feed alone.
    expect(removeOps({ ...sheet(heater), units: [{ ...heater, name: 'f' }] }, ['feed:f'])).toEqual([
      { op: 'remove', key: ['feed', 'f'] },
    ]);
    expect(connectOps(sheet(heater), { node: 'unit:h:1', port: 'out' }, { node: 'product:l', port: 'l' })).toEqual([
      { op: 'connect', unit: 'h:1', port: 'out', stream: 'l' },
    ]);
    // A port of a unit the sheet hasn't: nothing to join.
    expect(connectOps(reference, { node: 'unit:gone', port: 'out' }, { node: 'unit:valve', port: 'in' })).toBe(null);
  });

  it('joins an outlet to an inlet, either way round', () => {
    const want = [{ op: 'connect', unit: 'valve', port: 'in', stream: 'gas' }];
    expect(connectOps(reference, { node: 'unit:drum', port: 'vapour' }, { node: 'unit:valve', port: 'in' })).toEqual(
      want,
    );
    expect(connectOps(reference, { node: 'unit:valve', port: 'in' }, { node: 'unit:drum', port: 'vapour' })).toEqual(
      want,
    );
    // A feed's tag into an inlet in a list; an outlet to a product's tag.
    expect(connectOps(reference, { node: 'feed:feed', port: 'feed' }, { node: 'unit:mixer', port: 'in2' })).toEqual([
      { op: 'connect', unit: 'mixer', port: 'in', index: 1, stream: 'feed' },
    ]);
    expect(connectOps(reference, { node: 'unit:pump', port: 'out' }, { node: 'product:gas', port: 'gas' })).toEqual([
      { op: 'connect', unit: 'pump', port: 'out', stream: 'gas' },
    ]);
    // Two inlets, two outlets, a tag to a tag, a port that isn't: none.
    expect(connectOps(reference, { node: 'unit:pump', port: 'in' }, { node: 'unit:valve', port: 'in' })).toBe(null);
    expect(connectOps(reference, { node: 'unit:pump', port: 'out' }, { node: 'unit:valve', port: 'out' })).toBe(null);
    expect(connectOps(reference, { node: 'feed:feed', port: 'feed' }, { node: 'product:gas', port: 'gas' })).toBe(null);
    expect(connectOps(reference, { node: 'unit:pump', port: 'sideways' }, { node: 'unit:valve', port: 'in' })).toBe(
      null,
    );
  });

  // Open ports (format 9: the owner's notes of 2026-12-23).
  const port = (name: string, dir: 'in' | 'out', stream: string, key = name, index: number | null = null) => ({
    name,
    dir,
    stream,
    key,
    index,
  });
  const opened: LoadedSheet = {
    ...reference,
    units: [
      ...reference.units,
      { name: 'h', type: 'heater', ports: [port('in', 'in', ''), port('out', 'out', '')] },
      {
        name: 'm',
        type: 'mixer',
        ports: [port('in1', 'in', 'gas', 'in', 0), port('in2', 'in', '', 'in', 1), port('out', 'out', '')],
      },
    ],
    products: reference.products.filter((p) => p !== 'gas'),
  };

  it('puts a unit dropped off every stream with each of its ports open', () => {
    const made = insertOps(reference, dr, 'heater', null, { x: 30, y: 4 }, false);
    expect(made?.ops).toEqual([
      { op: 'add', table: ['unit', 'heater1'], values: { type: 'heater', in: '', out: '' } },
      { op: 'move', unit: 'heater1', at: [30, 4] },
    ]);
    expect(insertOps(reference, dr, 'mixer', null, { x: 0, y: 0 }, false)?.ops[0]).toMatchObject({
      values: { in: ['', ''], out: '' },
    });
    expect(insertOps(reference, dr, 'flash_drum', null, { x: 0, y: 0 }, false)?.ops[0]).toMatchObject({
      values: { in: '', vapour: '', liquid: '' },
    });
  });

  it('draws a new flowsheet, with nothing in it, and puts a unit on it', () => {
    // A new flowsheet's start loads from format 9 with no feed and no unit:
    // drawn empty, it takes a unit dropped anywhere, its ports open.
    const empty: LoadedSheet = { units: [], feeds: [], products: [], layout: { units: [], streams: [] }, stale: false };
    expect(isLoaded(empty)).toBe(true);
    const none = drawingOf(empty);
    expect(none.nodes).toEqual([]);
    expect(none.wires).toEqual([]);
    expect(insertOps(empty, none, 'heater', null, { x: 4, y: 4 }, placedWhole(empty))?.ops).toEqual([
      { op: 'add', table: ['unit', 'heater1'], values: { type: 'heater', in: '', out: '' } },
      { op: 'move', unit: 'heater1', at: [4, 4] },
    ]);
  });

  it('says a message as a sentence', () => {
    expect(sentence('the file has not loaded yet: x needs a unit')).toBe(
      'The file has not loaded yet: x needs a unit.',
    );
    expect(sentence('Done.')).toBe('Done.');
    expect(sentence('a..')).toBe('A.');
    // Only the stops at its end: a key's or a number's inside are kept.
    expect(sentence('components.names: 1.5 is no list')).toBe('Components.names: 1.5 is no list.');
  });

  it('draws an open port as open, never as a line, and names no stream for it', () => {
    const d = drawingOf(opened);
    expect(d.open).toEqual([
      { node: 'unit:h', port: 'in' },
      { node: 'unit:h', port: 'out' },
      { node: 'unit:m', port: 'in2' },
      { node: 'unit:m', port: 'out' },
    ]);
    expect(d.wires.filter((w) => w.stream === '')).toEqual([]);
    // gas, the drum's vapour, now goes to m's first inlet.
    expect(d.wires.find((w) => w.stream === 'gas')?.to).toEqual({ node: 'unit:m', port: 'in1' });
    expect(streamNames(opened).has('')).toBe(false);
    // A drawing with every port joined says nothing of open ones.
    expect('open' in drawingOf(reference)).toBe(false);
  });

  it('joins an open outlet to an inlet by a new stream, and makes one a product', () => {
    expect(connectOps(opened, { node: 'unit:h', port: 'out' }, { node: 'unit:m', port: 'in2' })).toEqual([
      { op: 'connect', unit: 'h', port: 'out', stream: 'h_out1' },
      { op: 'connect', unit: 'm', port: 'in', index: 1, stream: 'h_out1' },
    ]);
    // Either way round.
    expect(connectOps(opened, { node: 'unit:m', port: 'in2' }, { node: 'unit:h', port: 'out' })?.length).toBe(2);
    // An open inlet takes a stream something makes; an inlet dropped on a
    // product's end takes the product.
    expect(connectOps(opened, { node: 'unit:drum', port: 'liquid' }, { node: 'unit:h', port: 'in' })).toEqual([
      { op: 'connect', unit: 'h', port: 'in', stream: 'liquid' },
    ]);
    expect(connectOps(opened, { node: 'unit:h', port: 'in' }, { node: 'product:product', port: 'product' })).toEqual([
      { op: 'connect', unit: 'h', port: 'in', stream: 'product' },
    ]);
    expect(
      connectOps(opened, { node: 'product:product', port: 'product' }, { node: 'unit:h', port: 'in' })?.length,
    ).toBe(1);
    // A drag from an open outlet to nothing: a product of its own.
    expect(productOps(opened, { node: 'unit:m', port: 'out' })).toEqual([
      { op: 'connect', unit: 'm', port: 'out', stream: 'm_out1' },
    ]);
    // A unit's name with a colon is whole; a name's other characters make a bare name's.
    const odd: LoadedSheet = {
      ...opened,
      units: [
        ...opened.units,
        { name: 'hot side:2', type: 'heater', ports: [port('in', 'in', 'liquid'), port('out', 'out', '')] },
      ],
    };
    expect(productOps(odd, { node: 'unit:hot side:2', port: 'out' })).toEqual([
      { op: 'connect', unit: 'hot side:2', port: 'out', stream: 'hot_side_2_out1' },
    ]);
    expect(connectOps(odd, { node: 'unit:hot side:2', port: 'out' }, { node: 'unit:m', port: 'in2' })?.[0]).toEqual({
      op: 'connect',
      unit: 'hot side:2',
      port: 'out',
      stream: 'hot_side_2_out1',
    });
    // An outlet dropped on a product's tag takes its name, as an inlet does.
    expect(connectOps(opened, { node: 'unit:m', port: 'out' }, { node: 'product:product', port: 'product' })).toEqual([
      { op: 'connect', unit: 'm', port: 'out', stream: 'product' },
    ]);
    // Not from an inlet, nor from an outlet with its stream, nor a tag,
    // even one named as a unit is (a feed's port is its stream's name).
    const twin: LoadedSheet = {
      ...opened,
      units: [
        ...opened.units,
        { name: 'feed', type: 'heater', ports: [port('in', 'in', ''), port('feed', 'out', '')] },
      ],
    };
    expect(productOps(twin, { node: 'feed:feed', port: 'feed' })).toBe(null);
    expect(productOps(twin, { node: 'unit:feed', port: 'feed' })?.length).toBe(1);
    expect(productOps(opened, { node: 'unit:h', port: 'in' })).toBe(null);
    expect(productOps(opened, { node: 'unit:drum', port: 'liquid' })).toBe(null);
    expect(productOps(opened, { node: 'feed:feed', port: 'feed' })).toBe(null);
    expect(productOps(opened, { node: 'unit:gone', port: 'out' })).toBe(null);
  });

  it('finds the line a unit is dropped on, within two cells', () => {
    const lines: Routed[] = [
      {
        id: 'a',
        points: [
          { x: 0, y: 0 },
          { x: 10, y: 0 },
        ],
        blocked: false,
      },
      {
        id: 'b',
        points: [
          { x: 0, y: 3 },
          { x: 10, y: 3 },
          { x: 10, y: 9 },
        ],
        blocked: false,
      },
    ];
    expect(lineNear(lines, { x: 5, y: 1 })).toBe('a');
    expect(lineNear(lines, { x: 5, y: 2 })).toBe('b');
    expect(lineNear(lines, { x: 12, y: 6 })).toBe('b');
    expect(lineNear(lines, { x: 13, y: 6 })).toBe(null);
    expect(lineNear(lines, { x: -2, y: 0 })).toBe('a');
    expect(lineNear(lines, { x: -3, y: 0 })).toBe(null);
    // As near to two: the first.
    const twin = { ...(lines[0] as Routed), id: 'twin' };
    expect(lineNear([lines[0] as Routed, twin], { x: 5, y: 1 })).toBe('a');
  });

  it("puts a unit from the keyboard on the stream leaving the selected block, at its longest run's middle", () => {
    const wire = (stream: string, from: string, to: string) => ({
      stream,
      from: { node: from, port: 'out' },
      to: { node: to, port: 'in' },
      bends: [],
    });
    const dr = {
      nodes: [],
      wires: [wire('s1', 'feed:f', 'unit:a'), wire('s2', 'unit:a', 'product:p')],
    } as unknown as Drawing;
    const lines: Routed[] = [
      {
        id: 's1',
        points: [
          { x: 0, y: 0 },
          { x: 4, y: 0 },
        ],
        blocked: false,
      },
      // Its runs 2, 3, 1 and 10 long: the last is the longest, its middle (14, 3).
      {
        id: 's2',
        points: [
          { x: 6, y: 0 },
          { x: 6, y: 2 },
          { x: 9, y: 2 },
          { x: 9, y: 3 },
          { x: 19, y: 3 },
        ],
        blocked: false,
      },
    ];
    // A 4 × 2 symbol's corner, its centre on the cell: (14 − 2, 3 − 1).
    expect(keyPlace(dr, lines, 'unit:a', { w: 4, h: 2 })).toEqual({ stream: 's2', at: { x: 12, y: 2 } });
    // A feed's tag: the stream leaving it; a 3 × 3 symbol rounds its half down.
    expect(keyPlace(dr, lines, 'feed:f', { w: 3, h: 3 })).toEqual({ stream: 's1', at: { x: 1, y: -1 } });
    // A product's tag has none leaving: the stream reaching it.
    expect(keyPlace(dr, lines, 'product:p', { w: 4, h: 2 })?.stream).toBe('s2');
    // A block with no stream, and a stream with no route drawn yet: nowhere.
    expect(keyPlace(dr, lines, 'unit:lone', { w: 4, h: 2 })).toBe(null);
    expect(keyPlace(dr, lines.slice(0, 1), 'unit:a', { w: 4, h: 2 })).toBe(null);
    // A line of no run, none placed or one cell: nowhere either.
    for (const points of [[], [{ x: 6, y: 0 }]])
      expect(keyPlace(dr, [{ id: 's2', points, blocked: false }], 'unit:a', { w: 4, h: 2 })).toBe(null);
    // Two runs as long: the first.
    const even: Routed[] = [
      {
        id: 's2',
        points: [
          { x: 0, y: 0 },
          { x: 4, y: 0 },
          { x: 4, y: 4 },
        ],
        blocked: false,
      },
    ];
    expect(keyPlace(dr, even, 'unit:a', { w: 2, h: 2 })).toEqual({ stream: 's2', at: { x: 1, y: -1 } });
    // The longest run upright, away from row 0: its middle (2, 5.5) rounds to (2, 6).
    const upright: Routed[] = [
      {
        id: 's2',
        points: [
          { x: 0, y: 1 },
          { x: 2, y: 1 },
          { x: 2, y: 10 },
          { x: 5, y: 10 },
        ],
        blocked: false,
      },
    ];
    expect(keyPlace(dr, upright, 'unit:a', { w: 2, h: 2 })).toEqual({ stream: 's2', at: { x: 1, y: 5 } });
  });

  it('draws a dragged line plainly: out of each port, across, down, in', () => {
    const p = previewLine({ x: 0, y: 0, side: 'right' }, { x: 10, y: 4, side: 'left' });
    expect(p).toEqual([
      { x: 0, y: 0 },
      { x: 5, y: 0 },
      { x: 5, y: 4 },
      { x: 10, y: 4 },
    ]);
    // Level, facing: one run straight across.
    expect(previewLine({ x: 0, y: 0, side: 'right' }, { x: 10, y: 0, side: 'left' })).toEqual([
      { x: 0, y: 0 },
      { x: 10, y: 0 },
    ]);
    const up = previewLine({ x: 0, y: 0, side: 'top' }, { x: 6, y: -6, side: 'bottom' });
    expect(up[0]).toEqual({ x: 0, y: 0 });
    expect(up[1]).toEqual({ x: 0, y: -1 });
    expect(up.at(-1)).toEqual({ x: 6, y: -6 });
    expect(up.at(-2)).toEqual({ x: 6, y: -5 });
    for (let i = 1; i < up.length; i++) {
      const a = up[i - 1] as Cell;
      const b = up[i] as Cell;
      expect(a.x === b.x || a.y === b.y).toBe(true);
    }
  });
});

describe("the diagram's selection and places, as values", () => {
  const dr = drawingOf(reference);

  it('add an id with Shift and a click, or take it out', () => {
    const one = selectionOf(['unit:cooler']);
    expect([...toggled(one, 'unit:drum')]).toEqual(['unit:cooler', 'unit:drum']);
    expect([...toggled(one, 'unit:cooler')]).toEqual([]);
    expect([...one]).toEqual(['unit:cooler']);
    expect([...selectionOf(['a', 'b', 'a'])]).toEqual(['a', 'b']);
    expect(noSelection.size).toBe(0);
  });

  it('keep only what moves a block, the later of two places', () => {
    const n = dr.nodes.find((m) => m.id === 'unit:cooler') as Node;
    const places: Places = new Map([
      ['unit:cooler', { x: n.x, y: n.y }],
      ['unit:drum', { x: 1, y: 2 }],
      ['unit:nothing', { x: 3, y: 4 }],
    ]);
    expect([...changedPlaces(dr, places)]).toEqual([['unit:drum', { x: 1, y: 2 }]]);
    expect([...changedPlaces(dr, new Map([['unit:cooler', { x: n.x + 1, y: n.y }]]))]).toEqual([
      ['unit:cooler', { x: n.x + 1, y: n.y }],
    ]);
    expect([...changedPlaces(dr, new Map([['unit:cooler', { x: n.x, y: n.y - 1 }]]))]).toEqual([
      ['unit:cooler', { x: n.x, y: n.y - 1 }],
    ]);
    const a: Places = new Map([
      ['p', { x: 1, y: 1 }],
      ['q', { x: 2, y: 2 }],
    ]);
    expect([...mergedPlaces(a, new Map([['q', { x: 9, y: 9 }]]))]).toEqual([
      ['p', { x: 1, y: 1 }],
      ['q', { x: 9, y: 9 }],
    ]);
    expect(noPlaces.size).toBe(0);
  });

  it("take each unit's and feed's state by the diagram's id", () => {
    const rows = [
      { id: 'unit.cooler', state: 'solved' },
      { id: 'feed.feed', state: 'solved' },
      { id: 'unit.let down', state: 'failed' },
      // Rows with no block of their own on the drawing.
      { id: 'stream.gas', state: 'solved' },
      { id: 'flowsheet.units', state: 'solved' },
      { id: 'unit', state: 'solved' },
      { id: 'plot.envelope:unit.cooler', state: 'complete' },
    ];
    expect([...blockStates(rows)]).toEqual([
      ['unit:cooler', rows[0]],
      ['feed:feed', rows[1]],
      ['unit:let down', rows[2]],
    ]);
  });
});

describe('flipping on the diagram', () => {
  const dr = drawingOf(reference);

  it("turns each selected unit one way more from its own flip, a file with no layout given every block's place first", () => {
    const sel = selectionOf(['unit:cooler', 'unit:drum', 'feed:feed']);
    const ops = flipOps(reference, dr, sel, 'vertical');
    const moves = moveOps(dr, noPlaces, true);
    expect(ops.slice(0, moves.length)).toEqual(moves);
    expect(ops.slice(moves.length)).toEqual([
      { op: 'flip', unit: 'cooler', flip: 'vertical' },
      { op: 'flip', unit: 'drum', flip: 'vertical' },
    ]);
    // Every block placed already: the flips alone, each from its own.
    const layout = layoutOf(dr, { cooler: 'vertical', drum: 'both' });
    const placed = { ...reference, layout };
    expect(flipOps(placed, drawingOf(placed), sel, 'vertical')).toEqual([
      { op: 'flip', unit: 'cooler', flip: 'none' },
      { op: 'flip', unit: 'drum', flip: 'horizontal' },
    ]);
    expect(flipOps(placed, drawingOf(placed), sel, 'horizontal')).toEqual([
      { op: 'flip', unit: 'cooler', flip: 'both' },
      { op: 'flip', unit: 'drum', flip: 'vertical' },
    ]);
    // No unit selected: nothing.
    expect(flipOps(reference, dr, selectionOf(['feed:feed', 'product:gas']), 'horizontal')).toEqual([]);
  });
});

describe('the view a flowsheet opens in', () => {
  it('is the diagram for a file with a unit, the text for one with none', () => {
    expect(opensAsDiagram('[feed.f]\nT = "1 K"\n\n[unit.heater]\ntype = "heater"\n')).toBe(true);
    expect(opensAsDiagram('[unit."let down"]\n')).toBe(true);
    expect(opensAsDiagram('  [ unit . x ]\n')).toBe(true);
    expect(opensAsDiagram('format = 9\n[components]\nnames = ["water"]\n')).toBe(false);
    expect(opensAsDiagram('[reaction.r1]\nequation = "A = B"\n')).toBe(false);
    expect(opensAsDiagram('# [unit.x] in a comment\n[units]\n')).toBe(false);
    expect(opensAsDiagram('[diagram.unit.x]\nat = [1, 2]\n')).toBe(false);
    for (const [name, s] of Object.entries(sheets as unknown as Record<string, LoadedSheet>))
      expect(opensAsDiagram(readFileSync(join(root, 'testdata', 'flowsheets', name), 'utf8')), name).toBe(
        (s.units ?? []).length > 0,
      );
  });
});

describe('the one selection, the diagram and the tree', () => {
  const node = (id: string) => ({ id }) as Node;
  const nodes = ['unit:cooler', 'unit:a.b', 'feed:fresh', 'product:heater1_out1'].map(node);
  it("a block is its row: a unit's, a feed's, a product's stream", () => {
    expect(rowsOf('unit:cooler')).toEqual(['unit.cooler']);
    expect(rowsOf('feed:fresh')).toEqual(['feed.fresh', 'stream.fresh']);
    expect(rowsOf('product:heater1_out1')).toEqual(['stream.heater1_out1']);
    expect(rowsOf('unit:a:b')).toEqual(['unit.a:b']);
  });
  it('a row is its block, and a row the diagram does not draw is none', () => {
    expect(blockOfRow(nodes, 'unit.cooler')).toBe('unit:cooler');
    expect(blockOfRow(nodes, 'unit.a.b')).toBe('unit:a.b');
    expect(blockOfRow(nodes, 'feed.fresh')).toBe('feed:fresh');
    expect(blockOfRow(nodes, 'stream.fresh')).toBe('feed:fresh');
    expect(blockOfRow(nodes, 'stream.heater1_out1')).toBe('product:heater1_out1');
    // Known by name before the drawing is made.
    expect(blockOfRow([], 'unit.cooler')).toBe('unit:cooler');
    expect(blockOfRow([], 'feed.fresh')).toBe('feed:fresh');
    for (const row of ['stream.mixed', 'flowsheet.units', 'study.unit', 'plot.x', 'basis.components'])
      expect(blockOfRow(nodes, row), row).toBeNull();
  });
});
