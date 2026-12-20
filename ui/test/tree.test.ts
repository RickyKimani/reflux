import { describe, expect, it } from 'vitest';
import type { Diagnostic, DocumentSymbol } from '../src/lib/lsp';
import {
  buildTree,
  componentCount,
  flatten,
  rowAt,
  topKey,
  worst,
  type SolveSummary,
  type TreeNode,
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
}
const tree = (f: Fixture, solve: SolveSummary | null = null) =>
  buildTree({
    text: f.text,
    outline: f.outline,
    diagnostics: f.diagnostics,
    solve,
    units: 'SI',
    model: 'Peng–Robinson',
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
    sym('Flowsheet', 10, 20, [
      sym('estimate', 10, 11),
      sym('estimate', 12, 13),
      sym('mix', 14, 15),
      sym('purity', 16, 17),
      sym('k', 18, 19),
      sym('', 20, 20),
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
    expect(t[0]?.children.map((c) => c.label)).toEqual(['Components', 'Models', 'Reactions', 'Units of measure']);
    expect(t[1]?.children.map((c) => c.label)).toEqual(['Diagram', 'Feeds', 'Units', 'Streams', 'Specifications']);
    expect(t[2]?.children.map((c) => c.label)).toEqual(['Studies', 'Optimisations', 'Fits', 'Plots']);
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
  it('lists the solved streams', () => {
    expect(find(tree(reference, solved), 'flowsheet.streams').children.map((c) => c.label)).toEqual([
      'feed',
      'mixed',
      'cold',
    ]);
    expect(find(tree(reference), 'flowsheet.streams').count).toBe(0);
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
      units: 'SI',
      model: '',
    });
    const ids = flatten(t).map((n) => n.id);
    expect(new Set(ids).size).toBe(ids.length);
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
          units: 'engineering',
          model: 'Peng–Robinson',
        }),
      ],
      [
        'series, field units',
        buildTree({
          text: series.text,
          outline: series.outline,
          diagnostics: [],
          solve: null,
          units: 'field',
          model: '',
        }),
      ],
      [
        'methanol study, an unknown unit set',
        buildTree({
          text: study.text,
          outline: study.outline,
          diagnostics: [],
          solve: null,
          units: 'imperial',
          model: '',
        }),
      ],
      [
        'every kind of table, failed with no unit named',
        buildTree({
          ...synthetic,
          solve: { status: 'failed', stale: false, units: [], streams: [], error: { unit: '', message: 'no tears' } },
          units: 'SI',
          model: 'NRTL',
        }),
      ],
      ['an empty text', buildTree({ text: '', outline: [], diagnostics: [], solve: null, units: 'SI', model: '' })],
      [
        'every kind of table, failed with no error',
        buildTree({
          ...synthetic,
          diagnostics: [],
          solve: { status: 'failed', stale: false, units: [], streams: [], error: null },
          units: 'SI',
          model: 'NRTL',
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
