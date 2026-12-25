// What the application keeps between sessions: the theme, the interface's
// zoom, the unit set, the figures shown, Auto-solve, the panes' sizes, the stream table's groups
// and the recent files, each
// with when it was last opened. Stored as
// JSON under one key, so every window of the application shares it.

import type { UnitSet } from './service';
import { finite } from './format';
import { allSets, parseOwnSets, type OwnSet } from './units';

export interface Panes {
  tree: number;
  inspector: number;
  results: number;
  resultsVisible: boolean;
  /** The diagram's palette by name, or its symbols alone. */
  paletteNames: boolean;
}

/**
 * The themes, chosen in Settings: each is a block of tokens.css
 * (:root[data-theme=…]), and the editor's colours follow it (editor/host.ts),
 * so a new one, high contrast say, is an entry here, its tokens and its
 * editor theme.
 */
export const themes = [
  { id: 'light', label: 'Light' },
  { id: 'dark', label: 'Dark' },
] as const;
export type Theme = (typeof themes)[number]['id'];

/** The interface's sizes, Ctrl + and Ctrl −'s steps, as a browser's: 1 is its own size. */
export const zoomLevels = [0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2] as const;

/** The next size up (dir 1) or down (−1) from a size, the last there is at the end. */
export function zoomStep(zoom: number, dir: 1 | -1): number {
  const next = dir === 1 ? zoomLevels.find((z) => z > zoom) : zoomLevels.findLast((z) => z < zoom);
  return next ?? zoom;
}

export interface Settings {
  theme: Theme;
  /** The whole interface's size, one of zoomLevels. */
  zoom: number;
  units: UnitSet;
  /** The user's own unit sets (lib/units.ts). */
  unitSets: OwnSet[];
  figures: number;
  autoSolve: boolean;
  /** The diagram's grid shown, and blocks pulled into line as they're dragged (guides). */
  grid: boolean;
  snap: boolean;
  /** The stream table's groups shown (lib/runs.ts's streamGroups), the state first. */
  streamGroups: string[];
  panes: Panes;
  recent: string[];
  /** When each recent file was last opened or saved, in ms since 1970. */
  opened: Record<string, number>;
  /** Each recent file's plots by name, the ones its user chose. */
  plots: Record<string, string[]>;
}

export const storageKey = 'reflux.settings';
export const maxRecent = 10;
export const figuresRange = [3, 8] as const;

/** The design system's sizes at first (tokens.css). */
export const defaults: Settings = {
  theme: 'light',
  zoom: 1,
  units: 'SI',
  unitSets: [],
  figures: 5,
  autoSolve: true,
  grid: true,
  snap: true,
  streamGroups: ['streams'],
  panes: { tree: 232, inspector: 288, results: 280, resultsVisible: true, paletteNames: true },
  recent: [],
  opened: {},
  plots: {},
};

const num = (x: unknown, lo: number, hi: number, d: number): number =>
  finite(x) ? Math.min(Math.max(Math.round(x), lo), hi) : d;

/** The settings in `raw`, each one that's missing or wrong its default. */
export function parse(raw: string | null): Settings {
  let o: Record<string, unknown> = {};
  try {
    const v: unknown = raw ? JSON.parse(raw) : {};
    // A list's settings are none, as {}'s are.
    if (v && typeof v === 'object') o = v as Record<string, unknown>;
  } catch {
    // Kept as the defaults.
  }
  const unitSets = parseOwnSets(o.unitSets);
  const p = (o.panes && typeof o.panes === 'object' ? o.panes : {}) as Record<string, unknown>;
  const recent = Array.isArray(o.recent)
    ? o.recent.filter((x): x is string => typeof x === 'string').slice(0, maxRecent)
    : [];
  const opened = (o.opened && typeof o.opened === 'object' ? o.opened : {}) as Record<string, unknown>;
  return {
    theme: themes.find((t) => t.id === o.theme)?.id ?? defaults.theme,
    zoom: zoomLevels.find((z) => z === o.zoom) ?? defaults.zoom,
    units: allSets(unitSets).some((s) => s.name === o.units) ? (o.units as UnitSet) : defaults.units,
    unitSets,
    figures: num(o.figures, figuresRange[0], figuresRange[1], defaults.figures),
    autoSolve: typeof o.autoSolve === 'boolean' ? o.autoSolve : defaults.autoSolve,
    grid: typeof o.grid === 'boolean' ? o.grid : defaults.grid,
    snap: typeof o.snap === 'boolean' ? o.snap : defaults.snap,
    streamGroups: Array.isArray(o.streamGroups)
      ? [...new Set(o.streamGroups.filter((x): x is string => typeof x === 'string'))]
      : [...defaults.streamGroups],
    panes: {
      tree: num(p.tree, 120, 800, defaults.panes.tree),
      inspector: num(p.inspector, 120, 800, defaults.panes.inspector),
      results: num(p.results, 80, 1200, defaults.panes.results),
      resultsVisible: typeof p.resultsVisible === 'boolean' ? p.resultsVisible : defaults.panes.resultsVisible,
      paletteNames: typeof p.paletteNames === 'boolean' ? p.paletteNames : defaults.panes.paletteNames,
    },
    recent,
    opened: Object.fromEntries(
      recent.flatMap((r) => {
        const at = opened[r];
        return finite(at) && at >= 0 ? [[r, at]] : [];
      }),
    ),
    plots: keptFor(
      recent,
      Object.fromEntries(
        Object.entries((o.plots ?? {}) as Record<string, unknown>).flatMap(([path, names]) =>
          Array.isArray(names) ? [[path, names.filter((n): n is string => typeof n === 'string')]] : [],
        ),
      ),
    ),
  };
}

/** What's kept for each file, for the recent ones that have any. */
export function keptFor(recent: readonly string[], of: Readonly<Record<string, string[]>>): Record<string, string[]> {
  return Object.fromEntries(recent.flatMap((r) => (of[r]?.length ? [[r, of[r]]] : [])));
}

/** Two paths name one file: on Windows, case and slashes aside. */
export function samePath(a: string, b: string, windows: boolean): boolean {
  const n = (s: string) => (windows ? s.replace(/\//g, '\\').toLowerCase() : s);
  return n(a) === n(b);
}

/** The times kept for the files still recent, and `path`'s now. */
export function openedAt(
  opened: Readonly<Record<string, number>>,
  recent: readonly string[],
  path: string,
  now: number,
): Record<string, number> {
  const out: Record<string, number> = {};
  for (const r of recent) {
    const at = r === path ? now : opened[r];
    if (at !== undefined) out[r] = at;
  }
  return out;
}

/** A file opened or saved goes to the top of the recent list, once. */
export function addRecent(list: readonly string[], path: string, windows: boolean): string[] {
  return [path, ...list.filter((p) => !samePath(p, path, windows))].slice(0, maxRecent);
}
