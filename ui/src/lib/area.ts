// The centre's documents (D8 as amended): tabs in groups side by side, a
// document split beside itself or moved to another group, a group closed when
// its last tab goes. Each function returns a new area; none changes its input.

/**
 * A tab's kind. A study, an optimisation, a fit (step 9), a reconciliation
 * and a dynamic run (M13) are a file's runs by name; the steam table is the
 * application's.
 */
export type DocKind =
  | 'start'
  | 'text'
  | 'settings'
  | 'units'
  | 'diagram'
  | 'simulation'
  | 'study'
  | 'optimize'
  | 'fit'
  | 'reconcile'
  | 'dynamic'
  | 'water'
  | 'plot'
  | 'symbols'
  | 'examples';

/** The tabs that are a file's run, by name, and what runs them. */
export type RunDocKind = 'study' | 'optimize' | 'fit' | 'reconcile' | 'dynamic';
const runDocs: readonly DocKind[] = ['study', 'optimize', 'fit', 'reconcile', 'dynamic'];
export const isRun = (k: DocKind | undefined): k is RunDocKind => runDocs.includes(k as DocKind);

/**
 * The Simulation tab's sections (the owner's notes, approved on 2026-12-21):
 * step 8's basis editors and M13's solver, views of a flowsheet's text, and the
 * units of measure, the application's.
 */
export type Section = 'components' | 'models' | 'reactions' | 'solver' | 'units';

/** A tab that stays while its flowsheet is open: no closing it alone. */
export const pinned = (t: Tab): boolean => t.kind === 'simulation';

export interface Tab {
  kind: DocKind;
  /** The document's URI, for a document of a file; null for the start page and settings. */
  uri: string | null;
  /** A run's name in its file, `temperature` for `[study.temperature]`; a plot's, `profile:reactor`. */
  name?: string;
  /** A flowsheet's tab shows its text or its diagram (the owner's note 5): one document, two views. */
  view?: 'text' | 'diagram';
}

export interface Group {
  id: number;
  tabs: Tab[];
  /** The index of its active tab, -1 when it has none. */
  active: number;
}

export interface Area {
  groups: Group[];
  /** The id of the group with the focus. */
  focus: number;
  next: number;
}

/** At most this many groups side by side. */
export const maxGroups = 4;

export const keyOf = (t: Tab): string => `${t.kind}:${t.uri ?? ''}${t.name === undefined ? '' : `#${t.name}`}`;
const same = (a: Tab, b: Tab) => keyOf(a) === keyOf(b);

export function newArea(): Area {
  return { groups: [{ id: 1, tabs: [], active: -1 }], focus: 1, next: 2 };
}

const copy = (a: Area): Area => ({ ...a, groups: a.groups.map((g) => ({ ...g, tabs: [...g.tabs] })) });

function focused(a: Area): Group {
  const g = a.groups.find((x) => x.id === a.focus) ?? a.groups[0];
  if (!g) throw new Error('an area has a group');
  return g;
}

/** The focused group's active tab shown as its text or its diagram, if it's a flowsheet's. */
export function viewed(area: Area, view: 'text' | 'diagram'): Area {
  const a = copy(area);
  const f = focused(a);
  const t = f.tabs[f.active];
  if (t?.kind === 'text') f.tabs[f.active] = { ...t, view };
  return a;
}

/** The focused group's active tab, or null. */
export function activeTab(a: Area): Tab | null {
  const g = focused(a);
  return g.tabs[g.active] ?? null;
}

/**
 * Opens a tab: shown where it's open already (the focused group first),
 * else added after the focused group's active tab, or in a new group to the
 * right when `beside`.
 */
export function open(area: Area, tab: Tab, beside = false): Area {
  const a = copy(area);
  const f = focused(a);
  const here = f.tabs.findIndex((t) => same(t, tab));
  if (here >= 0 && !beside) {
    f.active = here;
    return a;
  }
  if (!beside) {
    for (const g of a.groups) {
      const i = g.tabs.findIndex((t) => same(t, tab));
      if (i >= 0) {
        g.active = i;
        a.focus = g.id;
        return a;
      }
    }
    f.tabs.splice(f.active + 1, 0, tab);
    f.active = f.active + 1;
    return a;
  }
  return besideOf(a, f, tab);
}

function besideOf(a: Area, f: Group, tab: Tab): Area {
  const at = a.groups.indexOf(f);
  let g = a.groups[at + 1];
  if (!g && a.groups.length < maxGroups) {
    g = { id: a.next++, tabs: [], active: -1 };
    a.groups.splice(at + 1, 0, g);
  }
  g ??= f;
  const i = g.tabs.findIndex((t) => same(t, tab));
  if (i >= 0) g.active = i;
  else {
    g.tabs.splice(g.active + 1, 0, tab);
    g.active++;
  }
  a.focus = g.id;
  return a;
}

export function activate(area: Area, group: number, index: number): Area {
  const a = copy(area);
  const g = a.groups.find((x) => x.id === group);
  if (!g || index < 0 || index >= g.tabs.length) return area;
  g.active = index;
  a.focus = g.id;
  return a;
}

/** Closes a group's tab; the next to its right (else left) becomes active. */
export function close(area: Area, group: number, index: number): Area {
  const a = copy(area);
  const g = a.groups.find((x) => x.id === group);
  if (!g || index < 0 || index >= g.tabs.length) return area;
  g.tabs.splice(index, 1);
  if (g.active > index || g.active >= g.tabs.length) g.active--;
  if (g.tabs.length === 0 && a.groups.length > 1) {
    const at = a.groups.indexOf(g);
    a.groups.splice(at, 1);
    // The group on its left, or at 0 the one now first: there were two at least.
    if (a.focus === g.id) a.focus = (a.groups[Math.max(at - 1, 0)] as Group).id;
  }
  return a;
}

/** Closes every tab of a document (moved to a window, or closed). */
export function closeEvery(area: Area, match: (t: Tab) => boolean): Area {
  let a = area;
  for (;;) {
    const g = a.groups.find((x) => x.tabs.some(match));
    if (!g) return a;
    a = close(a, g.id, g.tabs.findIndex(match));
  }
}

/** Shows a group's active tab in the group to its right, a new one if need be. */
export function split(area: Area, group: number): Area {
  const g = area.groups.find((x) => x.id === group);
  const t = g?.tabs[g.active];
  if (!g || !t) return area;
  const a = copy(area);
  return besideOf(a, a.groups.find((x) => x.id === group) as Group, t);
}

/** Moves a tab to another group, at `index` there (its end by default). */
export function move(area: Area, from: number, index: number, to: number, at?: number): Area {
  const src = area.groups.find((x) => x.id === from);
  const t = src?.tabs[index];
  if (!src || !t || !area.groups.some((x) => x.id === to)) return area;
  if (from === to) {
    const a = copy(area);
    const g = a.groups.find((x) => x.id === to) as Group;
    g.tabs.splice(index, 1);
    const k = Math.min(at ?? g.tabs.length, g.tabs.length);
    g.tabs.splice(k, 0, t);
    g.active = k;
    a.focus = to;
    return a;
  }
  let a = close(area, from, index);
  a = copy(a);
  const g = a.groups.find((x) => x.id === to);
  if (!g) return a;
  const there = g.tabs.findIndex((x) => same(x, t));
  if (there >= 0) g.active = there;
  else {
    const k = Math.min(at ?? g.tabs.length, g.tabs.length);
    g.tabs.splice(k, 0, t);
    g.active = k;
  }
  a.focus = to;
  return a;
}

/**
 * A pinned tab first in the first group, unless it's open already; the tab
 * in front and the focus stay as they were.
 */
export function pin(area: Area, tab: Tab): Area {
  if (area.groups.some((g) => g.tabs.some((t) => same(t, tab)))) return area;
  const a = copy(area);
  const g = a.groups[0] as Group;
  // After the pinned tabs already there, so the first flowsheet's stays first.
  const at = g.tabs.findIndex((t) => !pinned(t));
  const k = at < 0 ? g.tabs.length : at;
  g.tabs.splice(k, 0, tab);
  // In an empty group it's in front, so what opens next opens after it.
  if (g.active < 0) g.active = k;
  else if (g.active >= k) g.active++;
  return a;
}

/** A document saved under another name: its tabs follow it. */
export function rename(area: Area, from: string, to: string): Area {
  const a = copy(area);
  for (const g of a.groups) g.tabs = g.tabs.map((t) => (t.uri === from ? { ...t, uri: to } : t));
  return a;
}

/** A file's run renamed in it: its tabs follow it. */
export function renameRun(area: Area, of: Pick<Tab, 'kind' | 'uri' | 'name'>, to: string): Area {
  const a = copy(area);
  const is = (t: Tab) => t.kind === of.kind && t.uri === of.uri && t.name === of.name;
  for (const g of a.groups) g.tabs = g.tabs.map((t) => (is(t) ? { ...t, name: to } : t));
  return a;
}

/** Every document's URI shown in a tab, each once. */
export function uris(area: Area): string[] {
  const out: string[] = [];
  for (const g of area.groups) for (const t of g.tabs) if (t.uri && !out.includes(t.uri)) out.push(t.uri);
  return out;
}
