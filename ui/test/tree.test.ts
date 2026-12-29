import { describe, expect, it } from 'vitest';
import type { Diagnostic, DocumentSymbol } from '../src/lib/lsp';
import {
  buildTree,
  componentCount,
  flatten,
  rowAt,
  tables,
  topKey,
  worst,
  type SolveSummary,
  type TreeInput,
  type TreeNode,
  groupsOf,
} from '../src/lib/tree';
import reference from './fixtures/reference.json';
import bad from './fixtures/reference_bad.json';
import reformer from './fixtures/reformer.json';
import series from './fixtures/series.json';
import study from './fixtures/methanol_study.json';

// The fixtures are `reflux serve`'s own outlines (tools/outline.mjs).
interface Fixture {
  text: string;
  outline: DocumentSymbol[];
  diagnostics: Diagnostic[];
  plots?: string[];
}
const tree = (f: Fixture, solve: SolveSummary | null = null, streams: string[] = solve?.streams ?? []) =>
  buildTree({
    text: f.text,
    outline: f.outline,
    diagnostics: f.diagnostics,
    solve,
    streams,
    units: 'SI',
    model: 'Peng–Robinson',
    waiting: [],
    ...(f.plots ? { plots: f.plots } : {}),
  });
const find = (nodes: TreeNode[], id: string) => {
  const n = flatten(nodes).find((x) => x.id === id);
  if (!n) throw new Error(`no row ${id}`);
  return n;
};
const solved: SolveSummary = {
  status: 'solved',
  stale: false,
  error: null,
  units: ['mixer', 'cooler', 'drum', 'split', 'pump', 'valve', 'second'].map((name) => ({ name, warnings: [] })),
  streams: ['feed', 'mixed', 'cold'],
};

// A flowsheet with every kind of table the fixtures lack, its outline as the
// service makes one (a section's children, each with its keys), no details.
const synthetic = (() => {
  const lines = [
    'format = 9', //                         0
    '[model]', //                            1
    'names = ["w", "x", "y", "z"]', //       2
    '[transport]', //                        3
    'method = "x"', //                       4
    '[components]', //                       5
    'alias = ["q"]', //                      6
    'names = ["a", "b"]', //                 7
    '[definitions]', //                      8
    'k = "1 s-1"', //                        9
    '[[estimate]]', //                      10
    'T = "300 K"', //                       11
    '[[estimate]]', //                      12
    'T = "310 K"', //                       13
    '[unit.mix]', //                        14
    'type = "mixer"', //                    15
    '[spec.purity]', //                     16
    'equation = "x = 1"', //                17
    '[fit.k]', //                           18
    'data = "k.csv"', //                    19
    '[1 broken', //                         20
    '[controller.level]', //                21
    'gain = 2', //                          22
    '[reconcile.monday]', //                23
    'vary = []', //                         24
    '[dynamic.start_up]', //                25
    'lasts = "1 h"', //                     26
  ];
  const at = (a: number, b: number) => ({ start: { line: a, character: 0 }, end: { line: b, character: 99 } });
  const sym = (name: string, a: number, b: number, children: DocumentSymbol[] = []): DocumentSymbol =>
    ({ name, kind: 19, range: at(a, b), selectionRange: at(a, a), children }) as DocumentSymbol;
  const key = (name: string, l: number) => sym(name, l, l);
  const outline = [
    sym('Basis', 1, 13, [
      sym('model', 1, 2, [key('names', 2)]),
      sym('transport', 3, 4, [key('method', 4)]),
      sym('components', 5, 7, [key('alias', 6), key('names', 7)]),
      sym('definitions', 8, 9, [key('k', 9)]),
    ]),
    sym('Flowsheet', 10, 26, [
      sym('estimate', 10, 11),
      sym('estimate', 12, 13),
      sym('mix', 14, 15),
      sym('purity', 16, 17),
      sym('k', 18, 19),
      sym('', 20, 20),
      sym('level', 21, 22),
      sym('monday', 23, 24),
      sym('start_up', 25, 26),
    ]),
  ];
  const d = (line: number, message: string): Diagnostic => ({ range: at(line, line), severity: 1, message });
  return {
    text: lines.join('\n') + '\n',
    outline,
    diagnostics: [
      d(6, 'alias is old'),
      d(7, 'no compound b'),
      d(9, 'no unit s'),
      d(0, 'format 9 is new'),
      d(20, 'a header unclosed'),
    ],
  };
})();

describe('the model tree', () => {
  it("has the three sections and their rows, in the design's order", () => {
    const t = tree(reference);
    expect(t.map((s) => s.label)).toEqual(['Basis', 'Flowsheet', 'Analysis']);
    expect(t[0]?.children.map((c) => c.label)).toEqual([
      'Components',
      'Models',
      'Reactions',
      'Solver',
      'Units of measure',
    ]);
    expect(t[1]?.children.map((c) => c.label)).toEqual([
      'Diagram',
      'Feeds',
      'Units',
      'Streams',
      'Specifications',
      'Controllers',
    ]);
    expect(t[2]?.children.map((c) => c.label)).toEqual([
      'Studies',
      'Optimisations',
      'Fits',
      'Reconciliations',
      'Dynamic runs',
      'Plots',
    ]);
  });
  it('has the plots its user chose, and none before', () => {
    expect(find(tree(reference), 'analysis.plots')).toMatchObject({ count: 0, children: [] });
    const t = tree({ ...reference, plots: ['envelope:cold', 'nonsense', 'study:sweep'] });
    expect(find(t, 'analysis.plots').children).toEqual([
      {
        id: 'plot.envelope:cold',
        label: 'Phase envelope of cold',
        detail: '',
        count: null,
        state: 'complete',
        why: '',
        target: { plot: 'envelope', name: 'cold' },
        children: [],
      },
      expect.objectContaining({ id: 'plot.study:sweep', label: 'Study sweep plot' }),
    ]);
  });
  it("counts the reference flowsheet's tables", () => {
    const t = tree(reference);
    expect(find(t, 'basis.components').count).toBe(5);
    expect(find(t, 'basis.models').count).toBe(1);
    expect(find(t, 'basis.models').detail).toBe('Peng–Robinson');
    expect(find(t, 'flowsheet.feeds').count).toBe(1);
    expect(find(t, 'flowsheet.units').children.map((u) => `${u.label}:${u.detail}`)).toEqual([
      'mixer:mixer',
      'cooler:heater',
      'drum:flash_drum',
      'split:splitter',
      'pump:pump',
      'valve:valve',
      'second:flash_drum',
    ]);
    expect(find(t, 'basis.reactions').count).toBe(0);
    expect(find(t, 'basis.units').detail).toBe('SI');
    // The file's own method, in words; Wegstein where it says nothing, or has no table.
    expect(find(t, 'basis.solver').detail).toBe('Wegstein');
    expect(find(t, 'basis.solver').target).toEqual({ doc: 'solver' });
  });
  it("leads each row to its table's line", () => {
    const t = tree(reference);
    const lines = reference.text.split('\n');
    expect(lines[(find(t, 'unit.drum').target as { line: number }).line]).toBe('[unit.drum]');
    expect(lines[(find(t, 'feed.feed').target as { line: number }).line]).toBe('[feed.feed]');
    expect(find(t, 'basis.units').target).toEqual({ doc: 'units' });
    expect(find(t, 'flowsheet.diagram').target).toEqual({ doc: 'diagram' });
  });
  it('marks every unit unsolved before a solve, solved after, and unsolved again when stale', () => {
    expect(find(tree(reference), 'flowsheet.units').children.every((u) => u.state === 'unsolved')).toBe(true);
    const after = tree(reference, solved);
    expect(find(after, 'flowsheet.units').children.every((u) => u.state === 'solved')).toBe(true);
    expect(find(after, 'flowsheet').state).toBe('solved');
    const stale = tree(reference, { ...solved, stale: true });
    expect(find(stale, 'unit.drum').state).toBe('unsolved');
    expect(find(stale, 'unit.drum').why).toMatch(/changed/);
  });
  it('marks a failed unit failed, a warned one warned, and those after the failure unsolved', () => {
    const t = tree(reference, {
      ...solved,
      status: 'failed',
      error: { unit: 'drum', message: 'the flash failed' },
      units: solved.units.map((u) => (u.name === 'cooler' ? { ...u, warnings: ['cold'] } : u)),
    });
    expect(find(t, 'unit.drum').state).toBe('failed');
    expect(find(t, 'unit.drum').why).toBe('the flash failed');
    expect(find(t, 'unit.cooler').state).toBe('warning');
    expect(find(t, 'unit.valve').state).toBe('unsolved');
    expect(find(t, 'flowsheet.units').state).toBe('failed');
    expect(find(t, 'flowsheet').state).toBe('failed');
  });
  it("puts a diagnostic on its table's row, and the worst state up to its section", () => {
    const t = tree(bad);
    expect(find(t, 'unit.cooler').state).toBe('error');
    expect(find(t, 'unit.cooler').why).toBe('no unit Q (did you mean K, R?)');
    expect(find(t, 'flowsheet.units').state).toBe('error');
    expect(find(t, 'flowsheet').state).toBe('error');
    expect(find(t, 'basis').state).toBe('complete');
    expect(find(t, 'unit.drum').state).toBe('unsolved');
  });
  it('puts a diagnostic outside every table on the Flowsheet section', () => {
    const d: Diagnostic = {
      range: { start: { line: 2, character: 0 }, end: { line: 2, character: 6 } },
      message: 'format 99',
      severity: 1,
    };
    const t = tree({ ...reference, diagnostics: [d] });
    expect(find(t, 'flowsheet').state).toBe('error');
    expect(find(t, 'flowsheet').why).toBe('format 99');
  });
  it("lists a reactions file's sites and reactions, and counts the reactions", () => {
    const t = tree(reformer);
    const r = find(t, 'basis.reactions');
    expect(r.count).toBe(3);
    expect(r.children.map((c) => c.label)).toEqual(['Ni', 'reforming', 'shift', 'overall']);
  });
  it("lists a file's studies and optimisations under Analysis", () => {
    expect(find(tree(study), 'analysis.studies').children.map((c) => c.label)).toEqual(['temperature']);
    expect(find(tree(series), 'analysis.optimisations').children.length).toBeGreaterThan(0);
  });
  it('begins another of a kind from its own group', () => {
    const t = tree(reference);
    expect(flatten(t).flatMap((r) => (r.add ? [[r.id, r.add]] : []))).toEqual([
      ['flowsheet.specs', 'spec'],
      ['flowsheet.controllers', 'controller'],
      ['analysis.studies', 'study'],
      ['analysis.optimisations', 'optimize'],
      ['analysis.reconciliations', 'reconcile'],
      ['analysis.dynamics', 'dynamic'],
    ]);
  });
  it('lists one not in the file yet, by the name it has now, and marks one with a change that is not', () => {
    const wait = (kind: 'spec' | 'study' | 'optimize' | 'controller', name: string, isNew: boolean, title = name) => ({
      kind,
      name,
      isNew,
      title,
    });
    const with_ = (f: Fixture, waiting: ReturnType<typeof wait>[], solve: SolveSummary | null = null) =>
      buildTree({
        text: f.text,
        outline: f.outline,
        diagnostics: f.diagnostics,
        solve,
        streams: [],
        units: 'SI',
        model: '',
        waiting,
      });
    const t = with_(study, [
      wait('study', 'study1', true, 'mine'),
      wait('study', 'temperature', false),
      wait('spec', 'spec1', true),
    ]);
    expect(find(t, 'analysis.studies').children).toMatchObject([
      {
        id: 'study.temperature',
        label: 'temperature',
        state: 'incomplete',
        why: "A change to it isn't in the file yet",
      },
      {
        id: 'study.study1',
        label: 'mine',
        state: 'incomplete',
        why: "It isn't in the file yet: it still needs something",
        target: { run: 'study', name: 'study1', line: null },
      },
    ]);
    expect(find(t, 'flowsheet.specs').children).toMatchObject([
      { target: { form: 'spec', name: 'spec1', line: null } },
    ]);
    expect(find(t, 'analysis.optimisations').children).toEqual([]);
    expect(find(t, 'analysis.studies').children[1]?.detail).toBe('');
    // Its own row alone: not one a new one happens to share a name with, nor another's.
    for (const w of [wait('study', 'temperature', true), wait('study', 'other', false)])
      expect(find(with_(study, [w]), 'study.temperature').why).not.toMatch(/change/);
    // Another of the same name and another kind changes nothing of this one.
    const u = with_(study, [wait('optimize', 'temperature', false)]);
    expect(find(u, 'study.temperature').state).not.toBe('incomplete');
    // A specification not in the file leaves the flowsheet as its solve left it.
    const f = with_(reference, [wait('spec', 'spec1', true)], solved);
    expect(find(f, 'flowsheet').state).toBe('solved');
    expect(find(f, 'flowsheet.specs').state).toBe('incomplete');
    // Nor does a controller; one with a change in it is in the file, and says so of it.
    const g = with_(reference, [wait('controller', 'controller1', true)], solved);
    expect(find(g, 'flowsheet').state).toBe('solved');
    expect(find(g, 'flowsheet.controllers').state).toBe('incomplete');
    expect(find(g, 'controller.controller1').target).toEqual({ form: 'controller', name: 'controller1', line: null });
    // One whose table is wrong is the flowsheet's to say.
    const lines = ['[controller.level]', 'gain = "x"', '[fit.k]', 'data = "k.csv"'];
    const range = (a: number, b: number) => ({ start: { line: a, character: 0 }, end: { line: b, character: 9 } });
    const sym = (name: string, k: number) => ({ name, kind: 19, range: range(k, k + 1), selectionRange: range(k, k) });
    const wrong = buildTree({
      text: lines.join('\n'),
      outline: [{ name: 'Flowsheet', kind: 3, range: range(0, 3), selectionRange: range(0, 0), children: [sym('level', 0), sym('k', 2)] }], // prettier-ignore
      diagnostics: [{ range: range(1, 1), severity: 1, message: 'gain is a number' }],
      solve: null,
      streams: [],
      units: 'SI',
      model: '',
      waiting: [],
    });
    expect(find(wrong, 'controller.level').state).toBe('error');
    expect(find(wrong, 'flowsheet').state).toBe('error');
    // The solver's own row says what's wrong with its table, which is all it has.
    const its = buildTree({
      text: '[solver]\ntol = "a = \'b\'"',
      outline: [{ name: 'Basis', kind: 3, range: range(0, 1), selectionRange: range(0, 0), children: [{ ...sym('solver', 0), children: [] }] }], // prettier-ignore
      diagnostics: [{ range: range(1, 1), severity: 1, message: 'tol is a number' }],
      solve: null,
      streams: [],
      units: 'SI',
      model: '',
      waiting: [],
    });
    expect(find(its, 'basis.solver')).toMatchObject({ state: 'error', why: 'tol is a number', detail: 'Wegstein' });
    // A fit is shown as it ran.
    expect(find(wrong, 'fit.k').target).toEqual({ run: 'fit', name: 'k', line: 2 });
    // And no line of the text is its row's.
    expect(rowAt(f, 9999)).not.toBe('spec.spec1');
  });
  it('marks a specification as the last solve left it: met, not met with why, or not solved', () => {
    const built = (solve: SolveSummary | null) =>
      buildTree({
        text: '[spec.stable]\nvary = "x"\n[spec.other]\nvary = "y"\n',
        outline: [
          {
            name: 'Flowsheet',
            children: ['stable', 'other'].map((name, i) => {
              const at = { start: { line: 2 * i, character: 0 }, end: { line: 2 * i + 1, character: 9 } };
              return { name, kind: 19, range: at, selectionRange: at, children: [] };
            }),
          } as unknown as DocumentSymbol,
        ],
        diagnostics: [],
        solve,
        streams: [],
        units: 'SI',
        model: '',
        waiting: [],
      });
    const of = (solve: SolveSummary | null) =>
      find(built(solve), 'flowsheet.specs').children.map((c) => [c.label, c.state, c.why]);
    expect(of(null)).toEqual([
      ['stable', 'unsolved', 'Not solved yet'],
      ['other', 'unsolved', 'Not solved yet'],
    ]);
    expect(of(solved).map((r) => r.slice(1))).toEqual([
      ['solved', ''],
      ['solved', ''],
    ]);
    const failed: SolveSummary = {
      ...solved,
      status: 'failed',
      error: { unit: '', key: 'spec.stable', message: 'flowsheet: out of reach', reason: 'out of reach' },
    };
    expect(of(failed)).toEqual([
      ['stable', 'failed', 'out of reach'],
      ['other', 'unsolved', 'The solve failed'],
    ]);
    // The group's and the flowsheet's, by the worst of them.
    expect([find(built(failed), 'flowsheet.specs').state, find(built(failed), 'flowsheet').state]).toEqual([
      'failed',
      'failed',
    ]);
    expect(of({ ...failed, error: { unit: '', key: 'spec.stable', message: 'the whole of it' } })[0]).toEqual([
      'stable',
      'failed',
      'the whole of it',
    ]);
    const old = 'The text changed since the last solve';
    expect(of({ ...failed, stale: true }).map((r) => r.slice(1))).toEqual([
      ['unsolved', old],
      ['unsolved', old],
    ]);
  });
  it("lists the flowsheet's streams, solved or not", () => {
    const rows = (t: TreeNode[]) => find(t, 'flowsheet.streams').children.map((c) => [c.label, c.state]);
    expect(rows(tree(reference, solved))).toEqual([
      ['feed', 'solved'],
      ['mixed', 'solved'],
      ['cold', 'solved'],
    ]);
    // Before any solve, and a stream drawn since the last one.
    expect(find(tree(reference, null, ['feed', 'mixed']), 'flowsheet.streams').count).toBe(2);
    expect(rows(tree(reference, null, ['feed', 'mixed']))).toEqual([
      ['feed', 'unsolved'],
      ['mixed', 'unsolved'],
    ]);
    expect(rows(tree(reference, solved, ['feed', 'heater1_out1']))).toEqual([
      ['feed', 'solved'],
      ['heater1_out1', 'unsolved'],
    ]);
    expect(rows(tree(reference, { ...solved, stale: true }))[0]).toEqual(['feed', 'unsolved']);
    expect(find(tree(reference), 'flowsheet.streams').count).toBe(0);
  });
  it('knows the groups a row is under, to open them when it is chosen elsewhere', () => {
    const t = tree(reference, null, ['feed', 'cold']);
    expect(groupsOf(t, 'stream.cold')).toEqual(['flowsheet', 'flowsheet.streams']);
    expect(groupsOf(t, 'unit.cooler')).toEqual(['flowsheet', 'flowsheet.units']);
    expect(groupsOf(t, 'flowsheet.units')).toEqual(['flowsheet']);
    expect(groupsOf(t, 'flowsheet')).toEqual([]);
    expect(groupsOf(t, 'stream.gone')).toEqual([]);
  });
  it("marks what's still to do as not finished, and what's wrong as an error, a row with both among them", () => {
    const at = (line: number, code: string, message: string): Diagnostic => ({
      range: { start: { line, character: 5 }, end: { line, character: 7 } },
      severity: code === 'unfinished' ? 3 : 1,
      code,
      message,
    });
    const line = (id: string) => (find(tree(reference), id).target as { line: number }).line;
    const open = at(line('unit.cooler') + 1, 'unfinished', 'port in is open');
    const t = tree({ ...reference, diagnostics: [open] });
    expect([find(t, 'unit.cooler').state, find(t, 'unit.cooler').why]).toEqual(['incomplete', 'port in is open']);
    expect(find(t, 'flowsheet.units').state).toBe('incomplete');
    expect(find(t, 'flowsheet').state).toBe('incomplete');
    // What a unit still needs, in the words Messages has for it.
    const data = { unit: 'cooler', key: 'outlet_T', one_of: ['outlet_T', 'duty'] };
    const needs = tree({ ...reference, diagnostics: [{ ...open, data }] });
    expect(find(needs, 'unit.cooler').why).toBe('Give cooler its outlet temperature or heat added.');
    const both = tree({ ...reference, diagnostics: [open, at(line('unit.cooler') + 1, 'bad_file', 'no unit Q')] });
    expect(find(both, 'unit.cooler').state).toBe('error');
    // Outside every table: the Flowsheet section's own.
    const loose = tree({ ...reference, diagnostics: [at(0, 'unfinished', 'there is no unit yet')] });
    expect([find(loose, 'flowsheet').state, find(loose, 'flowsheet').why]).toEqual([
      'incomplete',
      'there is no unit yet',
    ]);
    expect(find(loose, 'basis').state).toBe('complete');
  });
});

describe('the pieces', () => {
  it('orders states, worst last', () => {
    expect(worst([])).toBe('complete');
    expect(worst(['solved', 'unsolved'])).toBe('unsolved');
    expect(worst(['unsolved', 'incomplete'])).toBe('incomplete');
    expect(worst(['incomplete', 'warning', 'solved'])).toBe('warning');
    expect(worst(['warning', 'error'])).toBe('error');
    expect(worst(['error', 'failed', 'warning'])).toBe('failed');
    expect(worst(['complete', 'solved'])).toBe('solved');
  });
  it("reads a table header's top key, quoted or not", () => {
    expect(topKey('[unit.cooler]', 0)).toBe('unit');
    expect(topKey('x\n  [[transport.pairs]]', 1)).toBe('transport');
    expect(topKey('["unit"."a b"]', 0)).toBe('unit');
    expect(topKey("['site'.Ni]", 0)).toBe('site');
    expect(topKey('names = []', 0)).toBe('');
    expect(topKey('[unit.cooler]', 5)).toBe('');
  });
  it('counts the components on one line or over several', () => {
    expect(componentCount(reference.text, reference.outline)).toBe(5);
    const text = '[components]\nnames = [\n  "water", # a comment\n  \'ethanol\',\n]\n';
    const outline: DocumentSymbol[] = [
      {
        name: 'Basis',
        kind: 3,
        range: r(0, 4),
        selectionRange: r(0, 0),
        children: [
          {
            name: 'components',
            kind: 3,
            range: r(0, 4),
            selectionRange: r(0, 0),
            children: [{ name: 'names', kind: 8, range: r(1, 4), selectionRange: r(1, 1) }],
          },
        ],
      },
    ];
    expect(componentCount(text, outline)).toBe(2);
    expect(componentCount('', [])).toBe(0);
  });
  it('gives the row a line is in, none before the first table', () => {
    const t = tree(reference);
    const at = (s: string) => reference.text.split('\n').indexOf(s);
    expect(rowAt(t, at('[unit.drum]'))).toBe('unit.drum');
    expect(rowAt(t, at('[unit.drum]') + 3)).toBe('unit.drum');
    expect(rowAt(t, at('[unit.split]') - 1)).toBe('unit.drum');
    expect(rowAt(t, 0)).toBeNull();
  });
  it("gives a line's row by the text's order, not the tree's", () => {
    // A fit written above the units: Fits come after Units in the tree, so
    // the last row at or above the unit's line isn't the unit's. A section
    // with no tables adds no rows.
    const sym = (name: string, a: number, b: number, children?: DocumentSymbol[]): DocumentSymbol =>
      ({ name, kind: 19, range: r(a, b), selectionRange: r(a, a), children }) as DocumentSymbol;
    const t = tree({
      text: '[fit.k]\ndata = "k.csv"\n[unit.mix]\ntype = "mixer"\n',
      outline: [sym('Flowsheet', 0, 3, [sym('k', 0, 1), sym('mix', 2, 3)]), sym('Analysis', 4, 4)],
      diagnostics: [],
    });
    expect(rowAt(t, 3)).toBe('unit.mix');
    expect(rowAt(t, 1)).toBe('fit.k');
  });
  it('reads one outline again for another text', () => {
    // An outline's tables are kept with their text; the same outline with
    // another text (a table's kind changed, its lines not) is read again.
    const sym = (name: string, a: number, b: number, children?: DocumentSymbol[]): DocumentSymbol =>
      ({ name, kind: 19, range: r(a, b), selectionRange: r(a, a), children }) as DocumentSymbol;
    const outline = [sym('Flowsheet', 0, 1, [sym('a', 0, 1)])];
    const ids = (text: string) =>
      flatten(tree({ text, outline, diagnostics: [] }))
        .map((n) => n.id)
        .filter((id) => id.endsWith('.a'));
    expect(ids('[unit.a]\ntype = "mixer"\n')).toEqual(['unit.a']);
    expect(ids('[unit.a]\ntype = "mixer"\n')).toEqual(['unit.a']);
    expect(ids('[fit.a]\ndata = "k.csv"\n')).toEqual(['fit.a']);
    // Kept: the same tables for the same text, read again for another.
    const kept = tables('[unit.a]\ntype = "mixer"\n', outline);
    expect(tables('[unit.a]\ntype = "mixer"\n', outline)).toBe(kept);
    const other = tables('[fit.a]\ndata = "k.csv"\n', outline);
    expect(other).not.toBe(kept);
    expect(tables('[fit.a]\ndata = "k.csv"\n', outline)).toBe(other);
  });
  // The tree is built again at every keystroke. Splitting the text once a
  // table made that quadratic: 6 s a keystroke on 1,050 units (step 17).
  // 3,000 tables of 3,000-odd characters each now take a few milliseconds;
  // the quadratic build took 3,000 splits of 9 MB, over a minute.
  it('builds a big flowsheet in one pass over its text', () => {
    const n = 3000;
    const pad = '#'.repeat(3000);
    const text = Array.from({ length: n }, (_, k) => `[unit.u${k}]\ntype = "heater" ${pad}\n`).join('');
    const t0 = performance.now();
    const t = buildTree({
      text,
      outline: [
        {
          name: 'Flowsheet',
          kind: 3,
          range: r(0, 2 * n),
          selectionRange: r(0, 0),
          children: Array.from({ length: n }, (_, k) => ({
            name: `u${k}`,
            kind: 19,
            range: r(2 * k, 2 * k + 1),
            selectionRange: r(2 * k, 2 * k),
          })),
        },
      ],
      diagnostics: [],
      solve: null,
      streams: [],
      units: 'SI',
      model: '',
      waiting: [],
    });
    const ms = performance.now() - t0;
    expect(find(t, 'unit.u2999').label).toBe('u2999');
    expect(ms).toBeLessThan(2000);
  });
  it('gives the rows of an array table their own ids', () => {
    const text = '[[transport.pairs]]\na = 1\n[[transport.pairs]]\na = 2\n';
    const sym = (line: number): DocumentSymbol => ({
      name: 'pairs',
      kind: 3,
      range: r(line, line + 1),
      selectionRange: r(line, line),
    });
    const t = buildTree({
      text,
      outline: [{ name: 'Basis', kind: 3, range: r(0, 3), selectionRange: r(0, 0), children: [sym(0), sym(2)] }],
      diagnostics: [],
      solve: null,
      streams: [],
      units: 'SI',
      model: '',
      waiting: [],
    });
    const ids = flatten(t).map((n) => n.id);
    expect(new Set(ids).size).toBe(ids.length);
  });
  it('rings every run through time while a flow is set by nothing', () => {
    const lines = ['[dynamic.start]', 'lasts = "10 min"', '[study.s]', 'vary = []'];
    const r = (a: number, b: number) => ({ start: { line: a, character: 0 }, end: { line: b, character: 9 } });
    const sym = (name: string, k: number) => ({ name, kind: 19, range: r(k, k + 1), selectionRange: r(k, k) });
    const of = (unready?: string, waiting: TreeInput['waiting'] = []) =>
      buildTree({
        text: lines.join('\n'),
        outline: [
          {
            name: 'Analysis',
            kind: 3,
            range: r(0, 3),
            selectionRange: r(0, 0),
            children: [sym('start', 0), sym('s', 2)],
          },
        ],
        diagnostics: [],
        solve: null,
        streams: [],
        units: 'SI',
        model: '',
        waiting,
        ...(unready === undefined ? {} : { unready: { start: unready, s: 'not a run' } }),
      });
    const oil = of('nothing sets the flow of oil out of drum');
    expect(find(oil, 'dynamic.start').state).toBe('incomplete');
    expect(find(oil, 'dynamic.start').why).toBe('Can’t run yet: nothing sets the flow of oil out of drum');
    expect(find(oil, 'analysis.dynamics').state).toBe('incomplete');
    expect(find(oil, 'study.s').state).not.toBe('incomplete');
    for (const t of [of(''), of()]) expect(find(t, 'dynamic.start').why).toBe('');
    // A change the file hasn't yet is said before it.
    const held = of('nothing', [{ kind: 'dynamic', name: 'start', title: 'start', isNew: false }]);
    expect(find(held, 'dynamic.start').why).toBe("A change to it isn't in the file yet");
  });
  // The whole tree, a row a line, held to test/fixtures/trees.txt: every id,
  // label, detail, count, state, why and target, in each state a row can show.
  // Read through when it changes.
  it('is the golden tree in every state', async () => {
    const render = (nodes: TreeNode[], depth = 0): string[] =>
      nodes.flatMap((n) => [
        `${'  '.repeat(depth)}${n.id} | ${n.label} | ${n.detail} | ${n.count ?? '-'} | ${n.state} | ${n.why.replace(/\n/g, ' / ')} | ${JSON.stringify(n.target)}`,
        ...render(n.children, depth + 1),
      ]);
    const loose: Diagnostic = {
      range: { start: { line: 2, character: 0 }, end: { line: 2, character: 10 } },
      severity: 1,
      message: 'format 1 is old',
    };
    const cases: [string, TreeNode[]][] = [
      ['reference, not solved', tree(reference)],
      ['reference, solved', tree(reference, solved)],
      [
        'reference, failed at second, drum warned',
        tree(reference, {
          ...solved,
          status: 'failed',
          error: { unit: 'second', message: 'no split' },
          units: [{ name: 'drum', warnings: ['two liquids', 'cold'] }],
        }),
      ],
      ['reference, solved then changed', tree(reference, { ...solved, stale: true })],
      [
        'reference, a unit with no unit and a loose diagnostic',
        tree({ ...bad, diagnostics: [...bad.diagnostics, loose] }),
      ],
      [
        'reformer, engineering units',
        buildTree({
          text: reformer.text,
          outline: reformer.outline,
          diagnostics: [],
          solve: null,
          streams: [],
          units: 'engineering',
          model: 'Peng–Robinson',
          waiting: [],
        }),
      ],
      [
        'series, field units',
        buildTree({
          text: series.text,
          outline: series.outline,
          diagnostics: [],
          solve: null,
          streams: [],
          units: 'field',
          model: '',
          waiting: [],
        }),
      ],
      [
        'methanol study, an unknown unit set',
        buildTree({
          text: study.text,
          outline: study.outline,
          diagnostics: [],
          solve: null,
          streams: [],
          units: 'imperial',
          model: '',
          waiting: [],
        }),
      ],
      [
        'every kind of table, failed with no unit named',
        buildTree({
          ...synthetic,
          solve: { status: 'failed', stale: false, units: [], streams: [], error: { unit: '', message: 'no tears' } },
          streams: [],
          units: 'SI',
          model: 'NRTL',
          waiting: [],
        }),
      ],
      [
        'an empty text',
        buildTree({
          text: '',
          outline: [],
          diagnostics: [],
          solve: null,
          streams: [],
          units: 'SI',
          model: '',
          waiting: [],
        }),
      ],
      [
        'every kind of table, failed with no error',
        buildTree({
          ...synthetic,
          diagnostics: [],
          solve: { status: 'failed', stale: false, units: [], streams: [], error: null },
          streams: [],
          units: 'SI',
          model: 'NRTL',
          waiting: [],
        }),
      ],
    ];
    const text = cases.map(([name, nodes]) => `# ${name}\n${render(nodes).join('\n')}\n`).join('\n');
    await expect(text).toMatchFileSnapshot('fixtures/trees.txt');
  });
  it('selects for a line the deepest row there, a unit before its group, the first line too', () => {
    const nodes = tree(reference);
    expect(rowAt(nodes, 19)).toBe('unit.mixer');
    expect(rowAt(nodes, 23)).toBe('unit.mixer');
    expect(rowAt(nodes, 0)).toBe(null);
    const first: TreeNode = {
      id: 'x',
      label: 'x',
      detail: '',
      count: null,
      state: 'complete',
      why: '',
      target: { line: 0 },
      children: [],
    };
    expect(rowAt([first], 0)).toBe('x');
  });
  it('reads a top key only from a header', () => {
    expect(topKey('names = [ "a" ]', 0)).toBe('');
    expect(topKey('  [[ reaction.x ]]', 0)).toBe('reaction');
  });
  it('counts components only in [components], whatever comes first, and none with no names', () => {
    const sym = (name: string, line: number, end: number, children?: DocumentSymbol[]): DocumentSymbol =>
      ({
        name,
        kind: 19,
        range: { start: { line, character: 0 }, end: { line: end, character: 0 } },
        selectionRange: { start: { line, character: 0 }, end: { line, character: 0 } },
        ...(children ? { children } : {}),
      }) as DocumentSymbol;
    expect(
      componentCount(synthetic.text, synthetic.outline),
      'components, not the model first; its names, not its first key',
    ).toBe(2);
    const text = '[components]\n"names" = [\n  "a", # a "comment"\n  "b",\n]\n';
    const outline = [sym('Basis', 0, 5, [sym('components', 0, 4, [sym('names', 1, 4)])])];
    expect(componentCount(text, outline), 'its key quoted, a quote in a comment').toBe(3);
    expect(componentCount('[components]\n', [sym('Basis', 0, 1, [sym('components', 0, 0)])])).toBe(0);
  });
});

function r(a: number, b: number) {
  return { start: { line: a, character: 0 }, end: { line: b, character: 0 } };
}
