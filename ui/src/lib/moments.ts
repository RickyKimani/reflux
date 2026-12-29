// A run through time as it's looked at (M13 step 17): its table's columns by
// what they're of, the panels it's plotted in, and the flowsheet at one of
// its moments, in the tables a solve gives, so what shows those shows these.

import type { Tone } from './chart';
import type { ResultTable } from './runs';

type Json = Record<string, unknown>;
const list = (v: unknown): Json[] => (Array.isArray(v) ? (v as Json[]) : []);
const str = (v: unknown): string => (typeof v === 'string' ? v : '');

/** Where in the run's table each thing's columns are: the report's own order (dynamics' columns). */
export interface Layout {
  records: { name: string; of: string; at: number }[];
  /** T, P, level, amount, the vapour's volume, then what it holds of each component. */
  vessels: { name: string; type: string; levelled: boolean; at: number; holds: string[] }[];
  /** What it reads, its set point, what it moves. */
  controllers: { name: string; reads: string; moves: string; at: number }[];
  /** Its opening, its flow, whether it's choked. */
  valves: { name: string; at: number }[];
  /** T, P, F, vapour fraction, then each component's flow. */
  streams: { name: string; at: number; parts: string[] }[];
  energies: { unit: string; name: string; at: number }[];
}

export function layoutOf(report: Json | null): Layout {
  // The time comes first.
  let next = 1;
  const take = (n: number) => {
    const at = next;
    next += n;
    return at;
  };
  const parts = (v: unknown) => list(v).map((x) => str(x.component));
  return {
    records: list(report?.records).map((r) => ({ name: str(r.name), of: str(r.of), at: take(1) })),
    vessels: list(report?.vessels).map((v) => {
      const holds = parts(v.holds);
      const levelled = Array.isArray(v.level) && v.level.some((x) => x !== 1);
      return { name: str(v.name), type: str(v.type), levelled, at: take(5 + holds.length), holds };
    }),
    controllers: list(report?.controllers).map((c) => ({
      name: str(c.name),
      reads: str(c.reads),
      moves: str(c.moves),
      at: take(3),
    })),
    valves: list(report?.valves).map((v) => ({ name: str(v.name), at: take(3) })),
    streams: list(report?.streams).map((s) => {
      const own = parts(s.flows);
      return { name: str(s.name), at: take(4 + own.length), parts: own };
    }),
    energies: list(report?.energies).map((e) => ({ unit: str(e.unit), name: str(e.name), at: take(1) })),
  };
}

/** The run's table, where it has a moment at all. */
export const runTable = (tables: readonly ResultTable[]): ResultTable | null =>
  tables.find((t) => t.name === 'run' && t.rows.length > 0) ?? null;

/** The unit a column is in. */
const unitOf = (table: ResultTable, at: number): string => table.columns[at]?.unit ?? '';

/** Its times, in seconds, whatever the table shows them in. */
export const timesOf = (report: Json | null): number[] =>
  Array.isArray(report?.times) ? (report.times as unknown[]).filter((x) => typeof x === 'number') : [];

export interface Curve {
  id: string;
  label: string;
  tone: Tone | 'set';
  /** Its colour is an earlier line's too, so it's drawn in dashes. */
  dashed?: boolean;
  /** Against the time, s. */
  points: [number, number][];
}
export interface Panel {
  name: string;
  unit: string;
  curves: Curve[];
}

/** What a name is of: `level` for `drum.level`, '' for an expression of several. A name may have a dash in it. */
const last = (of: string): string =>
  / - /.test(of) ? '' : (/^[^()+*/]*\.([A-Za-z_]+)(\[[^\]]*\])?$/.exec(of.trim())?.[1] ?? '');
const named: Record<string, string> = { F: 'flow', n: 'flow', level: 'level', opening: 'opening' };

/** Whether two lines are one, to the rounding of their numbers. */
const same = (a: Curve['points'], b: Curve['points']): boolean =>
  a.every(([, v], i) => {
    const w = b[i]?.[1] ?? NaN;
    return Number.isNaN(v) ? Number.isNaN(w) : Math.abs(v - w) <= 1e-9 * Math.abs(v);
  });

/**
 * The panels a run is plotted in, one above another: what it records, or
 * where it records nothing each vessel's pressure and level and each flow. Those
 * of one unit share a panel, and a controller's set point is with what it reads.
 * What a valve passes is its inlet's flow and its outlet's: one line, by both names.
 */
export function panels(report: Json | null, table: ResultTable, times: readonly number[]): Panel[] {
  const l = layoutOf(report);
  const asked = l.records.length
    ? l.records.map((r) => ({ label: r.name, of: r.of, at: r.at }))
    : [
        ...l.vessels.map((v) => ({ label: `${v.name}.P`, of: `${v.name}.P`, at: v.at + 1 })),
        ...l.vessels
          .filter((v) => v.levelled)
          .map((v) => ({ label: `${v.name}.level`, of: `${v.name}.level`, at: v.at + 2 })),
        ...l.streams.map((s) => ({ label: `${s.name}.F`, of: `${s.name}.F`, at: s.at + 2 })),
      ];
  const out: (Panel & { key: string; names: Set<string> })[] = [];
  const share = (of: string) => ['level', 'opening'].includes(last(of));
  const values = (at: number, k: number): [number, number][] =>
    times.map((t, i) => {
      const v = table.rows[i]?.values[at];
      return [t, typeof v === 'number' ? v * k : NaN];
    });
  for (const a of asked) {
    // A level is a share of its height, read in per cent; other pure numbers stay as they are, apart.
    const unit = unitOf(table, a.at);
    const pure = unit === '' || unit === '1';
    const shown = pure ? (share(a.of) ? '%' : '') : unit;
    const key = pure ? `${last(a.of)} ${shown}` : unit;
    let p = out.find((x) => x.key === key);
    if (!p) out.push((p = { key, name: '', unit: shown, curves: [], names: new Set() }));
    const k = shown === '%' ? 100 : 1;
    p.names.add(named[last(a.of)] ?? last(a.of));
    const points = values(a.at, k);
    const twin = p.curves.find((c) => c.tone !== 'set' && same(c.points, points));
    if (twin) twin.label += `, ${a.label}`;
    else p.curves.push({ id: a.label, label: a.label, tone: 'neutral', points });
    // One changed at once is upright: the run has both sides of it at that time.
    for (const c of l.controllers.filter((x) => x.reads === a.of))
      p.curves.push({ id: `${c.name} set point`, label: 'set point', tone: 'set', points: values(c.at + 1, k) });
  }
  const tones: Tone[] = ['neutral', 'vapour', 'liquid', 'liquid2'];
  return out.map(({ names, curves, unit }) => {
    const own = curves.filter((c) => c.tone !== 'set');
    // One line alone is in ink; several each have a colour of their own.
    own.forEach((c, i) => {
      c.tone = own.length === 1 ? 'neutral' : (tones[(i + 1) % tones.length] ?? 'neutral');
      if (i >= tones.length) c.dashed = true;
    });
    return { name: names.size === 1 ? ([...names][0] ?? '') : '', unit, curves };
  });
}

/** The labels at the lines' ends, each at its own height or as near as leaves `gap` between them. */
export function spread(at: readonly number[], gap: number, lo: number, hi: number): number[] {
  const order = at.map((y, i) => ({ y, i })).sort((a, b) => a.y - b.y);
  let from = lo;
  for (const o of order) {
    o.y = Math.max(o.y, from);
    from = o.y + gap;
  }
  let to = hi;
  for (const o of [...order].reverse()) {
    o.y = Math.min(o.y, to);
    to = o.y - gap;
  }
  const out: number[] = [];
  for (const o of order) out[o.i] = o.y;
  return out;
}

/** The flowsheet at one of the run's moments: a solve's tables, of what a run keeps. */
export function tablesAt(report: Json | null, table: ResultTable, i: number): ResultTable[] {
  const l = layoutOf(report);
  const row = table.rows[i]?.values ?? [];
  const cols = (at: number, names: readonly string[]) =>
    names.map((name, k) => ({ name, unit: unitOf(table, at + k) }));
  const first = l.streams[0];
  const out: ResultTable[] = [];
  if (first) {
    const at = [0, 1, 3, 2];
    out.push({
      name: 'streams',
      label: 'stream',
      columns: ['T', 'P', 'vapour fraction', 'molar flow'].map((name, k) => ({
        name,
        unit: unitOf(table, first.at + (at[k] as number)),
      })),
      rows: l.streams.map((s) => ({ label: s.name, values: at.map((k) => row[s.at + k] ?? null) })),
    });
    out.push({
      name: 'component flows',
      label: 'stream',
      columns: cols(first.at + 4, first.parts),
      rows: l.streams.map((s) => ({ label: s.name, values: s.parts.map((_, k) => row[s.at + 4 + k] ?? null) })),
    });
  }
  return out;
}

export interface Told {
  label: string;
  unit: string;
  value: number | null;
}
const cell = (table: ResultTable, i: number, at: number): number | null => {
  const v = table.rows[i]?.values[at];
  return typeof v === 'number' ? v : null;
};

/** A vessel at one moment: its pressure, temperature and level, and how much is in it. */
export function vesselAt(l: Layout, table: ResultTable, i: number, name: string): Told[] {
  const v = l.vessels.find((x) => x.name === name);
  if (!v) return [];
  const told = (label: string, k: number, share = false): Told => {
    const x = cell(table, i, v.at + k);
    return share
      ? { label, unit: '%', value: x === null ? null : x * 100 }
      : { label, unit: unitOf(table, v.at + k), value: x };
  };
  return [
    told('Pressure', 1),
    told('Temperature', 0),
    ...(v.levelled ? [told('Level', 2, true)] : []),
    told('Holds', 3),
  ];
}

export interface Held {
  name: string;
  unit: string;
  reads: number | null;
  set: number | null;
  /** What it moves: a valve's opening in per cent. */
  output: number | null;
  outputUnit: string;
  opens: boolean;
}

/** Each controller at one moment. A level is in per cent, as an opening is. */
export function controllersAt(l: Layout, table: ResultTable, i: number): Held[] {
  return l.controllers.map((c) => {
    const unit = unitOf(table, c.at);
    const share = last(c.reads) === 'level';
    const by = (at: number, k: number) => {
      const x = cell(table, i, at);
      return x === null ? null : x * k;
    };
    const opens = c.moves.endsWith('.opening');
    return {
      name: c.name,
      unit: share ? '%' : unit === '1' ? '' : unit,
      reads: by(c.at, share ? 100 : 1),
      set: by(c.at + 1, share ? 100 : 1),
      output: by(c.at + 2, opens ? 100 : 1),
      outputUnit: opens ? '%' : unitOf(table, c.at + 2),
      opens,
    };
  });
}
