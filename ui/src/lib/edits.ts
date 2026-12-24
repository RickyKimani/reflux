// Text edits (D5: the text is the model). The service's `reflux/edit`
// answers LSP text edits on the text it was given; they're applied here
// together, as one change, and a change of text is handed to the editor as
// the smallest single replacement, so that it's one step to undo and the
// cursor elsewhere stays put.

import { offsetAt, type Range } from './lsp';

export interface TextEdit {
  range: Range;
  newText: string;
}

/**
 * The text with every edit made, each edit's range taken in the text as
 * given (LSP's rule), so they mustn't overlap. Throws if two do.
 */
export function applyEdits(text: string, edits: TextEdit[]): string {
  const spans = edits
    .map((e) => ({ start: offsetAt(text, e.range.start), end: offsetAt(text, e.range.end), newText: e.newText }))
    // Two inserts at one place keep their order: sort is stable.
    .sort((a, b) => a.start - b.start || a.end - b.end);
  let out = '';
  let at = 0;
  for (const s of spans) {
    if (s.end < s.start) throw new Error(`an edit ends before it starts, at ${s.start}`);
    if (s.start < at) throw new Error(`two edits overlap at ${s.start}`);
    out += text.slice(at, s.start) + s.newText;
    at = s.end;
  }
  return out + text.slice(at);
}

/** One of the editor's changes: its place in the text before it (UTF-16 units), and what replaced it. */
export interface TextChange {
  range: Range;
  offset: number;
  length: number;
  text: string;
}

/** One of didChange's contentChanges: a range and its text, or the whole text. */
export type ContentChange = { range: Range; text: string } | { text: string };

/**
 * What didChange sends for `before` made `after`: the editor's changes, in
 * order, where they make `after` of `before` (each applied to the text the
 * one before it left, as LSP applies them); else the whole text, so the
 * service's copy can't come apart from the editor's. Step 17: a keystroke
 * on a 120 kB file, sent whole, took 45 to 60 ms through Tauri's pipe.
 */
export function contentChanges(before: string, after: string, changes: readonly TextChange[]): ContentChange[] {
  if (changes.length) {
    let t = before;
    for (const c of changes) t = t.slice(0, c.offset) + c.text + t.slice(c.offset + c.length);
    if (t === after) return changes.map((c) => ({ range: c.range, text: c.text }));
  }
  return [{ text: after }];
}

/** One replacement turning `a` into `b`: [start, end) of `a`, and what goes there. */
export interface Replacement {
  start: number;
  end: number;
  text: string;
}

/**
 * The smallest single replacement turning `a` into `b`: their common start
 * and end kept. Null when they're the same. A surrogate pair is never split.
 */
export function minimalEdit(a: string, b: string): Replacement | null {
  if (a === b) return null;
  const n = Math.min(a.length, b.length);
  // A read past either text's end is NaN, never equal and no surrogate, so
  // the loops stop there of themselves.
  let start = 0;
  while (a.charCodeAt(start) === b.charCodeAt(start)) start++;
  // Not between a high surrogate and its low one.
  if (isHigh(a.charCodeAt(start - 1))) start--;
  let end = 0;
  while (end < n - start && a.charCodeAt(a.length - 1 - end) === b.charCodeAt(b.length - 1 - end)) end++;
  if (isLow(a.charCodeAt(a.length - end))) end--;
  return { start, end: a.length - end, text: b.slice(start, b.length - end) };
}

const isHigh = (c: number) => c >= 0xd800 && c <= 0xdbff;
const isLow = (c: number) => c >= 0xdc00 && c <= 0xdfff;

/**
 * A colour as #rrggbb: from #rgb, #rrggbb (alpha dropped) or rgb()/rgba().
 * Null for anything else; the tokens are all written as hex.
 */
export function hexColour(css: string): string | null {
  const s = css.trim().toLowerCase();
  let m = /^#([0-9a-f])([0-9a-f])([0-9a-f])$/.exec(s);
  if (m) return `#${m[1]}${m[1]}${m[2]}${m[2]}${m[3]}${m[3]}`;
  m = /^#([0-9a-f]{6})(?:[0-9a-f]{2})?$/.exec(s);
  if (m) return `#${m[1]}`;
  m = /^rgba?\(\s*(\d{1,3})[\s,]+(\d{1,3})[\s,]+(\d{1,3})\s*(?:[,/]\s*[\d.]+%?\s*)?\)$/.exec(s);
  if (m) {
    const parts = [m[1], m[2], m[3]].map(Number);
    if (parts.some((x) => x > 255)) return null;
    return `#${parts.map((x) => x.toString(16).padStart(2, '0')).join('')}`;
  }
  return null;
}
