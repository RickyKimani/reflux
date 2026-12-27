import { describe, expect, it } from 'vitest';
import {
  finished,
  putIn,
  scopeFinishes,
  spelt,
  typedAt,
  variableFinishes,
  variableLabel,
  type Scope,
  type Variable,
} from '../src/lib/naming';
import { must } from './must';

// Naming a variable in an expression as it's typed (M15's D9).
const scope = (name: string, what: Scope['what'] = 'stream', type = ''): Scope => ({ name, what, type });
const variable = (text: string, words = ''): Variable => ({
  name: '',
  component: '',
  text,
  words,
  shown: { value: null, unit: '' },
  why: '',
});

describe('what is being typed at the caret', () => {
  it("is a scope's name, then a variable of it past the point", () => {
    expect(typedAt('prod', 4)).toEqual({ start: 0, end: 4, of: null, text: 'prod' });
    expect(typedAt('product.', 8)).toEqual({ start: 0, end: 8, of: 'product', text: '' });
    expect(typedAt('product.n[C3', 12)).toEqual({ start: 0, end: 12, of: 'product', text: 'n[C3' });
    expect(typedAt("'let down'.T", 12)).toEqual({ start: 0, end: 12, of: 'let down', text: 'T' });
    expect(typedAt("'let do", 7)).toEqual({ start: 0, end: 7, of: null, text: "'let do" });
  });
  it('is the one the caret is in or just after, up to the caret', () => {
    const text = 'gas.F / feed.F + drum';
    expect(typedAt(text, 5)).toMatchObject({ of: 'gas', text: 'F' });
    expect(typedAt(text, 2)).toEqual({ start: 0, end: 5, of: null, text: 'ga' });
    // At the point's place, still the name.
    expect(typedAt(text, 3)).toMatchObject({ of: null, text: 'gas' });
    expect(typedAt(text, 4)).toMatchObject({ of: 'gas', text: '' });
    expect(typedAt(text, 13)).toEqual({ start: 8, end: 14, of: 'feed', text: '' });
    expect(typedAt(text, 21)).toEqual({ start: 17, end: 21, of: null, text: 'drum' });
  });
  it("is nothing before a name, between two, or in a number's unit", () => {
    expect(typedAt('gas.F / feed.F', 0)).toBeNull();
    expect(typedAt('gas.F / feed.F', 7)).toBeNull();
    expect(typedAt('gas.F / feed.F', 8)).toBeNull();
    expect(typedAt('5 bar', 5)).toBeNull();
    expect(typedAt('2.bar', 5)).toBeNull();
    expect(typedAt('1e5', 2)).toBeNull();
    expect(typedAt('', 0)).toBeNull();
    // A name whose point isn't typed has no variable, its caret at its end or past none.
    expect(typedAt('gas + b.T', 3)).toEqual({ start: 0, end: 3, of: null, text: 'gas' });
    // A name after a number and a sign is one.
    expect(typedAt('5 * gas', 7)).toMatchObject({ text: 'gas' });
  });
});

describe('what could finish it', () => {
  const scopes = [scope('feed'), scope('flash gas'), scope('gas'), scope('gas cooler', 'unit', 'heat_exchanger')];
  it('is the scopes that begin with it, then those that hold it', () => {
    expect(scopeFinishes(must(typedAt('GA', 2)), scopes)).toEqual([
      { text: 'gas.', words: 'stream', more: true },
      { text: "'gas cooler'.", words: 'heat exchanger', more: true },
      { text: "'flash gas'.", words: 'stream', more: true },
    ]);
    expect(scopeFinishes(must(typedAt("'flash", 6)), scopes).map((f) => f.text)).toEqual(["'flash gas'."]);
    expect(scopeFinishes(must(typedAt("'", 1)), scopes)).toEqual([]);
    expect(scopeFinishes(must(typedAt('gas.', 4)), scopes)).toEqual([]);
    expect(scopeFinishes(must(typedAt('gas.T', 5)), [scope('T')])).toEqual([]);
    expect(scopeFinishes(must(typedAt('zz', 2)), scopes)).toEqual([]);
  });
  it('is eight at most', () => {
    const many = Array.from({ length: 12 }, (_, i) => scope(`s${i}`));
    expect(scopeFinishes(must(typedAt('s', 1)), many).map((f) => f.text)).toEqual(
      many.slice(0, 8).map((s) => `${s.name}.`),
    );
  });
  it("is a scope's variables, as the service spells them", () => {
    const of = [
      variable("'let down'.T", 'the temperature of let down'),
      variable("'let down'.n[CH4]", 'methane'),
      variable("'let down'.n[C3H8]", 'propane'),
      variable("'let down'.y[CH4]"),
    ];
    const at = (text: string) => variableFinishes(must(typedAt(text, text.length)), of);
    expect(at("'let down'.").map((f) => f.text)).toEqual(of.map((v) => v.text));
    expect(at("'let down'.N[c")).toEqual([
      { text: "'let down'.n[CH4]", words: 'methane', more: false },
      { text: "'let down'.n[C3H8]", words: 'propane', more: false },
    ]);
    // A compound's name alone finds each variable of it.
    expect(at("'let down'.CH4").map((f) => f.text)).toEqual(["'let down'.n[CH4]", "'let down'.y[CH4]"]);
    expect(at("'let down'.z")).toEqual([]);
    // One whole already offers nothing; one still short of it does.
    expect(at("'let down'.y[CH4]")).toEqual([]);
    expect(at("'let down'.y[").map((f) => f.text)).toEqual(["'let down'.y[CH4]"]);
    expect(at('let')).toEqual([]);
    // Though a variable were spelt as the scope is.
    expect(variableFinishes(must(typedAt('T', 1)), [variable('gas.T')])).toEqual([]);
  });
  it('is still offered when another holds it too', () => {
    const of = [variable('a.T'), variable('a.T2')];
    expect(variableFinishes(must(typedAt('a.T', 3)), of)).toHaveLength(2);
  });
  it('goes in place of what was typed, the caret after it', () => {
    const text = 'gas.F / fe';
    const t = must(typedAt(text, text.length));
    expect(finished(text, t, { text: 'feed.', words: '', more: true })).toEqual({ text: 'gas.F / feed.', caret: 13 });
    const mid = 'pro + gas.F';
    expect(finished(mid, must(typedAt(mid, 3)), { text: 'product.', words: '', more: true })).toEqual({
      text: 'product. + gas.F',
      caret: 8,
    });
  });
});

describe('a variable chosen from the list', () => {
  it("takes the place of one that's there alone, or of nothing", () => {
    for (const was of ['', '  ', 'gas.F', " 'let down'.n[CH4] ", '\tgas.n[ CH4 ]  '])
      expect(putIn(was, was.length, 'a.T'), was).toEqual({ text: 'a.T', caret: 3 });
  });
  it('else goes in where the caret was, apart from what it follows', () => {
    expect(putIn('gas.F / ', 8, 'a.T')).toEqual({ text: 'gas.F / a.T', caret: 11 });
    expect(putIn('gas.F /', 7, 'a.T')).toEqual({ text: 'gas.F /a.T', caret: 10 });
    expect(putIn('gas.F + b.T', 5, 'a.T')).toEqual({ text: 'gas.F a.T + b.T', caret: 9 });
    expect(putIn('b.n[X] * 2', 6, 'a.T')).toEqual({ text: 'b.n[X] a.T * 2', caret: 10 });
    expect(putIn('2 * (b.T)', 4, 'a.T')).toEqual({ text: '2 * a.T (b.T)', caret: 7 });
    // A sign before the only one is kept.
    expect(putIn('-', 1, 'a.T')).toEqual({ text: '-a.T', caret: 4 });
    expect(putIn('-b.duty', 0, 'a.T').text).toBe('a.T-b.duty');
    expect(putIn('b.T + ', 0, 'a.T').text).toBe('a.T b.T + ');
    expect(putIn('b', 1, 'a.T').text).toBe('b a.T');
    expect(putIn('2*gas.F', 7, 'a.T').text).toBe('2*gas.F a.T');
    expect(putIn('gas.F*2', 7, 'a.T').text).toBe('gas.F*2 a.T');
  });
});

describe('names', () => {
  it('are in quotes where they are not one word', () => {
    expect(['gas', '_a1', 'let down', '2nd', 'a-b', ''].map(spelt)).toEqual([
      'gas',
      '_a1',
      "'let down'",
      "'2nd'",
      "'a-b'",
      "''",
    ]);
  });
  it('of variables have words, one without them its own name', () => {
    expect(
      ['T', 'P', 'F', 'h', 'vf', 'n', 'y', 'duty', 'work', 'condenser', 'reboiler', 'Q'].map(variableLabel),
    ).toEqual([
      'Temperature',
      'Pressure',
      'Molar flow',
      'Molar enthalpy',
      'Vapour fraction',
      'A component’s molar flow',
      'A component’s mole fraction',
      'Heat added',
      'Work put in',
      'Condenser’s heat',
      'Reboiler’s heat',
      'Q',
    ]);
  });
});
