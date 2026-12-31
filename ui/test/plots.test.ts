import { describe, expect, it } from 'vitest';
import {
  binaryName,
  binaryParts,
  binaryPlot,
  choices,
  columnPlot,
  envelopePlot,
  exchangerPlot,
  extractorChoices,
  extractorPlot,
  pipePlot,
  plotChoices,
  plotName,
  plotRef,
  plotsFor,
  plotTitle,
  profilePlot,
  studyPlot,
} from '../src/lib/plots';
import type { ResultTable } from '../src/lib/runs';

// Tables as `service/tables.v` gives them: a NaN is null in JSON.
const table = (
  name: string,
  columns: [string, string][],
  rows: [string, (number | null)[]][],
  label = 'point',
): ResultTable => ({
  name,
  label,
  columns: columns.map(([n, unit]) => ({ name: n, unit })),
  rows: rows.map(([l, values]) => ({ label: l, values })),
});

describe('names and titles', () => {
  it('names a plot kind:name and reads it back', () => {
    const r = { kind: 'profile' as const, name: 'reactor: one' };
    expect(plotName(r)).toBe('profile:reactor: one');
    expect(plotRef(plotName(r))).toEqual(r);
    expect(plotRef('envelope:')).toEqual({ kind: 'envelope', name: '' });
    expect(plotRef('nothing:x')).toBeNull();
    expect(plotRef(':x')).toBeNull();
    expect(plotRef('profile')).toBeNull();
  });

  it('names a binary diagram by its compounds and where, and reads it back', () => {
    expect(binaryName('methanol', 'water', '1 atm')).toBe('methanol|water|1 atm');
    expect(binaryParts('methanol|water|1 atm')).toEqual({ a: 'methanol', b: 'water', at: '1 atm' });
    expect(binaryParts('||1 atm')).toBeNull();
    expect(binaryParts('a|b')).toBeNull();
    expect(binaryParts('a|b|c|d')).toBeNull();
    expect(binaryParts('a||c')).toBeNull();
  });

  it('titles each kind', () => {
    expect(plotTitle({ kind: 'envelope', name: '' })).toBe('Phase envelope');
    expect(plotTitle({ kind: 'envelope', name: 'feed' })).toBe('Phase envelope of feed');
    expect(plotTitle({ kind: 'binary', name: '' })).toBe('Binary diagram');
    expect(plotTitle({ kind: 'binary', name: 'a|b|1 atm' })).toBe('a–b at 1 atm');
    expect(plotTitle({ kind: 'profile', name: 'r' })).toBe('r profile');
    expect(plotTitle({ kind: 'column', name: 'c' })).toBe('c profile');
    expect(plotTitle({ kind: 'exchanger', name: 'e' })).toBe('e profile');
    expect(plotTitle({ kind: 'extractor', name: 'w' })).toBe('w profile');
    expect(plotTitle({ kind: 'pipe', name: 'p' })).toBe('p profile');
    expect(plotTitle({ kind: 'study', name: 's' })).toBe('Study s plot');
  });

  it('offers each kind with what it can be of, and what the flowsheet lacks for it', () => {
    const units = [
      { name: 'r', type: 'pfr' },
      { name: 'h', type: 'heater' },
      { name: 'c', type: 'column' },
      { name: 'x', type: 'heat_exchanger' },
      { name: 'cstr', type: 'cstr' },
      { name: 'p', type: 'pipe' },
      { name: 'w', type: 'extractor' },
    ];
    expect(plotChoices(units, ['feed', 'gas'], ['a', 'b'], ['sweep'])).toEqual([
      { kind: 'envelope', label: 'Phase envelope', of: 'of a stream', names: ['feed', 'gas'], needs: '' },
      { kind: 'binary', label: 'Binary diagram', of: 'of two components', names: ['a', 'b'], needs: '' },
      { kind: 'exchanger', label: 'Heat curves', of: 'of a heat exchanger', names: ['x'], needs: '' },
      { kind: 'profile', label: 'Reactor profile', of: 'of a PFR', names: ['r'], needs: '' },
      { kind: 'column', label: 'Column profile', of: 'of a column', names: ['c'], needs: '' },
      { kind: 'extractor', label: 'Extractor profile', of: 'of an extractor', names: ['w'], needs: '' },
      { kind: 'pipe', label: 'Pipe profile', of: 'of a pipe', names: ['p'], needs: '' },
      { kind: 'study', label: 'Study', of: 'of its points', names: ['sweep'], needs: '' },
    ]);
    // A binary diagram takes two components: one isn't enough.
    expect(plotChoices([], [], ['a'], []).map((c) => [c.kind, c.needs])).toEqual([
      ['envelope', 'needs a stream'],
      ['binary', 'needs two components'],
      ['exchanger', 'needs a heat exchanger'],
      ['profile', 'needs a PFR'],
      ['column', 'needs a column'],
      ['extractor', 'needs an extractor'],
      ['pipe', 'needs a pipe'],
      ['study', 'needs a study'],
    ]);
  });

  it('gives a tree row its own plots', () => {
    expect(plotsFor('unit.r', 'pfr')).toEqual([{ kind: 'profile', name: 'r' }]);
    expect(plotsFor('unit.c', 'column')).toEqual([{ kind: 'column', name: 'c' }]);
    expect(plotsFor('unit.x', 'heat_exchanger')).toEqual([{ kind: 'exchanger', name: 'x' }]);
    expect(plotsFor('unit.p', 'pipe')).toEqual([{ kind: 'pipe', name: 'p' }]);
    expect(plotsFor('unit.w', 'extractor')).toEqual([{ kind: 'extractor', name: 'w' }]);
    expect(plotsFor('unit.h', 'heater')).toEqual([]);
    expect(plotsFor('feed.feed', '')).toEqual([{ kind: 'envelope', name: 'feed' }]);
    expect(plotsFor('stream.gas', '')).toEqual([{ kind: 'envelope', name: 'gas' }]);
    expect(plotsFor('study.s', '')).toEqual([{ kind: 'study', name: 's' }]);
    expect(plotsFor('fit.f', '')).toEqual([]);
    expect(plotsFor('flowsheet', '')).toEqual([]);
    expect(plotsFor('unit.', 'pfr')).toEqual([]);
  });

  it('offers each kind its choices, the first the default', () => {
    expect(choices.profile[0]?.id).toBe('T');
    expect(choices.column.map((c) => c.id)).toEqual(['T', 'P', 'flows', 'x', 'y']);
    expect(choices.envelope).toEqual([]);
  });
});

describe('a phase envelope', () => {
  const tables = [
    table(
      'dew points',
      [
        ['T', 'K'],
        ['P', 'Pa'],
      ],
      [
        ['1', [200, 1e5]],
        ['2', [250, 2e6]],
        ['', [null, null]],
        ['3', [210, 3e6]],
      ],
    ),
    table(
      'bubble points',
      [
        ['T', 'K'],
        ['P', 'Pa'],
      ],
      [['4', [190, 4e6]]],
    ),
    table(
      'metastable points',
      [
        ['T', 'K'],
        ['P', 'Pa'],
      ],
      [['5', [195, 4.5e6]]],
    ),
    table(
      'marks',
      [
        ['T', 'K'],
        ['P', 'Pa'],
      ],
      [
        ['critical point', [240, 5e6]],
        ['cricondenbar', [230, 5.5e6]],
        ['cricondentherm', [260, 3e6]],
        ['critical point, unstable', [180, 6e6]],
      ],
      'mark',
    ),
  ];

  it('plots the dew points as vapour and the bubble points as liquid, every point as given', () => {
    const p = envelopePlot(tables, 'feed');
    expect(p?.title).toBe('Phase envelope of feed');
    expect(p?.x).toEqual({ name: 'T', unit: 'K' });
    expect(p?.y).toEqual({ name: 'P', unit: 'Pa' });
    expect(p?.series.map((s) => [s.id, s.tone, s.dots ?? false])).toEqual([
      ['dew', 'vapour', false],
      ['bubble', 'liquid', false],
      ['metastable', 'neutral', true],
    ]);
    expect(p?.series[0]?.points).toEqual([
      [200, 1e5],
      [250, 2e6],
      [NaN, NaN],
      [210, 3e6],
    ]);
  });

  it('marks a critical point filled, an extremum open, an unstable one crossed', () => {
    const p = envelopePlot(tables, 'feed');
    expect(p?.marks.map((m) => [m.label, m.kind, m.x, m.y])).toEqual([
      ['critical point', 'filled', 240, 5e6],
      ['cricondenbar', 'open', 230, 5.5e6],
      ['cricondentherm', 'open', 260, 3e6],
      ['critical point, unstable', 'cross', 180, 6e6],
    ]);
  });

  it('has no metastable series without points, and no plot without its sides', () => {
    const plain = envelopePlot(tables.slice(0, 2), 'feed');
    expect(plain?.series.length).toBe(2);
    expect(plain?.marks).toEqual([]);
    expect(envelopePlot(tables.slice(1), 'feed')).toBeNull();
    expect(envelopePlot([tables[0] as ResultTable], 'feed')).toBeNull();
  });
});

describe('a binary diagram', () => {
  const branch = (name: string) =>
    table(
      name,
      [
        ['x', ''],
        ['y', ''],
        ['T', 'K'],
        ['P', 'Pa'],
      ],
      [
        ['1', [0, 0, 373, 1e5]],
        ['2', [0.5, 0.8, 350, 1.1e5]],
      ],
    );
  const azeo = table(
    'azeotropes',
    [
      ['x', ''],
      ['T', 'K'],
      ['P', 'Pa'],
    ],
    [['minimum-boiling azeotrope', [0.9, 351, 1.2e5]]],
    'azeotrope',
  );

  it("plots each branch's bubble line on x and dew line on y against T", () => {
    const p = binaryPlot([branch('from water'), azeo], 'txy', 'ethanol', 'water');
    expect(p?.x).toEqual({ name: 'x, y of ethanol', unit: '' });
    expect(p?.y).toEqual({ name: 'T', unit: 'K' });
    expect(p?.series.map((s) => [s.label, s.tone])).toEqual([
      ['bubble', 'liquid'],
      ['dew', 'vapour'],
    ]);
    expect(p?.series[0]?.points).toEqual([
      [0, 373],
      [0.5, 350],
    ]);
    expect(p?.series[1]?.points).toEqual([
      [0, 373],
      [0.8, 350],
    ]);
    expect(p?.marks).toEqual([{ x: 0.9, y: 351, label: 'minimum-boiling azeotrope', kind: 'filled' }]);
  });

  it('plots against P for a P–x–y, and names two branches', () => {
    const p = binaryPlot([branch('from water'), branch('from ethanol'), azeo], 'pxy', 'ethanol', 'water');
    expect(p?.y).toEqual({ name: 'P', unit: 'Pa' });
    expect(p?.series.map((s) => s.label)).toEqual([
      'bubble from water',
      'dew from water',
      'bubble from ethanol',
      'dew from ethanol',
    ]);
    expect(p?.series[0]?.points[1]).toEqual([0.5, 1.1e5]);
    expect(p?.marks[0]?.y).toBe(1.2e5);
  });

  it('has no plot without a branch', () => {
    expect(binaryPlot([azeo], 'txy', 'a', 'b')).toBeNull();
  });
});

describe('a unit along its length', () => {
  const pfr = (length: number) =>
    table(
      'profile r',
      [
        ['volume', 'm3'],
        ['length', 'm'],
        ['T', 'K'],
        ['P', 'Pa'],
        ['methane', 'mol/s'],
        ['hydrogen', 'mol/s'],
      ],
      [
        ['0', [0, 0, 1000, 1e5, 3, 0]],
        ['1', [0.5, 0.5 * length, 990, 0.99e5, 2, 3]],
      ],
    );

  it('plots T, P or the flows along the length', () => {
    const t = profilePlot([pfr(2)], 'r', 'T');
    expect(t?.title).toBe('r profile');
    expect(t?.x).toEqual({ name: 'length', unit: 'm' });
    expect(t?.y).toEqual({ name: 'T', unit: 'K' });
    expect(t?.series[0]?.points).toEqual([
      [0, 1000],
      [1, 990],
    ]);
    expect(profilePlot([pfr(2)], 'r', 'P')?.series[0]?.points[1]).toEqual([1, 0.99e5]);
    const f = profilePlot([pfr(2)], 'r', 'flows');
    expect(f?.y).toEqual({ name: 'molar flow', unit: 'mol/s' });
    expect(f?.series.map((s) => s.label)).toEqual(['methane', 'hydrogen']);
    expect(f?.series[1]?.points).toEqual([
      [0, 0],
      [1, 3],
    ]);
  });

  it("plots along the volume where the length isn't given", () => {
    const t = profilePlot([pfr(0)], 'r', 'T');
    expect(t?.x).toEqual({ name: 'volume', unit: 'm3' });
    expect(t?.series[0]?.points[1]).toEqual([0.5, 990]);
  });

  it('has no plot for a unit with no profile', () => {
    expect(profilePlot([pfr(1)], 'other', 'T')).toBeNull();
  });

  const column = table(
    'column c',
    [
      ['T', 'K'],
      ['P', 'Pa'],
      ['V', 'mol/s'],
      ['L', 'mol/s'],
      ['H liquid', 'J/mol'],
      ['H vapour', 'J/mol'],
    ],
    [
      ['1', [300, 1e6, 0, 50, 1, 2]],
      ['2', [320, 1.01e6, 60, 55, 3, 4]],
    ],
    'stage',
  );
  const xs = table(
    'column c x',
    [
      ['propane', ''],
      ['butane', ''],
    ],
    [
      ['1', [0.9, 0.1]],
      ['2', [0.6, 0.4]],
    ],
    'stage',
  );

  it("plots a column's stages downwards against T, P, flows and fractions", () => {
    const t = columnPlot([column, xs], 'c', 'T');
    expect(t?.y).toEqual({ name: 'stage', unit: '', reversed: true });
    expect(t?.x).toEqual({ name: 'T', unit: 'K' });
    expect(t?.series[0]?.points).toEqual([
      [300, 1],
      [320, 2],
    ]);
    expect(columnPlot([column], 'c', 'P')?.series[0]?.points[1]).toEqual([1.01e6, 2]);
    const f = columnPlot([column], 'c', 'flows');
    expect(f?.x).toEqual({ name: 'flow', unit: 'mol/s' });
    expect(f?.series.map((s) => [s.label, s.tone])).toEqual([
      ['vapour', 'vapour'],
      ['liquid', 'liquid'],
    ]);
    expect(f?.series[1]?.points).toEqual([
      [50, 1],
      [55, 2],
    ]);
    const x = columnPlot([column, xs], 'c', 'x');
    expect(x?.x.name).toBe('liquid mole fraction');
    expect(x?.series.map((s) => s.label)).toEqual(['propane', 'butane']);
    expect(x?.series[1]?.points).toEqual([
      [0.1, 1],
      [0.4, 2],
    ]);
    expect(columnPlot([column], 'c', 'y')).toBeNull();
    expect(columnPlot([column], 'd', 'T')).toBeNull();
  });

  it("plots an exchanger's hot and cold T against its duty", () => {
    const e = table(
      'exchanger x',
      [
        ['duty', 'W'],
        ['T hot', 'K'],
        ['T cold', 'K'],
      ],
      [
        ['1', [0, 400, 350]],
        ['2', [1000, 380, 300]],
      ],
    );
    const p = exchangerPlot([e], 'x');
    expect(p?.x).toEqual({ name: 'duty', unit: 'W' });
    expect(p?.y).toEqual({ name: 'T', unit: 'K' });
    expect(p?.series.map((s) => [s.label, s.points])).toEqual([
      [
        'hot',
        [
          [0, 400],
          [1000, 380],
        ],
      ],
      [
        'cold',
        [
          [0, 350],
          [1000, 300],
        ],
      ],
    ]);
    expect(exchangerPlot([e], 'y')).toBeNull();
  });
});

describe('a study', () => {
  // A study's table: its inputs first, then its outputs; a point with no value null.
  const points = table(
    'points',
    [
      ['T', 'K'],
      ['P', 'bar'],
      ['conversion', ''],
    ],
    [
      ['1', [400, 1, 0.1]],
      ['2', [300, 1, 0.2]],
      ['3', [300, 2, null]],
      ['4', [400, 2, 0.4]],
    ],
  );

  it('plots an output against an input, a line for each value of the other, sorted', () => {
    const p = studyPlot(points, 2, 0, 2);
    expect(p?.x).toEqual({ name: 'T', unit: 'K' });
    expect(p?.y).toEqual({ name: 'conversion', unit: '' });
    expect(p?.series.map((s) => [s.label, s.points])).toEqual([
      [
        'P = 1 bar',
        [
          [300, 0.2],
          [400, 0.1],
        ],
      ],
      [
        'P = 2 bar',
        [
          [300, NaN],
          [400, 0.4],
        ],
      ],
    ]);
    expect(p?.series.every((s) => !s.dots)).toBe(true);
    const odd = table(
      'points',
      [
        ['T', 'degC'],
        ['X', ''],
      ],
      [['1', [-0.1 + 0.3, 1]]],
    );
    expect(studyPlot(odd, 1, 0, 1)?.series[0]?.label).toBe('X');
    const two = table(
      'points',
      [
        ['T', 'degC'],
        ['P', 'bar'],
        ['X', ''],
      ],
      [['1', [1, -0.1 + 0.3, 1]]],
    );
    expect(studyPlot(two, 2, 0, 2)?.series[0]?.label).toBe('P = 0.2 bar');
    const cold = table(
      'points',
      [
        ['P', 'bar'],
        ['T', 'degC'],
        ['X', ''],
      ],
      [['1', [1, -12.5, 1]]],
    );
    expect(studyPlot(cold, 2, 0, 2)?.series[0]?.label).toBe('T = −12.5 °C');
    const byP = studyPlot(points, 2, 1, 2);
    expect(byP?.series.map((s) => s.label)).toEqual(['T = 400 K', 'T = 300 K']);
  });

  it('draws one line for one input, and a lone point as a mark', () => {
    const one = table(
      'points',
      [
        ['T', 'K'],
        ['X', ''],
      ],
      [['1', [300, 0.5]]],
    );
    const p = studyPlot(one, 1, 0, 1);
    expect(p?.series.map((s) => [s.label, s.dots])).toEqual([['X', true]]);
  });

  it('refuses axes that are not an input and an output', () => {
    expect(studyPlot(points, 2, 2, 2)).toBeNull();
    expect(studyPlot(points, 2, 0, 1)).toBeNull();
    expect(studyPlot(points, 2, 0, 3)).toBeNull();
    expect(studyPlot(points, 0, 0, 2)).toBeNull();
  });
});

describe('each plot whole', () => {
  it('reads each kind back, and nothing that only starts like one', () => {
    for (const kind of ['envelope', 'binary', 'profile', 'column', 'exchanger', 'extractor', 'pipe', 'study'] as const)
      expect(plotRef(plotName({ kind, name: 'n' }))).toEqual({ kind, name: 'n' });
    expect(plotRef('envelopes:x')).toBeNull();
    expect(plotRef('envelopex')).toBeNull();
  });

  it("splits a row's id at its first dot, the rest the name", () => {
    expect(plotsFor('unitx', 'pfr')).toEqual([]);
    expect(plotsFor('stream.a.b', '')).toEqual([{ kind: 'envelope', name: 'a.b' }]);
  });

  it('offers each kind its choices', () => {
    expect(choices).toEqual({
      envelope: [],
      binary: [],
      profile: [
        { id: 'T', label: 'Temperature' },
        { id: 'P', label: 'Pressure' },
        { id: 'flows', label: 'Molar flows' },
      ],
      column: [
        { id: 'T', label: 'Temperature' },
        { id: 'P', label: 'Pressure' },
        { id: 'flows', label: 'Vapour and liquid flows' },
        { id: 'x', label: 'Liquid mole fractions' },
        { id: 'y', label: 'Vapour mole fractions' },
      ],
      exchanger: [],
      extractor: [],
      pipe: [
        { id: 'P', label: 'Pressure' },
        { id: 'T', label: 'Temperature' },
        { id: 'speed', label: 'Speed' },
        { id: 'holdup', label: 'Liquid holdup' },
        { id: 'vapour', label: 'Vapour fraction' },
      ],
      study: [],
    });
  });

  const tp: [string, string][] = [
    ['T', 'K'],
    ['P', 'Pa'],
  ];

  it('builds an envelope whole', () => {
    const tables = [
      table('dew points', tp, [['1', [200, 1e5]]]),
      table('bubble points', tp, [['2', [190, 2e5]]]),
      table('metastable points', tp, [['3', [195, 3e5]]]),
    ];
    expect(envelopePlot(tables, 'gas')).toEqual({
      title: 'Phase envelope of gas',
      x: { name: 'T', unit: 'K' },
      y: { name: 'P', unit: 'Pa' },
      series: [
        { id: 'dew', label: 'dew points', points: [[200, 1e5]], tone: 'vapour' },
        { id: 'bubble', label: 'bubble points', points: [[190, 2e5]], tone: 'liquid' },
        { id: 'metastable', label: 'metastable', points: [[195, 3e5]], tone: 'neutral', dots: true },
      ],
      marks: [],
    });
  });

  it('builds a binary diagram whole, with no azeotrope', () => {
    const b = table(
      'from water',
      [
        ['x', ''],
        ['y', ''],
        ['T', 'K'],
        ['P', 'Pa'],
      ],
      [['1', [0.1, 0.3, 360, 1e5]]],
    );
    expect(binaryPlot([b], 'txy', 'ethanol', 'water')).toEqual({
      title: 'ethanol–water',
      x: { name: 'x, y of ethanol', unit: '' },
      y: { name: 'T', unit: 'K' },
      series: [
        { id: 'bubble from water', label: 'bubble', points: [[0.1, 360]], tone: 'liquid' },
        { id: 'dew from water', label: 'dew', points: [[0.3, 360]], tone: 'vapour' },
      ],
      marks: [],
    });
  });

  const profile = table(
    'profile r',
    [
      ['volume', 'm3'],
      ['length', 'm'],
      ['T', 'K'],
      ['P', 'Pa'],
      ['methane', 'mol/s'],
    ],
    [['0', [0.1, 1, 900, 1e5, 2]]],
  );

  it("builds a PFR's profiles whole", () => {
    expect(profilePlot([profile], 'r', 'T')).toEqual({
      title: 'r profile',
      x: { name: 'length', unit: 'm' },
      y: { name: 'T', unit: 'K' },
      series: [{ id: 'T', label: 'T', points: [[1, 900]], tone: 'neutral' }],
      marks: [],
    });
    expect(profilePlot([profile], 'r', 'flows')).toEqual({
      title: 'r profile',
      x: { name: 'length', unit: 'm' },
      y: { name: 'molar flow', unit: 'mol/s' },
      series: [{ id: 'methane', label: 'methane', points: [[1, 2]], tone: 'neutral' }],
      marks: [],
    });
  });

  const column = table(
    'column c',
    [
      ['T', 'K'],
      ['P', 'Pa'],
      ['V', 'mol/s'],
      ['L', 'mol/s'],
    ],
    [['7', [300, 1e6, 10, 20]]],
    'stage',
  );
  const ys = table('column c y', [['propane', '']], [['7', [0.9]]], 'stage');

  it("builds a column's profiles whole, each row at its stage", () => {
    const stage = { name: 'stage', unit: '', reversed: true };
    expect(columnPlot([column], 'c', 'T')).toEqual({
      title: 'c profile',
      y: stage,
      x: { name: 'T', unit: 'K' },
      series: [{ id: 'T', label: 'T', points: [[300, 7]], tone: 'neutral' }],
      marks: [],
    });
    expect(columnPlot([column], 'c', 'P')).toEqual({
      title: 'c profile',
      y: stage,
      x: { name: 'P', unit: 'Pa' },
      series: [{ id: 'P', label: 'P', points: [[1e6, 7]], tone: 'neutral' }],
      marks: [],
    });
    expect(columnPlot([column], 'c', 'flows')).toEqual({
      title: 'c profile',
      y: stage,
      x: { name: 'flow', unit: 'mol/s' },
      series: [
        { id: 'V', label: 'vapour', points: [[10, 7]], tone: 'vapour' },
        { id: 'L', label: 'liquid', points: [[20, 7]], tone: 'liquid' },
      ],
      marks: [],
    });
    expect(columnPlot([column, ys], 'c', 'y')).toEqual({
      title: 'c profile',
      y: stage,
      x: { name: 'vapour mole fraction', unit: '' },
      series: [{ id: 'propane', label: 'propane', points: [[0.9, 7]], tone: 'neutral' }],
      marks: [],
    });
  });

  it("builds an exchanger's curves whole", () => {
    const e = table(
      'exchanger x',
      [
        ['duty', 'W'],
        ['T hot', 'K'],
        ['T cold', 'K'],
      ],
      [['1', [0, 400, 350]]],
    );
    expect(exchangerPlot([e], 'x')).toEqual({
      title: 'x profile',
      x: { name: 'duty', unit: 'W' },
      y: { name: 'T', unit: 'K' },
      series: [
        { id: 'hot', label: 'hot', points: [[0, 400]], tone: 'neutral' },
        { id: 'cold', label: 'cold', points: [[0, 350]], tone: 'neutral' },
      ],
      marks: [],
    });
  });

  it("plots each choice of a pipe's profile against its length, its pressure first", () => {
    const p = table(
      'profile p',
      [
        ['length', 'm'],
        ['T', 'K'],
        ['P', 'Pa'],
        ['vapour fraction', ''],
        ['speed', 'm/s'],
        ['liquid holdup', ''],
        ['Reynolds number', ''],
      ],
      [
        ['0', [0, 300, 7e6, 1, 4, 0, 2e6]],
        ['1', [60, 290, 6e6, 0.9, 5, 0.02, 1e6]],
      ],
    );
    const plot = (name: string, unit: string, points: [number, number][]) => ({
      title: 'p profile',
      x: { name: 'length', unit: 'm' },
      y: { name, unit },
      series: [{ id: name, label: name, points, tone: 'neutral' }],
      marks: [],
    });
    const shown = choices.pipe.map((c) => [c.id, pipePlot([p], 'p', c.id)]);
    const pressure = plot('P', 'Pa', [
      [0, 7e6],
      [60, 6e6],
    ]);
    expect(shown).toEqual([
      ['P', pressure],
      [
        'T',
        plot('T', 'K', [
          [0, 300],
          [60, 290],
        ]),
      ],
      [
        'speed',
        plot('speed', 'm/s', [
          [0, 4],
          [60, 5],
        ]),
      ],
      [
        'holdup',
        plot('liquid holdup', '', [
          [0, 0],
          [60, 0.02],
        ]),
      ],
      [
        'vapour',
        plot('vapour fraction', '', [
          [0, 1],
          [60, 0.9],
        ]),
      ],
    ]);
    expect(pipePlot([p], 'p', '')).toEqual(pressure);
    expect(pipePlot([p], 'q', 'P')).toBeNull();
    expect(pipePlot([table('profile p', [], [])], 'p', 'P')?.series).toEqual([
      { id: '', label: '', points: [], tone: 'neutral' },
    ]);
  });

  it('names an axis nothing where a table lacks its column', () => {
    const none = { name: '', unit: '' };
    expect(profilePlot([table('profile r', [], [])], 'r', 'T')).toEqual({
      title: 'r profile',
      x: none,
      y: none,
      series: [{ id: '', label: '', points: [], tone: 'neutral' }],
      marks: [],
    });
    expect(profilePlot([table('profile r', [], [])], 'r', 'flows')?.y).toEqual({ name: 'molar flow', unit: '' });
    expect(columnPlot([table('column c', [], [])], 'c', 'flows')?.x).toEqual({ name: 'flow', unit: '' });
    expect(exchangerPlot([table('exchanger x', [], [])], 'x')?.y).toEqual({ name: 'T', unit: '' });
  });

  it("builds a study's plot whole, an input with no unit named alone", () => {
    const t = table(
      'points',
      [
        ['n', ''],
        ['T', 'K'],
        ['X', ''],
      ],
      [
        ['1', [3, 300, 0.5]],
        ['2', [3, 310, 0.6]],
      ],
    );
    expect(studyPlot(t, 2, 1, 2)).toEqual({
      title: '',
      x: { name: 'T', unit: 'K' },
      y: { name: 'X', unit: '' },
      series: [
        {
          id: 'n = 3',
          label: 'n = 3',
          points: [
            [300, 0.5],
            [310, 0.6],
          ],
          tone: 'neutral',
          dots: false,
        },
      ],
      marks: [],
    });
    // One input: its output's name, not grouped by the output.
    expect(studyPlot(t, 1, 0, 2)?.series.map((s) => [s.label, s.points.length])).toEqual([['X', 2]]);
    expect(studyPlot(t, 2, 0, 1)).toBeNull();
  });
});

describe('an extractor', () => {
  const fractions = (side: string, rows: [string, number[]][]) =>
    table(
      `extractor w ${side}`,
      [
        ['heptane', ''],
        ['benzene', ''],
        ['DMF', ''],
      ],
      rows,
      'stage',
    );
  const tables = [
    table(
      'extractor w',
      [
        ['T', 'degC'],
        ['P', 'bar'],
        ['raffinate', 'mol/s'],
        ['extract', 'mol/s'],
        ['duty', 'W'],
      ],
      [
        ['1', [20, 1, 350, 1100, -5]],
        ['2', [21, 1, 290, 1000, -6]],
      ],
      'stage',
    ),
    fractions('raffinate', [
      ['1', [0.7, 0.16, 0.08]],
      ['2', [0.9, 0.01, 0.04]],
    ]),
    fractions('extract', [
      ['1', [0.03, 0.09, 0.66]],
      ['2', [0.02, 0.006, 0.73]],
    ]),
    table(
      'taken w',
      [['in the extract', '']],
      [
        ['heptane', [0.1]],
        ['benzene', [0.96]],
      ],
      'component',
    ),
  ];

  it('offers its components, the most taken first, then its flows and its T', () => {
    expect(extractorChoices(tables, 'w')).toEqual([
      { id: 'of benzene', label: 'benzene' },
      { id: 'of heptane', label: 'heptane' },
      { id: 'of DMF', label: 'DMF' },
      { id: 'flows', label: 'Flows' },
      { id: 'T', label: 'Temperature' },
    ]);
    // Without what it took, they're in the file's order; unsolved, there are none.
    expect(extractorChoices(tables.slice(0, 3), 'w')[0]?.label).toBe('heptane');
    expect(extractorChoices(tables, 'x')).toEqual([]);
  });

  it('draws a component by stage in both its liquids, a mark at each', () => {
    const p = extractorPlot(tables, 'w', '');
    expect(p).toEqual({
      title: 'w profile',
      x: { name: 'stage, from the feed’s end', short: 'stage', unit: '', whole: true },
      y: { name: 'benzene / mole fraction', short: 'benzene', unit: '' },
      series: [
        {
          id: 'raffinate',
          label: 'raffinate',
          points: [
            [1, 0.16],
            [2, 0.01],
          ],
          tone: 'liquid',
          marked: true,
        },
        {
          id: 'extract',
          label: 'extract',
          points: [
            [1, 0.09],
            [2, 0.006],
          ],
          tone: 'liquid2',
          marked: true,
        },
      ],
      marks: [],
    });
    expect(extractorPlot(tables, 'w', 'of benzene')).toEqual(p);
    expect(extractorPlot(tables, 'w', 'of DMF')?.series[1]?.points).toEqual([
      [1, 0.66],
      [2, 0.73],
    ]);
    // The first in its tables too.
    expect(extractorPlot(tables, 'w', 'of heptane')?.series[0]?.points).toEqual([
      [1, 0.7],
      [2, 0.9],
    ]);
    expect(extractorPlot(tables, 'w', 'of water')).toBeNull();
  });

  it('draws its flows and its T', () => {
    const flows = extractorPlot(tables, 'w', 'flows');
    expect(flows?.y).toEqual({ name: 'flow', unit: 'mol/s' });
    expect(flows?.series.map((s) => [s.label, s.points])).toEqual([
      [
        'raffinate',
        [
          [1, 350],
          [2, 290],
        ],
      ],
      [
        'extract',
        [
          [1, 1100],
          [2, 1000],
        ],
      ],
    ]);
    const t = extractorPlot(tables, 'w', 'T');
    expect(t?.y).toEqual({ name: 'T', unit: 'degC' });
    expect(t?.series).toEqual([
      {
        id: 'T',
        label: 'T',
        points: [
          [1, 20],
          [2, 21],
        ],
        tone: 'neutral',
        marked: true,
      },
    ]);
  });

  it('has no plot without its stages or either liquid', () => {
    for (const k of [0, 1, 2])
      expect(
        extractorPlot(
          tables.filter((_, i) => i !== k),
          'w',
          'flows',
        ),
      ).toBeNull();
  });
});
