import { describe, expect, it } from 'vitest';
import { must } from './must';
import { drawingOf, type LoadedSheet, type SheetPort } from '../src/lib/diagram';
import { builtIn } from '../src/lib/units';
import {
  blankFeed,
  byFlows,
  feedChanges,
  feedEntry,
  feedEnd,
  feedKeyPlace,
  feedOps,
  feedProblems,
  feedTyped,
  feedValues,
  fractionSum,
  hasProblems,
  isNumber,
  keysOfState,
  nextFeedName,
  openInlet,
  type FeedEntry,
} from '../src/lib/feed';

// A feed from the palette (after M14 step 18): the form's entry checked as
// the file will read it, written as [feed.NAME] with its tag's end, and an
// inlet it was dropped on joined to it.

const port = (name: string, dir: 'in' | 'out', stream: string, key = name, index: number | null = null): SheetPort => ({
  name,
  dir,
  stream,
  key,
  index,
});

/** A heater with its ports open, placed; a mixer taking feed a and an open second inlet. */
const sheet: LoadedSheet = {
  units: [
    { name: 'h', type: 'heater', ports: [port('in', 'in', ''), port('out', 'out', '')] },
    {
      name: 'm',
      type: 'mixer',
      ports: [port('in1', 'in', 'a', 'in', 0), port('in2', 'in', '', 'in', 1), port('out', 'out', 'm_out')],
    },
  ],
  feeds: ['a', 'spare'],
  products: ['m_out'],
  layout: {
    units: [
      { name: 'h', at: [10, 4], flip: 'none' },
      { name: 'm', at: [10, 12], flip: 'none' },
    ],
    streams: [
      { name: 'a', bends: [], at: [6, 13] },
      { name: 'spare', bends: [], at: [2, 20] },
      { name: 'm_out', bends: [], at: [18, 13] },
    ],
  },
  stale: false,
};

const names = ['methane', 'ethane'];
const entry = (over: Partial<FeedEntry> = {}): FeedEntry => ({
  name: 'feed1',
  state: 'TP',
  T: '300',
  Tunit: 'K',
  P: '2',
  Punit: 'bar',
  H: '',
  Hunit: 'J/mol',
  V: '',
  flow: '10',
  flowUnit: 'mol/s',
  basis: 'mole_fractions',
  fractions: { methane: '0.9', ethane: '0.1' },
  ...over,
});

describe('a feed from the palette', () => {
  it('reads a number as the file does', () => {
    for (const ok of ['1', '-1', '+2.5', '.5', '.55', '5.', '12.5', '1e5', '1e10', '1E-3', ' 300 ', '0'])
      expect(isNumber(ok), ok).toBe(true);
    for (const no of ['', ' ', '1,5', '1e', 'e5', '1.2.3', 'nan', 'inf', '0x10', '1 K', '--1'])
      expect(isNumber(no), no).toBe(false);
  });

  it('takes an entry that reads, and writes it as the file holds it', () => {
    const e = entry();
    expect(feedProblems(e, names, sheet)).toEqual({});
    expect(hasProblems(feedProblems(e, names, sheet))).toBe(false);
    expect(hasProblems(feedProblems(entry({ T: '' }), names, sheet))).toBe(true);
    // One compound the whole feed (a fraction of 1 is in range), another's
    // field left blank with spaces: none of it.
    expect(feedProblems(entry({ fractions: { methane: '1', ethane: '  ' } }), names, sheet)).toEqual({});
    expect(feedValues(e, names)).toEqual({
      T: '300 K',
      P: '2 bar',
      flow: '10 mol/s',
      mole_fractions: { methane: 0.9, ethane: 0.1 },
    });
    // What was typed, trimmed, in the unit chosen; mass fractions by their key;
    // a compound left empty is none of it.
    expect(
      feedValues(
        entry({
          T: ' 25 ',
          Tunit: 'degC',
          P: ' 2 ',
          flow: ' 10 ',
          flowUnit: 'kg/h',
          basis: 'mass_fractions',
          fractions: { methane: ' ', ethane: ' 1 ' },
        }),
        names,
      ),
    ).toEqual({ T: '25 degC', P: '2 bar', flow: '10 kg/h', mass_fractions: { ethane: 1 } });
  });

  it('writes only the compounds given, an unnamed one none of the feed', () => {
    expect(feedValues(entry({ fractions: { methane: '1' } }), names)).toEqual({
      T: '300 K',
      P: '2 bar',
      flow: '10 mol/s',
      mole_fractions: { methane: 1 },
    });
  });

  it('says what an entry lacks, field by field', () => {
    expect(feedProblems(entry({ name: ' ' }), names, sheet).name).toBe('A feed needs a name.');
    // A unit's name and every stream's are taken: a feed is a stream.
    for (const taken of ['h', 'm', 'a', 'spare', 'm_out'])
      expect(feedProblems(entry({ name: taken }), names, sheet).name).toBe(
        `${taken} is taken: a unit or a stream has it.`,
      );
    expect(feedProblems(entry({ T: '' }), names, sheet)).toEqual({ T: 'Needed.' });
    expect(feedProblems(entry({ P: 'two' }), names, sheet)).toEqual({ P: 'Not a number.' });
    expect(feedProblems(entry({ flow: ' ' }), names, sheet)).toEqual({ flow: 'Needed.' });
    expect(feedProblems(entry({ fractions: {} }), names, sheet)).toEqual({
      fractions: 'Give at least one compound its fraction.',
    });
    expect(feedProblems(entry({ fractions: { methane: '0.9', ethane: 'x' } }), names, sheet)).toEqual({
      each: { ethane: 'Not a number.' },
    });
    expect(feedProblems(entry({ fractions: { methane: '1.5', ethane: '-0.5' } }), names, sheet)).toEqual({
      each: { methane: 'From 0 to 1.', ethane: 'From 0 to 1.' },
    });
    expect(feedProblems(entry({ fractions: { methane: '0.9', ethane: '0.2' } }), names, sheet)).toEqual({
      fractions: 'They sum to 1.1, not 1.',
    });
  });

  it('is given by any two of T, P, H and the vapour fraction that the file takes', () => {
    expect((['TP', 'PH', 'TV', 'PV'] as const).map((s) => keysOfState(s))).toEqual([
      ['T', 'P'],
      ['P', 'H'],
      ['T', 'V'],
      ['P', 'V'],
    ]);
    const all = { T: '300', P: '2', H: ' -5 ', Hunit: 'kJ/mol', V: ' 0.5 ' };
    expect(feedValues(entry({ ...all, state: 'PH' }), names)).toEqual({
      P: '2 bar',
      H: '-5 kJ/mol',
      flow: '10 mol/s',
      mole_fractions: { methane: 0.9, ethane: 0.1 },
    });
    expect(feedValues(entry({ ...all, state: 'TV' }), names)).toMatchObject({ T: '300 K', vapour_fraction: 0.5 });
    expect(feedValues(entry({ ...all, state: 'TV' }), names)).not.toHaveProperty('P');
    expect(feedValues(entry({ ...all, state: 'PV' }), names)).toMatchObject({ P: '2 bar', vapour_fraction: 0.5 });
    // Only what it's given by is asked for.
    expect(feedProblems(entry({ state: 'PH', T: 'x' }), names, sheet)).toEqual({ H: 'Needed.' });
    expect(feedProblems(entry({ state: 'PV', V: 'x' }), names, sheet)).toEqual({ V: 'Not a number.' });
  });

  it('is of fractions or of each component’s flow, with no total of its own', () => {
    expect((['mole_fractions', 'mass_fractions', 'molar_flows', 'mass_flows'] as const).map(byFlows)).toEqual([
      false,
      false,
      true,
      true,
    ]);
    const flows = entry({
      basis: 'mass_flows',
      flowUnit: 'kg/h',
      flow: '',
      fractions: { methane: '9', ethane: '1 kg/s' },
    });
    expect(feedProblems(flows, names, sheet)).toEqual({});
    expect(feedValues(flows, names)).toEqual({
      T: '300 K',
      P: '2 bar',
      mass_flows: { methane: '9 kg/h', ethane: '1 kg/s' },
    });
    const bad = { ...flows, fractions: { methane: '-1', ethane: 'x' } };
    expect(feedProblems(bad, names, sheet)).toEqual({ each: { methane: 'Not below 0.', ethane: 'Not a number.' } });
    expect(feedProblems({ ...flows, fractions: {} }, names, sheet)).toEqual({
      fractions: 'Give at least one compound its flow.',
    });
  });

  it('of the file is read as its form holds it, and only what changed is written', () => {
    const si = must(builtIn[0]).units;
    const table = {
      T: '25 degC',
      P: '2 bar',
      flow: '10 mol/s',
      mole_fractions: { methane: 0.9, ethane: 0.1 },
    };
    const e = feedEntry('a', table, si);
    expect(e).toEqual({
      ...blankFeed('a', si),
      T: '25',
      Tunit: 'degC',
      P: '2',
      Punit: 'bar',
      flow: '10',
      flowUnit: 'mol/s',
      fractions: { methane: '0.9', ethane: '0.1' },
    });
    expect(feedChanges('a', table, e, names)).toEqual([]);
    expect(feedChanges('a', table, { ...e, T: '30', name: ' b ' }, names)).toEqual([
      { op: 'set', key: ['feed', 'a', 'T'], value: '30 degC' },
      { op: 'rename', kind: 'stream', from: 'a', to: 'b' },
    ]);
    // Given another way: what it's no longer given by goes, in the one edit.
    expect(feedChanges('a', table, { ...e, state: 'PV', V: '0.5' }, names)).toEqual([
      { op: 'set', key: ['feed', 'a', 'T'], value: null },
      { op: 'set', key: ['feed', 'a', 'vapour_fraction'], value: 0.5 },
    ]);
    const flows = { P: '2 bar', H: '-5 kJ/mol', molar_flows: { methane: '9 mol/h', ethane: '1 mol/s' } };
    const f = feedEntry('a', flows, si);
    expect(f).toMatchObject({
      state: 'PH',
      H: '-5',
      Hunit: 'kJ/mol',
      basis: 'molar_flows',
      flowUnit: 'mol/h',
      fractions: { methane: '9', ethane: '1 mol/s' },
    });
    expect(feedChanges('a', flows, f, names)).toEqual([]);
    expect(feedEntry('a', { T: '1 K', vapour_fraction: 0.5 }, si)).toMatchObject({ state: 'TV', V: '0.5' });
    expect(feedEntry('a', { P: '1 bar', vapour_fraction: 0 }, si)).toMatchObject({ state: 'PV', V: '0' });
    // One new to the diagram, in the session's units; its own name isn't taken.
    expect(blankFeed('x', si)).toMatchObject({ state: 'TP', Tunit: si.temperature, flowUnit: si.molar_flow });
    expect(feedProblems(entry({ name: 'a' }), names, sheet, 'a')).toEqual({});
  });

  it('tells what is typed in a form from what it opened with', () => {
    const si = must(builtIn[0]).units;
    const table = { T: '25 degC', P: '2 bar', flow: '10 mol/s', mole_fractions: { methane: 0.9, ethane: 0.1 } };
    const was = feedEntry('a', table, si);
    const typed = (over: Partial<FeedEntry>, from = was) => feedTyped({ ...from, ...over }, from, names);
    expect(typed({})).toBe(false);
    expect(typed({ name: ' a ', T: ' 25 ', flow: '10 ', fractions: { methane: ' 0.9', ethane: '0.1 ' } })).toBe(false);
    expect(typed({ name: 'b' })).toBe(true);
    expect(typed({ T: '26' })).toBe(true);
    expect(typed({ T: '' })).toBe(true);
    expect(typed({ Tunit: 'K' })).toBe(true);
    expect(typed({ flow: '11' })).toBe(true);
    expect(typed({ flowUnit: 'mol/h' })).toBe(true);
    expect(typed({ fractions: { methane: '0.9', ethane: '0.2' } })).toBe(true);
    expect(typed({ fractions: { methane: '0.9' } })).toBe(true);
    expect(typed({ fractions: { methane: '0.1', ethane: '0.9' } })).toBe(true);
    expect(typed({ basis: 'mass_fractions' })).toBe(true);
    // Another way to give the state leaves one of its two out.
    expect(typed({ state: 'PH' })).toBe(true);
    // What the state isn't given by isn't in the form, whatever it held.
    expect(typed({ H: '5', V: '0.5', Hunit: 'J/mol' })).toBe(false);
    // The file's own way to write a number is no change, though the form would write another.
    const plus = { ...table, mole_fractions: { methane: '+0.9', ethane: 0.1 } };
    const p = feedEntry('a', plus, si);
    expect(feedChanges('a', plus, p, names)).not.toEqual([]);
    expect(feedTyped(p, feedEntry('a', plus, si), names)).toBe(false);
    // By flows: each one's own, in their unit, with no flow of the whole.
    const flows = feedEntry('a', { T: '1 K', P: '1 bar', molar_flows: { methane: '9 mol/h', ethane: '1 mol/s' } }, si);
    expect(typed({ flow: '3' }, flows)).toBe(false);
    expect(typed({ flowUnit: 'mol/s' }, flows)).toBe(true);
    // A new one with nothing typed, whatever has been chosen; a vapour fraction is a number too.
    const blank = blankFeed('feed1', si);
    expect(typed({ state: 'PV', Tunit: 'degF', flowUnit: 'kg/h', basis: 'mass_flows' }, blank)).toBe(false);
    expect(typed({ fractions: { methane: ' ' } }, blank)).toBe(false);
    expect(typed({ state: 'PV', V: '0' }, blank)).toBe(true);
    expect(typed({ fractions: { methane: '1' } }, blank)).toBe(true);
  });

  it('keeps a percentage of the file, and takes one that is typed', () => {
    const si = must(builtIn[0]).units;
    const table = {
      T: '300 K',
      vapour_fraction: '50 %',
      flow: '1 mol/s',
      mole_fractions: { methane: '90 %', ethane: 0.1 },
    };
    const e = feedEntry('a', table, si);
    expect(e).toMatchObject({ state: 'TV', V: '50 %', fractions: { methane: '90 %', ethane: '0.1' } });
    expect(fractionSum(e, names)).toBe(1);
    expect(feedProblems(e, names, sheet, 'a')).toEqual({});
    expect(feedChanges('a', table, e, names)).toEqual([]);
    // Changed elsewhere, it's as it was; typed with no space, it's written as the file has one.
    expect(feedChanges('a', table, { ...e, T: '310' }, names)).toEqual([
      { op: 'set', key: ['feed', 'a', 'T'], value: '310 K' },
    ]);
    const typed = { ...e, V: ' 25% ', fractions: { methane: '80%', ethane: '20 %' } };
    expect(feedValues(typed, names)).toMatchObject({
      vapour_fraction: '25 %',
      mole_fractions: { methane: '80 %', ethane: '20 %' },
    });
    const wrong = (V: string, methane: string) => feedProblems({ ...e, V, fractions: { methane } }, names, sheet, 'a');
    expect(wrong('x %', '101 %')).toEqual({ V: 'Not a number.', each: { methane: 'From 0 to 1.' } });
    expect(wrong('', '-1 %')).toEqual({ V: 'Needed.', each: { methane: 'From 0 to 1.' } });
    expect(wrong('0.5', '90 K')).toEqual({ each: { methane: 'Not a number.' } });
    expect(wrong('0.5', '90 %')).toEqual({ fractions: 'They sum to 0.9, not 1.' });
  });

  it('begins with nothing in it, and keeps the units where the file has no number yet', () => {
    const si = must(builtIn[0]).units;
    const blank: FeedEntry = {
      name: 'x',
      state: 'TP',
      T: '',
      Tunit: si.temperature,
      P: '',
      Punit: si.pressure,
      H: '',
      Hunit: si.molar_enthalpy,
      V: '',
      flow: '',
      flowUnit: si.molar_flow,
      basis: 'mole_fractions',
      fractions: {},
    };
    expect(blankFeed('x', si)).toEqual(blank);
    expect(feedEntry('x', {}, si)).toEqual(blank);
    expect(feedEntry('x', { T: '', P: '', flow: '', mole_fractions: {} }, si)).toEqual(blank);
    expect(feedEntry('x', { molar_flows: { methane: '' } }, si)).toEqual({
      ...blank,
      basis: 'molar_flows',
      fractions: { methane: '' },
    });
    expect(feedEntry('x', { mass_flows: {} }, si)).toEqual({ ...blank, basis: 'mass_flows' });
    // A compound with no field yet is none of it, not a mistake.
    expect(feedProblems(entry({ fractions: { methane: '1' } }), names, sheet)).toEqual({});
  });

  it('changed, takes out every key it is no longer given by', () => {
    const was = {
      T: '1 K',
      P: '1 bar',
      H: '1 J/mol',
      vapour_fraction: 1,
      flow: '1 mol/s',
      mole_fractions: { methane: 0.5 },
      mass_fractions: { methane: 0.5 },
      molar_flows: { methane: '1 mol/s' },
      mass_flows: { methane: '1 kg/s' },
    };
    const gone = (e: FeedEntry) =>
      feedChanges('a', was, { ...e, name: 'a' }, names).flatMap((o) =>
        o.op === 'set' && o.value === null ? [String((o.key as string[])[2])] : [],
      );
    expect(gone(entry())).toEqual(['H', 'vapour_fraction', 'mass_fractions', 'molar_flows', 'mass_flows']);
    expect(gone(entry({ state: 'TV', V: '0' }))).toEqual(['P', 'H', 'mass_fractions', 'molar_flows', 'mass_flows']);
    expect(gone(entry({ state: 'PV', V: '0', basis: 'mass_flows', flowUnit: 'kg/s' }))).toEqual([
      'T',
      'H',
      'flow',
      'mole_fractions',
      'mass_fractions',
      'molar_flows',
    ]);
  });

  it('sums the fractions as the reader judges them, to 1e-6', () => {
    expect(fractionSum(entry(), names)).toBe(0.9 + 0.1);
    expect(fractionSum(entry({ fractions: { methane: '0.5', ethane: '' } }), names)).toBe(0.5);
    expect(fractionSum(entry({ fractions: { methane: 'x' } }), names)).toBeNaN();
    // Blank is none; what the file wouldn't read as a number is no sum, though
    // JavaScript's Number reads it (0x1 is 1).
    expect(fractionSum(entry({ fractions: { methane: '1', ethane: '   ' } }), names)).toBe(1);
    expect(fractionSum(entry({ fractions: { methane: '0x1' } }), names)).toBeNaN();
    // A compound the file doesn't name isn't summed.
    expect(fractionSum(entry({ fractions: { methane: '1', water: '1' } }), names)).toBe(1);
    expect(feedProblems(entry({ fractions: { methane: '0.9999995', ethane: '0' } }), names, sheet)).toEqual({});
    expect(feedProblems(entry({ fractions: { methane: '0.999998', ethane: '0' } }), names, sheet).fractions).toBe(
      'They sum to 0.999998, not 1.',
    );
    expect(feedProblems(entry({ fractions: { methane: '0.5', ethane: '0.500002' } }), names, sheet).fractions).toBe(
      'They sum to 1.000002, not 1.',
    );
  });

  it('finds an open inlet, never a taken one or an outlet', () => {
    expect(openInlet(sheet, 'h', 'in')).toEqual({ unit: 'h', port: sheet.units[0]?.ports[0] });
    expect(openInlet(sheet, 'm', 'in2')).toEqual({ unit: 'm', port: sheet.units[1]?.ports[1] });
    expect(openInlet(sheet, 'm', 'in1')).toBeNull();
    expect(openInlet(sheet, 'h', 'out')).toBeNull();
    expect(openInlet(sheet, 'x', 'in')).toBeNull();
  });

  it("puts the tag's end three cells out from the inlet, on its side", () => {
    const dr = drawingOf(sheet);
    const h = dr.nodes.find((n) => n.id === 'unit:h');
    const p = h?.d.ports.find((q) => q.name === 'in');
    const inlet = openInlet(sheet, 'h', 'in');
    expect(p?.side).toBe('left');
    expect(inlet && feedEnd(dr, inlet)).toEqual({ x: 10 + (p?.x ?? 0) - 3, y: 4 + (p?.y ?? 0) });
    // Each side's way out.
    for (const [side, dx, dy] of [
      ['right', 3, 0],
      ['top', 0, -3],
      ['bottom', 0, 3],
    ] as const) {
      const turned = {
        ...dr,
        nodes: dr.nodes.map((n) =>
          n.id === 'unit:h'
            ? { ...n, d: { ...n.d, ports: n.d.ports.map((q) => (q.name === 'in' ? { ...q, side } : q)) } }
            : n,
        ),
      };
      expect(inlet && feedEnd(turned, inlet), side).toEqual({ x: 10 + (p?.x ?? 0) + dx, y: 4 + (p?.y ?? 0) + dy });
    }
    expect(feedEnd(dr, { unit: 'gone', port: port('in', 'in', '') })).toBeNull();
  });

  it('goes from the keyboard to the selected unit, or left of everything', () => {
    const dr = drawingOf(sheet);
    const inlet = openInlet(sheet, 'h', 'in');
    expect(feedKeyPlace(sheet, dr, 'unit:h')).toEqual({ at: inlet && feedEnd(dr, inlet), inlet });
    // The mixer's first open inlet is its second.
    const m2 = openInlet(sheet, 'm', 'in2');
    expect(feedKeyPlace(sheet, dr, 'unit:m')).toEqual({ at: m2 && feedEnd(dr, m2), inlet: m2 });
    // A feed's tag selected, or nothing: left of every block, at their top.
    const left = Math.min(...dr.nodes.map((n) => n.x));
    const top = Math.min(...dr.nodes.map((n) => n.y));
    expect(feedKeyPlace(sheet, dr, 'feed:a')).toEqual({ at: { x: left - 4, y: top + 1 }, inlet: null });
    expect(feedKeyPlace(sheet, dr, undefined)).toEqual({ at: { x: left - 4, y: top + 1 }, inlet: null });
    // A unit whose inlet is taken: its open outlet is never joined to a feed.
    const closed: LoadedSheet = {
      ...sheet,
      units: sheet.units.map((u) =>
        u.name === 'h' ? { ...u, ports: u.ports.map((q) => (q.dir === 'in' ? { ...q, stream: 's' } : q)) } : u,
      ),
    };
    expect(closed.units[0]?.ports.find((q) => q.dir === 'out')?.stream).toBe('');
    expect(feedKeyPlace(closed, drawingOf(closed), 'unit:h').inlet).toBeNull();
    const empty: LoadedSheet = { units: [], feeds: [], products: [], layout: { units: [], streams: [] }, stale: false };
    expect(feedKeyPlace(empty, drawingOf(empty), undefined)).toEqual({ at: { x: 4, y: 4 }, inlet: null });
  });

  it('names the next feed as no unit or stream is named', () => {
    expect(nextFeedName(sheet)).toBe('feed1');
    expect(nextFeedName({ ...sheet, feeds: ['feed1', 'a'] })).toBe('feed2');
    expect(
      nextFeedName({
        ...sheet,
        units: [...sheet.units, { name: 'feed2', type: 'heater', ports: [] }],
        feeds: ['feed1'],
      }),
    ).toBe('feed3');
  });

  it('writes the feed, its end, and the inlet joined, as one edit', () => {
    const dr = drawingOf(sheet);
    const inlet = openInlet(sheet, 'h', 'in');
    expect(feedOps(entry(), names, dr, { x: 3, y: 5 }, inlet, false)).toEqual([
      {
        op: 'add',
        table: ['feed', 'feed1'],
        values: { T: '300 K', P: '2 bar', flow: '10 mol/s', mole_fractions: { methane: 0.9, ethane: 0.1 } },
      },
      { op: 'move', stream: 'feed1', at: [3, 5] },
      { op: 'connect', unit: 'h', port: 'in', stream: 'feed1' },
    ]);
    // An indexed inlet keeps its index; dropped anywhere, nothing is joined.
    const m2 = openInlet(sheet, 'm', 'in2');
    expect(feedOps(entry({ name: ' f ' }), names, dr, { x: 0, y: 0 }, m2, false).at(-1)).toEqual({
      op: 'connect',
      unit: 'm',
      port: 'in',
      stream: 'f',
      index: 1,
    });
    expect(feedOps(entry(), names, dr, { x: 0, y: 0 }, null, false).map((o) => o.op)).toEqual(['add', 'move']);
    // A file whose layout doesn't place everything has every block placed too (D6).
    const whole = feedOps(entry(), names, dr, { x: 0, y: 0 }, null, true);
    expect(whole[0]?.op).toBe('add');
    expect(whole.slice(1, -1)).toHaveLength(dr.nodes.length);
    expect(whole.at(-1)).toEqual({ op: 'move', stream: 'feed1', at: [0, 0] });
  });

  it("draws a feed no unit takes with its end open, and a taken one's not", () => {
    const d = drawingOf(sheet);
    expect(d.open).toContainEqual({ node: 'feed:spare', port: 'spare' });
    expect(d.open).not.toContainEqual({ node: 'feed:a', port: 'a' });
    // Its tag is drawn where the file puts its end, with no line.
    const spare = d.nodes.find((n) => n.id === 'feed:spare');
    expect(spare && { x: spare.x + (spare.d.ports[0]?.x ?? 0), y: spare.y + (spare.d.ports[0]?.y ?? 0) }).toEqual({
      x: 2,
      y: 20,
    });
    expect(d.wires.some((w) => w.stream === 'spare')).toBe(false);
  });
});
