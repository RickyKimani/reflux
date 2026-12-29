import { describe, expect, it } from 'vitest';
import {
  controllersAt,
  layoutOf,
  panels,
  runTable,
  spread,
  tablesAt,
  timesOf,
  vesselAt,
  type Panel,
} from '../src/lib/moments';
import { momentCsv, streamTable, type ResultTable } from '../src/lib/runs';
import moments from './fixtures/moments.json';
import { must } from './must';

// A run through time, as the service answers it in engineering units
// (tools/moments.mjs): each number looked up by its column's own name, which
// the layout never reads.
const step = moments.step as unknown as { report: Record<string, unknown>; tables: ResultTable[] };
const bare = moments.bare as unknown as typeof step;
const { report } = step;
const table = must(runTable(step.tables));
const times = timesOf(report);
const layout = layoutOf(report);
const by = (name: string, i: number, t = table) => t.rows[i]?.values[t.columns.findIndex((c) => c.name === name)];
const at = (name: string) => table.columns.findIndex((c) => c.name === name);

describe("a run's table", () => {
  it('is found with its times, or not at all', () => {
    // The step at five minutes, just before it and just after.
    expect(times).toEqual([0, 300, 300, 600, 900, 1200, 1500, 1800]);
    expect(timesOf(null)).toEqual([]);
    expect(timesOf({ times: [0, null, 2] })).toEqual([0, 2]);
    expect(runTable([])).toBe(null);
    expect(runTable([{ ...table, rows: [] }])).toBe(null);
    expect(runTable([{ ...table, name: 'streams' }])).toBe(null);
  });
  it('has its columns where the layout says', () => {
    const named: [string, number][] = [
      ...layout.records.map((r): [string, number] => [r.name, r.at]),
      ...layout.vessels.flatMap((v): [string, number][] => [
        ...['T', 'P', 'level', 'amount', 'vapour_volume'].map((n, k): [string, number] => [`${v.name}.${n}`, v.at + k]),
        ...v.holds.map((n, k): [string, number] => [`${v.name}.holds.${n}`, v.at + 5 + k]),
      ]),
      ...layout.controllers.flatMap((c) =>
        ['reading', 'set_point', 'output'].map((n, k): [string, number] => [`${c.name}.${n}`, c.at + k]),
      ),
      ...layout.valves.flatMap((v) =>
        ['opening', 'flow', 'choked'].map((n, k): [string, number] => [`${v.name}.${n}`, v.at + k]),
      ),
      ...layout.streams.flatMap((s): [string, number][] => [
        ...['T', 'P', 'F', 'vapour_fraction'].map((n, k): [string, number] => [`${s.name}.${n}`, s.at + k]),
        ...s.parts.map((n, k): [string, number] => [`${s.name}.n.${n}`, s.at + 4 + k]),
      ]),
      ...layout.energies.map((e): [string, number] => [`${e.unit}.${e.name}`, e.at]),
    ];
    expect(named.map(([n]) => n)).toEqual(table.columns.slice(1).map((c) => c.name));
    expect(named.map(([, i]) => i)).toEqual(table.columns.slice(1).map((_, i) => i + 1));
    expect(layout.vessels.map((v) => [v.name, v.type, v.levelled])).toEqual([['drum', 'flash_drum', true]]);
    expect(layoutOf(null)).toEqual({
      records: [],
      vessels: [],
      controllers: [],
      valves: [],
      streams: [],
      energies: [],
    });
  });
  it('takes a name that is no text as none', () => {
    expect(layoutOf({ records: [{ name: 3, of: null }] }).records).toEqual([{ name: '', of: '', at: 1 }]);
  });
  it('knows a vessel with no liquid level of its own: full of gas, or of liquid, throughout', () => {
    const of = (level: unknown) =>
      layoutOf({ vessels: [{ name: 'v', type: 'tank', level, holds: [] }] }).vessels[0]?.levelled;
    expect([of([1, 1]), of([1, 0.9]), of([0, 0]), of(null)]).toEqual([false, true, true, false]);
  });
});

describe('the flowsheet at a moment', () => {
  it("is a solve's tables, each stream's own numbers then", () => {
    const i = 3;
    const all = tablesAt(report, table, i);
    expect(all.map((t) => t.name)).toEqual(['streams', 'component flows']);
    const [streams, flows] = all.map(must) as [ResultTable, ResultTable];
    expect(all.map((t) => t.label)).toEqual(['stream', 'stream']);
    expect(streams.columns).toEqual([
      { name: 'T', unit: 'degC' },
      { name: 'P', unit: 'bar' },
      { name: 'vapour fraction', unit: '' },
      { name: 'molar flow', unit: 'kmol/h' },
    ]);
    expect(flows.columns).toEqual(['methane', 'n-butane', 'n-hexane'].map((name) => ({ name, unit: 'kmol/h' })));
    for (const r of streams.rows)
      expect(r.values).toEqual(['T', 'P', 'vapour_fraction', 'F'].map((n) => by(`${r.label}.${n}`, i)));
    for (const r of flows.rows)
      expect(r.values).toEqual(['methane', 'n-butane', 'n-hexane'].map((n) => by(`${r.label}.n.${n}`, i)));
    expect(streams.rows.map((r) => r.label)).toEqual(['feed', 'gas', 'oil', 'fuel', 'product']);
  });
  it('has nothing where there is no stream or no such moment', () => {
    expect(tablesAt(null, table, 0)).toEqual([]);
    expect(tablesAt(report, table, 99)[0]?.rows[0]?.values).toEqual([null, null, null, null]);
    expect(vesselAt(layout, table, 99, 'drum').map((r) => r.value)).toEqual([null, null, null, null]);
    expect(controllersAt(layout, table, 99)[0]).toMatchObject({ reads: null, set: null, output: null });
  });
  it('copies as it is shown, its units beside the names', () => {
    const view = streamTable(tablesAt(report, table, 0), ['streams', 'component flows'], ['gas', 'oil']);
    const rows = momentCsv(must(view));
    expect(rows[0]).toEqual(['stream', 'unit', 'gas', 'oil']);
    const of = (name: string) => rows.find((r) => r[0] === name);
    expect(of('T')).toEqual(['T', 'degC', String(by('gas.T', 0)), String(by('oil.T', 0))]);
    expect(of('vapour fraction')?.[1]).toBe('');
    expect(momentCsv({ streams: ['a'], rows: [{ group: '', name: 'x', unit: '1', values: [null], fraction: true }] })[1]).toEqual(['x', '', '']); // prettier-ignore
  });
  it("tells a vessel's state and each controller's, a level and an opening in per cent", () => {
    const i = 3;
    expect(vesselAt(layout, table, i, 'drum')).toEqual([
      { label: 'Pressure', unit: 'bar', value: by('drum.P', i) },
      { label: 'Temperature', unit: 'degC', value: by('drum.T', i) },
      { label: 'Level', unit: '%', value: (by('drum.level', i) as number) * 100 },
      { label: 'Holds', unit: 'mol', value: by('drum.amount', i) },
    ]);
    const gas = { ...layout, vessels: layout.vessels.map((v) => ({ ...v, levelled: false })) };
    expect(vesselAt(gas, table, i, 'drum').map((r) => r.label)).toEqual(['Pressure', 'Temperature', 'Holds']);
    expect(vesselAt(layout, table, i, 'feed')).toEqual([]);
    const pct = (name: string) => (by(name, i) as number) * 100;
    expect(controllersAt(layout, table, i)).toEqual([
      {
        name: 'pressure',
        unit: 'bar',
        reads: by('pressure.reading', i),
        set: by('pressure.set_point', i),
        output: pct('pressure.output'),
        outputUnit: '%',
        opens: true,
      },
      {
        name: 'level',
        unit: '%',
        reads: pct('level.reading'),
        set: pct('level.set_point'),
        output: pct('level.output'),
        outputUnit: '%',
        opens: true,
      },
    ]);
    // A pure number that is no level is as it is, with no unit, whichever way that's written.
    for (const unit of ['', '1']) {
      const pure = { ...layout, controllers: [{ ...must(layout.controllers[1]), reads: 'gas.y[methane]' }] };
      const cols = table.columns.map((c, k) => (k === at('level.reading') ? { ...c, unit } : c));
      expect(controllersAt(pure, { ...table, columns: cols }, i)[0]).toMatchObject({
        unit: '',
        reads: by('level.reading', i),
        set: by('level.set_point', i),
      });
    }
    // One that moves a heater's outlet: in that input's own unit.
    const moves = { ...layout, controllers: [{ ...must(layout.controllers[0]), moves: 'unit.x.outlet_T' }] };
    const cols = table.columns.map((c, k) => (k === at('pressure.output') ? { ...c, unit: 'degC' } : c));
    expect(controllersAt(moves, { ...table, columns: cols }, i)[0]).toMatchObject({
      output: by('pressure.output', i),
      outputUnit: 'degC',
      opens: false,
    });
  });
});

const names = (ps: Panel[]) => ps.map((p) => [p.name, p.unit, ...p.curves.map((c) => c.label)]);
describe("a run's plots", () => {
  it('are what it records, a panel to a unit', () => {
    expect(names(panels(report, table, times))).toEqual([
      ['flow', 'kmol/h', 'gas'],
      ['', '', 'split'],
    ]);
    const gas = must(panels(report, table, times)[0]?.curves[0]);
    expect(gas.points).toEqual(times.map((t, i) => [t, by('gas', i)]));
    // A line alone is in ink.
    expect(gas.tone).toBe('neutral');
  });
  it('are its pressures, levels and flows where it records nothing', () => {
    const t = must(runTable(bare.tables));
    const ts = timesOf(bare.report);
    const all = panels(bare.report, t, ts);
    expect(names(all)).toEqual([
      ['P', 'bar', 'drum.P', 'set point'],
      ['level', '%', 'drum.level', 'set point'],
      // A valve passes what comes to it: its two streams' flows are one line.
      ['flow', 'kmol/h', 'feed.F', 'gas.F, fuel.F', 'oil.F, product.F'],
    ]);
    const level = must(all[1]?.curves[0]);
    expect(level.points).toEqual(ts.map((x, i) => [x, (by('drum.level', i, t) as number) * 100]));
    // Several lines in a panel each have a colour, and none is ink while there are colours left.
    expect(must(all[2]).curves.map((c) => c.tone)).toEqual(['vapour', 'liquid', 'liquid2']);
    // A set point changed at once is both at its time: 10 bar till the step, then 12.
    const set = must(all[0]?.curves[1]);
    expect(set.id).toBe('pressure set point');
    expect(set.tone).toBe('set');
    const step = ts.findIndex((_, i) => by('pressure.set_point', i, t) === 12);
    expect(step).toBeGreaterThan(0);
    expect(set.points).toHaveLength(ts.length);
    expect(set.points.slice(step - 1, step + 1)).toEqual([
      [ts[step], 10],
      [ts[step], 12],
    ]);
  });
  const small = (names: [string, string][], rows: (number | null)[][]): ResultTable => ({
    name: 'run',
    label: 'time',
    columns: [{ name: 'time', unit: 's' }, ...names.map(([name, unit]) => ({ name, unit }))],
    rows: rows.map((values, i) => ({ label: String(i), values: [i, ...values] })),
  });
  it('leave out the level of a vessel that has none of its own', () => {
    const vessel = { name: 'v', type: 'tank', level: [1, 1], holds: [] };
    const cols: [string, string][] = [['v.T', 'K'], ['v.P', 'bar'], ['v.level', ''], ['v.amount', 'mol'], ['v.vapour_volume', 'm3']]; // prettier-ignore
    const t = small(cols, [
      [300, 1, 1, 2, 3],
      [301, 2, 1, 2, 3],
    ]);
    expect(names(panels({ vessels: [vessel] }, t, [0, 1]))).toEqual([['P', 'bar', 'v.P']]);
    const half = { ...vessel, level: [0.5, 1] };
    expect(names(panels({ vessels: [half] }, t, [0, 1]))).toHaveLength(2);
  });
  it('are named by what a name is of, and by nothing for an expression of several', () => {
    const named = (of: string, unit = '') =>
      must(panels({ records: [{ name: 'r', of }] }, small([['r', unit]], [[1], [2]]), [0, 1])[0]);
    expect(named('gas.n[CH4]', 'mol/s').name).toBe('flow');
    expect(named(' drum.level ').unit).toBe('%');
    for (const of of ['gas.F / feed.F', '2*(a.level)/b.level', 'gas.P - fuel.P']) expect(named(of)).toMatchObject({ name: '', unit: '' }); // prettier-ignore
  });
  it('keep a line that is a set point’s too, and join two that are one to their rounding at any size', () => {
    const r = {
      records: [
        { name: 'a', of: 'v.level' },
        { name: 'b', of: 'w.level' },
      ],
      controllers: [{ name: 'c', reads: 'v.level', moves: 'unit.x.opening' }],
    };
    const cols: [string, string][] = [['a', ''], ['b', ''], ['c.reading', ''], ['c.set_point', ''], ['c.output', '']]; // prettier-ignore
    const t = small(cols, [
      [0.4, 0.5, 0.4, 0.5, 1],
      [0.6, 0.5, 0.6, 0.5, 1],
    ]);
    expect(names(panels(r, t, [0, 1]))).toEqual([['level', '%', 'a', 'set point', 'b']]);
    const big = small([['p', 'Pa'], ['q', 'Pa']], [[1e6, 1e6 + 1e-5]]); // prettier-ignore
    const two = { records: ['p', 'q'].map((name) => ({ name, of: `${name}.P` })) };
    expect(names(panels(two, big, [0]))).toEqual([['P', 'Pa', 'p, q']]);
  });
  it('tell five lines apart by dashes once the colours are used', () => {
    const many = ['a', 'b', 'c', 'd', 'e', 'f'];
    const t: ResultTable = {
      name: 'run',
      label: 'time',
      columns: ['time', ...many].map((name) => ({ name, unit: name === 'time' ? 's' : 'bar' })),
      // f has no value where e has none, and is e's to rounding: e's line. d is a's but at one time.
      rows: [
        { label: '0', values: [0, 1, 2, 3, 1, 5, 5 * (1 + 1e-12)] },
        { label: '1', values: [1, 1, 2, 3, 1 + 1e-6, null, null] },
      ],
    };
    const r = { records: many.map((name) => ({ name, of: `${name}.P` })) };
    const [all] = panels(r, t, [0, 1]);
    expect(must(all).curves.map((c) => [c.label, c.tone, c.dashed ?? false])).toEqual([
      ['a', 'vapour', false],
      ['b', 'liquid', false],
      ['c', 'liquid2', false],
      ['d', 'neutral', false],
      ['e, f', 'vapour', true],
    ]);
    const apart = { ...t, rows: [t.rows[0], { label: '1', values: [1, 1, 2, 3, 1, null, 5] }] } as ResultTable;
    expect(must(panels(r, apart, [0, 1])[0]).curves.map((c) => c.label)).toEqual(['a, d', 'b', 'c', 'e', 'f']);
  });
  it('put together what has a unit in common, and apart pure numbers of different things', () => {
    const column = (name: string, unit: string) => ({ name, unit });
    const t: ResultTable = {
      name: 'run',
      label: 'time',
      columns: [
        column('time', 's'),
        column('a', 'bar'),
        column('b', 'bar'),
        column('c', ''),
        column('d', '1'),
        column('e', ''),
        column('f', 'kW'),
      ],
      rows: [
        { label: '0', values: [0, 1, 2, 0.5, 0.25, 7, null] },
        { label: '1', values: [1, 3, 4, 0.6, 0.35, 8, 9] },
      ],
    };
    const r = {
      records: [
        { name: 'a', of: 'drum.P' },
        { name: 'b', of: 'gas.P - fuel.P' },
        { name: 'c', of: 'drum.level' },
        { name: 'd', of: 'valve.opening' },
        { name: 'e', of: 'gas.y[CH4]' },
        { name: 'f', of: 'heater.duty' },
      ],
    };
    const all = panels(r, t, [0, 1]);
    expect(names(all)).toEqual([
      // Two things of one unit have no one name.
      ['', 'bar', 'a', 'b'],
      ['level', '%', 'c'],
      ['opening', '%', 'd'],
      ['y', '', 'e'],
      ['duty', 'kW', 'f'],
    ]);
    expect(must(all[2]).curves[0]?.points).toEqual([
      [0, 25],
      [1, 35],
    ]);
    expect(must(all[3]).curves[0]?.points).toEqual([
      [0, 7],
      [1, 8],
    ]);
    // What has no value is a gap.
    expect(must(all[4]).curves[0]?.points[0]?.[1]).toBeNaN();
  });
  it('keep the names at the lines’ ends apart', () => {
    expect(spread([], 10, 0, 100)).toEqual([]);
    expect(spread([50, 20], 10, 0, 100)).toEqual([50, 20]);
    expect(spread([50, 52], 10, 0, 100)).toEqual([50, 60]);
    expect(spread([52, 50], 10, 0, 100)).toEqual([60, 50]);
    // Pushed back from the foot, and never above the head.
    expect(spread([98, 97, 20], 10, 0, 100)).toEqual([100, 90, 20]);
    expect(spread([-5, 3], 10, 0, 100)).toEqual([0, 10]);
  });
});
