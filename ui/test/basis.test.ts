import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  alphas,
  bases,
  constantColumns,
  constantUnit,
  cubics,
  drivings,
  equations,
  families,
  laws,
  liquids,
  mixings,
  pers,
  vapours,
  waters,
  addCompound,
  constant,
  familyEdits,
  familyOf,
  fileName,
  isUnknown,
  moveCompound,
  removeCompound,
  setModelKey,
  setReactionKey,
  formatNeeded,
  lawEdits,
  missingPairs,
  newReaction,
  notIn,
  orderKey,
  pairKeys,
  pairList,
  pairMatrix,
  reactionsOf,
  reactorSets,
  setPair,
  shownConstant,
  componentNames,
  tableAt,
  text,
  toggleReaction,
  withFormat,
  writtenOut,
  type Compound,
  type Operation,
  type PairReport,
  type Table,
  type Unknown,
} from '../src/lib/basis';
import { setNamed } from '../src/lib/units';
import { root } from './root';

const compound = (name: string, formula: string, cas: string, as?: string): Compound =>
  ({
    name,
    formula,
    cas,
    structure: formula,
    smiles: '',
    synonyms: [],
    constants: [],
    coverage: [],
    file: '',
    ...(as ? { as } : {}),
  }) as unknown as Compound;

describe('the values', () => {
  it('are read by path, a table or nothing', () => {
    const v: Table = { a: { b: { c: 1 } }, x: [1], s: 's' };
    expect(tableAt(v, 'a', 'b')).toEqual({ c: 1 });
    expect(tableAt(v, 'x')).toBeNull();
    expect(tableAt(v, 's')).toBeNull();
    expect(tableAt(v, 'a', 'missing')).toBeNull();
    expect(tableAt(undefined, 'a')).toBeNull();
    // Through a null or an array, never into it.
    expect(tableAt({ a: null }, 'a', 'b')).toBeNull();
    expect(tableAt({ a: [{ b: {} }] }, 'a', '0', 'b')).toBeNull();
    expect(tableAt({ a: [{ b: 1 }] }, 'a', '0')).toBeNull();
    // Only a table's own keys: no prototype is a table of the file's.
    expect(tableAt({ unit: {} }, 'unit', 'constructor', 'prototype')).toBeNull();
    expect(tableAt({ a: 's' }, 'a', 'constructor', 'prototype')).toBeNull();
    expect(tableAt({ unit: { constructor: { type: 'heater' } } }, 'unit', 'constructor')).toEqual({ type: 'heater' });
  });
  it('give text of a string, a number or a boolean, and nothing of a table', () => {
    expect(text('x')).toBe('x');
    expect(text(2.5)).toBe('2.5');
    expect(text(false)).toBe('false');
    expect(text(null)).toBe('');
    expect(text(undefined)).toBe('');
    expect(text({ a: 1 })).toBe('');
    expect(text([1])).toBe('');
  });
});

describe('the Components editor', () => {
  it("names the file's components from its values alone", () => {
    expect(componentNames({ components: { names: ['methane', 'mystery', 'n-butane'] } })).toEqual([
      'methane',
      'mystery',
      'n-butane',
    ]);
    expect(componentNames({ components: { names: ['methane', '', 3] } })).toEqual(['methane']);
    expect(componentNames({ components: { names: 'methane' } })).toEqual([]);
    expect(componentNames({ components: {} })).toEqual([]);
    expect(componentNames({})).toEqual([]);
    expect(componentNames(null)).toEqual([]);
  });

  // The service sends each constant in SI and as the session's set shows it.
  const k = (name: string, value: number | null, unit: string, shown: number | null, shownUnit: string) => ({
    name,
    value,
    unit,
    shown: { value: shown, unit: shownUnit },
    source: '',
  });
  it("shows a constant as the session's set does, the molar mass in g/mol", () => {
    expect(shownConstant(k('Tc', 647.14, 'K', 373.99, 'degC'))).toEqual({ text: '373.99', unit: '°C' });
    expect(shownConstant(k('Tc', 647.14, 'K', 1164.852, 'R'))).toEqual({ text: '1164.9', unit: 'R' });
    expect(shownConstant(k('Pc', 22064000, 'Pa', 3200.1, 'psia'))).toEqual({ text: '3200.1', unit: 'psia' });
    expect(shownConstant(k('molar mass', 0.018015, 'kg/mol', 18.015, 'g/mol'))).toEqual({
      text: '18.015',
      unit: 'g/mol',
    });
    expect(shownConstant(k('omega', 0.344, '', 0.344, ''))).toEqual({ text: '0.3440', unit: '' });
  });
  it('shows a missing constant as a dash, its unit still', () => {
    expect(shownConstant(k('Tc', null, 'K', null, 'degC'))).toEqual({ text: '—', unit: '°C' });
    expect(shownConstant(k('molar mass', null, 'kg/mol', null, 'g/mol'))).toEqual({ text: '—', unit: 'g/mol' });
    expect(shownConstant(undefined)).toEqual({ text: '—', unit: '' });
  });
  it("heads each constant's column with its set's unit", () => {
    const own = { ...setNamed('SI', []).units, temperature: 'R', pressure: 'psia' };
    expect(constantColumns.map((c) => constantUnit(c, own))).toEqual(['g/mol', 'R', 'psia', '']);
    expect(constantColumns.map((c) => constantUnit(c, setNamed('engineering', []).units))).toEqual([
      'g/mol',
      '°C',
      'bar',
      '',
    ]);
  });
  it('knows a compound found from a name not found', () => {
    expect(isUnknown({ as: 'x', why: 'no compound x' })).toBe(true);
    expect(isUnknown(compound('Water', 'H2O', '7732-18-5'))).toBe(false);
  });
  it('finds a constant by its name', () => {
    const c = {
      ...compound('Water', 'H2O', '7732-18-5'),
      constants: [k('Tc', 647.1, 'K', 647.1, 'K'), k('Pc', 2.2e7, 'Pa', 2.2e7, 'Pa')],
    } as Compound;
    expect(constant(c, 'Pc')?.value).toBe(2.2e7);
    expect(constant(c, 'Tc')?.value).toBe(647.1);
    expect(constant(c, 'omega')).toBeUndefined();
  });
  it('adds, moves and removes a compound by the compound operation', () => {
    expect(addCompound('water')).toEqual([{ op: 'compound', add: 'water' }]);
    expect(moveCompound('water', 2)).toEqual([{ op: 'compound', move: 'water', to: 2 }]);
    expect(removeCompound('water', true)).toEqual([{ op: 'compound', remove: 'water', uses: true }]);
    expect(removeCompound('water', false)).toEqual([{ op: 'compound', remove: 'water', uses: false }]);
  });
  it("adds a compound by the database's name in the file's lower case, unless it has capitals of its own", () => {
    expect(fileName('Carbon monoxide')).toBe('carbon monoxide');
    expect(fileName('Water')).toBe('water');
    expect(fileName('N,N-Dimethylformamide')).toBe('N,N-Dimethylformamide');
    expect(fileName('')).toBe('');
  });
  it("lists only the database's matches the file doesn't have, by CAS number", () => {
    const water = compound('Water', 'H2O', '7732-18-5');
    const methanol = compound('Methanol', 'CH4O', '67-56-1');
    const own: (Compound | Unknown)[] = [
      compound('Water', 'H2O', '7732-18-5', 'water'),
      { as: 'unobtainium', why: 'not found' },
    ];
    expect(notIn([water, methanol], own)).toEqual([methanol]);
  });
});

describe('the Models editor', () => {
  it('knows the family of a model table', () => {
    expect(familyOf(null)).toBe('eos');
    expect(familyOf({ equation: 'PR' })).toBe('eos');
    expect(familyOf({ equation: 'PC-SAFT' })).toBe('eos');
    expect(familyOf({ liquid: 'NRTL' })).toBe('activity');
    expect(familyOf({ equation: 'SRK', liquid: 'NRTL', mixing: 'MHV2' })).toBe('mixing');
    expect(familyOf({ equation: 'IAPWS-95' })).toBe('water');
    expect(familyOf({ equation: 'IF97' })).toBe('water');
    // A table with neither is a cubic's default, and an equation with a
    // liquid but no mixing rule the equation's.
    expect(familyOf({})).toBe('eos');
    expect(familyOf({ equation: 'PR', liquid: 'NRTL' })).toBe('eos');
  });
  it("moves a model to another family, the other's keys out and the last edit pruning", () => {
    const eos = familyEdits(['model'], { liquid: 'UNIQUAC', vapour: 'PR' }, 'eos');
    expect(eos).toEqual([
      { op: 'set', key: ['model', 'liquid'], value: null },
      { op: 'set', key: ['model', 'mixing'], value: null },
      { op: 'set', key: ['model', 'equation'], value: 'PR', prune: true },
    ]);
    expect(familyEdits(['model', 'hot'], { equation: 'PR' }, 'activity').at(-1)).toEqual({
      op: 'set',
      key: ['model', 'hot', 'liquid'],
      value: 'NRTL',
      prune: true,
    });
    expect(familyEdits(['model'], { equation: 'LKP' }, 'mixing')[0]).toEqual({
      op: 'set',
      key: ['model', 'equation'],
      value: 'SRK',
    });
    expect(familyEdits(['model'], { equation: 'PR', liquid: 'UNIQUAC' }, 'mixing').map((o) => o.value)).toEqual([
      'PR',
      'UNIQUAC',
      'MHV2',
    ]);
    expect(familyEdits(['model'], { equation: 'IF97' }, 'eos').at(-1)?.value).toBe('PR');
    // Every family's edits whole: what it sets, what it takes out.
    expect(familyEdits(['model'], { equation: 'CPA' }, 'eos').at(-1)?.value).toBe('CPA');
    expect(familyEdits(['model'], { equation: 'PR', liquid: 'UNIQUAC' }, 'activity')).toEqual([
      { op: 'set', key: ['model', 'equation'], value: null },
      { op: 'set', key: ['model', 'mixing'], value: null },
      { op: 'set', key: ['model', 'liquid'], value: 'UNIQUAC', prune: true },
    ]);
    expect(familyEdits(['model'], { equation: 'PR', mixing: 'WS' }, 'mixing')).toEqual([
      { op: 'set', key: ['model', 'equation'], value: 'PR' },
      { op: 'set', key: ['model', 'liquid'], value: 'NRTL' },
      { op: 'set', key: ['model', 'mixing'], value: 'WS', prune: true },
    ]);
    expect(familyEdits(['model'], null, 'water')).toEqual([
      { op: 'set', key: ['model', 'liquid'], value: null },
      { op: 'set', key: ['model', 'mixing'], value: null },
      { op: 'set', key: ['model', 'equation'], value: 'IAPWS-95', prune: true },
    ]);
    for (const to of ['eos', 'activity', 'mixing', 'water'] as const) {
      const ops = familyEdits(['model'], null, to);
      expect(ops.filter((o) => o.prune).length, to).toBe(1);
      expect(ops.at(-1)?.prune, to).toBe(true);
    }
  });
  it('knows the least file format each choice needs, as the loader refuses', () => {
    expect(formatNeeded('liquid', 'NRTL')).toBe(4);
    expect(formatNeeded('liquid', null)).toBe(1);
    expect(formatNeeded('mixing', 'MHV2')).toBe(8);
    expect(formatNeeded('equation', 'IAPWS-95')).toBe(4);
    expect(formatNeeded('equation', 'IF97')).toBe(5);
    for (const e of ['LKP', 'CPA', 'PC-SAFT', 'PSRK']) expect(formatNeeded('equation', e), e).toBe(8);
    for (const e of ['PR', 'SRK', 'RK', 'vdW']) expect(formatNeeded('equation', e), e).toBe(1);
    expect(formatNeeded('alpha', 'mathias_copeman')).toBe(1);
  });
  it("raises the file's format first, and only when a choice needs it", () => {
    const ops = familyEdits(['model'], { equation: 'PR' }, 'activity');
    expect(withFormat(ops, 1)).toEqual([{ op: 'set', key: ['format'], value: 4 }, ...ops]);
    expect(withFormat(ops, 4)).toBe(ops);
    expect(withFormat(ops, 9)).toBe(ops);
    // An operation that sets nothing needs nothing: a compound added, a key removed.
    const none = [
      { op: 'compound', name: 'water' },
      { op: 'remove', key: ['model', 'equation'] },
    ] as never[];
    expect(withFormat(none, 1)).toBe(none);
    const lkp: Operation[] = [{ op: 'set', key: ['model', 'equation'], value: 'LKP', prune: true }];
    expect(withFormat(lkp, 7)[0]).toEqual({ op: 'set', key: ['format'], value: 8 });
    expect(withFormat([{ op: 'pair', list: 'kij' }], 1)).toEqual([{ op: 'pair', list: 'kij' }]);
    // A model's name as another key's value needs nothing: a unit's name.
    const named: Operation[] = [{ op: 'set', key: ['unit', 'x', 'name'], value: 'LKP' }];
    expect(withFormat(named, 1)).toBe(named);
  });
  it("sets one key of a model, pruning what it then can't have", () => {
    expect(setModelKey(['model', 'hot'], 'alpha', 'mathias_copeman')).toEqual([
      { op: 'set', key: ['model', 'hot', 'alpha'], value: 'mathias_copeman', prune: true },
    ]);
  });
  it("knows a bank's missing pairs from the file's refusal", () => {
    expect(
      missingPairs(
        "it would leave the file not loading: line 9: nrtl.ipd doesn't list Methane with Ethane, Methane with Propane",
      ),
    ).toBe(true);
    expect(missingPairs('UNIFAC: Methane has no UNIFAC groups')).toBe(false);
  });
  it('sets pairs in the list the model reads them from', () => {
    expect(pairList('eos', { equation: 'PR' })).toBe('kij');
    expect(pairList('eos', { equation: 'CPA' })).toBe('eos_pairs');
    expect(pairList('eos', { equation: 'PSRK' })).toBeNull();
    expect(pairList('activity', { liquid: 'NRTL' })).toBe('pairs');
    expect(pairList('activity', { liquid: 'UNIFAC-Dortmund' })).toBeNull();
    expect(pairList('mixing', { equation: 'SRK', liquid: 'NRTL', mixing: 'WS' })).toBe('pairs');
    expect(pairList('water', { equation: 'IF97' })).toBeNull();
    for (const e of ['LKP', 'PC-SAFT']) expect(pairList('eos', { equation: e }), e).toBe('eos_pairs');
    // A mixing rule's pairs are its activity model's, but PSRK's and
    // UNIFAC's, which are groups.
    expect(pairList('mixing', { equation: 'PSRK', liquid: 'NRTL', mixing: 'MHV1' })).toBeNull();
    expect(pairList('mixing', { equation: 'SRK', liquid: 'UNIFAC-Dortmund', mixing: 'MHV2' })).toBeNull();
    // No model table yet: the family's own list.
    expect([pairList('eos', null), pairList('activity', null), pairList('mixing', null)]).toEqual([
      'kij',
      'pairs',
      'pairs',
    ]);
    expect(pairKeys('eos_pairs', null)).toEqual(['k', 'epsilon', 'beta']);
    expect(pairKeys('pairs', null)).toEqual(['tau_ab', 'tau_ba', 'alpha']);
    expect(pairKeys('kij', null)).toEqual(['k']);
    expect(pairKeys('eos_pairs', { equation: 'LKP' })).toEqual(['k']);
    expect(pairKeys('eos_pairs', { equation: 'CPA' })).toEqual(['k', 'epsilon', 'beta']);
    expect(pairKeys('pairs', { liquid: 'Wilson' })).toEqual(['lambda_ab', 'lambda_ba']);
    expect(pairKeys('pairs', { liquid: 'UNIQUAC' })).toEqual(['tau_ab', 'tau_ba']);
    expect(pairKeys('pairs', { liquid: 'NRTL' })).toEqual(['tau_ab', 'tau_ba', 'alpha']);
  });
  it('lays kᵢⱼ out symmetric, and an activity pair each way, row with column', () => {
    const names = ['a', 'b', 'c'];
    const pairs: PairReport[] = [
      { a: 'a', b: 'b', parameters: [{ name: 'kij', text: '0.01' }], source: 'the file' },
      {
        a: 'c',
        b: 'a',
        parameters: [
          { name: 'tau_ab', text: '100 K / T' },
          { name: 'tau_ba', text: '-50 K / T' },
          { name: 'alpha', text: '0.3' },
        ],
        source: 'nrtl.ipd',
      },
      { a: 'a', b: 'zz', parameters: [{ name: 'kij', text: '1' }], source: 'x' },
      { a: 'b', b: 'b', parameters: [{ name: 'kij', text: '1' }], source: 'x' },
    ] as PairReport[];
    const m = pairMatrix(names, pairs);
    expect(m[0]?.[1]?.text).toBe('0.01');
    expect(m[1]?.[0]).toBe(m[0]?.[1]);
    expect(m[0]?.[1]?.own).toBe(true);
    expect(m[2]?.[0]?.text).toBe('100 K / T');
    expect(m[0]?.[2]?.text).toBe('-50 K / T');
    expect(m[2]?.[0]?.own).toBe(false);
    expect(m[1]?.[2]).toBeNull();
    expect(m[1]?.[1]).toBeNull();
    // An EoS pair's k is a kᵢⱼ too; an activity pair's τ found by name, not
    // place; a pair with none shows nothing.
    const k2 = pairMatrix(['a', 'b'], [
      {
        a: 'a',
        b: 'b',
        parameters: [
          { name: 'epsilon', text: '1' },
          { name: 'k', text: '0.2' },
        ],
        source: 'the file',
      },
    ] as PairReport[]);
    expect([k2[0]?.[1]?.text, k2[1]?.[0]?.text]).toEqual(['0.2', '0.2']);
    const tau = pairMatrix(['a', 'b'], [
      {
        a: 'a',
        b: 'b',
        parameters: [
          { name: 'alpha', text: '0.3' },
          { name: 'tau_ba', text: '2' },
          { name: 'tau_ab', text: '1' },
        ],
        source: 'x',
      },
    ] as PairReport[]);
    expect([tau[0]?.[1]?.text, tau[1]?.[0]?.text]).toEqual(['1', '2']);
    const none = pairMatrix(['a', 'b'], [{ a: 'a', b: 'b', parameters: [], source: 'x' }] as PairReport[]);
    expect([none[0]?.[1]?.text, none[1]?.[0]?.text]).toEqual(['', '']);
  });
  it('sets a pair by hand, or takes it out with null', () => {
    expect(setPair('kij', null, 'a', 'b', { k: 0.01 })).toEqual([
      { op: 'pair', list: 'kij', a: 'a', b: 'b', values: { k: 0.01 } },
    ]);
    expect(setPair('pairs', 'cold', 'a', 'b', null)).toEqual([
      { op: 'pair', list: 'pairs', model: 'cold', a: 'a', b: 'b', values: null },
    ]);
  });
});

// The reformer's reactions as reflux/values gives them (trimmed).
const reformer: Table = {
  format: 2,
  components: { names: ['methane', 'water', 'hydrogen', 'carbon monoxide', 'carbon dioxide'] },
  site: { Ni: { symbol: 'DEN' } },
  reaction: {
    reforming: {
      equation: 'CH4 + H2O = CO + 3 H2',
      law: 'lhhw',
      k: { A: '4.225e15 kmol*bar^0.5/(kg*h)', Ea: '240.1 kJ/mol' },
      orders: { CH4: 1, H2O: 1, H2: -2.5 },
      K: 'gibbs',
      site: 'Ni',
    },
    shift: { equation: 'CO + H2O = CO2 + H2', law: 'lhhw', K: 'gibbs', site: 'Ni' },
    overall: { equation: 'CH4 + 2 H2O = CO2 + 4 H2' },
  },
  unit: {
    reformer: { type: 'pfr', in: 'feed', out: 'product' },
    eq: { type: 'equilibrium_reactor', reactions: ['overall'] },
    gibbs: { type: 'gibbs_reactor' },
  },
};

describe('the Reactions editor', () => {
  it("reads the file's reactions, sites and definitions in its order", () => {
    const r = reactionsOf({ ...reformer, definitions: { DEN2: '1 + x', k9: 2 } });
    expect(r.reactions.map((x) => x.name)).toEqual(['reforming', 'shift', 'overall']);
    expect(r.sites.map((x) => x.name)).toEqual(['Ni']);
    expect(r.definitions).toEqual([
      ['DEN2', '1 + x'],
      ['k9', '2'],
    ]);
    expect(reactionsOf(null)).toEqual({ reactions: [], sites: [], definitions: [] });
    // A key of [reaction] that isn't a table, an array or a null, isn't a reaction.
    const odd = reactionsOf({
      reaction: { r1: { equation: 'A = B' }, note: 'x', list: [{ equation: 'C = D' }], gone: null },
    });
    expect(odd.reactions.map((x) => x.name)).toEqual(['r1']);
  });
  it('knows which reactions each reactor runs: a PFR every rated one by default, an equilibrium reactor its list', () => {
    const sets = reactorSets(reformer);
    expect(sets.map((s) => s.unit)).toEqual(['reformer', 'eq']);
    const [pfr, eq] = sets;
    expect(pfr?.explicit).toBe(false);
    expect([...(pfr?.runs ?? [])]).toEqual(['reforming', 'shift']);
    expect(pfr?.may.has('overall')).toBe(false);
    expect(eq?.explicit).toBe(true);
    expect([...(eq?.runs ?? [])]).toEqual(['overall']);
    expect([...(eq?.may ?? [])]).toEqual(['reforming', 'shift', 'overall']);
    // A CSTR is rated, as a PFR.
    const cstr = reactorSets({ ...reformer, unit: { tank: { type: 'cstr' } } });
    expect(cstr.map((s) => [s.unit, [...s.runs]])).toEqual([['tank', ['reforming', 'shift']]]);
  });
  it("writes a reactor's set whole, in the file's order", () => {
    const [pfr, eq] = reactorSets(reformer);
    const order = ['reforming', 'shift', 'overall'];
    if (!pfr || !eq) throw new Error('no sets');
    expect(toggleReaction(pfr, 'reforming', order)).toEqual([
      { op: 'set', key: ['unit', 'reformer', 'reactions'], value: ['shift'] },
    ]);
    expect(toggleReaction(eq, 'reforming', order)).toEqual([
      { op: 'set', key: ['unit', 'eq', 'reactions'], value: ['reforming', 'overall'] },
    ]);
    expect(toggleReaction(eq, 'overall', order)[0]?.value).toEqual([]);
  });
  it('finds an order under the key the file uses: name, formula or CAS number', () => {
    const cs = [
      compound('Methane', 'CH4', '74-82-8', 'methane'),
      compound('Hydrogen', 'H2', '1333-74-0', 'hydrogen'),
      compound('Carbon dioxide', 'CO2', '124-38-9', 'carbon dioxide'),
    ];
    const orders = { CH4: 1, '1333-74-0': -2 };
    expect(orderKey('methane', cs, orders, 'CH4 + H2O = CO + 3 H2')).toBe('CH4');
    expect(orderKey('hydrogen', cs, orders, 'CH4 + H2O = CO + 3 H2')).toBe('1333-74-0');
    // Not there yet: its formula, as the equation is written in formulas …
    expect(orderKey('carbon dioxide', cs, {}, 'CO + H2O = CO2 + H2')).toBe('CO2');
    // … else its name, as one written in names.
    expect(orderKey('carbon dioxide', cs, {}, 'carbon monoxide + water = carbon dioxide + hydrogen')).toBe(
      'carbon dioxide',
    );
    // CO isn't CO2's formula's prefix match.
    expect(orderKey('carbon dioxide', cs, {}, 'CO + H2O = CH4')).toBe('carbon dioxide');
    expect(orderKey('unknown', [{ as: 'unknown', why: '' }], {}, 'x')).toBe('unknown');
    expect(orderKey('unknown', [{ as: 'unknown', why: '' }], { unknown: 1 }, 'x')).toBe('unknown');
    // A name the list doesn't have: itself.
    expect(orderKey('argon', cs, {}, 'Ar = Ar')).toBe('argon');
    // A formula's brackets are its own, not a pattern's.
    const lime = [compound('Calcium hydroxide', 'Ca(OH)2', '1305-62-0', 'lime')];
    expect(orderKey('lime', lime, {}, 'Ca(OH)2 = CaO + H2O')).toBe('Ca(OH)2');
    expect(orderKey('lime', lime, {}, 'CaOH2 = CaO + H2O')).toBe('lime');
    // An order's key is one of the table's own: `toString` isn't (`in` says it is).
    expect(orderKey('x', [compound('X', 'toString', '1-1-1', 'x')], {}, 'y')).toBe('x');
    // A formula not in a formula-written equation: the name.
    expect(orderKey('methane', cs, {}, 'CO + H2O = CO2 + H2')).toBe('methane');
  });
  it("writes a law's rate out whole: its own names by their text, the file's definitions kept", () => {
    // reformer_dwsim.toml's shift, whose names are all the file's definitions.
    const plain = 'k2 / p[H2] * (p[CO] * p[H2O] - p[CO2] * p[H2] / K2) / DEN_2^2';
    const uses = [
      { label: 'K_CO', plain: '8.23e-5 atm^-1 * exp(70650 J/mol / (8.314 J/(mol*K) * T))' },
      { label: 'k2', plain: '1.96e6 kmol/(kg*h*atm) * exp(-67130 J/mol / (8.314 J/(mol*K) * T))' },
      { label: 'DEN_2', plain: '1 + K_H2O * p[H2O] / p[H2] + K_H2 * p[H2] + K_CO * p[CO]' },
      { label: 'K2', plain: 'exp(-3.798 + 4160 K / T)' },
    ];
    expect(writtenOut(plain, uses, new Set(['K_CO', 'k2', 'DEN_2', 'K2']))).toBe(plain);
    // The law's own: each by its text, nested ones too, p[…] and Keq[…] kept.
    const law = 'k2 / p[H2] * (p[CO] * p[H2O] - p[CO2] * p[H2] / Keq[shift]) / DEN^2';
    const own = [
      { label: 'K_CO', plain: '8.23e-5 bar^-1' },
      { label: 'DEN', plain: '1 + K_CO * p[CO]' },
      { label: 'k2', plain: '2 mol/(kg*s)' },
    ];
    expect(writtenOut(law, own, new Set())).toBe(
      '(2 mol/(kg*s)) / p[H2] * (p[CO] * p[H2O] - p[CO2] * p[H2] / Keq[shift]) / (1 + (8.23e-5 bar^-1) * p[CO])^2',
    );
    // A name inside another isn't replaced: k2 in k22, K_CO in p[K_CO].
    expect(writtenOut('k22 + k2 + p[k2]', [{ label: 'k2', plain: '1' }], new Set())).toBe('k22 + (1) + p[k2]');
    // Only a name is replaced, never a label like p[CH4] (which would
    // otherwise read as a pattern: p, then one of C, H and 4).
    expect(writtenOut('k * p[CH4] * pH', [{ label: 'p[CH4]', plain: 'X' }], new Set())).toBe('k * p[CH4] * pH');
    // Every use in one pass, however many.
    expect(writtenOut(Array(10).fill('k').join(' + '), [{ label: 'k', plain: '1' }], new Set())).toBe(
      Array(10).fill('(1)').join(' + '),
    );
    // A name defined by itself stops after eight passes.
    expect(writtenOut('a', [{ label: 'a', plain: 'a + 1' }], new Set())).toBe(
      '(((((((((a + 1) + 1) + 1) + 1) + 1) + 1) + 1) + 1)'.slice(1),
    );
  });
  it('moves a reaction to another law with what that law needs, in one edit', () => {
    const shift = tableAt(reformer, 'reaction', 'shift') as Table;
    expect(lawEdits('shift', shift, 'expression', 'k * p[CO]', ['Ni'])).toEqual([
      { op: 'set', key: ['reaction', 'shift', 'rate'], value: 'k * p[CO]' },
      { op: 'set', key: ['reaction', 'shift', 'law'], value: 'expression', prune: true },
    ]);
    expect(lawEdits('shift', shift, '', '', [])).toEqual([
      { op: 'set', key: ['reaction', 'shift', 'law'], value: null, prune: true },
    ]);
    // From an expression: a k in the rate's unit and K, the first site.
    expect(lawEdits('r', { equation: 'A = B', law: 'expression', rate: 'x' }, 'lhhw', '', ['Ni', 'Cu'])).toEqual([
      { op: 'set', key: ['reaction', 'r', 'k'], value: '1 mol/(kg*s)' },
      { op: 'set', key: ['reaction', 'r', 'K'], value: 'gibbs' },
      { op: 'set', key: ['reaction', 'r', 'site'], value: 'Ni' },
      { op: 'set', key: ['reaction', 'r', 'law'], value: 'lhhw', prune: true },
    ]);
    expect(lawEdits('r', { per: 'volume', K: 'none' }, 'power_law', '', [])[0]).toEqual({
      op: 'set',
      key: ['reaction', 'r', 'k'],
      value: '1 mol/(m^3*s)',
    });
    expect(lawEdits('r', { k: '2 mol/(kg*s)', K: 'none' }, 'power_law', '', [])).toHaveLength(1);
    // An expression from no rate yet: none, in a rate's unit.
    expect(lawEdits('r', {}, 'expression', '', [])[0]).toEqual({
      op: 'set',
      key: ['reaction', 'r', 'rate'],
      value: '0 mol/(kg*s)',
    });
    // A site only for LHHW, only if it has none, and only if there's one.
    const ready = { k: '1 mol/(kg*s)', K: 'gibbs' };
    expect(lawEdits('r', { ...ready, site: 'Cu' }, 'lhhw', '', ['Ni'])).toHaveLength(1);
    expect(lawEdits('r', ready, 'lhhw', '', [])).toHaveLength(1);
    expect(lawEdits('r', ready, 'eley_rideal', '', ['Ni'])).toHaveLength(1);
  });
  it("sets a reaction's key, pruning what its law no longer has", () => {
    expect(setReactionKey('r1', 'basis', 'fugacity')).toEqual([
      { op: 'set', key: ['reaction', 'r1', 'basis'], value: 'fugacity', prune: true },
    ]);
  });
  it('names a new reaction by the first number not taken', () => {
    expect(newReaction(['r1', 'r3'], 'A = B')).toEqual([
      { op: 'add', table: ['reaction', 'r4'], values: { equation: 'A = B' } },
    ]);
    expect(newReaction(['r2', 'x'], 'A = B')[0]?.table).toEqual(['reaction', 'r3']);
    expect(newReaction([], '')[0]?.table).toEqual(['reaction', 'r1']);
  });
});

describe('the choices', () => {
  const lists = {
    families: families.map((f) => ({ value: f.id, label: f.label, note: '' })),
    equations,
    cubics,
    liquids,
    mixings,
    waters,
    alphas,
    vapours,
    laws,
    bases,
    pers,
    drivings,
  };
  // Every menu the basis editors offer, each choice's value, label and note,
  // as the editors show them: test/fixtures/choices.txt, read through.
  it('are held whole, as the menus show them', async () => {
    const text =
      Object.entries(lists)
        .map(([name, l]) =>
          [`${name}:`, ...l.map((c) => `  ${JSON.stringify(c.value)} | ${c.label} | ${c.note}`)].join('\n'),
        )
        .join('\n') + '\n';
    await expect(text).toMatchFileSnapshot('fixtures/choices.txt');
  });
  // A value is written into the file: each is a word flowsheet/ reads
  // (`'PR'` in its source), but No rate (no key) and the model families,
  // which are the editor's own.
  it('each write a word the loader reads', () => {
    const dir = join(root, 'flowsheet');
    const source = readdirSync(dir)
      .filter((n) => n.endsWith('.v') && !n.endsWith('_test.v'))
      .map((n) => readFileSync(join(dir, n), 'utf8'))
      .join('\n');
    for (const [name, l] of Object.entries(lists)) {
      if (name === 'families') continue;
      for (const c of l)
        if (c.value !== '' || name !== 'laws') expect(source, `${name}: ${c.value}`).toContain(`'${c.value}'`);
      expect(new Set(l.map((c) => c.value)).size, name).toBe(l.length);
    }
    // It reads every flowsheet source: once over 5 s with the other files running.
  }, 30_000);
});
