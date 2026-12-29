// What sets each flow in a run through time (M13 step 17), as reflux/flows
// says it, in the words of the run's setup, and what would set one that
// nothing does.

import { tableAt, type Table } from './basis';
import type { SheetUnit } from './diagram';
import { amountText, inputAt, type Inputs } from './planform';
import { shownQuantity } from './unitform';

export interface Flow {
  stream: string;
  /** The feed or the vessel it leaves. */
  from: string;
  feed: boolean;
  along: string[];
  /** The vessel it reaches; '' where it leaves the flowsheet. */
  into: string;
  setter: '' | 'feed' | 'given' | 'valve' | 'pressure';
  key: string;
  controller: string;
  why: string;
  gives: string[];
}
export interface Flows {
  flows: Flow[] | null;
  /** Why no run could be made whatever set them, and the unit that's of. */
  why: string;
  unit: string;
}

/** What would set a flow nothing does: a valve put on it, one that's there opened, or a flow given. */
export type Remedy =
  { act: 'valve'; label: string; stream: string } | { act: 'key'; label: string; unit: string; key: string };

export interface FlowRow {
  /** Where it goes: `drum → gas → fuel gas`. */
  path: string;
  /** What sets it; '' where nothing does. */
  by: string;
  /** How much, and what moves that. */
  how: string;
  /** Why nothing sets it, or more than one thing does. */
  why: string;
  remedies: Remedy[];
}

const nothing = (f: Flow): boolean => f.why.startsWith('nothing sets the flow of');

export function flowRows(a: Flows | null, units: readonly SheetUnit[], inputs: readonly Inputs[]): FlowRow[] {
  return (a?.flows ?? []).map((f) => {
    const path = [...(f.feed ? [] : [f.from]), ...f.along, ...(f.into ? [f.into] : [])].join(' → ');
    const input = inputAt(inputs, f.key);
    const by = {
      '': '',
      feed: 'the feed’s flow',
      given: 'the flow it’s given',
      valve: `${input?.of.name ?? 'its valve'}’s opening`,
      pressure: `what holds ${f.from} at its pressure`,
    }[f.setter];
    const how = [
      input ? amountText(shownQuantity(input.input.text)) : '',
      f.controller ? `moved by the controller ${f.controller}` : '',
    ];
    return {
      path,
      by,
      how: how.filter(Boolean).join(', '),
      why: nothing(f) ? '' : f.why,
      remedies: remedies(f, units),
    };
  });
}

function remedies(f: Flow, units: readonly SheetUnit[]): Remedy[] {
  if (!nothing(f)) return [];
  const valve = units.find((u) => u.type === 'valve' && u.ports.some((p) => f.along.includes(p.stream)));
  const flow = f.gives.find((k) => k.endsWith('_flow'));
  return [
    valve
      ? { act: 'key', label: `Give ${valve.name} an opening`, unit: valve.name, key: 'opening' }
      : { act: 'valve', label: 'Put a valve on it', stream: f.stream },
    ...(flow ? [{ act: 'key' as const, label: 'Give it a flow', unit: f.from, key: flow }] : []),
  ];
}

/** What a run from each vessel's own start still needs given, and the setting that gives it. */
export interface Lack {
  why: string;
  label: string;
  unit: string;
  key: string;
}

/**
 * What the file leaves out that a run from the steady solution has no need of:
 * what a vessel starts with, and the size of a valve, which its steady flow
 * would have said.
 */
export function startLacks(a: Flows | null, values: Table | null, inputs: readonly Inputs[]): Lack[] {
  if (!a?.flows) return [];
  const of = (unit: string) => tableAt(values ?? undefined, 'unit', unit);
  // '' for one that is no unit of the file's: `of` it is nothing.
  const vessels = new Set(a.flows.flatMap((f) => [f.feed ? '' : f.from, f.into]));
  const valves = a.flows.filter((f) => f.setter === 'valve').map((f) => inputAt(inputs, f.key)?.of.name ?? '');
  return [
    ...[...vessels]
      .filter((v) => of(v) && !tableAt(of(v) ?? undefined, 'start'))
      .map((unit) => ({
        why: `${unit} has no start of its own`,
        label: `Give ${unit} its start`,
        unit,
        key: 'start.T',
      })),
    ...valves
      .filter((v) => of(v) && of(v)?.Kv === undefined)
      .map((unit) => ({
        why: `${unit} has no size, and there’s no steady flow to size it by`,
        label: `Give ${unit} its Kv`,
        unit,
        key: 'Kv',
      })),
  ];
}

/** Why a run can't be made yet, in a line; '' for one that can. `lacks` are what its start still needs. */
export function notReady(a: Flows | null, lacks?: readonly Lack[]): string {
  if (!a) return '';
  const f = a.flows?.find((x) => x.why);
  if (f) return nothing(f) ? `nothing sets the flow of ${f.stream} out of ${f.from}` : f.why;
  return a.why ? [a.unit, a.why].filter(Boolean).join(': ') : (lacks?.[0]?.why ?? '');
}
