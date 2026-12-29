import { describe, expect, it } from 'vitest';
import type { DocumentSymbol } from '../src/lib/lsp';
import type { Table } from '../src/lib/basis';
import { defaults, finishedBy, methodOf, methods, settingOf, solverOps, tearsOf } from '../src/lib/solver';
import { solverMethod } from '../src/lib/tree';

const file = (solver?: Table): Table => (solver ? { format: 10, solver } : { format: 10 });

describe("the file's solver", () => {
  it('has the methods the file takes, each with when it suits', () => {
    expect(methods.map((m) => m.value)).toEqual(['wegstein', 'newton', 'broyden', 'direct']);
    expect(methods.every((m) => m.label !== '' && m.note.endsWith('.'))).toBe(true);
    expect(methods.some((m) => m.value === defaults.method)).toBe(true);
  });
  it('is at its defaults where the file says nothing', () => {
    for (const v of [null, file(), file({})]) {
      expect(methodOf(v)).toBe('wegstein');
      expect(settingOf(v, 'tol')).toBe('');
      expect(settingOf(v, 'max_iterations')).toBe('');
      expect(tearsOf(v)).toEqual([]);
    }
    const v = file({ method: 'newton', tol: 1e-11, max_iterations: 40, tears: ['back', 'mixed'] });
    expect(methodOf(v)).toBe('newton');
    expect(settingOf(v, 'tol')).toBe('1e-11');
    expect(settingOf(v, 'max_iterations')).toBe('40');
    expect(tearsOf(v)).toEqual(['back', 'mixed']);
    expect(tearsOf(file({ tears: 'back' }))).toEqual([]);
  });
  it('writes what is typed, a number as a number', () => {
    const set = (key: string, value: unknown) => ({ ops: [{ op: 'set', key: ['solver', key], value }] });
    expect(solverOps(file(), 'method', 'newton')).toEqual(set('method', 'newton'));
    expect(solverOps(null, 'tol', ' 1e-12 ')).toEqual(set('tol', 1e-12));
    expect(solverOps(file({ tol: 1e-6 }), 'max_iterations', '250')).toEqual(set('max_iterations', 250));
    expect(solverOps(file(), 'max_iterations', '1')).toEqual(set('max_iterations', 1));
  });
  it('takes a setting out where it is the default, and the table with the last of them', () => {
    const remove = (...key: string[]) => ({ ops: [{ op: 'remove', key }] });
    const two = file({ method: 'newton', tol: 1e-11 });
    expect(solverOps(two, 'method', 'wegstein')).toEqual(remove('solver', 'method'));
    for (const typed of ['', '  ', '1e-9', '0.000000001', '1.0e-9'])
      expect(solverOps(two, 'tol', typed)).toEqual(remove('solver', 'tol'));
    expect(solverOps(file({ method: 'newton' }), 'method', 'wegstein')).toEqual(remove('solver'));
    expect(solverOps(file({ max_iterations: 5 }), 'max_iterations', '100')).toEqual(remove('solver'));
    // Nothing there to take out.
    expect(solverOps(file(), 'tol', '1e-9')).toEqual({ ops: [] });
    expect(solverOps(two, 'max_iterations', '')).toEqual({ ops: [] });
    expect(solverOps(null, 'method', 'wegstein')).toEqual({ ops: [] });
  });
  it('says why a number cannot be one', () => {
    for (const typed of ['0', '-1e-9', '1', '2', 'small', '1e-9 mol/s'])
      expect(solverOps(file(), 'tol', typed)).toEqual({ why: 'A part of 1, above zero: 1e-9, say.' });
    for (const typed of ['0', '-3', '2.5', 'many'])
      expect(solverOps(file(), 'max_iterations', typed)).toEqual({ why: 'A whole number, 1 or more.' });
  });
  it('says what finished a block, in words', () => {
    expect(finishedBy.newton).toBe('Newton');
    expect(finishedBy.direct).toBe('Direct substitution');
    expect(finishedBy.brent).toBe('Brent, its one specification alone');
    expect(finishedBy.nested).toBe('its specifications met around its converged recycles');
    expect(Object.keys(finishedBy).sort()).toEqual(['brent', 'broyden', 'direct', 'nested', 'newton', 'wegstein']);
  });
  it('is named in the tree by the text it has now', () => {
    const at = (line: number, from = line) => ({
      start: { line: from, character: 0 },
      end: { line, character: 9 },
    });
    const outline = (lines: string[]): DocumentSymbol[] => {
      const k = lines.findIndex((l) => l.startsWith('method'));
      const children = k < 0 ? [] : [{ name: 'method', kind: 7, range: at(k), selectionRange: at(k) }];
      const table = {
        name: 'solver',
        kind: 19,
        range: at(lines.length - 1, 0),
        selectionRange: at(0),
        children,
      };
      return [{ name: 'Basis', kind: 3, range: table.range, selectionRange: table.range, children: [table] }];
    };
    const said = (...lines: string[]) => solverMethod(lines.join('\n'), outline(lines));
    expect(said('[solver]', 'method = "newton"')).toBe('Newton');
    expect(said('[solver]', "method = 'direct'")).toBe('Direct substitution');
    expect(said('[solver]', 'method="newton"')).toBe('Newton');
    expect(said('[solver]', 'method =   "newton"')).toBe('Newton');
    expect(said('[solver]', 'tol = 1e-9')).toBe('Wegstein');
    // One it doesn't know is as it's written: the text's own error says the rest.
    expect(said('[solver]', 'method = "newtn"')).toBe('newtn');
    expect(solverMethod('', [])).toBe('Wegstein');
    // Another table's method is not its, nor another of its settings.
    const row = (name: string, k: number): DocumentSymbol => ({ name, kind: 7, range: at(k), selectionRange: at(k) });
    const table = (name: string, from: number, to: number, children: DocumentSymbol[]): DocumentSymbol => ({
      name,
      kind: 19,
      range: at(to, from),
      selectionRange: at(from),
      children,
    });
    const lines = ['[transport]', 'method = "x"', '[solver]', 'tears = "y"', 'method = "newton"'];
    const both = [
      table('transport', 0, 1, [row('method', 1)]),
      table('solver', 2, 4, [row('tears', 3), row('method', 4)]),
    ];
    const basis = [{ name: 'Basis', kind: 3, range: at(4, 0), selectionRange: at(0), children: both }];
    expect(solverMethod(lines.join('\n'), basis)).toBe('Newton');
  });
});
