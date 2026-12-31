// The plots (criterion 8): each built from the tables reflux gives, in the
// session's units, so a plot shows the points its command or report gives
// and nothing the frontend worked out. A plot is a document (D13), named
// `kind:name` in its tab.

import { displayUnit, minus } from './format';
import type { Axis, Mark, Plot, Series, Tone } from './chart';
import type { ResultTable } from './runs';

export type PlotKind = 'envelope' | 'binary' | 'profile' | 'column' | 'exchanger' | 'extractor' | 'pipe' | 'study';

export interface PlotRef {
  kind: PlotKind;
  /** A stream (envelope), `A|B|at` (binary), a unit (profiles) or a study; '' until chosen. */
  name: string;
}

/** A plot's tab name, `profile:reactor`, and back. */
export const plotName = (r: PlotRef): string => `${r.kind}:${r.name}`;
export function plotRef(name: string): PlotRef | null {
  const kind = kinds.find((k) => name.startsWith(k + ':'));
  return kind ? { kind, name: name.slice(kind.length + 1) } : null;
}
const kinds: PlotKind[] = ['envelope', 'binary', 'profile', 'column', 'exchanger', 'extractor', 'pipe', 'study'];

/** A binary diagram's name from its two compounds and where it's drawn, and back. */
export const binaryName = (a: string, b: string, at: string): string => [a, b, at].join('|');
export function binaryParts(name: string): { a: string; b: string; at: string } | null {
  const [a, b, at, ...rest] = name.split('|');
  return a && b && at && rest.length === 0 ? { a, b, at } : null;
}

/** A plot's title: its tab's and the tree's. */
export function plotTitle(r: PlotRef): string {
  switch (r.kind) {
    case 'envelope':
      return r.name ? `Phase envelope of ${r.name}` : 'Phase envelope';
    case 'binary': {
      const p = binaryParts(r.name);
      return p ? `${p.a}–${p.b} at ${p.at}` : 'Binary diagram';
    }
    case 'profile':
    case 'column':
    case 'exchanger':
    case 'extractor':
    case 'pipe':
      return `${r.name} profile`;
    case 'study':
      return `Study ${r.name} plot`;
  }
}

const along: Record<string, PlotKind> = {
  pfr: 'profile',
  column: 'column',
  heat_exchanger: 'exchanger',
  extractor: 'extractor',
  pipe: 'pipe',
};

/** A kind of plot New plot offers: of which streams, units or studies, or why there's none yet. */
export interface PlotChoice {
  kind: PlotKind;
  label: string;
  /** What it's of, in words: "of a stream". */
  of: string;
  /** What it can be of, by name; a binary diagram's are the components. */
  names: string[];
  /** What the flowsheet lacks for it, '' when it can be made. */
  needs: string;
}

/** The plots a flowsheet could have (the owner's review of 2026-12-23): none is made until one is chosen. */
export function plotChoices(
  units: readonly { name: string; type: string }[],
  streams: readonly string[],
  components: readonly string[],
  studies: readonly string[],
): PlotChoice[] {
  const ofType = (type: string) => units.filter((u) => u.type === type).map((u) => u.name);
  const all: Omit<PlotChoice, 'needs'>[] = [
    { kind: 'envelope', label: 'Phase envelope', of: 'of a stream', names: [...streams] },
    { kind: 'binary', label: 'Binary diagram', of: 'of two components', names: [...components] },
    { kind: 'exchanger', label: 'Heat curves', of: 'of a heat exchanger', names: ofType('heat_exchanger') },
    { kind: 'profile', label: 'Reactor profile', of: 'of a PFR', names: ofType('pfr') },
    { kind: 'column', label: 'Column profile', of: 'of a column', names: ofType('column') },
    { kind: 'extractor', label: 'Extractor profile', of: 'of an extractor', names: ofType('extractor') },
    { kind: 'pipe', label: 'Pipe profile', of: 'of a pipe', names: ofType('pipe') },
    { kind: 'study', label: 'Study', of: 'of its points', names: [...studies] },
  ];
  const needs: Record<PlotKind, string> = {
    envelope: 'needs a stream',
    binary: 'needs two components',
    exchanger: 'needs a heat exchanger',
    profile: 'needs a PFR',
    column: 'needs a column',
    extractor: 'needs an extractor',
    pipe: 'needs a pipe',
    study: 'needs a study',
  };
  return all.map((c) => ({ ...c, needs: c.names.length < (c.kind === 'binary' ? 2 : 1) ? needs[c.kind] : '' }));
}

/** A tree row's own plots, for the inspector: a unit's along its length, a feed's or stream's envelope, a study's. */
export function plotsFor(id: string, detail: string): PlotRef[] {
  const [top, ...rest] = id.split('.');
  const name = rest.join('.');
  if (!name) return [];
  if (top === 'unit') {
    const kind = along[detail];
    return kind ? [{ kind, name }] : [];
  }
  if (top === 'feed' || top === 'stream') return [{ kind: 'envelope', name }];
  if (top === 'study') return [{ kind: 'study', name }];
  return [];
}

/** What each kind can show: the document's choice. */
export const choices: Record<PlotKind, { id: string; label: string }[]> = {
  envelope: [],
  binary: [],
  profile: [
    { id: 'T', label: 'Temperature' },
    { id: 'P', label: 'Pressure' },
    { id: 'flows', label: 'Molar flows' },
  ],
  column: [
    { id: 'T', label: 'Temperature' },
    { id: 'P', label: 'Pressure' },
    { id: 'flows', label: 'Vapour and liquid flows' },
    { id: 'x', label: 'Liquid mole fractions' },
    { id: 'y', label: 'Vapour mole fractions' },
  ],
  exchanger: [],
  // Its components', once it's solved (extractorChoices).
  extractor: [],
  pipe: [
    { id: 'P', label: 'Pressure' },
    { id: 'T', label: 'Temperature' },
    { id: 'speed', label: 'Speed' },
    { id: 'holdup', label: 'Liquid holdup' },
    { id: 'vapour', label: 'Vapour fraction' },
  ],
  study: [],
};

const table = (tables: readonly ResultTable[], name: string): ResultTable | undefined =>
  tables.find((t) => t.name === name);
const num = (v: number | string | null | undefined): number => (typeof v === 'number' ? v : NaN);
const axisOf = (t: ResultTable, k: number, more: Partial<Axis> = {}): Axis => ({
  name: t.columns[k]?.name ?? '',
  unit: t.columns[k]?.unit ?? '',
  ...more,
});
const pointsOf = (t: ResultTable, xk: number, yk: number): [number, number][] =>
  t.rows.map((r) => [num(r.values[xk]), num(r.values[yk])]);

/** A phase envelope: its dew points in the vapour's colour, its bubble points in the liquid's, its marks. */
export function envelopePlot(tables: readonly ResultTable[], stream: string): Plot | null {
  const dew = table(tables, 'dew points');
  const bubble = table(tables, 'bubble points');
  if (!dew || !bubble) return null;
  const series: Series[] = [
    { id: 'dew', label: 'dew points', points: pointsOf(dew, 0, 1), tone: 'vapour' },
    { id: 'bubble', label: 'bubble points', points: pointsOf(bubble, 0, 1), tone: 'liquid' },
  ];
  const meta = table(tables, 'metastable points');
  if (meta?.rows.length)
    series.push({ id: 'metastable', label: 'metastable', points: pointsOf(meta, 0, 1), tone: 'neutral', dots: true });
  const marks: Mark[] = (table(tables, 'marks')?.rows ?? []).map((r) => ({
    x: num(r.values[0]),
    y: num(r.values[1]),
    label: r.label,
    kind: r.label === 'critical point' ? 'filled' : r.label.startsWith('critical point') ? 'cross' : 'open',
  }));
  return { title: `Phase envelope of ${stream}`, x: axisOf(dew, 0), y: axisOf(dew, 1), series, marks };
}

/** A binary diagram: each branch's bubble line (x) and dew line (y) against T or P, its azeotropes. */
export function binaryPlot(tables: readonly ResultTable[], kind: 'txy' | 'pxy', a: string, b: string): Plot | null {
  const branches = tables.filter((t) => t.name.startsWith('from '));
  const first = branches[0];
  if (!first) return null;
  const k = kind === 'txy' ? 2 : 3;
  const two = branches.length > 1;
  const series: Series[] = branches.flatMap((t) => {
    const from = two ? ` ${t.name}` : '';
    return [
      { id: `bubble ${t.name}`, label: `bubble${from}`, points: pointsOf(t, 0, k), tone: 'liquid' as Tone },
      { id: `dew ${t.name}`, label: `dew${from}`, points: pointsOf(t, 1, k), tone: 'vapour' as Tone },
    ];
  });
  const marks: Mark[] = (table(tables, 'azeotropes')?.rows ?? []).map((r) => ({
    x: num(r.values[0]),
    y: num(r.values[kind === 'txy' ? 1 : 2]),
    label: r.label,
    kind: 'filled',
  }));
  return {
    title: `${a}–${b}`,
    x: { name: `x, y of ${a}`, unit: '' },
    y: axisOf(first, k),
    series,
    marks,
  };
}

/** A PFR's profile along its length (or its volume, if its length isn't given). */
export function profilePlot(tables: readonly ResultTable[], unit: string, choice: string): Plot | null {
  const t = table(tables, `profile ${unit}`);
  if (!t) return null;
  const byLength = t.rows.some((r) => num(r.values[1]) > 0);
  const xk = byLength ? 1 : 0;
  const one = (k: number): Plot => ({
    title: `${unit} profile`,
    x: axisOf(t, xk),
    y: axisOf(t, k),
    series: [
      { id: t.columns[k]?.name ?? '', label: t.columns[k]?.name ?? '', points: pointsOf(t, xk, k), tone: 'neutral' },
    ],
    marks: [],
  });
  if (choice === 'P') return one(3);
  if (choice !== 'flows') return one(2);
  const flows = t.columns.slice(4).map((c, i) => ({
    id: c.name,
    label: c.name,
    points: pointsOf(t, xk, i + 4),
    tone: 'neutral' as Tone,
  }));
  return {
    title: `${unit} profile`,
    x: axisOf(t, xk),
    y: { name: 'molar flow', unit: t.columns[4]?.unit ?? '' },
    series: flows,
    marks: [],
  };
}

/** A column's profile: its stages down the vertical axis, from the top, against T, P, flows or fractions. */
export function columnPlot(tables: readonly ResultTable[], unit: string, choice: string): Plot | null {
  const t = table(tables, `column ${unit}`);
  if (!t) return null;
  const stageAxis: Axis = { name: 'stage', unit: '', reversed: true };
  // Each row is a stage, labelled by its number from the top.
  const against = (src: ResultTable, k: number): [number, number][] =>
    src.rows.map((r) => [num(r.values[k]), Number(r.label)]);
  const base = { title: `${unit} profile`, y: stageAxis, marks: [] };
  if (choice === 'P')
    return { ...base, x: axisOf(t, 1), series: [{ id: 'P', label: 'P', points: against(t, 1), tone: 'neutral' }] };
  if (choice === 'flows')
    return {
      ...base,
      x: { name: 'flow', unit: t.columns[2]?.unit ?? '' },
      series: [
        { id: 'V', label: 'vapour', points: against(t, 2), tone: 'vapour' },
        { id: 'L', label: 'liquid', points: against(t, 3), tone: 'liquid' },
      ],
    };
  if (choice === 'x' || choice === 'y') {
    const f = table(tables, `column ${unit} ${choice}`);
    if (!f) return null;
    return {
      ...base,
      x: { name: choice === 'x' ? 'liquid mole fraction' : 'vapour mole fraction', unit: '' },
      series: f.columns.map((c, k) => ({ id: c.name, label: c.name, points: against(f, k), tone: 'neutral' as Tone })),
    };
  }
  return { ...base, x: axisOf(t, 0), series: [{ id: 'T', label: 'T', points: against(t, 0), tone: 'neutral' }] };
}

/** A heat exchanger's curves: each side's T against the duty from the hot inlet. */
export function exchangerPlot(tables: readonly ResultTable[], unit: string): Plot | null {
  const t = table(tables, `exchanger ${unit}`);
  if (!t) return null;
  return {
    title: `${unit} profile`,
    x: axisOf(t, 0),
    y: { name: 'T', unit: t.columns[1]?.unit ?? '' },
    series: [
      { id: 'hot', label: 'hot', points: pointsOf(t, 0, 1), tone: 'neutral' },
      { id: 'cold', label: 'cold', points: pointsOf(t, 0, 2), tone: 'neutral' },
    ],
    marks: [],
  };
}

/** What an extractor's profile can show: each component, the most taken by the solvent first, its flows and its T. */
export function extractorChoices(tables: readonly ResultTable[], unit: string): { id: string; label: string }[] {
  const t = table(tables, `extractor ${unit} extract`);
  if (!t) return [];
  const taken = [...(table(tables, `taken ${unit}`)?.rows ?? [])].sort((p, q) => num(q.values[0]) - num(p.values[0]));
  const names = new Set([...taken.map((r) => r.label), ...t.columns.map((c) => c.name)]);
  return [
    ...[...names].map((n) => ({ id: `of ${n}`, label: n })),
    { id: 'flows', label: 'Flows' },
    { id: 'T', label: 'Temperature' },
  ];
}

/**
 * An extractor's profile by stage, from the end its feed enters: a component's mole
 * fractions in its raffinate and its extract, unless another choice is made.
 */
export function extractorPlot(tables: readonly ResultTable[], unit: string, choice: string): Plot | null {
  const t = table(tables, `extractor ${unit}`);
  const x = table(tables, `extractor ${unit} raffinate`);
  const y = table(tables, `extractor ${unit} extract`);
  if (!t || !x || !y) return null;
  const by = (src: ResultTable, k: number): [number, number][] =>
    src.rows.map((r) => [Number(r.label), num(r.values[k])]);
  const stage: Axis = { name: 'stage, from the feed’s end', short: 'stage', unit: '', whole: true };
  const base = { title: `${unit} profile`, x: stage, marks: [] };
  if (choice === 'T')
    return {
      ...base,
      y: axisOf(t, 0),
      series: [{ id: 'T', label: 'T', points: by(t, 0), tone: 'neutral', marked: true }],
    };
  const two = (raffinate: [number, number][], extract: [number, number][]): Series[] => [
    { id: 'raffinate', label: 'raffinate', points: raffinate, tone: 'liquid', marked: true },
    { id: 'extract', label: 'extract', points: extract, tone: 'liquid2', marked: true },
  ];
  if (choice === 'flows')
    return { ...base, y: { name: 'flow', unit: t.columns[2]?.unit ?? '' }, series: two(by(t, 2), by(t, 3)) };
  const component = (choice || (extractorChoices(tables, unit)[0]?.id ?? '')).slice('of '.length);
  const k = x.columns.findIndex((c) => c.name === component);
  if (k < 0) return null;
  return {
    ...base,
    y: { name: `${component} / mole fraction`, short: component, unit: '' },
    series: two(by(x, k), by(y, k)),
  };
}

/** Where each choice of a pipe's profile is in its table, whose first column is the length. */
const pipeColumns: Record<string, number> = { T: 1, P: 2, vapour: 3, speed: 4, holdup: 5 };

/** A pipe's profile along its length, from its inlet: its pressure, unless another choice is made. */
export function pipePlot(tables: readonly ResultTable[], unit: string, choice: string): Plot | null {
  const t = table(tables, `profile ${unit}`);
  if (!t) return null;
  const k = pipeColumns[choice] ?? 2;
  const name = t.columns[k]?.name ?? '';
  return {
    title: `${unit} profile`,
    x: axisOf(t, 0),
    y: axisOf(t, k),
    series: [{ id: name, label: name, points: pointsOf(t, 0, k), tone: 'neutral' }],
    marks: [],
  };
}

/** A study's input as a label shows it: as typed, 1 not 1.0000, to 12 figures. */
const short = (v: number): string => String(Number(v.toPrecision(12))).replace('-', minus);

/**
 * A study's output against an input: with two inputs, a line for each
 * value of the other, each sorted by its own; an output with no value a gap.
 */
export function studyPlot(t: ResultTable, inputs: number, xk: number, yk: number): Plot | null {
  const yCol = t.columns[yk];
  if (!yCol || xk >= inputs || yk < inputs) return null;
  const pointOf = (r: ResultTable['rows'][number]): [number, number] => [num(r.values[xk]), num(r.values[yk])];
  const line = (label: string, pts: [number, number][]): Series => {
    pts.sort((p, q) => p[0] - q[0]);
    return { id: label, label, points: pts, tone: 'neutral', dots: pts.length < 2 };
  };
  const plot = (series: Series[]): Plot => ({ title: '', x: axisOf(t, xk), y: axisOf(t, yk), series, marks: [] });
  // The other input, if there are two: a line for each of its values.
  const other = t.columns
    .slice(0, inputs)
    .map((c, k) => ({ c, k }))
    .find(({ k }) => k !== xk);
  if (!other) return plot([line(yCol.name, t.rows.map(pointOf))]);
  const groups = new Map<number, [number, number][]>();
  for (const r of t.rows) {
    const key = num(r.values[other.k]);
    groups.set(key, [...(groups.get(key) ?? []), pointOf(r)]);
  }
  const unit = other.c.unit ? ` ${displayUnit(other.c.unit)}` : '';
  return plot([...groups.entries()].map(([v, pts]) => line(`${other.c.name} = ${short(v)}${unit}`, pts)));
}
