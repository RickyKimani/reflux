// The examples that ship (M15's step 8): the repository's examples/, their
// words and drawings from examples.json (service/examples_test.v writes it,
// so nothing is solved or read to show them), their texts part of the
// application itself, so opening one is always a copy.

import type { LoadedSheet } from './diagram';
import type { Phases } from './sketch';
import { version } from '../../package.json';
import list from './examples.json';

export type Level = 'Beginner' | 'Intermediate' | 'Advanced' | 'Expert';

export interface Example {
  file: string;
  title: string;
  level: Level;
  about: string;
  /** There's a lesson on it: examples/lessons/ has its PDF. */
  lesson: boolean;
  sheet: LoadedSheet;
  phases: Phases;
}

export const examples = list as unknown as Example[];

const named = (names: string[]): Example[] => names.flatMap((n) => examples.filter((e) => e.file === `${n}.toml`));

/** What's said above the examples. */
export const aboutExamples =
  "Each one is solved and ready to change. Opening one makes a copy, so you can't spoil it. " +
  'What to look at and what to try are at the top of its text (Ctrl+E).';

/** The ones a first start begins with: the easiest first, then what else reflux can do. */
export const starters = named([
  'first-flash',
  'heat-exchanger',
  'fridge',
  'steam-power',
  'first-column',
  'ammonia-loop',
  'co2-wash',
  'methanol-plant',
]);

/** The ones beside a list of recent files: one of each level. */
export const besideRecent = named(['steam-power', 'co2-wash', 'methanol-plant', 'fuel-cell']);

/** The examples by level, in the index's order. */
export function byLevel(): { level: Level; examples: Example[] }[] {
  const out: { level: Level; examples: Example[] }[] = [];
  for (const e of examples) {
    const last = out.at(-1);
    if (last?.level === e.level) last.examples.push(e);
    else out.push({ level: e.level, examples: [e] });
  }
  return out;
}

/** An example's lesson, as this version of reflux has it: a PDF, which GitHub shows. */
export const lessonOf = (e: Example): string =>
  `https://github.com/RickyKimani/reflux/blob/v${version}/examples/lessons/${e.file.slice(0, -'.toml'.length)}.pdf`;

/** How many of `n` fill whole rows of `across`, one row at least. */
export const wholeRows = (n: number, across: number): number => Math.max(across, Math.floor(n / across) * across);

/** A copy's name among the names taken: `fridge.toml`, then `fridge-2.toml`. */
export function copyName(file: string, taken: readonly string[]): string {
  const stem = file.slice(0, -'.toml'.length);
  let name = file;
  for (let i = 2; taken.includes(name); i++) name = `${stem}-${i}.toml`;
  return name;
}

// Stryker disable next-line all: Vite reads these two arguments as they're written, before anything runs
const texts = import.meta.glob<string>('../../../examples/*.toml', { query: '?raw', import: 'default' });

/** An example's text, as it ships. */
export async function textOf(e: Example): Promise<string> {
  const load = texts[`../../../examples/${e.file}`];
  if (!load) throw new Error(`${e.file} isn't one of the examples`);
  return load();
}
