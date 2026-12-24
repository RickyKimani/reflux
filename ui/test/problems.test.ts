import { describe, expect, it } from 'vitest';
import { fromDiagnostics, fromReport, sorted, step, type Problem } from '../src/lib/problems';

const p = (uri: string, line: number | null, message = `${uri}:${line}`): Problem => ({
  uri,
  severity: 'error',
  message,
  line,
  character: 0,
  unit: '',
  source: 'file',
});

describe('problems', () => {
  it('come from diagnostics with their unit', () => {
    const d = {
      range: { start: { line: 28, character: 11 }, end: { line: 28, character: 18 } },
      severity: 1,
      message: 'no unit Q',
    };
    const w = { ...d, severity: 2, message: 'w' };
    const i = { ...d, severity: 3, message: 'i' };
    // Still to do, not a note of the same severity (docs/service.md).
    const u = { ...i, code: 'unfinished', message: 'port in is open' };
    const ps = fromDiagnostics('a', [d, w, i, u], (line) => (line === 28 ? 'cooler' : ''));
    expect(ps.map((x) => [x.severity, x.unit, x.line, x.character])).toEqual([
      ['error', 'cooler', 28, 11],
      ['warning', 'cooler', 28, 11],
      ['info', 'cooler', 28, 11],
      ['unfinished', 'cooler', 28, 11],
    ]);
  });
  it("come from a report: its error at its line or its unit's, and each warning", () => {
    const lineOf = (n: string) => ({ drum: 30, cooler: 24 })[n] ?? null;
    const ps = fromReport(
      'a',
      {
        error: { unit: 'drum', message: 'failed', line: 0 },
        units: [
          { name: 'cooler', warnings: ['w1', 'w2'] },
          { name: 'drum', warnings: [] },
        ],
      },
      lineOf,
    );
    expect(ps.map((x) => [x.severity, x.unit, x.line, x.message])).toEqual([
      ['error', 'drum', 30, 'failed'],
      ['warning', 'cooler', 24, 'w1'],
      ['warning', 'cooler', 24, 'w2'],
    ]);
    expect(fromReport('a', { error: { unit: '', message: 'bad', line: 7 }, units: [] }, lineOf)[0]?.line).toBe(6);
    expect(fromReport('a', { error: { unit: '', message: 'bad', line: 0 }, units: [] }, lineOf)[0]?.line).toBeNull();
    expect(fromReport('a', { error: null, units: [] }, lineOf)).toEqual([]);
  });
  it("sort by the files' order, then by line and column, no line last", () => {
    const list = [
      p('b', 1),
      p('a', null),
      p('a', 9),
      { ...p('a', 9), character: 2, message: 'later' },
      p('a', 2),
      p('c', 0),
    ];
    expect(sorted(list, ['a', 'b']).map((x) => x.message)).toEqual(['a:2', 'a:9', 'later', 'a:null', 'b:1', 'c:0']);
  });
});

describe('F8', () => {
  const uris = ['a', 'b'];
  const list = sorted([p('a', 3), p('a', 10), p('b', 0)], uris);
  it('goes from the cursor to the next problem, round the end', () => {
    expect(step(list, null, { uri: 'a', line: 0 }, 1, uris)).toBe(0);
    expect(step(list, null, { uri: 'a', line: 3 }, 1, uris)).toBe(1);
    expect(step(list, null, { uri: 'a', line: 50 }, 1, uris)).toBe(2);
    expect(step(list, null, { uri: 'b', line: 5 }, 1, uris)).toBe(0);
  });
  it('goes back with Shift+F8, round the start', () => {
    expect(step(list, null, { uri: 'a', line: 10 }, -1, uris)).toBe(0);
    expect(step(list, null, { uri: 'b', line: 3 }, -1, uris)).toBe(2);
    expect(step(list, null, { uri: 'a', line: 0 }, -1, uris)).toBe(2);
  });
  it('steps on from the last problem gone to, two on one line included', () => {
    const two = sorted([p('a', 3, 'x'), p('a', 3, 'y'), p('a', 4)], uris);
    expect(step(two, two[0] ?? null, { uri: 'a', line: 3 }, 1, uris)).toBe(1);
    expect(step(two, two[1] ?? null, { uri: 'a', line: 3 }, 1, uris)).toBe(2);
    expect(step(two, two[2] ?? null, null, 1, uris)).toBe(0);
    expect(step(two, two[0] ?? null, null, -1, uris)).toBe(2);
  });
  it('starts at an end with nowhere to start from, and has nothing to go to with none', () => {
    expect(step(list, null, null, 1, uris)).toBe(0);
    expect(step(list, null, null, -1, uris)).toBe(2);
    expect(step([], null, null, 1, uris)).toBe(-1);
    expect(step(list, p('z', 1), null, 1, uris)).toBe(0);
  });
  it('take a severity and a source: warnings, information, the file, the solve', () => {
    const r = { start: { line: 0, character: 0 }, end: { line: 0, character: 1 } };
    const ps = fromDiagnostics(
      'u',
      [1, 2, 3, 4, undefined].map((severity) => ({ range: r, severity, message: 'm' })),
      () => '',
    );
    expect(ps.map((x) => x.severity)).toEqual(['error', 'warning', 'info', 'info', 'error']);
    expect(ps.every((x) => x.source === 'file')).toBe(true);
    const s = fromReport(
      'u',
      { error: { unit: 'a', message: 'e', line: 0 }, units: [{ name: 'b', warnings: ['w'] }] },
      () => 3,
    );
    expect(s.map((x) => `${x.severity} ${x.source}`)).toEqual(['error solve', 'warning solve']);
  });
  it('still to do in a unit says what to do, whose it is and where its form goes', () => {
    const range = { start: { line: 8, character: 2 }, end: { line: 8, character: 9 } };
    const data = { unit: 'x1', key: 'efficiency', one_of: [] };
    const [todo, plain] = fromDiagnostics(
      'u',
      [
        { range, severity: 3, message: 'needs efficiency', data },
        { range, severity: 1, message: 'wrong' },
      ],
      () => 'of the line',
      (l, m) => `${l.unit} ${l.key}: ${m}`,
    );
    expect(todo).toMatchObject({ message: 'x1 efficiency: needs efficiency', unit: 'x1', key: 'efficiency', line: 8 });
    expect(plain).toMatchObject({ message: 'wrong', unit: 'of the line', severity: 'error' });
    expect(plain).not.toHaveProperty('key');
    // Without words for it, the file's; without a unit's name, the line's.
    const [bare] = fromDiagnostics('u', [{ range, severity: 3, message: 'm', data: { ...data, unit: '' } }], () => 'l');
    expect(bare).toMatchObject({ message: 'm', unit: 'l' });
  });
  it('sort on a line by character, and keep the order of equals', () => {
    const at = (c: number, m: string): Problem => ({ ...p('a', 1, m), character: c });
    expect(sorted([at(9, 'late'), at(2, 'early')], ['a']).map((x) => x.message)).toEqual(['early', 'late']);
    const same = ['one', 'two', 'three', 'four'].map((m) => at(0, m));
    expect(sorted(same, ['a']).map((x) => x.message)).toEqual(['one', 'two', 'three', 'four']);
  });
  it("F8 from a file's line goes on to a file not listed, which comes last", () => {
    const list = [p('a', 2), p('z', 0)];
    expect(step(list, null, { uri: 'a', line: 5 }, 1, ['a'])).toBe(1);
  });
});
