// What the application keeps between sessions: the theme, the interface's
// zoom, the unit set, the figures shown, Auto-solve, the panes' sizes, the stream table's groups
// and the recent files, each
// with when it was last opened. Stored as
// JSON under one key, so every window of the application shares it.

import type { UnitSet } from './service';
import { finite } from './format';
import { lastResultOf, type LastResult } from './recent';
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
 * The themes, chosen in Settings: each but the system's is a block of
 * tokens.css ([data-theme=…]) on a light or a dark ground, which the title
 * bar, the logo and the editor go by. A new one is an entry here and its
 * colours there.
 */
export const themes = [
  { id: 'system', label: 'Same as the system', ground: null },
  { id: 'light', label: 'Light', ground: 'light' },
  { id: 'dark', label: 'Dark', ground: 'dark' },
  { id: 'contrast-light', label: 'High contrast light', ground: 'light' },
  { id: 'contrast-dark', label: 'High contrast dark', ground: 'dark' },
  { id: 'catppuccin-mocha', label: 'Catppuccin Mocha', ground: 'dark' },
  { id: 'gruvbox-dark', label: 'Gruvbox Dark', ground: 'dark' },
] as const;
export type Theme = (typeof themes)[number]['id'];
/** A theme with colours of its own: every one but the system's. */
export type OwnTheme = Exclude<Theme, 'system'>;
export type Ground = 'light' | 'dark';

/** What the system asks for: its dark mode, and a contrast theme of its own (Windows' forced colours). */
export interface SystemLook {
  dark: boolean;
  contrast: boolean;
}

/**
 * The theme drawn. The system's is Light or Dark, as it is. Under a contrast
 * theme of Windows', which colours the page itself but not what's drawn in
 * it, the high contrast one of the same ground, whatever is chosen.
 */
export function themeDrawn(theme: Theme, system: SystemLook): OwnTheme {
  if (system.contrast) return system.dark ? 'contrast-dark' : 'contrast-light';
  if (theme === 'system') return system.dark ? 'dark' : 'light';
  return theme;
}

export const groundOf = (theme: string | undefined): Ground => themes.find((t) => t.id === theme)?.ground ?? 'light';

/** What an exported plot is drawn in: Light, for white paper, or the theme shown. */
export const plotThemes = [
  { id: 'light', label: 'Light' },
  { id: 'shown', label: 'The theme shown' },
] as const;
export type PlotTheme = (typeof plotThemes)[number]['id'];

/** The interface's sizes, Ctrl + and Ctrl −'s steps, as a browser's: 1 is its own size. */
export const zoomLevels = [0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2] as const;

/** The next size up (dir 1) or down (−1) from a size, the last there is at the end. */
export function zoomStep(zoom: number, dir: 1 | -1): number {
  const next = dir === 1 ? zoomLevels.find((z) => z > zoom) : zoomLevels.findLast((z) => z < zoom);
  return next ?? zoom;
}

export interface Settings {
  theme: Theme;
  plotTheme: PlotTheme;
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
  /** Each recent file's last result, for its drawing on the start page. */
  results: Record<string, LastResult>;
}

export const storageKey = 'reflux.settings';
export const maxRecent = 10;
export const figuresRange = [3, 8] as const;

/** The design system's sizes at first (tokens.css). */
export const defaults: Settings = {
  theme: 'light',
  plotTheme: 'light',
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
  results: {},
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
    plotTheme: plotThemes.find((t) => t.id === o.plotTheme)?.id ?? defaults.plotTheme,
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
    results: keptFor(
      recent,
      Object.fromEntries(
        Object.entries((o.results ?? {}) as Record<string, unknown>).flatMap(([path, r]) => {
          const kept = lastResultOf(r);
          return kept ? [[path, kept]] : [];
        }),
      ),
    ),
  };
}

/** What's kept for each file, for the recent ones that have any: no empty list. */
export function keptFor<T extends object>(
  recent: readonly string[],
  of: Readonly<Record<string, T>>,
): Record<string, T> {
  return Object.fromEntries(
    recent.flatMap((r) => {
      const kept = of[r];
      return kept && !(Array.isArray(kept) && !kept.length) ? [[r, kept]] : [];
    }),
  );
}

/** What's kept of the recent files: their list, times, plots and last results. */
type Recent = Pick<Settings, 'recent' | 'opened' | 'plots' | 'results'>;

/**
 * A recent file found again somewhere else: what was kept for it goes with
 * it, in its place in the list. Found at a file the list has already, that
 * one's own stay.
 */
export function movedRecent(s: Recent, from: string, to: string, windows: boolean): Recent {
  if (from === to) return s;
  const recent = s.recent.filter((p) => p === from || !samePath(p, to, windows)).map((p) => (p === from ? to : p));
  const carried = <T>(of: Readonly<Record<string, T>>): Record<string, T> =>
    Object.fromEntries(Object.entries(of).flatMap(([p, v]) => (p !== from ? [[p, v]] : to in of ? [] : [[to, v]])));
  return {
    recent,
    opened: carried(s.opened),
    plots: keptFor(recent, carried(s.plots)),
    results: keptFor(recent, carried(s.results)),
  };
}

/** A file taken off the recent list, with what was kept for it. The file itself isn't touched. */
export function withoutRecent(s: Recent, path: string): Recent {
  const recent = s.recent.filter((p) => p !== path);
  const opened = Object.fromEntries(Object.entries(s.opened).filter(([p]) => p !== path));
  return { recent, opened, plots: keptFor(recent, s.plots), results: keptFor(recent, s.results) };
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
