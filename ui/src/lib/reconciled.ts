// What a reconciliation found, a row to a reading and to an input (M13 step
// 17): the service's tables, in the session's units, put side by side with
// what the report says of each. Nothing here is worked out again but which
// reading to offer to leave out.

import { formatNumber } from './format';
import type { ResultTable } from './runs';

type Json = Record<string, unknown>;

export interface ReadingRow {
  of: string;
  unit: string;
  read: number | null;
  reconciled: number | null;
  change: number | null;
  changeUnit: string;
  /** How far it was moved, in standard errors, with the change's sign; null where nothing checks it. */
  off: number | null;
  used: boolean;
  /** Further than chance explains, and further than any other: the one to leave out. */
  suspect: boolean;
  note: string;
}

export interface InputRow {
  key: string;
  unit: string;
  file: number | null;
  reconciled: number | null;
  /** The half width of its interval at 95 %, in a difference's unit; null at a limit, which has none. */
  half: number | null;
  halfUnit: string;
  /** The limit it's held at. */
  at: '' | 'least' | 'most';
}

const list = (v: unknown): Json[] => (Array.isArray(v) ? (v as Json[]) : []);
const num = (v: unknown): number | null => (Number.isFinite(v) ? (v as number) : null);
const str = (v: unknown): string => (typeof v === 'string' ? v : '');

/** A table's value by its column and its row's label. */
function reader(tables: readonly ResultTable[], name: string) {
  const t = tables.find((x) => x.name === name);
  return {
    unit: (k: number) => t?.columns[k]?.unit ?? '',
    value: (row: string, k: number) => num(t?.rows.find((r) => r.label === row)?.values[k]),
  };
}

export function readingRows(report: Json | null, tables: readonly ResultTable[]): ReadingRow[] {
  const reads = reader(tables, 'readings');
  const by = reader(tables, 'differences');
  return list(report?.readings).map((r, k) => ({
    of: str(r.of),
    unit: reads.unit(k),
    read: reads.value('read', k),
    reconciled: reads.value('reconciled', k),
    change: by.value('change', k),
    changeUnit: by.unit(k),
    off: num(r.standard_errors),
    used: r.used === true,
    suspect: r.suspect === true,
    note: str(r.note),
  }));
}

export function inputRows(report: Json | null, tables: readonly ResultTable[]): InputRow[] {
  const values = reader(tables, 'inputs');
  const by = reader(tables, 'input differences');
  return list(report?.inputs).map((r, k) => {
    const [lower, upper] = [values.value('lower', k), values.value('upper', k)];
    return {
      key: str(r.key),
      unit: values.unit(k),
      file: values.value('file', k),
      reconciled: values.value('reconciled', k),
      half: lower === null || upper === null ? null : (upper - lower) / 2,
      halfUnit: by.unit(k),
      at: r.at === 'least' || r.at === 'most' ? r.at : '',
    };
  });
}

/** The most a reading may be off, in standard errors, by chance alone; null where nothing checks any. */
export const mostByChance = (report: Json | null): number | null => num(report?.standard_errors_limit);

export interface Verdict {
  state: 'solved' | 'warning' | 'failed';
  /** For the run's line: a few words. */
  short: string;
  /** The reading it's about, then what's said of it; '' for one about them all. */
  name: string;
  text: string;
  /** The sum of squares and what chance keeps it under. */
  aside: string;
}

/** What the tests say of the readings, as reflux says it, and what to do next. */
export function verdict(report: Json | null, figures: number): Verdict | null {
  const status = str(report?.status);
  if (!report || !['agree', 'disagree', 'unchecked'].includes(status)) return null;
  const message = str(report.message);
  const suspects = list(report.readings).filter((r) => r.suspect === true);
  const one = suspects.length === 1 ? str(suspects[0]?.of) : '';
  const [sum, limit] = [num(report.sum_of_squares), num(report.limit)];
  const told = sum !== null && limit !== null ? [formatNumber(sum, figures), formatNumber(limit, figures)] : null;
  if (status === 'unchecked')
    return { state: 'warning', short: 'Nothing checks the readings', name: '', text: message, aside: '' };
  if (status === 'agree')
    return {
      state: 'solved',
      short: 'The readings agree',
      name: '',
      text: message,
      aside: told ? `Sum of squares ${told[0]}; chance alone gives less than ${told[1]} nineteen times in twenty.` : '',
    };
  const next = suspects.length
    ? ' A bad reading pulls the others with it, so take out one at a time.'
    : ' An error typed too small, or something of the flowsheet that isn’t free to move, does the same.';
  return {
    state: 'failed',
    short: 'The readings don’t agree',
    name: one,
    text: (one && message.startsWith(one) ? message.slice(one.length) : message) + next,
    aside: told ? `Sum of squares ${told[0]}, against ${told[1]}.` : '',
  };
}

/** A difference as it's shown: its sign always, and three figures of it. */
export function signedChange(x: number | null): string {
  const s = formatNumber(x, 3);
  return (x ?? 0) > 0 ? `+${s}` : s;
}
