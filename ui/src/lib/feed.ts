// A feed from the palette (after M14 step 18, the owner's choice of
// 2026-12-23): its state, flow and composition typed in a form where it was
// dropped, every number the user's, written as `[feed.NAME]` with its tag's
// place and, dropped on a unit's open inlet, the inlet joined to it. A feed
// no unit takes loads in format 9, as an open port does, and only a solve
// refuses it, so it may be joined after by a drag from its tag.
import type { Operation, Table, Value } from './basis';
import { tableAt } from './basis';
import {
  connectOp,
  endOf,
  freshName,
  moveOps,
  nodeId,
  streamNames,
  type Drawing,
  type LoadedSheet,
  type SheetPort,
} from './diagram';
import type { Cell } from './route';
import { fractionOf, shownQuantity } from './unitform';
import type { Units } from './units';

/** The two of T, P, H and the vapour fraction that give a feed's state. */
export const states = [
  { value: 'TP', label: 'Temperature and pressure', keys: ['T', 'P'] },
  { value: 'PH', label: 'Pressure and enthalpy', keys: ['P', 'H'] },
  { value: 'TV', label: 'Temperature and vapour fraction', keys: ['T', 'V'] },
  { value: 'PV', label: 'Pressure and vapour fraction', keys: ['P', 'V'] },
] as const;
export type FeedState = (typeof states)[number]['value'];
export const keysOfState = (s: FeedState): readonly ('T' | 'P' | 'H' | 'V')[] =>
  (states.find((x) => x.value === s) as (typeof states)[number]).keys;

export type FeedBasis = 'mole_fractions' | 'mass_fractions' | 'molar_flows' | 'mass_flows';
/** Whether a composition is each component's flow, with no total of its own. */
export const byFlows = (b: FeedBasis): boolean => b === 'molar_flows' || b === 'mass_flows';

/** What the form holds, each value as typed. */
export interface FeedEntry {
  name: string;
  state: FeedState;
  T: string;
  Tunit: string;
  P: string;
  Punit: string;
  H: string;
  Hunit: string;
  /** The vapour fraction. */
  V: string;
  flow: string;
  /** The flow's unit, or each component's where the composition is flows. */
  flowUnit: string;
  basis: FeedBasis;
  /** By the file's name for each compound, its fraction or flow; a field left empty is none of it. */
  fractions: Record<string, string>;
}

/** A form with nothing in it yet, in the session's units. */
export const blankFeed = (name: string, set: Units): FeedEntry => ({
  name,
  state: 'TP',
  T: '',
  Tunit: set.temperature,
  P: '',
  Punit: set.pressure,
  H: '',
  Hunit: set.molar_enthalpy,
  V: '',
  flow: '',
  flowUnit: set.molar_flow,
  basis: 'mole_fractions',
  fractions: {},
});

/** A fraction of the file as its field has it: a number, or a percentage as one. */
const fractionText = (v: Value | undefined): string => {
  const q = shownQuantity(v);
  return q.unit ? `${q.text} ${q.unit}` : q.text;
};

/** A fraction's field as the file has it: a percentage stays one. */
const fractionValue = (s: string): Value => (isNumber(s) ? Number(s) : fractionText(s));

/** A feed of the file as the form holds it, each number in the unit the file has it in. */
export function feedEntry(name: string, table: Table, set: Units): FeedEntry {
  const e = blankFeed(name, set);
  const take = (
    v: Value | undefined,
    value: 'T' | 'P' | 'H' | 'flow',
    unit: 'Tunit' | 'Punit' | 'Hunit' | 'flowUnit',
  ) => {
    const q = shownQuantity(v);
    e[value] = q.text;
    if (q.unit) e[unit] = q.unit;
  };
  take(table.T, 'T', 'Tunit');
  take(table.P, 'P', 'Punit');
  take(table.H, 'H', 'Hunit');
  take(table.flow, 'flow', 'flowUnit');
  e.V = fractionText(table.vapour_fraction);
  const has = (k: string) => table[k] !== undefined;
  e.state = has('H') ? 'PH' : has('vapour_fraction') ? (has('T') ? 'TV' : 'PV') : 'TP';
  for (const b of ['mole_fractions', 'mass_fractions', 'molar_flows', 'mass_flows'] as const) {
    const t = tableAt(table, b);
    if (!t) continue;
    e.basis = b;
    const each = Object.entries(t).map(([c, v]) => [c, shownQuantity(v)] as const);
    const unit = byFlows(b) ? (each[0]?.[1].unit ?? '') : '';
    if (unit) e.flowUnit = unit;
    // One in a unit of its own keeps it, beside its number; so does a percentage.
    e.fractions = Object.fromEntries(
      each.map(([c, q]) => [c, q.unit && q.unit !== unit ? `${q.text} ${q.unit}` : q.text]),
    );
  }
  return e;
}

/**
 * Whether a form holds anything it didn't as it opened: told from what the
 * fields say, not from what they'd write, so that a file's own way of giving
 * a number is never a change. A unit, or another way to give the state or the
 * composition, counts once there's a number with it.
 */
export function feedTyped(e: FeedEntry, opened: FeedEntry, names: readonly string[]): boolean {
  const said = (x: FeedEntry) => {
    const flows = byFlows(x.basis);
    const values: string[][] = keysOfState(x.state).map((k) => [k, x[k].trim(), k === 'V' ? '' : x[`${k}unit`]]);
    if (!flows) values.push(['flow', x.flow.trim(), x.flowUnit]);
    for (const n of names) values.push([x.basis, (x.fractions[n] ?? '').trim(), n, flows ? x.flowUnit : '']);
    return JSON.stringify([x.name.trim(), values.filter((v) => v[1] !== '')]);
  };
  return said(e) !== said(opened);
}

/** What's wrong with an entry, field by field; empty when it may be sent. */
export interface FeedProblems {
  name?: string;
  T?: string;
  P?: string;
  H?: string;
  V?: string;
  flow?: string;
  /** The composition as a whole: none given, or a sum not 1. */
  fractions?: string;
  /** A compound's own field. */
  each?: Record<string, string>;
}

/** A number as a flowsheet file reads one: digits, a point, an exponent. */
const numberText = /^[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?$/;

export const isNumber = (s: string): boolean => numberText.test(s.trim());

/**
 * The fractions' sum, over the fields given; NaN while one isn't a number.
 * Summed in the compounds' order, as the file is read.
 */
export function fractionSum(e: FeedEntry, names: readonly string[]): number {
  let sum = 0;
  for (const n of names) {
    const v = (e.fractions[n] ?? '').trim();
    if (v === '') continue;
    sum += fractionOf(v);
  }
  return sum;
}

/**
 * The entry checked as the file will be: a name no unit or stream has, each
 * of T, P and flow a number, each fraction from 0 to 1 or a percentage, at least
 * one given, summing to 1 within the reader's 1e-6. What the numbers mean
 * (a T with no state, a flow below 0) is the service's to say.
 */
export function feedProblems(
  e: FeedEntry,
  names: readonly string[],
  sheet: LoadedSheet,
  /** The feed's own name, for one the file has: not taken by another. */
  own?: string,
): FeedProblems {
  const out: FeedProblems = {};
  const name = e.name.trim();
  const flows = byFlows(e.basis);
  if (!name) out.name = 'A feed needs a name.';
  else if (name !== own && (sheet.units.some((u) => u.name === name) || streamNames(sheet).has(name)))
    out.name = `${name} is taken: a unit or a stream has it.`;
  for (const k of [...keysOfState(e.state), ...(flows ? [] : (['flow'] as const))])
    if (k === 'V' ? Number.isNaN(fractionOf(e.V)) : !isNumber(e[k])) out[k] = e[k].trim() ? 'Not a number.' : 'Needed.';
  const each: Record<string, string> = {};
  let given = false;
  for (const n of names) {
    const v = (e.fractions[n] ?? '').trim();
    if (v === '') continue;
    given = true;
    // A flow may keep a unit of its own beside its number.
    const q = shownQuantity(v).text;
    const x = !flows ? fractionOf(v) : isNumber(q) ? Number(q) : NaN;
    if (Number.isNaN(x)) each[n] = 'Not a number.';
    else if (x < 0) each[n] = flows ? 'Not below 0.' : 'From 0 to 1.';
    else if (!flows && x > 1) each[n] = 'From 0 to 1.';
  }
  if (Object.keys(each).length) out.each = each;
  else if (!given) out.fractions = `Give at least one compound its ${flows ? 'flow' : 'fraction'}.`;
  else if (!flows) {
    const sum = fractionSum(e, names);
    if (!(Math.abs(sum - 1) <= 1e-6)) out.fractions = `They sum to ${Number(sum.toPrecision(12))}, not 1.`;
  }
  return out;
}

export const hasProblems = (p: FeedProblems): boolean => Object.keys(p).length > 0;

/** The entry as `[feed.NAME]`'s values: quantities as their text, fractions as numbers or percentages. */
export function feedValues(e: FeedEntry, names: readonly string[]): Table {
  const flows = byFlows(e.basis);
  const each: Table = {};
  for (const n of names) {
    const v = (e.fractions[n] ?? '').trim();
    if (v !== '') each[n] = !flows ? fractionValue(v) : isNumber(v) ? `${v} ${e.flowUnit}` : v;
  }
  const out: Table = {};
  for (const k of keysOfState(e.state))
    if (k === 'V') out.vapour_fraction = fractionValue(e.V);
    else out[k] = `${e[k].trim()} ${e[`${k}unit`]}`;
  if (!flows) out.flow = `${e.flow.trim()} ${e.flowUnit}`;
  out[e.basis] = each;
  return out;
}

/** The keys of a feed's state, flow and composition, of which its values are some. */
const feedKeys = [
  'T',
  'P',
  'H',
  'vapour_fraction',
  'flow',
  'mole_fractions',
  'mass_fractions',
  'molar_flows',
  'mass_flows',
];

/**
 * A feed of the file changed: each key whose value isn't the file's written,
 * the ones it's no longer given by taken out, and its name changed
 * everywhere last, all one edit; none for a form with nothing changed.
 */
export function feedChanges(name: string, table: Table, e: FeedEntry, names: readonly string[]): Operation[] {
  const next = feedValues(e, names);
  const same = (a: Value | undefined, b: Value | undefined) => JSON.stringify(a) === JSON.stringify(b);
  const ops: Operation[] = feedKeys
    .filter((k) => !same(next[k], table[k]))
    .map((k) => ({ op: 'set', key: ['feed', name, k], value: next[k] ?? null }));
  const to = e.name.trim();
  if (to !== name) ops.push({ op: 'rename', kind: 'stream', from: name, to });
  return ops;
}

/** A unit's open inlet, which a feed dropped on it is joined to. */
export interface Inlet {
  unit: string;
  port: SheetPort;
}

/** The unit's inlet `port` (as drawn) if it's open: no stream on it. */
export function openInlet(sheet: LoadedSheet, unit: string, port: string): Inlet | null {
  const u = sheet.units.find((x) => x.name === unit);
  const p = u?.ports.find((q) => q.name === port && q.dir === 'in' && !q.stream);
  return u && p ? { unit: u.name, port: p } : null;
}

/**
 * Where a feed's tag puts its end (its port's cell) to reach an inlet: three
 * cells out from it on its side, so that the tag clears the unit and its
 * line has a run to the port.
 */
export function feedEnd(dr: Drawing, inlet: Inlet): Cell | null {
  const n = dr.nodes.find((x) => x.id === nodeId('unit', inlet.unit));
  const e = n && endOf(n, inlet.port.name);
  if (!e) return null;
  const out = { left: [-3, 0], right: [3, 0], top: [0, -3], bottom: [0, 3] }[e.side];
  return { x: e.x + (out[0] as number), y: e.y + (out[1] as number) };
}

/**
 * Where a feed put from the keyboard goes: to the selected unit's first open
 * inlet, or left of everything drawn at its top, or at the origin's corner
 * of an empty drawing.
 */
export function feedKeyPlace(
  sheet: LoadedSheet,
  dr: Drawing,
  selected: string | undefined,
): { at: Cell; inlet: Inlet | null } {
  const u = sheet.units.find((x) => nodeId('unit', x.name) === selected);
  const p = u?.ports.find((q) => q.dir === 'in' && !q.stream);
  const inlet = u && p ? { unit: u.name, port: p } : null;
  const end = inlet && feedEnd(dr, inlet);
  if (end) return { at: end, inlet };
  if (!dr.nodes.length) return { at: { x: 4, y: 4 }, inlet: null };
  const x = Math.min(...dr.nodes.map((n) => n.x));
  const y = Math.min(...dr.nodes.map((n) => n.y));
  return { at: { x: x - 4, y: y + 1 }, inlet: null };
}

/** A name for the next feed: feed1, feed2, … */
export const nextFeedName = (sheet: LoadedSheet): string => freshName(sheet, 'feed');

/**
 * The edit: the feed's table, every block's place too when the file's layout
 * doesn't place them all (D6, as an insert writes them), its end's place,
 * and the inlet joined to it.
 */
export function feedOps(
  e: FeedEntry,
  names: readonly string[],
  dr: Drawing,
  at: Cell,
  inlet: Inlet | null,
  whole: boolean,
): Operation[] {
  const name = e.name.trim();
  const ops: Operation[] = [{ op: 'add', table: ['feed', name], values: feedValues(e, names) }];
  ops.push(...moveOps(dr, new Map(), whole), { op: 'move', stream: name, at: [at.x, at.y] });
  if (inlet) ops.push(connectOp(inlet.unit, inlet.port, name));
  return ops;
}
