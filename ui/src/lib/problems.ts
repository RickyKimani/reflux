// Messages and F8 (docs/ui-design.md's Navigation): every problem of the open
// documents, from their diagnostics and their last solves, in the files'
// order, and the next or previous one from where one is.

import { isUnfinished, type Diagnostic } from './lsp';

export type Severity = 'error' | 'warning' | 'unfinished' | 'info';

export interface Problem {
  uri: string;
  severity: Severity;
  message: string;
  /** Its line, 0-based, or null for none. */
  line: number | null;
  character: number;
  /** The unit it's about, or ''. */
  unit: string;
  /** The unit's setting still to give, for its form to go to. */
  key?: string;
  source: 'file' | 'solve' | 'service';
}

const severityOf = (d: Diagnostic): Severity =>
  isUnfinished(d)
    ? 'unfinished'
    : d.severity === 2
      ? 'warning'
      : d.severity === 3 || d.severity === 4
        ? 'info'
        : 'error';

/** A document's findings; one still to do in a unit says what to do, by `toDo`, in place of the file's words. */
export function fromDiagnostics(
  uri: string,
  ds: readonly Diagnostic[],
  unitAt: (line: number) => string,
  toDo: (lack: NonNullable<Diagnostic['data']>, message: string) => string = (_, m) => m,
): Problem[] {
  return ds.map((d) => ({
    uri,
    severity: severityOf(d),
    message: d.data ? toDo(d.data, d.message) : d.message,
    line: d.range.start.line,
    character: d.range.start.character,
    unit: d.data?.unit || unitAt(d.range.start.line),
    ...(d.data ? { key: d.data.key } : {}),
    source: 'file',
  }));
}

/** A solve's report's problems: its error and each unit's warnings. */
export function fromReport(
  uri: string,
  report: {
    error: { unit: string; message: string; line: number } | null;
    units: { name: string; warnings: string[] }[];
  },
  lineOfUnit: (name: string) => number | null,
): Problem[] {
  const out: Problem[] = [];
  if (report.error) {
    const e = report.error;
    out.push({
      uri,
      severity: 'error',
      message: e.message,
      line: e.line > 0 ? e.line - 1 : e.unit ? lineOfUnit(e.unit) : null,
      character: 0,
      unit: e.unit,
      source: 'solve',
    });
  }
  for (const u of report.units) {
    for (const w of u.warnings) {
      out.push({
        uri,
        severity: 'warning',
        message: w,
        line: lineOfUnit(u.name),
        character: 0,
        unit: u.name,
        source: 'solve',
      });
    }
  }
  return out;
}

/** In the files' order (as `uris` lists them), then by line; no line last. */
export function sorted(ps: readonly Problem[], uris: readonly string[]): Problem[] {
  const doc = (p: Problem) => {
    const i = uris.indexOf(p.uri);
    return i < 0 ? uris.length : i;
  };
  const line = (p: Problem) => (p.line === null ? Number.MAX_SAFE_INTEGER : p.line);
  // Equals keep their order: sort is stable (ES2019).
  return [...ps].sort((a, b) => doc(a) - doc(b) || line(a) - line(b) || a.character - b.character);
}

/**
 * The problem F8 (dir 1) or Shift+F8 (dir −1) goes to: the one after (or
 * before) the last one gone to, if it's still listed; else the first after
 * (before) where the cursor is, round the end. -1 when there are none.
 */
export function step(
  list: readonly Problem[],
  last: Problem | null,
  at: { uri: string; line: number } | null,
  dir: 1 | -1,
  uris: readonly string[],
): number {
  const n = list.length;
  if (n === 0) return -1;
  const i = last ? list.indexOf(last) : -1;
  if (i >= 0) return (i + dir + n) % n;
  if (!at) return dir === 1 ? 0 : n - 1;
  const key = (uri: string, line: number) => {
    const d = uris.indexOf(uri);
    return (d < 0 ? uris.length : d) * 1e9 + line;
  };
  const here = key(at.uri, at.line);
  const keys = list.map((p) => key(p.uri, p.line ?? 1e8));
  if (dir === 1) {
    const j = keys.findIndex((k) => k > here);
    return j < 0 ? 0 : j;
  }
  for (let j = n - 1; j >= 0; j--) if ((keys[j] ?? 0) < here) return j;
  return n - 1;
}
