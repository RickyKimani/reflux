// A column's form (the owner's review of 2026-12-23): its specifications
// chosen by name and written as the equations the file has, its condenser
// and reboiler with the products and specifications that go with each, its
// side draws and heaters. A specification the form has no name for is shown
// as its equation, so nothing the file can say is lost here.
import type { Operation, Table, Value } from './basis';
import { text } from './basis';
import { connectOp, takerOf, type LoadedSheet, type SheetUnit } from './diagram';
import { isNumeric, typedQuantity, type Measure } from './unitform';

// --- Specifications ---

/** What a specification fixes: a form's choice, with its product, component or stage. */
export type SpecKind =
  | 'reflux_ratio'
  | 'boilup_ratio'
  | 'flow'
  | 'fraction'
  | 'recovery'
  | 'stage_T'
  | 'condenser.duty'
  | 'reboiler.duty'
  | 'equation';

export interface Spec {
  kind: SpecKind;
  /** The product a flow, fraction or recovery is of. */
  product: string;
  component: string;
  stage: string;
  /** Its number as typed, and its unit; an equation's whole text is its number. */
  value: string;
  unit: string;
}

export const blankSpec: Spec = { kind: 'reflux_ratio', product: '', component: '', stage: '', value: '', unit: '' };

const num = String.raw`([+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)`;
const nameOf = String.raw`\[\s*(?:'([^']*)'|([A-Za-z_][A-Za-z0-9_]*))\s*\]`;
const readers: [SpecKind, RegExp][] = [
  ['reflux_ratio', new RegExp(`^reflux_ratio = ${num}$`)],
  ['boilup_ratio', new RegExp(`^boilup_ratio = ${num}$`)],
  ['flow', new RegExp(String.raw`^(\w+)\.F = ${num} (\S+)$`)],
  ['fraction', new RegExp(String.raw`^(\w+)\.x${nameOf} = ${num}( %)?$`)],
  ['recovery', new RegExp(String.raw`^(\w+)\.n${nameOf} = ${num} ?\* ?feeds\.n${nameOf}$`)],
  ['condenser.duty', new RegExp(String.raw`^condenser\.duty = ${num} (\S+)$`)],
  ['reboiler.duty', new RegExp(String.raw`^reboiler\.duty = ${num} (\S+)$`)],
];

/** A specification's equation read as the form's choice; as an equation where it's none of them. */
export function readSpec(equation: string): Spec {
  const s = equation.trim().replace(/\s+/g, ' ');
  for (const [kind, re] of readers) {
    const m = re.exec(s);
    if (!m) continue;
    const g = (i: number) => m[i] ?? '';
    if (kind === 'flow') return { ...blankSpec, kind, product: g(1), value: g(2), unit: g(3) };
    if (kind === 'fraction') return { ...blankSpec, kind, product: g(1), component: g(2) || g(3), value: g(4) + g(5) };
    if (kind === 'recovery') {
      const [a, b] = [g(2) || g(3), g(5) || g(6)];
      if (a !== b) continue;
      return { ...blankSpec, kind, product: g(1), component: a, value: g(4) };
    }
    // A ratio, or a duty with its unit.
    return { ...blankSpec, kind, value: g(1), unit: g(2) };
  }
  // A stage's temperature, in kelvins or read on a scale: stage5.T = 323 K, (stage5.T in degC) = 50.
  const t =
    new RegExp(String.raw`^stage(?<stage>\d+)\.T = (?<value>${num}) (?<unit>K)$`).exec(s) ??
    new RegExp(String.raw`^\(?stage(?<stage>\d+)\.T in (?<unit>\S+?)\)? = (?<value>${num})$`).exec(s);
  if (t) return { ...blankSpec, ...(t.groups as Pick<Spec, 'stage' | 'value' | 'unit'>), kind: 'stage_T' };
  return { ...blankSpec, kind: 'equation', value: equation };
}

const quoted = (name: string): string => (/^[A-Za-z_][A-Za-z0-9_]*$/.test(name) ? name : `'${name}'`);

/** The choice as the file's equation, or null while it's missing its number, component or stage. */
export function writeSpec(s: Spec): string | null {
  const v = s.value.trim().replace(/−/g, '-');
  if (v === '') return null;
  const c = quoted(s.component);
  switch (s.kind) {
    case 'equation':
      return v;
    case 'reflux_ratio':
    case 'boilup_ratio':
      return `${s.kind} = ${v}`;
    case 'flow':
      return `${s.product}.F = ${withUnit(v, s.unit)}`;
    case 'fraction':
      return s.component ? `${s.product}.x[${c}] = ${v}` : null;
    case 'recovery':
      return s.component ? `${s.product}.n[${c}] = ${v}*feeds.n[${c}]` : null;
    case 'stage_T':
      if (!s.stage.trim()) return null;
      // Only kelvins stand in an equation: another scale is read off the T.
      return s.unit === 'K' || !isNumeric(v)
        ? `stage${s.stage.trim()}.T = ${withUnit(v, s.unit)}`
        : `(stage${s.stage.trim()}.T in ${s.unit}) = ${v}`;
    default:
      return `${s.kind} = ${withUnit(v, s.unit)}`;
  }
}

const withUnit = (v: string, unit: string): string => String(typedQuantity(v, unit));

export const specMeasure = (k: SpecKind): Measure =>
  k === 'flow'
    ? 'molar_flow'
    : k === 'stage_T'
      ? 'temperature'
      : k === 'condenser.duty' || k === 'reboiler.duty'
        ? 'power'
        : k === 'fraction' || k === 'recovery'
          ? 'fraction'
          : 'number';

export interface SpecChoice {
  id: string;
  label: string;
  kind: SpecKind;
  product: string;
}

const capital = (s: string) => s.charAt(0).toUpperCase() + s.slice(1).replace(/_/g, ' ');

/** What a column with these ends and products may be specified by, in words. */
export function specChoices(table: Table | null, products: readonly string[]): SpecChoice[] {
  const out: SpecChoice[] = [];
  const add = (kind: SpecKind, label: string, product = '') =>
    out.push({ id: product ? `${kind}:${product}` : kind, label, kind, product });
  const condenser = text(table?.condenser);
  const reboiler = text(table?.reboiler);
  if (condenser !== 'none') add('reflux_ratio', 'Reflux ratio');
  if (reboiler !== 'none') add('boilup_ratio', 'Boil-up ratio');
  for (const p of products) {
    const name = p === 'vapour' ? 'Vapour distillate' : capital(p);
    add('flow', `${name} flow`, p);
    add('fraction', `${name} fraction of`, p);
    add('recovery', `${name} recovery of`, p);
  }
  if (condenser !== 'none') add('condenser.duty', 'Condenser duty');
  if (reboiler !== 'none') add('reboiler.duty', 'Reboiler duty');
  add('stage_T', 'Temperature of stage');
  add('equation', 'An equation');
  return out;
}

export const choiceId = (s: Spec): string => (s.product ? `${s.kind}:${s.product}` : s.kind);

export const specsOf = (table: Table | null): string[] => (Array.isArray(table?.specs) ? table.specs.map(text) : []);

const draws = (table: Table | null): Table[] => rowsOf(table, 'draws');

/** How many specifications a column takes: one for each end it has, a mixed condenser's second, each draw without a rate. */
export function freedoms(table: Table | null): number {
  const c = text(table?.condenser);
  const r = text(table?.reboiler);
  return (
    (c && c !== 'none' ? 1 : 0) +
    (c === 'partial-mixed' ? 1 : 0) +
    (r && r !== 'none' ? 1 : 0) +
    draws(table).filter((d) => d.rate === undefined).length
  );
}

/** The specifications written whole; none of them, no list. */
export const specOps = (unit: string, equations: readonly string[]): Operation[] => [
  { op: 'set', key: ['unit', unit, 'specs'], value: equations.length ? [...equations] : null },
];

/**
 * A specification being filled in: the file holds whole equations alone, so
 * one with its number still to come waits here, at its place in the list.
 * `sent` is the equation it was written as, until the file is read with it;
 * `was` those it takes the place of, each until it's gone from the file.
 */
export interface Draft {
  at: number;
  spec: Spec;
  sent: string | null;
  was?: Replaced[];
}

/** An equation a draft replaces: in the file, or `seen` false, on its way there. */
export interface Replaced {
  equation: string;
  seen: boolean;
}

/** A row of the form's specifications: the file's own (`file` its place there), a draft, or one still to choose. */
export interface SpecRow {
  spec: Spec | null;
  file: number;
  draft: Draft | null;
}

/** The rows shown: the file's, the drafts at their places, and blanks up to as many as the column takes. */
export function specRows(file: readonly string[], drafts: readonly Draft[], takes: number): SpecRow[] {
  // One the file has by now is the file's row.
  const waiting = drafts.filter((d) => d.sent === null || !file.includes(d.sent));
  // One being replaced isn't shown beside its draft: a number typed in it
  // would go with it.
  const going = waiting.flatMap((d) => (d.was ?? []).map((w) => file.indexOf(w.equation)));
  const rows: SpecRow[] = file.flatMap((e, i) =>
    going.includes(i) ? [] : [{ spec: readSpec(e), file: i, draft: null }],
  );
  for (const d of waiting.sort((a, b) => a.at - b.at))
    rows.splice(Math.min(d.at, rows.length), 0, { spec: d.spec, file: -1, draft: d });
  while (rows.length < takes) rows.push({ spec: null, file: -1, draft: null });
  return rows;
}

/** What a row's draft replaces: what it did before, and its own equation in the file or sent to it. */
export const replaces = (row: SpecRow, equation: string | null): Replaced[] => [
  ...(row.draft?.was ?? []),
  ...(equation === null ? [] : [{ equation, seen: false }]),
];

/** The drafts once the file is read: one it has as sent is the file's own row, and one replaced and gone is nobody's. */
export function stillDrafts(file: readonly string[], drafts: Draft[]): Draft[] {
  const next = drafts
    .filter((d) => d.sent === null || !file.includes(d.sent))
    .map((d): Draft => {
      const was = (d.was ?? [])
        .filter((w) => !w.seen || file.includes(w.equation))
        .map((w) => (w.seen || !file.includes(w.equation) ? w : { ...w, seen: true }));
      return was.length === (d.was ?? []).length && was.every((w, i) => w === d.was?.[i]) ? d : { ...d, was };
    });
  return next.length === drafts.length && next.every((d, i) => d === drafts[i]) ? drafts : next;
}

/** The file's equations with a draft's written where it stands among them. */
export function withSpec(file: readonly string[], rows: readonly SpecRow[], at: number, equation: string): string[] {
  const before = rows.slice(0, at).filter((x) => x.file >= 0).length;
  return [...file.slice(0, before), equation, ...file.slice(before)];
}

// --- The ends ---

/** The products a condenser gives at the top, by their ports' names: a partial one's vapour, or the top stage's own. */
const topsOf = (condenser: string): string[] =>
  condenser === 'total' ? ['distillate'] : condenser === 'partial-mixed' ? ['vapour', 'distillate'] : ['vapour'];

/** Whether a specification still means something for a column's ends and products. */
function stands(equation: string, condenser: string, reboiler: string, products: readonly string[]): boolean {
  if (condenser === 'none' && /\b(reflux_ratio|condenser\.duty)\b/.test(equation)) return false;
  if (reboiler === 'none' && /\b(boilup_ratio|reboiler\.duty)\b/.test(equation)) return false;
  for (const p of ['distillate', 'vapour'])
    if (!products.includes(p) && new RegExp(String.raw`\b${p}\.`).test(equation)) return false;
  return true;
}

/**
 * The condenser or reboiler chosen, with all that goes with it in the one
 * edit, so the file loads: the top product's port named as the new
 * condenser names it (its stream kept), specifications of a product that
 * only changed its name written with the new one, those that no longer mean
 * anything or are more than it takes taken out, and a condenser's own
 * settings with the condenser.
 */
export function endOps(
  sheet: LoadedSheet,
  u: SheetUnit,
  table: Table | null,
  end: 'condenser' | 'reboiler',
  to: string,
): Operation[] {
  const at = (...k: (string | number)[]) => ['unit', u.name, ...k];
  const ops: Operation[] = [{ op: 'set', key: at(end), value: to }];
  const now: Table = { ...table, [end]: to };
  const condenser = text(now.condenser) || 'total';
  const reboiler = text(now.reboiler);
  let specs = specsOf(table);
  const products = topsOf(condenser);
  if (end === 'condenser') {
    const streamOf = (name: string) => u.ports.find((p) => p.dir === 'out' && p.name === name)?.stream;
    const had = ['vapour', 'distillate'].filter((p) => streamOf(p) !== undefined);
    const gone = had.filter((p) => !products.includes(p));
    const come = products.filter((p) => !had.includes(p));
    // The outlets by the names of their ports; a list, `out`, keeps its places.
    const byName = u.ports.every((p) => p.key !== 'out');
    if (byName) {
      // One in the other's place, a vapour for the distillate or back: its stream goes on, and what's said of it.
      const [from, to] = [gone[0], come[0]];
      const swapped = from !== undefined && to !== undefined;
      for (const p of come) ops.push({ op: 'set', key: at(p), value: swapped ? (streamOf(from) as string) : '' });
      for (const p of gone) {
        const taker = swapped ? null : takerOf(sheet, streamOf(p) as string);
        if (taker) ops.push(connectOp(taker.unit, taker.port, ''));
        if (table?.[p] !== undefined) ops.push({ op: 'set', key: at(p), value: null });
      }
      if (swapped) specs = specs.map((s) => s.replace(new RegExp(String.raw`\b${from}\.`, 'g'), `${to}.`));
    }
    // A subcooled reflux is a total condenser's; its pressure is any condenser's.
    const lost = [...(condenser === 'none' ? ['condenser_pressure'] : []), 'reflux_T', 'subcooling'];
    if (condenser !== 'total')
      for (const k of lost) if (table?.[k] !== undefined) ops.push({ op: 'set', key: at(k), value: null });
  }
  const kept = specs.filter((s) => stands(s, condenser, reboiler, products)).slice(0, freedoms(now));
  const before = specsOf(table);
  if (kept.length !== before.length || kept.some((s, i) => s !== before[i]))
    ops.push({ op: 'set', key: at('specs'), value: kept.length ? kept : null });
  return ops;
}

// --- Rows: side draws, side heaters, steps ---

/** A list of tables in the file: `draws = [{ … }]`. */
export const rowsOf = (table: Table | null, key: string): Table[] => {
  const v = table?.[key];
  return Array.isArray(v) ? v.filter((x): x is Table => !!x && typeof x === 'object' && !Array.isArray(x)) : [];
};

/** The list written whole, one row changed, added (one past the end) or taken out with null; none left, no list. */
export function rowOps(unit: string, table: Table | null, key: string, i: number, row: Table | null): Operation[] {
  const rows = rowsOf(table, key);
  const next: Value[] =
    row === null ? rows.filter((_, k) => k !== i) : [...rows.slice(0, i), row, ...rows.slice(i + 1)];
  return [{ op: 'set', key: ['unit', unit, key], value: next.length ? next : null }];
}

/** A row with one of its keys changed, or without it: a draw with no rate leaves it to a specification. */
export function rowWith(row: Table, key: string, value: Value): Table {
  if (value === null) return Object.fromEntries(Object.entries(row).filter(([k]) => k !== key));
  return { ...row, [key]: value };
}

/** A new side draw, its port named and open; with no rate, it's one more specification's to set. */
export function addDrawOps(u: SheetUnit, table: Table | null): Operation[] {
  const taken = new Set(u.ports.map((p) => p.name));
  let n = 1;
  while (taken.has(`side${n}`)) n++;
  return [
    ...rowOps(u.name, table, 'draws', draws(table).length, { port: `side${n}`, stage: '', phase: 'liquid' }),
    { op: 'set', key: ['unit', u.name, `side${n}`], value: '' },
  ];
}

/** A side draw taken out, with its port, its stream let go and the specifications that name it. */
export function takeDrawOps(sheet: LoadedSheet, u: SheetUnit, table: Table | null, i: number): Operation[] {
  const name = text((draws(table)[i] as Table).port);
  const port = u.ports.find((p) => p.name === name);
  const taker = port ? takerOf(sheet, port.stream) : null;
  const ops: Operation[] = taker ? [connectOp(taker.unit, taker.port, '')] : [];
  ops.push(...rowOps(u.name, table, 'draws', i, null));
  if (table?.[name] !== undefined) ops.push({ op: 'set', key: ['unit', u.name, name], value: null });
  const left = { ...table, draws: draws(table).filter((_, k) => k !== i) } as Table;
  const specs = specsOf(table);
  const kept = specs.filter((s) => !new RegExp(String.raw`\b${name}\.`).test(s)).slice(0, freedoms(left));
  if (kept.length !== specs.length)
    ops.push({ op: 'set', key: ['unit', u.name, 'specs'], value: kept.length ? kept : null });
  return ops;
}

/** The products a specification may be of: the outlets of the column as the file has it. */
export const productsOf = (u: SheetUnit): string[] => u.ports.filter((p) => p.dir === 'out').map((p) => p.name);
