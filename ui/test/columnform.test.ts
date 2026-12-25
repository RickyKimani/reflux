import { describe, expect, it } from 'vitest';
import type { Table } from '../src/lib/basis';
import {
  addDrawOps,
  blankSpec,
  choiceId,
  endOps,
  freedoms,
  productsOf,
  readSpec,
  rowOps,
  rowsOf,
  rowWith,
  specChoices,
  specMeasure,
  replaces,
  specOps,
  specRows,
  specsOf,
  stillDrafts,
  takeDrawOps,
  withSpec,
  writeSpec,
  type Draft,
  type Spec,
  type SpecRow,
} from '../src/lib/columnform';
import type { LoadedSheet, SheetPort, SheetUnit } from '../src/lib/diagram';
import { must } from './must';

// A column's form (the owner's review of 2026-12-23): its specifications by
// name, written as the file's equations and read back to the same choice;
// its ends with the products and specifications that go with each.
const port = (name: string, dir: 'in' | 'out', stream: string, key = name, index: number | null = null): SheetPort => ({
  name,
  dir,
  stream,
  key,
  index,
});
const spec = (over: Partial<Spec>): Spec => ({ ...blankSpec, ...over });

const column: SheetUnit = {
  name: 'c',
  type: 'column',
  ports: [port('feed', 'in', 'f'), port('distillate', 'out', 'top'), port('bottoms', 'out', 'bot')],
};
const sheet: LoadedSheet = {
  units: [column, { name: 'k', type: 'valve', ports: [port('in', 'in', 'top'), port('out', 'out', 'end')] }],
  feeds: ['f'],
  products: ['bot', 'end'],
  layout: { units: [], streams: [] },
  stale: false,
};
const set = (key: (string | number)[], value: unknown) => ({ op: 'set', key: ['unit', 'c', ...key], value });

describe("a column's specifications", () => {
  const both: [string, Spec][] = [
    ['reflux_ratio = 2.5', spec({ kind: 'reflux_ratio', value: '2.5' })],
    ['boilup_ratio = 1e1', spec({ kind: 'boilup_ratio', value: '1e1' })],
    ['bottoms.F = 60 mol/s', spec({ kind: 'flow', product: 'bottoms', value: '60', unit: 'mol/s' })],
    [
      'distillate.x[propane] = 0.98',
      spec({ kind: 'fraction', product: 'distillate', component: 'propane', value: '0.98' }),
    ],
    [
      "bottoms.x['n-butane'] = 1 %",
      spec({ kind: 'fraction', product: 'bottoms', component: 'n-butane', value: '1 %' }),
    ],
    [
      "distillate.n['1-butanol'] = 0.99*feeds.n['1-butanol']",
      spec({ kind: 'recovery', product: 'distillate', component: '1-butanol', value: '0.99' }),
    ],
    ['stage5.T = 323 K', spec({ kind: 'stage_T', stage: '5', value: '323', unit: 'K' })],
    ['(stage12.T in degC) = -50', spec({ kind: 'stage_T', stage: '12', value: '-50', unit: 'degC' })],
    ['condenser.duty = -1.5 MW', spec({ kind: 'condenser.duty', value: '-1.5', unit: 'MW' })],
    ['reboiler.duty = +2 MW', spec({ kind: 'reboiler.duty', value: '+2', unit: 'MW' })],
  ];

  it('are read as the form chooses them, and written back the same', () => {
    for (const [equation, s] of both) {
      expect(readSpec(equation), equation).toEqual(s);
      expect(writeSpec(s), equation).toBe(equation);
    }
    // However they're spaced, and without the brackets' or quotes' need.
    expect(readSpec('  reflux_ratio  =  2.5 ')).toEqual(must(both[0])[1]);
    expect(readSpec("distillate.x[ 'propane' ] = 0.98")).toEqual(must(both[3])[1]);
    expect(readSpec("distillate.n['1-butanol'] = 0.99 * feeds.n['1-butanol']")).toEqual(must(both[5])[1]);
    expect(readSpec('stage12.T in degC = -50')).toEqual(must(both[7])[1]);
  });

  it('a new one is a reflux ratio still to give', () => {
    expect(blankSpec).toEqual({ kind: 'reflux_ratio', product: '', component: '', stage: '', value: '', unit: '' });
    // Its number stays as it's typed.
    expect(writeSpec(spec({ value: '2.50' }))).toBe('reflux_ratio = 2.50');
    expect(writeSpec(spec({ kind: 'boilup_ratio', value: '1.0' }))).toBe('boilup_ratio = 1.0');
  });

  it('it has no name for stay as their equations', () => {
    for (const e of [
      'reflux_ratio = 2*x',
      'x reflux_ratio = 2',
      'bottoms.F = distillate.F',
      'bottoms.F = 60 mol/s + 1 mol/s',
      'a distillate.x[propane] = 0.98',
      'distillate.x[propane] = 0.98 + 0',
      'distillate.n[a] = 0.9*feeds.n[b]',
      'stage5.T = 50 degC',
      'stage5.T = stage6.T',
      'a stage5.T = 323 K',
      'stage5.T = 323 K + 1 K',
      'a (stage5.T in degC) = 5',
      '(stage5.T in degC) = 5 + 1',
      'x condenser.duty = 1 W',
      'reboiler.duty = 1 W + 2 W',
      'boilup_ratio = 1 + 2',
      'a.boilup_ratio = 1',
    ])
      expect(readSpec(e), e).toEqual(spec({ kind: 'equation', value: e }));
    expect(writeSpec(spec({ kind: 'equation', value: ' stage5.T = stage6.T ' }))).toBe('stage5.T = stage6.T');
  });

  it("aren't written until they're whole", () => {
    expect(writeSpec(blankSpec)).toBeNull();
    expect(writeSpec(spec({ value: ' ' }))).toBeNull();
    expect(writeSpec(spec({ kind: 'fraction', product: 'bottoms', value: '0.1' }))).toBeNull();
    expect(writeSpec(spec({ kind: 'recovery', product: 'bottoms', value: '0.1' }))).toBeNull();
    expect(writeSpec(spec({ kind: 'stage_T', stage: ' ', value: '300', unit: 'K' }))).toBeNull();
    expect(writeSpec(spec({ kind: 'equation' }))).toBeNull();
    // A typographic minus, a number with its own unit, spaces round a stage.
    expect(writeSpec(spec({ kind: 'condenser.duty', value: '−2', unit: 'MW' }))).toBe('condenser.duty = -2 MW');
    expect(writeSpec(spec({ kind: 'flow', product: 'bottoms', value: '5 kmol/h', unit: 'mol/s' }))).toBe(
      'bottoms.F = 5 kmol/h',
    );
    expect(writeSpec(spec({ kind: 'stage_T', stage: ' 5 ', value: '300 K', unit: 'degC' }))).toBe('stage5.T = 300 K');
    expect(writeSpec(spec({ kind: 'stage_T', stage: ' 5 ', value: '30', unit: 'degC' }))).toBe(
      '(stage5.T in degC) = 30',
    );
  });

  it('are typed in what they measure', () => {
    expect(
      (
        [
          'reflux_ratio',
          'boilup_ratio',
          'flow',
          'fraction',
          'recovery',
          'stage_T',
          'condenser.duty',
          'reboiler.duty',
          'equation',
        ] as const
      ).map(specMeasure),
    ).toEqual(['number', 'number', 'molar_flow', 'fraction', 'fraction', 'temperature', 'power', 'power', 'number']);
  });

  it('are offered for the ends and products the column has', () => {
    const all = specChoices({ condenser: 'partial-mixed', reboiler: 'partial' }, ['vapour', 'side1']);
    expect(all.map((c) => [c.id, c.label])).toEqual([
      ['reflux_ratio', 'Reflux ratio'],
      ['boilup_ratio', 'Boil-up ratio'],
      ['flow:vapour', 'Vapour distillate flow'],
      ['fraction:vapour', 'Vapour distillate fraction of'],
      ['recovery:vapour', 'Vapour distillate recovery of'],
      ['flow:side1', 'Side1 flow'],
      ['fraction:side1', 'Side1 fraction of'],
      ['recovery:side1', 'Side1 recovery of'],
      ['condenser.duty', 'Condenser duty'],
      ['reboiler.duty', 'Reboiler duty'],
      ['stage_T', 'Temperature of stage'],
      ['equation', 'An equation'],
    ]);
    expect(all[2]).toMatchObject({ kind: 'flow', product: 'vapour' });
    expect(all[0]).toMatchObject({ kind: 'reflux_ratio', product: '' });
    const ids = (t: Table | null) => specChoices(t, []).map((c) => c.id);
    expect(ids({ condenser: 'none', reboiler: 'partial' })).toEqual([
      'boilup_ratio',
      'reboiler.duty',
      'stage_T',
      'equation',
    ]);
    expect(ids({ condenser: 'total', reboiler: 'none' })).toEqual([
      'reflux_ratio',
      'condenser.duty',
      'stage_T',
      'equation',
    ]);
    expect(ids(null).length).toBe(6);
    expect(specChoices({}, ['light_cut'])[2]?.label).toBe('Light cut flow');
    // A choice's id is its specification's.
    expect(choiceId(must(both[2])[1])).toBe('flow:bottoms');
    expect(choiceId(must(both[0])[1])).toBe('reflux_ratio');
  });

  it('are as many as the ends and the free draws ask for', () => {
    expect(freedoms({ condenser: 'total', reboiler: 'partial' })).toBe(2);
    expect(freedoms({ condenser: 'partial-mixed', reboiler: 'partial' })).toBe(3);
    expect(freedoms({ condenser: 'none', reboiler: 'none' })).toBe(0);
    expect(freedoms({ condenser: 'partial' })).toBe(1);
    expect(freedoms({ reboiler: 'partial' })).toBe(1);
    expect(freedoms(null)).toBe(0);
    expect(freedoms({ condenser: 'total', draws: [{ port: 'a' }, { port: 'b', rate: '1 mol/s' }] })).toBe(2);
  });

  it('are the file’s, whole or none', () => {
    expect(specsOf({ specs: ['a = 1', 'b = 2'] })).toEqual(['a = 1', 'b = 2']);
    expect(specsOf({ specs: 'a = 1' })).toEqual([]);
    expect(specsOf(null)).toEqual([]);
    expect(specOps('c', ['a = 1'])).toEqual([set(['specs'], ['a = 1'])]);
    expect(specOps('c', [])).toEqual([set(['specs'], null)]);
  });

  it('being filled in keep their place among the file’s', () => {
    const file = ['reflux_ratio = 2', 'bottoms.F = 60 mol/s'];
    const draft = (at: number, sent: string | null = null): Draft => ({ at, spec: spec({ value: `${at}` }), sent });
    expect(specRows(file, [], 3).map((r) => [r.file, r.spec?.kind ?? null, r.draft])).toEqual([
      [0, 'reflux_ratio', null],
      [1, 'flow', null],
      [-1, null, null],
    ]);
    // More than it takes are shown still, to be taken out.
    expect(specRows(file, [], 1).length).toBe(2);
    const [second, first] = [draft(5), draft(1)];
    const rows = specRows(file, [second, first], 2);
    expect(rows.map((r) => r.file)).toEqual([0, -1, 1, -1]);
    expect(rows[1]?.draft).toBe(first);
    expect(rows[1]?.spec).toBe(first.spec);
    expect(rows[3]?.draft).toBe(second);
    // Two past the file's end stand in their own order, whichever came first.
    for (const both of [
      [draft(3), draft(2)],
      [draft(2), draft(3)],
    ])
      expect(specRows(['a = 1'], both, 0).map((r) => r.draft?.at ?? null)).toEqual([null, 2, 3]);
    // One written stands as a draft only until the file has it.
    expect(specRows(file, [draft(0, 'reflux_ratio = 2')], 0).length).toBe(2);
    expect(specRows(file, [draft(0, 'reflux_ratio = 3')], 0).length).toBe(3);
    // Those it takes the place of aren't shown beside it, and the others
    // keep their places in the file.
    const of = (...was: string[]) => ({ ...draft(0), was: was.map((equation) => ({ equation, seen: false })) });
    const over = of('reflux_ratio = 2');
    expect(specRows(file, [over], 2).map((r) => r.file)).toEqual([-1, 1]);
    expect(withSpec(file, specRows(file, [over], 2), 0, 'c = 3')).toEqual(['c = 3', ...file]);
    expect(specRows(file, [of(...file)], 2).map((r) => r.file)).toEqual([-1, -1]);
    // Changed and changed back before the file had either: the file's row.
    const back = { ...of('reflux_ratio = 2', 'reflux_ratio = 3'), sent: 'reflux_ratio = 2' };
    expect(specRows(file, [back], 2).map((r) => r.file)).toEqual([0, 1]);
    // Not in the file: every one shown.
    expect(specRows(file, [of('reflux_ratio = 9')], 2).map((r) => r.file)).toEqual([-1, 0, 1]);
  });

  it('replace what they did before too, until the file is read without it', () => {
    const d = (sent: string | null, ...was: [string, boolean][]): Draft => ({
      at: 0,
      spec: blankSpec,
      sent,
      was: was.map(([equation, seen]) => ({ equation, seen })),
    });
    // The file's own, then the number sent for it, changed again at once.
    const first: SpecRow = { spec: blankSpec, file: 0, draft: null };
    expect(replaces(first, 'a = 1')).toEqual([{ equation: 'a = 1', seen: false }]);
    expect(replaces({ ...first, file: -1 }, null)).toEqual([]);
    const again: SpecRow = { spec: blankSpec, file: -1, draft: d('b = 2', ['a = 1', true]) };
    expect(replaces(again, 'b = 2')).toEqual(d(null, ['a = 1', true], ['b = 2', false]).was);
    // Written: the file's row. Not yet: the same draft, the very list.
    expect(stillDrafts(['b = 2'], [d('b = 2'), d('c = 3')])).toEqual([d('c = 3')]);
    expect(stillDrafts(['b = 2'], [d('c = 3'), d('b = 2')])).toEqual([d('c = 3')]);
    const waiting = [d('c = 3', ['b = 2', false]), d(null), { at: 1, spec: blankSpec, sent: null }];
    expect(stillDrafts(['a = 1'], waiting)).toBe(waiting);
    // One replaced still on its way stays till it's been there and gone.
    const there = stillDrafts(['b = 2'], waiting);
    expect(there[0]).toEqual(d('c = 3', ['b = 2', true]));
    expect(there[1]).toBe(waiting[1]);
    expect(stillDrafts(['b = 2'], there)).toBe(there);
    expect(stillDrafts(['a = 1'], there)[0]).toEqual(d('c = 3'));
  });

  it('being filled in are written where they stand', () => {
    const file = ['a = 1', 'b = 2'];
    const d: Draft = { at: 1, spec: blankSpec, sent: null };
    const rows = specRows(file, [d], 4);
    expect(withSpec(file, rows, 1, 'c = 3')).toEqual(['a = 1', 'c = 3', 'b = 2']);
    expect(withSpec(file, rows, 3, 'c = 3')).toEqual(['a = 1', 'b = 2', 'c = 3']);
    expect(withSpec([], specRows([], [], 2), 1, 'c = 3')).toEqual(['c = 3']);
    // Past another draft, which isn't the file's.
    const two = specRows(file, [d, { ...d, at: 2 }], 4);
    expect(two.map((r) => r.file)).toEqual([0, -1, -1, 1]);
    expect(withSpec(file, two, 2, 'c = 3')).toEqual(['a = 1', 'c = 3', 'b = 2']);
  });
});

describe("a column's ends", () => {
  const total: Table = {
    condenser: 'total',
    reboiler: 'partial',
    distillate: 'top',
    bottoms: 'bot',
    specs: ['reflux_ratio = 2', 'distillate.F = 40 mol/s'],
  };

  it('a partial condenser gives a vapour in the distillate’s place, its stream and specification kept', () => {
    expect(endOps(sheet, column, total, 'condenser', 'partial')).toEqual([
      set(['condenser'], 'partial'),
      set(['vapour'], 'top'),
      set(['distillate'], null),
      set(['specs'], ['reflux_ratio = 2', 'vapour.F = 40 mol/s']),
    ]);
    // Everywhere it's named, and a boil-up left alone.
    const twice = { ...total, specs: ['boilup_ratio = 2', 'distillate.F = 2 mol/s + distillate.n[a]'] };
    expect(endOps(sheet, column, twice, 'condenser', 'partial').at(-1)).toEqual(
      set(['specs'], ['boilup_ratio = 2', 'vapour.F = 2 mol/s + vapour.n[a]']),
    );
    // Its port not written yet: nothing to take out.
    expect(endOps(sheet, column, null, 'condenser', 'partial')).toEqual([
      set(['condenser'], 'partial'),
      set(['vapour'], 'top'),
    ]);
    // An inlet of the name is no product.
    const fed = { ...column, ports: [...column.ports, port('vapour', 'in', 'v')] };
    expect(endOps(sheet, fed, null, 'condenser', 'partial')).toEqual([
      set(['condenser'], 'partial'),
      set(['vapour'], 'top'),
    ]);
    // Only the product's name changes, not a word that ends as it does.
    const odd = { ...total, specs: ['reflux_ratio = 2', 'mydistillate.F = distillate.F'] };
    expect(endOps(sheet, column, odd, 'condenser', 'partial').at(-1)).toEqual(
      set(['specs'], ['reflux_ratio = 2', 'mydistillate.F = vapour.F']),
    );
  });

  it('one of both products adds an open port, and a specification to give', () => {
    expect(endOps(sheet, column, total, 'condenser', 'partial-mixed')).toEqual([
      set(['condenser'], 'partial-mixed'),
      set(['vapour'], ''),
    ]);
  });

  it('back from both, the product no longer made lets its stream go, and what named it', () => {
    const mixed: SheetUnit = {
      ...column,
      ports: [
        port('feed', 'in', 'f'),
        port('vapour', 'out', 'top'),
        port('distillate', 'out', 'd'),
        port('bottoms', 'out', 'bot'),
      ],
    };
    const t: Table = {
      condenser: 'partial-mixed',
      reboiler: 'partial',
      vapour: 'top',
      distillate: 'd',
      specs: ['reflux_ratio = 2', 'vapour.F = 1 mol/s', 'distillate.F = 40 mol/s'],
    };
    const s = { ...sheet, units: [mixed, must(sheet.units[1])] };
    expect(endOps(s, mixed, t, 'condenser', 'total')).toEqual([
      set(['condenser'], 'total'),
      { op: 'connect', unit: 'k', port: 'in', stream: '' },
      set(['vapour'], null),
      set(['specs'], ['reflux_ratio = 2', 'distillate.F = 40 mol/s']),
    ]);
    // A product nothing takes has nothing to open.
    expect(endOps(s, mixed, t, 'condenser', 'partial').map((o) => o.op)).toEqual(['set', 'set', 'set']);
  });

  it('none takes its specifications and its own settings with it', () => {
    const t: Table = {
      ...total,
      condenser_pressure: '1 bar',
      subcooling: '5 K',
      reflux_T: '300 K',
      specs: ['condenser.duty = -1 MW', 'bottoms.F = 60 mol/s'],
    };
    expect(endOps(sheet, column, t, 'condenser', 'none')).toEqual([
      set(['condenser'], 'none'),
      set(['vapour'], 'top'),
      set(['distillate'], null),
      set(['condenser_pressure'], null),
      set(['reflux_T'], null),
      set(['subcooling'], null),
      set(['specs'], ['bottoms.F = 60 mol/s']),
    ]);
    // Subcooling is a total condenser's alone; the condenser's pressure isn't.
    expect(endOps(sheet, column, { ...t, specs: [] }, 'condenser', 'partial').slice(3)).toEqual([
      set(['reflux_T'], null),
      set(['subcooling'], null),
    ]);
    expect(endOps(sheet, column, { ...t, specs: [] }, 'condenser', 'total')).toEqual([set(['condenser'], 'total')]);
    expect(endOps(sheet, column, total, 'reboiler', 'none')).toEqual([
      set(['reboiler'], 'none'),
      set(['specs'], ['reflux_ratio = 2']),
    ]);
    const boiled = { ...total, specs: ['boilup_ratio = 2', 'reboiler.duty = 1 MW'] };
    expect(endOps(sheet, column, boiled, 'reboiler', 'none')).toEqual([
      set(['reboiler'], 'none'),
      set(['specs'], null),
    ]);
    // A reboiler chosen changes nothing of the top.
    expect(endOps(sheet, column, total, 'reboiler', 'partial')).toEqual([set(['reboiler'], 'partial')]);
  });

  it('chosen first on a column new to the diagram, whose reboiler is still to choose', () => {
    expect(endOps(sheet, column, { specs: ['reflux_ratio = 2'] }, 'condenser', 'total')).toEqual([
      set(['condenser'], 'total'),
    ]);
    expect(endOps(sheet, column, null, 'reboiler', 'partial')).toEqual([set(['reboiler'], 'partial')]);
    // The top as it is put down: a distillate, and what's said of it kept.
    expect(endOps(sheet, column, { specs: ['distillate.F = 1 mol/s'] }, 'reboiler', 'partial')).toEqual([
      set(['reboiler'], 'partial'),
    ]);
    // A top the file has otherwise isn't the reboiler's to change.
    const odd = { ...column, ports: [port('feed', 'in', 'f'), port('vapour', 'out', 'top')] };
    expect(endOps(sheet, odd, { vapour: 'top', subcooling: '1 K' }, 'reboiler', 'partial')).toEqual([
      set(['reboiler'], 'partial'),
    ]);
  });

  it('keep a list of outlets as it is', () => {
    const listed: SheetUnit = {
      ...column,
      ports: [
        port('feed', 'in', 'f'),
        port('distillate', 'out', 'top', 'out', 0),
        port('bottoms', 'out', 'bot', 'out', 1),
      ],
    };
    expect(endOps(sheet, listed, { ...total, specs: ['reflux_ratio = 2'] }, 'condenser', 'partial')).toEqual([
      set(['condenser'], 'partial'),
    ]);
  });
});

describe('side draws, side heaters and steps', () => {
  const t: Table = {
    condenser: 'total',
    reboiler: 'partial',
    side1: 'top',
    draws: [
      { port: 'side1', stage: 5, phase: 'liquid' },
      { port: 'side3', stage: 9, phase: 'vapour', rate: '1 mol/s' },
    ],
    specs: ['reflux_ratio = 2', 'side1.F = 3 mol/s', 'bottoms.F = 60 mol/s'],
  };
  const drawn: SheetUnit = {
    ...column,
    ports: [...column.ports.filter((p) => p.name !== 'distillate'), port('side1', 'out', 'top')],
  };

  it('are tables in a list, changed, added and taken out one at a time', () => {
    expect(rowsOf(t, 'draws').length).toBe(2);
    expect(rowsOf({ draws: [1, null, [2], { a: 1 }] }, 'draws')).toEqual([{ a: 1 }]);
    expect(rowsOf({ draws: 'x' }, 'draws')).toEqual([]);
    expect(rowsOf(null, 'draws')).toEqual([]);
    const h: Table = { heaters: [{ stage: 1 }, { stage: 2 }] };
    expect(rowOps('c', h, 'heaters', 1, { stage: 3 })).toEqual([set(['heaters'], [{ stage: 1 }, { stage: 3 }])]);
    expect(rowOps('c', h, 'heaters', 0, { stage: 3 })).toEqual([set(['heaters'], [{ stage: 3 }, { stage: 2 }])]);
    expect(rowOps('c', h, 'heaters', 2, { stage: 3 })).toEqual([
      set(['heaters'], [{ stage: 1 }, { stage: 2 }, { stage: 3 }]),
    ]);
    expect(rowOps('c', h, 'heaters', 0, null)).toEqual([set(['heaters'], [{ stage: 2 }])]);
    expect(rowOps('c', { heaters: [{ stage: 1 }] }, 'heaters', 0, null)).toEqual([set(['heaters'], null)]);
    expect(rowWith({ stage: 1, rate: 2 }, 'rate', null)).toEqual({ stage: 1 });
    expect(rowWith({ stage: 1 }, 'rate', 'x')).toEqual({ stage: 1, rate: 'x' });
  });

  it('a new draw has a port of its own, open, and its stage to come', () => {
    expect(addDrawOps(drawn, t)).toEqual([
      set(['draws'], [...rowsOf(t, 'draws'), { port: 'side2', stage: '', phase: 'liquid' }]),
      set(['side2'], ''),
    ]);
    expect(addDrawOps(column, null)).toEqual([
      set(['draws'], [{ port: 'side1', stage: '', phase: 'liquid' }]),
      set(['side1'], ''),
    ]);
    // A name a port has is taken, though no draw has it.
    expect(addDrawOps(drawn, {}).at(-1)).toEqual(set(['side2'], ''));
  });

  it('one taken out takes its port, its stream and its specification', () => {
    expect(takeDrawOps(sheet, drawn, t, 0)).toEqual([
      { op: 'connect', unit: 'k', port: 'in', stream: '' },
      set(['draws'], [{ port: 'side3', stage: 9, phase: 'vapour', rate: '1 mol/s' }]),
      set(['side1'], null),
      set(['specs'], ['reflux_ratio = 2', 'bottoms.F = 60 mol/s']),
    ]);
    // One with a rate frees nothing, and one with no port in the file has none to take.
    expect(takeDrawOps(sheet, drawn, t, 1)).toEqual([set(['draws'], [{ port: 'side1', stage: 5, phase: 'liquid' }])]);
    // One specified otherwise: the column takes one fewer, so the last goes.
    const other = { ...t, specs: ['reflux_ratio = 2', 'bottoms.F = 60 mol/s', 'stage5.T = 300 K'] };
    expect(takeDrawOps(sheet, drawn, other, 0).at(-1)).toEqual(
      set(['specs'], ['reflux_ratio = 2', 'bottoms.F = 60 mol/s']),
    );
    const only = { draws: [{ port: 'side1' }], side1: '', specs: ['side1.F = 1 mol/s'] };
    expect(takeDrawOps(sheet, drawn, only, 0).slice(1)).toEqual([
      set(['draws'], null),
      set(['side1'], null),
      set(['specs'], null),
    ]);
  });

  it('a specification is of any outlet', () => {
    expect(productsOf(drawn)).toEqual(['bottoms', 'side1']);
  });
});
