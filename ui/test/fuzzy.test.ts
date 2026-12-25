import { describe, expect, it } from 'vitest';
import { match, rank } from '../src/lib/fuzzy';

describe('match', () => {
  it('finds the letters in order, case ignored, or nothing', () => {
    expect(match('cool', 'cooler')?.at).toEqual([0, 1, 2, 3]);
    expect(match('COOL', 'cooler')).not.toBeNull();
    expect(match('lc', 'cooler')).toBeNull();
    expect(match('x', 'cooler')).toBeNull();
  });
  it('matches everything to an empty query', () => {
    expect(match('', 'cooler')).toEqual({ score: 0, at: [] });
    expect(match('  ', 'cooler')).toEqual({ score: 0, at: [] });
  });
  it('takes a letter at a word start over an earlier one inside a word', () => {
    // "sa" in "Save as": S, then the a of "as", not the a of "Save".
    expect(match('sa', 'Save as')?.at).toEqual([0, 1]);
    expect(match('sas', 'Save as…')?.at).toEqual([0, 5, 6]);
    expect(match('np', 'Next problem')?.at).toEqual([0, 5]);
  });
  it('sees word starts at punctuation and in camelCase', () => {
    expect(match('lt', 'let down')?.at).toEqual([0, 2]);
    expect(match('ld', 'let down')?.at).toEqual([0, 4]);
    expect(match('mf', 'molarFlow')?.at).toEqual([0, 5]);
  });
  it('skips spaces in the query', () => {
    expect(match('n p', 'Next problem')?.at).toEqual([0, 5]);
  });
});

describe('rank', () => {
  const names = ['Previous problem', 'Next problem', 'problem', 'Open…', 'pump'];
  it('puts a prefix first, then a substring, then a scatter', () => {
    const r = rank('pro', names, (x) => x).map((x) => x.item);
    expect(r[0]).toBe('problem');
    expect(r.slice(1, 3).sort()).toEqual(['Next problem', 'Previous problem']);
    expect(r).not.toContain('pump');
  });
  it('prefers the shorter name of two equal matches', () => {
    expect(rank('p', ['pump', 'problem'], (x) => x)[0]?.item).toBe('pump');
  });
  it('keeps the given order for an empty query', () => {
    expect(rank('', names, (x) => x).map((x) => x.item)).toEqual(names);
  });
  it('keeps the given order between equal scores', () => {
    expect(rank('a', ['ab', 'ac'], (x) => x).map((x) => x.item)).toEqual(['ab', 'ac']);
  });
  // Each worked by hand: a substring scores 1000, less where it starts, 500
  // more at the start, 200 more at a word's start; letters in order score 30
  // at a word's start, 20 next to the last, 1 else; each less the name's length.
  it('scores each kind of match as worked by hand', () => {
    const cases: [string, string, number, number[]][] = [
      ['mix', 'mixer', 1000 + 500 + 200 - 5, [0, 1, 2]],
      ['cool', 'unit cooler', 1000 - 5 + 200 - 11, [5, 6, 7, 8]],
      ['ool', 'cooler', 1000 - 1 - 6, [1, 2, 3]],
      ['bc', 'ABC xbc', 1000 - 1 - 7, [1, 2]], // B follows a capital: no word's start
      ['fd', 'flash drum', 30 + 30 - 10, [0, 6]],
      ['f d', 'flash drum', 30 + 30 - 10, [0, 6]],
      ['fls', 'flash', 30 + 20 + 1 - 5, [0, 1, 3]],
      ['sp', 'saveAsPath', 1000 - 5 - 10, [5, 6]], // a substring after a capital: no word's start
      ['ap', 'saveAsPath', 30 + 30 - 10, [4, 6]], // camel case: A and P start words, before the first a
      ['du', 'add drum unit', 30 + 30 - 13, [4, 9]], // word starts preferred to earlier letters
      ['fs', 'flashes', 30 + 1 - 7, [0, 3]], // the first, where no word starts
      ['fll', 'flal', 30 + 20 + 1 - 4, [0, 1, 3]], // each letter after the last
    ];
    for (const [q, name, score, at] of cases) expect(match(q, name), `${q} in ${name}`).toEqual({ score, at });
  });
});
