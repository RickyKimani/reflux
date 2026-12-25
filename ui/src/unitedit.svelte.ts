// A unit's form at work (the owner's review of 2026-12-23): its table as the
// file has it now, what the service says it still lacks, and its fields'
// edits made one after another, each on the text the one before left. The
// form keeps nothing of its own: what it shows is the file's.
import type { App } from './app.svelte';
import { componentNames, tableAt, type Compound, type Operation, type Table, type Unknown } from './lib/basis';
import { reason } from './diagram.svelte';
import { isLoaded, type LoadedSheet, type SheetUnit } from './lib/diagram';
import type { Lack } from './lib/unitform';
import { setNamed, type Units } from './lib/units';

export class UnitEdit {
  readonly app: App;
  readonly uri: string;
  readonly name: string;
  /** The file's values, and the document's version they were read from. */
  values = $state.raw<Table | null>(null);
  private valuesAt = $state(-1);
  compounds = $state.raw<(Compound | Unknown)[]>([]);
  /** The last change refused: the field it was of, and why. */
  refused = $state.raw<{ at: string; why: string } | null>(null);
  private queue: Promise<unknown> = Promise.resolve();
  /** The components' names the compounds were read for. */
  private named = '';

  constructor(app: App, uri: string, name: string) {
    this.app = app;
    this.uri = uri;
    this.name = name;
  }

  /** The unit's own table; null until the values are read. */
  readonly table = $derived.by((): Table | null => tableAt(this.values ?? undefined, 'unit', this.name));

  /** The flowsheet as last loaded, and the unit in it. */
  get sheet(): LoadedSheet | null {
    const s = this.app.diagramOf(this.uri).sheet;
    return isLoaded(s) ? s : null;
  }
  readonly unit = $derived.by((): SheetUnit | null => this.sheet?.units.find((u) => u.name === this.name) ?? null);

  /** What it still lacks. */
  readonly lacks = $derived.by((): Lack[] =>
    (this.app.doc(this.uri)?.diagnostics ?? []).flatMap((d) => (d.data?.unit === this.name ? [d.data] : [])),
  );

  /** The components as the file names them, the ones it knows and the ones it doesn't. */
  readonly components = $derived.by((): string[] => componentNames(this.values));

  get units(): Units {
    return setNamed(this.app.settings.units, this.app.settings.unitSets).units;
  }

  /** The values read again for the document's version: asked as it changes. */
  async read(version: number): Promise<void> {
    if (this.app.serviceState !== 'ready') return;
    const textDocument = { uri: this.uri };
    try {
      const r = await this.app.service.request<{ values: Table | null }>('reflux/values', { textDocument }).result;
      if (version < this.valuesAt) return;
      if (r.values) this.values = r.values;
      this.valuesAt = version;
      const named = JSON.stringify(tableAt(this.values ?? undefined, 'components')?.names ?? '');
      if (named !== this.named) {
        this.named = named;
        const c = await this.app.service.request<{ compounds: (Compound | Unknown)[] }>('reflux/compounds', {
          textDocument,
        }).result;
        this.compounds = c.compounds;
      }
    } catch {
      // A stopped service is said elsewhere: read again once it's back.
    }
  }

  /** Whether the values and the drawing are of the text as it is. */
  private get fresh(): boolean {
    const v = this.app.doc(this.uri)?.version;
    return v !== undefined && this.valuesAt === v && this.app.diagramOf(this.uri).fresh;
  }

  private async settled(): Promise<boolean> {
    for (let t = 0; t < 10_000 && !this.fresh; t += 15) await new Promise((r) => setTimeout(r, 15));
    return this.fresh;
  }

  /**
   * A field's change: its operations made once the change before is read
   * back, so they're built on the text as it is, and sent as one edit. A
   * refusal is kept for the field to show, and nothing is changed.
   */
  run(at: string, ops: () => Operation[]): Promise<boolean> {
    const one = async (): Promise<boolean> => {
      if (!(await this.settled())) {
        this.refused = { at, why: "The flowsheet hasn't caught up with its text yet: try again in a moment." };
        return false;
      }
      const list = ops();
      if (!list.length) {
        this.refused = null;
        return true;
      }
      const r = await this.app.editText(this.uri, list);
      this.refused = r.ok ? null : { at, why: reason(r.why) };
      return r.ok;
    };
    const done = this.queue.then(one, one);
    this.queue = done;
    return done;
  }
}
