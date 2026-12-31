// Runs and their results (M14 step 9): a solve's convergence as the service
// tells it, pass by pass; a run's progress for the status bar; Auto-solve's
// rule; the stream table's groups and the streams shown; and the clipboard's
// text, which is the run's own --csv (criterion 7), never the screen's
// rounding. Plain functions, so Vitest runs them alone.

import { counted, formatNumber, scientific } from './format';
import { binaryParts } from './plots';
import { clock } from './time';

/** A table the service gives with a run: streams, points, states (docs/service.md). */
export interface ResultTable {
  name: string;
  label: string;
  columns: { name: string; unit: string }[];
  rows: { label: string; values: (number | string | null)[] }[];
}

export type RunKind = 'solve' | 'study' | 'optimize' | 'fit' | 'envelope' | 'binary' | 'reconcile' | 'dynamic';

// --- convergence ---------------------------------------------------------

/** One block of a solve, as `reflux/progress` tells it: its tears and specs by name, each pass's residuals. */
export interface Block {
  block: number;
  units: string[];
  tears: string[];
  specs: string[];
  passes: { number: number; tears: number[]; specs: number[] }[];
  ended: boolean;
}

const strings = (v: unknown): string[] => (Array.isArray(v) ? v.map(String) : []);
const numbers = (v: unknown): number[] => (Array.isArray(v) ? v.map((x) => (typeof x === 'number' ? x : NaN)) : []);

/**
 * A progress notification heard: a block begun, a pass made, a block
 * solved. Changes `blocks` and returns it; a pass or end for a block not
 * begun is taken as begun with no names (a block of one unit has none).
 */
export function heard(blocks: Block[], p: Record<string, unknown>): Block[] {
  const n = typeof p.block === 'number' ? p.block : -1;
  if (n < 0) return blocks;
  let b = blocks.find((x) => x.block === n);
  if (!b) {
    b = { block: n, units: [], tears: [], specs: [], passes: [], ended: false };
    blocks.push(b);
  }
  if (p.kind === 'block') {
    b.units = strings(p.units);
    b.tears = strings(p.tears);
    b.specs = strings(p.specs);
  } else if (p.kind === 'pass') {
    b.passes.push({
      number: typeof p.number === 'number' ? p.number : b.passes.length + 1,
      tears: numbers(p.tears),
      specs: numbers(p.specs),
    });
  } else if (p.kind === 'ended') b.ended = true;
  return blocks;
}

/** A pass's largest residual, tears and specs alike, by size. */
export const largest = (pass: { tears: number[]; specs: number[] }): number =>
  Math.max(0, ...pass.tears.map(Math.abs), ...pass.specs.map(Math.abs));

/** The blocks that iterated: a block solved in order, with no tear or spec, has no history to show. */
export const iterated = (blocks: readonly Block[]): Block[] => blocks.filter((b) => b.passes.length > 0);

// --- progress --------------------------------------------------------------

/** A run under way, as the status bar shows it. */
export interface Progress {
  kind: RunKind;
  name: string;
  passes: number;
  /** A study's or optimisation's points done, of total, or a dynamic run's seconds; 0 of 0 for a solve. */
  done: number;
  total: number;
}

/** A binary diagram's run, `a|b|at`, in words: `a–b at 1 atm`. */
function binaryWords(name: string): string {
  const p = binaryParts(name);
  return p ? `${p.a}–${p.b} at ${p.at}` : name;
}

const verb: Record<RunKind, string> = {
  solve: 'Solving',
  study: 'Running',
  optimize: 'Optimising',
  fit: 'Fitting',
  envelope: 'Tracing the envelope of',
  binary: 'Tracing',
  reconcile: 'Reconciling',
  dynamic: 'Running',
};

/** The status bar's words for a run: what, which, and how far. */
export function progressText(p: Progress): string {
  const what =
    p.kind === 'solve' ? verb.solve : `${verb[p.kind]} ${p.kind === 'binary' ? binaryWords(p.name) : p.name}`;
  if (p.total > 0) return `${what}, ${howFar(p)}`;
  if (p.passes > 0) return `${what}, pass ${p.passes}…`;
  return `${what}…`;
}

/** How far a run is, in its own document: its points, or the time it has reached. */
export function howFar(p: Progress): string {
  if (p.total <= 0) return 'Running…';
  return p.kind === 'dynamic' ? `${clock(p.done)} of ${clock(p.total)}…` : `${p.done} of ${p.total} points…`;
}

/** How much of a run is done, 0 to 1, where that's known (points, time); null for a solve's passes. */
export const fractionDone = (p: Progress): number | null => (p.total > 0 ? Math.min(1, p.done / p.total) : null);

// --- Auto-solve ----------------------------------------------------------

/** Beyond this, a solve is too slow to run at every edit (ui-design.md, "Always solved"). */
export const autoSolveLimit = 1000;

/**
 * Whether an edit's diagnostics start a solve: Auto-solve on; the file loads
 * (no error); the diagnostics are the text's as it is; the text changed
 * since its last solve; and that solve, if any, took under a second. A run
 * other than a solve is never interrupted for one.
 */
export function autoSolveDue(o: {
  on: boolean;
  errors: number;
  current: boolean;
  changed: boolean;
  lastMs: number | null;
  otherRun: boolean;
}): boolean {
  if (!o.on || o.errors > 0 || !o.current || !o.changed || o.otherRun) return false;
  return o.lastMs === null || o.lastMs < autoSolveLimit;
}

// --- the stream table ------------------------------------------------------

/** A group of the stream table's rows, by the service's tables it shows. */
export interface StreamGroup {
  id: string;
  label: string;
  tables: string[];
}

const phaseLabel: Record<string, string> = { vapour: 'Vapour', liquid: 'Liquid', liquid2: 'Liquid 2' };

/** The groups a solve's tables give, in order: the state, the compounds' flows and fractions, each phase. */
export function streamGroups(tables: readonly ResultTable[]): StreamGroup[] {
  const has = (n: string) => tables.some((t) => t.name === n);
  const out: StreamGroup[] = [];
  const add = (id: string, label: string, names: string[]) => {
    const present = names.filter(has);
    if (present.length) out.push({ id, label, tables: present });
  };
  add('streams', 'State', ['streams']);
  add('component flows', 'Molar flows', ['component flows']);
  add('mass flows', 'Mass flows', ['mass flows']);
  add('mole fractions', 'Mole fractions', ['mole fractions']);
  add('mass fractions', 'Mass fractions', ['mass fractions']);
  for (const phase of ['vapour', 'liquid', 'liquid2'])
    add(phase, phaseLabel[phase] ?? phase, [phase, `${phase} mole fractions`]);
  return out;
}

/** A row of the stream table: a quantity down, its value in each stream shown across. */
export interface StreamRow {
  group: string;
  name: string;
  unit: string;
  values: (number | string | null)[];
  /** A fraction: shown to four decimals. */
  fraction: boolean;
}

/**
 * The stream table: the groups chosen (the state alone when none of them
 * is there), the streams chosen in the solve's order (all when none is, or
 * none of those chosen is in the solve).
 */
export function streamTable(
  tables: readonly ResultTable[],
  groups: readonly string[],
  streams: readonly string[] | null,
): { streams: string[]; rows: StreamRow[] } {
  const all = streamGroups(tables);
  let shown = all.filter((g) => groups.includes(g.id));
  if (!shown.length) shown = all.filter((g) => g.id === 'streams');
  const labels = tables.find((t) => t.name === 'streams')?.rows.map((r) => r.label) ?? [];
  const chosen = streams ? labels.filter((l) => streams.includes(l)) : [];
  const cols = chosen.length ? chosen : labels;
  const rows: StreamRow[] = [];
  for (const g of shown)
    for (const name of g.tables) {
      const t = tables.find((x) => x.name === name);
      if (!t) continue;
      const at = cols.map((c) => t.rows.findIndex((r) => r.label === c));
      const fraction = name.endsWith('fractions');
      for (const [j, c] of t.columns.entries())
        rows.push({
          group: name === g.tables[0] ? g.label : `${g.label} mole fractions`,
          name: c.name,
          unit: c.unit,
          values: at.map((i) => t.rows[i]?.values[j] ?? null),
          fraction: fraction || c.name === 'fraction' || c.name === 'vapour fraction',
        });
    }
  return { streams: cols, rows };
}

// --- the clipboard and CSV ---------------------------------------------------

/** A CSV text's cells (RFC 4180: quotes doubled inside quoted cells, a line break inside one kept). */
export function csvCells(csv: string): string[][] {
  const rows: string[][] = [];
  let row: string[] = [];
  let cell = '';
  let quoted = false;
  for (let i = 0; i < csv.length; i++) {
    const c = csv[i];
    if (quoted) {
      if (c === '"' && csv[i + 1] === '"') {
        cell += '"';
        i++;
      } else if (c === '"') quoted = false;
      else cell += c;
    } else if (c === '"') quoted = true;
    else if (c === ',') {
      row.push(cell);
      cell = '';
    } else if (c === '\n' || c === '\r') {
      if (c === '\r' && csv[i + 1] === '\n') i++;
      row.push(cell);
      rows.push(row);
      row = [];
      cell = '';
    } else cell += c;
  }
  if (cell !== '' || row.length) {
    row.push(cell);
    rows.push(row);
  }
  return rows;
}

/** Cells as tab-separated text, as a spreadsheet pastes them: a cell with a tab, quote or line break quoted. */
export function tsv(rows: readonly (readonly string[])[]): string {
  const cell = (s: string) => (/[\t"\r\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s);
  return rows.map((r) => r.map(cell).join('\t')).join('\n') + '\n';
}

/** A CSV's header and the rows whose first cell is one of `keep` (every row when it's null). */
export function csvRows(csv: string, keep: readonly string[] | null): string[][] {
  const [head, ...rows] = csvCells(csv);
  if (!head) return [];
  return [head, ...(keep ? rows.filter((r) => keep.includes(r[0] ?? '')) : rows)];
}

/** A file name for a run's CSV beside its flowsheet: `reference.toml` gives `reference-streams.csv`. */
export function csvName(file: string, what: string): string {
  const base = file.replace(/\.[^./\\]*$/, '');
  return `${base}-${what.replace(/[^\w.-]+/g, '_')}.csv`;
}

// --- a run's document ------------------------------------------------------

const kindTitle: Record<RunKind, string> = {
  solve: 'Solve',
  study: 'Study',
  optimize: 'Optimisation',
  fit: 'Fit',
  envelope: 'Phase envelope',
  binary: 'Binary diagram',
  reconcile: 'Reconciliation',
  dynamic: 'Dynamic run',
};

/** A run document's tab title: `Study temperature`. */
export const runTitle = (kind: RunKind, name: string): string => `${kindTitle[kind]} ${name}`;

type Json = Record<string, unknown>;
const list = (v: unknown): Json[] => (Array.isArray(v) ? (v as Json[]) : []);
const count = (v: unknown): number => (Number.isFinite(v) ? (v as number) : 0);

/** A study's points' statuses, and the first reason an output had no value, by row. */
export function pointNotes(report: Json | null): { status: string; why: string }[] {
  return list(report?.points).map((p) => {
    const why = list(p.outputs)
      .map((o) => o.reason)
      .find((r): r is string => typeof r === 'string' && r !== '');
    return { status: typeof p.status === 'string' ? p.status : '', why: why ?? '' };
  });
}

/**
 * Where a study's derivatives come from (M13): every one exact, or how many are from
 * differences and how good those are; then what was differenced and why, once
 * each, as `reflux study` says it. Null for a study that asked for none.
 */
export function derivativesSaid(report: Json | null): { whole: string; notes: string[] } | null {
  const points = list(report?.points);
  const made = points
    .flatMap((p) => list(p.derivatives))
    .filter((d) => d.source === 'exact' || d.source === 'differences');
  if (!made.length) return null;
  const by = made.filter((d) => d.source === 'differences');
  // Its error's estimate as a part of it, the worst of them; one that's 0 has no part.
  const part = Math.max(0, ...by.map((d) => (count(d.value) === 0 ? 0 : Math.abs(count(d.error) / count(d.value)))));
  const good = part > 0 ? `, good to ${scientific(part, 2)} of their size or better` : '';
  const said = new Map<string, number>();
  const names = list(report?.sensitivities).map((s) => `d(${String(s.output)})/d(${String(s.input)})`);
  for (const p of points)
    for (const [k, d] of list(p.derivatives).entries()) {
      if (typeof d.note !== 'string' || d.note === '') continue;
      const key = `${names[k] ?? ''}\n${d.note}`;
      said.set(key, (said.get(key) ?? 0) + 1);
    }
  return {
    whole: !by.length
      ? 'Every derivative is exact, from the units’ own.'
      : by.length === made.length
        ? `Every derivative is from differences${good}.`
        : `Of ${made.length} derivatives, ${by.length} ${by.length === 1 ? 'is' : 'are'} from differences${good}; the rest are exact.`,
    notes: [...said].map(([key, n]) => {
      const [name = '', note = ''] = key.split('\n');
      const where = n === points.length ? 'at every point' : `at ${counted(n, 'point')}`;
      return `${name}, ${where}: ${note}`;
    }),
  };
}

/** What a finished run did, in words: its points, iterations or measurements, or why it failed. */
export function outcomeText(
  kind: Exclude<RunKind, 'solve'>,
  status: 'done' | 'failed' | 'cancelled',
  report: Json | null,
  message: string,
): string {
  if (kind === 'dynamic' && report && report.status !== 'failed') return ranText(report, status === 'cancelled');
  if (status === 'cancelled') return 'Stopped';
  if (status === 'failed') return message ? `Failed: ${message}` : 'Failed';
  if (kind === 'study') {
    const notes = pointNotes(report);
    const of = (s: string) => notes.filter((n) => n.status === s).length;
    const parts = [`${of('solved')} solved`];
    if (of('no_value')) parts.push(`${of('no_value')} with no value`);
    if (of('failed')) parts.push(`${of('failed')} failed`);
    return `${notes.length} points: ${parts.join(', ')}`;
  }
  if (kind === 'envelope') {
    const n = list(report?.points).length;
    const c = list(report?.criticals).length;
    // A whole one ends back at its start's pressure: only one cut short says where.
    const ended = report?.complete === false ? `; ended early: ${String(report.ended)}` : '';
    return `${n} points, ${c} ${c === 1 ? 'critical point' : 'critical points'}${ended}`;
  }
  if (kind === 'binary') {
    const n = list(report?.branches).reduce((k, b) => k + list(b.points).length, 0);
    const a = list(report?.azeotropes).length;
    return `${n} points, ${a} ${a === 1 ? 'azeotrope' : 'azeotropes'}`;
  }
  if (kind === 'reconcile') {
    const all = list(report?.readings);
    const used = all.filter((r) => r.used).length;
    const out = used < all.length ? `, ${all.length - used} left out` : '';
    return `${used} ${used === 1 ? 'reading' : 'readings'}${out}, ${count(report?.iterations)} iterations, ${count(report?.solves)} solves`;
  }
  if (kind === 'optimize') {
    const its = list(report?.iterations).length;
    return `Optimal after ${its} ${its === 1 ? 'iteration' : 'iterations'}, ${count(report?.solves)} solves`;
  }
  return `Fitted on ${count(report?.measurements)} measurements, ${count(report?.dof)} degrees of freedom, ${count(report?.iterations)} iterations`;
}

/** How far a dynamic run got, in how many steps, how well its balances close, and why it stopped if it did. */
function ranText(report: Json, cancelled: boolean): string {
  const times = Array.isArray(report.times) ? (report.times as number[]) : [];
  const ran = `${clock(times.at(-1) ?? 0)} in ${count(report.steps)} steps`;
  const c = report.closure as { material?: number; energy?: number } | null;
  const off = Math.max(Math.abs(c?.material ?? 0), Math.abs(c?.energy ?? 0));
  const closed = c ? `, balances closed to ${formatNumber(off, 1)}` : '';
  if (cancelled) return `Stopped at ${ran}${closed}`;
  if (report.status !== 'stopped') return ran + closed;
  const at = typeof report.stopped_at === 'number' ? report.stopped_at : (times.at(-1) ?? 0);
  return `Stopped at ${clock(at)}: ${typeof report.reason === 'string' ? report.reason : ''}`;
}

/** A moment's stream table as it's shown, a column to each stream, for the clipboard: a run has no CSV of one moment. */
export const momentCsv = (view: { streams: string[]; rows: StreamRow[] }): string[][] => [
  ['stream', 'unit', ...view.streams],
  ...view.rows.map((r) => [
    r.name,
    r.unit === '1' ? '' : r.unit,
    ...r.values.map((v) => (v === null ? '' : String(v))),
  ]),
];
