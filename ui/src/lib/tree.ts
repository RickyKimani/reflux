// The model tree (docs/ui-design.md's Layout and Navigation): three sections,
// Basis, Flowsheet and Analysis, built from the service's outline of the text
// and each row's state from its diagnostics and the last solve. A section
// shows the worst state of what it holds, so a problem shows from the top.

import { contains, isUnfinished, type Diagnostic, type DocumentSymbol } from './lsp';
import { planWords, runs, type PlanKind, type RunPlan } from './planform';
import { plotRef, plotTitle, type PlotKind } from './plots';
import { defaults, methods } from './solver';
import { toDo } from './unitform';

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

/** Findings' state: an error, or all of them still to do; complete for none. */
const stateOf = (ds: readonly Diagnostic[]): State => worst(ds.map((d) => (isUnfinished(d) ? 'incomplete' : 'error')));

/** Where a row leads: a line of the text, a document of its own, or a run's document (its table at `line`). */
export type Target =
  | { line: number }
  | { doc: 'settings' | 'units' | 'diagram' | 'components' | 'models' | 'reactions' | 'solver' }
  | { run: RunPlan | 'fit'; name: string; line: number | null }
  | { form: Exclude<PlanKind, RunPlan>; name: string; line: number | null }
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
  /** What its + begins another of: a group's own kind. */
  add?: PlanKind;
}

/** What the last solve said, for the rows' states. */
export interface SolveSummary {
  status: 'solved' | 'failed';
  /** The text has changed since: its states are shown as unsolved. */
  stale: boolean;
  units: { name: string; warnings: string[] }[];
  streams: string[];
  /** Where it failed: a unit, or a key of the file (`spec.stable`), and why, its place left out of `reason`. */
  error: { unit: string; message: string; key?: string; reason?: string } | null;
}

/** A table of the text: its top key, its name below that, its line. */
interface Table {
  top: string;
  name: string;
  detail: string;
  line: number;
  sym: DocumentSymbol;
}

/** The top key of a table header's line: [unit.cooler] is unit. */
function headerKey(l: string): string {
  const m = /^\s*\[\[?\s*("([^"]*)"|'([^']*)'|[A-Za-z0-9_-]+)/.exec(l);
  return m ? (m[2] ?? m[3] ?? m[1] ?? '') : '';
}

/** The top key of the table header at a symbol's first line: [unit.cooler] is unit. */
export function topKey(text: string, line: number): string {
  return headerKey(text.split('\n')[line] ?? '');
}

/**
 * Each outline's tables, kept with the text they were read from: the tree is
 * built again at each change of the diagnostics or a solve, while the outline
 * and its text change only when the text is read again (step 17).
 */
const read = new WeakMap<readonly DocumentSymbol[], { text: string; tables: Table[] }>();

export function tables(text: string, outline: readonly DocumentSymbol[]): Table[] {
  const kept = read.get(outline);
  if (kept?.text === text) return kept.tables;
  const t = readTables(text, outline);
  read.set(outline, { text, tables: t });
  return t;
}

function readTables(text: string, outline: readonly DocumentSymbol[]): Table[] {
  // The text split once: a table a split was quadratic, 6 s a keystroke on
  // 1,050 units (step 17).
  const lines = text.split('\n');
  return outline.flatMap((section) =>
    (section.children ?? []).map((sym) => {
      const line = sym.range.start.line;
      return { top: headerKey(lines[line] ?? ''), name: sym.name, detail: sym.detail ?? '', line, sym };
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

/** The method the file's [solver] asks for, in words. */
export function solverMethod(text: string, outline: readonly DocumentSymbol[]): string {
  const t = tables(text, outline).find((x) => x.top === 'solver');
  const at = t?.sym.children?.find((c) => c.name === 'method')?.range.start.line;
  const name = /=\s*["']([^"']*)["']/.exec(text.split('\n')[at ?? -1] ?? '')?.[1] || defaults.method;
  return methods.find((m) => m.value === name)?.label ?? name;
}

const unitSetLabel: Record<string, string> = { SI: 'SI', engineering: 'SI, °C, bar', field: 'Field' };

export interface TreeInput {
  /** The text the outline was made from (Doc.outlineText). */
  text: string;
  outline: readonly DocumentSymbol[];
  diagnostics: readonly Diagnostic[];
  solve: SolveSummary | null;
  /** The streams by name as the text last loaded, the feeds first (`reflux/model`). */
  streams: readonly string[];
  units: string;
  /** The model's name for the Models row, if known. */
  model: string;
  /** The plots its user has chosen, by name (lib/plots.ts's plotName). */
  plots?: readonly string[];
  /** The specifications, studies and the rest with something the file hasn't yet. */
  waiting: readonly Waiting[];
  /** Why each run through time can't be made yet, by its name: a flow nothing sets, say. */
  unready?: Readonly<Record<string, string>>;
}

/** One still being filled in: new, or the file's own with a change it still needs something for. */
export interface Waiting {
  kind: PlanKind;
  /** Its name in the file; a new one's, as it was begun. */
  name: string;
  isNew: boolean;
  /** As it's named now. */
  title: string;
}

/** The rows a row is under, the outermost first; none for a row not there. */
export function groupsOf(tree: readonly TreeNode[], id: string): string[] {
  for (const n of tree) {
    if (n.children.some((c) => c.id === id)) return [n.id];
    const below = groupsOf(n.children, id);
    if (below.length) return [n.id, ...below];
  }
  return [];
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
    const own = ds.length ? stateOf(ds) : (extra.state ?? 'complete');
    return {
      id: idOf(t),
      label: t.name,
      detail: t.detail,
      count: null,
      state: own,
      // What a unit still needs, in Messages' words.
      why: ds.length
        ? ds.map((d) => (d.data ? toDo(d.data, t.detail, d.message) : d.message)).join('\n')
        : (extra.why ?? ''),
      target: extra.target ?? { line: t.line },
      children: [],
    };
  };
  /** A group's rows: the file's, a ring on one with a change it hasn't, and the ones not in it yet. */
  const plans = (kind: PlanKind | 'fit') => {
    const to = (name: string, line: number | null): Target =>
      runs(kind) ? { run: kind, name, line } : { form: kind, name, line };
    const waits = input.waiting.filter((w) => w.kind === kind);
    const held = (name: string) => waits.some((w) => !w.isNew && w.name === name);
    return {
      filed: of(kind).map((t) =>
        row(t, {
          ...(kind === 'spec' ? specState(t.name) : {}),
          target: to(t.name, t.line),
          ...(kind === 'dynamic' && input.unready?.[t.name]
            ? { state: 'incomplete', why: `Can’t run yet: ${input.unready[t.name]}` }
            : {}),
          ...(held(t.name) ? { state: 'incomplete', why: "A change to it isn't in the file yet" } : {}),
        }),
      ),
      begun: waits
        .filter((w) => w.isNew)
        .map((w): TreeNode => ({
          id: `${kind}.${w.name}`,
          label: w.title,
          detail: '',
          count: null,
          state: 'incomplete',
          why: "It isn't in the file yet: it still needs something",
          target: to(w.name, null),
          children: [],
        })),
    };
  };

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

  const unitState = (name: string | null): { state: State; why: string } => {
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

  /** A specification's, as the last solve left it: met, or not. */
  const specState = (name: string): { state: State; why: string } =>
    solve && !solve.stale && solve.error?.key === `spec.${name}`
      ? { state: 'failed', why: solve.error.reason || solve.error.message }
      : unitState(null);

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
  const its = of('solver').map((t) => row(t))[0];
  const solver = group('basis.solver', 'Solver', [], {
    detail: solverMethod(text, outline),
    count: null,
    state: its?.state ?? 'complete',
    why: its?.why ?? '',
    target: { doc: 'solver' },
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
  // The flowsheet's as it is, solved or not: a product drawn since the last
  // solve is a stream too (the owner's notes of 2026-12-23).
  const known = new Set(live ? solve.streams : []);
  const streams = group(
    'flowsheet.streams',
    'Streams',
    input.streams.map(
      (s) =>
        ({
          id: `stream.${s}`,
          label: s,
          detail: '',
          count: null,
          state: known.has(s) ? 'solved' : 'unsolved',
          why: '',
          target: null,
          children: [],
        }) satisfies TreeNode,
    ),
  );
  const planned = plans('spec');
  const specs = group('flowsheet.specs', 'Specifications', [...planned.filed, ...planned.begun], { add: 'spec' });
  const moved = plans('controller');
  const controllers = group('flowsheet.controllers', planWords.controller.many, [...moved.filed, ...moved.begun], {
    add: 'controller',
  });
  /** The flowsheet's own: one that isn't in the file yet says nothing of it. */
  const inFile = new Map([
    [specs, worst(planned.filed.map((r) => r.state))],
    [controllers, worst(moved.filed.map((r) => r.state))],
  ]);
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
  const rowsOf = (kind: RunPlan | 'fit') => {
    const { filed, begun } = plans(kind);
    return [...filed, ...begun];
  };
  const studies = group('analysis.studies', 'Studies', rowsOf('study'), { add: 'study' });
  const optimisations = group('analysis.optimisations', 'Optimisations', rowsOf('optimize'), { add: 'optimize' });
  const fits = group('analysis.fits', 'Fits', rowsOf('fit'));
  const reconciliations = group('analysis.reconciliations', planWords.reconcile.many, rowsOf('reconcile'), {
    add: 'reconcile',
  });
  const dynamics = group('analysis.dynamics', planWords.dynamic.many, rowsOf('dynamic'), { add: 'dynamic' });
  const plotRows = (input.plots ?? [])
    .flatMap((n) => {
      const r = plotRef(n);
      return r ? [{ n, r }] : [];
    })
    .map(({ n, r }): TreeNode => ({
      id: `plot.${n}`,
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
    state: worst([...rows.map((r) => inFile.get(r) ?? r.state), stateOf(extra)]),
    why: extra.map((d) => d.message).join('\n'),
    target: null,
    children: rows,
  });
  return [
    section('basis', 'Basis', [components, models, reactions, solver, unitsOfMeasure]),
    section('flowsheet', 'Flowsheet', [diagram, feeds, units, streams, specs, controllers], loose),
    section('analysis', 'Analysis', [studies, optimisations, fits, reconciliations, dynamics, plots]),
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
      n.target.line !== null &&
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
