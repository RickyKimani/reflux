// A reaction as the Reactions section shows it (the owner's notes, approved
// on 2026-12-21): its equation's terms, read and written as reflux reads
// them (kinetics/equation.v), typeset; what it's used as, from the reactors
// that run it; a conversion reactor's steps. A reaction's type is the
// application's, never the file's: the file keeps the chemistry, and each
// reactor says how it uses it.

import {
  isUnknown,
  reactionsOf,
  tableAt,
  text,
  type Compound,
  type Operation,
  type Table,
  type Unknown,
  type Value,
} from './basis';

/** A term of an equation: its coefficient as written ('1' when none), its species, its side. */
export interface Term {
  coefficient: string;
  species: string;
  right: boolean;
}

/** Splits at a separator outside double quotes (the caller has every quote closed). */
function cut(s: string, sep: string): string[] {
  const out: string[] = [];
  let quoted = false;
  let from = 0;
  for (const [i, ch] of s.split('').entries()) {
    if (ch === '"') quoted = !quoted;
    else if (!quoted && ch === sep) {
      out.push(s.slice(from, i));
      from = i + 1;
    }
  }
  out.push(s.slice(from));
  return out;
}

const coefficient = /^\d+(?:\.\d+)?(?:\/\d+)?/;
/** A name in quotes, the quotes taken off. */
const unquoted = (s: string) => /^"(.*)"$/s.exec(s)?.[1] ?? s;

/**
 * An equation's terms, `CH4 + H2O = CO + 3 H2`, or null where it isn't one
 * `=` between two sides of terms. A coefficient may touch its species (3H2)
 * where the whole isn't a species' name (`known`: 1-butene).
 */
export function parseEquation(equation: string, known: (species: string) => boolean = () => false): Term[] | null {
  if (equation.split('"').length % 2 === 0) return null;
  const sides = cut(equation, '=');
  if (sides.length !== 2) return null;
  const terms: Term[] = [];
  for (const [i, side] of sides.entries()) {
    for (const raw of cut(side, '+')) {
      const t = raw.trim();
      if (t === '') return null;
      // A coefficient, then the species: unless the whole is a species' name,
      // or nothing follows the number (a name that is one, refused by reflux).
      const m = coefficient.exec(t);
      const rest = t.slice(m?.[0].length).trim();
      terms.push(
        m && rest !== '' && !known(unquoted(t))
          ? { coefficient: m[0], species: unquoted(rest), right: i === 1 }
          : { coefficient: '1', species: unquoted(t), right: i === 1 },
      );
    }
  }
  return terms;
}

/** A species as an equation writes it: in quotes where its name has a + or an =. */
const written = (species: string) => (/[+="]/.test(species) ? `"${species.replace(/"/g, '')}"` : species);

/** Terms written back as an equation reflux reads: a coefficient of 1 left out. */
export function writeEquation(terms: readonly Term[]): string {
  const side = (right: boolean) =>
    terms
      .filter((t) => t.right === right)
      .map((t) => (t.coefficient === '1' ? written(t.species) : `${t.coefficient} ${written(t.species)}`))
      .join(' + ');
  return `${side(false)} = ${side(true)}`;
}

/** The file's compound a species names: by its name in the file, its own name, formula, CAS number or alias. */
export function compoundOf(species: string, compounds: readonly (Compound | Unknown)[]): Compound | null {
  const s = species.trim().toLowerCase();
  for (const c of compounds) {
    if (isUnknown(c)) continue;
    const names = [c.as ?? c.name, c.name, c.formula, c.cas, ...(c.aliases ?? [])];
    if (names.some((n) => n.toLowerCase() === s)) return c;
  }
  return null;
}

/** Whether two species are one: by name, any case, or as the same compound. */
export function sameSpecies(a: string, b: string, compounds: readonly (Compound | Unknown)[]): boolean {
  if (a.toLowerCase() === b.toLowerCase()) return true;
  const c = compoundOf(a, compounds);
  return c !== null && compoundOf(b, compounds) === c;
}

/** A formula of elements and counts, (and brackets), as reflux's data writes them. */
const formulaLike = /^(?:[A-Z][a-z]?\d*|[()[\]]\d*)+$/;

const latexText = (s: string) => `\\text{${s.replace(/[\\^~]/g, ' ').replace(/[{}$&#%_]/g, (c) => `\\${c}`)}}`;

/** A species typeset: its compound's formula with subscripts, else its name as text. */
export function speciesLatex(species: string, compounds: readonly (Compound | Unknown)[]): string {
  const f = compoundOf(species, compounds)?.formula ?? species;
  if (!formulaLike.test(f)) return latexText(species);
  return f.replace(/([A-Za-z()[\]]+)(\d*)/g, (_, atoms: string, n: string) =>
    n ? `\\mathrm{${atoms}}_{${n}}` : `\\mathrm{${atoms}}`,
  );
}

const coefficientLatex = (c: string) => {
  if (c === '1') return '';
  const f = /^(\d+)\/(\d+)$/.exec(c);
  return f ? `\\tfrac{${f[1]}}{${f[2]}}\\,` : `${c}\\,`;
};

/** An equation typeset: ⇌ for a reaction that runs both ways, → for one that doesn't. */
export function equationLatex(
  terms: readonly Term[],
  compounds: readonly (Compound | Unknown)[],
  reversible: boolean,
): string {
  const side = (right: boolean) =>
    terms
      .filter((t) => t.right === right)
      .map((t) => coefficientLatex(t.coefficient) + speciesLatex(t.species, compounds))
      .join(' + ');
  return `${side(false)} ${reversible ? '\\rightleftharpoons' : '\\longrightarrow'} ${side(true)}`;
}

const subscripts = '₀₁₂₃₄₅₆₇₈₉';

/** The same in plain Unicode, for a screen reader and the tests: CH₄ + H₂O ⇌ CO + 3 H₂. */
export function equationUnicode(
  terms: readonly Term[],
  compounds: readonly (Compound | Unknown)[],
  reversible: boolean,
): string {
  const species = (s: string) => {
    const f = compoundOf(s, compounds)?.formula ?? s;
    return formulaLike.test(f) ? f.replace(/\d/g, (d) => subscripts[Number(d)] ?? d) : s;
  };
  const side = (right: boolean) =>
    terms
      .filter((t) => t.right === right)
      .map((t) => (t.coefficient === '1' ? '' : `${t.coefficient} `) + species(t.species))
      .join(' + ');
  return `${side(false)} ${reversible ? '⇌' : '→'} ${side(true)}`;
}

// --- the edit table ------------------------------------------------------------

/** A row of the table a reaction's equation is edited in: one of the simulation's compounds. */
export interface Stoichiometry {
  /** The compound's name in the file. */
  name: string;
  formula: string;
  /** Signed: below zero a reactant, above a product, '' not in the reaction. */
  coefficient: string;
}

/** The table for an equation: each of the simulation's compounds, the equation's species matched to them. */
export function stoichiometry(
  terms: readonly Term[],
  species: readonly string[],
  compounds: readonly (Compound | Unknown)[],
): { rows: Stoichiometry[]; unmatched: Term[] } {
  const found = species.map((name) => terms.find((x) => sameSpecies(name, x.species, compounds)));
  const rows = species.map((name, i) => {
    const t = found[i];
    const coefficient = t ? (t.right ? '' : '-') + t.coefficient : '';
    return { name, formula: compoundOf(name, compounds)?.formula ?? '', coefficient };
  });
  return { rows, unmatched: terms.filter((t) => !found.includes(t)) };
}

/**
 * A coefficient as typed, signed, made a term's: a whole number, decimal or
 * fraction, as reflux reads one; null for blank or 0 (not in the reaction),
 * undefined for one reflux wouldn't read.
 */
export function signedCoefficient(typed: string): { coefficient: string; right: boolean } | null | undefined {
  const s = typed.replace(/\s/g, '').replace(/^\+/, '');
  if (/^-?0*(\.0*)?$/.test(s)) return null;
  const m = /^(-?)(\d+(?:\.\d+)?(?:\/\d+)?)$/.exec(s);
  if (!m || /\/0+$/.test(s)) return undefined;
  // Leading zeros off, one digit kept: 007 is 7, 0.5 stays.
  return { coefficient: String(m[2]).replace(/^0+(?=\d)/, ''), right: m[1] === '' };
}

/**
 * The table written back as an equation: each species as the equation
 * wrote it, else by its formula where no other compound has that formula,
 * else by its name. Null where it has no reactant or no product, or a
 * coefficient reflux wouldn't read.
 */
export function fromStoichiometry(
  rows: readonly Stoichiometry[],
  before: readonly Term[],
  compounds: readonly (Compound | Unknown)[],
): string | null {
  const terms: Term[] = [];
  for (const r of rows) {
    const c = signedCoefficient(r.coefficient);
    if (c === undefined) return null;
    if (c === null) continue;
    const was = before.find((t) => sameSpecies(r.name, t.species, compounds));
    const unique = r.formula !== '' && rows.filter((x) => x.formula === r.formula).length === 1;
    terms.push({ coefficient: c.coefficient, species: was?.species ?? (unique ? r.formula : r.name), right: c.right });
  }
  if (!terms.some((t) => !t.right) || !terms.some((t) => t.right)) return null;
  return writeEquation(terms);
}

// --- what a reaction is used as ------------------------------------------------

/** What a reaction is to the application: the file keeps no type. */
export type Kind = 'conversion' | 'equilibrium' | 'kinetic';

export const kinds: { value: Kind; label: string; note: string }[] = [
  {
    value: 'conversion',
    label: 'Conversion',
    note: 'A conversion reactor converts its base component by a given fraction.',
  },
  {
    value: 'equilibrium',
    label: 'Equilibrium',
    note: 'An equilibrium reactor takes it to equilibrium, K from the Gibbs energies.',
  },
  { value: 'kinetic', label: 'Kinetic', note: 'A PFR or CSTR runs it at its rate.' },
];

/** A reactor running a reaction, and how. */
export interface Use {
  unit: string;
  type: string;
  as: Kind;
  /** A conversion's base component and conversion. */
  key?: string;
  conversion?: string;
}

/** A conversion reactor's step: its reaction, base component and conversion, as the file has them. */
export interface Step {
  reaction: string;
  key: string;
  conversion: Value;
}

const units = (values: Table | null) =>
  Object.entries(tableAt(values ?? undefined, 'unit') ?? {}).filter(
    (e): e is [string, Table] => typeof e[1] === 'object' && e[1] !== null && !Array.isArray(e[1]),
  );

/** A conversion reactor's steps, in the file's order. */
export function stepsOf(unit: Table): Step[] {
  const list = unit.conversions;
  if (!Array.isArray(list)) return [];
  return list
    .filter((x): x is Table => typeof x === 'object' && x !== null && !Array.isArray(x))
    .map((x) => ({ reaction: text(x.reaction), key: text(x.key), conversion: x.conversion ?? null }));
}

/** Every reactor that runs a reaction: PFRs, CSTRs and equilibrium reactors by their sets, conversion reactors by their steps. */
export function usesOf(name: string, values: Table | null): Use[] {
  const { reactions } = reactionsOf(values);
  const rated = text(reactions.find((r) => r.name === name)?.table.law) !== '';
  const out: Use[] = [];
  for (const [unit, u] of units(values)) {
    const type = text(u.type);
    const list = Array.isArray(u.reactions) ? u.reactions.map(text) : null;
    if (type === 'pfr' || type === 'cstr') {
      if (list ? list.includes(name) : rated) out.push({ unit, type, as: 'kinetic' });
    } else if (type === 'equilibrium_reactor') {
      if (list ? list.includes(name) : true) out.push({ unit, type, as: 'equilibrium' });
    } else if (type === 'conversion_reactor') {
      for (const s of stepsOf(u))
        if (s.reaction === name) out.push({ unit, type, as: 'conversion', key: s.key, conversion: text(s.conversion) });
    }
  }
  return out;
}

/**
 * What a reaction is: kinetic with a rate law, else a conversion if a
 * conversion reactor runs it, else what was chosen for it, else equilibrium.
 */
export function kindOf(law: string, uses: readonly Use[], chosen?: Kind): Kind {
  if (law !== '') return 'kinetic';
  if (uses.some((u) => u.as === 'conversion')) return 'conversion';
  return chosen === 'conversion' ? 'conversion' : 'equilibrium';
}

/** Whether a reaction runs both ways: at equilibrium, or a rate with K; never a conversion. */
export function reversible(kind: Kind, K: string): boolean {
  if (kind === 'conversion') return false;
  if (kind === 'equilibrium') return true;
  return K !== 'none';
}

/** The steps with one taken out: the one at its place if it's that reaction's still, else the first that is. */
export function withoutStep(now: readonly Step[], at: number, reaction: string): Step[] {
  const i = now[at]?.reaction === reaction ? at : now.findIndex((s) => s.reaction === reaction);
  return now.filter((_, k) => k !== i);
}

/** A conversion reactor's steps written whole, one changed, added or taken out. */
export function setSteps(unit: string, steps: readonly Step[]): Operation[] {
  return [
    {
      op: 'set',
      key: ['unit', unit, 'conversions'],
      value: steps.map((s) => ({ reaction: s.reaction, key: s.key, conversion: s.conversion })),
    },
  ];
}

/** Mass action's orders, a new rate law's start: each reactant's its coefficient, under the equation's name for it. */
export function massAction(terms: readonly Term[]): Table {
  const out: Table = {};
  for (const t of terms) {
    if (t.right) continue;
    const [a, b] = t.coefficient.split('/').map(Number);
    out[t.species] = b === undefined ? (a ?? 1) : (a ?? 1) / b;
  }
  return out;
}

/** A reaction's reactants, by the names of the simulation's compounds where they match one. */
export function reactants(
  terms: readonly Term[],
  species: readonly string[],
  compounds: readonly (Compound | Unknown)[],
): string[] {
  return terms
    .filter((t) => !t.right)
    .map((t) => species.find((s) => sameSpecies(s, t.species, compounds)) ?? t.species);
}
