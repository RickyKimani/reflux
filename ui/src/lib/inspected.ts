// What a basis editor puts in the right pane (step 8): its selection's
// details, in sections of rows, each with its source on hover. Otherwise the
// pane is the last solve's results (Inspector.svelte).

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
