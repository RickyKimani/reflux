// An open document: a flowsheet's text, what was last saved, its version for
// the service, what the service said of it, and whether its file changed on
// disk while it was open.

import type { Diagnostic, DocumentSymbol } from './lsp';
import type { LastResult } from './recent';
import type { SolveSummary } from './tree';

export interface Doc {
  uri: string;
  /** Its file, or null until it's saved. */
  path: string | null;
  name: string;
  text: string;
  /** The text as last read or saved: the document is unsaved when they differ. */
  saved: string;
  version: number;
  /** The version the service last checked: its diagnostics' (0 before any). */
  checked: number;
  /** The file's modification time when last read or written, ms. */
  modified: number | null;
  diagnostics: Diagnostic[];
  outline: DocumentSymbol[];
  /**
   * The text the outline was made from: its lines are that text's, so the
   * tree reads table headers there, not in a text edited since (each row
   * below an added line would read the line above its own).
   */
  outlineText: string;
  /** The model's name, for the basis chip and the tree. */
  model: string;
  /** Its streams by name, as its text last loaded. */
  streams: string[];
  solve: SolveSummary | null;
  /** How the solve in `solve` went and each stream's phase in it, for the start page. */
  result: Omit<LastResult, 'text'> | null;
  /** Its file changed or went on disk while it had unsaved changes. */
  outside: 'changed' | 'deleted' | null;
  /**
   * The texts edits replaced before the editor had loaded, oldest first: the
   * steps its undo history begins with, and Undo's own until then.
   */
  before: string[];
}

export function newDoc(uri: string, path: string | null, name: string, text: string, modified: number | null): Doc {
  return {
    uri,
    path,
    name,
    text,
    saved: path === null ? '' : text,
    version: 1,
    checked: 0,
    modified,
    diagnostics: [],
    outline: [],
    outlineText: '',
    model: '',
    streams: [],
    solve: null,
    result: null,
    outside: null,
    before: [],
  };
}

export const unsaved = (d: Doc): boolean => d.text !== d.saved;

/**
 * Whether a new outline is ignored for the last: it's empty because the
 * text doesn't parse as TOML (a syntax diagnostic), and there was one.
 */
export function keepOutline(d: Pick<Doc, 'outline' | 'diagnostics'>, outline: unknown[]): boolean {
  return outline.length === 0 && d.outline.length > 0 && d.diagnostics.some((x) => x.code === 'syntax');
}

/** What to do on finding a document's file as it is now on disk. */
export type Outside = 'none' | 'reload' | 'ask' | 'deleted';

/**
 * A file changed on disk: a document without unsaved changes takes the new
 * text; one with them asks (once for each change); a file gone is said once.
 */
export function judge(d: Doc, modified: number | null): Outside {
  if (d.path === null) return 'none';
  if (modified === null) return d.outside === 'deleted' ? 'none' : 'deleted';
  if (modified === d.modified) return 'none';
  if (!unsaved(d)) return 'reload';
  return d.outside === 'changed' ? 'none' : 'ask';
}

/** The window's title: the active document, a dot when it's unsaved. */
export function windowTitle(d: Doc | null): string {
  if (!d) return 'reflux';
  return `${d.name}${unsaved(d) ? ' ●' : ''} — reflux`;
}

/**
 * A new flowsheet's text: the header, and the basis first, as DWSIM's new
 * simulation asks for it (components, then the model).
 */
export const newFlowsheet = `# A new flowsheet: its components and model first, then its units.
format = 10

[components]
names = []

[model]
equation = "PR"
`;

const families: Record<string, string> = {
  PR: 'Peng–Robinson',
  PR78: 'Peng–Robinson 1978',
  SRK: 'Soave–Redlich–Kwong',
  RK: 'Redlich–Kwong',
  VDW: 'van der Waals',
  LKP: 'Lee–Kesler–Plöcker',
  CPA: 'CPA',
  'PC-SAFT': 'PC-SAFT',
  'IAPWS-95': 'IAPWS-95',
  IF97: 'IAPWS-IF97',
  ideal: 'Ideal gas',
};

/** A model's name for the basis chip, from the report's `model` section. */
export function modelName(m: { equation?: string; liquid?: string; vapour?: string } | null | undefined): string {
  if (!m) return '';
  if (m.equation) return families[m.equation] ?? m.equation;
  if (m.liquid) return m.vapour ? `${m.liquid} · ${families[m.vapour] ?? m.vapour}` : m.liquid;
  return '';
}
