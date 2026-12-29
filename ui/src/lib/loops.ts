// The controllers on the drawing (M13 step 17): each a circle with its two
// letters, as an instrument is drawn on a P&ID, and a dashed line from what it
// reads to it and from it to what it moves. The file gives a controller no
// place, so each is put where it's free, nearest the two, the same every time.

import { boxOf, overlapping, touching, type Drawing, type Node } from './diagram';
import { middle } from './marks';
import { route, type Box, type Cell, type End, type Request, type Routed } from './route';
import { cell, type Drawn, type Side } from './symbols';

/** A controller as reflux/flowsheet tells it. */
export interface Controller {
  name: string;
  reads: string;
  /** What that measures: `level`, a quantity's name, or ''. */
  measures: string;
  streams: string[];
  units: string[];
  moves: { key: string; table: string; name: string };
}

export interface Loop {
  name: string;
  letters: string;
  /** Its circle's middle, cells. */
  x: number;
  y: number;
  /** From what it reads, and to what it moves; none to a thing that isn't drawn. */
  signals: Routed[];
}

/** The side of the square a circle is put in, cells, and its radius, px. */
export const loopSize = 4;
export const loopRadius = 13;

/** ISA's letters for what's measured; X for what has none. */
const letterOf: Record<string, string> = {
  temperature: 'T',
  temperature_difference: 'T',
  pressure: 'P',
  pressure_difference: 'P',
  level: 'L',
  molar_flow: 'F',
  mass_flow: 'F',
  volume_flow: 'F',
  mole_fraction: 'A',
  mass_fraction: 'A',
  fraction: 'A',
};
export const lettersOf = (measures: string, reads: string): string =>
  `${letterOf[measures] ?? (/\.[xyzw]\[[^\]]*\]$/.test(reads) ? 'A' : 'X')}C`;

/** Its symbol for the palette. */
export function loopSymbol(): Drawn {
  const mid = (loopSize * cell) / 2;
  return {
    type: 'controller',
    w: loopSize,
    h: loopSize,
    shapes: [{ kind: 'circle', cx: mid, cy: mid, r: loopRadius }],
    ports: [],
    label: { x: mid, y: loopSize * cell + 12, anchor: 'middle' },
    flip: 'none',
  };
}

/** The cells signals already leave or reach a block at, `x,y` each. */
type Used = Set<string>;
const spot = (c: Cell): string => `${c.x},${c.y}`;

/**
 * Where a signal may leave a block: each side in the order given, its middle
 * first and then out towards its corners, off its ports and what others use.
 */
function endsOf(n: Node, sides: readonly Side[], used: Used): End[] {
  const taken = new Set([...used, ...n.d.ports.map((p) => spot({ x: n.x + p.x, y: n.y + p.y }))]);
  const { w, h } = n.d;
  return sides.flatMap((side) => {
    const long = side === 'left' || side === 'right' ? h : w;
    return Array.from({ length: long - 1 }, (_, i) => i + 1)
      .sort((a, b) => Math.abs(a - long / 2) - Math.abs(b - long / 2))
      .map((k): End => {
        const c = { left: [0, k], right: [w, k], top: [k, 0], bottom: [k, h] }[side] as [number, number];
        return { x: n.x + c[0], y: n.y + c[1], side };
      })
      .filter((e) => !taken.has(spot(e)));
  });
}

/** On a stream: the middle of its longest piece, leaving it square to it. */
function onLine(l: Routed): End[] {
  const at = middle(l.points);
  if (!at) return [];
  const c = { x: Math.round(at.x), y: Math.round(at.y) };
  const across = pieces(l).some((b) => b.h === 0 && touching(b, { ...c, w: 0, h: 0 }));
  return (across ? (['top', 'bottom'] as const) : (['right', 'left'] as const)).map((side) => ({ ...c, side }));
}

/** The square a circle is in, and a box with so many cells more all round. */
const squareAt = (c: Cell): Box => ({ x: c.x - loopSize / 2, y: c.y - loopSize / 2, w: loopSize, h: loopSize });
const grown = (b: Box, by: number): Box => ({ x: b.x - by, y: b.y - by, w: b.w + 2 * by, h: b.h + 2 * by });

const far = (a: Cell, b: Cell): number => Math.abs(a.x - b.x) + Math.abs(a.y - b.y);
const pieces = (l: Routed): Box[] =>
  l.points.slice(1).map((b, i) => {
    const a = l.points[i] as Cell;
    return { x: Math.min(a.x, b.x), y: Math.min(a.y, b.y), w: Math.abs(a.x - b.x), h: Math.abs(a.y - b.y) };
  });

/** Every controller's circle and signals, over the drawing as it is: no block or stream is moved for one. */
export function loopsOf(dr: Drawing, lines: readonly Routed[], controllers: readonly Controller[]): Loop[] {
  if (!controllers.length) return [];
  const node = (id: string) => dr.nodes.find((n) => n.id === id);
  const all: Side[] = ['top', 'right', 'left', 'bottom'];
  const blocks = dr.nodes.map(boxOf);
  const streams = lines.flatMap(pieces);
  const placed: Box[] = [];
  const found = controllers.map((c) => {
    const unit = c.units.map((u) => node(`unit:${u}`)).find(Boolean);
    const line = c.streams.map((s) => lines.find((l) => l.id === s)).find(Boolean);
    // A feed that nothing takes yet has no line.
    const tag = c.streams.map((s) => node(`feed:${s}`)).find(Boolean);
    // A level is read at a vessel's side, a pressure at its top.
    const from = (used: Used) =>
      unit
        ? endsOf(unit, c.measures === 'level' ? ['right', 'left', 'top', 'bottom'] : all, used)
        : line
          ? onLine(line)
          : tag
            ? endsOf(tag, ['top', 'bottom'], used)
            : [];
    const moved = node(`${c.moves.table === 'feed' ? 'feed' : 'unit'}:${c.moves.name}`);
    return { c, from, to: (used: Used) => (moved ? endsOf(moved, all, used) : []) };
  });
  const loops = found.map(({ c, ...its }) => {
    const [from, to] = [its.from(new Set()), its.to(new Set())];
    // One with nothing drawn to be near goes above the drawing's corner.
    const alone: End[] = from.length || to.length ? [] : [{ x: 0, y: -loopSize, side: 'top' }];
    const ends = [from[0], to[0], alone[0]].filter((e) => e !== undefined);
    const about = {
      x: Math.round(ends.reduce((a, e) => a + e.x, 0) / ends.length),
      y: Math.round(ends.reduce((a, e) => a + e.y, 0) / ends.length),
    };
    let best: Cell | null = null;
    let least = Infinity;
    const reach = 24;
    for (let y = about.y - reach; y <= about.y + reach; y++)
      for (let x = about.x - reach; x <= about.x + reach; x++) {
        const cost =
          [from, to, alone]
            .filter((es) => es.length)
            .reduce((sum, es) => sum + Math.min(...es.map((e) => far(e, { x, y }))), 0) +
          // In line with one of its ends, its signal needs no bend.
          (ends.some((e) => e.x === x || e.y === y) ? 0 : 4);
        if (!(cost < least)) continue;
        const own = squareAt({ x, y });
        // Two cells from every block, circle and stream, so a line can leave the one and turn into the other.
        if ([...blocks, ...placed].some((b) => overlapping(grown(own, 2), b))) continue;
        if (streams.some((s) => touching(grown(own, 1), s))) continue;
        [least, best] = [cost, { x, y }];
      }
    const at = best ?? about;
    placed.push(squareAt(at));
    return { c, at, ...its };
  });

  // Each signal has its own place on a block, till there are none left there.
  const used: Used = new Set();
  const free = (ends: (used: Used) => End[]) => (ends(used).length ? ends(used) : ends(new Set()));
  const requests: (Request & { loop: string })[] = loops.flatMap(({ c, at, from, to }) => {
    const r = loopSize / 2;
    const sides: End[] = [
      { x: at.x, y: at.y - r, side: 'top' },
      { x: at.x + r, y: at.y, side: 'right' },
      { x: at.x - r, y: at.y, side: 'left' },
      { x: at.x, y: at.y + r, side: 'bottom' },
    ];
    /** The two ends, one of each, that are nearest and face each other. */
    const nearest = (a: readonly End[], b: readonly End[]) => {
      let two: [End, End] | null = null;
      let cost = Infinity;
      for (const p of a)
        for (const q of b) {
          const d = far(p, q) + 6 * (faces(p, q) + faces(q, p)) + (p.x === q.x || p.y === q.y ? 0 : 6);
          if (d < cost) [cost, two] = [d, [p, q]];
        }
      return two;
    };
    const read = nearest(free(from), sides);
    if (read) used.add(spot(read[0]));
    const move = nearest(
      sides.filter((s) => s.side !== read?.[1].side),
      free(to),
    );
    if (move) used.add(spot(move[1]));
    return [
      ...(read ? [{ loop: c.name, id: `${c.name} reads`, from: read[0], to: read[1], via: [] }] : []),
      ...(move ? [{ loop: c.name, id: `${c.name} moves`, from: move[0], to: move[1], via: [] }] : []),
    ];
  });
  const routed = route([...blocks, ...placed], requests, 6, lines);
  return loops.map(({ c, at }) => ({
    name: c.name,
    letters: lettersOf(c.measures, c.reads),
    ...at,
    signals: routed.filter((_, i) => requests[i]?.loop === c.name),
  }));
}

/** 0 where the other end is out from this one's side, 1 where it's behind it. */
function faces(p: End, q: Cell): 0 | 1 {
  const ahead = { top: p.y - q.y, bottom: q.y - p.y, left: p.x - q.x, right: q.x - p.x }[p.side];
  return ahead > 0 ? 0 : 1;
}
