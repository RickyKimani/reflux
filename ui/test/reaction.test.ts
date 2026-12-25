import { describe, expect, it } from 'vitest';
import { basisEdits, kUnit, lawEdits, newReaction, type Compound, type Table, type Unknown } from '../src/lib/basis';
import {
  compoundOf,
  equationLatex,
  equationUnicode,
  fromStoichiometry,
  kindOf,
  kinds,
  massAction,
  parseEquation,
  reactants,
  reversible,
  sameSpecies,
  setSteps,
  signedCoefficient,
  speciesLatex,
  stepsOf,
  stoichiometry,
  usesOf,
  writeEquation,
  type Term,
  withoutStep,
} from '../src/lib/reaction';

const compound = (name: string, formula: string, cas: string, as?: string, aliases: string[] = []): Compound =>
  ({
    name,
    formula,
    cas,
    aliases,
    structure: formula,
    smiles: '',
    constants: [],
    models: [],
    file: '',
    ...(as ? { as } : {}),
  }) as Compound;

const reforming: (Compound | Unknown)[] = [
  compound('methane', 'CH4', '74-82-8'),
  compound('water', 'H2O', '7732-18-5'),
  compound('hydrogen', 'H2', '1333-74-0'),
  compound('carbon monoxide', 'CO', '630-08-0'),
  compound('carbon dioxide', 'CO2', '124-38-9'),
  { as: 'tar', why: 'not in the data' },
];
const species = ['methane', 'water', 'hydrogen', 'carbon monoxide', 'carbon dioxide'];
const term = (coefficient: string, s: string, right: boolean): Term => ({ coefficient, species: s, right });

describe('an equation', () => {
  it('reads terms as reflux does', () => {
    expect(parseEquation('CH4 + H2O = CO + 3 H2')).toEqual([
      term('1', 'CH4', false),
      term('1', 'H2O', false),
      term('1', 'CO', true),
      term('3', 'H2', true),
    ]);
    expect(parseEquation('2 H2 + O2 = 2 H2O')?.[0]).toEqual(term('2', 'H2', false));
    expect(parseEquation('1/2 O2 + H2 = H2O')?.[0]).toEqual(term('1/2', 'O2', false));
    expect(parseEquation('0.5 O2 + H2=H2O')?.[0]).toEqual(term('0.5', 'O2', false));
    // A coefficient touching its species, as 3H2.
    expect(parseEquation('N2 + 3H2 = 2NH3')).toEqual([
      term('1', 'N2', false),
      term('3', 'H2', false),
      term('2', 'NH3', true),
    ]);
  });
  it("keeps a name that starts with a digit whole when it's a species", () => {
    const known = (s: string) => s === '1-butene' || s === '2-methylpropene';
    expect(parseEquation('1-butene = 2-methylpropene', known)).toEqual([
      term('1', '1-butene', false),
      term('1', '2-methylpropene', true),
    ]);
    // Unknown, the leading digits are a coefficient.
    expect(parseEquation('2CO = C + CO2')?.[0]).toEqual(term('2', 'CO', false));
  });
  it('reads every digit of a coefficient, and a number alone as a name', () => {
    expect(parseEquation('12 H2 + 0.25 O2 + 1/12 X = 3/2 Y + 10.05 Z')?.map((t) => t.coefficient)).toEqual([
      '12',
      '0.25',
      '1/12',
      '3/2',
      '10.05',
    ]);
    expect(parseEquation('A = 12')?.[1]).toEqual(term('1', '12', true));
    // Only quotes around the whole are a quoted name's.
    expect(parseEquation('a"b" = c')?.[0]).toEqual(term('1', 'a"b"', false));
    expect(parseEquation('"a"b = c')?.[0]).toEqual(term('1', '"a"b', false));
    // A quote left open anywhere: no equation, not a name running to the end.
    expect(parseEquation('A = "B + C')).toBeNull();
  });
  it('reads a quoted name with a + or an = in it', () => {
    expect(parseEquation('"a+b" + c = "d=e"')).toEqual([
      term('1', 'a+b', false),
      term('1', 'c', false),
      term('1', 'd=e', true),
    ]);
    expect(parseEquation('2 "a+b" = c')?.[0]).toEqual(term('2', 'a+b', false));
  });
  it("refuses what isn't one = between two sides of terms", () => {
    for (const bad of ['', 'A + B', 'A = B = C', 'A + = B', 'A = ', ' = B', '"A = B', 'A + B + = C']) {
      expect(parseEquation(bad), bad).toBeNull();
    }
  });
  it('writes terms back as reflux reads them', () => {
    const t = [term('1', 'CH4', false), term('2', 'H2O', false), term('1', 'CO2', true), term('4', 'H2', true)];
    expect(writeEquation(t)).toBe('CH4 + 2 H2O = CO2 + 4 H2');
    expect(parseEquation(writeEquation(t))).toEqual(t);
    expect(writeEquation([term('1', 'a+b', false), term('1/2', 'c=d', true)])).toBe('"a+b" = 1/2 "c=d"');
    expect(writeEquation([term('1', 'a"b+', false), term('1', 'c', true)])).toBe('"ab+" = c');
  });
});

describe('a compound named in an equation', () => {
  const own = [compound('ethanol', 'C2H6O', '64-17-5', 'EtOH', ['ethyl alcohol']), ...reforming];
  it('is found by its name in the file, name, formula, CAS number or alias, any case', () => {
    for (const s of ['EtOH', 'ethanol', 'C2H6O', '64-17-5', 'Ethyl Alcohol', ' etoh ']) {
      expect(compoundOf(s, own)?.name, s).toBe('ethanol');
    }
    expect(compoundOf('tar', own)).toBeNull();
    expect(compoundOf('argon', own)).toBeNull();
  });
  it('is found in data that lists no aliases', () => {
    const bare = { ...compound('argon', 'Ar', '7440-37-1'), aliases: undefined } as unknown as Compound;
    expect(compoundOf('Ar', [bare])?.name).toBe('argon');
  });
  it('is one species with another by name, any case, or as one compound', () => {
    expect(sameSpecies('Tar', 'tAR', reforming)).toBe(true);
    expect(sameSpecies('methane', '74-82-8', reforming)).toBe(true);
    expect(sameSpecies('CH4', 'Methane', reforming)).toBe(true);
    expect(sameSpecies('tar', 'soot', reforming)).toBe(false);
    expect(sameSpecies('methane', 'soot', reforming)).toBe(false);
    expect(sameSpecies('soot', 'methane', reforming)).toBe(false);
    expect(sameSpecies('methane', 'water', reforming)).toBe(false);
  });
  it('is typeset by its formula, else its name as text', () => {
    expect(speciesLatex('methane', reforming)).toBe('\\mathrm{CH}_{4}');
    expect(speciesLatex('CO', reforming)).toBe('\\mathrm{CO}');
    expect(speciesLatex('tar', reforming)).toBe('\\text{tar}');
    expect(speciesLatex('Ca(OH)2', [])).toBe('\\mathrm{Ca(OH)}_{2}');
    expect(speciesLatex('a_b{c}', [])).toBe('\\text{a\\_b\\{c\\}}');
    expect(speciesLatex('x^y\\z', [])).toBe('\\text{x y z}');
    // A formula is the whole name, not its end or its start.
    expect(speciesLatex('n-C4H10', [])).toBe('\\text{n-C4H10}');
    expect(speciesLatex('CH4 gas', [])).toBe('\\text{CH4 gas}');
    expect(equationLatex(parseEquation('12/34 A + 1.5/2 B = C') ?? [], [], false)).toBe(
      '\\tfrac{12}{34}\\,\\mathrm{A} + 1.5/2\\,\\mathrm{B} \\longrightarrow \\mathrm{C}',
    );
  });
  it('makes an equation, both ways or one', () => {
    const t = parseEquation('CH4 + H2O = CO + 3 H2') ?? [];
    expect(equationLatex(t, reforming, true)).toBe(
      '\\mathrm{CH}_{4} + \\mathrm{H}_{2}\\mathrm{O} \\rightleftharpoons \\mathrm{CO} + 3\\,\\mathrm{H}_{2}',
    );
    expect(equationLatex(t, reforming, false)).toContain('\\longrightarrow');
    expect(equationLatex(parseEquation('1/2 O2 + H2 = H2O') ?? [], [], false)).toBe(
      '\\tfrac{1}{2}\\,\\mathrm{O}_{2} + \\mathrm{H}_{2} \\longrightarrow \\mathrm{H}_{2}\\mathrm{O}',
    );
    expect(equationUnicode(t, reforming, true)).toBe('CH₄ + H₂O ⇌ CO + 3 H₂');
    expect(equationUnicode(parseEquation('methane + tar = water') ?? [], reforming, false)).toBe('CH₄ + tar → H₂O');
  });
});

describe("the equation's table", () => {
  const t = parseEquation('CH4 + H2O = CO + 3 H2') ?? [];
  it("matches the equation's species to the simulation's compounds", () => {
    const { rows, unmatched } = stoichiometry(t, species, reforming);
    expect(rows.map((r) => [r.name, r.formula, r.coefficient])).toEqual([
      ['methane', 'CH4', '-1'],
      ['water', 'H2O', '-1'],
      ['hydrogen', 'H2', '3'],
      ['carbon monoxide', 'CO', '1'],
      ['carbon dioxide', 'CO2', ''],
    ]);
    expect(unmatched).toEqual([]);
    expect(stoichiometry(parseEquation('Methane + argon = water') ?? [], species, reforming).unmatched).toEqual([
      term('1', 'argon', false),
    ]);
  });
  it("matches a compound the data hasn't by its name, any case", () => {
    const own = [...species, 'tar', 'soot'];
    const t2 = parseEquation('Tar + methane = soot') ?? [];
    expect(stoichiometry(t2, own, reforming).rows.map((r) => r.coefficient)).toEqual(['-1', '', '', '', '', '-1', '1']);
    expect(stoichiometry(t2, own, reforming).rows[5]).toEqual({ name: 'tar', formula: '', coefficient: '-1' });
  });
  it('reads a typed coefficient as reflux reads one', () => {
    expect(signedCoefficient('-2')).toEqual({ coefficient: '2', right: false });
    expect(signedCoefficient('+3')).toEqual({ coefficient: '3', right: true });
    expect(signedCoefficient(' - 1/2 ')).toEqual({ coefficient: '1/2', right: false });
    expect(signedCoefficient('0.5')).toEqual({ coefficient: '0.5', right: true });
    expect(signedCoefficient('007')).toEqual({ coefficient: '7', right: true });
    expect(signedCoefficient(' +3')).toEqual({ coefficient: '3', right: true });
    expect(signedCoefficient('10.05')).toEqual({ coefficient: '10.05', right: true });
    expect(signedCoefficient('1.25')).toEqual({ coefficient: '1.25', right: true });
    expect(signedCoefficient('-1/12')).toEqual({ coefficient: '1/12', right: false });
    expect(signedCoefficient('1/05')).toEqual({ coefficient: '1/05', right: true });
    expect(signedCoefficient('0.00')).toBeNull();
    for (const none of ['', ' ', '0', '-0', '0.0', '.0']) expect(signedCoefficient(none), none).toBeNull();
    for (const bad of ['x', '1e3', '--1', '1/0', '1/00', '1/', '.5', '2.', '3+'])
      expect(signedCoefficient(bad), bad).toBeUndefined();
  });
  it('writes the table back, each species as the equation had it', () => {
    const { rows } = stoichiometry(t, species, reforming);
    expect(fromStoichiometry(rows, t, reforming)).toBe('CH4 + H2O = 3 H2 + CO');
    const overall = rows.map((r) =>
      r.name === 'water'
        ? { ...r, coefficient: '-2' }
        : r.name === 'hydrogen'
          ? { ...r, coefficient: '4' }
          : r.name === 'carbon monoxide'
            ? { ...r, coefficient: '' }
            : r.name === 'carbon dioxide'
              ? { ...r, coefficient: '1' }
              : r,
    );
    // Carbon dioxide wasn't in it: by its formula, which no other compound has.
    expect(fromStoichiometry(overall, t, reforming)).toBe('CH4 + 2 H2O = 4 H2 + CO2');
    const named = parseEquation('methane + water = carbon monoxide + 3 hydrogen') ?? [];
    expect(fromStoichiometry(stoichiometry(named, species, reforming).rows, named, reforming)).toBe(
      'methane + water = 3 hydrogen + carbon monoxide',
    );
  });
  it("writes a compound by its name where its formula isn't its alone", () => {
    const isomers = [compound('n-butane', 'C4H10', '106-97-8'), compound('isobutane', 'C4H10', '75-28-5')];
    const rows = [
      { name: 'n-butane', formula: 'C4H10', coefficient: '-1' },
      { name: 'isobutane', formula: 'C4H10', coefficient: '1' },
    ];
    expect(fromStoichiometry(rows, [], isomers)).toBe('n-butane = isobutane');
  });
  it('keeps a species as the equation wrote it, by CAS number or by a name the data lacks', () => {
    const cas = parseEquation('74-82-8 + H2O = CO + 3 H2', (x) => compoundOf(x, reforming) !== null) ?? [];
    expect(fromStoichiometry(stoichiometry(cas, species, reforming).rows, cas, reforming)).toBe(
      '74-82-8 + H2O = 3 H2 + CO',
    );
    const own = [...species, 'tar'];
    const tar = parseEquation('Tar = methane') ?? [];
    expect(fromStoichiometry(stoichiometry(tar, own, reforming).rows, tar, reforming)).toBe('Tar = methane');
    // Not in it before, and no formula: by its name.
    const rows = [
      { name: 'methane', formula: 'CH4', coefficient: '-1' },
      { name: 'tar', formula: '', coefficient: '1' },
    ];
    expect(fromStoichiometry(rows, [], reforming)).toBe('CH4 = tar');
  });
  it('refuses a table with no reactant, no product or a bad coefficient', () => {
    const row = (name: string, coefficient: string) => ({ name, formula: '', coefficient });
    expect(fromStoichiometry([row('a', '-1')], [], [])).toBeNull();
    expect(fromStoichiometry([row('a', '1')], [], [])).toBeNull();
    expect(fromStoichiometry([row('a', '-1'), row('b', 'x')], [], [])).toBeNull();
    expect(fromStoichiometry([row('a', '-1'), row('b', '1'), row('c', '')], [], [])).toBe('a = b');
  });
});

describe("a reaction's uses and type", () => {
  const values = (
    units: Table,
    reactions: Table = { r1: { equation: 'A = B', law: 'power_law' }, r2: { equation: 'B = C' } },
  ) => ({ reaction: reactions, unit: units }) as Table;
  it('lists the reactors that run it, and as what', () => {
    const v = values({
      pfr1: { type: 'pfr' },
      cstr1: { type: 'cstr', reactions: ['r2'] },
      eq1: { type: 'equilibrium_reactor' },
      eq2: { type: 'equilibrium_reactor', reactions: ['r1'] },
      conv: {
        type: 'conversion_reactor',
        conversions: [{ reaction: 'r2', key: 'B', conversion: '0.9 - 0.001*(T in degC)' }],
      },
      heater: { type: 'heater' },
    });
    expect(usesOf('r1', v)).toEqual([
      { unit: 'pfr1', type: 'pfr', as: 'kinetic' },
      { unit: 'eq1', type: 'equilibrium_reactor', as: 'equilibrium' },
      { unit: 'eq2', type: 'equilibrium_reactor', as: 'equilibrium' },
    ]);
    expect(usesOf('r2', v)).toEqual([
      { unit: 'cstr1', type: 'cstr', as: 'kinetic' },
      { unit: 'eq1', type: 'equilibrium_reactor', as: 'equilibrium' },
      { unit: 'conv', type: 'conversion_reactor', as: 'conversion', key: 'B', conversion: '0.9 - 0.001*(T in degC)' },
    ]);
    expect(usesOf('r9', v)).toEqual([{ unit: 'eq1', type: 'equilibrium_reactor', as: 'equilibrium' }]);
    expect(usesOf('r1', null)).toEqual([]);
    const odd = values({
      text: 'x',
      list: [1],
      none: null,
      gibbs: { type: 'gibbs_reactor', conversions: [{ reaction: 'r1', key: 'A', conversion: 1 }] },
    } as unknown as Table);
    expect(usesOf('r1', odd)).toEqual([]);
  });
  it("reads a conversion reactor's steps, skipping what isn't one", () => {
    expect(stepsOf({ conversions: [{ reaction: 'r', key: 'A', conversion: 0.5 }, 'x', null, [1]] })).toEqual([
      { reaction: 'r', key: 'A', conversion: 0.5 },
    ]);
    expect(stepsOf({ conversions: { reaction: 'r' } })).toEqual([]);
    expect(stepsOf({})).toEqual([]);
  });
  it('is kinetic with a rate law, else a conversion where one runs it, else as chosen', () => {
    const conv = [{ unit: 'c', type: 'conversion_reactor', as: 'conversion' as const }];
    expect(kindOf('power_law', conv)).toBe('kinetic');
    expect(kindOf('', conv, 'equilibrium')).toBe('conversion');
    expect(kindOf('', [], 'conversion')).toBe('conversion');
    expect(kindOf('', [], 'kinetic')).toBe('equilibrium');
    expect(kindOf('', [])).toBe('equilibrium');
    expect(kindOf('', [{ unit: 'p', type: 'pfr', as: 'kinetic' }])).toBe('equilibrium');
  });
  it('runs both ways at equilibrium and with a K, one way as a conversion or with none', () => {
    expect(reversible('equilibrium', 'none')).toBe(true);
    expect(reversible('kinetic', 'gibbs')).toBe(true);
    expect(reversible('kinetic', '')).toBe(true);
    expect(reversible('kinetic', 'none')).toBe(false);
    expect(reversible('conversion', 'gibbs')).toBe(false);
  });
});

describe("a conversion reactor's steps", () => {
  it('are written whole', () => {
    expect(setSteps('fc', [{ reaction: 'h', key: 'hydrogen', conversion: 0.75 }])).toEqual([
      { op: 'set', key: ['unit', 'fc', 'conversions'], value: [{ reaction: 'h', key: 'hydrogen', conversion: 0.75 }] },
    ]);
    expect(setSteps('fc', [])[0]?.value).toEqual([]);
  });
  it('are taken out one at a time, a reaction run twice among them', () => {
    const step = (reaction: string, key: string) => ({ reaction, key, conversion: 0.5 });
    const all = [step('h', 'a'), step('g', 'b'), step('h', 'c')];
    expect(withoutStep(all, 2, 'h')).toEqual([all[0], all[1]]);
    expect(withoutStep(all, 0, 'h')).toEqual([all[1], all[2]]);
    // One before it gone since: the first of its reaction.
    expect(withoutStep([step('g', 'b'), step('h', 'c')], 2, 'h')).toEqual([step('g', 'b')]);
    expect(withoutStep(all, 1, 'k')).toEqual(all);
  });
  it("take a reactant as their base component, by the simulation's name for it", () => {
    expect(reactants(parseEquation('CH4 + 2 O2 = CO2 + 2 H2O') ?? [], [...species, 'oxygen'], reforming)).toEqual([
      'methane',
      'O2',
    ]);
    const withOxygen = [...reforming, compound('oxygen', 'O2', '7782-44-7')];
    expect(reactants(parseEquation('O2 + Tar = x') ?? [], ['methane', 'oxygen', 'tar'], withOxygen)).toEqual([
      'oxygen',
      'tar',
    ]);
  });
});

describe('a new rate law', () => {
  it("starts at mass action, each reactant's order its coefficient", () => {
    expect(massAction(parseEquation('CH4 + 2 H2O = CO2 + 4 H2') ?? [])).toEqual({ CH4: 1, H2O: 2 });
    expect(massAction(parseEquation('1/2 O2 + H2 = H2O') ?? [])).toEqual({ O2: 0.5, H2: 1 });
    expect(massAction(parseEquation('3/2 O2 = O3') ?? [])).toEqual({ O2: 1.5 });
  });
  it('gives k the unit its rate and activities need', () => {
    expect(kUnit('', 'partial_pressure', { a: 1, b: 1 })).toBe('mol/(kg*s*Pa^2)');
    expect(kUnit('', 'fugacity', { a: 1 })).toBe('mol/(kg*s*Pa)');
    expect(kUnit('volume', 'partial_pressure', { a: 0.5 })).toBe('mol/(m^3*s*Pa^0.5)');
    expect(kUnit('', 'mole_fraction', { a: 2 })).toBe('mol/(kg*s)');
    expect(kUnit('', 'partial_pressure', {})).toBe('mol/(kg*s)');
    expect(kUnit('', 'partial_pressure', { a: 1, b: -1 })).toBe('mol/(kg*s)');
    // mol/(kg·s) over (mol/m³)ⁿ
    expect(kUnit('', 'concentration', { a: 1 })).toBe('m^3/(kg*s)');
    expect(kUnit('', 'concentration', { a: 2 })).toBe('m^6/(mol*kg*s)');
    expect(kUnit('', 'concentration', { a: 0.5 })).toBe('mol^0.5*m^1.5/(kg*s)');
    expect(kUnit('', 'concentration', { a: 3, x: 'text' })).toBe('m^9/(mol^2*kg*s)');
    // mol/(m³·s) over (mol/m³)ⁿ
    expect(kUnit('volume', 'concentration', { a: 1 })).toBe('1/s');
    expect(kUnit('volume', 'concentration', { a: 2 })).toBe('m^3/(mol*s)');
    expect(kUnit('volume', 'concentration', { a: 0.5 })).toBe('mol^0.5/(m^1.5*s)');
  });
  it('is one table added, with its law, k, K and orders', () => {
    expect(lawEdits('r', { orders: { A: 1, B: 0.5 }, K: 'none' }, 'power_law', '', [])[0]?.value).toBe(
      '1 mol/(kg*s*Pa^1.5)',
    );
    expect(newReaction(['r1'], 'A = B', { A: 1 })).toEqual([
      {
        op: 'add',
        table: ['reaction', 'r2'],
        values: { equation: 'A = B', law: 'power_law', k: '1 mol/(kg*s*Pa)', K: 'gibbs', orders: { A: 1 } },
      },
    ]);
  });
});

describe("a reaction's basis", () => {
  const r = { equation: 'A = B', law: 'power_law', k: '2.5e3 mol/(kg*s*Pa)', orders: { A: 1 } };
  it("rewrites k's unit where its dimension changes, keeping its number", () => {
    expect(basisEdits('r', r, 'basis', 'concentration')).toEqual({
      ops: [
        { op: 'set', key: ['reaction', 'r', 'basis'], value: 'concentration', prune: true },
        { op: 'set', key: ['reaction', 'r', 'k'], value: '2.5e3 m^3/(kg*s)' },
      ],
      rewritten: true,
    });
    expect(basisEdits('r', r, 'per', 'volume').ops[1]?.value).toBe('2.5e3 mol/(m^3*s*Pa)');
    expect(basisEdits('r', { ...r, basis: 'concentration' }, 'basis', null).ops[1]?.value).toBe('2.5e3 mol/(kg*s*Pa)');
  });
  it("leaves k where its dimension doesn't change, or it can't be read", () => {
    expect(basisEdits('r', r, 'basis', 'fugacity')).toEqual({
      ops: [{ op: 'set', key: ['reaction', 'r', 'basis'], value: 'fugacity', prune: true }],
      rewritten: false,
    });
    expect(basisEdits('r', { ...r, k: 'k0 * 2' }, 'basis', 'concentration').rewritten).toBe(false);
    expect(basisEdits('r', { ...r, law: '' }, 'basis', 'concentration').rewritten).toBe(false);
    expect(basisEdits('r', { ...r, law: 'expression' }, 'basis', 'concentration').rewritten).toBe(false);
    expect(basisEdits('r', { ...r, orders: {} }, 'basis', 'concentration').rewritten).toBe(false);
  });
  it("rewrites A's unit where k is A and Ea", () => {
    const arrhenius = { ...r, k: { A: '4.2e15 mol/(kg*s*Pa)', Ea: '240 kJ/mol' } };
    expect(basisEdits('r', arrhenius, 'basis', 'mole_fraction').ops[1]).toEqual({
      op: 'set',
      key: ['reaction', 'r', 'k', 'A'],
      value: '4.2e15 mol/(kg*s)',
    });
    expect(basisEdits('r', { ...r, k: '.5 mol/(kg*s*Pa)' }, 'basis', 'mole_fraction').ops[1]?.value).toBe(
      '.5 mol/(kg*s)',
    );
    for (const [k, n] of <[string, string][]>[
      ['25 mol/(kg*s*Pa)', '25'],
      ['2.55 mol/(kg*s*Pa)', '2.55'],
      ['.55 mol/(kg*s*Pa)', '.55'],
      ['1e-3 mol/(kg*s*Pa)', '1e-3'],
      ['-2E+4  mol/(kg*s*Pa)', '-2E+4'],
    ]) {
      expect(basisEdits('r', { ...r, k }, 'basis', 'mole_fraction').ops[1]?.value, k).toBe(`${n} mol/(kg*s)`);
    }
  });
});

describe('the types', () => {
  it('are conversion, equilibrium and kinetic, each labelled and noted', () => {
    expect(kinds.map((k) => k.value)).toEqual(['conversion', 'equilibrium', 'kinetic']);
    expect(kinds.map((k) => k.label)).toEqual(['Conversion', 'Equilibrium', 'Kinetic']);
    for (const k of kinds) expect(k.note, k.value).toMatch(/ reactor | PFR /);
  });
});
