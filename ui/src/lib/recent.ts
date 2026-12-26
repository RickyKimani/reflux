// The start page's recent flowsheets (the owner's notes, approved on
// 2026-12-21; drawn since M15's step 9): each with its folder, when it was
// last opened, its model and its counts, from the service's outline of its
// text, and its drawing, read on showing; and its last result, kept with the
// settings for as long as the file's text is the one that was solved.

import { sentence, type LoadedSheet, type Sheet } from './diagram';
import type { DocumentSymbol } from './lsp';
import { mostUnits, phases, type Phase, type Phases } from './sketch';
import { buildTree, componentCount } from './tree';

export interface Summary {
  model: string;
  components: number;
  feeds: number;
  units: number;
}

/** A flowsheet's model and counts, as the tree and the toolbar's chip count them. */
export function summaryOf(text: string, outline: readonly DocumentSymbol[], model: string): Summary {
  const tree = buildTree({
    text,
    outline,
    diagnostics: [],
    solve: null,
    streams: [],
    units: 'SI',
    model,
    waiting: [],
  });
  const sheet = tree.find((s) => s.id === 'flowsheet')?.children ?? [];
  const count = (id: string) => sheet.find((c) => c.id === id)?.count ?? 0;
  return {
    model,
    components: componentCount(text, outline),
    feeds: count('flowsheet.feeds'),
    units: count('flowsheet.units'),
  };
}

/** A recent file as the start page last looked at it. */
export interface Look {
  /** Its file's time then: one changed since is looked at again. Null for an open document's, always looked at again. */
  modified: number | null;
  /** It isn't where it was. */
  gone: boolean;
  /** Its text's fingerprint, which its last result must have to be shown. */
  text: string;
  /** Its model and counts, if it reads as a flowsheet. */
  summary: Summary | null;
  sheet: LoadedSheet | null;
  /** Why it isn't drawn, a sentence; '' when it is. */
  why: string;
}

export const goneLook: Look = { modified: null, gone: true, text: '', summary: null, sheet: null, why: '' };

/** A file that's there and can't be shown: why. */
export const badLook = (modified: number | null, text: string, why: string): Look => ({
  modified,
  gone: false,
  text,
  summary: null,
  sheet: null,
  why,
});

/** Why a flowsheet that reads isn't drawn: too large to be, not loading, or nothing on it yet. */
export function whyNotDrawn(summary: Summary, sheet: Sheet | null): string {
  if (summary.units > mostUnits) return `Its ${summary.units} units are too many to draw here.`;
  if (!sheet?.units) return sentence((sheet?.why ?? 'it has not loaded').replace(/^the file has not loaded yet: /, ''));
  return sheet.units.length || sheet.feeds.length ? '' : 'Nothing on its diagram yet.';
}

/** A flowsheet's last result: the text it's of, how it went and each stream's phase. */
export interface LastResult {
  text: string;
  state: 'solved' | 'warning' | 'failed';
  phases: Phases;
}

/**
 * A text's fingerprint: its length and 53 bits of it (cyrb53). It only has
 * to tell a file's text from what it was, on the same computer.
 */
export function fingerprint(text: string): string {
  let a = 0xdeadbeef;
  let b = 0x41c6ce57;
  for (let i = 0; i < text.length; i++) {
    const c = text.charCodeAt(i);
    a = Math.imul(a ^ c, 2654435761);
    b = Math.imul(b ^ c, 1597334677);
  }
  a = Math.imul(a ^ (a >>> 16), 2246822507) ^ Math.imul(b ^ (b >>> 13), 3266489909);
  b = Math.imul(b ^ (b >>> 16), 2246822507) ^ Math.imul(a ^ (a >>> 13), 3266489909);
  return `${text.length}.${(4294967296 * (2097151 & b) + (a >>> 0)).toString(36)}`;
}

/** A last result as the settings keep it, or null for what isn't one. */
export function lastResultOf(x: unknown): LastResult | null {
  const { text, state, phases: of } = (x ?? {}) as Record<string, unknown>;
  if (typeof text !== 'string' || !(state === 'solved' || state === 'warning' || state === 'failed')) return null;
  const kept = Object.entries(of ?? {}).filter((e): e is [string, Phase] => phases.includes(e[1] as Phase));
  return { text, state, phases: Object.fromEntries(kept) };
}

/** A folder's last two names, with an ellipsis for what's before them. */
export function shortFolder(folder: string): string {
  const sep = folder.includes('\\') ? '\\' : '/';
  const names = folder.split(/[\\/]/).filter((n) => n !== '');
  return names.length <= 3 ? folder : `…${sep}${names.slice(-2).join(sep)}`;
}

/** The folder a file is in, as its path writes it. */
export function folderOf(path: string): string {
  const i = Math.max(path.lastIndexOf('/'), path.lastIndexOf('\\'));
  // A root keeps its slash: / and C:\.
  return i <= 0 || path[i - 1] === ':' ? path.slice(0, i + 1) : path.slice(0, i);
}

const two = (n: number) => String(n).padStart(2, '0');
const dayOf = (d: Date) => new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();

/**
 * When a file was last opened, in local time: today and yesterday with
 * their time, a week's days by count, older ones by date. Nothing for a time
 * not kept, or one ahead of now (a clock put back).
 */
export function whenOpened(at: number | undefined, now: number): string {
  if (at === undefined || !(at <= now)) return '';
  const a = new Date(at);
  const days = Math.round((dayOf(new Date(now)) - dayOf(a)) / 86_400_000);
  const time = `${two(a.getHours())}:${two(a.getMinutes())}`;
  if (days === 0) return `today, ${time}`;
  if (days === 1) return `yesterday, ${time}`;
  if (days < 7) return `${days} days ago`;
  return `${a.getFullYear()}-${two(a.getMonth() + 1)}-${two(a.getDate())}`;
}
