// What an open specification varies and reads, marked on the drawing (M15's
// D19): the block it varies and the blocks and streams its expression reads,
// each to be boxed, and the lines that join them.

import type { Drawing, Node } from './diagram';
import { inputAt, type Inputs } from './planform';
import type { Cell, Routed } from './route';

export interface Marks {
  /** The block varied, by id; '' for none on the drawing. */
  varied: string;
  /** The blocks read, by id: a unit, or a feed's or product's tag. */
  read: string[];
  /** The streams read that are lines between two units, by name. */
  lines: string[];
}

export function specMarks(
  drawing: Drawing,
  inputs: readonly Inputs[],
  vary: string,
  names: { streams: readonly string[]; units: readonly string[] } | null,
): Marks {
  const has = (id: string) => drawing.nodes.some((n) => n.id === id);
  const of = inputAt(inputs, vary)?.of;
  const own = of && `${of.type === 'feed' ? 'feed' : 'unit'}:${of.name}`;
  const out: Marks = { varied: own && has(own) ? own : '', read: [], lines: [] };
  if (!names) return out;
  out.read = names.units.map((u) => `unit:${u}`).filter(has);
  for (const s of names.streams) {
    const tag = [`product:${s}`, `feed:${s}`].find(has);
    if (tag) out.read.push(tag);
    else if (drawing.wires.some((w) => w.stream === s)) out.lines.push(s);
  }
  return out;
}

/** The middle of a line's longest piece: where it's easiest to see one end on it. */
export function middle(points: readonly Cell[]): Cell | null {
  let best: Cell | null = null;
  let most = 0;
  for (let i = 1; i < points.length; i++) {
    const a = points[i - 1] as Cell;
    const b = points[i] as Cell;
    const long = Math.abs(a.x - b.x) + Math.abs(a.y - b.y);
    if (long > most) [most, best] = [long, { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 }];
  }
  return best;
}

/** Below a block, cells: past a unit's name, which a tag has inside it. */
const foot = (n: Node): Cell => ({ x: n.x + n.d.w / 2, y: n.y + n.d.h + (n.kind === 'unit' ? 2 : 0.5) });

/** The lines from the block varied to each thing read: down, across under both, and up. */
export function linkLines(drawing: Drawing, routed: readonly Routed[], m: Marks): Cell[][] {
  const node = (id: string) => drawing.nodes.find((n) => n.id === id);
  const from = node(m.varied);
  if (!from) return [];
  const a = foot(from);
  const ends = [
    ...m.read.filter((id) => id !== m.varied).map((id) => node(id)),
    ...m.lines.map((s) => routed.find((l) => l.id === s)),
  ].flatMap((x) => {
    const at = !x ? null : 'points' in x ? middle(x.points) : foot(x);
    return at ? [at] : [];
  });
  return ends.map((b) => {
    if (b.x === a.x) return [a, b];
    const under = Math.max(a.y, b.y) + 1;
    return [a, { x: a.x, y: under }, { x: b.x, y: under }, b];
  });
}
