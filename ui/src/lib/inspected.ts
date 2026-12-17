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
