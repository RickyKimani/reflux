// The forms for specifications, studies and optimisations (M15 steps 5 to 7),
// and reconciliations, controllers and dynamic runs (M13 step 17): what each
// has in the file, as its fields show it; what's still to give; and
// the edits that make the file say what the form does. The text is the model
// (M14's D5), but one of these is only ever whole in it (D10): one still being
// filled in is a draft here, and goes in once nothing it needs is missing.
// The service says what may vary and what an expression is worth (D11);
// test/planform.test.ts holds the keys, the equations and the inputs' words to
// it by the fixtures service/forms_test.v writes.
import type { Operation, Table, Value } from './basis';
import { tableAt, text } from './basis';
import { readSpec } from './columnform';
import { displayUnit } from './format';
import { forms, isNumeric, pathOf, shownQuantity, typedQuantity, unitsFor, valueAt, type Measure } from './unitform';
import type { Choices, Quantity, Units } from './units';

export type PlanKind = 'spec' | 'study' | 'optimize' | 'reconcile' | 'controller' | 'dynamic';
/** The ones that run, each in a document of its own; the others have a form on the diagram. */
export type RunPlan = Exclude<PlanKind, 'spec' | 'controller'>;
export const runs = <K extends string>(k: K): k is Exclude<K, 'spec' | 'controller'> =>
  k !== 'spec' && k !== 'controller';

/** Each kind in words: its head, its first name, and the table of the file it's in. */
export const planWords: Record<PlanKind, { one: string; lower: string; many: string; first: string }> = {
  spec: { one: 'Specification', lower: 'a specification', many: 'Specifications', first: 'spec1' },
  study: { one: 'Study', lower: 'a study', many: 'Studies', first: 'study1' },
  optimize: { one: 'Optimisation', lower: 'an optimisation', many: 'Optimisations', first: 'optimisation1' },
  reconcile: { one: 'Reconciliation', lower: 'a reconciliation', many: 'Reconciliations', first: 'reconcile1' },
  controller: { one: 'Controller', lower: 'a controller', many: 'Controllers', first: 'controller1' },
  dynamic: { one: 'Dynamic run', lower: 'a dynamic run', many: 'Dynamic runs', first: 'run1' },
};

// --- What the service says may vary (reflux/inputs) ---

export interface Input {
  key: string;
  /** The key within its feed or unit: `outlet_P`, `mole_fractions.methane`. */
  path: string;
  /** As the file writes it: `5 bar`. */
  text: string;
  /** In SI. */
  value: number;
  unit: string;
  /** The unit sets' quantity it is, or '' for one they don't name (a volume, a ratio). */
  quantity: string;
  shown: { value: number | null; unit: string };
  /** Why it can't be varied; '' where it can. */
  why: string;
  /** The specification that varies it, if that's why. */
  spec: string;
  /** What the last solve found it to be, if a specification varies it. */
  found: { value: number | null; unit: string } | null;
  /** Why a run through time can't change it, nor a controller move it; '' where they can. */
  still: string;
  /** The controller that moves it, or ''. */
  controller: string;
}

/** A feed's or a unit's inputs, or a controller's set point. */
export interface Inputs {
  name: string;
  type: string;
  inputs: Input[];
}

/** reflux/inputs' answer as one list, feeds first, controllers last; none before the file has loaded. */
export function inputGroups(a: {
  feeds: { name: string; inputs: Input[] }[] | null;
  units: Inputs[] | null;
  controllers?: { name: string; inputs: Input[] }[];
}): Inputs[] {
  const of = (type: string) => (g: { name: string; inputs: Input[] }) => ({ ...g, type });
  return [...(a.feeds ?? []).map(of('feed')), ...(a.units ?? []), ...(a.controllers ?? []).map(of('controller'))];
}

/** What an input is chosen for: to be varied by a study's like, moved by a controller, or changed in a run. */
export type InputUse = 'vary' | 'move' | 'change';

/** The groups an input may be chosen from: a controller's set point is a run's to change alone. */
export const groupsFor = (groups: readonly Inputs[], use: InputUse): Inputs[] =>
  groups.filter((g) => use === 'change' || g.type !== 'controller');

/** Why an input can't be chosen for it; '' where it can. `own` is the controller choosing. */
export function whyNot(i: Input, use: InputUse, own?: string): string {
  if (use === 'vary') return i.why;
  if (i.still) return i.still;
  if (!i.controller || i.controller === own) return '';
  return use === 'move'
    ? `controller ${i.controller} moves it already`
    : `controller ${i.controller} moves it: change its set point`;
}

/** An input by its key, with whose it is. */
export function inputAt(groups: readonly Inputs[], key: string): { of: Inputs; input: Input } | null {
  for (const of of groups) for (const input of of.inputs) if (input.key === key) return { of, input };
  return null;
}

const feedWords: Record<string, string> = {
  T: 'Temperature',
  P: 'Pressure',
  H: 'Molar enthalpy',
  vapour_fraction: 'Vapour fraction',
  flow: 'Flow',
};
const sharesOf: Record<string, string> = {
  mole_fractions: 'Mole fraction',
  mass_fractions: 'Mass fraction',
  molar_flows: 'Molar flow',
  mass_flows: 'Mass flow',
};
const columnSpecs: Record<string, string> = {
  reflux_ratio: 'Reflux ratio',
  boilup_ratio: 'Boil-up ratio',
  'condenser.duty': 'Condenser duty',
  'reboiler.duty': 'Reboiler duty',
};
const capital = (s: string): string => s.charAt(0).toUpperCase() + s.slice(1).replace(/_/g, ' ');

/**
 * A number of a feed or a unit in words, as its own form has them: Outlet
 * pressure, Mole fraction of methane. The unit's table gives a column's
 * specifications, whose words are in their equations.
 */
export function inputWords(type: string, path: string, table: Table | null = null): string {
  const [top, last, more] = pathOf(path);
  const at = String(top);
  if (type === 'feed') {
    const share = sharesOf[at];
    return share ? `${share} of ${last}` : (feedWords[at] ?? capital(path));
  }
  // A shortcut column's form says `of it`, under each key.
  if (at === 'recoveries') return `${last === 0 ? 'Light' : 'Heavy'} key to the distillate`;
  for (const s of forms[type] ?? [])
    for (const f of s.fields) {
      const own = f.kind === 'oneof' ? f.options.find((o) => o.key === path) : f;
      if (own && 'key' in own && own.key === path) return own.label;
    }
  if (at === 'fractions') return typeof last === 'number' ? `Split fraction ${last + 1}` : `Fraction of ${last}`;
  if (at === 'start') return `Starting fraction of ${more}`;
  if (at === 'flows') return `Flow to ${last}`;
  if (at === 'yields') return `Yield of ${last}`;
  if (at === 'parameters') return String(last);
  if (at === 'conversions') return `Conversion of step ${Number(last) + 1}`;
  if (at === 'specs') {
    const s = readSpec(text(valueAt(table ?? undefined, [at, last ?? 0])));
    const product = capital(s.product);
    if (s.kind === 'flow') return `${product} flow`;
    if (s.kind === 'fraction') return `${product} fraction of ${s.component}`;
    if (s.kind === 'recovery') return `${product} recovery of ${s.component}`;
    if (s.kind === 'stage_T') return `Temperature of stage ${s.stage}`;
    const known = columnSpecs[s.kind];
    if (known) return known;
    const left = s.value.replace(/=.*/, '').trim();
    return left ? `Specification ${left}` : `Specification ${Number(last) + 1}`;
  }
  if (typeof last === 'number') {
    const one = { draws: 'Side draw', heaters: 'Side heater', efficiencies: 'Tray group' }[at] ?? capital(at);
    return `${one} ${last + 1}${more === undefined ? '' : `’s ${capital(String(more)).toLowerCase()}`}`;
  }
  return capital(String(last ?? at));
}

/** A label inside a sentence; one with no small letter (UA) keeps its capitals. */
const inside = (s: string): string => (/^[A-Z][a-z]/.test(s) ? s.charAt(0).toLowerCase() + s.slice(1) : s);

/** A unit's own table, for its inputs' words. */
export const tableOfUnit = (values: Table | null, name: string): Table | null =>
  tableAt(values ?? undefined, 'unit', name);

/** An input as a form's button names it: `valve: outlet pressure`; its key where the file has none such. */
export function inputName(groups: readonly Inputs[], key: string, values: Table | null = null): string {
  const f = inputAt(groups, key);
  if (!f) return key;
  return `${f.of.name}: ${inside(inputWords(f.of.type, f.input.path, tableOfUnit(values, f.of.name)))}`;
}

/** The unit an input's number is in as the file writes it. */
export const unitOf = (i: Input): string => shownQuantity(i.text).unit;

/** The measures of what the unit sets don't name, by their SI units. */
const bySi: Record<string, Measure> = {
  m: 'length',
  'm^3': 'volume',
  'kg/m^3': 'density',
  K: 'temperature',
  Pa: 'pressure',
  'mol/s': 'molar_flow',
  W: 'power',
  'kg*m^2/(s^3*K)': 'conductance',
};

/** Whether what's typed finds an input: each of its words somewhere in the input's, `feed: pres` or `pres feed`. */
export function finds(typed: string, words: string): boolean {
  const all = words.toLowerCase();
  return typed
    .toLowerCase()
    .split(/[\s:]/)
    .every((w) => all.includes(w));
}

/** The units an input may be typed in: as the file writes it, then the session's. None for a plain number. */
export function inputUnits(i: Input | null, set: Units, choices: Choices): string[] {
  if (!i) return [];
  const of = i.quantity.replace(/_difference$/, '') as Quantity;
  const own = unitOf(i);
  // A fraction is none of a set's.
  if (set[of]) return offered([set[of], ...(choices[of] ?? [])], own);
  const m = bySi[i.unit];
  // A column's specification is an equation, which takes no unit with an offset.
  return offered(m ? unitsFor(m, set, choices).filter((u) => !offset.test(u)) : [], own);
}

/** Units to choose from, the one now shown among them, each once however it's written. */
export function offered(units: readonly string[], now: string): string[] {
  const out: string[] = [];
  const had = units.some((u) => displayUnit(u) === displayUnit(now));
  for (const u of now && !had ? [now, ...units] : units)
    if (!out.some((o) => displayUnit(o) === displayUnit(u))) out.push(u);
  return out;
}

/** Whether two inputs measure the same thing, so a range typed for one is one for the other. */
export const alike = (a: Input | null, b: Input | null): boolean =>
  !!a && !!b && a.quantity === b.quantity && a.unit === b.unit;

// --- A number and its unit, and an equation ---

/** A number as typed, and the unit beside it. */
export interface Amount {
  text: string;
  unit: string;
}
export const blank: Amount = { text: '', unit: '' };

const amountOf = (v: Value | undefined): Amount => shownQuantity(v);
const valueOf = (a: Amount): Value => typedQuantity(a.text, a.unit);
/** An amount in words: `5 bar`, `−40 °C`. */
export const amountText = (a: Amount): string =>
  [isNumeric(a.text) ? a.text.trim().replace(/^-/, '−') : a.text, displayUnit(a.unit)].filter(Boolean).join(' ');

export type Relation = '=' | '<=' | '>=';

/** An expression held to a number, or to another expression as it's typed. */
export interface Equation {
  text: string;
  relation: Relation;
  limit: Amount;
}

/** A unit whose zero isn't zero: an expression is read on its scale, `(product.T in degC) = 25`. */
const offset = /^(?:(?:deg|°)[CF]|barg|psig)$/;
const reading = /^\(\s*((?:'[^']+'|[^\s'()]+)\.[TP])\s+in\s+(\S+?)\s*\)$/;
const bare = /^(?:'[^']+'|[^\s'()*/+]+)\.(?:T|P)$/;

/** An equation's two sides, and what's between: a strict < or >, which nothing here takes, isn't one. */
const sides = /^((?:[^'=<>≤≥]|'[^']*')*)(<=|>=|[=≤≥])(.*)/s;
const relations: Record<string, Relation> = { '=': '=', '<=': '<=', '≤': '<=', '>=': '>=', '≥': '>=' };

/** An equation taken apart as the service takes it (`reflux/expression`'s `target`); null where it isn't one. */
export function splitEquation(equation: string): Equation | null {
  const m = sides.exec(equation);
  if (!m) return null;
  const relation = relations[m[2] as string] as Relation;
  const left = (m[1] as string).trim();
  const right = (m[3] as string).trim();
  const number = shownQuantity(/^\((.*)\)$/.exec(right)?.[1] ?? right);
  if (!isNumeric(number.text)) return { text: left, relation, limit: { text: right, unit: '' } };
  const limit = { ...number, text: number.text.replace(/^\+/, '') };
  const on = limit.unit === '' ? reading.exec(left) : null;
  if (on && offset.test(on[2] as string))
    return { text: on[1] as string, relation, limit: { ...limit, unit: on[2] as string } };
  return { text: left, relation, limit };
}

/** An equation as the file has it. */
export function joinEquation(e: Equation): string {
  const x = e.text.trim();
  const limit = e.limit.text;
  if (isNumeric(limit) && offset.test(e.limit.unit) && bare.test(x))
    return `(${x} in ${e.limit.unit}) ${e.relation} ${text(typedQuantity(limit, ''))}`;
  return `${x} ${e.relation} ${text(typedQuantity(limit, e.limit.unit))}`;
}

const equationOf = (v: Value | undefined): Equation =>
  splitEquation(text(v)) ?? { text: text(v), relation: '=', limit: blank };

// --- The drafts ---

export interface SpecDraft {
  kind: 'spec';
  name: string;
  /** What it varies: an input's key. */
  vary: string;
  lo: Amount;
  hi: Amount;
  until: Equation;
}

/** One input of a study: a range in even steps, or a list. */
export interface Axis {
  key: string;
  mode: 'range' | 'list';
  from: Amount;
  to: Amount;
  points: string;
  /** Its values with commas between, in `unit`. */
  list: Amount;
}

export interface Output {
  name: string;
  text: string;
}

export interface StudyDraft {
  kind: 'study';
  name: string;
  vary: Axis[];
  report: Output[];
  /** Its sensitivities: derivatives of these outputs with respect to these inputs. */
  of: string[];
  by: string[];
  chunk: string;
}

/** One input of an optimisation, between two bounds. */
export interface Bounded {
  key: string;
  lo: Amount;
  hi: Amount;
  start: Amount;
}

export interface BestDraft {
  kind: 'optimize';
  name: string;
  vary: Bounded[];
  goal: 'minimize' | 'maximize';
  text: string;
  under: Equation[];
}

/** What an instrument measures, what it read, and how far off it usually is, one standard deviation. */
export interface Read {
  text: string;
  value: Amount;
  error: Amount;
  /** Left out, it has no say in the answer, which still says what it should have read. */
  used: boolean;
}

/** An input free to move, between limits it may have. */
export interface Free {
  key: string;
  least: Amount;
  most: Amount;
}

export interface ReconcileDraft {
  kind: 'reconcile';
  name: string;
  readings: Read[];
  vary: Free[];
}

export interface ControllerDraft {
  kind: 'controller';
  name: string;
  reads: string;
  set: Amount;
  moves: string;
  /** Which way what it moves goes as its reading rises: up with it, or down. */
  action: '' | 'direct' | 'reverse';
  /** The least and the most of what it moves. */
  lo: Amount;
  hi: Amount;
  gain: string;
  integral: Amount;
  derivative: Amount;
  /** Its instrument's range, which its gain is of. */
  low: Amount;
  high: Amount;
  lag: Amount;
}

/** One thing a run changes: at a time, an input or a set point, in a step or over a while. */
export interface Change {
  at: Amount;
  key: string;
  ramps: boolean;
  to: Amount;
  over: Amount;
}

export interface DynamicDraft {
  kind: 'dynamic';
  name: string;
  lasts: Amount;
  from: 'steady' | 'start';
  every: Amount;
  changes: Change[];
  record: Output[];
  tol: string;
}

export type Draft = SpecDraft | StudyDraft | BestDraft | ReconcileDraft | ControllerDraft | DynamicDraft;
export type DraftOf<K extends PlanKind> = Extract<Draft, { kind: K }>;

export const newAxis = (key = '', unit = ''): Axis => ({
  key,
  mode: 'range',
  from: { text: '', unit },
  to: { text: '', unit },
  points: '',
  list: { text: '', unit },
});
export const newBounded = (key = '', unit = ''): Bounded => ({
  key,
  lo: { text: '', unit },
  hi: { text: '', unit },
  start: { text: '', unit },
});
export const newEquation = (): Equation => ({ text: '', relation: '<=', limit: blank });

const minutes: Amount = { text: '', unit: 'min' };
/** The units a time may be typed in. */
export const timeUnits = ['s', 'min', 'h'];
export const newRead = (): Read => ({ text: '', value: blank, error: blank, used: true });
export const newFree = (key = '', unit = ''): Free => ({ key, least: { text: '', unit }, most: { text: '', unit } });
export const newChange = (): Change => ({ at: minutes, key: '', ramps: false, to: blank, over: minutes });

/** One not in the file yet, varying an input if it was begun from one. */
export function newDraft<K extends PlanKind>(kind: K, name: string, of?: Input): DraftOf<K>;
export function newDraft(kind: PlanKind, name: string, of?: Input): Draft {
  const key = of?.key ?? '';
  const unit = of ? unitOf(of) : '';
  const none = { text: '', unit };
  if (kind === 'spec') return { kind, name, vary: key, lo: none, hi: none, until: { ...newEquation(), relation: '=' } };
  if (kind === 'study')
    return { kind, name, vary: [newAxis(key, unit)], report: [{ name: '', text: '' }], of: [], by: [], chunk: '' };
  if (kind === 'optimize') return { kind, name, vary: [newBounded(key, unit)], goal: 'maximize', text: '', under: [] };
  if (kind === 'reconcile') return { kind, name, readings: [newRead()], vary: [newFree(key, unit)] };
  if (kind === 'controller')
    return {
      kind,
      name,
      reads: '',
      set: blank,
      moves: key,
      action: '',
      lo: none,
      hi: none,
      gain: '',
      integral: minutes,
      derivative: minutes,
      low: blank,
      high: blank,
      lag: { text: '', unit: 's' },
    };
  const changes = key ? [{ ...newChange(), key, to: none }] : [];
  return { kind, name, lasts: minutes, from: 'steady', every: minutes, changes, record: [], tol: '' };
}

const list = (v: Value | undefined): Value[] => (Array.isArray(v) ? v : []);
const isTable = (v: Value | undefined): v is Table => typeof v === 'object' && v !== null && !Array.isArray(v);
const tables = (v: Value | undefined): Table[] => list(v).filter(isTable);
const words = (v: Value | undefined): string[] => list(v).map(text);

/** One of the file's, as its form shows it. */
export function readDraft(kind: PlanKind, name: string, t: Table): Draft {
  if (kind === 'spec') {
    const [lo, hi] = list(t.between);
    return { kind, name, vary: text(t.vary), lo: amountOf(lo), hi: amountOf(hi), until: equationOf(t.until) };
  }
  if (kind === 'study') {
    const s = tableAt(t, 'sensitivities');
    return {
      kind,
      name,
      vary: tables(t.vary).map(readAxis),
      report: outputsOf(t, 'report'),
      of: words(s?.outputs),
      by: words(s?.inputs),
      chunk: text(t.chunk),
    };
  }
  if (kind === 'reconcile')
    return { kind, name, readings: tables(t.readings).map(readRead), vary: tables(t.vary).map(readFree) };
  if (kind === 'controller') return readController(name, t);
  if (kind === 'dynamic')
    return {
      kind,
      name,
      lasts: timeOf(t.lasts),
      from: t.from === 'start' ? 'start' : 'steady',
      every: timeOf(t.every),
      changes: tables(t.changes).map((c) => ({
        at: timeOf(c.at),
        key: text(c.set),
        ramps: c.over !== undefined,
        to: amountOf(c.to),
        over: timeOf(c.over),
      })),
      record: outputsOf(t, 'record'),
      tol: text(t.tol),
    };
  const goal = t.minimize === undefined ? 'maximize' : 'minimize';
  return {
    kind,
    name,
    vary: tables(t.vary).map((v) => {
      const [lo, hi] = list(v.between);
      const low = amountOf(lo);
      // A start left out is shown in the range's unit, to be typed in it.
      const start = v.start === undefined ? { text: '', unit: low.unit } : amountOf(v.start);
      return { key: text(v.key), lo: low, hi: amountOf(hi), start };
    }),
    goal,
    text: text(t[goal]),
    under: words(t.subject_to).map(equationOf),
  };
}

const outputsOf = (t: Table, key: string): Output[] =>
  Object.entries(tableAt(t, key) ?? {}).map(([name, v]) => ({ name, text: text(v) }));

/** A time, in minutes where it's still to be typed. */
const timeOf = (v: Value | undefined): Amount => (v === undefined ? minutes : amountOf(v));

function readRead(r: Table): Read {
  const value = amountOf(r.value);
  // An error left out is shown in its reading's unit, to be typed in it.
  const error = r.error === undefined ? { text: '', unit: value.unit } : amountOf(r.error);
  return { text: text(r.of), value, error, used: r.use !== false };
}

function readFree(v: Table): Free {
  const [least, most] = [v.least, v.most].map(amountOf) as [Amount, Amount];
  const unit = least.unit || most.unit;
  return {
    key: text(v.key),
    least: { ...least, unit: least.unit || unit },
    most: { ...most, unit: most.unit || unit },
  };
}

function readController(name: string, t: Table): ControllerDraft {
  const set = amountOf(t.set_point);
  const pair = (v: Value | undefined, unit: string): [Amount, Amount] => {
    const none = { text: '', unit };
    const [a, b] = list(v).map(amountOf);
    return [a ?? none, b ?? none];
  };
  const [lo, hi] = pair(t.between, '');
  const [low, high] = pair(t.range, set.unit);
  return {
    kind: 'controller',
    name,
    reads: text(t.reads),
    set,
    moves: text(t.moves),
    action: t.action === 'direct' || t.action === 'reverse' ? t.action : '',
    lo,
    hi,
    gain: text(t.gain),
    integral: timeOf(t.integral_time),
    derivative: timeOf(t.derivative_time),
    low,
    high,
    lag: t.lag === undefined ? { text: '', unit: 's' } : amountOf(t.lag),
  };
}

function readAxis(v: Table): Axis {
  const key = text(v.key);
  if (v.values === undefined) {
    const from = amountOf(v.from);
    return {
      key,
      mode: 'range',
      from,
      to: amountOf(v.to),
      points: text(v.points),
      list: { text: '', unit: from.unit },
    };
  }
  const each = list(v.values).map(amountOf);
  const unit = (each[0] ?? blank).unit;
  // Values in different units keep them, each written out.
  const one = each.every((a) => a.unit === unit && isNumeric(a.text));
  const shown = each.map((a) => (one || !a.unit ? a.text : `${a.text} ${a.unit}`)).join(', ');
  return { ...newAxis(key, unit), mode: 'list', list: { text: shown, unit } };
}

/** A list as it's typed, taken apart: commas between, or semicolons. */
export const listed = (s: string): string[] =>
  s
    .split(/[,;]/)
    .map((x) => x.trim())
    .filter(Boolean);

/** A name as TOML's tables have it in a report's own order. */
const reported = (all: readonly Output[]): Table => Object.fromEntries(all.map((r) => [r.name.trim(), r.text.trim()]));

/** What the file would have for a draft: its table. A field left empty is left out. */
export function tableOf(d: Draft): Table {
  if (d.kind === 'spec') return { vary: d.vary, between: [valueOf(d.lo), valueOf(d.hi)], until: joinEquation(d.until) };
  if (d.kind === 'study') {
    const t: Table = {
      vary: d.vary.map((a): Table =>
        a.mode === 'range'
          ? { key: a.key, from: valueOf(a.from), to: valueOf(a.to), points: typedQuantity(a.points, '') }
          : { key: a.key, values: listed(a.list.text).map((x) => typedQuantity(x, a.list.unit)) },
      ),
      report: reported(d.report),
    };
    if (d.of.length) t.sensitivities = { outputs: [...d.of], inputs: [...d.by] };
    if (d.chunk.trim()) t.chunk = typedQuantity(d.chunk, '');
    return t;
  }
  if (d.kind === 'reconcile')
    return {
      readings: d.readings.map((r) => ({
        of: r.text.trim(),
        value: valueOf(r.value),
        error: valueOf(r.error),
        ...(r.used ? {} : { use: false }),
      })),
      vary: d.vary.map((v) => ({ key: v.key, ...optional({ least: v.least, most: v.most }) })),
    };
  if (d.kind === 'controller')
    return {
      reads: d.reads.trim(),
      set_point: valueOf(d.set),
      moves: d.moves,
      action: d.action,
      ...pairOf('between', d.lo, d.hi),
      ...pairOf('range', d.low, d.high),
      gain: typedQuantity(d.gain, ''),
      ...optional({ integral_time: d.integral, derivative_time: d.derivative, lag: d.lag }),
    };
  if (d.kind === 'dynamic') {
    const t: Table = { lasts: valueOf(d.lasts), ...optional({ every: d.every }) };
    if (d.from === 'start') t.from = 'start';
    if (d.changes.length)
      t.changes = d.changes.map((c) => ({
        at: valueOf(c.at),
        set: c.key,
        to: valueOf(c.to),
        ...(c.ramps ? { over: valueOf(c.over) } : {}),
      }));
    if (d.record.length) t.record = reported(d.record);
    if (d.tol.trim()) t.tol = typedQuantity(d.tol, '');
    return t;
  }
  const t: Table = {
    vary: d.vary.map((v) => {
      const own: Table = { key: v.key, between: [valueOf(v.lo), valueOf(v.hi)] };
      if (v.start.text.trim()) own.start = valueOf(v.start);
      return own;
    }),
    [d.goal]: d.text.trim(),
  };
  if (d.under.length) t.subject_to = d.under.map(joinEquation);
  return t;
}

/** The settings among these that are given: one left empty is left out. */
const optional = (all: Record<string, Amount>): Table =>
  Object.fromEntries(Object.entries(all).flatMap(([k, a]) => (empty(a) ? [] : [[k, valueOf(a)]])));
const pairOf = (key: string, lo: Amount, hi: Amount): Table =>
  empty(lo) && empty(hi) ? {} : { [key]: [valueOf(lo), valueOf(hi)] };

// --- What's still to give ---

const empty = (a: Amount | string): boolean => (typeof a === 'string' ? a : a.text).trim() === '';

/**
 * The fields a draft needs before it can go in the file, in the form's order,
 * each as the form's own field is called (`vary.0.from`, `report.1.name`).
 */
export function needs(d: Draft): string[] {
  const out: string[] = [];
  const want = (at: string, a: Amount | string) => {
    if (empty(a)) out.push(at);
  };
  want('name', d.name);
  if (d.kind === 'spec') {
    want('vary', d.vary);
    want('lo', d.lo);
    want('hi', d.hi);
    want('until', d.until.text);
    want('equals', d.until.limit);
    return out;
  }
  if (d.kind === 'controller') {
    want('reads', d.reads);
    want('set', d.set);
    want('moves', d.moves);
    want('action', d.action);
    // Of a pure number each is 0 to 1 unless it's given; of anything else reflux can't say.
    const both = (at: [string, string], [lo, hi]: [Amount, Amount]) => {
      if (!lo.unit && !hi.unit && empty(lo) && empty(hi)) return;
      want(at[0], lo);
      want(at[1], hi);
    };
    both(['lo', 'hi'], [d.lo, d.hi]);
    want('gain', d.gain);
    both(['low', 'high'], [d.low, d.high]);
    return out;
  }
  if (d.kind === 'dynamic') {
    want('lasts', d.lasts);
    d.changes.forEach((c, i) => {
      want(`changes.${i}.at`, c.at);
      want(`changes.${i}`, c.key);
      want(`changes.${i}.to`, c.to);
      if (c.ramps) want(`changes.${i}.over`, c.over);
    });
    d.record.forEach((r, i) => {
      want(`record.${i}.name`, r.name);
      want(`record.${i}.text`, r.text);
    });
    return out;
  }
  if (d.kind === 'reconcile') {
    if (!d.readings.length) out.push('readings.0.text');
    d.readings.forEach((r, i) => {
      want(`readings.${i}.text`, r.text);
      want(`readings.${i}.value`, r.value);
      want(`readings.${i}.error`, r.error);
    });
  }
  if (!d.vary.length) out.push('vary.0');
  d.vary.forEach((v, i) => {
    want(`vary.${i}`, v.key);
    if ('least' in v) return;
    if ('lo' in v) {
      want(`vary.${i}.lo`, v.lo);
      want(`vary.${i}.hi`, v.hi);
    } else if (v.mode === 'range') {
      want(`vary.${i}.from`, v.from);
      want(`vary.${i}.to`, v.to);
      want(`vary.${i}.points`, v.points);
    } else if (!listed(v.list.text).length) out.push(`vary.${i}.list`);
  });
  if (d.kind === 'study') {
    if (!d.report.length) out.push('report.0.name');
    d.report.forEach((r, i) => {
      want(`report.${i}.name`, r.name);
      want(`report.${i}.text`, r.text);
    });
    if (d.of.length && !d.by.length) out.push('by');
    if (d.by.length && !d.of.length) out.push('of');
    return out;
  }
  if (d.kind === 'reconcile') return out;
  want('text', d.text);
  d.under.forEach((e, i) => {
    want(`under.${i}.text`, e.text);
    want(`under.${i}.limit`, e.limit);
  });
  return out;
}

/** The place of the first that's there already, if one is. */
function again(all: readonly string[]): number | null {
  for (const [i, x] of all.entries()) if (x && all.indexOf(x) < i) return i;
  return null;
}

/** Why a draft can't be what it says, though nothing is missing: two outputs of one name, one input twice. */
export function clash(d: Draft): { at: string; why: string } | null {
  const reports = d.kind === 'study' ? d.report : d.kind === 'dynamic' ? d.record : [];
  const twice = again(reports.map((r) => r.name.trim()));
  if (twice)
    return {
      at: `${d.kind === 'study' ? 'report' : 'record'}.${twice}.name`,
      why: `There's already an output called ${reports[twice]?.name.trim()}.`,
    };
  if ('vary' in d && d.kind !== 'spec') {
    const i = again(d.vary.map((v) => v.key));
    if (i) return { at: `vary.${i}`, why: 'It is varied already.' };
  }
  return null;
}

// --- The edits ---

/** Both written by `tableOf`, so keys in one order. */
const same = (a: Value | undefined, b: Value | undefined): boolean => JSON.stringify(a) === JSON.stringify(b);

/**
 * What makes a table of the file say something else, and touches nothing that
 * stays: a key set, a row of a list changed in its place, taken out, or put
 * after the last.
 */
export function diffOps(path: readonly (string | number)[], was: Value | undefined, now: Value): Operation[] {
  if (same(was, now)) return [];
  if (Array.isArray(was) && Array.isArray(now)) {
    let tail = 0;
    // They aren't the same, so it stops, at the shorter one's start if nowhere before.
    while (same(was.at(-1 - tail), now.at(-1 - tail))) tail++;
    const gone = was.length - tail;
    const come = now.length - tail;
    // Rows can only be put after the last.
    if (come > gone && tail > 0) return [{ op: 'set', key: [...path], value: now }];
    const out: Operation[] = [];
    for (let i = 0; i < Math.min(gone, come); i++) out.push(...diffOps([...path, i], was[i], now[i] as Value));
    for (let i = gone - 1; i >= come; i--) out.push({ op: 'remove', key: [...path, i] });
    for (let i = gone; i < come; i++) out.push({ op: 'set', key: [...path, i], value: now[i] as Value });
    return out;
  }
  if (isTable(was) && isTable(now)) {
    const out: Operation[] = [];
    for (const k of Object.keys(was)) if (!Object.hasOwn(now, k)) out.push({ op: 'remove', key: [...path, k] });
    for (const [k, v] of Object.entries(now)) out.push(...diffOps([...path, k], was[k], v));
    return out;
  }
  return [{ op: 'set', key: [...path], value: now }];
}

/**
 * The edit that makes the file say what a draft does: a table added where
 * it's new, else what differs from the file's own. An output renamed is
 * renamed, its place and its sensitivities kept; so is the whole.
 */
export function draftOps(name: string, was: Table | null, d: Draft): Operation[] {
  const to = d.name.trim();
  if (!was) return [{ op: 'add', table: [d.kind, to], values: tableOf(d) }];
  const out: Operation[] = [];
  const old = readDraft(d.kind, name, was);
  if (old.kind === 'study' && d.kind === 'study' && old.report.length === d.report.length) {
    const taken = new Set(old.report.map((r) => r.name));
    old.report.forEach((r, i) => {
      const n = (d.report[i] as Output).name;
      if (taken.has(n)) return;
      out.push({ op: 'rename', kind: 'output', study: name, from: r.name, to: n });
      old.of = old.of.map((x) => (x === r.name ? n : x));
      r.name = n;
    });
  }
  const [before, after] = [tableOf(old), tableOf(d)];
  // What a run records is named alone: one renamed keeps its place in the table written whole.
  if (renamed(before.record, after.record)) {
    out.push({ op: 'set', key: [d.kind, name, 'record'], value: after.record as Table });
    before.record = after.record as Table;
  }
  out.push(...diffOps([d.kind, name], before, after));
  if (to !== name) out.push({ op: 'rename', kind: d.kind, from: name, to });
  return out;
}

/** Whether a table's names, as many as they were, aren't what they were. */
const renamed = (was: Value | undefined, now: Value | undefined): boolean =>
  isTable(was) &&
  isTable(now) &&
  Object.keys(was).length === Object.keys(now).length &&
  Object.keys(was).join('\n') !== Object.keys(now).join('\n');

/** An optimum put in the flowsheet: each input at its value, in SI, written as the file writes it (D19). */
export const useOps = (inputs: readonly { key: string; value: number }[]): Operation[] =>
  inputs.map((i) => ({ op: 'input', key: i.key, value: i.value }));

// --- Where a refusal is shown ---

/** Why a change was refused, and the setting it's of as the file names it, '' for none. */
export interface Refusal {
  why: string;
  key: string;
}

/**
 * A refusal taken to the field it's of: `spec.stable.between`'s is the range's.
 * `at` is '' for one that's of none of the form's fields, shown at its foot
 * with the setting named. The table may have been renamed in the same change.
 */
export function refusedAt(d: Draft, name: string, { why, key }: Refusal): { at: string; why: string } {
  const own = [d.name.trim(), name].map((n) => `${d.kind}.${n}.`).find((o) => key.startsWith(o));
  const at = own ? fieldOf(d, key.slice(own.length), why) : '';
  // A setting the table lacks is named in the words too: said once.
  const lead = /^(\S+): /.exec(why);
  const bare = lead && `.${key}`.endsWith(`.${lead[1]}`) ? why.slice(lead[0].length) : why;
  if (!at) return { at, why: key ? `${key}: ${bare}` : why };
  // A constraint is quoted, since they share one setting: its own line has it.
  const quoted = d.kind === 'optimize' && d.under.map((e) => `"${joinEquation(e)}", `).find((q) => bare.startsWith(q));
  return { at, why: quoted ? bare.slice(quoted.length) : bare };
}

/** The field a setting of the table is, by its name within it; '' for none. */
function fieldOf(d: Draft, key: string, why: string): string {
  const of = (setting: string) => key === setting || key.startsWith(`${setting}[`) || key.startsWith(`${setting}.`);
  if (d.kind === 'spec') return of('between') ? 'lo' : of('until') ? 'until' : of('vary') ? 'vary' : '';
  if (d.kind === 'controller') return controllerFields[key.replace(/\W.*/, '')] ?? '';
  const row = /^(vary|readings|changes)\[(\d+)\](?:\.(\w+))?/.exec(key);
  if (row) return `${row[1]}.${row[2]}${rowFields[row[1] as string]?.[row[3] ?? ''] ?? ''}`;
  if (of('vary')) return 'vary.0';
  if (d.kind === 'reconcile') return of('readings') ? 'readings.0.text' : '';
  if (d.kind === 'dynamic') {
    const i = d.record.findIndex((r) => key === `record.${r.name.trim()}`);
    if (of('record')) return d.record.length ? `record.${Math.max(i, 0)}.text` : '';
    return ['lasts', 'every', 'from', 'tol'].find(of) ?? '';
  }
  if (d.kind === 'study') {
    const i = d.report.findIndex((r) => key === `report.${r.name.trim()}`);
    if (of('report')) return `report.${Math.max(i, 0)}.text`;
    if (of('sensitivities.inputs')) return 'by';
    return of('sensitivities') ? 'of' : of('chunk') ? 'chunk' : '';
  }
  if (of(d.goal)) return 'text';
  if (!of('subject_to')) return '';
  const i = d.under.findIndex((e) => why.startsWith(`"${joinEquation(e)}", `));
  return `under.${Math.max(i, 0)}.text`;
}

/** The field each setting of a list's row is, as the form calls it. */
const rowFields: Record<string, Record<string, string>> = {
  vary: {
    between: '.lo',
    values: '.list',
    from: '.from',
    to: '.to',
    points: '.points',
    start: '.start',
    least: '.least',
    most: '.most',
  },
  readings: { '': '.text', of: '.text', value: '.value', error: '.error', use: '.text' },
  changes: { at: '.at', to: '.to', over: '.over' },
};
const controllerFields: Record<string, string> = {
  reads: 'reads',
  set_point: 'set',
  moves: 'moves',
  action: 'action',
  between: 'lo',
  range: 'low',
  gain: 'gain',
  integral_time: 'integral',
  derivative_time: 'derivative',
  lag: 'lag',
};

// --- A form's own words ---

/** The first name none has: `study1`, `study2`, … */
export function freshPlan(kind: PlanKind, taken: Iterable<string>): string {
  const all = new Set(taken);
  const base = planWords[kind].first.slice(0, -1);
  for (let i = 1; ; i++) if (!all.has(`${base}${i}`)) return `${base}${i}`;
}

/** A study's range in even steps, in words: `every 5 K`; '' where it has none yet. */
export function stepWords(a: Axis): string {
  const n = Number(a.points);
  if (a.mode !== 'range' || a.from.unit !== a.to.unit || !isNumeric(a.from.text) || !isNumeric(a.to.text)) return '';
  if (!Number.isInteger(n) || n < 2) return '';
  const by = Number(((number(a.to.text) - number(a.from.text)) / (n - 1)).toPrecision(4));
  // A step is a difference: degrees of a scale, with no zero to be from.
  return `every ${amountText({ text: String(Math.abs(by)), unit: a.from.unit })}`;
}
const number = (s: string): number => Number(s.replace(/−/g, '-'));

/** How many points an axis has, or null while that isn't a number yet. */
export function pointsOf(a: Axis): number | null {
  if (a.mode === 'list') return listed(a.list.text).length || null;
  const n = Number(a.points);
  return Number.isInteger(n) && n > 0 ? n : null;
}

const plural = (n: number, one: string): string => `${n} ${one}${n === 1 ? '' : 's'}`;

/** A study's grid in words: `24 points`, `8 × 3 = 24 points`; '' until each input has its own. */
export function gridWords(d: StudyDraft): string {
  const each = d.vary.map(pointsOf);
  if (!each.length || each.includes(null)) return '';
  const all = each.reduce<number>((a, b) => a * (b ?? 0), 1);
  return each.length === 1 ? plural(all, 'point') : `${each.join(' × ')} = ${plural(all, 'point')}`;
}

/** A form folded away, in a line: what it varies and what for. */
export function summary(d: DraftOf<RunPlan>, named: (key: string) => string): string {
  if (d.kind === 'dynamic') {
    const lasts = empty(d.lasts) ? 'lasts no time yet' : amountText(d.lasts);
    const from = d.from === 'steady' ? 'from the steady solution' : 'from each vessel’s own start';
    return `${lasts} ${from} · ${d.changes.length ? plural(d.changes.length, 'change') : 'nothing changes'}`;
  }
  const given = d.vary.map((v) => v.key).filter(Boolean);
  if (d.kind === 'reconcile') {
    const out = d.readings.filter((r) => !r.used).length;
    return [
      plural(d.readings.filter((r) => r.text.trim()).length, 'reading') + (out ? `, ${out} left out` : ''),
      given.length ? `${plural(given.length, 'input')} free to move` : 'nothing free to move yet',
    ].join(' · ');
  }
  const varies = given.length ? `varies ${given.map(named).join(' and ')}` : 'varies nothing yet';
  if (d.kind === 'study') {
    const each = d.vary.map(pointsOf);
    const grid =
      each.length && !each.includes(null)
        ? `${each.join(' × ')} ${each.length === 1 && each[0] === 1 ? 'point' : 'points'}`
        : '';
    const n = d.report.filter((r) => r.text.trim()).length;
    return [varies, grid, `reports ${n || 'nothing yet'}`].filter(Boolean).join(' · ');
  }
  const goal = d.goal === 'minimize' ? 'minimises' : 'maximises';
  const some = given.length > 2 ? `varies ${given.length} inputs` : varies;
  return [some, `${goal} ${d.text.trim() || 'nothing yet'}`, d.under.length ? plural(d.under.length, 'constraint') : '']
    .filter(Boolean)
    .join(' · ');
}

// --- Changes to a draft ---

/** A range's unit chosen: both its ends', and its start's, where they shared one; else that end's alone. */
export function withUnit<T extends object, K extends keyof T>(d: T, ends: readonly K[], at: K, unit: string): T {
  const one = new Set(ends.map((k) => (d[k] as Amount).unit)).size === 1;
  const out = { ...d };
  for (const k of one ? ends : [at]) out[k] = { ...(d[k] as Amount), unit } as T[K];
  return out;
}

/** An end of a range typed: one with a unit of its own gives it to the ends still empty. */
export function withAmount<T extends object, K extends keyof T>(d: T, ends: readonly K[], at: K, to: Amount): T {
  const out = { ...d, [at]: to } as T;
  for (const k of ends) if (k !== at && empty(d[k] as Amount)) out[k] = { text: '', unit: to.unit } as T[K];
  return out;
}

/** Another input to vary: its range kept where it measures the same, else emptied, in the new one's own unit. */
export function withInput<T extends Axis | Bounded | SpecDraft | Free | Change | ControllerDraft>(
  d: T,
  next: Input,
  was: Input | null,
): T {
  const key = 'moves' in d ? { moves: next.key } : 'kind' in d ? { vary: next.key } : { key: next.key };
  if (alike(was, next)) return { ...d, ...key };
  const clear = { text: '', unit: unitOf(next) };
  if ('least' in d) return { ...d, ...key, least: clear, most: clear };
  if ('ramps' in d) return { ...d, ...key, to: clear };
  if ('mode' in d) return { ...d, ...key, from: clear, to: clear, list: clear };
  if ('start' in d) return { ...d, ...key, lo: clear, hi: clear, start: clear };
  return { ...d, ...key, lo: clear, hi: clear };
}

/**
 * An expression changed to another: its limit kept where the limit's unit
 * still measures it, emptied where it measures something else now, and in the
 * first of the units the service offers. A limit that's an expression stays.
 */
export const withText = (e: Equation, to: string, units: readonly string[] | null): Equation => ({
  ...e,
  text: to,
  limit: refitted(e.limit, units),
});

/** An amount of an expression that has changed, kept where its unit still measures it. */
function refitted(a: Amount, units: readonly string[] | null): Amount {
  if (!units || (!isNumeric(a.text) && !empty(a))) return a;
  if (units.some((u) => displayUnit(u) === displayUnit(a.unit))) return a;
  // A number typed before anything said what it's of takes the unit it's given.
  return { text: a.unit === '' ? a.text : '', unit: units[0] ?? '' };
}

/** The units an instrument's error may be in: its reading's, as a difference, or a percentage of it. */
export function errorUnits(units: readonly string[]): string[] {
  // A pure number's 2 % could be of it or of the whole, which the file refuses.
  if (!units.some(Boolean)) return [];
  const own = units.map((u) => u.replace(/^(bar|psi)g$/, '$1'));
  return [...new Set(own), '%'];
}

/** An instrument's reading of another expression: its numbers kept where they still measure it. */
export function withMeasured(r: Read, to: string, units: readonly string[] | null): Read {
  const error = units ? errorUnits(units) : null;
  return { ...r, text: to, value: refitted(r.value, units), error: refitted(r.error, error?.length ? error : units) };
}

/** A controller reading something else: its set point and range kept where they still measure it. */
export const withReads = (d: ControllerDraft, to: string, units: readonly string[] | null): ControllerDraft => ({
  ...d,
  reads: to,
  set: refitted(d.set, units),
  low: refitted(d.low, units),
  high: refitted(d.high, units),
});

/**
 * Readings pasted from a spreadsheet: a row each, its cells what it measures,
 * the reading and the error, each number with its unit beside it or in the
 * next cell. A row with no number in it, a heading, is passed over.
 */
export function pasted(rows: string): Read[] {
  const out: Read[] = [];
  for (const line of rows.split(/\r?\n/)) {
    const cells = line.split(line.includes('\t') ? '\t' : /[;,]/).map((c) => c.trim());
    const [name = '', ...rest] = cells;
    const amounts: Amount[] = [];
    for (const c of rest) {
      const a = shownQuantity(c);
      const last = amounts.at(-1);
      if (isNumeric(a.text)) amounts.push(a);
      else if (last?.unit === '') last.unit = c;
    }
    const [value, error] = amounts;
    if (!name || !value) continue;
    out.push({ text: name, value, error: error ?? { text: '', unit: value.unit }, used: true });
  }
  return out;
}

/**
 * What a gain does, in words: how far what it moves goes for a hundredth of
 * its instrument's range. '' until the numbers are there.
 */
export function gainWords(d: ControllerDraft, moved: string): string {
  const gain = isNumeric(d.gain) ? number(d.gain) : 0;
  if (!(gain > 0)) return '';
  const share = (x: number, lo: Amount, hi: Amount): string => {
    if (lo.unit !== hi.unit || !isNumeric(lo.text) || !isNumeric(hi.text)) return '';
    const by = Number(((number(hi.text) - number(lo.text)) * x).toPrecision(3));
    return by > 0 ? `, ${amountText({ text: String(by), unit: lo.unit })}` : '';
  };
  const far = Number(gain.toPrecision(3));
  const way = share(gain / 100, d.lo, d.hi);
  return `A gain of ${far} moves ${moved} ${far} %${way && `${way},`} for 1 % of the range${share(0.01, d.low, d.high)}.`;
}

/** An output renamed: its derivatives go by its new name. */
export function renameOutput(d: StudyDraft, i: number, typed: string): StudyDraft {
  const to = typed.trim();
  const from = (d.report[i] as Output).name;
  return {
    ...d,
    report: d.report.map((r, k) => (k === i ? { ...r, name: to } : r)),
    of: d.of.map((x) => (x === from && from !== '' ? to : x)),
  };
}

/** An output or an input taken out, with the derivatives that were of it. */
export function withoutOutput(d: StudyDraft, i: number): StudyDraft {
  const { name } = d.report[i] as Output;
  const of = d.of.filter((x) => x !== name);
  return { ...d, report: d.report.filter((_, k) => k !== i), of, by: of.length ? d.by : [] };
}
