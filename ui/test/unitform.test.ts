import { describe, expect, it } from 'vitest';
import type { Table } from '../src/lib/basis';
import { drawingOf, moveOps, type LoadedSheet, type SheetPort, type SheetUnit } from '../src/lib/diagram';
import { typeNames } from '../src/lib/symbols';
import {
  addPortOps,
  chooseOps,
  chosenOf,
  disconnectOps,
  equationOf,
  forms,
  freshOutlet,
  given,
  hintOf,
  holds,
  insertOps,
  isNumeric,
  joinOps,
  keysOf,
  lacksKey,
  mayAdd,
  mayTake,
  modelNames,
  needed,
  newUnit,
  outletOps,
  pathOf,
  portLabel,
  setOps,
  shownFields,
  shownQuantity,
  sourcesFor,
  splitRest,
  fractionOf,
  startFractions,
  takePortOps,
  toDo,
  typedQuantity,
  unitsFor,
  valueAt,
  writeOps,
  type Field,
  type Lack,
  type Measure,
  type OneOfField,
  type QuantityField,
} from '../src/lib/unitform';
import { builtIn, type Choices } from '../src/lib/units';
import keys from './fixtures/unit_keys.json';
import { must } from './must';

// A unit's form (the owner's review of 2026-12-23). What each type's maker
// reads is the service's to say: test/fixtures/unit_keys.json is written by
// service/unit_keys_test.v, and a form that misses one of its settings, or
// asks for one there isn't, fails here.
interface Key {
  key: string;
  kind: string;
  quantity: string;
  dim: string;
  one_of: string[];
  words: string[];
}
// What the makers read and the forms haven't yet: M16's step 16 brings a pipe's, a yield
// reactor's and an extractor's, and a column's trays' efficiencies. Till then one opens in the
// editor.
const waiting: Record<string, string[]> = {
  pipe: [],
  yield_reactor: [],
  extractor: [],
  column: ['efficiency', 'efficiencies'],
};
const read = Object.fromEntries(
  Object.entries(keys as Record<string, Key[]>)
    .filter(([type]) => waiting[type]?.length !== 0)
    .map(([type, all]) => [type, all.filter((k) => !waiting[type]?.includes(k.key))]),
);

const port = (name: string, dir: 'in' | 'out', stream: string, key = name, index: number | null = null): SheetPort => ({
  name,
  dir,
  stream,
  key,
  index,
});

/** Feeds a and spare; h open; m on a and an open inlet; s splitting m's outlet, one half to k. */
const sheet: LoadedSheet = {
  units: [
    { name: 'h', type: 'heater', ports: [port('in', 'in', ''), port('out', 'out', '')] },
    {
      name: 'm',
      type: 'mixer',
      ports: [port('in1', 'in', 'a', 'in', 0), port('in2', 'in', '', 'in', 1), port('out', 'out', 'm_out')],
    },
    {
      name: 's',
      type: 'splitter',
      ports: [port('in', 'in', 'm_out'), port('out1', 'out', 's1', 'out', 0), port('out2', 'out', 's2', 'out', 1)],
    },
    { name: 'k', type: 'valve', ports: [port('in', 'in', 's1'), port('out', 'out', 'end')] },
  ],
  feeds: ['a', 'spare'],
  products: ['s2', 'end'],
  layout: { units: [], streams: [] },
  stale: false,
};
const unit = (name: string): SheetUnit => sheet.units.find((u) => u.name === name) as SheetUnit;
const portOf = (u: string, name: string): SheetPort => unit(u).ports.find((p) => p.name === name) as SheetPort;

const fieldsOf = (type: string): Field[] => (forms[type] ?? []).flatMap((s) => s.fields);
const oneOf = (type: string, label = 'Given by'): OneOfField =>
  fieldsOf(type).find((f) => f.kind === 'oneof' && f.label === label) as OneOfField;
const quantities = (type: string): QuantityField[] =>
  fieldsOf(type)
    .flatMap((f): { kind: string }[] => (f.kind === 'oneof' ? f.options : [f]))
    .filter((f): f is QuantityField => f.kind === 'quantity');

describe("each type's form against what its maker reads", () => {
  it('there is one for every type the palette has', () => {
    expect(Object.keys(forms).sort()).toEqual(Object.keys(read).sort());
    expect(Object.keys(forms).length).toBe(20);
    for (const t of Object.keys(forms)) expect(typeNames[t], t).toBeTruthy();
  });

  it('asks for every setting there is, and for none there is not', () => {
    for (const [type, all] of Object.entries(read)) {
      // The connections, a column's feeds' stages among them, and the
      // property model are every form's own rows.
      const own = new Set(['type', 'model', 'in', 'out', 'feeds']);
      const ports = /^(in|out)\d$/;
      const settings = all.filter((k) => k.kind !== 'stream' && !own.has(k.key) && !ports.test(k.key));
      expect([...keysOf(type)].sort(), type).toEqual(settings.map((k) => k.key).sort());
    }
  });

  it('measures each number as the maker reads it', () => {
    const dims: Partial<Record<Measure, string>> = {
      volume: 'm³',
      length: 'm',
      density: 'kg/m³',
      conductance: 'kg·m²/(s³·K)',
      volume_flow: 'm³/s',
    };
    let seen = 0;
    for (const [type, all] of Object.entries(read))
      for (const f of quantities(type)) {
        const k = all.find((x) => x.key === f.key.replace(/\[\d+\]$/, ''));
        // A table's own keys (catalyst.loading) are inside it.
        if (!k) {
          expect(f.key, type).toMatch(/^(catalyst|estimates|start)\./);
          continue;
        }
        seen++;
        if (k.kind === 'quantity') expect(f.measure, `${type}.${f.key}`).toBe(k.quantity);
        else if (k.kind === 'expression') expect(dims[f.measure], `${type}.${f.key}`).toBe(k.dim);
        else if (k.kind === 'number') expect(f.measure, `${type}.${f.key}`).toBe('number');
        else expect([type, f.key]).toEqual(['pfr', 'pressure_drop']);
      }
    expect(seen).toBe(81);
  });

  it('offers together the settings any one of which will do', () => {
    for (const [type, all] of Object.entries(read))
      for (const k of all.filter((x) => x.one_of.length && type !== 'splitter')) {
        const f = fieldsOf(type).find((x) => x.kind === 'oneof' && x.options.some((o) => o.key === k.key));
        expect(f?.kind === 'oneof' ? f.options.map((o) => o.key).sort() : [], `${type}.${k.key}`).toEqual(
          [...k.one_of].sort(),
        );
        // One of them is needed, so none isn't offered.
        expect(f?.kind === 'oneof' && f.none).toBeUndefined();
      }
  });
});

describe('the forms as they read', () => {
  /** A field as a line or more: its key, its words and what it takes. */
  const line = (f: Field | OneOfField['options'][number], pad: string): string => {
    const more = [
      'none' in f && f.none !== undefined ? `none: ${f.none}` : '',
      'hint' in f && f.hint !== undefined ? `hint: ${f.hint}` : '',
      'holds' in f && f.holds ? `holds: ${f.holds.join(', ')}` : '',
      'standard' in f && f.standard !== undefined ? `left out: ${f.standard}` : '',
    ].filter((s) => s);
    const end = more.length ? ` (${more.join('; ')})` : '';
    if (f.kind === 'part') return `${pad}[${f.part}] ${f.keys.join(', ')}`;
    if (f.kind === 'oneof')
      return [`${pad}"${f.label}" one of${end}`, ...f.options.map((o) => line(o, `${pad}  `))].join('\n');
    if (f.kind === 'quantity') return `${pad}${f.key} "${f.label}" ${f.measure}${end}`;
    if (f.kind === 'word') return `${pad}${f.key} "${f.label}" = ${JSON.stringify(f.value)}`;
    if (f.kind === 'choice')
      return `${pad}${f.key} "${f.label}" ${f.options.map((o) => `${o.value} "${o.label}"`).join(' | ')}${end}`;
    return `${pad}${f.key} "${f.label}" ${f.kind}${end}`;
  };

  it('every type, section by section, word for word', async () => {
    const out: string[] = [];
    for (const [type, sections] of Object.entries(forms)) {
      out.push(`${type} "${typeNames[type]}"`);
      for (const s of sections)
        out.push(
          `  ${s.label}${s.folded ? ' (folded)' : ''}${s.after ? ` (after ${s.after})` : ''}`,
          ...s.fields.map((f) => line(f, '    ')),
          ...(s.note ? [`    “${s.note}”`] : []),
        );
    }
    await expect(out.join('\n') + '\n').toMatchFileSnapshot('fixtures/forms.txt');
  });

  it('offers the words its maker knows, all of them, and standard is one', () => {
    let seen = 0;
    for (const [type, all] of Object.entries(read))
      for (const f of fieldsOf(type)) {
        if (f.kind !== 'choice') continue;
        seen++;
        const words = must(all.find((k) => k.key === f.key)).words;
        expect(f.options.map((o) => o.value).sort(), `${type}.${f.key}`).toEqual([...words].sort());
        if (f.standard !== undefined) expect(words, `${type}.${f.key}`).toContain(f.standard);
      }
    expect(seen).toBe(9);
  });

  it('has none for a type there is not', () => {
    expect(keysOf('nope').size).toBe(0);
    expect(toDo({ unit: 'u', key: 'x', one_of: [] }, 'nope', 'needs x')).toBe('u: needs x.');
  });
});

describe('a number and its unit', () => {
  it('is shown apart, an expression whole', () => {
    expect(shownQuantity('230 K')).toEqual({ text: '230', unit: 'K' });
    expect(shownQuantity(' -1.5e-3 mol/s ')).toEqual({ text: '-1.5e-3', unit: 'mol/s' });
    expect(shownQuantity('25degC')).toEqual({ text: '25', unit: 'degC' });
    expect(shownQuantity('.5 °C')).toEqual({ text: '.5', unit: '°C' });
    expect(shownQuantity('+3 Btu/(h*degF)')).toEqual({ text: '+3', unit: 'Btu/(h*degF)' });
    expect(shownQuantity('3 s^-1')).toEqual({ text: '3', unit: 's^-1' });
    expect(shownQuantity(0.75)).toEqual({ text: '0.75', unit: '' });
    expect(shownQuantity(undefined)).toEqual({ text: '', unit: '' });
    expect(shownQuantity('ergun')).toEqual({ text: 'ergun', unit: '' });
    // A sum, or anything after the unit, is an expression.
    expect(shownQuantity('2 L + 3 L')).toEqual({ text: '2 L + 3 L', unit: '' });
    expect(shownQuantity('2 L+3')).toEqual({ text: '2 L+3', unit: '' });
    expect(shownQuantity('2 L-3')).toEqual({ text: '2 L-3', unit: '' });
    expect(shownQuantity('x 2 L')).toEqual({ text: 'x 2 L', unit: '' });
  });

  it("is written with the field's unit, or as it was typed", () => {
    expect(typedQuantity(' 230 ', 'K')).toBe('230 K');
    expect(typedQuantity('−5', 'degC')).toBe('-5 degC');
    expect(typedQuantity('0.8', '')).toBe(0.8);
    expect(typedQuantity('  ', 'K')).toBeNull();
    // Its own unit, or an expression, is the service's to read.
    expect(typedQuantity('50 degC', 'K')).toBe('50 degC');
    expect(typedQuantity('V0*2', 'm^3')).toBe('V0*2');
    expect(isNumeric(' −1.5e3 ')).toBe(true);
    for (const s of ['', '1 K', 'x1', '1x', '1,5']) expect(isNumeric(s), s).toBe(false);
  });

  it("may be typed in the session's unit first, then the others", () => {
    const si = must(builtIn[0]).units;
    const choices = { temperature: ['K', 'degC'], pressure: ['Pa', 'bar'], power: ['W', 'kW'] };
    expect(unitsFor('temperature', si, choices)).toEqual(['K', 'degC']);
    expect(unitsFor('temperature_difference', { ...si, temperature: 'degC' }, choices)).toEqual(['degC', 'K']);
    expect(unitsFor('pressure', { ...si, pressure: 'bar' }, choices)).toEqual(['bar', 'Pa']);
    expect(unitsFor('pressure_difference', si, choices)).toEqual([si.pressure, 'bar']);
    // One the service gave no choice for has the session's alone.
    expect(unitsFor('power', { ...si, power: 'MW' }, {})).toEqual(['MW']);
    // One unit written two ways is offered once, as the set writes it.
    expect(unitsFor('temperature', { ...si, temperature: '°C' }, { temperature: ['K', 'degC', '°C', 'degF'] })).toEqual(
      ['°C', 'K', 'degF'],
    );
    expect(unitsFor('number', si, choices)).toEqual([]);
    expect(unitsFor('fraction', si, choices)).toEqual([]);
    // What no set names: SI's first, or US ones for a set that measures in them.
    expect(unitsFor('volume', si, choices)).toEqual(['m^3', 'L', 'ft^3', 'gal']);
    expect(unitsFor('length', si, choices)).toEqual(['m', 'cm', 'mm', 'ft', 'in']);
    expect(unitsFor('density', si, choices)).toEqual(['kg/m^3', 'g/cm^3', 'lb/ft^3']);
    expect(unitsFor('conductance', si, choices)).toEqual(['kW/K', 'W/K', 'Btu/(h*degF)']);
    for (const v of ['ft^3/h', 'gal/min', 'bbl/d'])
      expect(unitsFor('volume', { ...si, volume_flow: v }, choices), v).toEqual(['ft^3', 'gal', 'm^3', 'L']);
    expect(unitsFor('volume', { ...si, volume_flow: 'Mft^3/h' }, choices)[0]).toBe('m^3');
  });
});

describe('a setting in the file', () => {
  const table: Table = {
    type: 'pfr',
    volume: '1 L',
    T: '',
    catalyst: { loading: '1 kg/m^3', void_fraction: 0.4 },
    recoveries: [0.99, ''],
  };

  it('is found by its path', () => {
    expect(pathOf('catalyst.loading')).toEqual(['catalyst', 'loading']);
    expect(pathOf('recoveries[1]')).toEqual(['recoveries', 1]);
    expect(pathOf('draws[2].stage')).toEqual(['draws', 2, 'stage']);
    expect(pathOf('a[1][12]')).toEqual(['a', 1, 12]);
    // One that isn't a path is a key as it is.
    expect(pathOf('a[x]')).toEqual(['a[x]']);
    expect(valueAt(table, ['catalyst', 'loading'])).toBe('1 kg/m^3');
    expect(valueAt(table, ['recoveries', 0])).toBe(0.99);
    expect(valueAt(table, [])).toBe(table);
    for (const p of [
      ['x'],
      ['volume', 'x'],
      ['volume', 0],
      ['volume', 'length'],
      ['recoveries', 'length'],
      ['catalyst', 0],
      ['x', 'y'],
    ])
      expect(valueAt(table, p), String(p)).toBeUndefined();
    expect(valueAt(undefined, ['x'])).toBeUndefined();
    expect(valueAt({ a: null }, ['a', 'b'])).toBeUndefined();
  });

  it('is given unless it is left out or left empty', () => {
    expect(given(table, 'volume')).toBe(true);
    expect(given(table, 'T')).toBe(false);
    expect(given(table, 'length')).toBe(false);
    expect(given(table, 'recoveries[0]')).toBe(true);
    expect(given(table, 'recoveries[1]')).toBe(false);
    expect(given(null, 'volume')).toBe(false);
  });

  it('is written in place, or taken out', () => {
    expect(setOps('r', table, 'volume', '2 L')).toEqual([{ op: 'set', key: ['unit', 'r', 'volume'], value: '2 L' }]);
    expect(setOps('r', table, 'volume', null)).toEqual([{ op: 'set', key: ['unit', 'r', 'volume'], value: null }]);
    expect(setOps('r', table, ['a.b'], 1)).toEqual([{ op: 'set', key: ['unit', 'r', 'a.b'], value: 1 }]);
  });

  it('inside a table makes the table, and takes it with the last of its keys', () => {
    const at = (...k: (string | number)[]) => ['unit', 'r', ...k];
    expect(setOps('r', {}, 'catalyst.loading', '1 g/cm^3')).toEqual([
      { op: 'set', key: at('catalyst'), value: { loading: '1 g/cm^3' } },
    ]);
    expect(setOps('r', null, 'catalyst.loading', null)).toEqual([]);
    expect(setOps('r', table, 'catalyst.particle_diameter', '3 mm')).toEqual([
      { op: 'set', key: at('catalyst', 'particle_diameter'), value: '3 mm' },
    ]);
    expect(setOps('r', table, 'catalyst.loading', null)).toEqual([
      { op: 'set', key: at('catalyst', 'loading'), value: null },
    ]);
    expect(setOps('r', { catalyst: { loading: 1 } }, 'catalyst.loading', null)).toEqual([
      { op: 'set', key: at('catalyst'), value: null },
    ]);
    expect(setOps('r', { catalyst: { loading: 1 } }, 'catalyst.loading', 2)).toEqual([
      { op: 'set', key: at('catalyst', 'loading'), value: 2 },
    ]);
    // A value that isn't a table is replaced by one.
    for (const was of ['x', [1]])
      expect(setOps('r', { catalyst: was }, 'catalyst.loading', 1)).toEqual([
        { op: 'set', key: at('catalyst'), value: { loading: 1 } },
      ]);
  });

  it("inside a list keeps the other places, a shortcut column's two recoveries both", () => {
    const at = (...k: (string | number)[]) => ['unit', 'c', ...k];
    expect(setOps('c', {}, 'recoveries[0]', 0.99)).toEqual([{ op: 'set', key: at('recoveries'), value: [0.99, ''] }]);
    expect(setOps('c', {}, 'recoveries[1]', 0.01)).toEqual([{ op: 'set', key: at('recoveries'), value: ['', 0.01] }]);
    expect(setOps('c', { recoveries: [0.99] }, 'recoveries[1]', 0.01)).toEqual([
      { op: 'set', key: at('recoveries'), value: [0.99, 0.01] },
    ]);
    expect(setOps('c', { recoveries: [0.99, ''] }, 'recoveries[1]', 0.01)).toEqual([
      { op: 'set', key: at('recoveries', 1), value: 0.01 },
    ]);
    expect(setOps('c', { recoveries: [0.99, 0.01] }, 'recoveries[1]', null)).toEqual([
      { op: 'set', key: at('recoveries', 1), value: '' },
    ]);
    // Nothing left in it: the list isn't given.
    expect(setOps('c', { recoveries: [0.99, ''] }, 'recoveries[0]', null)).toEqual([
      { op: 'set', key: at('recoveries'), value: null },
    ]);
    expect(setOps('c', {}, 'recoveries[0]', null)).toEqual([]);
    // Any other list is as long as it's asked to be.
    expect(setOps('c', {}, 'x[2]', 1)).toEqual([{ op: 'set', key: at('x'), value: ['', '', 1] }]);
  });
});

describe('a setting given one of several ways', () => {
  const heater = oneOf('heater');
  const heat = oneOf('pfr', 'Heat');
  const drop = oneOf('pfr', 'Pressure drop');

  it('has the way the file has, empty or not', () => {
    expect(chosenOf(heater, { duty: '1 kW' })).toBe(2);
    expect(chosenOf(heater, { outlet_T: '' })).toBe(0);
    expect(chosenOf(heater, {})).toBe(-1);
    expect(chosenOf(heater, null)).toBe(-1);
    expect(chosenOf(heat, { adiabatic: true })).toBe(2);
    expect(chosenOf(heat, { adiabatic: false })).toBe(-1);
    // A key two ways share is the word's only when it holds the word.
    expect(chosenOf(drop, { pressure_drop: '1 bar' })).toBe(0);
    expect(chosenOf(drop, { pressure_drop: 'ergun' })).toBe(1);
  });

  it("is given another way in one edit, the new way's number still to come", () => {
    const set = (key: string, value: unknown) => ({ op: 'set', key: ['unit', 'u', key], value });
    expect(chooseOps('u', { duty: '1 kW' }, heater, 0)).toEqual([set('duty', null), set('outlet_T', '')]);
    expect(chooseOps('u', {}, heater, 3)).toEqual([set('outlet_vapour_fraction', '')]);
    expect(chooseOps('u', null, heat, 2)).toEqual([set('adiabatic', true)]);
    expect(chooseOps('u', { T: '300 K' }, heat, null)).toEqual([set('T', null)]);
    expect(chooseOps('u', { pressure_drop: 'ergun' }, drop, 0)).toEqual([set('pressure_drop', '')]);
    expect(chooseOps('u', { pressure_drop: '1 bar' }, drop, 1)).toEqual([set('pressure_drop', 'ergun')]);
    expect(chooseOps('u', { pressure_drop: '1 bar' }, drop, null)).toEqual([set('pressure_drop', null)]);
  });
});

describe("what's still needed", () => {
  const lack = (key: string, one_of: string[] = [], u = 'u1'): Lack => ({ unit: u, key, one_of });
  const heaterWays = ['outlet_T', 'delta_T', 'duty', 'outlet_vapour_fraction'];

  it('marks the field, a list and a part by what is inside them', () => {
    expect(lacksKey(lack('specs[1]'), 'specs')).toBe(true);
    expect(lacksKey(lack('catalyst.loading'), 'catalyst')).toBe(true);
    expect(lacksKey(lack('T'), 'T')).toBe(true);
    expect(lacksKey(lack('T_top'), 'T')).toBe(false);
    expect(lacksKey(lack('outlet_T', heaterWays), 'duty')).toBe(true);
    const [given, dropField] = fieldsOf('heater') as [Field, Field];
    expect(needed(given, [lack('outlet_T', heaterWays)])).toBe(true);
    expect(needed(dropField, [lack('outlet_T', heaterWays)])).toBe(false);
    expect(needed(dropField, [])).toBe(false);
    // Left out, a bed's loading is none; wanted, it isn't.
    const of = (key: string) => must(fieldsOf('pfr').find((f) => 'key' in f && f.key === key)) as QuantityField;
    expect(hintOf(of('catalyst.loading'), false)).toBe('none');
    expect(hintOf(of('catalyst.loading'), true)).toBe('');
    expect(hintOf(of('volume'), false)).toBe('');
    const recovered = must(fieldsOf('shortcut_column')[1]) as QuantityField;
    expect([hintOf(recovered, true), hintOf(recovered, false)]).toEqual(['0 to 1', '0 to 1']);
    expect(needed(must(fieldsOf('splitter')[0]), [lack('fractions[1]')])).toBe(true);
    // The whole list still to give: each of its numbers is.
    const recovery = must(fieldsOf('shortcut_column')[1]);
    expect(needed(recovery, [lack('recoveries')])).toBe(true);
    expect(needed(recovery, [lack('recoveries[1]')])).toBe(false);
    expect(needed(must(fieldsOf('expander')[1]), [lack('x'), lack('efficiency')])).toBe(true);
  });

  it('is said as something to do, in the words its form uses', () => {
    const say = (l: Lack, type: string, message = 'needs it') => toDo(l, type, message);
    expect(say(lack('efficiency'), 'expander')).toBe('Give u1 its efficiency.');
    expect(say(lack('outlet_P', ['outlet_P', 'delta_P']), 'expander')).toBe(
      'Give u1 its outlet pressure or pressure drop.',
    );
    // UA is a name, not a word to lower.
    expect(say(lack('duty', ['hot_outlet_T', 'cold_outlet_T', 'duty', 'min_approach', 'UA']), 'heat_exchanger')).toBe(
      'Give u1 its hot outlet temperature, cold outlet temperature, heat exchanged, least approach or UA.',
    );
    // One way chosen and left empty is that one alone.
    expect(say(lack('duty'), 'heater')).toBe('Give u1 its heat added.');
    expect(say(lack('in'), 'heater')).toBe("Join u1's inlet to a stream.");
    expect(say(lack('in2'), 'mixer')).toBe("Join u1's inlet 2 to a stream.");
    expect(say(lack('hot_in'), 'heat_exchanger')).toBe("Join u1's hot inlet to a stream.");
    expect(say(lack('out'), 'heater')).toBe("Give u1's outlet a stream.");
    expect(say(lack('vapour'), 'flash_drum')).toBe("Give u1's vapour outlet a stream.");
    expect(say(lack('vapour'), 'column')).toBe("Give u1's vapour distillate a stream.");
    // Parts, by what they hold.
    expect(say(lack('fractions', ['fractions', 'flows']), 'splitter')).toBe('Give u1 how it splits.');
    expect(say(lack('fractions'), 'component_separator')).toBe('Give u1 how it splits.');
    expect(say(lack('flows'), 'splitter')).toBe("Give u1 one outlet's flow.");
    expect(say(lack('reactions'), 'pfr')).toBe('Give u1 a reaction to run.');
    expect(say(lack('conversions'), 'conversion_reactor')).toBe('Give u1 a reaction to run.');
    expect(say(lack('specs'), 'column')).toBe('Give u1 its specifications.');
    expect(say(lack('condenser'), 'column')).toBe('Give u1 its condenser.');
    expect(say(lack('reboiler'), 'column')).toBe('Give u1 its reboiler.');
    expect(say(lack('condenser'), 'shortcut_column')).toBe('Give u1 its condenser.');
    expect(say(lack('light_key'), 'shortcut_column')).toBe('Give u1 its light key.');
    expect(say(lack('recoveries'), 'shortcut_column')).toBe("Give u1 each key's fraction to the distillate.");
    expect(say(lack('class'), 'python')).toBe('Give u1 its name.');
    expect(say(lack('feed'), 'column')).toBe("Join u1's feed to a stream.");
    expect(say(lack('feed12'), 'column')).toBe("Join u1's feed 12 to a stream.");
    expect(say(lack('out2'), 'splitter')).toBe("Give u1's outlet 2 a stream.");
    expect(say(lack('distillate'), 'column')).toBe("Give u1's distillate a stream.");
    // A drop chosen and left empty, not the equation that shares its key.
    expect(say(lack('pressure_drop'), 'pfr')).toBe('Give u1 its pressure drop.');
    // A port of the user's own, whatever it starts or ends like.
    for (const own of ['side_out', 'my_in', 'outlets', 'inlets'])
      expect(say(lack(own), 'column', `${own} is open`), own).toBe(`u1: ${own} is open.`);
    // What's inside a part, and what the form has no word for, is the service's.
    expect(say(lack('parameters'), 'python')).toBe('u1: needs it.');
    expect(say(lack('other'), 'heater', 'needs 0.5 of it..')).toBe('u1: needs 0.5 of it.');
    expect(say(lack('draws[0].stage'), 'column', 'side draw 1 needs its stage')).toBe(
      'u1: side draw 1 needs its stage.',
    );
    expect(say(lack('feeds.feed'), 'column', 'feed needs its stage')).toBe('u1: feed needs its stage.');
    expect(say(lack('other'), 'heater', 'needs other')).toBe('u1: needs other.');
    expect(say(lack('specs'), 'python', 'needs it')).toBe('u1: needs it.');
  });
});

describe('the connections', () => {
  it('are named in words', () => {
    expect(['in', 'out', 'hot_in', 'cold_out', 'light', 'heavy', 'bottoms'].map((p) => portLabel(p))).toEqual([
      'Inlet',
      'Outlet',
      'Hot inlet',
      'Cold outlet',
      'Light liquid outlet',
      'Heavy liquid outlet',
      'Bottoms',
    ]);
    expect(portLabel('cold_in')).toBe('Cold inlet');
    expect(portLabel('hot_out')).toBe('Hot outlet');
    expect(portLabel('in2')).toBe('Inlet 2');
    expect(portLabel('out12')).toBe('Outlet 12');
    expect(portLabel('feed3')).toBe('Feed 3');
    expect(portLabel('feed')).toBe('Feed');
    expect(portLabel('distillate')).toBe('Distillate');
    expect(portLabel('vapour')).toBe('Vapour outlet');
    expect(portLabel('liquid')).toBe('Liquid outlet');
    expect(portLabel('vapour', 'column')).toBe('Vapour distillate');
    expect(portLabel('side_cut_a')).toBe('Side cut a');
    expect(portLabel('main2')).toBe('Main2');
    expect(portLabel('in2x')).toBe('In2x');
    expect(portLabel('distillate', 'column')).toBe('Distillate');
    expect(portLabel('feed2', 'column')).toBe('Feed 2');
  });

  it('offer an inlet every stream no unit takes, and every open outlet but its own', () => {
    expect(sourcesFor(sheet, 'k', portOf('k', 'in'))).toEqual([
      { value: 's:s1', label: 's1', stream: 's1', open: null },
      { value: 's:spare', label: 'spare', stream: 'spare', open: null },
      { value: 's:s2', label: 's2', stream: 's2', open: null },
      { value: 's:end', label: 'end', stream: 'end', open: null },
      { value: 'o:h:out', label: "h's outlet", stream: null, open: { node: 'unit:h', port: 'out' } },
    ]);
    expect(sourcesFor(sheet, 'h', portOf('h', 'in')).map((s) => s.value)).toEqual(['s:spare', 's:s2', 's:end']);
  });

  it('join an inlet to a stream or to an open outlet, or open it', () => {
    const [own, spare] = sourcesFor(sheet, 'k', portOf('k', 'in'));
    const open = must(sourcesFor(sheet, 'k', portOf('k', 'in')).at(-1));
    expect(joinOps(sheet, 'k', portOf('k', 'in'), must(spare))).toEqual([
      { op: 'connect', unit: 'k', port: 'in', stream: 'spare' },
    ]);
    expect(joinOps(sheet, 'k', portOf('k', 'in'), must(own))).toEqual([
      { op: 'connect', unit: 'k', port: 'in', stream: 's1' },
    ]);
    expect(joinOps(sheet, 'k', portOf('k', 'in'), null)).toEqual([
      { op: 'connect', unit: 'k', port: 'in', stream: '' },
    ]);
    // An outlet that has gone since joins nothing.
    const gone = { value: '', label: '', stream: null, open: { node: 'unit:gone', port: 'out' } };
    expect(joinOps(sheet, 'k', portOf('k', 'in'), gone)).toEqual([]);
    // Both ends of a new stream, the open outlet's and the inlet.
    const both = joinOps(sheet, 'k', portOf('k', 'in'), open);
    expect(both.map((o) => (o.op === 'connect' ? [o.unit, o.port, o.stream] : o.op))).toEqual([
      ['h', 'out', 'h_out1'],
      ['k', 'in', 'h_out1'],
    ]);
  });

  it("name an outlet's stream, rename it at every use, or let it go at both ends", () => {
    expect(outletOps(sheet, 'h', portOf('h', 'out'), ' warm ')).toEqual([
      { op: 'connect', unit: 'h', port: 'out', stream: 'warm' },
    ]);
    expect(outletOps(sheet, 's', portOf('s', 'out1'), 'half')).toEqual([
      { op: 'rename', kind: 'stream', from: 's1', to: 'half' },
    ]);
    expect(outletOps(sheet, 's', portOf('s', 'out1'), 's1 ')).toEqual([]);
    expect(outletOps(sheet, 'h', portOf('h', 'out'), ' ')).toEqual([]);
    const gone = [
      { op: 'connect', unit: 's', port: 'out', stream: '', index: 0 },
      { op: 'connect', unit: 'k', port: 'in', stream: '' },
    ];
    expect(outletOps(sheet, 's', portOf('s', 'out1'), '')).toEqual(gone);
    expect(disconnectOps(sheet, 's1')).toEqual(gone);
    // A feed's stream has one end in a unit; a product's too.
    expect(disconnectOps(sheet, 'a')).toEqual([{ op: 'connect', unit: 'm', port: 'in', stream: '', index: 0 }]);
    expect(disconnectOps(sheet, 's2')).toEqual([{ op: 'connect', unit: 's', port: 'out', stream: '', index: 1 }]);
  });

  const column: SheetUnit = {
    name: 'c',
    type: 'column',
    ports: [port('feed', 'in', 'a'), port('distillate', 'out', 'd'), port('bottoms', 'out', 'b')],
  };

  it('may grow and shrink where the type lets them', () => {
    expect(mayAdd(unit('m'), {}, 'in')).toBe(true);
    expect(mayAdd(unit('m'), {}, 'out')).toBe(false);
    expect(mayAdd(unit('h'), {}, 'in')).toBe(false);
    expect(mayAdd(unit('s'), { fractions: [0.5, 0.5] }, 'out')).toBe(true);
    expect(mayAdd(unit('s'), null, 'out')).toBe(true);
    // One outlet's flow, the other the rest: two outlets, no more.
    expect(mayAdd(unit('s'), { flows: { out1: '1 mol/s' } }, 'out')).toBe(false);
    expect(mayAdd(column, {}, 'in')).toBe(true);
    expect(mayAdd(column, {}, 'out')).toBe(false);
    // Ports named one by one (in1 = …) have no list to add to.
    const named: SheetUnit = { ...unit('m'), ports: [port('in1', 'in', 'a'), port('in2', 'in', 'b')] };
    expect(mayAdd(named, {}, 'in')).toBe(false);
    expect(mayTake(unit('m'), 'in')).toBe(false);
    const three: SheetUnit = { ...unit('m'), ports: [...unit('m').ports, port('in3', 'in', 'x', 'in', 2)] };
    expect(mayTake(three, 'in')).toBe(true);
    expect(mayTake(three, 'out')).toBe(false);
    expect(mayTake({ ...three, ports: three.ports.map((p) => ({ ...p, key: p.name, index: null })) }, 'in')).toBe(
      false,
    );
    expect(mayTake(column, 'in')).toBe(false);
    expect(mayTake({ ...column, ports: [...column.ports, port('feed2', 'in', '')] }, 'in')).toBe(true);
    expect(mayTake({ ...column, ports: [...column.ports, port('feed2', 'in', '')] }, 'out')).toBe(false);
    // A drum, a decanter and a Python unit of one inlet keep it, and may have more.
    const sides: [string, 'in' | 'out', boolean][] = [
      ['flash_drum', 'in', true],
      ['flash_drum', 'out', false],
      ['decanter', 'in', true],
      ['decanter', 'out', false],
      ['python', 'in', true],
      ['python', 'out', true],
      ['valve', 'in', false],
      ['valve', 'out', false],
    ];
    for (const [type, dir, may] of sides) {
      const of = (n: number): SheetUnit => ({
        name: 'd',
        type,
        ports: Array.from({ length: n }, (_, i) => port(`${dir}${i + 1}`, dir, 'a', dir, n > 1 ? i : null)),
      });
      expect(mayAdd(of(1), {}, dir), `${type} ${dir}`).toBe(may);
      expect(mayTake(of(1), dir), `${type} ${dir}`).toBe(false);
      expect(mayTake(of(2), dir), `${type} ${dir}`).toBe(may);
    }
    // A mixer with none yet may have its first.
    expect(mayAdd({ ...unit('m'), ports: [] }, {}, 'in')).toBe(true);
  });

  it('add a port at the end of the list, a share or a stage with it', () => {
    const set = (u: string, key: (string | number)[], value: unknown) => ({
      op: 'set',
      key: ['unit', u, ...key],
      value,
    });
    expect(addPortOps(unit('m'), {}, 'in')).toEqual([set('m', ['in', 2], '')]);
    expect(addPortOps(unit('s'), { fractions: [0.5, 0.5] }, 'out')).toEqual([
      set('s', ['out', 2], ''),
      set('s', ['fractions', 2], ''),
    ]);
    expect(addPortOps(unit('s'), {}, 'out')).toEqual([set('s', ['out', 2], '')]);
    expect(addPortOps(unit('s'), null, 'out')).toEqual([set('s', ['out', 2], '')]);
    // One inlet written alone becomes a list of two.
    const drum: SheetUnit = { name: 'd', type: 'flash_drum', ports: [port('in', 'in', 'a')] };
    expect(addPortOps(drum, {}, 'in')).toEqual([set('d', ['in'], ['a', ''])]);
    // A column's next feed by a name of its own, with its stage to come.
    expect(addPortOps(column, { feeds: { feed: 10 } }, 'in')).toEqual([
      set('c', ['feeds', 'feed2'], ''),
      set('c', ['feed2'], ''),
    ]);
    expect(addPortOps(column, { feeds: { feed: 10, feed3: 5 } }, 'in')[0]).toEqual(set('c', ['feeds', 'feed4'], ''));
    expect(addPortOps(column, null, 'in')[0]).toEqual(set('c', ['feeds', 'feed1'], ''));
    expect(addPortOps({ ...column, ports: [] }, {}, 'in')).toEqual([
      set('c', ['feeds', 'feed1'], ''),
      set('c', ['feed1'], ''),
    ]);
    // Its one inlet written `in = "a"`: a list of two now, in their feeds' order.
    const single: SheetUnit = { ...column, ports: [port('feed', 'in', 'a', 'in'), port('bottoms', 'out', 'b')] };
    expect(addPortOps(single, { feeds: { feed: 10 } }, 'in')).toEqual([
      set('c', ['feeds', 'feed2'], ''),
      set('c', ['in'], ['a', '']),
    ]);
    const listed: SheetUnit = {
      ...column,
      ports: [port('feed', 'in', 'a', 'in', 0), port('two', 'in', 'b', 'in', 1), port('bottoms', 'out', 'b')],
    };
    expect(addPortOps(listed, { feeds: { feed: 10, two: 5 } }, 'in')).toEqual([
      set('c', ['feeds', 'feed3'], ''),
      set('c', ['in', 2], ''),
    ]);
  });

  it('take a port away with its share or its stage, and open what took its stream', () => {
    const remove = (u: string, ...key: (string | number)[]) => ({ op: 'remove', key: ['unit', u, ...key] });
    expect(takePortOps(sheet, unit('s'), { fractions: [0.4, 0.6] }, portOf('s', 'out1'))).toEqual([
      { op: 'connect', unit: 'k', port: 'in', stream: '' },
      remove('s', 'out', 0),
      remove('s', 'fractions', 0),
    ]);
    // A product's outlet has nothing to open, and a share not there none to take.
    expect(takePortOps(sheet, unit('s'), { fractions: [1] }, portOf('s', 'out2'))).toEqual([remove('s', 'out', 1)]);
    expect(takePortOps(sheet, unit('s'), null, portOf('s', 'out2'))).toEqual([remove('s', 'out', 1)]);
    expect(takePortOps(sheet, unit('m'), {}, portOf('m', 'in1'))).toEqual([remove('m', 'in', 0)]);
    const two: SheetUnit = { ...column, ports: [...column.ports, port('feed2', 'in', 'a')] };
    expect(takePortOps(sheet, two, {}, must(two.ports.at(-1)))).toEqual([
      remove('c', 'feeds', 'feed2'),
      remove('c', 'feed2'),
    ]);
  });
});

describe('what a run through time needs', () => {
  const set = (key: string, value: unknown) => ({ op: 'set', key: ['unit', 'u', ...key.split('/')], value });
  const drum = must(forms.flash_drum);
  const section = (label: string) => must(drum.find((s) => s.label === label));
  const volume = quantities('flash_drum').find((f) => f.key === 'volume') as QuantityField;

  it('shows a vessel once it has a volume, and until then the volume alone', () => {
    const holdsIt = section('Holds material in a dynamic run');
    const keysIn = (table: Table | null) =>
      drum.flatMap((s) => (s.after ? shownFields(s, table) : [])).map((f) => ('key' in f ? f.key : f.kind));
    expect(keysIn({ type: 'flash_drum' })).toEqual(['volume']);
    expect(keysIn(null)).toEqual(['volume']);
    expect(keysIn({ volume: '' })).toEqual(['volume']);
    expect(keysIn({ volume: '2 m3' })).toEqual([
      'volume',
      'shape',
      'height_to_diameter',
      'pressure',
      'level',
      'vapour_flow',
      'liquid_flow',
      'start.T',
      'oneof',
      'part',
    ]);
    expect(shownFields(must(drum[0]), null)).toBe(must(drum[0]).fields);
    expect(shownFields(holdsIt, { volume: '2 m3' })).toBe(holdsIt.fields);
  });

  it('takes what a vessel is with its volume, and nothing else with anything', () => {
    const table = { volume: '2 m3', level: 0.4, start: { T: '300 K' }, liquid_flow: '1 mol/s', P: '1 bar' };
    expect(writeOps('u', table, volume, null)).toEqual([
      set('level', null),
      set('start', null),
      set('liquid_flow', null),
      set('volume', null),
    ]);
    expect(writeOps('u', table, volume, '3 m3')).toEqual([set('volume', '3 m3')]);
    expect(writeOps('u', null, volume, null)).toEqual([set('volume', null)]);
    const level = quantities('flash_drum').find((f) => f.key === 'level') as QuantityField;
    expect(writeOps('u', table, level, null)).toEqual([set('level', null)]);
    // Every key that means nothing without another is one of its form's, and the makers refuse each.
    for (const type of Object.keys(forms))
      for (const f of quantities(type))
        for (const k of f.holds ?? []) expect(keysOf(type).has(k), `${type}.${k}`).toBe(true);
  });

  it('says how full a vessel starts by its amount or its pressure, its other settings kept', () => {
    const by = oneOf('flash_drum', 'Filled by');
    expect(chooseOps('u', { start: { P: '1 bar' } }, by, 0)).toEqual([set('start/P', null), set('start/amount', '')]);
    expect(chooseOps('u', { start: { T: '300 K', amount: '1 mol' } }, by, 1)).toEqual([
      set('start/amount', null),
      set('start/P', ''),
    ]);
    expect(chooseOps('u', {}, by, 0)).toEqual([set('start', { amount: '' })]);
    // Given no way, the table with nothing left in it goes; as it does for one given outside it.
    expect(chooseOps('u', { start: { amount: '1 mol' } }, by, null)).toEqual([set('start', null)]);
    const level = { ...must(by.options[0]), key: 'level' };
    const either = { ...by, options: [level, must(by.options[1])] };
    expect(chooseOps('u', { start: { P: '1 bar' } }, either, 0)).toEqual([set('start', null), set('level', '')]);
  });

  it('starts with fractions that add up to 1, the other of two worked out', () => {
    const two = ['a', 'b'];
    expect(startFractions(two, { a: '0.3', b: '' }, 'a')).toEqual({ a: 0.3, b: 0.7 });
    expect(startFractions(two, { a: '0.3', b: '40 %' }, 'b')).toEqual({ a: 0.6, b: 0.4 });
    expect(startFractions(two, { a: '1', b: '' }, 'a')).toEqual({ a: 1, b: 0 });
    expect(startFractions(two, { a: '0', b: '' }, 'a')).toEqual({ a: 0, b: 1 });
    expect(startFractions(two, { a: '1.1', b: '' }, 'a')).toEqual({ a: 1.1, b: '' });
    expect(startFractions(two, { a: '-1', b: '' }, 'a')).toEqual({ a: -1, b: '' });
    expect(startFractions(two, { a: 'x', b: '0.2' }, 'a')).toEqual({ a: 'x', b: 0.2 });
    expect(startFractions(two, { a: '', b: '0.2' }, 'a')).toEqual({ a: '', b: 0.2 });
    expect(startFractions(two, { a: '', b: '' }, 'a')).toBeNull();
    expect(startFractions(['a', 'b', 'c'], { a: '0.3', c: '0.5' }, 'a')).toEqual({ a: 0.3, b: '', c: 0.5 });
    expect(startFractions(['a'], { a: '1' }, 'a')).toEqual({ a: 1 });
  });

  it('lets a tank have no inlet, or as many as it takes', () => {
    const tank = (...ins: SheetPort[]): SheetUnit => ({
      name: 't',
      type: 'tank',
      ports: [...ins, port('out', 'out', 'x')],
    });
    expect(mayAdd(tank(), {}, 'in')).toBe(true);
    expect(mayTake(tank(), 'in')).toBe(false);
    expect(mayTake(tank(port('in1', 'in', 'a', 'in')), 'in')).toBe(true);
    expect(mayTake(tank(port('in1', 'in', 'a', 'in', 0)), 'in')).toBe(true);
    expect(mayTake(tank(port('in1', 'in', 'a', 'in')), 'out')).toBe(false);
    const one = tank(port('in1', 'in', 'a', 'in'));
    expect(takePortOps(sheet, one, {}, must(one.ports[0]))).toEqual([{ op: 'remove', key: ['unit', 't', 'in'] }]);
    expect(addPortOps(tank(), {}, 'in')).toEqual([{ op: 'set', key: ['unit', 't', 'in'], value: [''] }]);
  });

  it('says what is still needed of a vessel by its own names', () => {
    const lack = (key: string, one_of: string[] = []) => ({ unit: 'u', key, one_of });
    expect(toDo(lack('start.T'), 'flash_drum', '')).toBe('Give u its starting temperature.');
    expect(toDo(lack('start.mole_fractions'), 'tank', '')).toBe('Give u what it starts with.');
    expect(toDo(lack('volume'), 'tank', '')).toBe('Give u its volume.');
    expect(unitsFor('amount', must(builtIn[2]).units, {} as Choices)).toEqual(['lbmol', 'mol', 'kmol']);
    expect(unitsFor('amount', must(builtIn[0]).units, {} as Choices)).toEqual(['mol', 'kmol', 'lbmol']);
  });
});

describe('a unit put down', () => {
  const dr = drawingOf(sheet);
  const values = (type: string, stream: string | null) => newUnit(sheet, type, stream).values;

  it('has its type and its ports, open, and no setting made up', () => {
    const none = Object.fromEntries(Object.keys(forms).map((t) => [t, values(t, null)]));
    expect(none).toEqual({
      ...Object.fromEntries(
        [
          'heater',
          'valve',
          'pump',
          'compressor',
          'expander',
          'conversion_reactor',
          'equilibrium_reactor',
          'gibbs_reactor',
          'cstr',
          'pfr',
          'python',
          'tank',
        ].map((t) => [t, { type: t, in: '', out: '' }]),
      ),
      mixer: { type: 'mixer', in: ['', ''], out: '' },
      splitter: { type: 'splitter', in: '', out: ['', ''] },
      component_separator: { type: 'component_separator', in: '', out: ['', ''] },
      heat_exchanger: { type: 'heat_exchanger', hot_in: '', cold_in: '', hot_out: '', cold_out: '' },
      flash_drum: { type: 'flash_drum', in: '', vapour: '', liquid: '' },
      decanter: { type: 'decanter', in: '', vapour: '', light: '', heavy: '' },
      column: { type: 'column', feed: '', distillate: '', bottoms: '', feeds: { feed: '' } },
      shortcut_column: { type: 'shortcut_column', feed: '', distillate: '', bottoms: '' },
    });
  });

  it('takes a fraction as a percentage, and nothing else as one', () => {
    expect(['80%', '80 %', '2.5%', '7%', '1e1 %', '−5%'].map((t) => typedQuantity(t, '', 'fraction'))).toEqual([
      0.8, 0.8, 0.025, 0.07, 0.1, -0.05,
    ]);
    expect(typedQuantity('high%', '', 'fraction')).toBe('high%');
    expect(typedQuantity('%', '', 'fraction')).toBe('%');
    expect(typedQuantity('5% x', '', 'fraction')).toBe('5% x');
    expect(typedQuantity('80%', '')).toBe('80%');
    expect(typedQuantity('80%', '', 'number')).toBe('80%');
    expect(typedQuantity('80%', 'K', 'temperature')).toBe('80%');
  });

  it('is called by one word and its number', () => {
    const names = Object.keys(forms).map((t) => newUnit(sheet, t, null).name.replace(/1$/, ''));
    expect(names.filter((n) => /[_\d]/.test(n) || n.length > 10)).toEqual([]);
    const two = ['heat_exchanger', 'flash_drum', 'component_separator', 'conversion_reactor', 'equilibrium_reactor'];
    expect([...two, 'gibbs_reactor', 'shortcut_column', 'cstr'].map((t) => newUnit(sheet, t, null).name)).toEqual([
      'exchanger1',
      'drum1',
      'separator1',
      'reactor1',
      'reactor1',
      'reactor1',
      'shortcut1',
      'cstr1',
    ]);
  });

  it('on a stream takes it, its first outlet going on as the stream did', () => {
    expect(values('mixer', 's1')).toEqual({ type: 'mixer', in: ['s1', ''], out: 'mixer1_out' });
    expect(values('splitter', 's1')).toEqual({
      type: 'splitter',
      in: 's1',
      out: ['splitter1_out1', 'splitter1_out2'],
    });
    expect(values('flash_drum', 's1')).toEqual({
      type: 'flash_drum',
      in: 's1',
      vapour: 'drum1_vapour',
      liquid: 'drum1_liquid',
    });
    // An exchanger's hot side takes it; its cold side is open whole.
    expect(values('heat_exchanger', 's1')).toEqual({
      type: 'heat_exchanger',
      hot_in: 's1',
      cold_in: '',
      hot_out: 'exchanger1_hot_out',
      cold_out: '',
    });
    expect(insertOps(sheet, dr, 'column', 's1', { x: 3, y: 4 }, false)).toEqual({
      name: 'column1',
      ops: [
        {
          op: 'add',
          table: ['unit', 'column1'],
          values: {
            type: 'column',
            feed: 's1',
            distillate: 'column1_distillate',
            bottoms: 'column1_bottoms',
            feeds: { feed: '' },
          },
        },
        { op: 'connect', unit: 'k', port: 'in', stream: 'column1_distillate' },
        { op: 'move', unit: 'column1', at: [3, 4] },
      ],
    });
    // On a product nothing took it, so nothing is joined, and the tag is its own product's.
    const s2 = must(dr.nodes.find((n) => n.id === 'product:s2'));
    const end = must(s2.d.ports[0]);
    const tag = { op: 'move', stream: 'valve1_out', at: [s2.x + end.x, s2.y + end.y] };
    const alone = insertOps(sheet, dr, 'valve', 's2', { x: 3, y: 4 }, false).ops;
    expect(alone.map((o) => o.op)).toEqual(['add', 'move', 'move']);
    expect(alone.slice(1)).toEqual([tag, { op: 'move', unit: 'valve1', at: [3, 4] }]);
    // Every place written: s2 has none now, and every other block's is its own.
    const whole = insertOps(sheet, dr, 'valve', 's2', { x: 3, y: 4 }, true).ops;
    const was = moveOps(dr, new Map(), true);
    expect(whole.slice(1, -1)).toEqual(was.map((o) => (o.stream === 's2' ? tag : o)));
    // Of two products, the one it's put on the way to; and a feed nothing takes keeps its own tag's place.
    const two = { ...sheet, feeds: [...sheet.feeds, 'spare'], products: ['s0', ...sheet.products] };
    const on = drawingOf(two);
    const ops = (stream: string) => insertOps(two, on, 'valve', stream, { x: 3, y: 4 }, false).ops;
    const s2on = must(on.nodes.find((n) => n.id === 'product:s2'));
    expect(ops('s2')[1]).toEqual({ op: 'move', stream: 'valve1_out', at: [s2on.x + must(s2on.d.ports[0]).x, s2on.y + must(s2on.d.ports[0]).y] }); // prettier-ignore
    expect(on.nodes.some((n) => n.id === 'feed:spare')).toBe(true);
    expect(ops('spare').map((o) => o.op)).toEqual(['add', 'move']);
    // On nothing, every tag is where it was.
    expect(insertOps(sheet, dr, 'valve', null, { x: 3, y: 4 }, true).ops.slice(1, -1)).toEqual(was);
  });

  it('names its outlets by the unit and port, numbered where taken, spelled as a bare name', () => {
    expect(freshOutlet(sheet, 'k', 'out')).toBe('k_out');
    expect(freshOutlet(sheet, 'm', 'out')).toBe('m_out_1');
    expect(freshOutlet(sheet, 'let down', 'out')).toBe('let_down_out');
    const clash = { ...sheet, feeds: [...sheet.feeds, 'k_out'] };
    expect(freshOutlet(clash, 'k', 'out')).toBe('k_out_1');
    const u: LoadedSheet = { ...sheet, units: [...sheet.units, { name: 'k_out', type: 'valve', ports: [] }] };
    expect(freshOutlet(u, 'k', 'out')).toBe('k_out_1');
  });
});

describe("a form's parts", () => {
  it("splits two outlets by one's share, the other what's left", () => {
    expect(splitRest(2, [0.5, 0.5], 0, 0.3)).toEqual([0.3, 0.7]);
    expect(splitRest(2, [], 1, 0.1)).toEqual([0.9, 0.1]);
    expect(splitRest(2, [], 0, 1)).toEqual([1, 0]);
    expect(splitRest(2, [], 0, 0)).toEqual([0, 1]);
    // Out of range or not a number: only the one typed.
    expect(splitRest(2, [0.5, 0.5], 0, 1.2)).toEqual([1.2, 0.5]);
    expect(splitRest(2, [0.5, 0.5], 0, -0.1)).toEqual([-0.1, 0.5]);
    expect(splitRest(2, [0.5, 0.5], 0, null)).toEqual(['', 0.5]);
    expect(splitRest(2, [0.5, 0.5], 0, 'a')).toEqual(['a', 0.5]);
  });

  it("splits three outlets or more so, the one left empty or the last of the others taking what's left", () => {
    expect(splitRest(3, [0.2, 0.3], 0, 0.5)).toEqual([0.5, 0.3, 0.2]);
    expect(splitRest(3, [0.2, 0.3, 0.5], 0, 0.4)).toEqual([0.4, 0.3, 0.3]);
    expect(splitRest(3, [0.2, 0.3, 0.5], 2, 0.6)).toEqual([0.2, 0.2, 0.6]);
    expect(splitRest(4, [0.1, '', 0.2, 0.3], 3, 0.4)).toEqual([0.1, 0.3, 0.2, 0.4]);
    expect(splitRest(3, ['20 %', '30 %', '50 %'], 0, 0.1)).toEqual([0.1, '30 %', 0.6]);
    // Rounding over 1 is nothing left, not less.
    expect(splitRest(4, [0.5, 0.2, 0.1, 0.2], 0, 0.7)).toEqual([0.7, 0.2, 0.1, 0]);
    expect(splitRest(4, [0.5, 0.56, 0.11, 0.2], 0, 0.33)).toEqual([0.33, 0.56, 0.11, 0]);
    // Two empty, one that isn't a number, or more than there is: only the one typed.
    expect(splitRest(3, [], 0, 0.5)).toEqual([0.5, '', '']);
    expect(splitRest(3, [0.2, 'a', 0.5], 0, 0.4)).toEqual([0.4, 'a', 0.5]);
    expect(splitRest(3, [0.2, 0.7, 0.1], 0, 0.4)).toEqual([0.4, 0.7, 0.1]);
    expect(splitRest(3, [0.2, 0.3, 0.5], 1, null)).toEqual([0.2, '', 0.5]);
    expect(splitRest(1, [], 0, 1)).toEqual([1]);
  });

  it('reads a fraction as a number or a percentage', () => {
    expect(['0.5', ' 50% ', '50 %', '1e-3', '0'].map(fractionOf)).toEqual([0.5, 0.5, 0.5, 1e-3, 0]);
    for (const s of ['', 'x', '5 K', '%', '1/2']) expect(fractionOf(s)).toBeNaN();
  });

  it('typesets a reaction that reads, and none that does not', () => {
    const both = equationOf('CH4 + H2O = CO + 3 H2', ['CH4', 'H2O', 'CO', 'H2'], [], true);
    expect(both?.unicode).toMatch(/⇌/);
    expect(both?.latex).toContain('rightleftharpoons');
    expect(equationOf('CH4 + H2O = CO + 3 H2', ['CH4', 'H2O', 'CO', 'H2'], [], false)?.unicode).not.toMatch(/⇌/);
    expect(equationOf('CH4 + H2O', ['CH4', 'H2O'], [], true)).toBeNull();
    // A component whose name begins with a number is one, not two of another.
    expect(equationOf('1-butene = 2-butene', ['1-butene', '2-butene'], [], true)?.unicode).toBe('1-butene ⇌ 2-butene');
  });

  it('opens a folded section that has something in it', () => {
    const [, , catalyst, integration] = must(forms.pfr);
    expect(holds(must(catalyst), { catalyst: { loading: '1 kg/m^3' } })).toBe(true);
    expect(holds(must(catalyst), { catalyst: {} })).toBe(false);
    expect(holds(must(catalyst), null)).toBe(false);
    expect(holds(must(integration), { rtol: 1e-6 })).toBe(true);
    const column = must(forms.column);
    expect(holds(must(column[2]), { subcooling: '5 K' })).toBe(true);
    expect(holds(must(column[3]), { draws: [] })).toBe(true);
    expect(holds(must(column[4]), { draws: [] })).toBe(false);
  });

  it("offers the file's own models, not the flowsheet's settings", () => {
    expect(
      modelNames({
        model: { equation: 'PR', pairs: { kij: 1 }, water: { equation: 'IF97' }, wet: { liquid: 'NRTL' }, x: [1] },
      }),
    ).toEqual(['water', 'wet']);
    expect(modelNames({ model: { equation: 'PR' } })).toEqual([]);
    expect(modelNames({})).toEqual([]);
    expect(modelNames(null)).toEqual([]);
  });
});
