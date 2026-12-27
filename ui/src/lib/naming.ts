// Naming a variable in an expression (M15's D9): what's being typed at the
// caret, what could finish it, and where a chosen variable goes. The streams,
// the units and their variables are the service's (`reflux/variables`), each
// spelt as it spells it.

/** A stream's or a unit's variable: `product.y[CH4]`, the mole fraction of methane in product. */
export interface Variable {
  name: string;
  component: string;
  text: string;
  words: string;
  shown: { value: number | null; unit: string };
  why: string;
}

/** What an expression may name: a stream, or a unit with a heat or a work. */
export interface Scope {
  name: string;
  what: 'stream' | 'unit';
  type: string;
}

/** A name as an expression has it: in quotes where it isn't one word. */
export const spelt = (name: string): string => (/^[A-Za-z_]\w*$/.test(name) ? name : `'${name}'`);

/** What's being typed at the caret: a scope's name, or, past its point, a variable of it. */
export interface Typed {
  start: number;
  end: number;
  /** The scope, once its point is typed; null while its own name is. */
  of: string | null;
  text: string;
}

const token = /('[^']*'?|[A-Za-z_]\w*)(\.([A-Za-z_]\w*)?(\[[^\]]*\]?)?)?/g;

/** The name the caret is in or just after; null where it's in none. */
export function typedAt(text: string, caret: number): Typed | null {
  for (const m of text.matchAll(token)) {
    const start = m.index;
    const end = start + m[0].length;
    if (start >= caret || end < caret) continue;
    // 5 bar's unit, and 1e5's e: a number's, not names.
    if (/[\d.]\s*$/.test(text.slice(0, start))) return null;
    const name = m[1] as string;
    const own = start + name.length;
    if (caret <= own) return { start, end, of: null, text: text.slice(start, caret) };
    return { start, end, of: name.replace(/'/g, ''), text: text.slice(own + 1, caret) };
  }
  return null;
}

/** One way to finish a name: what to put, and what it is. */
export interface Finish {
  text: string;
  words: string;
  /** A scope's, whose variable is still to name. */
  more: boolean;
}

/** At most this many are offered at once. */
const most = 8;

const ranked = <T>(all: readonly T[], typed: string, name: (x: T) => string): T[] => {
  const q = typed.toLowerCase();
  const at = (x: T) => name(x).toLowerCase().indexOf(q);
  const first = all.filter((x) => at(x) === 0);
  return [...first, ...all.filter((x) => at(x) > 0)].slice(0, most);
};

/** The scopes whose names begin with, then hold, what's typed. */
export function scopeFinishes(t: Typed, scopes: readonly Scope[]): Finish[] {
  const typed = t.text.replace(/'/g, '');
  if (!typed || t.of !== null) return [];
  return ranked(scopes, typed, (s) => s.name).map((s) => ({
    text: `${spelt(s.name)}.`,
    words: s.what === 'unit' ? s.type.replace(/_/g, ' ') : 'stream',
    more: true,
  }));
}

/** A scope's variables whose names begin with, then hold, what's typed past its point; none once one is whole. */
export function variableFinishes(t: Typed, of: readonly Variable[]): Finish[] {
  if (t.of === null) return [];
  const past = spelt(t.of).length + 1;
  const own = (v: Variable) => v.text.slice(past);
  const found = ranked(of, t.text, own);
  if (found.length === 1 && found[0] && own(found[0]) === t.text) return [];
  return found.map((v) => ({ text: v.text, words: v.words, more: false }));
}

/** A name being typed finished: the text, and where its caret goes. */
export function finished(text: string, t: Typed, by: Finish): { text: string; caret: number } {
  return { text: text.slice(0, t.start) + by.text + text.slice(t.end), caret: t.start + by.text.length };
}

const alone = /^\s*('[^']+'|[A-Za-z_]\w*)\.[A-Za-z_]\w*(\[[^\]]*\])?\s*$/;

/** A variable chosen: in place of one that's there alone (or of nothing), else put where the caret was. */
export function putIn(text: string, caret: number, variable: string): { text: string; caret: number } {
  if (!text.trim() || alone.test(text)) return { text: variable, caret: variable.length };
  const before = text.slice(0, caret);
  const after = text.slice(caret);
  const gap = /[\w\])']$/.test(before) ? ' ' : '';
  const next = /^[\w('[]/.test(after) ? ' ' : '';
  return { text: before + gap + variable + next + after, caret: (before + gap + variable).length };
}

const labels: Record<string, string> = {
  T: 'Temperature',
  P: 'Pressure',
  F: 'Molar flow',
  h: 'Molar enthalpy',
  vf: 'Vapour fraction',
  n: 'A component’s molar flow',
  y: 'A component’s mole fraction',
  duty: 'Heat added',
  work: 'Work put in',
  condenser: 'Condenser’s heat',
  reboiler: 'Reboiler’s heat',
};
/** A variable, or a family of them, by its name in its stream's or unit's list. */
export const variableLabel = (name: string): string => labels[name] ?? name;
