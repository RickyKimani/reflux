import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { boxOf, drawingOf, linesOf, namesOf, placedWhole, touching } from '../src/lib/diagram';
import { besideRecent, byLevel, copyName, examples, starters, wholeRows } from '../src/lib/examples';
import { phases } from '../src/lib/sketch';
import { clashes, faults, untoldOf } from './drawn';
import { root } from './root';

// The examples that ship (M15's criterion 7). service/examples_test.v loads
// and solves each and writes src/lib/examples.json; here, how each is drawn.

const files = readdirSync(join(root, 'examples')).filter((f) => f.endsWith('.toml'));

describe('the examples', () => {
  it('are the files in examples/, each once', () => {
    expect(examples.map((e) => e.file).toSorted()).toEqual(files.toSorted());
    expect(new Set(examples.map((e) => e.title)).size).toBe(examples.length);
  });

  it.each(examples.map((e) => [e.file, e] as const))(
    '%s: its own layout, no blocks touching, every stream clear of them, every name clear of both',
    (file, e) => {
      expect(readFileSync(join(root, 'examples', file), 'utf8').split('\n')[0]).toBe(`# ${e.title}`);
      expect(placedWhole(e.sheet)).toBe(true);
      const dr = drawingOf(e.sheet);
      for (const [i, a] of dr.nodes.entries())
        for (const b of dr.nodes.slice(i + 1)) expect(touching(boxOf(a), boxOf(b)), `${a.id} and ${b.id}`).toBe(false);
      const lines = linesOf(dr);
      expect(lines.length).toBe(dr.wires.length);
      for (const l of lines) {
        expect(l.blocked, l.id).toBe(false);
        expect(faults(dr, l), l.id).toEqual([]);
      }
      expect(clashes(dr, lines, namesOf(dr, lines, untoldOf(dr)))).toEqual([]);
    },
  );

  it.each(examples.map((e) => [e.file, e] as const))('%s: a phase for every stream drawn', (_, e) => {
    const drawn = new Set(drawingOf(e.sheet).wires.map((w) => w.stream));
    expect(new Set(Object.keys(e.phases))).toEqual(drawn);
    for (const p of Object.values(e.phases)) expect(phases).toContain(p);
  });

  it('go by level, the easiest first, in their own order', () => {
    const levels = byLevel();
    expect(levels.map((l) => l.level)).toEqual(['Beginner', 'Intermediate', 'Advanced', 'Expert']);
    expect(levels.flatMap((l) => l.examples)).toEqual(examples);
    for (const l of levels) for (const e of l.examples) expect(e.level).toBe(l.level);
  });

  it('offer eight to begin with, the first ones easiest, and one of each level beside the recent files', () => {
    expect(starters.length).toBe(8);
    expect(new Set(starters).size).toBe(8);
    expect(starters.slice(0, 4).map((e) => e.level)).toEqual(Array(4).fill('Beginner'));
    expect(besideRecent.map((e) => e.level)).toEqual(['Beginner', 'Intermediate', 'Advanced', 'Expert']);
  });
});

describe('the rows shown', () => {
  it('are whole ones, one at least', () => {
    expect([1, 2, 3, 4].map((across) => wholeRows(8, across))).toEqual([8, 8, 6, 8]);
    expect(wholeRows(2, 3)).toBe(3);
  });
});

describe("a copy's name", () => {
  it("is the example's, numbered from 2 where that's taken", () => {
    expect(copyName('fridge.toml', [])).toBe('fridge.toml');
    expect(copyName('fridge.toml', ['flame.toml'])).toBe('fridge.toml');
    expect(copyName('fridge.toml', ['fridge.toml'])).toBe('fridge-2.toml');
    expect(copyName('fridge.toml', ['fridge-2.toml', 'fridge.toml', 'fridge-3.toml'])).toBe('fridge-4.toml');
  });
});
