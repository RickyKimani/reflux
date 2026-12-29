import { describe, expect, it } from 'vitest';
import { inUnits } from '../src/lib/said';

describe("a run's messages in the units shown", () => {
  it('puts each where the report has it, and leaves the rest', () => {
    const answer = {
      report: {
        name: '',
        error: { reason: 'an outlet at 11000000 Pa', line: 3 },
        units: [{ warnings: ['at 300 K', 'as it was', 'at 300 K'] }, { warnings: [] }],
        none: null,
        ok: true,
      },
      tables: [{ name: 'at 300 K' }],
      said: { 'an outlet at 11000000 Pa': 'an outlet at 110 bar', 'at 300 K': 'at 26.85 degC' },
    };
    expect(inUnits(answer)).toBe(answer);
    expect(answer.report).toEqual({
      name: '',
      error: { reason: 'an outlet at 110 bar', line: 3 },
      units: [{ warnings: ['at 26.85 degC', 'as it was', 'at 26.85 degC'] }, { warnings: [] }],
      none: null,
      ok: true,
    });
    expect(answer.tables).toEqual([{ name: 'at 300 K' }]);
  });
  it('leaves an answer with nothing to say in other units', () => {
    for (const a of [null, undefined, 5, 'at 300 K', [], { report: { reason: 'at 300 K' } }, { said: null }])
      expect(inUnits(structuredClone(a))).toEqual(a);
  });
});
