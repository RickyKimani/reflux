// The right pane's results (the owner's review of 2026-12-23): what the
// last solve says of the unit or stream chosen, and every unit's heat and
// work, each number from the service's tables in the session's units.

import type { ResultTable } from './runs';

const table = (tables: readonly ResultTable[], name: string): ResultTable | undefined =>
  tables.find((t) => t.name === name);

/** One of a unit's rates of heat or work: into its material above zero. */
export interface Energy {
  unit: string;
  /** What the unit calls it: `duty`, `work`, a column's `condenser`, a side heater's name, or `exchanged`. */
  name: string;
  rate: number;
  measure: string;
}

/** The largest rate the streams carry, F·|H|. */
function carried(tables: readonly ResultTable[]): number {
  const t = table(tables, 'streams');
  const [f, h] = ['molar flow', 'H'].map((n) => t?.columns.findIndex((c) => c.name === n) ?? -1) as [number, number];
  return Math.max(0, ...(t?.rows ?? []).map((r) => Math.abs(Number(r.values[f] ?? 0) * Number(r.values[h] ?? 0)) || 0));
}

/**
 * Every heat and work of the solve, unit by unit as the report has them. One
 * under 1e-12 of what the streams carry is the balance's rounding, an
 * adiabatic drum's 9e-10 W beside 4 MW, and is none.
 */
export function energies(tables: readonly ResultTable[]): Energy[] {
  const t = table(tables, 'energy');
  if (!t) return [];
  const least = 1e-12 * carried(tables);
  return t.rows.flatMap((r) =>
    t.columns.flatMap((c, k) => {
      const v = r.values[k];
      return typeof v === 'number'
        ? [{ unit: r.label, name: c.name, rate: Math.abs(v) < least ? 0 : v, measure: c.unit }]
        : [];
    }),
  );
}

/** A rate in words that carry its direction, for its size to follow: "Heat removed". */
export function energyWords(e: Energy): string {
  const way = e.rate < 0 ? 'removed' : 'added';
  if (e.name === 'duty') return `Heat ${way}`;
  if (e.name === 'work') return e.rate < 0 ? 'Power produced' : 'Power used';
  if (e.name === 'exchanged') return 'Heat exchanged';
  if (e.name === 'condenser' || e.name === 'reboiler')
    return `${e.name === 'condenser' ? 'Condenser' : 'Reboiler'} heat ${way}`;
  return `${e.name}: heat ${way}`;
}

/** What it is in the list of them all: heat, work, or which of a unit's heats. */
export const energyKind = (e: Energy): string =>
  e.name === 'duty'
    ? 'heat'
    : e.name === 'work'
      ? 'work'
      : e.name === 'exchanged'
        ? 'heat exchanged'
        : `${e.name} heat`;

export interface Row {
  label: string;
  unit: string;
  values: (number | string | null)[];
  fraction: boolean;
}

/** A row's symbol, where three streams or more leave no room for its name: an expression's own (`gas.T`). */
export const symbol = (label: string): string =>
  ({
    Temperature: 'T',
    Pressure: 'P',
    'Vapour fraction': 'Vapour',
    'Molar flow': 'F',
    'Mass flow': 'Mass',
    Enthalpy: 'H',
  })[label] ?? label;

const words: Record<string, string> = {
  T: 'Temperature',
  P: 'Pressure',
  'vapour fraction': 'Vapour fraction',
  'molar flow': 'Molar flow',
  'mass flow': 'Mass flow',
  H: 'Enthalpy',
};

/** The streams given, across, and what each is like, down; one not in the solve is left out. */
export function streamRows(
  tables: readonly ResultTable[],
  streams: readonly string[],
  of: readonly string[] = ['T', 'P', 'vapour fraction', 'molar flow', 'H'],
): { streams: string[]; rows: Row[] } {
  const t = table(tables, 'streams');
  const at = [...new Set(streams)].flatMap((s) => t?.rows.find((r) => r.label === s) ?? []);
  const rows = of.flatMap((name) => {
    const k = t?.columns.findIndex((c) => c.name === name) ?? -1;
    if (k < 0) return [];
    return [
      {
        label: words[name] ?? name,
        unit: (t as ResultTable).columns[k]?.unit as string,
        values: at.map((r) => r.values[k] ?? null),
        fraction: name === 'vapour fraction',
      },
    ];
  });
  return { streams: at.map((r) => r.label), rows };
}

/** A stream's mole fractions, each component's a row. */
export function composition(tables: readonly ResultTable[], stream: string): Row[] {
  const t = table(tables, 'mole fractions');
  const r = t?.rows.find((x) => x.label === stream);
  if (!t || !r) return [];
  return t.columns.map((c, k) => ({ label: c.name, unit: '', values: [r.values[k] ?? null], fraction: true }));
}

/** What of a design is counted: a whole number, with no decimals. */
const counts = new Set(['stages in a column', 'feed stage']);

/** A unit's own answer past its streams: a shortcut column's design, an exchanger's UA and least approach. */
export function design(tables: readonly ResultTable[], unit: string): Row[] {
  const t = table(tables, `design ${unit}`);
  const r = t?.rows[0];
  if (!t || !r) return [];
  return t.columns.map((c, k) => ({
    label: c.name.charAt(0).toUpperCase() + c.name.slice(1),
    unit: c.unit,
    values: [counts.has(c.name) && typeof r.values[k] === 'number' ? String(r.values[k]) : (r.values[k] ?? null)],
    fraction: false,
  }));
}
