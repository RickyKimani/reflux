import { describe, expect, it } from 'vitest';
import {
  counted,
  displayUnit,
  formatDuration,
  formatFraction,
  formatNumber,
  minus,
  noValue,
  scientific,
  superscripted,
} from '../src/lib/format';

// docs/ui-design.md's "Numbers": the design screen's own figures.
describe('formatNumber', () => {
  it('gives five significant figures, keeping trailing zeros so columns line up', () => {
    expect(formatNumber(230)).toBe('230.00');
    expect(formatNumber(30)).toBe('30.000');
    expect(formatNumber(65.19312)).toBe('65.193');
    expect(formatNumber(0.184268)).toBe('0.18427');
    expect(formatNumber(-87666.0985)).toBe(`${minus}87666`);
  });
  it('is decimal from 10⁻³ up to 10⁶, a×10ⁿ outside', () => {
    expect(formatNumber(0.001)).toBe('0.0010000');
    expect(formatNumber(0.000999)).toBe('9.9900\u00d710\u207b\u2074');
    expect(formatNumber(999_990)).toBe('999990');
    expect(formatNumber(123_456)).toBe('123460');
    expect(formatNumber(-100_000)).toBe(`${minus}100000`);
    expect(formatNumber(0.0009999)).toBe('9.9990\u00d710\u207b\u2074');
    expect(formatNumber(0.00099999)).toBe('9.9999\u00d710\u207b\u2074');
    expect(formatNumber(0.000999996)).toBe('0.0010000');
    expect(formatNumber(1e6)).toBe('1.0000\u00d710\u2076');
    expect(formatNumber(3e6)).toBe('3.0000\u00d710\u2076');
    expect(formatNumber(-1.3e-16)).toBe(`${minus}1.3000\u00d710\u207b\u00b9\u2076`);
  });
  it('takes a value rounded out of the decimal range to a×10ⁿ', () => {
    expect(formatNumber(999_999.7)).toBe('1.0000\u00d710\u2076');
    expect(formatNumber(999_999.7, 7)).toBe('999999.7');
  });
  it('shows no value as an em dash, never 0 or NaN', () => {
    for (const x of [null, undefined, Number.NaN, Infinity, -Infinity]) expect(formatNumber(x)).toBe(noValue);
  });
  it('writes zero as 0 and clamps the figures asked for', () => {
    expect(formatNumber(0)).toBe('0');
    expect(formatNumber(-0)).toBe('0');
    expect(formatNumber(2.5, 0)).toBe('3');
    expect(formatNumber(1 / 3, 99)).toBe('0.333333333333333');
    expect(formatNumber(1 / 3, 3)).toBe('0.333');
  });
  it('uses U+2212 for every minus, the exponent too', () => {
    expect(formatNumber(-0.5)).toBe(`${minus}0.50000`);
    expect(formatNumber(-0.5)).not.toContain('-');
    expect(scientific(-2e-7, 2)).toBe(`${minus}2.0\u00d710\u207b\u2077`);
  });
  it('writes an exact zero as 0, not 0.0×10⁰ (a balance met exactly)', () => {
    expect(scientific(0, 2)).toBe('0');
    expect(scientific(-0, 2)).toBe('0');
    expect(scientific(5e-324, 2)).toBe('4.9\u00d710\u207b\u00b3\u00b2\u2074');
  });
});

describe('units on screen', () => {
  it("write the service's units as the design does", () => {
    const pairs: [string, string][] = [
      ['degC', '\u00b0C'],
      ['degF', '\u00b0F'],
      ['m3/s', 'm\u00b3/s'],
      ['m3/mol', 'm\u00b3/mol'],
      ['kg/m3', 'kg/m\u00b3'],
      ['J/(mol K)', 'J/(mol\u00b7K)'],
      ['J/(kg K)', 'J/(kg\u00b7K)'],
      ['W/(m K)', 'W/(m\u00b7K)'],
      ['Pa s', 'Pa\u00b7s'],
      ['m2', 'm\u00b2'],
      ['s-1', 's\u207b\u00b9'],
      ['mol/(m3 s)', 'mol/(m\u00b3\u00b7s)'],
      ['Pa^2', 'Pa\u00b2'],
      ['mol/(kg*s*Pa^-1)', 'mol/(kg*s*Pa\u207b\u00b9)'],
      ['(mol/m3)^2', '(mol/m\u00b3)\u00b2'],
      ['Pa^0.5', 'Pa^0.5'],
      ['Pa^12', 'Pa\u00b9\u00b2'],
      ['K', 'K'],
      ['kmol/h', 'kmol/h'],
      ['%', '%'],
      ['gal/min', 'gal/min'],
      ['Btu/lbmol', 'Btu/lbmol'],
      ['1', '1'],
    ];
    for (const [a, b] of pairs) expect(displayUnit(a), a).toBe(b);
  });
});

describe('the rest', () => {
  it('writes fractions to four decimals', () => {
    expect(formatFraction(0.48356)).toBe('0.4836');
    expect(formatFraction(1)).toBe('1.0000');
    expect(formatFraction(-1e-9)).toBe('0.0000');
    expect(formatFraction(-0.25)).toBe(`${minus}0.2500`);
    expect(formatFraction(null)).toBe(noValue);
  });
  it('writes exponents as superscripts', () => {
    expect(superscripted(-16)).toBe('\u207b\u00b9\u2076');
    expect(superscripted(1234567890)).toBe('\u00b9\u00b2\u00b3\u2074\u2075\u2076\u2077\u2078\u2079\u2070');
  });
  it('says a time as the status bar does', () => {
    expect(formatDuration(20.4)).toBe('20 ms');
    expect(formatDuration(999.4)).toBe('999 ms');
    expect(formatDuration(1400)).toBe('1.4 s');
    expect(formatDuration(12_400)).toBe('12 s');
    expect(formatDuration(125_000)).toBe('2 min 5 s');
    expect(formatDuration(-1)).toBe(noValue);
    expect(formatDuration(Number.NaN)).toBe(noValue);
  });
  it('counts with the noun', () => {
    expect(counted(0, 'unit')).toBe('no units');
    expect(counted(1, 'unit')).toBe('1 unit');
    expect(counted(7, 'unit')).toBe('7 units');
    expect(counted(2, 'pass', 'passes')).toBe('2 passes');
  });
  it('writes the minus and the dash the design asks for', () => {
    expect([minus, noValue]).toEqual(['\u2212', '\u2014']);
  });
  it('has no value for nothing, NaN or infinity', () => {
    for (const x of [null, undefined, Number.NaN, Infinity, -Infinity]) {
      expect(formatNumber(x), String(x)).toBe(noValue);
      expect(formatFraction(x), String(x)).toBe(noValue);
    }
  });
  it('writes a time at each edge', () => {
    expect([0, 999.4, 1000, 9_999, 10_000, 59_999, 60_000].map(formatDuration)).toEqual([
      '0 ms',
      '999 ms',
      '1.0 s',
      '10.0 s',
      '10 s',
      '60 s',
      '1 min 0 s',
    ]);
    expect(formatDuration(-1)).toBe(noValue);
  });
  it('writes an exponent of two digits', () => {
    expect(displayUnit('m10')).toBe('m\u00b9\u2070');
  });
});
