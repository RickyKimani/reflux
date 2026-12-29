import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, test } from 'vitest';
import type { Operation, Table, Value } from '../src/lib/basis';
import {
  alike,
  amountText,
  blank,
  clash,
  diffOps,
  draftOps,
  finds,
  freshPlan,
  gridWords,
  inputAt,
  inputGroups,
  inputName,
  inputUnits,
  inputWords,
  joinEquation,
  listed,
  needs,
  newAxis,
  newBounded,
  newDraft,
  newEquation,
  offered,
  planWords,
  pointsOf,
  readDraft,
  refusedAt,
  renameOutput,
  splitEquation,
  stepWords,
  summary,
  tableOf,
  type BestDraft,
  type Draft,
  type Input,
  type PlanKind,
  type SpecDraft,
  type StudyDraft,
  unitOf,
  useOps,
  withAmount,
  withInput,
  withoutOutput,
  withText,
  withUnit,
} from '../src/lib/planform';
import { setNamed } from '../src/lib/units';
import { must } from './must';

const fixture = <T>(name: string): T =>
  JSON.parse(readFileSync(fileURLToPath(new URL(`fixtures/${name}.json`, import.meta.url)), 'utf8')) as T;

const input = (key: string, text: string, more: Partial<Input> = {}): Input => ({
  key,
  path: key.split('.').slice(2).join('.'),
  text,
  value: 1,
  unit: 'K',
  quantity: 'temperature',
  shown: { value: 1, unit: 'K' },
  why: '',
  spec: '',
  found: null,
  still: '',
  controller: '',
  ...more,
});
const cooler = input('unit.cooler.outlet_T', '230 K');
const heater = input('unit.heater.outlet_T', '50 degC');
const valve = input('unit.valve.outlet_P', '5 bar', { unit: 'Pa', quantity: 'pressure' });
const split = input('unit.split.fractions[0]', '0.5', { unit: '', quantity: 'fraction' });

/** The file after some edits, near enough as reflux/edit makes them. */
function after(file: Table, ops: readonly Operation[]): Table {
  const out = structuredClone(file);
  const holder = (path: (string | number)[]) =>
    path.reduce<Value>((v, k) => (v as Record<string, Value>)[k as string] as Value, out) as Record<string, Value>;
  for (const o of ops) {
    if (o.op === 'add') {
      const [kind, name] = o.table as [string, string];
      (out[kind] ??= {} as Table) as Table;
      (out[kind] as Table)[name] = o.values as Value;
    } else if (o.op === 'set') {
      const path = o.key as (string | number)[];
      const h = holder(path.slice(0, -1));
      const last = path.at(-1) as string;
      // A row goes after the last, or where one is.
      if (Array.isArray(h)) expect(Number(last)).toBeLessThanOrEqual(h.length);
      h[last] = o.value as Value;
    } else if (o.op === 'remove') {
      const path = o.key as (string | number)[];
      const h = holder(path.slice(0, -1));
      const last = path.at(-1) as string;
      expect(Object.hasOwn(h, last), JSON.stringify(path)).toBe(true);
      if (Array.isArray(h)) h.splice(Number(last), 1);
      else Reflect.deleteProperty(h, last);
    } else if (o.op === 'rename') {
      const rekey = (t: Table) =>
        Object.fromEntries(Object.entries(t).map(([k, v]) => [k === o.from ? (o.to as string) : k, v]));
      if (o.kind === 'output') {
        const s = holder(['study', o.study as string]);
        s.report = rekey(s.report as Table);
        const d = s.sensitivities as Table | undefined;
        if (d) d.outputs = (d.outputs as string[]).map((x) => (x === o.from ? (o.to as string) : x));
      } else out[o.kind as string] = rekey(out[o.kind as string] as Table);
    } else throw new Error(o.op);
  }
  return out;
}

const spec: Table = { vary: 'unit.valve.outlet_P', between: ['1 bar', '20 bar'], until: 'product.y[CH4] = 0.02' };
const study: Table = {
  vary: [
    { key: 'unit.cooler.outlet_T', from: '220 K', to: '240 K', points: 5 },
    { key: 'unit.valve.outlet_P', values: ['2 bar', '5 bar', '8 bar'] },
  ],
  report: { duty: 'cooler.duty', methane: 'gas.n[CH4]' },
  sensitivities: { outputs: ['duty'], inputs: ['unit.cooler.outlet_T'] },
  chunk: 4,
};
const best: Table = {
  vary: [
    { key: 'unit.cooler.outlet_T', between: ['200 K', '260 K'], start: '220 K' },
    { key: 'unit.valve.outlet_P', between: ['2 bar', '10 bar'] },
  ],
  maximize: 'gas.n[CH4]',
  subject_to: ['cooler.duty >= -650 kW', '(gas.T in degC) <= 25'],
};
const monday: Table = {
  readings: [
    { of: 'feed.F', value: '102 mol/s', error: '1.5 mol/s' },
    { of: 'gas.F', value: '67.7 mol/s', error: '2 %' },
    { of: 'cold.T', value: '-41.6 degC', error: '0.5 degC', use: false },
  ],
  vary: [{ key: 'feed.feed.flow' }, { key: 'unit.cooler.outlet_T', least: '200 K', most: '260 K' }],
};
const pressure: Table = {
  reads: 'drum.P',
  set_point: '10 bar',
  moves: 'unit.valve.opening',
  action: 'direct',
  between: [0.1, 0.9],
  range: ['0 bar', '20 bar'],
  gain: 4,
  integral_time: '60 s',
  derivative_time: '5 s',
  lag: '2 s',
};
const turndown: Table = {
  lasts: '30 min',
  every: '1 min',
  from: 'start',
  changes: [
    { at: '5 min', set: 'controller.pressure.set_point', to: '12 bar' },
    { at: '15 min', set: 'feed.feed.flow', to: '12 mol/s', over: '2 min' },
  ],
  record: { gas: 'gas.F', split: 'fuel.F/(fuel.F + product.F)' },
  tol: 1e-7,
};
const all: [PlanKind, Table][] = [
  ['spec', spec],
  ['study', study],
  ['optimize', best],
  ['reconcile', monday],
  ['controller', pressure],
  ['dynamic', turndown],
];

describe('held to the service', () => {
  test('every key the readers ask for is in a form', () => {
    const keys = fixture<Record<PlanKind, string[]>>('plan_keys');
    const paths = (v: Value, at = ''): string[] => {
      if (Array.isArray(v)) return v.some((x) => typeof x === 'object') ? v.flatMap((x) => paths(x, `${at}[]`)) : [at];
      if (v && typeof v === 'object') return Object.entries(v).flatMap(([k, x]) => paths(x, at ? `${at}.${k}` : k));
      return [at];
    };
    const written = (ds: Draft[]) => new Set(ds.flatMap((d) => paths(tableOf(d))));
    const mine: Record<PlanKind, Set<string>> = {
      spec: written([readDraft('spec', 'x', spec)]),
      study: written([readDraft('study', 'x', study)]),
      optimize: written([
        readDraft('optimize', 'x', best),
        { ...(readDraft('optimize', 'x', best) as BestDraft), goal: 'minimize' },
      ]),
      reconcile: written([readDraft('reconcile', 'x', monday)]),
      controller: written([readDraft('controller', 'x', pressure)]),
      dynamic: written([readDraft('dynamic', 'x', turndown)]),
    };
    const kinds = Object.keys(planWords) as PlanKind[];
    expect(Object.keys(keys).sort()).toEqual([...kinds].sort());
    for (const kind of kinds) {
      const got = [...mine[kind]].map((k) => k.replace(/^(report|record)\..*/, '$1.x'));
      const holders = ['report', 'sensitivities', 'changes', 'record'];
      const want = must(keys[kind]).filter((k) => !holders.includes(k));
      expect([...new Set(got)].sort(), kind).toEqual(want.sort());
    }
  });

  test("an equation is taken apart as the service takes it, and written back to one that's the same", () => {
    interface Case {
      equation: string;
      reads: boolean;
      relation: string;
      left: string;
      right: string;
      target: { text: string; number: string; unit: string } | null;
    }
    const cases = fixture<Case[]>('equations');
    expect(cases.length).toBeGreaterThan(15);
    for (const c of cases.filter((x) => x.reads)) {
      const e = must(splitEquation(c.equation));
      expect(e.relation, c.equation).toBe(c.relation);
      if (c.target) expect({ text: e.text, number: e.limit.text, unit: e.limit.unit }, c.equation).toEqual(c.target);
      else expect([e.text, e.limit.text, e.limit.unit], c.equation).toEqual([c.left, c.right, '']);
      expect(splitEquation(joinEquation(e)), c.equation).toEqual(
        // A number is written back as the number it is.
        { ...e, limit: { ...e.limit, text: c.target && !e.limit.unit ? String(Number(e.limit.text)) : e.limit.text } },
      );
    }
  });

  test("every input of every flowsheet has its words, none the file's own key", () => {
    const each = fixture<{ type: string; path: string; text: string; quantity: string; unit: string }[]>('inputs');
    const table: Table = { specs: ['reflux_ratio = 3', 'distillate.F = 60 mol/s'] };
    const said = each.map((i) => `${i.type} ${i.path}: ${inputWords(i.type, i.path, table)}`);
    expect(said).toMatchSnapshot();
    for (const i of each) {
      const w = inputWords(i.type, i.path, table);
      expect(w, i.path).not.toMatch(/_|\[|undefined|NaN/);
      // Each may be typed in the unit the file has it in, and a plain number in none.
      const units = inputUnits(input('unit.x.y', i.text, { quantity: i.quantity, unit: i.unit }), si, {});
      const own = unitOf(input('unit.x.y', i.text));
      expect(own ? units.length > 0 : i.unit === '', `${i.path} ${i.text}`).toBe(true);
    }
  });
});

const si = setNamed('SI', []).units;
const engineering = setNamed('engineering', []).units;

describe('inputs', () => {
  const groups = inputGroups({
    feeds: [{ name: 'gas', inputs: [input('feed.gas.T', '300 K')] }],
    units: [{ name: 'valve', type: 'valve', inputs: [valve] }],
  });
  test('found by key, and named by their form', () => {
    expect(groups.map((g) => g.type)).toEqual(['feed', 'valve']);
    expect(inputGroups({ feeds: null, units: null })).toEqual([]);
    expect(inputAt(groups, 'unit.valve.outlet_P')?.of.name).toBe('valve');
    expect(inputAt(groups, 'unit.valve.delta_P')).toBeNull();
    expect(inputName(groups, 'unit.valve.outlet_P')).toBe('valve: outlet pressure');
    expect(inputName(groups, 'feed.gas.T')).toBe('gas: temperature');
    expect(inputName(groups, 'unit.gone.T')).toBe('unit.gone.T');
  });
  test('in words the snapshot has no case of', () => {
    expect(inputWords('feed', 'H')).toBe('Molar enthalpy');
    expect(inputWords('feed', 'mass_flows.water')).toBe('Mass flow of water');
    expect(inputWords('gone', 'new_key')).toBe('New key');
    expect(inputWords('heat_exchanger', 'UA')).toBe('UA');
    const ua = inputGroups({
      feeds: null,
      units: [{ name: 'x', type: 'heat_exchanger', inputs: [input('unit.x.UA', '5 kW/K')] }],
    });
    expect(inputName(ua, 'unit.x.UA')).toBe('x: UA');
    const own = inputGroups({
      feeds: null,
      units: [
        { name: 'x', type: 'python', inputs: [input('unit.x.parameters.UAmin', '5')] },
        { name: 'c', type: 'column', inputs: [input('unit.c.specs[0]', '2')] },
      ],
    });
    expect(inputName(own, 'unit.x.parameters.UAmin')).toBe('x: UAmin');
    // A column's by its own table, its specification's equation there.
    const file: Table = { unit: { c: { specs: ['reflux_ratio = 2'] }, x: {} } };
    expect(inputName(own, 'unit.c.specs[0]', file)).toBe('c: reflux ratio');
    expect(inputName(own, 'unit.c.specs[0]')).toBe('c: specification 1');
    expect(inputWords('column', 'draws[0].flow')).toBe('Side draw 1’s flow');
    expect(inputWords('column', 'heaters[1].duty')).toBe('Side heater 2’s duty');
    expect(inputWords('column', 'stages[1]')).toBe('Stages 2');
    expect(inputWords('column', 'estimates.T_top')).toBe('Top temperature');
    expect(inputWords('python', 'parameters.k0')).toBe('k0');
    expect(inputWords('feed', 'new_key')).toBe('New key');
    expect(inputWords('valve', 'new_key')).toBe('New key');
    expect(inputWords('shortcut_column', 'new_key')).toBe('New key');
    expect(inputWords('shortcut_column', 'recoveries[0]')).toBe('Light key to the distillate');
    expect(inputWords('shortcut_column', 'recoveries[1]')).toBe('Heavy key to the distillate');
    const col = (equation: string) => inputWords('column', 'specs[0]', { specs: [equation] });
    expect(col('boilup_ratio = 2')).toBe('Boil-up ratio');
    expect(col('distillate.F = 3 mol/s')).toBe('Distillate flow');
    expect(col('bottoms.x[propane] = 0.01')).toBe('Bottoms fraction of propane');
    expect(col('distillate.n[propane] = 0.99*feeds.n[propane]')).toBe('Distillate recovery of propane');
    expect(col('stage5.T = 320 K')).toBe('Temperature of stage 5');
    expect(col('condenser.duty = -5 kW')).toBe('Condenser duty');
    expect(col('reboiler.duty = 5 kW')).toBe('Reboiler duty');
    expect(col('stage2.T - stage1.T = 4 K')).toBe('Specification stage2.T - stage1.T');
    expect(inputWords('column', 'specs[1]')).toBe('Specification 2');
  });
  test('typed in the units of what they measure, the one the file has among them', () => {
    const choices = { temperature: ['K', 'degC', 'degF'], pressure: ['Pa', 'bar'] };
    expect(inputUnits(null, si, choices)).toEqual([]);
    expect(inputUnits(cooler, engineering, choices)).toEqual(['degC', 'K', 'degF']);
    expect(inputUnits(valve, si, { pressure: ['bar'] })).toEqual(['Pa', 'bar']);
    expect(inputUnits(input('unit.x.P', '5 atm', { quantity: 'pressure' }), si, choices)).toEqual(['atm', 'Pa', 'bar']);
    expect(inputUnits(input('unit.x.dT', '5 K', { quantity: 'temperature_difference' }), si, choices)).toEqual([
      'K',
      'degC',
      'degF',
    ]);
    const of = (text: string, unit: string) => inputUnits(input('unit.x.y', text, { quantity: '', unit }), si, {});
    expect(of('1 m^3', 'm^3')).toEqual(['m^3', 'L', 'ft^3', 'gal']);
    expect(of('2 mm', 'm')).toContain('mm');
    expect(of('3 kg/m^3', 'kg/m^3')).toContain('g/cm^3');
    expect(of('60 mol/s', 'mol/s')).toEqual(['mol/s']);
    expect(of('60 kW/K', 'kg*m^2/(s^3*K)')).toContain('kW/K');
    // In the session's own set, and those US ones for a set that measures in them.
    const field = (text: string, unit: string) =>
      inputUnits(input('unit.x.y', text, { quantity: '', unit }), setNamed('field', []).units, {});
    expect(field('5 mol/s', 'mol/s')).toEqual(['mol/s', 'lbmol/h']);
    expect(field('5 Pa', 'Pa')).toEqual(['Pa', 'psi']);
    expect(field('5 W', 'W')).toEqual(['W', 'Btu/h']);
    expect(field('5 m', 'm')).toEqual(['ft', 'in', 'm', 'cm', 'mm']);
    expect(field('5 kW/K', 'kg*m^2/(s^3*K)')).toEqual(['Btu/(h*degF)', 'kW/K', 'W/K']);
    // A column's temperature is in an equation, which takes no unit with an offset.
    const stage = input('unit.c.specs[1]', '350 K', { quantity: '' });
    expect(inputUnits(stage, engineering, { temperature: ['K', 'degC', '°F', 'R'] })).toEqual(['K', 'R']);
    expect(of('3', '')).toEqual([]);
    expect(of('3 A', 'A')).toEqual(['A']);
    expect(inputUnits(split, si, {})).toEqual([]);
    expect(inputUnits(input('unit.x.f', '50 %', { quantity: 'fraction', unit: '' }), engineering, {})).toEqual(['%']);
  });
  test('a unit offered once, however it is written', () => {
    expect(offered(['degC', '°C', 'K'], '°C')).toEqual(['degC', 'K']);
    expect(offered(['degC'], 'K')).toEqual(['K', 'degC']);
    expect(offered(['degC'], '')).toEqual(['degC']);
  });
  test('alike where they measure the same', () => {
    expect(alike(cooler, heater)).toBe(true);
    expect(alike(cooler, valve)).toBe(false);
    expect(alike(cooler, { ...cooler, unit: 'R' })).toBe(false);
    expect(alike(cooler, { ...cooler, quantity: 'temperature_difference' })).toBe(false);
    expect(alike(null, valve)).toBe(false);
    expect(alike(valve, null)).toBe(false);
  });
});

describe('equations', () => {
  test('a number on a scale with a zero of its own is read on it, only where one variable is', () => {
    const e = { text: 'product.T', relation: '=' as const, limit: { text: '25', unit: 'degC' } };
    expect(joinEquation(e)).toBe('(product.T in degC) = 25');
    expect(joinEquation({ ...e, limit: { text: '−5.0', unit: '°F' } })).toBe('(product.T in °F) = -5');
    expect(joinEquation({ ...e, text: "'let down'.P", limit: { text: '1', unit: 'barg' } })).toBe(
      "('let down'.P in barg) = 1",
    );
    expect(joinEquation({ ...e, text: 'a.T - b.T', limit: { text: '5', unit: 'K' } })).toBe('a.T - b.T = 5 K');
    expect(joinEquation({ ...e, text: 'a.T + b.T', limit: { text: '5', unit: 'degC' } })).toBe('a.T + b.T = 5 degC');
    expect(joinEquation({ ...e, limit: { text: '300', unit: 'K' } })).toBe('product.T = 300 K');
    expect(joinEquation({ ...e, limit: { text: 'gas.T + 5 K', unit: 'K' } })).toBe('product.T = gas.T + 5 K');
    expect(joinEquation({ ...e, text: ' product.T ', limit: { text: '300', unit: 'K' } })).toBe('product.T = 300 K');
    for (const unit of ['mbarg', 'psigs', 'degC/s'])
      expect(joinEquation({ ...e, limit: { text: '3', unit } })).toBe(`product.T = 3 ${unit}`);
    expect(joinEquation({ ...e, relation: '>=', limit: { text: '0.50', unit: '' } })).toBe('product.T >= 0.5');
  });
  test("what isn't one", () => {
    expect(splitEquation('product.T')).toBeNull();
    expect(splitEquation('product.T < 5 K')).toBeNull();
    expect(splitEquation('product.T > 5 K')).toBeNull();
    expect(splitEquation("'a.T = 5 K")).toBeNull();
    const parts = (q: string) => {
      const x = must(splitEquation(q));
      return [x.text, x.relation, x.limit.text, x.limit.unit];
    };
    expect(parts('a.F≤5 mol/s')).toEqual(['a.F', '<=', '5', 'mol/s']);
    expect(parts('a.F ≥ 5 mol/s')).toEqual(['a.F', '>=', '5', 'mol/s']);
    expect(parts('a.F\n >= b.F\n + c.F')).toEqual(['a.F', '>=', 'b.F\n + c.F', '']);
    // A scale read whole, however it's spaced, and only where the number has no unit of its own.
    expect(parts('( gas.T   in   degC ) = 25')).toEqual(['gas.T', '=', '25', 'degC']);
    for (const left of ['2*(gas.T in degC)', '(gas.T in degC)*2', '(gas.T in K)', '(gas.duty in degC)'])
      expect(parts(`${left} = 25`)).toEqual([left, '=', '25', '']);
    expect(parts('(gas.T in degC) = 25 K')).toEqual(['(gas.T in degC)', '=', '25', 'K']);
    // Only a number in brackets of its own is one.
    expect(parts('a.F = (5 mol/s)')).toEqual(['a.F', '=', '5', 'mol/s']);
    expect(parts('a.y = 2*(3)')).toEqual(['a.y', '=', '2*(3)', '']);
    expect(parts('a.y = (3)*2')).toEqual(['a.y', '=', '(3)*2', '']);
    expect(parts('a.F = +1e+5 mol/s')).toEqual(['a.F', '=', '1e+5', 'mol/s']);
    expect(parts('a.F = 1e+5 mol/s')).toEqual(['a.F', '=', '1e+5', 'mol/s']);
    expect(splitEquation("'a=b'.T = 5 K")).toEqual({ text: "'a=b'.T", relation: '=', limit: { text: '5', unit: 'K' } });
    expect(splitEquation('')).toBeNull();
    // Not in the file's hands, but shown as it is.
    expect((readDraft('spec', 'x', { ...spec, until: 'product.T' }) as SpecDraft).until).toEqual({
      text: 'product.T',
      relation: '=',
      limit: blank,
    });
  });
});

describe("the file's own, as a form shows it", () => {
  test.each(all)('%s read and written back is the same table, and no edit', (kind, t) => {
    const d = readDraft(kind, 'x', t);
    expect(tableOf(d)).toEqual(t);
    expect(needs(d)).toEqual([]);
    expect(clash(d)).toBeNull();
    expect(draftOps('x', t, d)).toEqual([]);
  });
  test("a draft's spaces and what it leaves empty aren't the file's", () => {
    const s = readDraft('study', 'x', study) as StudyDraft;
    const spaced = { ...s, report: [{ name: ' duty ', text: ' cooler.duty ' }], chunk: ' ', of: [], by: [] };
    expect(tableOf(spaced)).toEqual({ vary: study.vary, report: { duty: 'cooler.duty' } });
    const b = readDraft('optimize', 'x', best) as BestDraft;
    const one = { ...newBounded('k', 'K'), lo: { text: '1', unit: 'K' }, hi: { text: '2', unit: 'K' } };
    const bare = { ...b, vary: [{ ...one, start: { text: ' ', unit: 'K' } }], text: ' a.F ', under: [] };
    expect(tableOf(bare)).toEqual({ vary: [{ key: 'k', between: ['1 K', '2 K'] }], maximize: 'a.F' });
  });
  test('its fields', () => {
    expect(readDraft('spec', 'x', spec)).toEqual({
      kind: 'spec',
      name: 'x',
      vary: 'unit.valve.outlet_P',
      lo: { text: '1', unit: 'bar' },
      hi: { text: '20', unit: 'bar' },
      until: { text: 'product.y[CH4]', relation: '=', limit: { text: '0.02', unit: '' } },
    });
    const s = readDraft('study', 'x', study) as StudyDraft;
    expect(s.vary[0]).toEqual({
      key: 'unit.cooler.outlet_T',
      mode: 'range',
      from: { text: '220', unit: 'K' },
      to: { text: '240', unit: 'K' },
      points: '5',
      list: { text: '', unit: 'K' },
    });
    expect(s.vary[1]).toMatchObject({ mode: 'list', list: { text: '2, 5, 8', unit: 'bar' }, from: { unit: 'bar' } });
    expect(s.of).toEqual(['duty']);
    expect(s.chunk).toBe('4');
    const b = readDraft('optimize', 'x', best) as BestDraft;
    expect(b.goal).toBe('maximize');
    expect(b.vary.map((v) => v.start)).toEqual([
      { text: '220', unit: 'K' },
      { text: '', unit: 'bar' },
    ]);
    expect(b.under[1]).toEqual({ text: 'gas.T', relation: '<=', limit: { text: '25', unit: 'degC' } });
    expect((readDraft('optimize', 'x', { vary: [], minimize: 'a.F' }) as BestDraft).goal).toBe('minimize');
  });
  test('values in different units keep them', () => {
    const t = { ...study, vary: [{ key: 'unit.cooler.outlet_T', values: ['-20 degC', '260 K'] }] };
    const d = readDraft('study', 'x', t) as StudyDraft;
    expect(d.vary[0]?.list).toEqual({ text: '-20 degC, 260 K', unit: 'degC' });
    expect(tableOf(d)).toEqual(t);
    const mixed = { ...spec, between: ['-20 degC', '260 K'] };
    expect(tableOf(readDraft('spec', 'x', mixed))).toEqual(mixed);
    // A value that's an expression is shown whole too.
    const plain = { ...study, vary: [{ key: 'unit.split.fractions[0]', values: [0.1, 0.2] }] };
    expect((readDraft('study', 'x', plain) as StudyDraft).vary[0]?.list.text).toBe('0.1, 0.2');
    expect(tableOf(readDraft('study', 'x', plain))).toEqual(plain);
  });
  test('a table with things missing or of another kind is shown, not lost to a crash', () => {
    for (const kind of ['spec', 'study', 'optimize'] as const)
      for (const t of [{}, { vary: 3, report: 3, between: 3, sensitivities: 3, subject_to: 3 }, { vary: [3, null] }])
        expect(needs(readDraft(kind, 'x', t as Table)).length).toBeGreaterThan(0);
  });
});

describe('what is still to give', () => {
  test('a new one, in its order', () => {
    expect(needs(newDraft('spec', 'spec1'))).toEqual(['vary', 'lo', 'hi', 'until', 'equals']);
    expect(needs(newDraft('spec', ' ', valve))).toEqual(['name', 'lo', 'hi', 'until', 'equals']);
    expect(needs(newDraft('study', 'study1'))).toEqual([
      'vary.0',
      'vary.0.from',
      'vary.0.to',
      'vary.0.points',
      'report.0.name',
      'report.0.text',
    ]);
    expect(needs(newDraft('optimize', 'o'))).toEqual(['vary.0', 'vary.0.lo', 'vary.0.hi', 'text']);
  });
  test('a new one, empty', () => {
    const none = { text: '', unit: '' };
    expect(blank).toEqual(none);
    expect(newAxis()).toEqual({ key: '', mode: 'range', from: none, to: none, points: '', list: none });
    expect(newBounded()).toEqual({ key: '', lo: none, hi: none, start: none });
    expect(newEquation()).toEqual({ text: '', relation: '<=', limit: none });
    const until = { text: '', relation: '=', limit: none };
    expect(newDraft('spec', 's')).toEqual({ kind: 'spec', name: 's', vary: '', lo: none, hi: none, until });
    const report = [{ name: '', text: '' }];
    expect(newDraft('study', 's')).toEqual({
      kind: 'study',
      name: 's',
      vary: [newAxis()],
      report,
      of: [],
      by: [],
      chunk: '',
    });
    expect(newDraft('optimize', 's')).toEqual({
      kind: 'optimize',
      name: 's',
      vary: [newBounded()],
      goal: 'maximize',
      text: '',
      under: [],
    });
  });
  test('begun from an input, in the unit the file has it in', () => {
    expect(newDraft('spec', 's', valve).lo).toEqual({ text: '', unit: 'bar' });
    expect(newDraft('study', 's', valve).vary[0]).toEqual(newAxis(valve.key, 'bar'));
    expect(newDraft('optimize', 's', valve).vary[0]).toEqual(newBounded(valve.key, 'bar'));
    expect(newDraft('optimize', 's').goal).toBe('maximize');
  });
  test('a list, a constraint and the derivatives', () => {
    const s = readDraft('study', 'x', study) as StudyDraft;
    const list = { ...must(s.vary[1]), list: { text: ' , ', unit: 'bar' } };
    expect(needs({ ...s, vary: [must(s.vary[0]), list] })).toEqual(['vary.1.list']);
    expect(needs({ ...s, by: [] })).toEqual(['by']);
    expect(needs({ ...s, of: [] })).toEqual(['of']);
    expect(needs({ ...s, of: [], by: [] })).toEqual([]);
    expect(needs({ ...s, vary: [], report: [] })).toEqual(['vary.0', 'report.0.name', 'by'].slice(0, 2));
    const b = readDraft('optimize', 'x', best) as BestDraft;
    expect(needs({ ...b, under: [newEquation()] })).toEqual(['under.0.text', 'under.0.limit']);
  });
  test('two that clash', () => {
    const s = readDraft('study', 'x', study) as StudyDraft;
    expect(clash({ ...s, report: [...s.report, { name: ' duty', text: 'a.F' }] })).toEqual({
      at: 'report.2.name',
      why: "There's already an output called duty.",
    });
    expect(clash({ ...s, vary: [must(s.vary[0]), must(s.vary[0])] })).toEqual({
      at: 'vary.1',
      why: 'It is varied already.',
    });
    expect(
      clash({
        ...s,
        vary: [newAxis(), newAxis()],
        report: [
          { name: '', text: '' },
          { name: '', text: '' },
        ],
      }),
    ).toBeNull();
    const b = readDraft('optimize', 'x', best) as BestDraft;
    expect(clash({ ...b, vary: [...b.vary, must(b.vary[0])] })?.at).toBe('vary.2');
    expect(clash(readDraft('spec', 'x', spec))).toBeNull();
  });
});

describe('the edits', () => {
  test.each(all)('a new %s is one table', (kind, t) => {
    const d = { ...readDraft(kind, 'x', t), name: ' my name ' };
    expect(draftOps('', null, d)).toEqual([{ op: 'add', table: [kind, 'my name'], values: t }]);
  });
  test('one field changed is that value alone', () => {
    const d = readDraft('spec', 'x', spec) as SpecDraft;
    expect(draftOps('x', spec, { ...d, hi: { text: '25', unit: 'bar' } })).toEqual([
      { op: 'set', key: ['spec', 'x', 'between', 1], value: '25 bar' },
    ]);
    const s = readDraft('study', 'x', study) as StudyDraft;
    expect(draftOps('x', study, { ...s, chunk: '' })).toEqual([{ op: 'remove', key: ['study', 'x', 'chunk'] }]);
    expect(draftOps('x', study, { ...s, of: [], by: [] })).toEqual([
      { op: 'remove', key: ['study', 'x', 'sensitivities'] },
    ]);
    const list = { ...must(s.vary[0]), mode: 'list' as const, list: { text: '220; 230', unit: 'K' } };
    expect(draftOps('x', study, { ...s, vary: [list, must(s.vary[1])] })).toEqual([
      { op: 'remove', key: ['study', 'x', 'vary', 0, 'from'] },
      { op: 'remove', key: ['study', 'x', 'vary', 0, 'to'] },
      { op: 'remove', key: ['study', 'x', 'vary', 0, 'points'] },
      { op: 'set', key: ['study', 'x', 'vary', 0, 'values'], value: ['220 K', '230 K'] },
    ]);
  });
  test('a row out of the middle is taken out, and the rest not touched', () => {
    expect(diffOps(['a'], ['x', 'y', 'z'], ['x', 'z'])).toEqual([{ op: 'remove', key: ['a', 1] }]);
    expect(diffOps(['a'], ['x', 'y', 'z'], [])).toEqual([
      { op: 'remove', key: ['a', 2] },
      { op: 'remove', key: ['a', 1] },
      { op: 'remove', key: ['a', 0] },
    ]);
    expect(diffOps(['a'], ['x'], ['x', 'y', 'z'])).toEqual([
      { op: 'set', key: ['a', 1], value: 'y' },
      { op: 'set', key: ['a', 2], value: 'z' },
    ]);
    // One can't be put between two: the list whole.
    expect(diffOps(['a'], ['x', 'z'], ['x', 'y', 'z'])).toEqual([{ op: 'set', key: ['a'], value: ['x', 'y', 'z'] }]);
    expect(diffOps(['a'], { b: 1 }, ['x'])).toEqual([{ op: 'set', key: ['a'], value: ['x'] }]);
    expect(diffOps(['a'], { b: 1, c: 2 }, { b: 1 })).toEqual([{ op: 'remove', key: ['a', 'c'] }]);
    expect(diffOps(['a'], { b: 1 }, { c: 1 })).toEqual([
      { op: 'remove', key: ['a', 'b'] },
      { op: 'set', key: ['a', 'c'], value: 1 },
    ]);
  });
  test('a name changed is a rename, its uses with it', () => {
    const s = readDraft('study', 'x', study) as StudyDraft;
    const d = { ...renameOutput(s, 0, 'heat'), name: 'map' };
    expect(d.of).toEqual(['heat']);
    expect(draftOps('x', study, d)).toEqual([
      { op: 'rename', kind: 'output', study: 'x', from: 'duty', to: 'heat' },
      { op: 'rename', kind: 'study', from: 'x', to: 'map' },
    ]);
    // One of two that have derivatives: the other's name stays.
    const two = { ...study, sensitivities: { outputs: ['duty', 'methane'], inputs: ['unit.cooler.outlet_T'] } };
    const t = readDraft('study', 'x', two) as StudyDraft;
    expect(draftOps('x', two, renameOutput(t, 0, ' heat '))).toEqual([
      { op: 'rename', kind: 'output', study: 'x', from: 'duty', to: 'heat' },
    ]);
    // A name taken by another is not a rename; the clash is said before it's sent.
    const swapped = { ...s, report: [must(s.report[1]), must(s.report[0])] };
    expect(draftOps('x', study, swapped).filter((o) => o.op === 'rename')).toEqual([]);
  });

  test('from any one to any other, the edits make the file say what the form does', () => {
    // A thousand pairs, seeded.
    let seed = 1;
    const rnd = (n: number) => {
      seed = (seed * 48271) % 2147483647;
      return seed % n;
    };
    const pick = <T>(xs: readonly T[]): T => must(xs[rnd(xs.length)]);
    const amount = () => ({ text: String(1 + rnd(9)), unit: pick(['K', 'bar', '']) });
    const some = <T>(least: number, make: (i: number) => T) =>
      Array.from({ length: least + rnd(4) }, (_, i) => make(i));
    const equation = () => ({
      text: pick(['gas.F', 'a.duty']),
      relation: pick(['<=', '=', '>='] as const),
      limit: amount(),
    });
    const make = (kind: 'spec' | 'study' | 'optimize'): Draft => {
      if (kind === 'spec') {
        const until = { ...equation(), relation: '=' as const };
        return { kind, name: 'x', vary: pick(['a', 'b']), lo: amount(), hi: amount(), until };
      }
      if (kind === 'study') {
        const report = some(1, (i) => ({ name: `${pick(['p', 'q'])}${i}`, text: pick(['gas.F', 'a.T']) }));
        const vary = some(1, (i) => {
          const range = { points: String(1 + rnd(9)), from: amount(), to: amount(), list: blank };
          const list = { points: '', from: blank, to: blank, list: { text: some(1, () => '3').join(), unit: 'K' } };
          return rnd(2)
            ? { key: `k${i}`, mode: 'range' as const, ...range }
            : { key: `k${i}`, mode: 'list' as const, ...list };
        });
        const on = rnd(2) === 1;
        const of = on ? [must(report[0]).name] : [];
        return { kind, name: pick(['x', 'y']), vary, report, of, by: on ? ['k0'] : [], chunk: pick(['', '4', '8']) };
      }
      const vary = some(1, (i) => ({
        key: `k${rnd(3)}${i}`,
        lo: amount(),
        hi: amount(),
        start: pick([blank, amount()]),
      }));
      return {
        kind,
        name: 'x',
        vary,
        goal: pick(['minimize', 'maximize'] as const),
        text: pick(['a.F', 'b.T']),
        under: some(0, equation),
      };
    };
    for (let n = 0; n < 1000; n++) {
      const kind = pick(['spec', 'study', 'optimize'] as const);
      const was = tableOf(make(kind));
      const d = make(kind);
      const file = { [kind]: { x: was, other: { kept: true } } };
      const got = after(file, draftOps('x', was, d));
      expect(got, JSON.stringify([was, d])).toEqual({ [kind]: { [d.name]: tableOf(d), other: { kept: true } } });
    }
  });

  test('an optimum put in the flowsheet is each input at its value', () => {
    expect(useOps([{ key: 'unit.a.T', value: 234.7 }])).toEqual([{ op: 'input', key: 'unit.a.T', value: 234.7 }]);
  });
});

describe('a refusal, taken to its field', () => {
  // As the service sends them (service/forms_test.v): the setting apart from
  // the words, which name it only where the table lacks it.
  test.each([
    ['spec', 'spec.x.between', 'its least value must be below its most', 'lo'],
    ['spec', 'spec.x.between[1]', 'no unit', 'lo'],
    ['spec', 'spec.x.between', 'not as between: is meant', 'lo'],
    ['spec', 'spec.x.until', 'column 13: no stream b', 'until'],
    ['spec', 'spec.x.vary', 'no unit b', 'vary'],
    ['study', 'study.x.vary[1].values', 'it needs a value', 'vary.1.list'],
    ['study', 'study.x.vary[1].values[2]', 'no unit', 'vary.1.list'],
    ['study', 'study.x.vary[0].from', 'that is not a temperature', 'vary.0.from'],
    ['study', 'study.x.vary[0].to', 'no', 'vary.0.to'],
    ['study', 'study.x.vary[0].points', 'no', 'vary.0.points'],
    ['study', 'study.x.vary[1]', 'no', 'vary.1'],
    ['study', 'study.x.vary[1].key', 'no unit b', 'vary.1'],
    ['study', 'study.x.vary', 'one or two', 'vary.0'],
    ['study', 'study.x.report.methane', 'column 1: no stream gas', 'report.1.text'],
    ['study', 'study.x.report', 'none', 'report.0.text'],
    ['study', 'study.x.report.odd', 'no', 'report.0.text'],
    // An output may be called what an input's row is.
    ['study', 'study.x.report.vary[1]', 'no', 'report.0.text'],
    ['study', 'study.x.sensitivities.outputs', 'no', 'of'],
    ['study', 'study.x.sensitivities.inputs[1]', 'no', 'by'],
    ['study', 'study.x.sensitivities', 'no', 'of'],
    ['study', 'study.x.chunk', 'at least 1', 'chunk'],
    ['optimize', 'optimize.x.vary[1].between', 'no', 'vary.1.lo'],
    ['optimize', 'optimize.x.vary[0].start', 'no', 'vary.0.start'],
    ['optimize', 'optimize.x.vary[10].start', 'no', 'vary.10.start'],
    ['optimize', 'optimize.x.maximize', 'column 1: no stream', 'text'],
    ['optimize', 'optimize.x.subject_to', 'it needs one', 'under.0.text'],
  ] as const)('%s: %s', (kind, key, why, at) => {
    const d = readDraft(kind, 'x', { spec, study, optimize: best }[kind]);
    expect(refusedAt(d, 'x', { key, why })).toEqual({ at, why });
  });
  test('a constraint is the one quoted, its own line without the quote', () => {
    const why = '"(gas.T in degC) <= 25", column 2: no stream gas';
    expect(refusedAt(readDraft('optimize', 'x', best), 'x', { key: 'optimize.x.subject_to', why })).toEqual({
      at: 'under.1.text',
      why: 'column 2: no stream gas',
    });
  });
  test("one of none of its fields is said whole at its foot, its setting's name once", () => {
    const s = readDraft('study', 'x', study);
    const said = (key: string, why: string) => refusedAt(s, 'x', { key, why });
    expect(said('study.x.odd', 'no key odd here')).toEqual({ at: '', why: 'study.x.odd: no key odd here' });
    expect(said('study.y.chunk', 'at least 1')).toEqual({ at: '', why: 'study.y.chunk: at least 1' });
    expect(said('study.x', 'report is missing')).toEqual({ at: '', why: 'study.x: report is missing' });
    expect(said('unit.a.duty', 'duty: no')).toEqual({ at: '', why: 'unit.a.duty: no' });
    expect(said('unit.a.duty', 'heat: no')).toEqual({ at: '', why: 'unit.a.duty: heat: no' });
    expect(said('', 'The document is closed.')).toEqual({ at: '', why: 'The document is closed.' });
    const b = readDraft('optimize', 'x', best);
    expect(refusedAt(b, 'x', { key: 'optimize.x.odd', why: 'no' }).at).toBe('');
    expect(refusedAt(b, 'x', { key: 'optimize.x.varying', why: 'no' }).at).toBe('');
    expect(refusedAt(readDraft('spec', 'x', spec), 'x', { key: 'spec.x.odd', why: 'no' }).at).toBe('');
  });
  test('one not tidied or renamed yet is still taken to its field', () => {
    const s = readDraft('study', 'x', study) as StudyDraft;
    const spaced = {
      ...s,
      name: ' y ',
      report: [s.report[0] as (typeof s.report)[0], { name: ' heat ', text: 'a.F' }],
    };
    const why = 'no stream a';
    expect(refusedAt(spaced, 'x', { key: 'study.y.report.heat', why })).toEqual({ at: 'report.1.text', why });
    expect(refusedAt(spaced, 'x', { key: 'study.x.report.heat', why })).toEqual({ at: 'report.1.text', why });
    // A setting the table lacks, named in the words: not said twice.
    expect(refusedAt(s, 'x', { key: 'study.x.chunk', why: 'chunk: at least 1' })).toEqual({
      at: 'chunk',
      why: 'at least 1',
    });
  });
});

describe("a form's words", () => {
  const s = readDraft('study', 'x', study) as StudyDraft;
  const b = readDraft('optimize', 'x', best) as BestDraft;
  const [range, values] = [must(s.vary[0]), must(s.vary[1])];
  const named = (k: string) => k.split('.')[1] ?? k;
  test('a first name none has', () => {
    expect(freshPlan('spec', [])).toBe('spec1');
    expect(freshPlan('study', ['study1', 'study3'])).toBe('study2');
    expect(freshPlan('optimize', ['optimisation1'])).toBe('optimisation2');
    expect(planWords).toEqual({
      spec: { one: 'Specification', lower: 'a specification', many: 'Specifications', first: 'spec1' },
      study: { one: 'Study', lower: 'a study', many: 'Studies', first: 'study1' },
      optimize: { one: 'Optimisation', lower: 'an optimisation', many: 'Optimisations', first: 'optimisation1' },
      reconcile: { one: 'Reconciliation', lower: 'a reconciliation', many: 'Reconciliations', first: 'reconcile1' },
      controller: { one: 'Controller', lower: 'a controller', many: 'Controllers', first: 'controller1' },
      dynamic: { one: 'Dynamic run', lower: 'a dynamic run', many: 'Dynamic runs', first: 'run1' },
    });
  });
  test("a range's step", () => {
    expect(stepWords(range)).toBe('every 5 K');
    expect(stepWords({ ...range, points: '4' })).toBe('every 6.667 K');
    expect(stepWords({ ...range, from: { text: '240', unit: 'K' }, to: { text: '−40', unit: 'K' }, points: '3' })).toBe(
      'every 140 K',
    );
    expect(stepWords({ ...range, points: '2' })).toBe('every 20 K');
    expect(stepWords(values)).toBe('');
    expect(stepWords({ ...range, mode: 'list' })).toBe('');
    expect(stepWords({ ...range, points: '1' })).toBe('');
    expect(stepWords({ ...range, points: '2.5' })).toBe('');
    expect(stepWords({ ...range, points: '' })).toBe('');
    expect(stepWords({ ...range, to: { text: '20', unit: 'degC' } })).toBe('');
    expect(stepWords({ ...range, to: { text: '', unit: 'K' } })).toBe('');
    expect(stepWords({ ...range, from: { text: 'a', unit: 'K' } })).toBe('');
  });
  test('its points', () => {
    expect(pointsOf(range)).toBe(5);
    expect(pointsOf(values)).toBe(3);
    expect(pointsOf({ ...range, points: '-2' })).toBeNull();
    expect(pointsOf({ ...range, points: '2.5' })).toBeNull();
    expect(pointsOf({ ...range, points: ' ' })).toBeNull();
    expect(pointsOf({ ...values, list: blank })).toBeNull();
    expect(gridWords(s)).toBe('5 × 3 = 15 points');
    expect(gridWords({ ...s, vary: [range] })).toBe('5 points');
    expect(gridWords({ ...s, vary: [{ ...range, points: '1' }] })).toBe('1 point');
    expect(gridWords({ ...s, vary: [range, newAxis()] })).toBe('');
    expect(gridWords({ ...s, vary: [] })).toBe('');
    expect(listed('1, 2;3 ,')).toEqual(['1', '2', '3']);
  });
  test('folded away', () => {
    expect(summary(s, named)).toBe('varies cooler and valve · 5 × 3 points · reports 2');
    expect(summary({ ...s, vary: [{ ...range, points: '1' }], report: [{ name: 'a', text: 'b' }] }, named)).toBe(
      'varies cooler · 1 point · reports 1',
    );
    expect(summary({ ...s, vary: [range] }, named)).toContain(' · 5 points · ');
    expect(summary({ ...s, vary: [{ ...range, points: '1' }, values] }, named)).toContain(' · 1 × 3 points · ');
    expect(summary({ ...s, report: [{ name: 'a', text: ' ' }] }, named)).toContain('reports nothing yet');
    expect(summary({ ...b, text: ' a.F ', under: [] }, named)).toMatch(/ · maximises a\.F$/);
    expect(summary(newDraft('study', 'x'), named)).toBe('varies nothing yet · reports nothing yet');
    expect(summary(b, named)).toBe('varies cooler and valve · maximises gas.n[CH4] · 2 constraints');
    expect(summary({ ...b, goal: 'minimize', under: b.under.slice(1) }, named)).toBe(
      'varies cooler and valve · minimises gas.n[CH4] · 1 constraint',
    );
    expect(summary({ ...b, vary: [...b.vary, newBounded('a.b')], under: [] }, named)).toBe(
      'varies 3 inputs · maximises gas.n[CH4]',
    );
    expect(summary(newDraft('optimize', 'x'), named)).toBe('varies nothing yet · maximises nothing yet');
  });
  test('an amount', () => {
    expect(amountText({ text: '-5', unit: 'degC' })).toBe('−5 °C');
    expect(amountText({ text: 'a-b', unit: '' })).toBe('a-b');
    expect(amountText({ text: ' 1e-5 ', unit: 'K' })).toBe('1e-5 K');
  });
});

describe('what is typed to find an input', () => {
  test('is words, each somewhere in what the input is called', () => {
    const found = (q: string) => finds(q, 'cooler: outlet temperature');
    expect(['', 'cooler', 'temp', 'cooler: outlet temperature', ' TEMP cool ', 'let:ler'].map(found)).toEqual([
      true,
      true,
      true,
      true,
      true,
      true,
    ]);
    expect(['feed', 'cooler pressure', 'coolertemp'].map(found)).toEqual([false, false, false]);
  });
});

describe('changes to a draft', () => {
  const s = readDraft('study', 'x', study) as StudyDraft;
  const p = readDraft('spec', 'x', spec) as SpecDraft;
  test("a unit is both ends' where they shared one, else one's", () => {
    expect(withUnit(p, ['lo', 'hi'], 'lo', 'atm')).toMatchObject({
      lo: { text: '1', unit: 'atm' },
      hi: { text: '20', unit: 'atm' },
    });
    const mixed = { ...p, hi: { text: '2', unit: 'MPa' } };
    expect(withUnit(mixed, ['lo', 'hi'], 'lo', 'atm')).toMatchObject({ lo: { unit: 'atm' }, hi: { unit: 'MPa' } });
    expect(withUnit(mixed, ['lo', 'hi'], 'hi', 'atm')).toMatchObject({ lo: { unit: 'bar' }, hi: { unit: 'atm' } });
  });
  test('an end typed with its own unit gives it to the ends still empty', () => {
    const bar = newBounded('x', 'bar');
    const first = withAmount(bar, ['lo', 'hi', 'start'], 'lo', { text: '1', unit: 'atm' });
    expect(first).toEqual({
      ...bar,
      lo: { text: '1', unit: 'atm' },
      hi: { text: '', unit: 'atm' },
      start: { text: '', unit: 'atm' },
    });
    expect(withAmount(first, ['lo', 'hi', 'start'], 'hi', { text: '2', unit: 'MPa' })).toMatchObject({
      lo: { text: '1', unit: 'atm' },
      hi: { text: '2', unit: 'MPa' },
      start: { text: '', unit: 'MPa' },
    });
    expect(bar.lo.unit).toBe('bar');
  });
  test('another input keeps a range of the same kind, and empties another', () => {
    const range = must(s.vary[0]);
    expect(withInput(range, heater, cooler)).toEqual({ ...range, key: heater.key });
    const other = withInput(range, valve, cooler);
    expect(other).toEqual({ ...newAxis(valve.key, 'bar'), points: '5' });
    const b = must((readDraft('optimize', 'x', best) as BestDraft).vary[0]);
    expect(withInput(b, valve, cooler)).toEqual(newBounded(valve.key, 'bar'));
    expect(withInput(p, cooler, valve)).toEqual({
      ...p,
      vary: cooler.key,
      lo: { text: '', unit: 'K' },
      hi: { text: '', unit: 'K' },
    });
    expect(withInput(p, { ...valve, key: 'unit.b.outlet_P' }, valve)).toEqual({ ...p, vary: 'unit.b.outlet_P' });
    expect(withInput(p, valve, null).lo.text).toBe('');
  });
  test('an expression of something else empties its limit', () => {
    const e = { text: 'a.T', relation: '=' as const, limit: { text: '250', unit: 'K' } };
    expect(withText(e, 'b.T', ['degC', 'K'])).toEqual({ ...e, text: 'b.T' });
    expect(withText(e, 'b.T', ['°C', 'K']).limit.text).toBe('250');
    expect(withText(e, 'b.P', ['bar', 'Pa'])).toEqual({ ...e, text: 'b.P', limit: { text: '', unit: 'bar' } });
    expect(withText(e, 'b.y', ['', '%']).limit).toEqual({ text: '', unit: '' });
    // Not read, or nothing said yet: as it was.
    expect(withText(e, 'b.', null)).toEqual({ ...e, text: 'b.' });
    expect(withText({ ...e, limit: { text: '5', unit: '' } }, 'b.P', ['bar']).limit).toEqual({
      text: '5',
      unit: 'bar',
    });
    expect(withText({ ...e, limit: { text: 'c.P', unit: '' } }, 'b.P', ['bar']).limit).toEqual({
      text: 'c.P',
      unit: '',
    });
    expect(withText({ ...e, limit: blank }, 'b.P', ['bar']).limit).toEqual({ text: '', unit: 'bar' });
    expect(withText(e, 'b.P', []).limit).toEqual({ text: '', unit: '' });
  });
  test('an output renamed or taken out, its derivatives with it', () => {
    expect(renameOutput(s, 1, 'CH4').of).toEqual(['duty']);
    expect(renameOutput({ ...s, report: [{ name: '', text: '' }], of: ['', 'a'] }, 0, 'b').of).toEqual(['', 'a']);
    expect(withoutOutput(s, 0)).toMatchObject({ report: [{ name: 'methane' }], of: [], by: [] });
    expect(withoutOutput(s, 1)).toMatchObject({ of: ['duty'], by: ['unit.cooler.outlet_T'] });
  });
});
