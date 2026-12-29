import { describe, expect, it } from 'vitest';
import { inputRows, mostByChance, readingRows, signedChange, verdict } from '../src/lib/reconciled';
import type { ResultTable } from '../src/lib/runs';
import moments from './fixtures/moments.json';
import { must } from './must';

// Three reconciliations of one plant, as the service answers them in
// engineering units (tools/moments.mjs): on monday the readings agree, on
// tuesday one is bad, on wednesday it's left out.
type Answer = { report: Record<string, unknown>; tables: ResultTable[] };
const { monday, tuesday, wednesday } = moments as unknown as Record<'monday' | 'tuesday' | 'wednesday', Answer>;
const list = (a: Answer, key: string) =>
  a.report[key] as {
    of: string;
    key: string;
    read: number;
    reconciled: number;
    value: number;
    lower: number;
    upper: number;
    standard_errors: number;
  }[];

describe('what a reconciliation found', () => {
  it('has a row to a reading, on its own scale, the bad one marked', () => {
    const rows = readingRows(tuesday.report, tuesday.tables);
    expect(rows.map((r) => r.of)).toEqual(list(tuesday, 'readings').map((r) => r.of));
    expect(rows.filter((r) => r.suspect).map((r) => r.of)).toEqual(['recycle.F']);
    for (const [k, r] of rows.entries()) {
      const told = must(list(tuesday, 'readings')[k]);
      // mol/s to kmol/h is 3.6; K to °C, a shift; a change of either has no shift.
      const temperature = r.of.endsWith('.T');
      const pure = r.of.startsWith('gas.y');
      const [unit, by, k0] = temperature ? ['degC', 1, 273.15] : pure ? ['', 1, 0] : ['kmol/h', 3.6, 0];
      expect(r.unit).toBe(unit);
      expect(r.read).toBeCloseTo(told.read * by - k0, 9);
      expect(r.reconciled).toBeCloseTo(told.reconciled * by - k0, 9);
      expect(r.change).toBeCloseTo((told.reconciled - told.read) * by, 9);
      expect(r.off).toBe(told.standard_errors);
      expect(r.used).toBe(true);
    }
    const out = readingRows(wednesday.report, wednesday.tables).filter((r) => !r.used);
    expect(out.map((r) => r.of)).toEqual(['recycle.F']);
    expect(readingRows(null, [])).toEqual([]);
  });
  it('has no number where the report has none', () => {
    const report = {
      readings: [
        { of: 'a', used: true },
        { of: 'b', note: 'nothing checks it' },
      ],
    };
    expect(readingRows(report, [])).toEqual([
      { of: 'a', unit: '', read: null, reconciled: null, change: null, changeUnit: '', off: null, used: true, suspect: false, note: '' },
      { of: 'b', unit: '', read: null, reconciled: null, change: null, changeUnit: '', off: null, used: false, suspect: false, note: 'nothing checks it' },
    ]); // prettier-ignore
  });
  it('has a row to an input, its interval half its width either way, none at a limit', () => {
    const rows = inputRows(monday.report, monday.tables);
    expect(rows.map((r) => [r.key, r.unit, r.halfUnit, r.at])).toEqual([
      ['feed.feed.flow', 'kmol/h', 'kmol/h', ''],
      ['unit.cooler.outlet_T', 'degC', 'degC', ''],
      ['unit.valve.outlet_P', 'bar', 'bar', ''],
    ]);
    const flow = must(rows[0]);
    const told = must(list(monday, 'inputs')[0]);
    expect(flow.file).toBeCloseTo(360, 9);
    expect(flow.reconciled).toBeCloseTo(told.value * 3.6, 9);
    expect(flow.half).toBeCloseTo(((told.upper - told.lower) / 2) * 3.6, 9);
    // One side of an interval alone is none, and a word the report can't mean is no limit.
    const one = (row: string) =>
      inputRows({ inputs: [{ key: 'k', at: 'here' }] }, [
        { name: 'inputs', label: '', columns: [{ name: 'k', unit: 'K' }], rows: [{ label: row, values: [5] }] },
      ])[0]; // prettier-ignore
    expect([one('lower'), one('upper')]).toMatchObject([
      { half: null, at: '' },
      { half: null, at: '' },
    ]);
    const at = (x: unknown) =>
      inputRows({ inputs: [{ key: 'k', at: x }] }, [
        { name: 'inputs', label: '', columns: [{ name: 'k', unit: 'K' }], rows: [{ label: 'reconciled', values: [5] }] },
      ])[0]; // prettier-ignore
    expect(at('most')).toMatchObject({ key: 'k', reconciled: 5, half: null, at: 'most' });
    expect(at('least')?.at).toBe('least');
    expect(at('')?.at).toBe('');
    expect(inputRows(null, [])).toEqual([]);
  });
  it('says what the tests found, and what to do about it', () => {
    expect(verdict(monday.report, 4)).toEqual({
      state: 'solved',
      short: 'The readings agree',
      name: '',
      text: 'The readings agree with the flowsheet and with each other.',
      aside: 'Sum of squares 4.947; chance alone gives less than 11.07 nineteen times in twenty.',
    });
    expect(verdict(tuesday.report, 4)).toEqual({
      state: 'failed',
      short: 'The readings don’t agree',
      name: 'recycle.F',
      text: ' disagrees most: 7.8 standard errors, where 2.7 is the most chance explains. A bad reading pulls the others with it, so take out one at a time.',
      aside: 'Sum of squares 62.07, against 11.07.',
    });
    expect(verdict(wednesday.report, 4)?.state).toBe('solved');
    expect(mostByChance(tuesday.report)).toBeCloseTo(2.727, 3);
    expect(mostByChance(null)).toBe(null);
  });
  it('says so when no one reading is it, when nothing checks them, and nothing of a run that failed', () => {
    const none = { ...tuesday.report, readings: [], message: 'The sum of squares is too large.' };
    expect(verdict(none, 4)).toMatchObject({
      name: '',
      text: 'The sum of squares is too large. An error typed too small, or something of the flowsheet that isn’t free to move, does the same.',
    });
    const two = {
      ...tuesday.report,
      readings: [{ of: 'a', suspect: true }, { of: 'b', suspect: true }],
      message: 'a and b disagree most.',
    }; // prettier-ignore
    expect(verdict(two, 4)).toMatchObject({ name: '', text: expect.stringMatching(/^a and b disagree most\. A bad/) });
    // The message begins with another name than the reading's: whole.
    const odd = { ...tuesday.report, message: 'Something disagrees.' };
    expect(verdict(odd, 4)?.text).toMatch(/^Something disagrees\. A bad/);
    expect(verdict({ status: 'unchecked', message: 'Nothing is left over.' }, 4)).toEqual({
      state: 'warning',
      short: 'Nothing checks the readings',
      name: '',
      text: 'Nothing is left over.',
      aside: '',
    });
    expect(verdict({ status: 'agree', message: 'm' }, 4)?.aside).toBe('');
    for (const half of [{ sum_of_squares: 3 }, { limit: 11 }, { sum_of_squares: '3', limit: 11 }])
      expect(verdict({ status: 'agree', message: 'm', ...half }, 4)?.aside).toBe('');
    expect(verdict({ status: 'disagree', message: 'm' }, 4)?.aside).toBe('');
    expect(verdict({ status: 'failed' }, 4)).toBe(null);
    expect(verdict(null, 4)).toBe(null);
  });
  it('shows a change with its sign', () => {
    expect(signedChange(1.23456)).toBe('+1.23');
    expect(signedChange(-1.23456)).toBe('−1.23');
    expect(signedChange(0)).toBe('0');
    expect(signedChange(null)).toBe('—');
  });
});
