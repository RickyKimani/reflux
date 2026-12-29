// The file's [solver] table (M13 step 17): how its recycles and specifications
// are solved. A key at its default is left out of the file.
import type { Choice, Operation, Table, Value } from './basis';
import { tableAt, text } from './basis';

export const methods: Choice[] = [
  {
    value: 'wegstein',
    label: 'Wegstein',
    note: 'Goes round each loop again and again, looking ahead from the last two passes. One too slow for it goes on by Newton.',
  },
  {
    value: 'newton',
    label: 'Newton',
    note: 'Solves a loop and its specifications together, from the units’ own derivatives: a few steps, each longer than a pass.',
  },
  {
    value: 'broyden',
    label: 'Broyden',
    note: 'Newton’s steps, on derivatives learnt from the passes as they’re made.',
  },
  {
    value: 'direct',
    label: 'Direct substitution',
    note: 'Goes round with what the last pass gave. The slowest, and the least likely to overshoot.',
  },
];

/** What finished a block, in words: a method, or what meets specifications alone. */
export const finishedBy: Record<string, string> = {
  ...Object.fromEntries(methods.map((m) => [m.value, m.label])),
  brent: 'Brent, its one specification alone',
  nested: 'its specifications met around its converged recycles',
};

export type SolverKey = 'method' | 'tol' | 'max_iterations';
/** What the file has when it says nothing. */
export const defaults: Record<SolverKey, string> = { method: 'wegstein', tol: '1e-9', max_iterations: '100' };

const solver = (values: Table | null): Table | null => tableAt(values ?? undefined, 'solver');

/** The method the file asks for. */
export const methodOf = (values: Table | null): string => text(solver(values)?.method) || defaults.method;
/** A number as the file has it, '' where it's the default. */
export const settingOf = (values: Table | null, key: SolverKey): string => text(solver(values)?.[key]);
/** The streams the file says to tear, whatever the search would choose. */
export const tearsOf = (values: Table | null): string[] => {
  const t = solver(values)?.tears;
  return Array.isArray(t) ? t.map(text) : [];
};

/**
 * The edits that give a setting what's typed, or put it back to the default: with
 * nothing else in the table, the table goes too. Or why it can't be that.
 */
export function solverOps(values: Table | null, key: SolverKey, typed: string): { ops: Operation[] } | { why: string } {
  const t = solver(values);
  const s = typed.trim();
  const plain = s === '' || s === defaults[key] || Number(s) === Number(defaults[key]);
  if (plain) {
    if (!t || t[key] === undefined) return { ops: [] };
    const alone = Object.keys(t).length === 1;
    return { ops: [{ op: 'remove', key: alone ? ['solver'] : ['solver', key] }] };
  }
  let value: Value = s;
  if (key !== 'method') {
    const n = Number(s);
    if (key === 'tol' && !(n > 0 && n < 1)) return { why: 'A part of 1, above zero: 1e-9, say.' };
    if (key === 'max_iterations' && !(Number.isInteger(n) && n >= 1)) return { why: 'A whole number, 1 or more.' };
    value = n;
  }
  return { ops: [{ op: 'set', key: ['solver', key], value }] };
}
