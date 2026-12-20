// Unit sets (D12, step 8): reflux's three and the user's own, a unit for each
// quantity. The service converts; this only names, keeps and checks the
// sets. The service is started in one (initialize's `units`): a name of
// reflux's, or a set of the user's as `{name, temperature: "R", …}`.

/** The quantities a set names, by the service's keys (service/units.v). */
export const quantities = [
  { key: 'temperature', label: 'Temperature' },
  { key: 'pressure', label: 'Pressure' },
  { key: 'molar_flow', label: 'Molar flow' },
  { key: 'mass_flow', label: 'Mass flow' },
  { key: 'volume_flow', label: 'Volume flow' },
  { key: 'power', label: 'Power' },
  { key: 'molar_enthalpy', label: 'Molar enthalpy' },
  { key: 'specific_enthalpy', label: 'Specific enthalpy' },
  { key: 'fraction', label: 'Fractions' },
] as const;

export type Quantity = (typeof quantities)[number]['key'];
export type Units = Record<Quantity, string>;

export interface UnitSetDef {
  /** reflux's id (SI, engineering, field), or the user's name for it. */
  name: string;
  /** As the menus show it. */
  label: string;
  units: Units;
  own: boolean;
}

/** reflux's sets, as the service has them (service/units.v). */
export const builtIn: readonly UnitSetDef[] = [
  {
    name: 'SI',
    label: 'SI',
    own: false,
    units: {
      temperature: 'K',
      pressure: 'Pa',
      molar_flow: 'mol/s',
      mass_flow: 'kg/s',
      volume_flow: 'm3/s',
      power: 'W',
      molar_enthalpy: 'J/mol',
      specific_enthalpy: 'J/kg',
      fraction: '',
    },
  },
  {
    name: 'engineering',
    label: 'SI, °C, bar',
    own: false,
    units: {
      temperature: 'degC',
      pressure: 'bar',
      molar_flow: 'kmol/h',
      mass_flow: 'kg/h',
      volume_flow: 'm3/h',
      power: 'kW',
      molar_enthalpy: 'kJ/mol',
      specific_enthalpy: 'kJ/kg',
      fraction: '%',
    },
  },
  {
    name: 'field',
    label: 'Field',
    own: false,
    units: {
      temperature: 'degF',
      pressure: 'psi',
      molar_flow: 'lbmol/h',
      mass_flow: 'lb/h',
      volume_flow: 'gal/min',
      power: 'Btu/h',
      molar_enthalpy: 'Btu/lbmol',
      specific_enthalpy: 'Btu/lb',
      fraction: '%',
    },
  },
];

/** A set of the user's, as settings keep it. */
export interface OwnSet {
  name: string;
  units: Units;
}

/** Whether a name, trimmed, is one of reflux's sets', case aside. */
const isBuiltIn = (name: string) => builtIn.some((b) => b.name.toLowerCase() === name.toLowerCase());

/** Every set: reflux's, then the user's in the order made. */
export function allSets(own: readonly OwnSet[]): UnitSetDef[] {
  return [...builtIn, ...own.map((o) => ({ name: o.name, label: o.name, units: o.units, own: true }))];
}

/** The set a name chooses, or SI's. */
export function setNamed(name: string, own: readonly OwnSet[]): UnitSetDef {
  return allSets(own).find((s) => s.name === name) ?? (builtIn[0] as UnitSetDef);
}

/** What initialize is sent: reflux's set by its name, the user's whole. */
export function serviceOption(name: string, own: readonly OwnSet[]): string | Record<string, string> {
  const s = setNamed(name, own);
  return s.own ? { name: s.name, ...s.units } : s.name;
}

/** A name no set has yet: "My units", "My units 2", … */
export function freshName(own: readonly OwnSet[], base = 'My units'): string {
  const taken = new Set(allSets(own).map((s) => s.name.toLowerCase()));
  if (!taken.has(base.toLowerCase())) return base;
  for (let i = 2; ; i++) if (!taken.has(`${base} ${i}`.toLowerCase())) return `${base} ${i}`;
}

/** Why a name can't be a set's (blank, reflux's, or taken), or null. */
export function badName(name: string, own: readonly OwnSet[], self?: string): string | null {
  const n = name.trim();
  if (n === '') return 'A unit set needs a name';
  if (isBuiltIn(n)) return `“${n}” is the name of one of reflux's own sets`;
  if (own.some((o) => o.name !== self && o.name.toLowerCase() === n.toLowerCase()))
    return `There is a unit set called “${n}” already`;
  return null;
}

/** The user's sets as settings had them, each kept only if it's whole and named well. */
export function parseOwnSets(raw: unknown): OwnSet[] {
  if (!Array.isArray(raw)) return [];
  const out: OwnSet[] = [];
  for (const x of raw) {
    // Anything without a string name goes: a null, a number, a string.
    const o = (x ?? {}) as { name?: unknown; units?: unknown };
    if (typeof o.name !== 'string' || badName(o.name, out) !== null) continue;
    const u = (o.units && typeof o.units === 'object' ? o.units : {}) as Record<string, unknown>;
    if (!quantities.every((q) => typeof u[q.key] === 'string')) continue;
    out.push({
      name: o.name.trim(),
      units: Object.fromEntries(quantities.map((q) => [q.key, u[q.key] as string])) as Units,
    });
  }
  return out;
}

/** Each quantity's units a set may take, as the service's initialize gave them. */
export type Choices = Partial<Record<Quantity, string[]>>;
