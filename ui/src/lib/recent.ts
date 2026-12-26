// The start page's recent flowsheets (the owner's notes, approved on
// 2026-12-21): each with its folder, when it was last opened, its model and
// its counts, from the service's outline of its text, read on showing.

import type { DocumentSymbol } from './lsp';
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
