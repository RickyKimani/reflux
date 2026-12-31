import { describe, expect, it } from 'vitest';
import {
  autoSolveDue,
  autoSolveLimit,
  csvCells,
  csvName,
  csvRows,
  derivativesSaid,
  fractionDone,
  heard,
  howFar,
  iterated,
  largest,
  outcomeText,
  pointNotes,
  progressText,
  runTitle,
  streamGroups,
  streamTable,
  tsv,
  type Block,
  type ResultTable,
} from '../src/lib/runs';
import { must } from './must';

const table = (name: string, columns: [string, string][], rows: [string, (number | null)[]][]): ResultTable => ({
  name,
  label: 'stream',
  columns: columns.map(([n, unit]) => ({ name: n, unit })),
  rows: rows.map(([label, values]) => ({ label, values })),
});

// A solve's tables as the service gives them: two streams, one with a vapour.
const tables: ResultTable[] = [
  table(
    'streams',
    [
      ['T', 'degC'],
      ['vapour fraction', ''],
    ],
    [
      ['feed', [25, 0]],
      ['gas', [80, 1]],
    ],
  ),
  table(
    'component flows',
    [
      ['methane', 'kmol/h'],
      ['ethane', 'kmol/h'],
    ],
    [
      ['feed', [1, 2]],
      ['gas', [3, 4]],
    ],
  ),
  table(
    'mole fractions',
    [
      ['methane', ''],
      ['ethane', ''],
    ],
    [
      ['feed', [0.25, 0.75]],
      ['gas', [0.5, 0.5]],
    ],
  ),
  table(
    'vapour',
    [
      ['fraction', ''],
      ['H', 'kJ/mol'],
    ],
    [
      ['feed', [null, null]],
      ['gas', [1, -80]],
    ],
  ),
  table(
    'vapour mole fractions',
    [
      ['methane', ''],
      ['ethane', ''],
    ],
    [
      ['feed', [null, null]],
      ['gas', [0.5, 0.5]],
    ],
  ),
];

describe('convergence', () => {
  it('follows blocks by their notifications, each pass under its block', () => {
    const b: Block[] = [];
    heard(b, { kind: 'block', block: 0, units: ['mixer', 'drum'], tears: ['recycle'], specs: ['purity'] });
    heard(b, { kind: 'pass', block: 0, number: 1, tears: [0.5], specs: [-2] });
    heard(b, { kind: 'pass', block: 0, number: 2, tears: [1e-3], specs: [1e-4] });
    heard(b, { kind: 'ended', block: 0 });
    // A pass for a block not begun is taken as begun; a pass with no number is the next.
    heard(b, { kind: 'pass', block: 2, tears: ['x', 3] });
    expect(b).toStrictEqual([
      {
        block: 0,
        units: ['mixer', 'drum'],
        tears: ['recycle'],
        specs: ['purity'],
        passes: [
          { number: 1, tears: [0.5], specs: [-2] },
          { number: 2, tears: [1e-3], specs: [1e-4] },
        ],
        ended: true,
      },
      { block: 2, units: [], tears: [], specs: [], passes: [{ number: 1, tears: [NaN, 3], specs: [] }], ended: false },
    ]);
  });
  it('ignores what names no block', () => {
    const b: Block[] = [];
    heard(b, { kind: 'pass', number: 1 });
    heard(b, { kind: 'point', block: -1 });
    expect(b).toStrictEqual([]);
  });
  it("takes a pass's largest residual by size, tears and specs alike", () => {
    expect(largest({ tears: [0.5, -3], specs: [2] })).toBe(3);
    expect(largest({ tears: [], specs: [-4] })).toBe(4);
    expect(largest({ tears: [], specs: [] })).toBe(0);
  });
  it('shows only the blocks that iterated', () => {
    const b: Block[] = [];
    heard(b, { kind: 'block', block: 0, units: ['feed'], tears: [], specs: [] });
    heard(b, { kind: 'ended', block: 0 });
    heard(b, { kind: 'pass', block: 1, number: 1, tears: [1], specs: [] });
    expect(iterated(b).map((x) => x.block)).toStrictEqual([1]);
  });
});

describe('progress', () => {
  const p = { kind: 'solve' as const, name: '', passes: 0, done: 0, total: 0 };
  it('says what runs and how far', () => {
    expect(progressText(p)).toBe('Solving…');
    expect(progressText({ ...p, passes: 3 })).toBe('Solving, pass 3…');
    expect(progressText({ ...p, kind: 'study', name: 'temperature', done: 4, total: 50 })).toBe(
      'Running temperature, 4 of 50 points…',
    );
    expect(progressText({ ...p, kind: 'optimize', name: 'best', passes: 2 })).toBe('Optimising best, pass 2…');
    expect(progressText({ ...p, kind: 'fit', name: 'k' })).toBe('Fitting k…');
    expect(progressText({ ...p, kind: 'reconcile', name: 'monday', passes: 3 })).toBe('Reconciling monday, pass 3…');
    // A run through time says its own time.
    const run = { ...p, kind: 'dynamic' as const, name: 'step', done: 220, total: 1800 };
    expect(progressText(run)).toBe('Running step, 3 min 40 s of 30 min…');
    expect(howFar(run)).toBe('3 min 40 s of 30 min…');
    expect(howFar({ ...run, kind: 'study' })).toBe('220 of 1800 points…');
    expect(howFar({ ...run, total: 0 })).toBe('Running…');
  });
  it('knows how much is done only by points', () => {
    expect(fractionDone(p)).toBe(null);
    expect(fractionDone({ ...p, passes: 9 })).toBe(null);
    expect(fractionDone({ ...p, done: 5, total: 50 })).toBe(0.1);
    expect(fractionDone({ ...p, done: 60, total: 50 })).toBe(1);
  });
});

describe('Auto-solve', () => {
  const due = { on: true, errors: 0, current: true, changed: true, lastMs: null, otherRun: false };
  it('solves an edited text that loads, when its last solve was quick', () => {
    expect(autoSolveDue(due)).toBe(true);
    expect(autoSolveDue({ ...due, lastMs: autoSolveLimit - 1 })).toBe(true);
  });
  it('waits for a slow flowsheet, an error, a stale diagnostic, an unchanged text, another run', () => {
    expect(autoSolveDue({ ...due, on: false })).toBe(false);
    expect(autoSolveDue({ ...due, lastMs: autoSolveLimit })).toBe(false);
    expect(autoSolveDue({ ...due, errors: 1 })).toBe(false);
    expect(autoSolveDue({ ...due, current: false })).toBe(false);
    expect(autoSolveDue({ ...due, changed: false })).toBe(false);
    expect(autoSolveDue({ ...due, otherRun: true })).toBe(false);
  });
});

describe('the stream table', () => {
  it("groups the solve's tables, a phase with its composition", () => {
    expect(streamGroups(tables)).toStrictEqual([
      { id: 'streams', label: 'State', tables: ['streams'] },
      { id: 'component flows', label: 'Molar flows', tables: ['component flows'] },
      { id: 'mole fractions', label: 'Mole fractions', tables: ['mole fractions'] },
      { id: 'vapour', label: 'Vapour', tables: ['vapour', 'vapour mole fractions'] },
    ]);
    expect(streamGroups([])).toStrictEqual([]);
  });
  it('shows the groups chosen, a quantity a row, the streams across', () => {
    const t = streamTable(tables, ['streams', 'vapour'], null);
    expect(t.streams).toStrictEqual(['feed', 'gas']);
    expect(t.rows).toStrictEqual([
      { group: 'State', name: 'T', unit: 'degC', values: [25, 80], fraction: false },
      { group: 'State', name: 'vapour fraction', unit: '', values: [0, 1], fraction: true },
      { group: 'Vapour', name: 'fraction', unit: '', values: [null, 1], fraction: true },
      { group: 'Vapour', name: 'H', unit: 'kJ/mol', values: [null, -80], fraction: false },
      { group: 'Vapour mole fractions', name: 'methane', unit: '', values: [null, 0.5], fraction: true },
      { group: 'Vapour mole fractions', name: 'ethane', unit: '', values: [null, 0.5], fraction: true },
    ]);
  });
  it("shows the state when no group chosen is in the solve's tables", () => {
    expect(streamTable(tables, ['liquid'], null).rows.map((r) => r.name)).toStrictEqual(['T', 'vapour fraction']);
    expect(streamTable(tables, [], null).rows.map((r) => r.name)).toStrictEqual(['T', 'vapour fraction']);
  });
  it("shows the streams chosen in the solve's order, all when none of them is there", () => {
    const t = streamTable(tables, ['component flows'], ['gas', 'feed', 'gone']);
    expect(t.streams).toStrictEqual(['feed', 'gas']);
    const one = streamTable(tables, ['component flows'], ['gas']);
    expect(one.streams).toStrictEqual(['gas']);
    expect(one.rows.map((r) => r.values)).toStrictEqual([[3], [4]]);
    expect(streamTable(tables, ['streams'], ['gone']).streams).toStrictEqual(['feed', 'gas']);
  });
  it('has no streams with no stream table', () => {
    expect(streamTable([], ['streams'], null)).toStrictEqual({ streams: [], rows: [] });
  });
});

describe('the clipboard and CSV', () => {
  it("reads a CSV's cells, quotes and line breaks inside a quoted cell", () => {
    expect(csvCells('a,b\r\n"c,d","e ""f"""\n"g\nh",\n')).toStrictEqual([
      ['a', 'b'],
      ['c,d', 'e "f"'],
      ['g\nh', ''],
    ]);
    expect(csvCells('a,b')).toStrictEqual([['a', 'b']]);
    expect(csvCells('a,')).toStrictEqual([['a', '']]);
    expect(csvCells('')).toStrictEqual([]);
  });
  it('writes tab-separated cells as a spreadsheet pastes them', () => {
    expect(
      tsv([
        ['stream', 'T [K]'],
        ['a\tb', 'say "x"'],
        ['c\nd', '1.5e-7'],
      ]),
    ).toBe('stream\tT [K]\n"a\tb"\t"say ""x"""\n"c\nd"\t1.5e-7\n');
  });
  it("keeps the header and the streams asked for, each value the CSV's own text", () => {
    const csv = 'stream,T [K]\nfeed,298.15\ngas,353.15000000000003\n';
    expect(csvRows(csv, ['gas'])).toStrictEqual([
      ['stream', 'T [K]'],
      ['gas', '353.15000000000003'],
    ]);
    expect(csvRows(csv, null)).toHaveLength(3);
    expect(csvRows('', null)).toStrictEqual([]);
  });
  it('names a CSV beside its flowsheet', () => {
    expect(csvName('C:\\work\\reference.toml', 'streams')).toBe('C:\\work\\reference-streams.csv');
    expect(csvName('Untitled-1', 'a b/c')).toBe('Untitled-1-a_b_c.csv');
    expect(csvName('/a.b/plant', 'x')).toBe('/a.b/plant-x.csv');
  });
});

describe("a run's document", () => {
  it('is titled by its kind and name', () => {
    expect(runTitle('study', 'temperature')).toBe('Study temperature');
    expect(runTitle('optimize', 'best')).toBe('Optimisation best');
    expect(runTitle('fit', 'k')).toBe('Fit k');
  });
  const study = {
    points: [
      { status: 'solved', outputs: [{ value: 1, reason: '' }] },
      {
        status: 'no_value',
        outputs: [
          { value: null, reason: '' },
          { value: null, reason: 'no vapour' },
        ],
      },
      { status: 'failed', outputs: [] },
      'junk',
    ],
  };
  it("notes a study's points, each with its first reason", () => {
    expect(pointNotes(study)).toStrictEqual([
      { status: 'solved', why: '' },
      { status: 'no_value', why: 'no vapour' },
      { status: 'failed', why: '' },
      { status: '', why: '' },
    ]);
    expect(pointNotes(null)).toStrictEqual([]);
  });
  it('says what a run did', () => {
    expect(outcomeText('study', 'done', study, '')).toBe('4 points: 1 solved, 1 with no value, 1 failed');
    expect(outcomeText('study', 'done', { points: [{ status: 'solved' }] }, '')).toBe('1 points: 1 solved');
    expect(outcomeText('optimize', 'done', { iterations: [{}], solves: 7 }, '')).toBe(
      'Optimal after 1 iteration, 7 solves',
    );
    expect(outcomeText('optimize', 'done', { iterations: [{}, {}] }, '')).toBe('Optimal after 2 iterations, 0 solves');
    expect(outcomeText('fit', 'done', { measurements: 24, dof: 22, iterations: 7 }, '')).toBe(
      'Fitted on 24 measurements, 22 degrees of freedom, 7 iterations',
    );
    const read = { readings: [{ used: true }, { used: true }], iterations: 4, solves: 5 };
    expect(outcomeText('reconcile', 'done', read, '')).toBe('2 readings, 4 iterations, 5 solves');
    const out = { ...read, readings: [{ used: true }, { used: false }, { used: false }] };
    expect(outcomeText('reconcile', 'done', out, '')).toBe('1 reading, 2 left out, 4 iterations, 5 solves');
    expect(outcomeText('reconcile', 'cancelled', null, '')).toBe('Stopped');
    expect(outcomeText('reconcile', 'failed', null, 'too few readings')).toBe('Failed: too few readings');
    const ran = { status: 'finished', times: [0, 900, 1800], steps: 53, closure: { material: -4e-14, energy: 3e-13 } };
    expect(outcomeText('dynamic', 'done', ran, '')).toBe('30 min in 53 steps, balances closed to 3×10⁻¹³');
    expect(outcomeText('dynamic', 'done', { ...ran, closure: { material: -4e-13, energy: 3e-13 } }, '')).toBe(
      '30 min in 53 steps, balances closed to 4×10⁻¹³',
    );
    expect(outcomeText('dynamic', 'done', { ...ran, closure: null }, '')).toBe('30 min in 53 steps');
    // One stopped keeps what it did, and says how far it got; one that couldn't go on says why.
    expect(outcomeText('dynamic', 'cancelled', { ...ran, status: 'stopped' }, 'cancelled')).toBe(
      'Stopped at 30 min in 53 steps, balances closed to 3×10⁻¹³',
    );
    expect(outcomeText('dynamic', 'cancelled', null, 'cancelled')).toBe('Stopped');
    const stopped = { ...ran, status: 'stopped', stopped_at: 1234, reason: 'the drum is full of liquid' };
    expect(outcomeText('dynamic', 'done', stopped, '')).toBe('Stopped at 20 min 34 s: the drum is full of liquid');
    expect(outcomeText('dynamic', 'done', { ...stopped, stopped_at: null, reason: null }, '')).toBe(
      'Stopped at 30 min: ',
    );
    expect(outcomeText('dynamic', 'failed', { status: 'failed' }, 'nothing sets the flow of gas')).toBe(
      'Failed: nothing sets the flow of gas',
    );
    expect(runTitle('reconcile', 'monday')).toBe('Reconciliation monday');
    expect(runTitle('dynamic', 'step')).toBe('Dynamic run step');
    expect(outcomeText('fit', 'failed', null, 'no data')).toBe('Failed: no data');
    expect(outcomeText('fit', 'failed', null, '')).toBe('Failed');
    expect(outcomeText('study', 'cancelled', study, 'cancelled')).toBe('Stopped');
    const envelope = { points: [{}, {}, {}], criticals: [{}], ended: 'the pressure limit', complete: false };
    expect(outcomeText('envelope', 'done', envelope, '')).toBe(
      '3 points, 1 critical point; ended early: the pressure limit',
    );
    // A whole one ends too, and isn't cut short.
    expect(outcomeText('envelope', 'done', { ...envelope, complete: true }, '')).toBe('3 points, 1 critical point');
    expect(outcomeText('envelope', 'done', { points: [{}], criticals: [{}, {}] }, '')).toBe(
      '1 points, 2 critical points',
    );
    expect(outcomeText('envelope', 'done', null, '')).toBe('0 points, 0 critical points');
    const binary = { branches: [{ points: [{}, {}] }, { points: [{}] }, {}], azeotropes: [{}] };
    expect(outcomeText('binary', 'done', binary, '')).toBe('3 points, 1 azeotrope');
    expect(outcomeText('binary', 'done', { azeotropes: [{}, {}] }, '')).toBe('0 points, 2 azeotropes');
    expect(outcomeText('binary', 'failed', null, 'no split')).toBe('Failed: no split');
    expect(runTitle('envelope', 'feed')).toBe('Phase envelope feed');
    expect(runTitle('binary', 'a|b|1 atm')).toBe('Binary diagram a|b|1 atm');
    const tracing = { kind: 'envelope' as const, name: 'feed', uri: '', passes: 0, done: 0, total: 0 };
    expect(progressText(tracing)).toBe('Tracing the envelope of feed…');
    expect(progressText({ ...tracing, kind: 'binary', name: 'a|b|1 atm' })).toBe('Tracing a–b at 1 atm…');
    expect(progressText({ ...tracing, kind: 'binary', name: 'odd' })).toBe('Tracing odd…');
    expect(progressText({ ...tracing, kind: 'binary', name: 'a||1 atm' })).toBe('Tracing a||1 atm…');
    // A stream's name is its own, bars and all.
    expect(progressText({ ...tracing, name: 'a|b|c' })).toBe('Tracing the envelope of a|b|c…');
    expect(outcomeText('binary', 'done', null, '')).toBe('0 points, 0 azeotropes');
  });
});

describe("where a study's derivatives come from", () => {
  type Made = [source: string, value: number | null, error: number | null, note?: string];
  const report = (...points: Made[][]) => ({
    sensitivities: [
      { output: 'T', input: 'feed.a.P' },
      { output: 'P', input: 'feed.a.P' },
    ],
    points: points.map((ds) => ({
      derivatives: ds.map(([source, value, error, note = '']) => ({ source, value, error, note })),
    })),
  });
  const exact: Made = ['exact', 2, null];
  it('is nothing where none was asked for, or none was made', () => {
    expect(derivativesSaid(null)).toBeNull();
    expect(derivativesSaid({ points: [{ outputs: [] }] })).toBeNull();
    expect(derivativesSaid(report([['', null, null]]))).toBeNull();
  });
  it('says nothing of one with no note at all', () => {
    const [p] = report([exact, exact]).points;
    const bare = { points: [{ derivatives: must(p).derivatives.map(({ source, value }) => ({ source, value })) }] };
    expect(derivativesSaid(bare)?.notes).toEqual([]);
  });
  it('is the units’ own where every one is exact, those with no value apart', () => {
    expect(derivativesSaid(report([exact, exact], [exact, ['', null, null]]))).toEqual({
      whole: 'Every derivative is exact, from the units’ own.',
      notes: [],
    });
  });
  it('counts those from differences, with how good the worst of them is', () => {
    const one: Made = ['differences', -4, 2e-8, 'a corner'];
    expect(derivativesSaid(report([exact, exact], [one, exact]))).toEqual({
      whole: 'Of 4 derivatives, 1 is from differences, good to 5.0×10⁻⁹ of their size or better; the rest are exact.',
      notes: ['d(T)/d(feed.a.P), at 1 point: a corner'],
    });
    const worse: Made = ['differences', 1, 3e-7, 'a corner'];
    // One of 0 has no part of itself to be good to.
    const none: Made = ['differences', 0, 1e-3, 'a corner'];
    const all = derivativesSaid(report([one, none], [worse, none], [one, ['differences', 5, 0]]));
    expect(all).toEqual({
      whole: 'Every derivative is from differences, good to 3.0×10⁻⁷ of their size or better.',
      notes: ['d(T)/d(feed.a.P), at every point: a corner', 'd(P)/d(feed.a.P), at 2 points: a corner'],
    });
    expect(derivativesSaid(report([none, none], [exact, none]))?.whole).toBe(
      'Of 4 derivatives, 3 are from differences; the rest are exact.',
    );
  });
});

describe('the cases a planted mistake found untested', () => {
  it("takes a pass's own number, and a block ends only by its end", () => {
    const b: Block[] = [];
    heard(b, { kind: 'pass', block: 0, number: 7, tears: [1], specs: [] });
    heard(b, { kind: 'point', block: 0 });
    expect(b[0]?.passes[0]?.number).toBe(7);
    expect(b[0]?.ended).toBe(false);
  });
  it('groups every table a solve can give, each phase by its label', () => {
    const names = [
      'streams',
      'component flows',
      'mass flows',
      'mole fractions',
      'mass fractions',
      'vapour',
      'vapour mole fractions',
      'liquid',
      'liquid mole fractions',
      'liquid2',
      'liquid2 mole fractions',
    ];
    expect(streamGroups(names.map((n) => table(n, [], [])))).toStrictEqual([
      { id: 'streams', label: 'State', tables: ['streams'] },
      { id: 'component flows', label: 'Molar flows', tables: ['component flows'] },
      { id: 'mass flows', label: 'Mass flows', tables: ['mass flows'] },
      { id: 'mole fractions', label: 'Mole fractions', tables: ['mole fractions'] },
      { id: 'mass fractions', label: 'Mass fractions', tables: ['mass fractions'] },
      { id: 'vapour', label: 'Vapour', tables: ['vapour', 'vapour mole fractions'] },
      { id: 'liquid', label: 'Liquid', tables: ['liquid', 'liquid mole fractions'] },
      { id: 'liquid2', label: 'Liquid 2', tables: ['liquid2', 'liquid2 mole fractions'] },
    ]);
  });
  it('takes the streams from the stream table wherever it is, and a stream a table lacks as no value', () => {
    const flows = table('component flows', [['methane', 'mol/s']], [['gas', [3]]]);
    const streams = table(
      'streams',
      [['T', 'K']],
      [
        ['feed', [300]],
        ['gas', [280]],
      ],
    );
    const t = streamTable([flows, streams], ['component flows'], null);
    expect(t.streams).toStrictEqual(['feed', 'gas']);
    expect(t.rows[0]?.values).toStrictEqual([null, 3]);
  });
  it('reads line breaks as CSV writes them: CRLF, CR alone, an empty line, a last line with none', () => {
    expect(csvCells('a\rb')).toStrictEqual([['a'], ['b']]);
    expect(csvCells('a\n\nb')).toStrictEqual([['a'], [''], ['b']]);
    expect(csvCells('a')).toStrictEqual([['a']]);
  });
  it('names a CSV with one _ for a run of other characters', () => {
    expect(csvName('f.toml', 'a  b')).toBe('f-a_b.csv');
  });
  it("says each kind of point that's there and only those, and a report with nothing", () => {
    expect(outcomeText('study', 'done', { points: [{ status: 'solved' }, { status: 'failed' }] }, '')).toBe(
      '2 points: 1 solved, 1 failed',
    );
    expect(outcomeText('study', 'done', { points: [{ status: 'no_value' }] }, '')).toBe(
      '1 points: 0 solved, 1 with no value',
    );
    expect(outcomeText('optimize', 'done', null, '')).toBe('Optimal after 0 iterations, 0 solves');
    expect(outcomeText('fit', 'done', null, '')).toBe('Fitted on 0 measurements, 0 degrees of freedom, 0 iterations');
    expect(outcomeText('fit', 'done', { measurements: Infinity, dof: '3' }, '')).toBe(
      'Fitted on 0 measurements, 0 degrees of freedom, 0 iterations',
    );
  });
  it('takes the first reason that is text', () => {
    expect(
      pointNotes({ points: [{ status: 'no_value', outputs: [{ reason: null }, { reason: 'x' }] }] }),
    ).toStrictEqual([{ status: 'no_value', why: 'x' }]);
  });
  it('takes a block with no names as one of none', () => {
    expect(heard([], { kind: 'block', block: 0 })[0]?.units).toStrictEqual([]);
  });
  it('titles a solve too', () => {
    expect(runTitle('solve', 'x')).toBe('Solve x');
  });
});
