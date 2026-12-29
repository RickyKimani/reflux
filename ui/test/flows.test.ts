import { describe, expect, it } from 'vitest';
import type { LoadedSheet } from '../src/lib/diagram';
import { flowRows, notReady, startLacks, type Flow, type Flows } from '../src/lib/flows';
import type { Table } from '../src/lib/basis';
import type { Inputs } from '../src/lib/planform';
import moments from './fixtures/moments.json';
import { must } from './must';

// What sets each flow (reflux/flows), on the separator as the service answers it.
const flows = moments.flows as Flows;
const shut = moments.shut.flows as Flows;
const units = (moments.sheet as unknown as LoadedSheet).units;
const input = (key: string, text: string) => ({ key, text, path: key.split('.').at(-1) ?? '' });
const inputs = [
  { name: 'feed', type: 'feed', inputs: [input('feed.feed.flow', '10 mol/s')] },
  { name: 'gas_valve', type: 'valve', inputs: [input('unit.gas_valve.opening', '0.4')] },
  { name: 'oil_valve', type: 'valve', inputs: [input('unit.oil_valve.opening', '0.5')] },
] as unknown as Inputs[];

describe('what sets each flow', () => {
  it('is said for each, where it goes and what moves it', () => {
    expect(flowRows(flows, units, inputs)).toEqual([
      { path: 'feed → drum', by: 'the feed’s flow', how: '10 mol/s', why: '', remedies: [] },
      {
        path: 'drum → gas → fuel',
        by: 'gas_valve’s opening',
        how: '0.4, moved by the controller pressure',
        why: '',
        remedies: [],
      },
      {
        path: 'drum → oil → product',
        by: 'oil_valve’s opening',
        how: '0.5, moved by the controller level',
        why: '',
        remedies: [],
      },
    ]);
    expect(flowRows(null, units, inputs)).toEqual([]);
    expect(notReady(null)).toBe('');
    expect(notReady(flows)).toBe('');
  });
  it('offers what would set one that nothing does', () => {
    const [, gas] = flowRows(shut, units, inputs);
    expect(gas).toEqual({
      path: 'drum → gas → fuel',
      by: '',
      how: '',
      why: '',
      remedies: [
        { act: 'key', label: 'Give gas_valve an opening', unit: 'gas_valve', key: 'opening' },
        { act: 'key', label: 'Give it a flow', unit: 'drum', key: 'vapour_flow' },
      ],
    });
    expect(notReady(shut)).toBe('nothing sets the flow of gas out of drum');
    // With no valve on it, one is put there; a tank's outlet can only be given a flow.
    const none = units.filter((u) => u.type !== 'valve');
    expect(must(flowRows(shut, none, inputs)[1]).remedies).toEqual([
      { act: 'valve', label: 'Put a valve on it', stream: 'gas' },
      { act: 'key', label: 'Give it a flow', unit: 'drum', key: 'vapour_flow' },
    ]);
    // One whose own outlet is still open is on it all the same.
    const half = units.map((u) => (u.name === 'gas_valve' ? { ...u, ports: u.ports.map((p) => (p.dir === 'out' ? { ...p, stream: '' } : p)) } : u)); // prettier-ignore
    const short = { ...shut, flows: must(shut.flows).map((f) => ({ ...f, along: f.along.slice(0, 1) })) };
    expect(must(flowRows(short, half, inputs)[1]).remedies[0]).toMatchObject({ unit: 'gas_valve', key: 'opening' });
    // Nor by the valve of another stream.
    const other = units.filter((u) => u.name !== 'gas_valve');
    expect(must(flowRows(shut, other, inputs)[1]).remedies[0]).toMatchObject({ act: 'valve' });
    const plain = { ...shut, flows: must(shut.flows).map((f) => ({ ...f, gives: ['pressure'] })) };
    expect(must(flowRows(plain, none, inputs)[1]).remedies).toHaveLength(1);
  });
  it('says the rest as reflux does', () => {
    const f: Flow = { ...must(must(flows.flows)[1]), controller: '' };
    const of = (x: Partial<Flow>): Flows => ({ flows: [{ ...f, ...x }], why: '', unit: '' });
    expect(flowRows(of({ setter: 'pressure', key: '' }), units, inputs)[0]).toMatchObject({
      by: 'what holds drum at its pressure',
      how: '',
    });
    expect(flowRows(of({ setter: 'given', key: 'unit.drum.vapour_flow' }), units, inputs)[0]).toMatchObject({
      by: 'the flow it’s given',
      how: '',
    });
    expect(flowRows(of({ key: 'unit.gone.opening' }), units, inputs)[0]?.by).toBe('its valve’s opening');
    // Set twice: its own words, and nothing offered.
    const twice = of({ setter: '', why: 'a and b both set it' });
    expect(flowRows(twice, units, inputs)[0]).toMatchObject({ by: '', why: 'a and b both set it', remedies: [] });
    expect(notReady(twice)).toBe('a and b both set it');
    expect(notReady({ flows: null, unit: 'column', why: 'a run can’t hold a column' })).toBe(
      'column: a run can’t hold a column',
    );
    expect(notReady({ flows: null, unit: '', why: 'no vessel' })).toBe('no vessel');
    expect(notReady({ flows: [], unit: 'x', why: '' })).toBe('');
    // What a start still needs is said after what the flows do.
    const lack = [{ why: 'drum has no start of its own', label: '', unit: 'drum', key: 'start.T' }];
    expect(notReady(flows, lack)).toBe('drum has no start of its own');
    expect(notReady(twice, lack)).toBe('a and b both set it');
    expect(notReady({ flows: null, unit: '', why: 'no vessel' }, lack)).toBe('no vessel');
    expect(notReady(null, lack)).toBe('');
    // From a vessel into another.
    expect(flowRows(of({ into: 'tank' }), units, inputs)[0]?.path).toBe('drum → gas → fuel → tank');
  });
  it('knows what a run from each vessel’s own start still needs', () => {
    const unit = (drum: Table, gas: Table, oil: Table): Table => ({ unit: { drum, gas_valve: gas, oil_valve: oil } });
    const lacks = (values: Table | null, a: Flows | null = flows) => startLacks(a, values, inputs);
    expect(lacks(unit({}, {}, {}))).toEqual([
      { why: 'drum has no start of its own', label: 'Give drum its start', unit: 'drum', key: 'start.T' },
      ...['gas_valve', 'oil_valve'].map((v) => ({
        why: `${v} has no size, and there’s no steady flow to size it by`,
        label: `Give ${v} its Kv`,
        unit: v,
        key: 'Kv',
      })),
    ]);
    const start = { T: '300 K', P: '10 bar', mole_fractions: { methane: 1 } };
    expect(lacks(unit({ start }, { Kv: '10 m3/h' }, {})).map((l) => l.unit)).toEqual(['oil_valve']);
    expect(lacks(unit({ start }, { Kv: '10 m3/h' }, { Kv: '2 m3/h' }))).toEqual([]);
    // One into another: the second's start too, once however many flows reach it.
    const into: Flows = { ...flows, flows: must(flows.flows).map((f) => ({ ...f, into: f.feed ? 'drum' : 'tank' })) };
    const two = { unit: { drum: { start }, tank: {}, gas_valve: { Kv: 1 }, oil_valve: { Kv: 1 } } };
    expect(lacks(two, into).map((l) => l.label)).toEqual(['Give tank its start']);
    // One that nothing goes into has its start to give as well.
    expect(lacks(unit({}, { Kv: 1 }, { Kv: 1 }), { ...flows, flows: must(flows.flows).slice(1) }).map((l) => l.unit)).toEqual(['drum']); // prettier-ignore
    // Nor has a valve whose opening isn't one of the file's inputs.
    expect(startLacks(flows, unit({ start }, {}, {}), [])).toEqual([]);
    // A flow no valve sets has no size to give, and nothing's said of a file not read yet.
    const given: Flows = { ...flows, flows: must(flows.flows).map((f) => ({ ...f, setter: 'given' as const })) };
    expect(lacks(unit({ start }, {}, {}), given)).toEqual([]);
    expect(lacks(null)).toEqual([]);
    expect(lacks(unit({}, {}, {}), null)).toEqual([]);
  });
});
