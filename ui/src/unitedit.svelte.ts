// A unit's form at work (the owner's review of 2026-12-23): its table as the
// file has it now, what the service says it still lacks, and its fields'
// edits made one after another, each on the text the one before left. The
// form keeps nothing of its own: what it shows is the file's.
//
// A change may still be on its way when its form closes, so everything it's
// built on is read as it's made, never derived: Svelte keeps a closed form's
// deriveds as they last were.
import type { App } from './app.svelte';
import { componentNames, tableAt, type Compound, type Operation, type Table, type Unknown } from './lib/basis';
import { reason } from './diagram.svelte';
import { isLoaded, type LoadedSheet, type SheetUnit } from './lib/diagram';
import type { Input } from './lib/planform';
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
  /** Its numbers that may vary, and what varies them (M15's D8). */
  inputs = $state.raw<Input[]>([]);
  /** The last change refused: the field it was of, and why. */
  refused = $state.raw<{ at: string; why: string } | null>(null);
  /** Its form has closed: a change refused after that is said in a note. */
  closed = false;
  private queue: Promise<unknown> = Promise.resolve();
  /** The components' names the compounds were read for. */
  private named = '';

  constructor(app: App, uri: string, name: string) {
    this.app = app;
    this.uri = uri;
    this.name = name;
  }

  /** The unit's own table; null until the values are read. */
  get table(): Table | null {
    return tableAt(this.values ?? undefined, 'unit', this.name);
  }

  /** The flowsheet as last loaded, and the unit in it. */
  get sheet(): LoadedSheet | null {
    const s = this.app.diagramOf(this.uri).sheet;
    return isLoaded(s) ? s : null;
  }
  get unit(): SheetUnit | null {
    return this.sheet?.units.find((u) => u.name === this.name) ?? null;
  }

  /** What it still lacks. */
  get lacks(): Lack[] {
    return (this.app.doc(this.uri)?.diagnostics ?? []).flatMap((d) => (d.data?.unit === this.name ? [d.data] : []));
  }

  /** The components as the file names them, the ones it knows and the ones it doesn't. */
  get components(): string[] {
    return componentNames(this.values);
  }

  get units(): Units {
    return setNamed(this.app.settings.units, this.app.settings.unitSets).units;
  }

  /** The values read again for the document's version: asked as it changes. */
  async read(version: number): Promise<void> {
    if (this.app.serviceState !== 'ready' || version === this.valuesAt) return;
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

  /**
   * Until they are, for ten seconds at most. It asks for them itself: the
   * form and the diagram do too, but either may have gone by now.
   */
  private async settled(): Promise<boolean> {
    const end = performance.now() + 10_000;
    while (!this.fresh && performance.now() < end) {
      const d = this.app.doc(this.uri);
      if (!d) return false;
      await this.read(d.version);
      if (d.checked === d.version) await this.app.diagramOf(this.uri).refresh(d.version);
      if (!this.fresh) await new Promise((r) => setTimeout(r, 15));
    }
    return this.fresh;
  }

  /**
   * A field's change: its operations made once the change before is read
   * back, so they're built on the text as it is, and sent as one edit. A
   * refusal is kept for the field to show, and nothing is changed: `back`
   * puts a list or a tick back to what the file has, where what was typed
   * stays to be put right.
   */
  run(at: string, ops: () => Operation[], back?: () => void): Promise<boolean> {
    const refuse = (why: string): false => {
      this.refused = { at, why };
      if (this.closed) this.app.note('error', `${this.name} wasn't changed: ${why}`);
      else back?.();
      return false;
    };
    const one = async (): Promise<boolean> => {
      if (!(await this.settled()))
        return refuse("The flowsheet hasn't caught up with its text yet: try again in a moment.");
      const list = ops();
      if (!list.length) {
        this.refused = null;
        return true;
      }
      const r = await this.app.editText(this.uri, list);
      if (!r.ok) return refuse(reason(r.why));
      this.refused = null;
      // Read at once. Were it undone before the form asks, the file would seem never to
      // have changed, and the field would go on showing what was undone.
      const made = this.app.doc(this.uri)?.version;
      if (made !== undefined) void this.read(made);
      return true;
    };
    const done = this.queue.then(one, one);
    this.queue = done;
    this.app.onItsWay(this.uri, done);
    return done;
  }
}
