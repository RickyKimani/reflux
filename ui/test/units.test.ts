import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  allSets,
  badName,
  builtIn,
  freshName,
  parseOwnSets,
  quantities,
  serviceOption,
  setNamed,
  type OwnSet,
  type Units,
} from '../src/lib/units';
import { root } from './root';

const si = builtIn[0]?.units as Units;
const mine: OwnSet = { name: 'My units', units: { ...si, temperature: 'R', pressure: 'psi' } };

describe('unit sets', () => {
  it("are reflux's three, as the service has them, then the user's", () => {
    expect(builtIn.map((s) => s.name)).toEqual(['SI', 'engineering', 'field']);
    for (const s of builtIn) expect(Object.keys(s.units), s.name).toEqual(quantities.map((q) => q.key));
    expect(builtIn.map((s) => s.label)).toEqual(['SI', 'SI, °C, bar', 'Field']);
    // Each unit the service's own (service/units.v): UnitSet's defaults are
    // SI's, and each other set's fields override them.
    const v = readFileSync(join(root, 'service', 'units.v'), 'utf8');
    const fields = (block: string) =>
      Object.fromEntries([...block.matchAll(/^\s*(\w+)(?::|\s+string\s*=)\s*'([^']*)'/gm)].map((m) => [m[1], m[2]]));
    const defaults = fields(/pub struct UnitSet \{([^}]*)\}/.exec(v)?.[1] ?? '');
    const set = (name: string) => ({
      fraction: '',
      ...defaults,
      ...fields(new RegExp(`pub const ${name}_set = UnitSet\\{([^}]*)\\}`).exec(v)?.[1] ?? ''),
    });
    const service = [{ name: 'SI', ...defaults, fraction: '' }, set('engineering'), set('field')];
    expect(service.map((s) => s.name)).toEqual(['SI', 'engineering', 'field']);
    for (const [i, s] of builtIn.entries()) expect({ name: s.name, ...s.units }, s.name).toEqual(service[i]);
    expect(allSets([mine]).map((s) => [s.name, s.own])).toEqual([
      ['SI', false],
      ['engineering', false],
      ['field', false],
      ['My units', true],
    ]);
    expect(allSets([mine])[3]?.label).toBe('My units');
  });
  it('are found by name, SI for one that no set has', () => {
    expect(setNamed('field', [mine]).label).toBe('Field');
    expect(setNamed('My units', [mine]).units.temperature).toBe('R');
    expect(setNamed('gone', [mine]).name).toBe('SI');
  });
  it("go to the service by name, or the user's whole", () => {
    expect(serviceOption('engineering', [mine])).toBe('engineering');
    expect(serviceOption('My units', [mine])).toEqual({ name: 'My units', ...mine.units });
    expect(serviceOption('gone', [mine])).toBe('SI');
  });
  it('are named afresh, never as another, case aside', () => {
    expect(freshName([])).toBe('My units');
    expect(freshName([mine])).toBe('My units 2');
    expect(freshName([mine, { ...mine, name: 'my units 2' }])).toBe('My units 3');
    expect(freshName([], 'SI')).toBe('SI 2');
  });
  it("refuse a blank name, reflux's, or one taken; a set keeps its own", () => {
    expect(badName('  ', [])).toMatch(/needs a name/);
    expect(badName('si', [])).toMatch(/reflux's own/);
    expect(badName('Engineering ', [])).toMatch(/reflux's own/);
    expect(badName('my UNITS', [mine])).toMatch(/already/);
    expect(badName('My units', [mine], 'My units')).toBeNull();
    expect(badName('Plant', [mine])).toBeNull();
  });
  it('are read back from settings only whole and well named', () => {
    const raw = [
      mine,
      { name: 'SI', units: si },
      { ...mine },
      { name: 'Half', units: { temperature: 'K' } },
      { name: 3, units: si },
      null,
      'x',
      { name: ' Plant ', units: { ...si, extra: 'y' } },
    ];
    expect(parseOwnSets(raw)).toEqual([mine, { name: 'Plant', units: si }]);
    expect(parseOwnSets({})).toEqual([]);
  });
});
