import { describe, expect, test } from 'vitest';
import type { Table } from '../src/lib/basis';
import {
  clash,
  draftOps,
  errorUnits,
  freshPlan,
  gainWords,
  groupsFor,
  inputGroups,
  inputName,
  inputWords,
  needs,
  newChange,
  newDraft,
  newFree,
  newRead,
  pasted,
  readDraft,
  refusedAt,
  runs,
  summary,
  tableOf,
  timeUnits,
  whyNot,
  withInput,
  withMeasured,
  withReads,
  type ControllerDraft,
  type Draft,
  type DynamicDraft,
  type Input,
  type PlanKind,
  type ReconcileDraft,
} from '../src/lib/planform';
import { must } from './must';

// The forms of a reconciliation, a controller and a run through time (M13
// step 17). What each writes is held to the readers in planform.test.ts.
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
const opening = input('unit.valve.opening', '0.5', { unit: '', quantity: '', controller: 'pressure' });
const duty = input('unit.drum.duty', '5 kW', { unit: 'W', quantity: 'power' });
const flow = input('feed.feed.flow', '10 mol/s', { unit: 'mol/s', quantity: 'molar_flow' });
const volume = input('unit.drum.volume', '2 m3', { still: "it's what the vessel is" });
const point = input('controller.pressure.set_point', '10 bar', { unit: 'Pa', quantity: 'pressure' });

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
  range: ['0 bar', '20 bar'],
  gain: 4,
  integral_time: '60 s',
};
const turndown: Table = {
  lasts: '30 min',
  every: '1 min',
  changes: [
    { at: '5 min', set: 'controller.pressure.set_point', to: '12 bar' },
    { at: '15 min', set: 'feed.feed.flow', to: '12 mol/s', over: '2 min' },
  ],
  record: { gas: 'gas.F', split: 'fuel.F' },
};
const recon = readDraft('reconcile', 'x', monday) as ReconcileDraft;
const ctl = readDraft('controller', 'x', pressure) as ControllerDraft;
const run = readDraft('dynamic', 'x', turndown) as DynamicDraft;
const none = { text: '', unit: '' };
const min = { text: '', unit: 'min' };

describe('what may be chosen', () => {
  const groups = inputGroups({
    feeds: [{ name: 'feed', inputs: [flow] }],
    units: [{ name: 'drum', type: 'flash_drum', inputs: [duty, volume] }],
    controllers: [{ name: 'pressure', inputs: [point] }],
  });

  test('a controller’s set point is a run’s to change, and nothing else’s', () => {
    expect(groups.map((g) => g.type)).toEqual(['feed', 'flash_drum', 'controller']);
    expect(groupsFor(groups, 'change')).toEqual(groups);
    expect(groupsFor(groups, 'vary').map((g) => g.name)).toEqual(['feed', 'drum']);
    expect(groupsFor(groups, 'move').map((g) => g.name)).toEqual(['feed', 'drum']);
    expect(inputGroups({ feeds: null, units: null })).toEqual([]);
    expect(inputName(groups, point.key)).toBe('pressure: set point');
    expect(inputWords('controller', 'set_point')).toBe('Set point');
    expect(inputWords('flash_drum', 'start.mole_fractions.methane')).toBe('Starting fraction of methane');
    expect(inputWords('flash_drum', 'start.T')).toBe('Starting temperature');
    expect(inputWords('valve', 'opening')).toBe('Opening');
  });

  test('and why not', () => {
    const stuck = input('k', '1 K', { why: 'spec s varies it', still: 'spec s varies it, to meet its target' });
    expect(whyNot(stuck, 'vary')).toBe('spec s varies it');
    expect(whyNot(stuck, 'move')).toBe('spec s varies it, to meet its target');
    expect(whyNot(volume, 'vary')).toBe('');
    expect(whyNot(volume, 'change')).toBe("it's what the vessel is");
    expect(whyNot(opening, 'vary')).toBe('');
    expect(whyNot(opening, 'move')).toBe('controller pressure moves it already');
    expect(whyNot(opening, 'move', 'pressure')).toBe('');
    expect(whyNot(opening, 'move', 'level')).toBe('controller pressure moves it already');
    expect(whyNot(opening, 'change')).toBe('controller pressure moves it: change its set point');
    expect(whyNot(duty, 'move')).toBe('');
  });

  test('which kinds run, and a new one’s name', () => {
    const kinds: PlanKind[] = ['spec', 'study', 'optimize', 'reconcile', 'controller', 'dynamic'];
    expect(kinds.filter(runs)).toEqual(['study', 'optimize', 'reconcile', 'dynamic']);
    expect(kinds.map((k) => freshPlan(k, []))).toEqual([
      'spec1',
      'study1',
      'optimisation1',
      'reconcile1',
      'controller1',
      'run1',
    ]);
  });
});

describe('a new one', () => {
  test('begun from an input changes it, in its own unit', () => {
    const change = { at: min, key: flow.key, ramps: false, to: { text: '', unit: 'mol/s' }, over: min };
    expect(newDraft('dynamic', 'd', flow).changes).toEqual([change]);
    expect(newFree()).toEqual({ key: '', least: none, most: none });
    expect(timeUnits).toEqual(['s', 'min', 'h']);
  });

  test('is empty, times in minutes', () => {
    expect(newDraft('reconcile', 'r')).toEqual({
      kind: 'reconcile',
      name: 'r',
      readings: [{ text: '', value: none, error: none, used: true }],
      vary: [{ key: '', least: none, most: none }],
    });
    expect(newDraft('controller', 'c', duty)).toEqual({
      kind: 'controller',
      name: 'c',
      reads: '',
      set: none,
      moves: duty.key,
      action: '',
      lo: { text: '', unit: 'kW' },
      hi: { text: '', unit: 'kW' },
      gain: '',
      integral: min,
      derivative: min,
      low: none,
      high: none,
      lag: { text: '', unit: 's' },
    });
    expect(newDraft('controller', 'c').lo).toEqual(none);
    expect(newDraft('dynamic', 'd')).toEqual({
      kind: 'dynamic',
      name: 'd',
      lasts: min,
      from: 'steady',
      every: min,
      changes: [],
      record: [],
      tol: '',
    });
    expect(newDraft('reconcile', 'r', duty).vary[0]).toEqual(newFree(duty.key, 'kW'));
    expect(newChange()).toEqual({ at: min, key: '', ramps: false, to: none, over: min });
  });

  test('needs what a file must have, in the form’s order', () => {
    expect(needs(newDraft('reconcile', 'r'))).toEqual([
      'readings.0.text',
      'readings.0.value',
      'readings.0.error',
      'vary.0',
    ]);
    expect(needs({ ...recon, readings: [], vary: [] })).toEqual(['readings.0.text', 'vary.0']);
    expect(needs({ ...recon, name: ' ' })).toEqual(['name']);
    // A range wanted of what has a unit, and of a pure number only once half of it's given.
    expect(needs(newDraft('controller', 'c'))).toEqual(['reads', 'set', 'moves', 'action', 'gain']);
    expect(needs(newDraft('controller', 'c', duty))).toEqual(['reads', 'set', 'action', 'lo', 'hi', 'gain']);
    expect(needs({ ...ctl, lo: { text: '0.1', unit: '' } })).toEqual(['hi']);
    expect(needs({ ...ctl, hi: { text: '0.1', unit: '' } })).toEqual(['lo']);
    expect(needs({ ...ctl, low: { text: '', unit: 'bar' }, high: { text: '', unit: 'bar' } })).toEqual(['low', 'high']);
    expect(needs({ ...ctl, low: { text: '', unit: 'bar' }, high: none })).toEqual(['low', 'high']);
    expect(needs({ ...ctl, low: none, high: { text: '', unit: 'bar' } })).toEqual(['low', 'high']);
    expect(needs(newDraft('dynamic', 'd'))).toEqual(['lasts']);
    expect(needs({ ...run, changes: [newChange()] })).toEqual(['changes.0.at', 'changes.0', 'changes.0.to']);
    expect(needs({ ...run, changes: [{ ...must(run.changes[0]), ramps: true }] })).toEqual(['changes.0.over']);
    expect(needs({ ...run, record: [{ name: '', text: ' ' }] })).toEqual(['record.0.name', 'record.0.text']);
  });

  test('clashes with itself', () => {
    const twice = { ...recon, vary: [must(recon.vary[0]), must(recon.vary[0])] };
    expect(clash(twice)).toEqual({ at: 'vary.1', why: 'It is varied already.' });
    expect(clash({ ...run, record: [must(run.record[0]), { name: 'gas ', text: 'x' }] })).toEqual({
      at: 'record.1.name',
      why: "There's already an output called gas.",
    });
    // Two instruments may read one thing, and a run change one input twice.
    expect(clash({ ...recon, readings: [must(recon.readings[0]), must(recon.readings[0])] })).toBeNull();
    expect(clash({ ...run, changes: [must(run.changes[0]), must(run.changes[0])] })).toBeNull();
    expect(clash(ctl)).toBeNull();
  });
});

describe('the file’s own', () => {
  test('its fields', () => {
    expect(recon.readings).toEqual([
      { text: 'feed.F', value: { text: '102', unit: 'mol/s' }, error: { text: '1.5', unit: 'mol/s' }, used: true },
      { text: 'gas.F', value: { text: '67.7', unit: 'mol/s' }, error: { text: '2', unit: '%' }, used: true },
      { text: 'cold.T', value: { text: '-41.6', unit: 'degC' }, error: { text: '0.5', unit: 'degC' }, used: false },
    ]);
    expect(recon.vary[1]).toEqual({
      key: 'unit.cooler.outlet_T',
      least: { text: '200', unit: 'K' },
      most: { text: '260', unit: 'K' },
    });
    expect(ctl).toMatchObject({
      action: 'direct',
      gain: '4',
      lo: none,
      low: { text: '0', unit: 'bar' },
      derivative: min,
    });
    expect(ctl.lag).toEqual({ text: '', unit: 's' });
    expect(run.changes.map((c) => c.ramps)).toEqual([false, true]);
    expect(run.changes[0]?.over).toEqual(min);
    expect(run.from).toBe('steady');
  });

  test('is written without the spaces typed round it, and only what is given', () => {
    const spaced = { ...recon, readings: recon.readings.map((r) => ({ ...r, text: ` ${r.text} ` })) };
    expect(tableOf(spaced)).toEqual(monday);
    expect(tableOf({ ...ctl, reads: ' drum.P ' })).toEqual(pressure);
    expect(tableOf({ ...ctl, lo: { text: '0.1', unit: '' } }).between).toEqual([0.1, null]);
    expect(tableOf({ ...ctl, hi: { text: '0.9', unit: '' } }).between).toEqual([null, 0.9]);
    expect(tableOf(readDraft('controller', 'x', { ...pressure, action: 'reverse' })).action).toBe('reverse');
    expect(tableOf({ ...run, tol: ' 1e-7 ' })).toEqual({ ...turndown, tol: 1e-7 });
    expect(tableOf({ ...run, tol: '  ' })).toEqual(turndown);
  });

  test('one limit alone gives the other its unit, and an error left out its reading’s', () => {
    const t: Table = {
      readings: [{ of: 'a.T', value: '1 bar' }],
      vary: [
        { key: 'k', least: '1 bar' },
        { key: 'l', most: '2 kW' },
      ],
    };
    const d = readDraft('reconcile', 'x', t) as ReconcileDraft;
    expect(d.readings[0]?.error).toEqual({ text: '', unit: 'bar' });
    expect(d.vary[0]?.most).toEqual({ text: '', unit: 'bar' });
    expect(d.vary[1]?.least).toEqual({ text: '', unit: 'kW' });
    expect(tableOf({ ...d, readings: recon.readings })).toEqual({ ...t, readings: monday.readings });
    // A range left out is asked for in the set point's unit, and a word the file can't mean is none.
    const c = readDraft('controller', 'x', { reads: 'a.P', set_point: '3 bar', action: 'up' }) as ControllerDraft;
    expect([c.low.unit, c.high.unit, c.action]).toEqual(['bar', 'bar', '']);
  });

  test('a table with things missing or of another kind is shown, not lost to a crash', () => {
    for (const kind of ['reconcile', 'controller', 'dynamic'] as const)
      for (const t of [{}, { readings: 3, vary: 3, changes: 3, record: 3, between: 3, range: [3] }])
        expect(needs(readDraft(kind, 'x', t as Table)).length).toBeGreaterThan(0);
  });
});

describe('the edits', () => {
  test('one field changed is that value alone', () => {
    const left = { ...recon, readings: recon.readings.map((r, i) => (i === 1 ? { ...r, used: false } : r)) };
    expect(draftOps('x', monday, left)).toEqual([
      { op: 'set', key: ['reconcile', 'x', 'readings', 1, 'use'], value: false },
    ]);
    const back = { ...recon, readings: recon.readings.map((r) => ({ ...r, used: true })) };
    expect(draftOps('x', monday, back)).toEqual([{ op: 'remove', key: ['reconcile', 'x', 'readings', 2, 'use'] }]);
    const later = { ...run, changes: run.changes.map((c) => ({ ...c, ramps: false })) };
    expect(draftOps('x', turndown, later)).toEqual([{ op: 'remove', key: ['dynamic', 'x', 'changes', 1, 'over'] }]);
    expect(draftOps('x', turndown, { ...run, from: 'start' })).toEqual([
      { op: 'set', key: ['dynamic', 'x', 'from'], value: 'start' },
    ]);
    expect(draftOps('x', turndown, { ...run, changes: [], record: [] })).toEqual([
      { op: 'remove', key: ['dynamic', 'x', 'changes'] },
      { op: 'remove', key: ['dynamic', 'x', 'record'] },
    ]);
    expect(draftOps('x', pressure, { ...ctl, low: none, high: none, name: 'PC' })).toEqual([
      { op: 'remove', key: ['controller', 'x', 'range'] },
      { op: 'rename', kind: 'controller', from: 'x', to: 'PC' },
    ]);
  });

  test('an expression recorded under another name keeps its place', () => {
    const named = (name: string) => ({ ...run, record: run.record.map((r, i) => (i ? r : { ...r, name })) });
    expect(draftOps('x', turndown, named('vapour'))).toEqual([
      { op: 'set', key: ['dynamic', 'x', 'record'], value: { vapour: 'gas.F', split: 'fuel.F' } },
    ]);
    expect(draftOps('x', turndown, { ...run, record: [...run.record, { name: 'd', text: 'd.F' }] })).toEqual([
      { op: 'set', key: ['dynamic', 'x', 'record', 'd'], value: 'd.F' },
    ]);
    expect(draftOps('x', turndown, { ...run, record: [must(run.record[1])] })).toEqual([
      { op: 'remove', key: ['dynamic', 'x', 'record', 'gas'] },
    ]);
    const changed = { ...run, record: run.record.map((r) => ({ ...r, text: 'a.F' })) };
    expect(draftOps('x', turndown, changed).length).toBe(2);
  });
});

describe('a refusal, taken to its field', () => {
  const at = (d: Draft, key: string) => refusedAt(d, 'x', { why: 'w', key: `${d.kind}.x.${key}` }).at;
  test.each([
    ['readings', 'readings.0.text'],
    ['readings[1]', 'readings.1.text'],
    ['readings[1].of', 'readings.1.text'],
    ['readings[2].use', 'readings.2.text'],
    ['readings[2].value', 'readings.2.value'],
    ['readings[2].error', 'readings.2.error'],
    ['vary', 'vary.0'],
    ['vary[1]', 'vary.1'],
    ['vary[1].key', 'vary.1'],
    ['vary[1].least', 'vary.1.least'],
    ['vary[0].most', 'vary.0.most'],
    ['other', ''],
  ])('a reconciliation’s %s', (key, field) => expect(at(recon, key)).toBe(field));
  test.each([
    ['reads', 'reads'],
    ['set_point', 'set'],
    ['moves', 'moves'],
    ['action', 'action'],
    ['between', 'lo'],
    ['range[1]', 'low'],
    ['gain', 'gain'],
    ['integral_time', 'integral'],
    ['derivative_time', 'derivative'],
    ['lag', 'lag'],
    ['other', ''],
  ])('a controller’s %s', (key, field) => expect(at(ctl, key)).toBe(field));
  test.each([
    ['lasts', 'lasts'],
    ['every', 'every'],
    ['from', 'from'],
    ['tol', 'tol'],
    ['changes[1]', 'changes.1'],
    ['changes[1].set', 'changes.1'],
    ['changes[0].at', 'changes.0.at'],
    ['changes[0].to', 'changes.0.to'],
    ['changes[1].over', 'changes.1.over'],
    ['record', 'record.0.text'],
    ['record.split', 'record.1.text'],
    ['other', ''],
  ])('a run’s %s', (key, field) => expect(at(run, key)).toBe(field));
  test('of a record named with a space after it', () => {
    const spaced = { ...run, record: run.record.map((r) => ({ ...r, name: `${r.name} ` })) };
    expect(at(spaced, 'record.split')).toBe('record.1.text');
  });
  test('of a record that has gone', () => expect(at({ ...run, record: [] }, 'record')).toBe(''));
});

describe('changes to a draft', () => {
  test('another input, its numbers kept where they still measure it', () => {
    const free = must(recon.vary[1]);
    const heater = input('unit.heater.outlet_T', '50 degC');
    const was = input('unit.cooler.outlet_T', '230 K');
    expect(withInput(free, heater, was)).toEqual({ ...free, key: heater.key });
    expect(withInput(free, duty, was)).toEqual(newFree(duty.key, 'kW'));
    const c = must(run.changes[1]);
    expect(withInput(c, duty, flow)).toEqual({ ...c, key: duty.key, to: { text: '', unit: 'kW' } });
    expect(withInput(c, { ...flow, key: 'other' }, flow)).toEqual({ ...c, key: 'other' });
    const moved = withInput({ ...ctl, lo: { text: '0', unit: '' }, hi: { text: '1', unit: '' } }, duty, opening);
    expect([moved.moves, moved.lo, moved.hi]).toEqual([duty.key, { text: '', unit: 'kW' }, { text: '', unit: 'kW' }]);
    expect(moved.set).toEqual(ctl.set);
  });

  test('another expression, its numbers kept where their units still measure it', () => {
    const r = must(recon.readings[1]);
    expect(withMeasured(r, 'x.F', ['kmol/h', 'mol/s'])).toEqual({ ...r, text: 'x.F' });
    expect(withMeasured(r, 'x.T', ['degC', 'K'])).toEqual({
      ...r,
      text: 'x.T',
      value: { text: '', unit: 'degC' },
      error: { text: '2', unit: '%' },
    });
    expect(withMeasured(r, 'x.', null)).toEqual({ ...r, text: 'x.' });
    // A pure number has no unit, and its error no percentage.
    expect(withMeasured(r, 'x.y[a]', [])).toMatchObject({ value: none, error: none });
    const typed = { ...newRead(), value: { text: '3', unit: '' }, error: { text: '0.1', unit: '' } };
    expect(withMeasured(typed, 'x.P', ['barg', 'Pa'])).toMatchObject({
      value: { text: '3', unit: 'barg' },
      error: { text: '0.1', unit: 'bar' },
    });
    const c = withReads(ctl, 'drum.T', ['degC', 'K']);
    expect([c.reads, c.set, c.low, c.high]).toEqual([
      'drum.T',
      { text: '', unit: 'degC' },
      { text: '', unit: 'degC' },
      { text: '', unit: 'degC' },
    ]);
    expect(withReads(ctl, 'other.P', ['bar'])).toEqual({ ...ctl, reads: 'other.P' });
  });

  test('an error’s units', () => {
    expect(errorUnits(['barg', 'bar', 'psig', 'Pa'])).toEqual(['bar', 'psi', 'Pa', '%']);
    expect(errorUnits(['degC', 'K'])).toEqual(['degC', 'K', '%']);
    expect(errorUnits([])).toEqual([]);
    expect(errorUnits([''])).toEqual([]);
  });

  test('readings pasted from a spreadsheet', () => {
    const rows = [
      'Tag\tReading\tError',
      'feed.F\t102 mol/s\t1.5 mol/s',
      'gas.F\t67.7\tmol/s\t2 %',
      ' cold.T \t−41.6\tdegC\t0.5\tdegC',
      'x.y[a]\t0.02\t0.001',
      'only.T\t300 K',
      '\t5\t1',
      'nothing here',
      '',
    ].join('\r\n');
    const got = pasted(rows);
    expect(got.map((r) => [r.text, r.value.text, r.value.unit, r.error.text, r.error.unit, r.used])).toEqual([
      ['feed.F', '102', 'mol/s', '1.5', 'mol/s', true],
      ['gas.F', '67.7', 'mol/s', '2', '%', true],
      ['cold.T', '−41.6', 'degC', '0.5', 'degC', true],
      ['x.y[a]', '0.02', '', '0.001', '', true],
      ['only.T', '300', 'K', '', 'K', true],
    ]);
    // By commas or semicolons, as a file saved from one has them.
    expect(
      pasted('a.F, 1 mol/s, 2 %\nb.F; 2; mol/s; 0.1; mol/s').map((r) => [r.text, r.value.unit, r.error.text]),
    ).toEqual([
      ['a.F', 'mol/s', '2'],
      ['b.F', 'mol/s', '0.1'],
    ]);
    expect(pasted('')).toEqual([]);
  });
});

describe('a form’s words', () => {
  test('folded away', () => {
    const said = (key: string) => key;
    expect(summary(recon, said)).toBe('3 readings, 1 left out · 2 inputs free to move');
    expect(summary(newDraft('reconcile', 'r'), said)).toBe('0 readings · nothing free to move yet');
    const one = { ...recon, readings: [must(recon.readings[0])], vary: [must(recon.vary[0])] };
    expect(summary(one, said)).toBe('1 reading · 1 input free to move');
    const begun = { ...one, readings: [...one.readings, { ...newRead(), text: ' ' }] };
    expect(summary(begun, said)).toBe('1 reading · 1 input free to move');
    expect(summary(run, said)).toBe('30 min from the steady solution · 2 changes');
    expect(summary({ ...run, from: 'start', changes: [must(run.changes[0])] }, said)).toBe(
      '30 min from each vessel’s own start · 1 change',
    );
    expect(summary(newDraft('dynamic', 'd'), said)).toBe(
      'lasts no time yet from the steady solution · nothing changes',
    );
  });

  test('what a gain does', () => {
    expect(gainWords(ctl, 'the valve')).toBe('A gain of 4 moves the valve 4 % for 1 % of the range, 0.2 bar.');
    const heat = { ...ctl, lo: { text: '−10', unit: 'kW' }, hi: { text: '40', unit: 'kW' }, gain: '2.5' };
    expect(gainWords(heat, 'it')).toBe('A gain of 2.5 moves it 2.5 %, 1.25 kW, for 1 % of the range, 0.2 bar.');
    expect(gainWords({ ...ctl, low: none, high: none }, 'it')).toBe('A gain of 4 moves it 4 % for 1 % of the range.');
    // Two units, or a range the wrong way round, say no more than that.
    expect(gainWords({ ...ctl, high: { text: '20', unit: 'psi' } }, 'it')).toMatch(/range\.$/);
    for (const text of ['-1', '0'])
      expect(gainWords({ ...ctl, high: { text, unit: 'bar' } }, 'it')).toMatch(/range\.$/);
    for (const gain of ['', 'x', '0', '-2']) expect(gainWords({ ...ctl, gain }, 'it')).toBe('');
  });
});
