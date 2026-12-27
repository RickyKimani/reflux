// A flowsheet drawn small, on the start page and among the examples (M15's
// step 9): the diagram's own blocks, lines and names, each stream in the
// colour of the phase it was last solved in. Its lines keep their width and
// their arrowheads their size however small it's shown.

import {
  boundsOf,
  drawingOf,
  linesOf,
  namesOf,
  noPlaces,
  pathOfLine,
  placedIds,
  placedWhole,
  type Label,
  type LoadedSheet,
  type Node,
  type Places,
} from './diagram';
import { fillPlaces } from './layout';
import type { Cell } from './route';
import { cell } from './symbols';

/** How a stream was last solved: two liquids are one here, and `none` has no flow. */
export const phases = ['vapour', 'liquid', 'both', 'none'] as const;
export type Phase = (typeof phases)[number];
export type Phases = Readonly<Record<string, Phase>>;

export function phaseOf(s: { molar_flow: number; vapour_fraction: number }): Phase {
  if (!(s.molar_flow > 0)) return 'none';
  if (s.vapour_fraction <= 0) return 'liquid';
  return s.vapour_fraction >= 1 ? 'vapour' : 'both';
}

/** The largest flowsheet drawn small: past it a drawing is a grey smudge, and slow to route. */
export const mostUnits = 150;

export interface SketchLine {
  id: string;
  d: string;
  /** Its arrowhead, a closed path. */
  head: string;
}

export interface Sketch {
  /** What's shown of the drawing, px. */
  x: number;
  y: number;
  w: number;
  h: number;
  lines: SketchLine[];
  nodes: Node[];
  /** Every block's name, for a drawing small enough to be shown near its full size; else none. */
  names: (Label & { text: string })[];
}

/** The largest drawing whose names can be read, px. */
const readable = { w: 380, h: 160 };
/** The room a small drawing is shown in, about: its scale, for the arrowheads. */
const shown = { w: 300, h: 150 };
const margin = 6;
/** Room for a name above and below. */
const nameRoom = 14;
const headLength = 6;

const px = (v: number) => Math.round(v * 100) / 100;

/** A line's arrowhead at its end, `size` px long, along its last leg. */
export function headOf(points: readonly Cell[], size: number): string {
  const [a, b] = points.slice(-2) as [Cell, Cell];
  const [dx, dy] = [Math.sign(b.x - a.x), Math.sign(b.y - a.y)];
  const [x, y] = [b.x * cell, b.y * cell];
  const [bx, by] = [x - dx * size, y - dy * size];
  const half = size * 0.45;
  return `M${x},${y}L${px(bx - dy * half)},${px(by - dx * half)}L${px(bx + dy * half)},${px(by + dx * half)}Z`;
}

/** A flowsheet drawn, its blocks where the file has them, else where the automatic layout put them. */
export function sketchOf(sheet: LoadedSheet, auto: Places = noPlaces): Sketch {
  const dr = drawingOf(sheet, placedWhole(sheet) ? noPlaces : fillPlaces(drawingOf(sheet), placedIds(sheet), auto));
  const lines = linesOf(dr);
  const box = boundsOf(dr, lines);
  const w = box.w * cell + 2 * margin;
  const named = w <= readable.w && box.h * cell <= readable.h;
  const room = named ? nameRoom : 0;
  const h = box.h * cell + 2 * margin + 2 * room;
  const size = headLength / Math.min(shown.w / w, shown.h / h, 1);
  const names: Sketch['names'] = [];
  if (named) {
    const { units } = namesOf(dr, lines);
    for (const n of dr.nodes) {
      const at = units.get(n.id);
      if (at) names.push({ ...at, text: n.name });
      else names.push({ x: n.x * cell + n.d.label.x, y: n.y * cell + n.d.label.y, anchor: 'start', text: n.name });
    }
  }
  return {
    x: box.x * cell - margin,
    y: box.y * cell - margin - room,
    w,
    h,
    lines: lines.map((l) => ({ id: l.id, d: pathOfLine(l.points), head: headOf(l.points, size) })),
    nodes: dr.nodes,
    names,
  };
}

/** A drawing's least width on a sheet, px, and the most across, however wide the window. */
const least = 320;
const most = 4;

/** How many drawings go across a sheet `width` px wide: as many as fit, so a row is always full. */
export const acrossOf = (width: number): number => Math.min(most, Math.max(1, Math.floor(width / least)));

/** Whether a drawing's names can be read, `across` on a sheet `width` px wide. */
export const namesFit = (width: number, across: number): boolean => width / across > 372;
