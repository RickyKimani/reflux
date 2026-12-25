// The shapes of the service's answers this application reads (LSP's, and
// docs/service.md's), and positions: UTF-16, as the session asks for.

export interface Position {
  line: number;
  character: number;
}

export interface Range {
  start: Position;
  end: Position;
}

export interface Diagnostic {
  range: Range;
  severity?: number;
  code?: string;
  source?: string;
  message: string;
  /** What a finding still to do is of: the unit, its setting, and the ones any of which would do. */
  data?: { unit: string; key: string; one_of: string[] };
}

/**
 * A finding that's still to do, not wrong: a port with no stream yet, a feed
 * no unit takes, no unit or component yet (docs/service.md's "unfinished").
 */
export const isUnfinished = (d: Diagnostic): boolean => d.code === 'unfinished';

export interface DocumentSymbol {
  name: string;
  detail?: string;
  kind: number;
  range: Range;
  selectionRange: Range;
  children?: DocumentSymbol[];
}

/** The offset of a position in `text`, UTF-16 units as JavaScript's strings are. */
export function offsetAt(text: string, p: Position): number {
  let line = 0;
  let i = 0;
  while (line < p.line) {
    const nl = text.indexOf('\n', i);
    if (nl < 0) return text.length;
    i = nl + 1;
    line++;
  }
  const end = text.indexOf('\n', i);
  const lineEnd = end < 0 ? text.length : end;
  return Math.min(i + Math.max(p.character, 0), lineEnd);
}

/** The position of an offset in `text`. */
export function positionAt(text: string, offset: number): Position {
  const o = Math.min(Math.max(offset, 0), text.length);
  let line = 0;
  let start = 0;
  for (let i = text.indexOf('\n'); i >= 0 && i < o; i = text.indexOf('\n', i + 1)) {
    line++;
    start = i + 1;
  }
  return { line, character: o - start };
}

/** Whether `p` is inside `r`, its end included. */
export function contains(r: Range, p: Position): boolean {
  const after = p.line > r.start.line || (p.line === r.start.line && p.character >= r.start.character);
  const before = p.line < r.end.line || (p.line === r.end.line && p.character <= r.end.character);
  return after && before;
}
