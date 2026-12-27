import { describe, expect, it } from 'vitest';
import {
  addRecent,
  defaults,
  groundOf,
  keptFor,
  maxRecent,
  movedRecent,
  openedAt,
  parse,
  plotThemes,
  samePath,
  storageKey,
  themeDrawn,
  themes,
  withoutRecent,
  zoomLevels,
  zoomStep,
} from '../src/lib/settings';

describe('settings', () => {
  it('are the defaults for nothing, or for what is not JSON', () => {
    expect(parse(null)).toEqual(defaults);
    expect(parse('{')).toEqual(defaults);
    expect(parse('[1]')).toEqual(defaults);
    expect(parse('7')).toEqual(defaults);
  });
  it('take each one that is right and default each one that is wrong', () => {
    const s = parse(
      JSON.stringify({
        theme: 'dark',
        units: 'field',
        figures: 6,
        autoSolve: false,
        panes: { tree: 300 },
        recent: ['a', 3, 'b'],
      }),
    );
    expect(s).toEqual({
      ...defaults,
      theme: 'dark',
      units: 'field',
      figures: 6,
      autoSolve: false,
      panes: { ...defaults.panes, tree: 300 },
      recent: ['a', 'b'],
    });
    const w = parse(
      JSON.stringify({ theme: 'blue', units: 'imperial', figures: 'many', autoSolve: 1, panes: 5, recent: 'x' }),
    );
    expect(w).toEqual(defaults);
  });
  it('keep figures and panes in their ranges, as whole numbers', () => {
    expect(parse('{"figures": 1}').figures).toBe(3);
    expect(parse('{"figures": 20}').figures).toBe(8);
    expect(parse('{"figures": 5.6}').figures).toBe(6);
    expect(parse('{"panes": {"tree": 5, "inspector": 9000, "results": 300.4}}').panes).toEqual({
      tree: 120,
      inspector: 800,
      results: 300,
      resultsVisible: true,
      paletteNames: true,
    });
  });
  it("keep the palette's names or symbols, named unless it was put to symbols", () => {
    expect(parse('{"panes": {"paletteNames": false}}').panes.paletteNames).toBe(false);
    expect(parse('{"panes": {"paletteNames": 0}}').panes.paletteNames).toBe(true);
  });
  it('keep each recent file’s plots, and nothing but names', () => {
    const plots = { a: ['envelope:feed', 3, 'study:s'], b: [], c: 'x', gone: ['envelope:x'] };
    expect(parse(JSON.stringify({ recent: ['a', 'b', 'c'], plots })).plots).toStrictEqual({
      a: ['envelope:feed', 'study:s'],
    });
    for (const no of [null, 'x', 3])
      expect(parse(JSON.stringify({ recent: ['a'], plots: no })).plots).toStrictEqual({});
    expect(keptFor(['a', 'b', 'd'], { a: ['1'], b: [], c: ['2'] })).toStrictEqual({ a: ['1'] });
  });
  it('keep bottom pane visibility on save and default old settings to visible', () => {
    expect(parse('{"panes": {"resultsVisible": false}}').panes.resultsVisible).toBe(false);
    expect(parse('{"panes": {"results": 300}}').panes.resultsVisible).toBe(true);
    expect(parse('{"panes": {"resultsVisible": "no"}}').panes.resultsVisible).toBe(true);
  });
  it(`keep at most ${maxRecent} recent files`, () => {
    expect(parse(JSON.stringify({ recent: [...Array(20).keys()].map(String) })).recent.length).toBe(maxRecent);
  });
});

describe('recent files', () => {
  it('put the latest first, once, and keep at most the limit', () => {
    let r: string[] = [];
    for (const p of ['a', 'b', 'c', 'b']) r = addRecent(r, p, false);
    expect(r).toEqual(['b', 'c', 'a']);
    for (let i = 0; i < 20; i++) r = addRecent(r, `f${i}`, false);
    expect(r.length).toBe(maxRecent);
    expect(r[0]).toBe('f19');
  });
  it('know one file by two names on Windows, case and slashes aside', () => {
    expect(addRecent(['C:\\X\\a.toml'], 'c:/x/A.toml', true)).toEqual(['c:/x/A.toml']);
    expect(addRecent(['/x/a.toml'], '/x/A.toml', false)).toEqual(['/x/A.toml', '/x/a.toml']);
    expect(samePath('C:\\a', 'c:/A', true)).toBe(true);
    expect(samePath('C:\\a', 'c:/A', false)).toBe(false);
  });
  it("are kept under their key, the defaults the design's", () => {
    expect(storageKey).toBe('reflux.settings');
    expect(parse(null)).toEqual({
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
    });
  });
  it("keep the stream table's groups, each once, and nothing but names", () => {
    expect(parse(JSON.stringify({ streamGroups: ['streams', 'vapour', 3, 'vapour'] })).streamGroups).toStrictEqual([
      'streams',
      'vapour',
    ]);
    expect(parse(JSON.stringify({ streamGroups: [] })).streamGroups).toStrictEqual([]);
    expect(parse(JSON.stringify({ streamGroups: 'vapour' })).streamGroups).toStrictEqual(['streams']);
  });
  it('keep each unit set, and take a number only as a number', () => {
    for (const units of ['SI', 'engineering', 'field']) expect(parse(JSON.stringify({ units })).units).toBe(units);
    // A set of the user's is kept with its units, and chosen by its name.
    const mine = {
      name: 'Rankine',
      units: {
        temperature: 'R',
        pressure: 'psi',
        molar_flow: 'lbmol/h',
        mass_flow: 'lb/h',
        volume_flow: 'gal/min',
        power: 'Btu/h',
        molar_enthalpy: 'Btu/lbmol',
        specific_enthalpy: 'Btu/lb',
        fraction: '%',
      },
    };
    const s = parse(JSON.stringify({ units: 'Rankine', unitSets: [mine] }));
    expect(s.unitSets).toEqual([mine]);
    expect(s.units).toBe('Rankine');
    // A set's name gone with it: SI.
    expect(parse(JSON.stringify({ units: 'Rankine', unitSets: [] })).units).toBe('SI');
    expect(parse('{"figures": "7"}').figures).toBe(5);
    expect(parse('{"figures": 7}').figures).toBe(7);
    expect(parse('{"figures": 1e999}').figures, 'JSON reads 1e999 as infinity').toBe(5);
  });
  it('are the defaults when what is stored is null, a number or a list', () => {
    for (const raw of ['null', '5', '["dark"]', '"dark"']) expect(parse(raw), raw).toEqual(defaults);
  });
});

describe("the interface's zoom", () => {
  it('steps through the levels and stops at each end', () => {
    const up: number[] = [];
    for (let z = 0.67; up.length < 12; z = zoomStep(z, 1)) up.push(z);
    expect(up).toEqual([...zoomLevels, 2, 2]);
    const down: number[] = [];
    for (let z = 2; down.length < 12; z = zoomStep(z, -1)) down.push(z);
    expect(down).toEqual([...zoomLevels.toReversed(), 0.67, 0.67]);
    // It reaches twice its size (WCAG 1.4.4).
    expect(zoomLevels.at(-1)).toBe(2);
  });
  it('is one of the levels, else its own size', () => {
    for (const z of zoomLevels) expect(parse(JSON.stringify({ zoom: z })).zoom).toBe(z);
    for (const z of ['1.25', '1.3', '0', '-1', '50', 'null', '"1.5"', 'true'])
      expect(parse(`{"zoom": ${z}}`).zoom, z).toBe(z === '1.25' ? 1.25 : 1);
  });
});

describe("recent files' times", () => {
  it('keep a time for each recent file alone, a number at or after 1970', () => {
    const s = parse(JSON.stringify({ recent: ['a', 'b', 'c', 'd'], opened: { a: 5, b: 'x', c: -1, e: 7, d: 0 } }));
    expect(s.opened).toEqual({ a: 5, d: 0 });
    expect(parse(JSON.stringify({ recent: ['a'], opened: [1] })).opened).toEqual({});
    expect(parse(JSON.stringify({ recent: ['a'], opened: null })).opened).toEqual({});
  });
  it("set the file opened's now, dropping files no longer recent", () => {
    expect(openedAt({ a: 1, b: 2, gone: 3 }, ['b', 'a', 'c'], 'b', 10)).toStrictEqual({ a: 1, b: 10 });
    expect(openedAt({}, ['c'], 'c', 10)).toEqual({ c: 10 });
    expect(openedAt({ a: 1 }, [], 'a', 10)).toEqual({});
  });
});

describe("the diagram's settings", () => {
  it('show the grid and snap by default, and keep what was chosen', () => {
    expect([defaults.grid, defaults.snap]).toEqual([true, true]);
    expect(parse(JSON.stringify({ grid: false, snap: false }))).toMatchObject({ grid: false, snap: false });
    expect(parse(JSON.stringify({ grid: 'no', snap: 0 }))).toMatchObject({ grid: true, snap: true });
  });
});

describe('the themes', () => {
  it('are the seven approved, in Settings’ order, each on its ground', () => {
    expect(themes.map((t) => [t.id, t.label, t.ground])).toEqual([
      ['system', 'Same as the system', null],
      ['light', 'Light', 'light'],
      ['dark', 'Dark', 'dark'],
      ['contrast-light', 'High contrast light', 'light'],
      ['contrast-dark', 'High contrast dark', 'dark'],
      ['catppuccin-mocha', 'Catppuccin Mocha', 'dark'],
      ['gruvbox-dark', 'Gruvbox Dark', 'dark'],
    ]);
  });
  it('are kept by name, and Light for a name not known', () => {
    for (const t of themes) expect(parse(JSON.stringify({ theme: t.id })).theme).toBe(t.id);
    expect(parse('{"theme": "solarized"}').theme).toBe('light');
  });
  it("follow the system where that's chosen, and only there", () => {
    const usual = { dark: false, contrast: false };
    const dark = { dark: true, contrast: false };
    expect(themeDrawn('system', usual)).toBe('light');
    expect(themeDrawn('system', dark)).toBe('dark');
    for (const t of themes)
      if (t.id !== 'system') for (const s of [usual, dark]) expect(themeDrawn(t.id, s), t.id).toBe(t.id);
  });
  it("are high contrast under a contrast theme of the system's, whatever is chosen", () => {
    for (const t of themes) {
      expect(themeDrawn(t.id, { dark: false, contrast: true }), t.id).toBe('contrast-light');
      expect(themeDrawn(t.id, { dark: true, contrast: true }), t.id).toBe('contrast-dark');
    }
  });
  it('say their ground, light for one not known', () => {
    for (const t of themes) expect(groundOf(t.id)).toBe(t.ground ?? 'light');
    expect(groundOf('gruvbox-dark')).toBe('dark');
    expect(groundOf(undefined)).toBe('light');
  });
  it('for an exported plot are Light, or the one shown when asked', () => {
    expect(plotThemes.map((t) => [t.id, t.label])).toEqual([
      ['light', 'Light'],
      ['shown', 'The theme shown'],
    ]);
    expect(parse('{"plotTheme": "shown"}').plotTheme).toBe('shown');
    expect(parse('{"plotTheme": "dark"}').plotTheme).toBe('light');
  });
});

describe("recent files' last results", () => {
  const solved = { text: '3.a', state: 'solved' as const, phases: { feed: 'vapour' as const } };
  it('are kept for the recent files alone, and only as one is', () => {
    const s = parse(
      JSON.stringify({ recent: ['a', 'b', 'c'], results: { a: solved, b: { state: 'solved' }, c: 7, gone: solved } }),
    );
    expect(s.results).toStrictEqual({ a: solved });
    for (const results of [null, 3, 'x', [solved]]) expect(parse(JSON.stringify({ results })).results).toEqual({});
  });
});

describe('a recent file', () => {
  const plot = 'profile of reactor1';
  const of = (state: 'solved' | 'failed') => ({ text: '1.a', state, phases: {} });
  const s = {
    recent: ['C:\\a.toml', 'C:\\b.toml', 'C:\\c.toml'],
    opened: { 'C:\\a.toml': 1, 'C:\\b.toml': 2, 'C:\\c.toml': 3 },
    plots: { 'C:\\b.toml': [plot] },
    results: { 'C:\\b.toml': of('solved'), 'C:\\c.toml': of('failed') },
  };
  it('found somewhere else keeps its place and what was kept for it', () => {
    expect(movedRecent(s, 'C:\\b.toml', 'D:\\new\\b.toml', true)).toStrictEqual({
      recent: ['C:\\a.toml', 'D:\\new\\b.toml', 'C:\\c.toml'],
      opened: { 'C:\\a.toml': 1, 'D:\\new\\b.toml': 2, 'C:\\c.toml': 3 },
      plots: { 'D:\\new\\b.toml': [plot] },
      results: { 'D:\\new\\b.toml': of('solved'), 'C:\\c.toml': of('failed') },
    });
  });
  it("found at one the list has takes its place, that one's own things kept", () => {
    expect(movedRecent(s, 'C:\\b.toml', 'C:\\c.toml', true)).toStrictEqual({
      recent: ['C:\\a.toml', 'C:\\c.toml'],
      opened: { 'C:\\a.toml': 1, 'C:\\c.toml': 3 },
      plots: { 'C:\\c.toml': [plot] },
      results: { 'C:\\c.toml': of('failed') },
    });
    // The same file by another case, on Windows.
    expect(movedRecent(s, 'C:\\b.toml', 'c:/C.toml', true).recent).toEqual(['C:\\a.toml', 'c:/C.toml']);
    expect(movedRecent(s, 'C:\\b.toml', 'c:/C.toml', false).recent).toEqual(['C:\\a.toml', 'c:/C.toml', 'C:\\c.toml']);
  });
  it('found where it was changes nothing', () => {
    expect(movedRecent(s, 'C:\\b.toml', 'C:\\b.toml', true)).toStrictEqual(s);
    // The same file, its name written another way: still in the list.
    expect(movedRecent(s, 'C:\\b.toml', 'C:\\B.toml', true).recent).toEqual(['C:\\a.toml', 'C:\\B.toml', 'C:\\c.toml']);
  });
  it('taken off the list takes what was kept for it', () => {
    expect(withoutRecent(s, 'C:\\b.toml')).toStrictEqual({
      recent: ['C:\\a.toml', 'C:\\c.toml'],
      opened: { 'C:\\a.toml': 1, 'C:\\c.toml': 3 },
      plots: {},
      results: { 'C:\\c.toml': of('failed') },
    });
    expect(withoutRecent(s, 'C:\\nowhere.toml')).toStrictEqual(s);
  });
});
