// The basis editors' logic (step 8, the design's "The basis"): what the
// Components, Models and Reactions documents show, from the service's
// reads (`reflux/compounds`, `reflux/model`, `reflux/values`), and the
// `reflux/edit` operations each of their changes is. Pure: the components
// draw it and send the operations, and the text stays the model (D5).

import { displayUnit, formatNumber } from './format';
import type { Units } from './units';

// --- the service's answers ---------------------------------------------------

export interface Constant {
  name: string;
  /** In SI, null where the compound's file lacks it. */
  value: number | null;
  unit: string;
  /** As the session's unit set shows it: a T or P in the set's unit. */
  shown: { value: number | null; unit: string };
  source: string;
}

export interface Coverage {
  model: string;
  has: boolean;
  source: string;
}

export interface Compound {
  cas: string;
  name: string;
  formula: string;
  aliases: string[];
  models: Coverage[];
  structure: string;
  smiles: string;
  constants: Constant[];
  file: string;
  /** For a document's own compounds: the name the file gives it. */
  as?: string;
}

/** A document's own compound the data root has no record of. */
export interface Unknown {
  as: string;
  why: string;
}

export const isUnknown = (c: Compound | Unknown): c is Unknown => !('cas' in c);

export interface PairReport {
  a: string;
  b: string;
  parameters: { name: string; text: string }[];
  source: string;
}

export interface ModelReport {
  equation: string;
  liquid: string;
  vapour: string;
  poynting: boolean;
  solutes: string[];
  pairs: PairReport[];
  notes?: string[];
  warnings?: string[];
  eos?: { mixing: string; rule: string; pairs: PairReport[] };
}

/** A `reflux/edit` operation (docs/service.md, Edits). */
export type Operation = Record<string, unknown> & { op: string };

/** A TOML value as `reflux/values` gives it. */
export type Value = string | number | boolean | null | Value[] | { [k: string]: Value };
export type Table = { [k: string]: Value };

export const tableAt = (v: Value | undefined, ...path: string[]): Table | null => {
  let x: Value | undefined = v;
  // A table's own keys only: `constructor` is no table's of the file's.
  for (const p of path) x = isTable(x) && Object.hasOwn(x, p) ? x[p] : undefined;
  return isTable(x) ? x : null;
};

const isTable = (x: Value | undefined): x is Table => typeof x === 'object' && x !== null && !Array.isArray(x);

/** A value as text: an array, a table and no value are none (null is an object to typeof). */
export const text = (v: Value | undefined): string => (v === undefined || typeof v === 'object' ? '' : String(v));

// --- Components ---------------------------------------------------------------

/**
 * The components as the file names them, from its values alone. What
 * `reflux/compounds` tells of each needs the whole database read, over a
 * second the first time, so nothing that needs only the names waits for it.
 */
export function componentNames(values: Table | null): string[] {
  const l = tableAt(values ?? undefined, 'components')?.names;
  return Array.isArray(l) ? l.filter((n): n is string => typeof n === 'string' && n !== '') : [];
}

/** The constants the table shows, in this order: its columns. */
export const constantColumns = ['molar mass', 'Tc', 'Pc', 'omega'] as const;

/**
 * A constant as shown: as the service sent it in the session's unit set
 * (`shown`; a molar mass in g/mol, the chemist's), ω to four figures. The
 * frontend converts nothing (D12).
 */
export function shownConstant(c: Constant | undefined): { text: string; unit: string } {
  if (!c) return { text: '—', unit: '' };
  return { text: formatNumber(c.shown.value, c.unit === '' ? 4 : 5), unit: displayUnit(c.shown.unit) };
}

/** A constant column's unit in a set, for its header: the set's T and P. */
export function constantUnit(name: (typeof constantColumns)[number], units: Units): string {
  return { 'molar mass': 'g/mol', Tc: displayUnit(units.temperature), Pc: displayUnit(units.pressure), omega: '' }[
    name
  ];
}

export const constant = (c: Compound, name: string): Constant | undefined => c.constants.find((x) => x.name === name);

/** The models a component editor's columns show coverage for, short. */
export const coverageColumns = ['UNIFAC', 'Dortmund', 'PC-SAFT', 'CPA'] as const;

/** The edits for the Components editor: add, move, remove (with uses, if asked). */
export const addCompound = (name: string): Operation[] => [{ op: 'compound', add: name }];
export const moveCompound = (name: string, to: number): Operation[] => [{ op: 'compound', move: name, to }];
export const removeCompound = (name: string, uses: boolean): Operation[] => [{ op: 'compound', remove: name, uses }];

/**
 * The name a compound is added by: the database's, in the file's own lower
 * case ("Carbon monoxide" as "carbon monoxide") unless it has capitals of
 * its own after the first letter ("N,N-Dimethylformamide" stays).
 */
export function fileName(name: string): string {
  return /[A-Z]/.test(name.slice(1)) ? name : name.charAt(0).toLowerCase() + name.slice(1);
}

/**
 * The database's matches not in the file already: a compound the file names
 * by any of its names or its CAS number is the file's.
 */
export function notIn(matches: Compound[], own: (Compound | Unknown)[]): Compound[] {
  const have = new Set(own.filter((c): c is Compound => !isUnknown(c)).map((c) => c.cas));
  return matches.filter((m) => !have.has(m.cas));
}

// --- Models -------------------------------------------------------------------

export type Family = 'eos' | 'activity' | 'mixing' | 'water';

export const families: { id: Family; label: string }[] = [
  { id: 'eos', label: 'Equation of state' },
  { id: 'activity', label: 'Activity coefficients' },
  { id: 'mixing', label: 'EoS/Gᴱ mixing' },
  { id: 'water', label: 'Water' },
];

export interface Choice {
  value: string;
  label: string;
  /** When it suits: a line under the select. */
  note: string;
}

export const cubics: Choice[] = [
  {
    value: 'PR',
    label: 'Peng–Robinson',
    note: 'Hydrocarbons and light gases, gas processing and refining; liquid densities 5–10% off.',
  },
  { value: 'SRK', label: 'Soave–Redlich–Kwong', note: 'As Peng–Robinson; the usual base for EoS/Gᴱ mixing and CPA.' },
  { value: 'RK', label: 'Redlich–Kwong', note: 'Gases only: no ω, so vapour pressures are poor.' },
  { value: 'vdW', label: 'van der Waals', note: 'For teaching and checks, not design.' },
];

export const equations: Choice[] = [
  ...cubics,
  {
    value: 'LKP',
    label: 'Lee–Kesler–Plöcker',
    note: 'Hydrocarbons and light gases, enthalpies especially; no TV or UV flash.',
  },
  {
    value: 'CPA',
    label: 'CPA',
    note: 'Water, alcohols and glycols with hydrocarbons: association, by Kontogeorgis et al.’s parameters.',
  },
  {
    value: 'PC-SAFT',
    label: 'PC-SAFT',
    note: 'Chains and polymers, high pressures; Gross and Sadowski’s parameters, else Esper et al.’s.',
  },
  { value: 'PSRK', label: 'PSRK', note: 'Polar mixtures at high pressure, predicted from UNIFAC groups.' },
];

export const liquids: Choice[] = [
  { value: 'NRTL', label: 'NRTL', note: 'Polar mixtures and two liquids, on ChemSep’s pairs (DECHEMA).' },
  { value: 'UNIQUAC', label: 'UNIQUAC', note: 'As NRTL, with size and shape; two parameters a pair.' },
  { value: 'Wilson', label: 'Wilson', note: 'Miscible polar mixtures: it can’t give two liquids.' },
  { value: 'UNIFAC', label: 'UNIFAC', note: 'Predicted from groups where no pair is measured; vapour–liquid.' },
  { value: 'UNIFAC-LLE', label: 'UNIFAC (LLE)', note: 'Groups fitted to liquid–liquid data.' },
  {
    value: 'UNIFAC-Dortmund',
    label: 'UNIFAC (Dortmund)',
    note: 'Groups with T-dependent energies; better excess enthalpies.',
  },
];

export const mixings: Choice[] = [
  {
    value: 'MHV2',
    label: 'MHV2',
    note: 'Michelsen’s second order: the activity model’s Gᴱ at low pressure, carried to high.',
  },
  { value: 'MHV1', label: 'MHV1', note: 'Michelsen’s first order: simpler, a little less exact.' },
  { value: 'HV', label: 'Huron–Vidal', note: 'Gᴱ at infinite pressure: parameters fitted for it.' },
  { value: 'WS', label: 'Wong–Sandler', note: 'A correct second virial coefficient; its own kᵢⱼ.' },
];

export const waters: Choice[] = [
  { value: 'IAPWS-95', label: 'IAPWS-95', note: 'Water and steam to its uncertainty: the reference.' },
  { value: 'IF97', label: 'IAPWS-IF97', note: 'The industrial formulation: faster, within 0.1% of IAPWS-95 mostly.' },
];

export const alphas: Choice[] = [
  { value: 'equation', label: 'The equation’s own', note: 'Soave’s form, from ω.' },
  {
    value: 'mathias_copeman',
    label: 'Mathias–Copeman',
    note: 'Fitted to each compound’s vapour pressure: polar compounds; where a compound lacks constants, Soave’s, noted.',
  },
];

export const vapours: Choice[] = [
  { value: 'ideal gas', label: 'Ideal gas', note: 'Low pressures, a few bar.' },
  ...cubics.map((c) => ({ ...c, note: 'Moderate pressures.' })),
];

/**
 * The least file format a model's choice needs (the loader's own refusals:
 * flowsheet/file.v, eos_model.v): an activity model 4, IAPWS-95 4, IF97 5,
 * LKP, CPA, PC-SAFT, PSRK and an EoS/Gᴱ rule 8; a cubic any.
 */
export function formatNeeded(name: string | undefined, value: Value): number {
  const v = text(value);
  if (name === 'liquid' && v !== '') return 4;
  if (name === 'mixing' && v !== '') return 8;
  if (name === 'equation')
    return ({ 'IAPWS-95': 4, IF97: 5, LKP: 8, CPA: 8, 'PC-SAFT': 8, PSRK: 8 } as Record<string, number>)[v] ?? 1;
  return 1;
}

/**
 * Raises the file's `format` first where the edits need a newer one: a
 * higher format only allows new keys and tables (each branch on it in the
 * loader refuses or reads something newer), and the service refuses any
 * edit that would leave the file not loading.
 */
export function withFormat(ops: Operation[], format: number): Operation[] {
  // An operation that sets no value needs format 1: formatNeeded of no value is 1.
  const need = Math.max(1, ...ops.map((o) => formatNeeded((o.key as string[] | undefined)?.at(-1), o.value as Value)));
  return need > format ? [{ op: 'set', key: ['format'], value: need }, ...ops] : ops;
}

/**
 * The key a compound's order goes under in a reaction's `orders`: the one
 * already there (its name, formula or CAS number), else its formula if the
 * equation is written in formulas (as `CH4 + H2O = …`), else its name.
 */
export function orderKey(name: string, compounds: (Compound | Unknown)[], orders: Table, equation: string): string {
  const c = compounds.find((x) => (isUnknown(x) ? x.as : (x.as ?? x.name)) === name);
  // A name the list hasn't, or one not in the data, goes under itself.
  if (!c || isUnknown(c)) return name;
  const there = [name, c.formula, c.cas].find((k) => Object.hasOwn(orders, k));
  if (there) return there;
  if (c.formula && new RegExp(`(^|[\\s=+])(\\d+\\s*)?${c.formula.replace(/[()[\]]/g, '\\$&')}(?=\\s|$)`).test(equation))
    return c.formula;
  return name;
}

/** Whether a refusal is a bank without some of the compounds' pairs. */
export const missingPairs = (why: string): boolean => /doesn't list .+ with /.test(why);

/** The family a model table is in. */
export function familyOf(m: Table | null): Family {
  if (!m) return 'eos';
  const eq = text(m.equation);
  if (eq === 'IAPWS-95' || eq === 'IF97') return 'water';
  if (text(m.mixing) !== '') return 'mixing';
  if (text(m.liquid) !== '' && eq === '') return 'activity';
  return 'eos';
}

/**
 * The edits that move a model to another family: its keys set, each
 * other's taken out by the service's prune (never a key set here). `model`
 * is the model's key, ["model"] or ["model", "NAME"].
 */
export function familyEdits(key: string[], m: Table | null, to: Family): Operation[] {
  const k = (name: string) => [...key, name];
  const eq = text(m?.equation);
  const liquid = text(m?.liquid) || 'NRTL';
  switch (to) {
    case 'eos':
      return [
        { op: 'set', key: k('liquid'), value: null },
        { op: 'set', key: k('mixing'), value: null },
        { op: 'set', key: k('equation'), value: equations.some((e) => e.value === eq) ? eq : 'PR', prune: true },
      ];
    case 'activity':
      return [
        { op: 'set', key: k('equation'), value: null },
        { op: 'set', key: k('mixing'), value: null },
        { op: 'set', key: k('liquid'), value: liquid, prune: true },
      ];
    case 'mixing':
      return [
        { op: 'set', key: k('equation'), value: cubics.some((c) => c.value === eq) ? eq : 'SRK' },
        { op: 'set', key: k('liquid'), value: liquid },
        { op: 'set', key: k('mixing'), value: text(m?.mixing) || 'MHV2', prune: true },
      ];
    case 'water':
      return [
        { op: 'set', key: k('liquid'), value: null },
        { op: 'set', key: k('mixing'), value: null },
        { op: 'set', key: k('equation'), value: 'IAPWS-95', prune: true },
      ];
  }
}

/** One key of a model set, the keys the file would then refuse taken out. */
export const setModelKey = (key: string[], name: string, value: Value): Operation[] => [
  { op: 'set', key: [...key, name], value, prune: true },
];

/** Which list a model's pairs are set in, by hand (the `pair` operation). */
export function pairList(f: Family, m: Table | null): 'kij' | 'pairs' | 'eos_pairs' | null {
  const eq = text(m?.equation);
  if (f === 'water') return null;
  if (f === 'activity') return text(m?.liquid).startsWith('UNIFAC') ? null : 'pairs';
  if (f === 'mixing') return eq === 'PSRK' || text(m?.liquid).startsWith('UNIFAC') ? null : 'pairs';
  if (eq === 'PSRK') return null;
  if (['LKP', 'CPA', 'PC-SAFT'].includes(eq)) return 'eos_pairs';
  return 'kij';
}

/** The parameters a pair set by hand has, by list and model. */
export function pairKeys(list: 'kij' | 'pairs' | 'eos_pairs', m: Table | null): string[] {
  if (list === 'kij') return ['k'];
  if (list === 'eos_pairs') return text(m?.equation) === 'LKP' ? ['k'] : ['k', 'epsilon', 'beta'];
  const liquid = text(m?.liquid);
  if (liquid === 'Wilson') return ['lambda_ab', 'lambda_ba'];
  if (liquid === 'UNIQUAC') return ['tau_ab', 'tau_ba'];
  return ['tau_ab', 'tau_ba', 'alpha'];
}

export interface Cell {
  /** What the cell shows: kᵢⱼ's number, or the first parameter's text. */
  text: string;
  /** Every parameter, for the hover and the form. */
  parameters: { name: string; text: string }[];
  source: string;
  /** Set in the file (by hand), not a bank's. */
  own: boolean;
}

/**
 * The pairs as a matrix in the file's order: [i][j] is i's parameters with j.
 * kᵢⱼ is symmetric, so both cells are the pair's; an activity model's pair
 * is directional, a's with b, its row a's; the other way round shows b's
 * τ with a (tau_ba), so each cell reads "this row with that column".
 */
export function pairMatrix(names: string[], pairs: PairReport[]): (Cell | null)[][] {
  const m: (Cell | null)[][] = names.map(() => names.map(() => null));
  for (const p of pairs) {
    const i = names.indexOf(p.a);
    const j = names.indexOf(p.b);
    const row = m[i];
    const col = m[j];
    if (!row || !col || i === j) continue;
    const own = p.source === 'the file';
    const kij = p.parameters.find((x) => x.name === 'kij' || x.name === 'k');
    if (kij) {
      const cell = { text: kij.text, parameters: p.parameters, source: p.source, own };
      row[j] = cell;
      col[i] = cell;
      continue;
    }
    const ab = p.parameters.find((x) => x.name.endsWith('_ab'));
    const ba = p.parameters.find((x) => x.name.endsWith('_ba'));
    row[j] = { text: ab?.text ?? '', parameters: p.parameters, source: p.source, own };
    col[i] = { text: ba?.text ?? '', parameters: p.parameters, source: p.source, own };
  }
  return m;
}

/** A pair set by hand: `values` null takes it out, the bank's then used. */
export function setPair(
  list: 'kij' | 'pairs' | 'eos_pairs',
  model: string | null,
  a: string,
  b: string,
  values: Record<string, string | number> | null,
): Operation[] {
  return [{ op: 'pair', list, ...(model ? { model } : {}), a, b, values }];
}

// --- Reactions ----------------------------------------------------------------

export const laws: Choice[] = [
  { value: '', label: 'No rate', note: 'For an equilibrium reactor, or a conversion given by the reactor.' },
  { value: 'power_law', label: 'Power law', note: 'k·Π aᵢ^αᵢ, reversible by K or not.' },
  { value: 'lhhw', label: 'LHHW', note: 'Over a site’s adsorption term, raised to its power.' },
  { value: 'eley_rideal', label: 'Eley–Rideal', note: 'An adsorbed species with one from the gas.' },
  { value: 'expression', label: 'Expression', note: 'The rate typed whole, in reflux’s expression language.' },
];

export const bases: Choice[] = [
  { value: 'partial_pressure', label: 'Partial pressures', note: '' },
  { value: 'fugacity', label: 'Fugacities', note: '' },
  { value: 'concentration', label: 'Concentrations', note: '' },
  { value: 'mole_fraction', label: 'Mole fractions', note: '' },
];

export const pers: Choice[] = [
  { value: 'catalyst_mass', label: 'Catalyst mass', note: 'mol/(kg·s)' },
  { value: 'volume', label: 'Volume', note: 'mol/(m³·s)' },
];

export const drivings: Choice[] = [
  { value: 'approach', label: 'Approach', note: 'k·Π aᵢ^αᵢ·(1 − Q/K)' },
  { value: 'difference', label: 'Difference', note: 'k·(Π aᵢ^αᵢ − Π aᵢ^(αᵢ+νᵢ)/K)' },
];

export interface Reaction {
  name: string;
  table: Table;
}

const named = (t: Table | null): { name: string; table: Table }[] =>
  t
    ? Object.entries(t)
        .filter((e): e is [string, Table] => !!e[1] && typeof e[1] === 'object' && !Array.isArray(e[1]))
        .map(([name, table]) => ({ name, table }))
    : [];

/** The file's reactions, sites and definitions, in the file's order. */
export function reactionsOf(values: Table | null): {
  reactions: Reaction[];
  sites: Reaction[];
  definitions: [string, string][];
} {
  const defs = tableAt(values ?? undefined, 'definitions');
  return {
    reactions: named(tableAt(values ?? undefined, 'reaction')),
    sites: named(tableAt(values ?? undefined, 'site')),
    definitions: defs ? Object.entries(defs).map(([k, v]) => [k, text(v)]) : [],
  };
}

/** The reactor types that take `reactions`, and which reactions by default. */
const setReactors: Record<string, 'rated' | 'all'> = { pfr: 'rated', cstr: 'rated', equilibrium_reactor: 'all' };

export interface ReactorSet {
  unit: string;
  type: string;
  /** Whether the file names its reactions, or it runs its default. */
  explicit: boolean;
  runs: Set<string>;
  /** The reactions it may run. */
  may: Set<string>;
}

/** Each reactor that takes a set, and the reactions it runs. */
export function reactorSets(values: Table | null): ReactorSet[] {
  const { reactions } = reactionsOf(values);
  const out: ReactorSet[] = [];
  for (const u of named(tableAt(values ?? undefined, 'unit'))) {
    const kind = setReactors[text(u.table.type)];
    if (!kind) continue;
    const may = new Set(reactions.filter((r) => kind === 'all' || text(r.table.law) !== '').map((r) => r.name));
    const list = u.table.reactions;
    const explicit = Array.isArray(list);
    out.push({
      unit: u.name,
      type: text(u.table.type),
      explicit,
      runs: explicit ? new Set(list.map(text)) : new Set(may),
      may,
    });
  }
  return out;
}

/** A reaction put in or out of a reactor's set: its list written whole, in the file's order. */
export function toggleReaction(s: ReactorSet, reaction: string, order: string[]): Operation[] {
  const runs = new Set(s.runs);
  if (runs.has(reaction)) runs.delete(reaction);
  else runs.add(reaction);
  return [{ op: 'set', key: ['unit', s.unit, 'reactions'], value: order.filter((r) => runs.has(r)) }];
}

/** A reaction's key set: a value, or null to take it out; the keys its law no longer has pruned. */
export const setReactionKey = (name: string, key: string, value: Value): Operation[] => [
  { op: 'set', key: ['reaction', name, key], value, prune: true },
];

/**
 * A rate written out whole: the law's own names (k2, DEN, K_CO, …), which
 * an expression's context doesn't have, each replaced by its text in
 * brackets, until only the file's definitions and the context's names
 * (T, p[…], Keq[…], R) are left. `uses` are the rates report's.
 */
export function writtenOut(plain: string, uses: { label: string; plain: string }[], definitions: Set<string>): string {
  const own = uses.filter((u) => !definitions.has(u.label) && /^[A-Za-z_]\w*$/.test(u.label));
  let s = plain;
  for (let pass = 0; pass < 8; pass++) {
    let changed = false;
    for (const u of own) {
      const next = s.replace(new RegExp(`(?<![\\w.\\[])${u.label}(?![\\w\\[(])`, 'g'), () => `(${u.plain})`);
      if (next !== s) {
        s = next;
        changed = true;
      }
    }
    if (!changed) break;
  }
  return s;
}

/**
 * A reaction moved to another law, every key it then needs in the same
 * edit, the keys it no longer has pruned. An expression starts from the
 * rate as reflux reads it now (`plain`, the rates report's); a law with a
 * k starts from k = 1 in the rate's own unit, so orders of 0, and K from
 * the Gibbs energies, where the reaction has none; LHHW takes the file's
 * first site. What else a law needs, the service's refusal says.
 */
/** An exponent as a unit writes it: none for 1, a decimal otherwise. */
const power = (n: number) => (n === 1 ? '' : `^${+n.toFixed(6)}`);

/**
 * A rate constant's unit, k = r / Π aᵢ^αᵢ: the rate per catalyst mass or
 * volume over the activities' unit (Pa for partial pressures and
 * fugacities, mol/m³ for concentrations, none for mole fractions) to the
 * orders' sum.
 */
export function kUnit(per: string, basis: string, orders: Table): string {
  const n = Object.values(orders).reduce<number>((a, x) => a + (typeof x === 'number' ? x : 0), 0);
  const of = per === 'volume' ? 'm^3' : 'kg';
  if (n === 0 || basis === 'mole_fraction') return `mol/(${of}*s)`;
  if (basis === 'concentration') {
    // mol/(of·s) / (mol/m³)ⁿ = mol^(1−n)·m^(3n) / (of·s)
    const m3 = per === 'volume' ? 3 * n - 3 : 3 * n;
    const top = [1 - n > 0 ? `mol${power(1 - n)}` : '', m3 > 0 ? `m${power(m3)}` : ''].filter((x) => x).join('*');
    const bottom = [
      1 - n < 0 ? `mol${power(n - 1)}` : '',
      m3 < 0 ? `m${power(-m3)}` : '',
      per === 'volume' ? '' : 'kg',
      's',
    ]
      .filter((x) => x)
      .join('*');
    return `${top || '1'}/${bottom.includes('*') ? `(${bottom})` : bottom}`;
  }
  return `mol/(${of}*s*Pa${power(n)})`;
}

/**
 * A reaction's basis or per changed (null for the default), with k's unit
 * rewritten in the same edit where its dimension changes, for the file to
 * load: no factor turns one basis's k into another's (a concentration's
 * needs T, a volume's the bed's density), so the number is kept and
 * `rewritten` says it needs fitting again. k as A and Ea has A's rewritten;
 * k that isn't a number and a unit is left for the user.
 */
export function basisEdits(
  name: string,
  reaction: Table,
  key: 'basis' | 'per',
  value: string | null,
): { ops: Operation[]; rewritten: boolean } {
  const ops: Operation[] = [{ op: 'set', key: ['reaction', name, key], value, prune: true }];
  const was = { basis: text(reaction.basis), per: text(reaction.per) };
  const now = { ...was, [key]: value ?? '' };
  const orders = tableAt(reaction, 'orders') ?? {};
  // Partial pressures (the default) and fugacities are both in Pa.
  const before = kUnit(was.per, was.basis, orders);
  const after = kUnit(now.per, now.basis, orders);
  if (before === after || text(reaction.law) === '' || text(reaction.law) === 'expression')
    return { ops, rewritten: false };
  const kTable = tableAt(reaction, 'k');
  const at = kTable ? ['reaction', name, 'k', 'A'] : ['reaction', name, 'k'];
  const m = /^\s*([-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?)\s+\S/.exec(text(kTable ? kTable.A : reaction.k));
  if (!m) return { ops, rewritten: false };
  return { ops: [...ops, { op: 'set', key: at, value: `${m[1]} ${after}` }], rewritten: true };
}

export function lawEdits(name: string, reaction: Table, to: string, plain: string, sites: string[]): Operation[] {
  const at = (key: string) => ['reaction', name, key];
  if (to === '') return [{ op: 'set', key: at('law'), value: null, prune: true }];
  if (to === 'expression') {
    return [
      { op: 'set', key: at('rate'), value: plain || '0 mol/(kg*s)' },
      { op: 'set', key: at('law'), value: to, prune: true },
    ];
  }
  const ops: Operation[] = [];
  if (reaction.k === undefined)
    ops.push({
      op: 'set',
      key: at('k'),
      value: `1 ${kUnit(text(reaction.per), text(reaction.basis), tableAt(reaction, 'orders') ?? {})}`,
    });
  if (reaction.K === undefined) ops.push({ op: 'set', key: at('K'), value: 'gibbs' });
  if (to === 'lhhw' && reaction.site === undefined && sites[0] !== undefined)
    ops.push({ op: 'set', key: at('site'), value: sites[0] });
  return [...ops, { op: 'set', key: at('law'), value: to, prune: true }];
}

/**
 * A new reaction: a name not yet used, and its equation; one given orders
 * rated by a power law of them, k and K from the Gibbs energies, all in the
 * one table it adds
 * (each operation is placed on the text as it was, so a `set` after it
 * wouldn't find the table).
 */
export function newReaction(existing: string[], equation: string, orders?: Table): Operation[] {
  let n = existing.length + 1;
  while (existing.includes(`r${n}`)) n++;
  const values: Table = orders
    ? { equation, law: 'power_law', k: `1 ${kUnit('', '', orders)}`, K: 'gibbs', orders }
    : { equation };
  return [{ op: 'add', table: ['reaction', `r${n}`], values }];
}
