// What a basis editor puts in the inspector (step 8): its selection's
// details, in sections of rows, each with its source on hover. The tree's
// selection is the inspector's otherwise.

export interface InspectedRow {
  key: string;
  value: string;
  unit?: string;
  /** Where it comes from: a file and line, a paper. */
  source?: string;
  mono?: boolean;
}

export interface Inspected {
  /** The document and the editor it's for: shown while that tab is active. */
  uri: string;
  kind: 'components' | 'models' | 'reactions';
  title: string;
  detail: string;
  sections: { label: string; rows: InspectedRow[]; note?: string }[];
}

/**
 * A value typed in the inspector, as `reflux/edit`'s `set` takes it (JSON,
 * written back as TOML writes it): a number, true or false, a list, a
 * string in double or single quotes, or else the text itself as a string,
 * so a quantity or an expression needn't be quoted (`240 K`, `2*x`).
 */
export function typedValue(text: string): unknown {
  const t = text.trim();
  try {
    return JSON.parse(t);
  } catch {
    const lit = /^'([^']*)'$/.exec(t);
    return lit ? lit[1] : t;
  }
}

/**
 * A value's text in its field: a string as itself, unquoted, where typing
 * it back so gives the same string (`cold`, `230 K`); anything else as
 * the file writes it (a number, a list, `"true"`, a string with an escape).
 */
export function fieldText(toml: string): string {
  const t = toml.trim();
  const m = /^"([^"\\]*)"$/.exec(t) ?? /^'([^']*)'$/.exec(t);
  const s = m?.[1];
  return s !== undefined && s !== '' && typedValue(s) === s ? s : t;
}

/** A key the inspector edits in place: a bare key of a unit's or feed's own table. */
export const editableRow = (id: string, key: string): [string, string, string] | null => {
  const m = /^(unit|feed)\.([^@]+)$/.exec(id);
  return m && /^[A-Za-z_][A-Za-z0-9_-]*$/.test(key) ? [m[1] as string, m[2] as string, key] : null;
};
