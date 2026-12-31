// The chart's logic (D13): scales and ticks, paths with gaps, the nearest
// point, zoom, direct labels and the CSV of what's plotted. Pure, so tested
// in Node; `Chart.svelte` draws it. d3-scale and d3-shape (ISC) do the
// arithmetic; the look is the design system's (`docs/ui-design.md`, Plots).

import { scaleLinear, scaleLog, type ScaleContinuousNumeric } from 'd3-scale';
import { line } from 'd3-shape';
import { displayUnit, minus, superscripted } from './format';

/** A curve's colour: a phase's, the same everywhere, or a neutral grey. */
export type Tone = 'vapour' | 'liquid' | 'liquid2' | 'neutral';

export interface Series {
  id: string;
  /** Its direct label, at its end: no legend. */
  label: string;
  /** [x, y] in its table's units; a NaN in either is a gap in the line. */
  points: [number, number][];
  tone: Tone;
  /** Drawn as marks alone, not a line (a study's points with no neighbour). */
  dots?: boolean;
  /** A line with a mark at each point: what's between them isn't anywhere (an extractor's stages). */
  marked?: boolean;
}

/** A labelled point: a critical point, an azeotrope. */
export interface Mark {
  x: number;
  y: number;
  label: string;
  /** Filled: a point of the line (a critical point); open: an extremum; cross: off the line. */
  kind: 'filled' | 'open' | 'cross';
}

export interface Axis {
  name: string;
  unit: string;
  /** What a point's readout calls it, where that isn't its name. */
  short?: string;
  log?: boolean;
  /** Increasing downwards (a column's stages, from the top). */
  reversed?: boolean;
  /** Counted, so its ticks are whole numbers (an extractor's stages). */
  whole?: boolean;
}

export interface Plot {
  title: string;
  x: Axis;
  y: Axis;
  series: Series[];
  marks: Mark[];
}

export interface Frame {
  width: number;
  height: number;
  left: number;
  right: number;
  top: number;
  bottom: number;
}

export type Scale = ScaleContinuousNumeric<number, number>;

/** An axis's label as the design system writes it: `T / K`, a number alone by its name. */
export function axisLabel(a: Axis): string {
  return a.unit ? `${a.name} / ${displayUnit(a.unit)}` : a.name;
}

const usable = (v: number, log: boolean | undefined): boolean => Number.isFinite(v) && (!log || v > 0);

/** What's plotted on one axis: every finite value of the series and marks (positive on a log axis). */
export function extent(plot: Plot, which: 0 | 1): [number, number] | null {
  const log = (which === 0 ? plot.x : plot.y).log;
  let lo = Infinity;
  let hi = -Infinity;
  const take = (v: number) => {
    if (!usable(v, log)) return;
    lo = Math.min(lo, v);
    hi = Math.max(hi, v);
  };
  for (const s of plot.series) for (const p of s.points) take(p[which]);
  for (const m of plot.marks) take(which === 0 ? m.x : m.y);
  return lo <= hi ? [lo, hi] : null;
}

/** A domain with room: a single value widened, so the scale isn't singular. */
export function padded(d: [number, number], log = false): [number, number] {
  const [a, b] = d;
  if (a !== b) return [a, b];
  if (log) return [a / 10, a * 10];
  const w = a === 0 ? 1 : Math.abs(a) * 0.05;
  return [a - w, a + w];
}

/** An axis's scale over the frame: nice limits unless zoomed to a domain of the user's. */
export function scaleOf(axis: Axis, domain: [number, number], range: [number, number], zoomed: boolean): Scale {
  const s: Scale = axis.log ? scaleLog() : scaleLinear();
  s.domain(padded(domain, axis.log)).range(axis.reversed ? [range[1], range[0]] : range);
  return zoomed ? s : s.nice();
}

export interface Scales {
  x: Scale;
  y: Scale;
}

/** The plot's scales in a frame, each over its data or a zoom's domain. */
export function scales(plot: Plot, f: Frame, zoom: { x: [number, number]; y: [number, number] } | null = null): Scales {
  const xd = zoom?.x ?? extent(plot, 0) ?? [0, 1];
  const yd = zoom?.y ?? extent(plot, 1) ?? [0, 1];
  return {
    x: scaleOf(plot.x, xd, [f.left, f.width - f.right], zoom !== null),
    y: scaleOf(plot.y, yd, [f.height - f.bottom, f.top], zoom !== null),
  };
}

export interface Tick {
  value: number;
  label: string;
}

/**
 * A number as a tick shows it: the step's decimals, U+2212, ×10ⁿ where the
 * axis's largest tick (`largest`, the number's own by default) is large or
 * small, so that an axis's ticks are written alike.
 */
export function tickLabel(v: number, step: number, largest = Math.abs(v)): string {
  if (v === 0) return '0';
  const big = Math.max(largest, Math.abs(step));
  if (big >= 1e5 || big < 1e-3) {
    const e = Math.floor(Math.log10(Math.abs(step)));
    const exp = Math.floor(Math.log10(Math.max(Math.abs(v), Math.abs(step))));
    const digits = Math.max(0, exp - e);
    const [m, p] = v.toExponential(Math.min(digits, 15)).split('e') as [string, string];
    return `${m.replace('-', minus)}×10${superscripted(Number(p))}`;
  }
  const decimals = Math.max(0, -Math.floor(Math.log10(Math.abs(step)) + 1e-9));
  return v.toFixed(Math.min(decimals, 15)).replace('-', minus);
}

/** An axis's ticks: about `count` on a linear axis, whole numbers alone if it counts, the powers of ten on a log axis. */
export function ticks(scale: Scale, log: boolean | undefined, count = 6, whole = false): Tick[] {
  if (log) {
    const [a, b] = scale.domain() as [number, number];
    const lo = Math.ceil(Math.log10(Math.min(a, b)) - 1e-12);
    const hi = Math.floor(Math.log10(Math.max(a, b)) + 1e-12);
    const every = Math.max(1, Math.ceil((hi - lo + 1) / count));
    const out: Tick[] = [];
    for (let e = lo; e <= hi; e += every) out.push({ value: 10 ** e, label: `10${superscripted(e)}` });
    return out;
  }
  const vs = scale.ticks(count).filter((v) => !whole || Number.isInteger(v));
  const [a = 0, b] = vs;
  const step = b === undefined ? Math.abs(a) : Math.abs(b - a);
  const largest = Math.max(0, ...vs.map((v) => Math.abs(v)));
  return vs.map((v) => ({ value: v, label: tickLabel(v, step, largest) }));
}

/** A series' path: its points joined, a NaN or a value a log axis can't show a gap. */
export function pathOf(points: [number, number][], s: Scales, xLog = false, yLog = false): string {
  return (
    line<[number, number]>()
      .defined((p) => usable(p[0], xLog) && usable(p[1], yLog))
      .x((p) => s.x(p[0]))
      .y((p) => s.y(p[1]))(points) ?? ''
  );
}

export interface Nearest {
  series: number;
  index: number;
  x: number;
  y: number;
}

/**
 * The point nearest the pointer on screen, within `within` px, or null. A
 * gap, or a value a log axis can't show, is NaN or ±∞ px away, never within.
 */
export function nearest(plot: Plot, s: Scales, px: number, py: number, within = 24): Nearest | null {
  let best: Nearest | null = null;
  let bestD = within * within;
  plot.series.forEach((ser, k) =>
    ser.points.forEach((p, i) => {
      const dx = s.x(p[0]) - px;
      const dy = s.y(p[1]) - py;
      const d = dx * dx + dy * dy;
      if (d <= bestD) {
        bestD = d;
        best = { series: k, index: i, x: p[0], y: p[1] };
      }
    }),
  );
  return best;
}

/** A dragged rectangle on screen as domains, each low to high; null for a drag too small to mean one. */
export function zoomOf(
  s: Scales,
  a: [number, number],
  b: [number, number],
  least = 6,
): { x: [number, number]; y: [number, number] } | null {
  if (Math.abs(a[0] - b[0]) < least || Math.abs(a[1] - b[1]) < least) return null;
  const xs = [s.x.invert(a[0]), s.x.invert(b[0])].sort((p, q) => p - q) as [number, number];
  const ys = [s.y.invert(a[1]), s.y.invert(b[1])].sort((p, q) => p - q) as [number, number];
  return { x: xs, y: ys };
}

/** A label's box on screen: its top left, width and height, px. */
export interface Box {
  x: number;
  y: number;
  w: number;
  h: number;
}

/** A label's width on screen, estimated: the UI font's mean glyph at the chart's size (--text-xs). */
export const labelWidth = (s: string): number => s.length * 6.2;
/** A label's height: its text's, from 9 px above its baseline to 2 below. */
const labelHeight = 11;
/** Whether a point is on a box, or within `pad` px of it. */
export const inBox = (b: Box, x: number, y: number, pad = 2): boolean =>
  x >= b.x - pad && x <= b.x + b.w + pad && y >= b.y - pad && y <= b.y + b.h + pad;
/** Whether two boxes share any area: touching isn't overlapping. */
export const overlaps = (a: Box, b: Box): boolean =>
  a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;
/** Whether a box goes past the figure's edges, or below the frame into the x axis's labels. */
export const outside = (b: Box, f: Frame): boolean =>
  b.x < 0 || b.x + b.w > f.width || b.y < 0 || b.y + b.h > f.height - f.bottom;
/** Whether a point on screen is in the frame, its edges included; NaN or ±∞ never is. */
export const inFrame = (x: number, y: number, f: Frame): boolean =>
  x >= f.left && x <= f.width - f.right && y >= f.top && y <= f.height - f.bottom;

/**
 * Each series on screen as drawn, its segments filled in to no more than 4
 * px apart, what's outside the frame left out. A gap, or a value a log axis
 * can't show, is at NaN or ±∞ px: never in the frame, and a segment to or
 * from it fills in nothing that is.
 */
export function traced(plot: Plot, s: Scales, f: Frame): [number, number][][] {
  return plot.series.map((ser) => {
    const out: [number, number][] = [];
    let last: [number, number] | null = null;
    for (const p of ser.points) {
      const q: [number, number] = [s.x(p[0]), s.y(p[1])];
      if (last && !ser.dots) {
        const steps = Math.min(200, Math.floor(Math.hypot(q[0] - last[0], q[1] - last[1]) / 4));
        for (let k = 1; k <= steps; k++) {
          const t = k / (steps + 1);
          const x = last[0] + t * (q[0] - last[0]);
          const y = last[1] + t * (q[1] - last[1]);
          if (inFrame(x, y, f)) out.push([x, y]);
        }
      }
      if (inFrame(q[0], q[1], f)) out.push(q);
      last = q;
    }
    return out;
  });
}

const crossings = (b: Box, lines: [number, number][][]): number => {
  let n = 0;
  for (const line of lines) for (const [x, y] of line) if (inBox(b, x, y)) n++;
  return n;
};

export interface MarkPlace {
  mark: number;
  /** The label's anchor and baseline. */
  x: number;
  y: number;
  anchor: 'start' | 'middle' | 'end';
  box: Box;
}

/**
 * Where each mark's label goes: of six places about it (right or left,
 * above or below, or centred over or under it), the one whose box the
 * curves cross least and no earlier label overlaps, inside the frame; the
 * first such in that order on a tie. A mark outside the frame has none.
 */
export function markPlaces(plot: Plot, s: Scales, f: Frame, lines = traced(plot, s, f)): MarkPlace[] {
  const out: MarkPlace[] = [];
  plot.marks.forEach((m, i) => {
    const x = s.x(m.x);
    const y = s.y(m.y);
    if (!inFrame(x, y, f)) return;
    const w = labelWidth(m.label);
    const options: [number, number, MarkPlace['anchor']][] = [
      [x + 7, y - 6, 'start'],
      [x + 7, y + 14, 'start'],
      [x - 7, y - 6, 'end'],
      [x - 7, y + 14, 'end'],
      [x, y - 10, 'middle'],
      [x, y + 20, 'middle'],
    ];
    const placed = options.map(([ax, ay, anchor]) => {
      const left = anchor === 'start' ? ax : anchor === 'end' ? ax - w : ax - w / 2;
      const box = { x: left, y: ay - 9, w, h: labelHeight };
      let cost = crossings(box, lines);
      if (outside(box, f)) cost += 1000;
      for (const o of out) if (overlaps(box, o.box)) cost += 100;
      return { place: { mark: i, x: ax, y: ay, anchor, box }, cost };
    });
    out.push(placed.reduce((a, b) => (b.cost < a.cost ? b : a)).place);
  });
  return out;
}

export interface Placed {
  series: number;
  x: number;
  y: number;
  /** The label reads leftwards from its point, near the frame's right edge. */
  left: boolean;
  /** The label hangs below its point, not above it. */
  below: boolean;
}

/**
 * Where each series' direct label goes: above or below the point of its
 * own (up to 80 tried) whose label box the curves cross least, clear of the boxes to
 * avoid (the marks' labels) and of the labels placed before it, and
 * farthest from the other series (to 40 px), kept off the frame's top and
 * bottom edges, a tie to the point nearer its end; then labels still
 * closer than `gap` px pushed apart. A series with nothing in the frame has
 * none (a gap, or a value a log axis can't show, is never in the frame).
 */
export function labelPlaces(
  plot: Plot,
  s: Scales,
  f: Frame,
  avoid: readonly Box[],
  gap = 12,
  lines = traced(plot, s, f),
): Placed[] {
  const taken: Box[] = [...avoid];
  const out: Placed[] = [];
  plot.series.forEach((ser, k) => {
    const pts = ser.points.map((p): [number, number] => [s.x(p[0]), s.y(p[1])]).filter(([x, y]) => inFrame(x, y, f));
    const every = Math.max(1, Math.ceil(pts.length / 80));
    const w = labelWidth(ser.label);
    let best: { at: Placed; box: Box } | null = null;
    let bestScore = -Infinity;
    pts.forEach(([x, y], i) => {
      if (i % every !== 0 && i !== pts.length - 1) return;
      const left = x > f.width - f.right - 8 && f.right < 64;
      let near = 40;
      lines.forEach((other, j) => {
        if (j === k) return;
        for (const [ox, oy] of other) near = Math.min(near, Math.hypot(ox - x, oy - y));
      });
      const edge = y < f.top + 24 || y > f.height - f.bottom - 24 ? 30 : 0;
      for (const below of [false, true]) {
        const box = { x: left ? x - 6 - w : x + 6, y: below ? y + 3 : y - 14, w, h: labelHeight };
        let score = near - edge + (10 * i) / pts.length - 25 * crossings(box, lines);
        if (outside(box, f)) score -= 1000;
        for (const t of taken) if (overlaps(box, t)) score -= 100;
        if (score > bestScore) {
          bestScore = score;
          best = { at: { series: k, x, y, left, below }, box };
        }
      }
    });
    if (best) {
      const b: { at: Placed; box: Box } = best;
      out.push(b.at);
      taken.push(b.box);
    }
  });
  // Downwards: each label at least `gap` below the one above it, if near it.
  [...out]
    .sort((a, b) => a.y - b.y)
    .reduce((prev: Placed | null, cur) => {
      if (prev && Math.abs(cur.x - prev.x) < 120) cur.y = Math.max(cur.y, prev.y + gap);
      return cur;
    }, null);
  return out;
}

const quote = (s: string): string => (/[",\n\r]/.test(s) ? `"${s.replaceAll('"', '""')}"` : s);

/**
 * What's plotted, as CSV: a row a point, its series and both values with
 * their units in the header, every digit (a gap left out), then each mark.
 */
export function plotCsv(plot: Plot): string {
  const head = (a: Axis) => (a.unit ? `${a.name} [${a.unit}]` : a.name);
  const rows = [['series', head(plot.x), head(plot.y)]];
  for (const s of plot.series)
    for (const [x, y] of s.points)
      if (Number.isFinite(x) && Number.isFinite(y)) rows.push([s.label, String(x), String(y)]);
  for (const m of plot.marks) rows.push([m.label, String(m.x), String(m.y)]);
  return rows.map((r) => r.map(quote).join(',')).join('\n') + '\n';
}
