// A unit's form on the diagram (the owner's review of 2026-12-23): what each
// type asks for, in plain words, what its table in the file has now, and
// the edit each field makes. The file is the model (D5): the form
// holds no copy, a field left empty is a setting left out, and a unit with
// some still missing is saved as it is and refused by the solve alone.
// test/unitform.test.ts holds the forms to what each type's maker reads
// (test/fixtures/unit_keys.json, which service/unit_keys_test.v writes).
import type { Compound, Operation, Table, Unknown, Value } from './basis';
import { tableAt, text } from './basis';
import {
  connectOp,
  connectOps,
  freshName,
  makerOf,
  moveOps,
  takerOf,
  type Drawing,
  type Joined,
  type LoadedSheet,
  type SheetPort,
  type SheetUnit,
} from './diagram';
import { displayUnit } from './format';
import type { Cell } from './route';
import { equationLatex, equationUnicode, parseEquation } from './reaction';
import type { Choices, Units } from './units';

// --- What a field is ---

/** What a number measures, for the units it may be typed in. */
export type Measure =
  | 'temperature'
  | 'temperature_difference'
  | 'pressure'
  | 'pressure_difference'
  | 'power'
  | 'molar_flow'
  | 'volume_flow'
  | 'amount'
  | 'volume'
  | 'length'
  | 'density'
  | 'conductance'
  | 'fraction'
  | 'number';

/** A number with its unit. `none` is what its empty field says when it may stay so. */
export interface QuantityField {
  kind: 'quantity';
  key: string;
  label: string;
  measure: Measure;
  none?: string;
  hint?: string;
  /** What means nothing without it, and goes with it when it's emptied: a vessel's shape without its volume. */
  holds?: string[];
}

/** One of a few words. `standard` is what the file means by leaving it out. */
export interface ChoiceField {
  kind: 'choice';
  key: string;
  label: string;
  options: { value: string; label: string }[];
  standard?: string;
}

export interface CheckField {
  kind: 'check';
  key: string;
  label: string;
}

/** Text of the user's own: a class's name. */
export interface TextField {
  kind: 'text';
  key: string;
  label: string;
  hint?: string;
}

/** One of the file's components. */
export interface ComponentField {
  kind: 'component';
  key: string;
  label: string;
}

/** Some of the file's components. */
export interface ComponentsField {
  kind: 'components';
  key: string;
  label: string;
}

/** A setting that's a word alone, with no number: adiabatic, Ergun's equation. */
export interface WordOption {
  kind: 'word';
  key: string;
  label: string;
  value: string | boolean;
}

/** A setting given in any one of several ways. `none` names giving none, where that's allowed. */
export interface OneOfField {
  kind: 'oneof';
  label: string;
  options: (QuantityField | WordOption)[];
  none?: string;
}

/**
 * A part of a form drawn by its own component, with the keys it covers: a
 * splitter's split, a component separator's shares, a reactor's reactions
 * and steps, a column's specifications, draws and heaters, a Python unit's
 * parameters, what a vessel starts with.
 */
export interface PartField {
  kind: 'part';
  part: 'split' | 'shares' | 'reactions' | 'steps' | 'specs' | 'ends' | 'draws' | 'heaters' | 'parameters' | 'start';
  keys: string[];
}

export type Field =
  QuantityField | ChoiceField | CheckField | TextField | ComponentField | ComponentsField | OneOfField | PartField;

export interface FormSection {
  label: string;
  fields: Field[];
  /** Folded away until it's opened, or until it holds something the file has. */
  folded?: boolean;
  /** The setting the rest of it needs: until the file has that, it's all the section shows. */
  after?: string;
  /** What it's for, said under it. */
  note?: string;
}

// --- The forms ---

const q = (key: string, label: string, measure: Measure, more: Partial<QuantityField> = {}): QuantityField => ({
  kind: 'quantity',
  key,
  label,
  measure,
  ...more,
});

const drop = q('pressure_drop', 'Pressure drop', 'pressure_difference', { none: 'none' });

/** A drum's pressure and a mixer's: the lowest inlet's unless it's given. */
const lowest = (key: string): QuantityField => q(key, 'Pressure', 'pressure', { none: 'lowest inlet' });

const temperatureOrHeat: OneOfField = {
  kind: 'oneof',
  label: 'Given by',
  options: [q('T', 'Temperature', 'temperature'), q('duty', 'Heat added', 'power')],
};

const machine = (rise: string): Field[] => [
  {
    kind: 'oneof',
    label: 'Given by',
    options: [q('outlet_P', 'Outlet pressure', 'pressure'), q('delta_P', rise, 'pressure_difference')],
  },
  q('efficiency', 'Efficiency', 'fraction', { hint: '0 to 1' }),
];

/** A reactor's heat (M9): at most one, isothermal at its inlet's T with none. */
const reactorHeat: OneOfField = {
  kind: 'oneof',
  label: 'Heat',
  none: "Inlet's temperature",
  options: [
    q('T', 'Outlet temperature', 'temperature'),
    q('duty', 'Heat added', 'power'),
    { kind: 'word', key: 'adiabatic', label: 'Adiabatic', value: true },
  ],
};

const reactions: PartField = { kind: 'part', part: 'reactions', keys: ['reactions'] };

const settings = (...fields: Field[]): FormSection => ({ label: 'Settings', fields });

// --- What a run through time needs (M13) ---

const vessel: Field[] = [
  {
    kind: 'choice',
    key: 'shape',
    label: 'Shape',
    options: [
      { value: 'upright', label: 'Upright cylinder' },
      { value: 'lying', label: 'Lying cylinder' },
    ],
    standard: 'upright',
  },
  q('height_to_diameter', 'Height ÷ diameter', 'number', { none: '3' }),
];
const startLevel = q('level', 'Level at the start', 'fraction', { none: '0.5' });

const heldOrFree = (standard: 'free' | 'held'): ChoiceField => ({
  kind: 'choice',
  key: 'pressure',
  label: 'Pressure in a run',
  options: [
    { value: 'free', label: 'Rises and falls' },
    { value: 'held', label: 'Held steady' },
  ],
  standard,
});

/** A flow out of a vessel given outright, where no valve sets it. */
const drawn = (...flows: [string, string][]): FormSection => ({
  label: 'Flows out in a dynamic run',
  after: 'volume',
  folded: true,
  fields: flows.map(([key, label]) => q(key, label, 'molar_flow', { none: 'by a valve' })),
});

/** What a vessel holds where a run starts from each vessel's own start. */
const ownStart = (byAmount: boolean): FormSection => ({
  label: 'Its own start',
  after: 'volume',
  folded: true,
  note: 'A run starts here only when it’s asked to start from each vessel’s own start.',
  fields: [
    q('start.T', 'Starting temperature', 'temperature'),
    byAmount
      ? {
          kind: 'oneof',
          label: 'Filled by',
          options: [q('start.amount', 'Starting amount', 'amount'), q('start.P', 'Starting pressure', 'pressure')],
        }
      : q('start.P', 'Starting pressure', 'pressure'),
    { kind: 'part', part: 'start', keys: ['start.mole_fractions'] },
  ],
});

const ofAVessel = ['shape', 'height_to_diameter', 'level', 'start'];

export const forms: Record<string, FormSection[]> = {
  mixer: [settings(lowest('P'))],
  splitter: [{ label: 'The split', fields: [{ kind: 'part', part: 'split', keys: ['fractions', 'flows'] }] }],
  heater: [
    settings(
      {
        kind: 'oneof',
        label: 'Given by',
        options: [
          q('outlet_T', 'Outlet temperature', 'temperature'),
          q('delta_T', 'Temperature rise', 'temperature_difference'),
          q('duty', 'Heat added', 'power'),
          q('outlet_vapour_fraction', 'Outlet vapour fraction', 'fraction', { hint: '0 to 1' }),
        ],
      },
      drop,
    ),
  ],
  heat_exchanger: [
    settings(
      {
        kind: 'oneof',
        label: 'Given by',
        options: [
          q('hot_outlet_T', 'Hot outlet temperature', 'temperature'),
          q('cold_outlet_T', 'Cold outlet temperature', 'temperature'),
          q('duty', 'Heat exchanged', 'power'),
          q('min_approach', 'Least approach', 'temperature_difference'),
          q('UA', 'UA', 'conductance'),
        ],
      },
      {
        kind: 'choice',
        key: 'flow',
        label: 'Flow',
        options: [
          { value: 'counter', label: 'Countercurrent' },
          { value: 'co', label: 'Cocurrent' },
        ],
        standard: 'counter',
      },
      q('hot_pressure_drop', 'Hot side pressure drop', 'pressure_difference', { none: 'none' }),
      q('cold_pressure_drop', 'Cold side pressure drop', 'pressure_difference', { none: 'none' }),
    ),
  ],
  valve: [
    settings({
      kind: 'oneof',
      label: 'Given by',
      options: [q('outlet_P', 'Outlet pressure', 'pressure'), q('delta_P', 'Pressure drop', 'pressure_difference')],
    }),
    {
      label: 'Sets its flow in a dynamic run',
      after: 'opening',
      folded: true,
      note: 'Solve doesn’t use these. Without an opening the valve passes whatever comes to it in a run.',
      fields: [
        q('opening', 'Opening', 'fraction', { hint: '0 to 1', holds: ['Kv', 'characteristic', 'xT', 'FL'] }),
        q('Kv', 'Size, Kv', 'volume_flow', { none: 'by the solution' }),
        {
          kind: 'choice',
          key: 'characteristic',
          label: 'Flow with opening',
          options: [
            { value: 'linear', label: 'Linear' },
            { value: 'equal percentage', label: 'Equal percentage' },
          ],
          standard: 'linear',
        },
        q('xT', 'Choking, xT', 'fraction', { none: '0.7' }),
        q('FL', 'Recovery, FL', 'fraction', { none: '0.9' }),
      ],
    },
  ],
  pump: [settings(...machine('Pressure rise'))],
  compressor: [settings(...machine('Pressure rise'))],
  expander: [settings(...machine('Pressure drop'))],
  flash_drum: [
    settings(temperatureOrHeat, lowest('P')),
    {
      label: 'Holds material in a dynamic run',
      after: 'volume',
      folded: true,
      note: 'Solve doesn’t use these. A drum without a volume settles at once in a run.',
      fields: [
        q('volume', 'Volume', 'volume', {
          none: 'holds nothing',
          holds: [...ofAVessel, 'pressure', 'vapour_flow', 'liquid_flow'],
        }),
        ...vessel,
        heldOrFree('free'),
        startLevel,
      ],
    },
    drawn(['vapour_flow', 'Vapour'], ['liquid_flow', 'Liquid']),
    ownStart(true),
  ],
  tank: [
    { label: 'The tank', fields: [q('volume', 'Volume', 'volume'), ...vessel, startLevel] },
    settings(temperatureOrHeat, lowest('P')),
    drawn(['outlet_flow', 'Outlet flow']),
    ownStart(true),
  ],
  decanter: [settings(temperatureOrHeat, lowest('P'))],
  component_separator: [
    { label: 'The split', fields: [{ kind: 'part', part: 'shares', keys: ['fractions'] }] },
    settings(q('T', 'Outlet temperature', 'temperature'), q('P', 'Outlet pressure', 'pressure')),
  ],
  conversion_reactor: [
    { label: 'Reactions', fields: [{ kind: 'part', part: 'steps', keys: ['conversions'] }] },
    settings(reactorHeat, drop),
  ],
  equilibrium_reactor: [{ label: 'Reactions', fields: [reactions] }, settings(reactorHeat, drop)],
  gibbs_reactor: [
    settings(reactorHeat, drop),
    { label: 'Inert components', fields: [{ kind: 'components', key: 'inert', label: 'Pass through' }], folded: true },
  ],
  cstr: [
    { label: 'Reactions', fields: [reactions] },
    settings(
      q('volume', 'Volume', 'volume'),
      reactorHeat,
      drop,
      q('catalyst_loading', 'Catalyst per volume', 'density', { none: 'none' }),
    ),
    {
      label: 'In a dynamic run',
      folded: true,
      note: 'Solve doesn’t use these.',
      fields: [heldOrFree('held'), q('outlet_flow', 'Outlet flow', 'molar_flow', { none: 'by a valve' })],
    },
    ownStart(false),
  ],
  pfr: [
    { label: 'Reactions', fields: [reactions] },
    settings(q('volume', 'Volume', 'volume'), q('length', 'Length', 'length', { none: 'not given' }), reactorHeat, {
      kind: 'oneof',
      label: 'Pressure drop',
      none: 'No pressure drop',
      options: [
        q('pressure_drop', 'Pressure drop', 'pressure_difference'),
        { kind: 'word', key: 'pressure_drop', label: 'By Ergun’s equation', value: 'ergun' },
      ],
    }),
    {
      label: 'Catalyst',
      folded: true,
      fields: [
        q('catalyst.loading', 'Catalyst per volume', 'density', { none: 'none' }),
        q('catalyst.void_fraction', 'Void fraction', 'fraction', { none: '0 to 1' }),
        q('catalyst.particle_diameter', 'Particle diameter', 'length', { none: 'not given' }),
      ],
    },
    {
      label: 'Integration',
      folded: true,
      fields: [
        {
          kind: 'choice',
          key: 'integrator',
          label: 'Method',
          options: [
            { value: 'rodas4', label: 'RODAS4, stiff' },
            { value: 'dopri5', label: 'Dormand–Prince' },
          ],
          standard: 'rodas4',
        },
        q('rtol', 'Relative tolerance', 'number', { none: '1e-8' }),
      ],
    },
  ],
  column: [
    {
      label: 'The column',
      fields: [
        q('stages', 'Stages', 'number', { hint: 'condenser and reboiler counted' }),
        { kind: 'part', part: 'ends', keys: ['condenser', 'reboiler'] },
        q('pressure', 'Top pressure', 'pressure'),
      ],
    },
    { label: 'Specifications', fields: [{ kind: 'part', part: 'specs', keys: ['specs'] }] },
    {
      label: 'Pressures and reflux',
      folded: true,
      fields: [
        {
          kind: 'oneof',
          label: 'Down the column',
          none: 'No pressure drop',
          options: [
            q('pressure_drop', 'Pressure drop a stage', 'pressure_difference'),
            q('bottom_pressure', 'Bottom pressure', 'pressure'),
          ],
        },
        q('condenser_pressure', 'Condenser pressure', 'pressure', { none: 'the top’s' }),
        {
          kind: 'oneof',
          label: 'Reflux',
          none: 'Reflux at its bubble point',
          options: [
            q('reflux_T', 'Reflux temperature', 'temperature'),
            q('subcooling', 'Reflux subcooled by', 'temperature_difference'),
          ],
        },
      ],
    },
    { label: 'Side draws', folded: true, fields: [{ kind: 'part', part: 'draws', keys: ['draws'] }] },
    { label: 'Side heaters', folded: true, fields: [{ kind: 'part', part: 'heaters', keys: ['heaters'] }] },
    {
      label: 'Estimates and method',
      folded: true,
      fields: [
        q('estimates.T_top', 'Top temperature', 'temperature', { none: 'estimated' }),
        q('estimates.T_bottom', 'Bottom temperature', 'temperature', { none: 'estimated' }),
        q('estimates.distillate', 'Distillate flow', 'molar_flow', { none: 'estimated' }),
        q('estimates.bottoms', 'Bottoms flow', 'molar_flow', { none: 'estimated' }),
        q('estimates.reflux_ratio', 'Reflux ratio', 'number', { none: 'estimated' }),
        {
          kind: 'choice',
          key: 'method',
          label: 'Method',
          options: [
            { value: 'auto', label: 'Automatic' },
            { value: 'inside-out', label: 'Inside-out' },
            { value: 'newton', label: 'Naphtali–Sandholm' },
          ],
          standard: 'auto',
        },
      ],
    },
  ],
  shortcut_column: [
    {
      label: 'The split',
      fields: [
        { kind: 'component', key: 'light_key', label: 'Light key' },
        q('recoveries[0]', 'Light key distilled', 'fraction', { hint: '0 to 1' }),
        { kind: 'component', key: 'heavy_key', label: 'Heavy key' },
        q('recoveries[1]', 'Heavy key distilled', 'fraction', { hint: '0 to 1' }),
      ],
    },
    {
      label: 'The column',
      fields: [
        {
          kind: 'oneof',
          label: 'Given by',
          options: [q('reflux_factor', 'Reflux over the least', 'number'), q('reflux_ratio', 'Reflux ratio', 'number')],
        },
        {
          kind: 'choice',
          key: 'condenser',
          label: 'Condenser',
          options: [
            { value: 'total', label: 'Total' },
            { value: 'partial', label: 'Partial' },
          ],
        },
        q('pressure', 'Pressure', 'pressure'),
      ],
    },
  ],
  python: [
    {
      label: 'The class',
      fields: [
        { kind: 'text', key: 'class', label: 'Name', hint: 'as Python registers it' },
        { kind: 'check', key: 'reacts', label: 'Changes the components' },
      ],
    },
    { label: 'Parameters', fields: [{ kind: 'part', part: 'parameters', keys: ['parameters'] }] },
  ],
};

/** Every key a type's form covers, each its table's own: `recoveries` of `recoveries[0]`. */
export function keysOf(type: string): Set<string> {
  const out = new Set<string>();
  const add = (key: string) => out.add(key.replace(/[.[].*/, ''));
  for (const s of forms[type] ?? [])
    for (const f of s.fields)
      if (f.kind === 'part') f.keys.forEach(add);
      else if (f.kind === 'oneof') f.options.forEach((o) => add(o.key));
      else add(f.key);
  return out;
}

// --- Numbers and their units ---

/** The units of what the session's sets don't name, SI's first; US ones first for a set that measures in them. */
const more: Record<'volume' | 'length' | 'density' | 'conductance' | 'amount', { si: string[]; us: string[] }> = {
  volume: { si: ['m^3', 'L'], us: ['ft^3', 'gal'] },
  amount: { si: ['mol', 'kmol'], us: ['lbmol'] },
  length: { si: ['m', 'cm', 'mm'], us: ['ft', 'in'] },
  density: { si: ['kg/m^3', 'g/cm^3'], us: ['lb/ft^3'] },
  conductance: { si: ['kW/K', 'W/K'], us: ['Btu/(h*degF)'] },
};

/** The units a measure may be typed in, the session's own first; none for a plain number. */
export function unitsFor(m: Measure, set: Units, choices: Choices): string[] {
  if (m === 'number' || m === 'fraction') return [];
  if (m === 'volume' || m === 'length' || m === 'density' || m === 'conductance' || m === 'amount') {
    const { si, us } = more[m];
    return /^(ft|gal|bbl)/.test(set.volume_flow) ? [...us, ...si] : [...si, ...us];
  }
  // A difference is typed in the same units as what it's of.
  const of = m === 'temperature_difference' ? 'temperature' : m === 'pressure_difference' ? 'pressure' : m;
  // The same unit written two ways (`degC`, `°C`) is offered once.
  const out: string[] = [];
  for (const u of [set[of], ...(choices[of] ?? [])])
    if (!out.some((o) => displayUnit(o) === displayUnit(u))) out.push(u);
  return out;
}

const numberText = String.raw`[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?`;
const number = new RegExp(`^${numberText}$`);
/** A unit as one word: `m^3`, `Btu/(h*degF)`, `s^-1`; an expression with a sum or a space in it isn't one. */
const quantity = new RegExp(String.raw`^(${numberText})\s*([A-Za-z°µΩ%](?:[^\s+-]|(?<=\^)-)*)$`);

/** What's typed with a typographic minus or spaces round it, as the file writes it. */
const plainly = (s: string): string => s.trim().replace(/−/g, '-');

export const isNumeric = (s: string): boolean => number.test(plainly(s));

/** A value of the file as its field shows it: its number and its unit apart, or its whole text and no unit. */
export function shownQuantity(v: Value | undefined): { text: string; unit: string } {
  const s = text(v);
  const m = quantity.exec(s.trim());
  return m ? { text: m[1] as string, unit: m[2] as string } : { text: s, unit: '' };
}

/**
 * What's typed as the file's value: a number with the field's unit, a plain
 * number where it has none, one typed with a unit of its own as it is, and
 * anything else (an expression) as its text, for the service to read or
 * refuse with why. Null for nothing typed.
 */
export function typedQuantity(typed: string, unit: string, m?: Measure): Value {
  const t = plainly(typed);
  if (t === '') return null;
  // A fraction typed as a percentage, 80% for 0.8, as the file has fractions.
  const percent = m === 'fraction' ? /(.*\S)\s*%$/.exec(t)?.[1] : undefined;
  if (percent && number.test(percent)) return Number((Number(percent) / 100).toPrecision(15));
  if (!number.test(t)) return t;
  return unit ? `${t} ${unit}` : Number(t);
}

/** A fraction as it's written, a number or a percentage; NaN for anything else. */
export function fractionOf(s: string): number {
  const v = typedQuantity(s, '', 'fraction');
  return typeof v === 'number' ? v : NaN;
}

// --- What the file has, and what a field writes ---

/** A key's path: `catalyst.loading` is two names, `recoveries[1]` a name and a place. */
export function pathOf(key: string): (string | number)[] {
  const out: (string | number)[] = [];
  for (const part of key.split('.')) {
    const m = /^([^[]*)((?:\[\d+\])*)$/.exec(part);
    if (!m) return [key];
    out.push(m[1] as string);
    for (const i of (m[2] as string).matchAll(/\d+/g)) out.push(Number(i[0]));
  }
  return out;
}

export function valueAt(table: Value | undefined, path: readonly (string | number)[]): Value | undefined {
  let v: Value | undefined = table;
  for (const k of path) {
    if (Array.isArray(v)) v = typeof k === 'number' ? v[k] : undefined;
    else if (v && typeof v === 'object') v = v[k];
    else return undefined;
  }
  return v;
}

/** Whether the file has a setting: there, and not left `""`. */
export const given = (table: Table | null, key: string): boolean => {
  const v = valueAt(table ?? undefined, pathOf(key));
  return v !== undefined && v !== '';
};

/** A shortcut column's recoveries are two: one given alone leaves the other's place `""`. */
const lengths: Record<string, number> = { recoveries: 2 };

/**
 * A setting written, or taken out with null: in place where its table or
 * list is there, else with a list's other places left `""` or in a table of
 * its own; the last of its table's settings takes the table with it.
 */
export function setOps(
  unit: string,
  table: Table | null,
  key: string | (string | number)[],
  value: Value,
): Operation[] {
  const path = typeof key === 'string' ? pathOf(key) : key;
  const at = (p: (string | number)[]) => ['unit', unit, ...p];
  const set = (p: (string | number)[], v: Value): Operation[] => [{ op: 'set', key: at(p), value: v }];
  if (path.length === 1) return set(path, value);
  const top = path[0] as string;
  const last = path[1] as string | number;
  const holder = valueAt(table ?? undefined, [top]);
  if (typeof last === 'number') {
    const list = Array.isArray(holder) ? [...holder] : [];
    while (list.length < Math.max(lengths[top] ?? 0, last + 1)) list.push('');
    list[last] = value ?? '';
    // A list with nothing left in it is a setting not given.
    if (list.every((x) => x === '')) return Array.isArray(holder) ? set([top], null) : [];
    return Array.isArray(holder) && holder.length === list.length ? set(path, value ?? '') : set([top], list);
  }
  if (!holder || typeof holder !== 'object' || Array.isArray(holder))
    return value === null ? [] : set([top], { [last]: value });
  if (value === null && Object.keys(holder).every((k) => k === last)) return set([top], null);
  return set(path, value);
}

/** Which of a one-of's options the file has, by its place; −1 for none. */
export function chosenOf(f: OneOfField, table: Table | null): number {
  const has = (o: QuantityField | WordOption) => {
    const v = valueAt(table ?? undefined, pathOf(o.key));
    if (v === undefined) return false;
    if (o.kind === 'word') return v === o.value;
    // A key two options share (Ergun's drop, or a drop) is the word's when it holds the word.
    return !f.options.some((w) => (w as Partial<WordOption>).value === v);
  };
  return f.options.findIndex(has);
}

/**
 * A one-of given another way (`to`, or null for none): the others' keys
 * taken out and the new one's place left `""` for its number, so the choice
 * is the file's, in one edit.
 */
export function chooseOps(unit: string, table: Table | null, f: OneOfField, to: number | null): Operation[] {
  const o = f.options[to ?? -1];
  const ops: Operation[] = [];
  const keys = new Set(f.options.map((x) => x.key));
  const inATable = o && pathOf(o.key).length > 1;
  for (const key of keys)
    if (key !== o?.key && valueAt(table ?? undefined, pathOf(key)) !== undefined)
      // The new one goes in their table, so that stays, whatever's left in it.
      ops.push(...(inATable ? [setAt(unit, key, null)] : setOps(unit, table, key, null)));
  if (o) ops.push(...setOps(unit, table, o.key, o.kind === 'word' ? o.value : ''));
  return ops;
}
const setAt = (unit: string, key: string, value: Value): Operation => ({
  op: 'set',
  key: ['unit', unit, ...pathOf(key)],
  value,
});

/**
 * A number written: emptied, what means nothing without it goes too, since
 * the file is refused with a vessel's shape and no volume.
 */
export function writeOps(unit: string, table: Table | null, f: QuantityField, value: Value): Operation[] {
  const gone = (f.holds ?? []).filter((k) => value === null && valueAt(table ?? undefined, pathOf(k)) !== undefined);
  return [...gone.flatMap((k) => setOps(unit, table, k, null)), ...setOps(unit, table, f.key, value)];
}

/** The fields a section shows: what another setting is needed for waits for it. */
export const shownFields = (s: FormSection, table: Table | null): Field[] =>
  !s.after || given(table, s.after) ? s.fields : s.fields.filter((f) => f.kind === 'quantity' && f.key === s.after);

// --- What's still needed ---

/** What the service says a unit still lacks (its diagnostics' `data`): the setting, or the ones any of which would do. */
export interface Lack {
  unit: string;
  key: string;
  one_of: string[];
}

/** Whether a field is one the unit can't solve without yet. */
export function needed(f: Field, lacks: readonly Lack[]): boolean {
  const keys = f.kind === 'part' ? f.keys : f.kind === 'oneof' ? f.options.map((o) => o.key) : [f.key];
  return lacks.some((l) => keys.some((k) => lacksKey(l, k)));
}

/** What an empty field says: what it is left out, but not of one that's wanted, which can't be. */
export const hintOf = (f: QuantityField, need: boolean): string => (need ? undefined : f.none) ?? f.hint ?? '';

/** Whether a lack is of a key, of something inside it, or of the whole list it's in. */
export const lacksKey = (l: Lack, key: string): boolean =>
  l.one_of.includes(key) ||
  l.key === key ||
  l.key.startsWith(`${key}.`) ||
  l.key.startsWith(`${key}[`) ||
  key.startsWith(`${l.key}[`);

/** A label inside a sentence; a name (UA) keeps its capitals. */
const lower = (s: string): string => (/[a-z]/.test(s) ? s.charAt(0).toLowerCase() + s.slice(1) : s);

/** The label of each field of a type a key is on, in the form's order; none for a key it draws in a part. */
function labelsOf(type: string, l: Lack): string[] {
  const out: string[] = [];
  for (const s of forms[type] ?? [])
    for (const f of s.fields)
      if (f.kind === 'oneof')
        // A choice made and left empty is that one alone.
        out.push(...f.options.filter((o) => o.kind === 'quantity' && lacksKey(l, o.key)).map((o) => o.label));
      else if (f.kind !== 'part' && needed(f, [l])) out.push(f.label);
  return [...new Set(out)];
}

const partWords: Partial<Record<string, string>> = {
  fractions: 'how it splits',
  flows: "one outlet's flow",
  reactions: 'a reaction to run',
  conversions: 'a reaction to run',
  specs: 'its specifications',
  condenser: 'its condenser',
  reboiler: 'its reboiler',
  recoveries: "each key's fraction to the distillate",
  'start.mole_fractions': 'what it starts with',
};

/** A lack as something to do, in Messages: "Give expander1 its efficiency." */
export function toDo(l: Lack, type: string, message: string): string {
  const port = portNamed(l.key, type);
  if (port) {
    const words = lower(portLabel(l.key, type));
    return port === 'in' ? `Join ${l.unit}'s ${words} to a stream.` : `Give ${l.unit}'s ${words} a stream.`;
  }
  const words = partWords[l.key];
  if (words && type !== 'python') return `Give ${l.unit} ${words}.`;
  const labels = labelsOf(type, l).map(lower);
  if (labels.length) return `Give ${l.unit} its ${labels.join(', ').replace(/, ([^,]*)$/, ' or $1')}.`;
  return service(l, message);
}
/** The service's own words, of a unit whose name stays as it's written. */
const service = (l: Lack, message: string): string => `${l.unit}: ${message.replace(/\.+$/, '')}.`;

// --- Connections ---

const portWords: Record<string, string> = {
  in: 'Inlet',
  out: 'Outlet',
  hot_in: 'Hot inlet',
  cold_in: 'Cold inlet',
  hot_out: 'Hot outlet',
  cold_out: 'Cold outlet',
  vapour: 'Vapour outlet',
  liquid: 'Liquid outlet',
  light: 'Light liquid outlet',
  heavy: 'Heavy liquid outlet',
  feed: 'Feed',
};

/** A port in words: `in2` is Inlet 2, `hot_in` Hot inlet, a draw's its own name. */
export function portLabel(port: string, type?: string): string {
  if (type === 'column' && port === 'vapour') return 'Vapour distillate';
  const known = portWords[port];
  if (known) return known;
  const m = /^(in|out|feed)(\d+)$/.exec(port);
  if (m) return `${portWords[m[1] as string]} ${m[2]}`;
  const s = port.replace(/_/g, ' ');
  return s.charAt(0).toUpperCase() + s.slice(1);
}

/** Whether a key is one of the port names every type shares, and which side it's on. */
function portNamed(key: string, type: string): 'in' | 'out' | null {
  if (/^(in\d*|hot_in|cold_in|feed\d*)$/.test(key)) return 'in';
  if (/^(out\d*|hot_out|cold_out|vapour|liquid|light|heavy|distillate|bottoms)$/.test(key))
    return keysOf(type).has(key) ? null : 'out';
  return null;
}

/** Something an inlet may be joined to: a stream nothing takes yet, or another unit's open outlet. */
export type Source = { value: string; label: string } & (
  { stream: string; open: null } | { stream: null; open: { node: string; port: string } }
);

/** What an inlet may take: its own stream, every stream no unit takes, and every other unit's open outlet. */
export function sourcesFor(sheet: LoadedSheet, unit: string, port: SheetPort): Source[] {
  const out: Source[] = [];
  const stream = (s: string) => {
    if (s) out.push({ value: `s:${s}`, label: s, stream: s, open: null });
  };
  stream(port.stream);
  for (const f of sheet.feeds) if (!takerOf(sheet, f)) stream(f);
  for (const u of sheet.units)
    // An inlet's own stream is taken, by it.
    for (const p of u.ports) if (!takerOf(sheet, p.stream)) stream(p.stream);
  for (const u of sheet.units)
    for (const p of u.ports)
      if (p.dir === 'out' && !p.stream && u.name !== unit)
        out.push({
          value: `o:${u.name}:${p.name}`,
          label: `${u.name}'s ${lower(portLabel(p.name, u.type))}`,
          stream: null,
          open: { node: `unit:${u.name}`, port: p.name },
        });
  return out;
}

/** An inlet joined to a source, or opened with null. */
export function joinOps(sheet: LoadedSheet, unit: string, port: SheetPort, to: Source | null): Operation[] {
  if (!to) return [connectOp(unit, port, '')];
  if (to.open) return connectOps(sheet, to.open, { node: `unit:${unit}`, port: port.name }) ?? [];
  return [connectOp(unit, port, to.stream)];
}

/** A stream let go of at both its ends: its unit's outlet opened, and the inlet it went to. */
export function disconnectOps(sheet: LoadedSheet, stream: string): Operation[] {
  const from = makerOf(sheet, stream);
  const to = takerOf(sheet, stream);
  return [from, to].filter((x): x is Joined => !!x).map((x) => connectOp(x.unit, x.port, ''));
}

/**
 * An outlet's stream named: an open outlet given one, one renamed at every
 * use, or, with no name, the outlet opened and whatever took it too.
 */
export function outletOps(sheet: LoadedSheet, unit: string, port: SheetPort, name: string): Operation[] {
  const to = name.trim();
  if (to === port.stream) return [];
  if (!to) return disconnectOps(sheet, port.stream);
  if (!port.stream) return [connectOp(unit, port, to)];
  return [{ op: 'rename', kind: 'stream', from: port.stream, to }];
}

/** Which sides of a type may have more ports than it began with, and the fewest each keeps. */
const growing: Record<string, { in?: number; out?: number }> = {
  mixer: { in: 2 },
  splitter: { out: 2 },
  flash_drum: { in: 1 },
  tank: { in: 0 },
  decanter: { in: 1 },
  python: { in: 1, out: 1 },
};

const side = (u: SheetUnit, dir: 'in' | 'out'): SheetPort[] => u.ports.filter((p) => p.dir === dir);

/** Whether a side is a list in the file, all of it: `in = ["a", "b"]`, not `in = "a"` or a key each. */
const isList = (ports: readonly SheetPort[]): boolean => ports.some((p) => p.index !== null);

/** Whether a side may take another port: its type allows it, and the file lists the side in one key. */
export function mayAdd(u: SheetUnit, table: Table | null, dir: 'in' | 'out'): boolean {
  if (u.type === 'column') return dir === 'in';
  if (growing[u.type]?.[dir] === undefined) return false;
  // One outlet's flow, the other taking the rest, is a split in two.
  if (table?.flows !== undefined) return false;
  return side(u, dir).every((p) => p.key === dir);
}

export function mayTake(u: SheetUnit, dir: 'in' | 'out'): boolean {
  const ports = side(u, dir);
  if (u.type === 'column') return dir === 'in' && ports.length > 1;
  const least = growing[u.type]?.[dir] ?? Infinity;
  // A tank may have no inlet, so its only one goes too, listed or not.
  return ports.length > least && (isList(ports) || least === 0);
}

/** Another port on a side, open: the side a list of one more, a split's share or a column feed's stage with it. */
export function addPortOps(u: SheetUnit, table: Table | null, dir: 'in' | 'out'): Operation[] {
  const at = (...k: (string | number)[]) => ['unit', u.name, ...k];
  const ports = side(u, dir);
  const ops: Operation[] = [];
  if (u.type === 'column') {
    const stages = tableAt(table ?? undefined, 'feeds') ?? {};
    let n = Object.keys(stages).length + 1;
    while (stages[`feed${n}`] !== undefined) n++;
    const name = `feed${n}`;
    ops.push({ op: 'set', key: at('feeds', name), value: '' });
    // Its inlets by their own names, or by the list `in`.
    if (ports.every((p) => p.key !== 'in')) return [...ops, { op: 'set', key: at(name), value: '' }];
  }
  ops.push(
    isList(ports)
      ? { op: 'set', key: at(dir, ports.length), value: '' }
      : { op: 'set', key: at(dir), value: [...ports.map((p) => p.stream), ''] },
  );
  if (Array.isArray(table?.fractions)) ops.push({ op: 'set', key: at('fractions', table.fractions.length), value: '' });
  return ops;
}

/** A port taken away with its place in the list, its share or its stage; whatever took its stream opened. */
export function takePortOps(sheet: LoadedSheet, u: SheetUnit, table: Table | null, port: SheetPort): Operation[] {
  const at = (...k: (string | number)[]) => ['unit', u.name, ...k];
  const ops: Operation[] = [];
  const taker = port.dir === 'out' ? takerOf(sheet, port.stream) : null;
  if (taker) ops.push(connectOp(taker.unit, taker.port, ''));
  const i = side(u, port.dir).findIndex((p) => p.name === port.name);
  if (u.type === 'column') ops.push({ op: 'remove', key: at('feeds', port.name) });
  ops.push({ op: 'remove', key: port.index === null ? at(port.key) : at(port.key, port.index) });
  if (Array.isArray(table?.fractions) && i < table.fractions.length)
    ops.push({ op: 'remove', key: at('fractions', i) });
  return ops;
}

// --- Dropping a unit ---

/** The ports each type is put down with, by the keys its table names them by. */
const dropped: Record<string, { in: string[]; out: string[] }> = {
  heat_exchanger: { in: ['hot_in', 'cold_in'], out: ['hot_out', 'cold_out'] },
  flash_drum: { in: ['in'], out: ['vapour', 'liquid'] },
  decanter: { in: ['in'], out: ['vapour', 'light', 'heavy'] },
  column: { in: ['feed'], out: ['distillate', 'bottoms'] },
  shortcut_column: { in: ['feed'], out: ['distillate', 'bottoms'] },
};
const listed: Record<string, { in?: number; out?: number }> = {
  mixer: { in: 2 },
  splitter: { out: 2 },
  component_separator: { out: 2 },
};

/**
 * A new unit's table: its type and its ports, no setting invented (the
 * numbers are the user's). On a stream its first inlet takes it, its first
 * outlet goes on as the stream did (`made`, for whatever took the stream)
 * and its other outlets are new products; a second inlet is open, and so is
 * an exchanger's cold side whole. Off every stream each port is open.
 */
export function newUnit(
  sheet: LoadedSheet,
  type: string,
  stream: string | null,
): { name: string; values: Table; made: string } {
  const name = freshName(sheet, called[type] ?? type);
  const values: Table = { type };
  const put = (dir: 'in' | 'out', streams: (port: string, i: number) => string): string => {
    const keys = dropped[type]?.[dir] ?? [dir];
    const n = listed[type]?.[dir];
    const names = n ? Array.from({ length: n }, (_, i) => `${dir}${i + 1}`) : keys;
    const each = names.map(streams);
    if (n) values[dir] = each;
    else keys.forEach((k, i) => (values[k] = each[i] as string));
    return each[0] as string;
  };
  put('in', (_, i) => (i === 0 ? (stream ?? '') : ''));
  const made = put('out', (port) => (stream && port !== 'cold_out' ? freshOutlet(sheet, name, port) : ''));
  // A column's feed is named with its stage, which the user gives.
  if (type === 'column') values.feeds = { feed: '' };
  return { name, values, made };
}

/** What a new unit is called, with its number, where its type is two words. */
const called: Partial<Record<string, string>> = {
  heat_exchanger: 'exchanger',
  flash_drum: 'drum',
  component_separator: 'separator',
  conversion_reactor: 'reactor',
  equilibrium_reactor: 'reactor',
  gibbs_reactor: 'reactor',
  shortcut_column: 'shortcut',
};

/**
 * A unit of any type put at a cell (the owner's review of 2026-12-23: every
 * one from the palette): its table by `newUnit`, whatever took the stream it's
 * put on now taking its first outlet's. With `whole`, every block's place is
 * written too (D6). Put on the way to a product, the product is its outlet now,
 * and the tag's place is that one's.
 */
export function insertOps(
  sheet: LoadedSheet,
  dr: Drawing,
  type: string,
  stream: string | null,
  at: Cell,
  whole: boolean,
): { name: string; ops: Operation[] } {
  const { name, values, made } = newUnit(sheet, type, stream);
  const ops: Operation[] = [{ op: 'add', table: ['unit', name], values }];
  const taker = stream ? takerOf(sheet, stream) : null;
  if (taker) ops.push(connectOp(taker.unit, taker.port, made));
  const tag = made ? dr.nodes.find((n) => n.kind === 'product' && n.name === stream) : undefined;
  const places = moveOps(dr, new Map(tag ? [[tag.id, { x: tag.x, y: tag.y }]] : []), whole).map((o) =>
    tag && o.stream === stream ? { ...o, stream: made } : o,
  );
  ops.push(...places, { op: 'move', unit: name, at: [at.x, at.y] });
  return { name, ops };
}

/** An outlet's stream's name: the unit's and the port's, numbered if it's taken. */
export function freshOutlet(sheet: LoadedSheet, unit: string, port: string): string {
  const base = `${unit}_${port}`.replace(/[^A-Za-z0-9_]/g, '_');
  const used = new Set([...sheet.feeds, ...sheet.units.flatMap((u) => [u.name, ...u.ports.map((p) => p.stream)])]);
  return used.has(base) ? freshName(sheet, `${base}_`) : base;
}

// --- Parts of a form ---

/** A reaction's equation as it's typeset and as it's read out, or null for one that doesn't read. */
export function equationOf(
  equation: string,
  components: readonly string[],
  compounds: readonly (Compound | Unknown)[],
  both: boolean,
): { latex: string; unicode: string } | null {
  const terms = parseEquation(equation, (s) => components.includes(s));
  if (!terms) return null;
  return { latex: equationLatex(terms, compounds, both), unicode: equationUnicode(terms, compounds, both) };
}

/**
 * A splitter's fractions with one changed: every outlet's place filled, and
 * another's what's left, since they add up to 1. That's the one still empty, or
 * else the last of the others. With two empty, or more than 1 in all, nothing else changes.
 */
export function splitRest(outlets: number, now: readonly Value[], i: number, v: Value): Value[] {
  const next: Value[] = Array.from({ length: outlets }, (_, k) => (k === i ? (v ?? '') : (now[k] ?? '')));
  if (typeof v !== 'number' || !(v >= 0)) return next;
  const others = next.flatMap((_, k) => (k === i ? [] : [k]));
  const empty = others.filter((k) => next[k] === '');
  const to = empty[0] ?? others.at(-1);
  if (to === undefined) return next;
  const given = next.reduce<number>((sum, x, k) => (k === to ? sum : sum + fractionOf(text(x))), 0);
  // NaN with another still empty. Their sum can be a rounding over 1; and 0 has no sign in the file.
  const left = Math.round((1 - given) * 1e12) / 1e12 + 0;
  if (left >= 0) next[to] = left;
  return next;
}

/**
 * What a vessel starts with, as its fields have it, one just changed: every
 * component's place kept, `""` where nothing's typed, and of two components
 * the other's what's left, since they add up to 1. Null once all are empty.
 */
export function startFractions(names: readonly string[], typed: Record<string, string>, changed: string): Table | null {
  const out: Table = {};
  for (const n of names) out[n] = typedQuantity(typed[n] ?? '', '', 'fraction') ?? '';
  if (names.every((n) => out[n] === '')) return null;
  const other = names.length === 2 ? names.find((n) => n !== changed) : undefined;
  const v = out[changed];
  if (other !== undefined && typeof v === 'number' && v >= 0 && v <= 1) out[other] = Number((1 - v).toPrecision(12));
  return out;
}

/** Every key a section's fields write. */
export const sectionKeys = (s: FormSection): string[] =>
  s.fields.flatMap((f) => (f.kind === 'part' ? f.keys : f.kind === 'oneof' ? f.options.map((o) => o.key) : [f.key]));

/** Whether the file has anything a section holds, so that it's shown unfolded. */
export const holds = (s: FormSection, table: Table | null): boolean =>
  sectionKeys(s).some((k) => valueAt(table ?? undefined, pathOf(k)) !== undefined);

/** The file's models by name (`[model.NAME]`, format 6), which a unit may take in place of the flowsheet's. */
export const modelNames = (values: Table | null): string[] =>
  Object.entries(tableAt(values ?? undefined, 'model') ?? {})
    .filter(([, v]) => {
      const t = tableAt(v);
      return !!t && (t.equation !== undefined || t.liquid !== undefined);
    })
    .map(([name]) => name);
