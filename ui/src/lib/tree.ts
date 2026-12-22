// The model tree (docs/ui-design.md's Layout and Navigation): three sections,
// Basis, Flowsheet and Analysis, built from the service's outline of the text
// and each row's state from its diagnostics and the last solve. A section
// shows the worst state of what it holds, so a problem shows from the top.

import { contains, type Diagnostic, type DocumentSymbol } from './lsp';
import { plotList, plotName, plotTitle, type PlotKind } from './plots';

export type State = 'complete' | 'solved' | 'unsolved' | 'incomplete' | 'warning' | 'error' | 'failed';

const rank: Record<State, number> = {
  complete: 0,
  solved: 1,
  unsolved: 2,
  incomplete: 3,
  warning: 4,
  error: 5,
  failed: 6,
};

/** The worse of states, `complete` for none. */
export function worst(states: readonly State[]): State {
  let w: State = 'complete';
  for (const s of states) if (rank[s] > rank[w]) w = s;
  return w;
}

/** Where a row leads: a line of the text, a document of its own, or a run's document (its table at `line`). */
export type Target =
  | { line: number }
  | { doc: 'settings' | 'units' | 'diagram' | 'components' | 'models' | 'reactions' }
  | { run: 'study' | 'optimize' | 'fit'; name: string; line: number }
  | { plot: PlotKind; name: string }
  | null;

export interface TreeNode {
  id: string;
  label: string;
  detail: string;
  /** How many it holds, shown at the right; null for none shown. */
  count: number | null;
  state: State;
  /** Why the state, on hover. */
  why: string;
  target: Target;
  children: TreeNode[];
}

/** What the last solve said, for the rows' states. */
export interface SolveSummary {
  status: 'solved' | 'failed';
  /** The text has changed since: its states are shown as unsolved. */
  stale: boolean;
  units: { name: string; warnings: string[] }[];
  streams: string[];
  error: { unit: string; message: string } | null;
}

/** A table of the text: its top key, its name below that, its line. */
interface Table {
  top: string;
  name: string;
  detail: string;
  line: number;
  sym: DocumentSymbol;
}

/** The top key of the table header at a symbol's first line: [unit.cooler] is unit. */
export function topKey(text: string, line: number): string {
  const l = text.split('\n')[line] ?? '';
  const m = /^\s*\[\[?\s*("([^"]*)"|'([^']*)'|[A-Za-z0-9_-]+)/.exec(l);
  return m ? (m[2] ?? m[3] ?? m[1] ?? '') : '';
}

function tables(text: string, outline: readonly DocumentSymbol[]): Table[] {
  return outline.flatMap((section) =>
    (section.children ?? []).map((sym) => {
      const line = sym.range.start.line;
      return { top: topKey(text, line), name: sym.name, detail: sym.detail ?? '', line, sym };
    }),
  );
}

/** How many names `[components] names = [...]` lists. */
export function componentCount(text: string, outline: readonly DocumentSymbol[]): number {
  const t = tables(text, outline).find((x) => x.top === 'components');
  const names = t?.sym.children?.find((c) => c.name === 'names');
  if (!names) return 0;
  const lines = text
    .split('\n')
    .slice(names.range.start.line, names.range.end.line + 1)
    .join('\n');
  const list = lines.slice(lines.indexOf('['));
  return [...list.matchAll(/"(?:[^"\\]|\\.)*"|'[^']*'/g)].length;
}

const unitSetLabel: Record<string, string> = { SI: 'SI', engineering: 'SI, °C, bar', field: 'Field' };

export interface TreeInput {
  /** The text the outline was made from (Doc.outlineText). */
  text: string;
  outline: readonly DocumentSymbol[];
  diagnostics: readonly Diagnostic[];
  solve: SolveSummary | null;
  units: string;
  /** The model's name for the Models row, if known. */
  model: string;
}

export function buildTree(input: TreeInput): TreeNode[] {
  const { text, outline, diagnostics, solve } = input;
  const all = tables(text, outline);
  const of = (...tops: string[]) => all.filter((t) => tops.includes(t.top));
  const diagsIn = (t: Table) => diagnostics.filter((d) => contains(t.sym.range, d.range.start));
  const placed = new Set<Diagnostic>();
  // Numbers to show: a solve that succeeded on the text as it is.
  const live = solve !== null && !solve.stale && solve.status === 'solved';
  // An array table's rows share a name: the second and later take their line.
  const seen = new Set<string>();
  const idOf = (t: Table) => {
    const id = `${t.top}.${t.name}`;
    const out = seen.has(id) ? `${id}@${t.line}` : id;
    seen.add(out);
    return out;
  };

  const row = (t: Table, extra: { state?: State; why?: string; target?: Target } = {}): TreeNode => {
    const ds = diagsIn(t);
    ds.forEach((d) => placed.add(d));
    const own: State = ds.length ? 'error' : (extra.state ?? 'complete');
    return {
      id: idOf(t),
      label: t.name,
      detail: t.detail,
      count: null,
      state: own,
      why: ds.length ? ds.map((d) => d.message).join('\n') : (extra.why ?? ''),
      target: extra.target ?? { line: t.line },
      children: [],
    };
  };
  const run = (kind: 'study' | 'optimize' | 'fit') =>
    of(kind).map((t) => row(t, { target: { run: kind, name: t.name, line: t.line } }));

  const group = (id: string, label: string, rows: TreeNode[], more: Partial<TreeNode> = {}): TreeNode => ({
    id,
    label,
    detail: '',
    count: rows.length,
    state: worst(rows.map((r) => r.state)),
    why: '',
    target: rows[0]?.target ?? null,
    children: rows,
    ...more,
  });

  const unitState = (name: string): { state: State; why: string } => {
    if (!solve) return { state: 'unsolved', why: 'Not solved yet' };
    if (solve.stale) return { state: 'unsolved', why: 'The text changed since the last solve' };
    if (solve.error && solve.error.unit === name) return { state: 'failed', why: solve.error.message };
    const u = solve.units.find((x) => x.name === name);
    if (u && u.warnings.length) return { state: 'warning', why: u.warnings.join('\n') };
    // A failed solve's report keeps no unit's numbers, before the failure or after.
    if (solve.status === 'failed')
      return {
        state: 'unsolved',
        why: solve.error?.unit ? `The solve failed at ${solve.error.unit}` : 'The solve failed',
      };
    return { state: 'solved', why: '' };
  };

  // Basis
  // One table (TOML refuses a second); its row is the Components row itself.
  const comp = of('components').map((t) => row(t))[0];
  const components = group('basis.components', 'Components', [], {
    count: componentCount(text, outline),
    state: comp?.state ?? 'complete',
    why: comp?.why ?? '',
    target: { doc: 'components' },
  });
  const modelRows = of('model', 'transport').map((t) => row(t));
  const models = group('basis.models', 'Models', modelRows, {
    detail: input.model,
    count: of('model').length,
    target: { doc: 'models' },
  });
  const reactionRows = of('site', 'reaction', 'definitions').map((t) => row(t));
  const reactions = group('basis.reactions', 'Reactions', reactionRows, {
    count: of('reaction').length,
    target: { doc: 'reactions' },
  });
  const unitsOfMeasure: TreeNode = {
    id: 'basis.units',
    label: 'Units of measure',
    detail: unitSetLabel[input.units] ?? input.units,
    count: null,
    state: 'complete',
    why: '',
    target: { doc: 'units' },
    children: [],
  };

  // Flowsheet
  const feeds = group(
    'flowsheet.feeds',
    'Feeds',
    of('feed', 'estimate').map((t) => row(t, live ? { state: 'solved' } : { state: 'unsolved' })),
  );
  const units = group(
    'flowsheet.units',
    'Units',
    of('unit').map((t) => row(t, unitState(t.name))),
  );
  const streams = group(
    'flowsheet.streams',
    'Streams',
    (solve?.streams ?? []).map(
      (s) =>
        ({
          id: `stream.${s}`,
          label: s,
          detail: '',
          count: null,
          state: live ? 'solved' : 'unsolved',
          why: '',
          target: null,
          children: [],
        }) satisfies TreeNode,
    ),
  );
  const specs = group(
    'flowsheet.specs',
    'Specifications',
    of('spec').map((t) => row(t)),
  );
  const diagram: TreeNode = {
    id: 'flowsheet.diagram',
    label: 'Diagram',
    detail: '',
    count: null,
    state: 'complete',
    why: '',
    target: { doc: 'diagram' },
    children: [],
  };

  // Analysis
  const studies = group('analysis.studies', 'Studies', run('study'));
  const optimisations = group('analysis.optimisations', 'Optimisations', run('optimize'));
  const fits = group('analysis.fits', 'Fits', run('fit'));
  const plotRows = plotList(
    of('unit').map((t) => ({ name: t.name, type: t.detail })),
    of('study').map((t) => t.name),
  ).map((r): TreeNode => ({
    id: `plot.${plotName(r)}`,
    label: plotTitle(r),
    detail: '',
    count: null,
    state: 'complete',
    why: '',
    target: { plot: r.kind, name: r.name },
    children: [],
  }));
  const plots = group('analysis.plots', 'Plots', plotRows);

  // A diagnostic outside every table (format, a syntax error between tables)
  // goes on the Flowsheet section itself.
  const loose = diagnostics.filter((d) => !placed.has(d));
  const section = (id: string, label: string, rows: TreeNode[], extra: Diagnostic[] = []): TreeNode => ({
    id,
    label,
    detail: '',
    count: null,
    state: worst([...rows.map((r) => r.state), ...(extra.length ? ['error' as State] : [])]),
    why: extra.map((d) => d.message).join('\n'),
    target: null,
    children: rows,
  });
  return [
    section('basis', 'Basis', [components, models, reactions, unitsOfMeasure]),
    section('flowsheet', 'Flowsheet', [diagram, feeds, units, streams, specs], loose),
    section('analysis', 'Analysis', [studies, optimisations, fits, plots]),
  ];
}

/** Every row, depth first, for Go to anything and the tests. */
export function flatten(nodes: readonly TreeNode[]): TreeNode[] {
  return nodes.flatMap((n) => [n, ...flatten(n.children)]);
}

/** The deepest table holding a line, as a tree row's id: what a line selects. */
export function rowAt(nodes: readonly TreeNode[], line: number): string | null {
  let best: string | null = null;
  let bestLine = -1;
  for (const n of flatten(nodes)) {
    if (
      n.target &&
      'line' in n.target &&
      n.target.line <= line &&
      n.target.line > bestLine &&
      n.children.length === 0
    ) {
      best = n.id;
      bestLine = n.target.line;
    }
  }
  return best;
}
