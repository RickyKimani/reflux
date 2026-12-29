import { describe, expect, it } from 'vitest';
import { clock, inSeconds, momentWords, nearest, timeUnit } from '../src/lib/time';

describe('times of a run', () => {
  it('are said as a clock says them', () => {
    const said: [number, string][] = [
      [0, '0 s'],
      [0.04, '0 s'],
      [0.25, '0.3 s'],
      [9.96, '10 s'],
      [12.6, '13 s'],
      [59.4, '59 s'],
      [60, '1 min'],
      [61, '1 min 1 s'],
      [220, '3 min 40 s'],
      [3599, '59 min 59 s'],
      [3600, '1 h'],
      [3629, '1 h'],
      [3630, '1 h 1 min'],
      [7200 + 300, '2 h 5 min'],
      [-3, '0 s'],
    ];
    for (const [s, words] of said) expect(clock(s), String(s)).toBe(words);
  });
  it("are plotted in the unit a run's length is read in", () => {
    expect(timeUnit(180)).toEqual({ unit: 's', seconds: 1 });
    expect(timeUnit(181)).toEqual({ unit: 'min', seconds: 60 });
    expect(timeUnit(3 * 3600)).toEqual({ unit: 'min', seconds: 60 });
    expect(timeUnit(3 * 3600 + 1)).toEqual({ unit: 'h', seconds: 3600 });
  });
  it('are read from a form in their own unit', () => {
    expect(inSeconds({ text: '1.5', unit: 'min' })).toBe(90);
    expect(inSeconds({ text: '2', unit: 'h' })).toBe(7200);
    expect(inSeconds({ text: ' 7 ', unit: 's' })).toBe(7);
    expect(inSeconds({ text: '', unit: 's' })).toBe(null);
    expect(inSeconds({ text: '  ', unit: 's' })).toBe(null);
    expect(inSeconds({ text: 'x', unit: 's' })).toBe(null);
    expect(inSeconds({ text: '1', unit: 'day' })).toBe(null);
  });
  it('are looked at by the nearest kept', () => {
    expect(nearest([], 3)).toBe(-1);
    expect(nearest([0, 10, 20], 14)).toBe(1);
    expect(nearest([0, 10, 20], 16)).toBe(2);
    expect(nearest([0, 10, 20], -5)).toBe(0);
    expect(nearest([0, 10, 20], 99)).toBe(2);
    // Halfway, the earlier; of the two at a step, the one after it.
    expect(nearest([0, 10, 20], 15)).toBe(1);
    expect(nearest([0, 10, 10, 20], 10)).toBe(2);
    expect(nearest([0, 10, 10, 20], 9)).toBe(2);
    expect(nearest([0, 0, 10], 0)).toBe(1);
  });
  it('are said to be before a change where they are', () => {
    const times = [0, 300, 300, 360];
    expect(times.map((_, i) => momentWords(times, i))).toEqual([
      '0 s',
      '5 min, just before the change',
      '5 min',
      '6 min',
    ]);
    expect(momentWords([], 0)).toBe('0 s');
  });
});
