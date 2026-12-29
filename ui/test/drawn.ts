// What a drawing mustn't have, worked out from the drawing itself: a line
// through a block, a name on a line. The diagram's tests and the examples'.
import { boxOf, textBox, type Drawing, type namesOf } from '../src/lib/diagram';
import type { Box, Cell, Routed } from '../src/lib/route';

/** Every cell a line passes through, its corners and the cells between. */
export function cellsOf(points: Cell[]): Cell[] {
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
export function faults(dr: Drawing, l: Routed): string[] {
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
export const untoldOf = (dr: Drawing) =>
  new Set(
    dr.wires.filter((w) => !w.from.node.startsWith('unit:') || !w.to.node.startsWith('unit:')).map((w) => w.stream),
  );

/** Each name on a line, a block or another name, px boxes as namesOf takes them. */
export function clashes(dr: Drawing, lines: Routed[], names: ReturnType<typeof namesOf>): string[] {
  const boxes: [string, Box][] = [
    ...[...names.units].map(([id, l]): [string, Box] => [id, textBox(l, id.length - 5)]),
    ...[...names.streams].map(([id, l]): [string, Box] => [`stream ${id}`, textBox(l, id.length)]),
  ];
  const over = (a: Box, b: Box) => a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;
  const out: string[] = [];
  boxes.forEach(([id, b], i) => {
    for (const n of dr.nodes)
      if (over(b, { x: n.x * 8, y: n.y * 8, w: n.d.w * 8, h: n.d.h * 8 })) out.push(`${id} on ${n.id}`);
      else if (n.kind !== 'product' && over(b, { x: (n.x + n.d.w) * 8 + 2, y: n.y * 8 - 8, w: 6, h: 6 }))
        out.push(`${id} on ${n.id}'s mark`);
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
