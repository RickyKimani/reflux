import { describe, expect, it } from 'vitest';
import type { ResultTable } from '../src/lib/runs';
import { composition, design, energies, energyKind, energyWords, streamRows, symbol } from '../src/lib/unitresults';

// The results pane (the owner's review of 2026-12-23): each number from the
// service's tables, as the service gave it.
const table = (name: string, columns: [string, string][], rows: [string, (number | string | null)[]][]): ResultTable =>
  ({
    name,
    label: 'x',
    columns: columns.map(([n, unit]) => ({ name: n, unit })),
    rows: rows.map(([label, values]) => ({ label, values })),
  }) as unknown as ResultTable;

const tables = [
  table(
    'streams',
    [
      ['T', 'degC'],
      ['P', 'bar'],
      ['vapour fraction', ''],
      ['molar flow', 'kmol/h'],
      ['mass flow', 'kg/h'],
      ['V', 'm³/mol'],
      ['H', 'kJ/mol'],
    ],
    [
      ['a', [1, 2, 0.5, 4, 5, 6, 7]],
      ['b', [11, 12, null, 14, 15, 16, 17]],
    ],
  ),
  table(
    'mole fractions',
    [
      ['methane', ''],
      ['ethane', ''],
    ],
    [['a', [0.25, 0.75]]],
  ),
  table(
    'energy',
    [
      ['duty', 'kW'],
      ['condenser', 'kW'],
    ],
    [
      ['h', [-3, null]],
      ['c', [null, 0]],
    ],
  ),
  table(
    'design x',
    [
      ['UA', 'W/K'],
      ['least approach', 'K'],
    ],
    [['x', [120, null]]],
  ),
];

describe("the solve's heat and work", () => {
  it('are every unit’s that has one, a zero among them', () => {
    expect(energies(tables)).toEqual([
      { unit: 'h', name: 'duty', rate: -3, measure: 'kW' },
      { unit: 'c', name: 'condenser', rate: 0, measure: 'kW' },
    ]);
    expect(energies([])).toEqual([]);
  });

  it('are none where only the balance’s rounding is left', () => {
    const streams = (rows: (number | null)[][]) => ({
      name: 'streams',
      label: 'stream',
      columns: [
        { name: 'molar flow', unit: 'mol/s' },
        { name: 'H', unit: 'J/mol' },
      ],
      rows: rows.map((values, i) => ({ label: `s${i}`, values })),
    });
    const heat = (rate: number) => ({
      name: 'energy',
      label: 'unit',
      columns: [{ name: 'duty', unit: 'W' }],
      rows: [{ label: 'drum', values: [rate] }],
    });
    const rate = (r: number, s: (number | null)[][]) => energies([streams(s), heat(r)])[0]?.rate;
    // 30 mol/s at −1e5 J/mol carry 3 MW: 3e-6 W is what's told from none.
    const s = [
      [30, -1e5],
      [1, 2e4],
    ];
    expect(rate(-9.3e-10, s)).toBe(0);
    expect(rate(2.9e-6, s)).toBe(0);
    expect(rate(3.1e-6, s)).toBe(3.1e-6);
    expect(rate(-3.1e-6, s)).toBe(-3.1e-6);
    // Exactly at it is kept.
    expect(rate(1, [[1e6, 1e6]])).toBe(1);
    // Streams that carry nothing, or say nothing, tell nothing from none.
    expect(rate(1e-9, [[0, 5]])).toBe(1e-9);
    expect(rate(1e-9, [[null, 5]])).toBe(1e-9);
    expect(energies([heat(1e-9)])[0]?.rate).toBe(1e-9);
  });

  it('are said with their direction', () => {
    const e = (name: string, rate: number) => ({ unit: 'u', name, rate, measure: 'W' });
    const words: [string, string, string, string][] = [
      ['duty', 'Heat added', 'Heat removed', 'heat'],
      ['work', 'Power used', 'Power produced', 'work'],
      ['exchanged', 'Heat exchanged', 'Heat exchanged', 'heat exchanged'],
      ['condenser', 'Condenser heat added', 'Condenser heat removed', 'condenser heat'],
      ['reboiler', 'Reboiler heat added', 'Reboiler heat removed', 'reboiler heat'],
      ['side 1', 'side 1: heat added', 'side 1: heat removed', 'side 1 heat'],
    ];
    for (const [name, into, out, kind] of words) {
      expect(energyWords(e(name, 1))).toBe(into);
      expect(energyWords(e(name, 0))).toBe(into);
      expect(energyWords(e(name, -1))).toBe(out);
      expect(energyKind(e(name, 1))).toBe(kind);
    }
  });
});

describe('streams side by side', () => {
  it('have their state in words and units, each stream once, one not solved left out', () => {
    expect(streamRows(tables, ['a', 'b', 'a', 'z'])).toEqual({
      streams: ['a', 'b'],
      rows: [
        { label: 'Temperature', unit: 'degC', values: [1, 11], fraction: false },
        { label: 'Pressure', unit: 'bar', values: [2, 12], fraction: false },
        { label: 'Vapour fraction', unit: '', values: [0.5, null], fraction: true },
        { label: 'Molar flow', unit: 'kmol/h', values: [4, 14], fraction: false },
        { label: 'Enthalpy', unit: 'kJ/mol', values: [7, 17], fraction: false },
      ],
    });
    expect(streamRows(tables, ['a', 'b']).rows.map((r) => symbol(r.label))).toEqual(['T', 'P', 'Vapour', 'F', 'H']);
    expect(['Mass flow', 'V'].map(symbol)).toEqual(['Mass', 'V']);
    expect(streamRows(tables, ['b'], ['mass flow', 'V', 'x']).rows).toEqual([
      { label: 'Mass flow', unit: 'kg/h', values: [15], fraction: false },
      { label: 'V', unit: 'm³/mol', values: [16], fraction: false },
    ]);
    expect(streamRows([], ['a'])).toEqual({ streams: [], rows: [] });
  });

  it('have their composition by component', () => {
    expect(composition(tables, 'a')).toEqual([
      { label: 'methane', unit: '', values: [0.25], fraction: true },
      { label: 'ethane', unit: '', values: [0.75], fraction: true },
    ]);
    expect(composition(tables, 'b')).toEqual([]);
    expect(composition([], 'a')).toEqual([]);
  });

  it('an exchanger and a shortcut column have an answer of their own', () => {
    expect(design(tables, 'x')).toEqual([
      { label: 'UA', unit: 'W/K', values: [120], fraction: false },
      { label: 'Least approach', unit: 'K', values: [null], fraction: false },
    ]);
    const names: [string, string][] = [
      ['equilibrium stages', ''],
      ['stages in a column', ''],
      ['feed stage', ''],
    ];
    const shown = (row: (number | null)[]) =>
      design([table('design s', names, [['s', row]])], 's').map((r) => [r.label, r.values[0]]);
    expect(shown([12.4, 14, 7])).toEqual([
      ['Equilibrium stages', 12.4],
      ['Stages in a column', '14'],
      ['Feed stage', '7'],
    ]);
    expect(shown([null, null, null]).map((r) => r[1])).toEqual([null, null, null]);
    expect(design(tables, 'h')).toEqual([]);
    expect(design([table('design y', [['UA', '']], [])], 'y')).toEqual([]);
  });
});
