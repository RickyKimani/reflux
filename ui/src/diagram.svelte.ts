// A document's diagram (M14 steps 12–14): its flowsheet as the service last
// loaded it, the automatic layout where the file has none, the selection
// (one with the tree's, docs/ui-design.md), the view's pan and zoom, and
// each change made as a `reflux/edit` (D5). One per document, held by the
// App, so a split's two diagrams share it and a view switched away and back
// remakes nothing.

import type { App } from './app.svelte';
import {
  aligned,
  boundsOf,
  changedPlaces,
  connectOps,
  flipOps,
  mergedPlaces,
  noPlaces,
  noSelection,
  selectionOf,
  type Selection,
  insertOps,
  removeOps,
  distributed,
  drawingOf,
  isLoaded,
  linesOf,
  moveOps,
  nudged,
  placedAt,
  placedIds,
  placedWhole,
  type Align,
  type Drawing,
  type Places,
  type Sheet,
} from './lib/diagram';
import { autoLayout, fillPlaces } from './lib/layout';
import type { Operation } from './lib/basis';
import type { Cell, Routed } from './lib/route';
import { cell } from './lib/symbols';

const empty: Drawing = { nodes: [], wires: [] };

/** The flowsheet's shape apart from the places: what the automatic layout depends on. */
const shapeOf = (s: Sheet): string =>
  JSON.stringify([s.units?.map((u) => [u.name, u.type, u.ports.map((p) => p.stream)]), s.feeds, s.products]);

export class DiagramState {
  readonly uri: string;
  private readonly app: App;
  /**
   * `reflux/flowsheet`'s last answer, the document's version it was asked
   * for, and whether the service had checked that version then (an answer
   * asked for before is of the last text it loaded).
   */
  sheet = $state.raw<Sheet | null>(null);
  private sheetVersion = $state(-1);
  private sheetChecked = $state(false);
  /** The automatic layout of the flowsheet's shape it was made for. */
  private auto: Places = noPlaces;
  private autoShape = '';
  selection = $state.raw<Selection>(noSelection);
  /** Places shown before the file has them: a move sent, its text not yet read back. */
  pending = $state.raw<{ places: Places; version: number } | null>(null);
  /** The view: the drawing's origin on the element, px, and the zoom. */
  view = $state({ x: 24, y: 24, k: 1 });
  /** The element's size, px, once it's measured. */
  size = { w: 800, h: 600 };
  private measured = false;
  /** Panned or zoomed by the user: until then the drawing stays fitted as its element resizes. */
  private touched = false;
  grid = $derived.by(() => this.app.settings.grid);
  snap = $derived.by(() => this.app.settings.snap);

  constructor(app: App, uri: string) {
    this.app = app;
    this.uri = uri;
  }

  /** The drawing: each block where the file, a move under way or the automatic layout puts it. */
  readonly drawing = $derived.by((): Drawing => {
    const s = this.sheet;
    if (!isLoaded(s)) return empty;
    let dr = drawingOf(s, placedWhole(s) ? noPlaces : fillPlaces(drawingOf(s), placedIds(s), this.auto));
    if (this.pending) dr = placedAt(dr, this.pending.places);
    return dr;
  });

  /** Every stream's line: routed again only when the drawing changes. */
  readonly lines = $derived.by((): Routed[] => linesOf(this.drawing));

  /** The flowsheet asked again for the document's version, its automatic layout made where it's wanted. */
  async refresh(version: number): Promise<void> {
    if (this.app.serviceState !== 'ready') return;
    const checked = this.app.doc(this.uri)?.checked === version;
    let r: Sheet | null;
    try {
      r = await this.app.service.request<Sheet>('reflux/flowsheet', { textDocument: { uri: this.uri } }).result;
    } catch {
      return;
    }
    if (!r || version < this.sheetVersion) return;
    if (version === this.sheetVersion && this.sheetChecked && !checked) return;
    if (isLoaded(r) && !placedWhole(r) && shapeOf(r) !== this.autoShape) {
      const auto = await autoLayout(drawingOf(r));
      if (version < this.sheetVersion) return;
      this.auto = auto;
      this.autoShape = shapeOf(r);
    }
    // Fitted to the first drawing; an edit's drawing after it leaves the view be.
    const first = !this.sheet?.units?.length;
    this.sheetVersion = version;
    this.sheetChecked = checked;
    this.sheet = r;
    if (this.pending && version > this.pending.version) this.pending = null;
    if (first) this.fitOnce();
  }

  /**
   * Blocks moved: written to the file as one edit, shown at once. A file
   * with no layout has every block's place written, so it keeps the drawing
   * it was shown as (D6).
   */
  async move(places: Places): Promise<void> {
    if (!(await this.settled())) return;
    const s = this.sheet;
    const dr = this.drawing;
    const moved = changedPlaces(dr, places);
    if (!isLoaded(s) || !moved.size) return;
    const version = this.app.doc(this.uri)?.version ?? 0;
    this.pending = { places: mergedPlaces(this.pending?.places ?? noPlaces, moved), version };
    const r = await this.app.editText(this.uri, moveOps(dr, moved, !placedWhole(s)));
    if (!r.ok) {
      this.pending = null;
      this.app.note('error', `The move wasn't made: ${r.why}`);
    }
  }

  nudge(dx: number, dy: number): Promise<void> {
    return this.move(nudged(this.drawing, this.selection, dx, dy));
  }

  align(how: Align): Promise<void> {
    return this.move(aligned(this.drawing, this.selection, how));
  }

  distribute(axis: 'across' | 'down'): Promise<void> {
    return this.move(distributed(this.drawing, this.selection, axis));
  }

  /** The selected units mirrored one way more (Flip horizontally, Flip vertically). */
  async flip(axis: 'horizontal' | 'vertical'): Promise<void> {
    if (!(await this.settled())) return;
    const s = this.sheet;
    const ops = isLoaded(s) ? flipOps(s, this.drawing, this.selection, axis) : [];
    if (!ops.length) this.app.note('info', 'Select a unit to flip it: a feed or product is drawn by its stream.');
    else await this.edit(ops, "It wasn't flipped");
  }

  /** The automatic layout over the whole, written to the file as the drawing's places. */
  async layOut(): Promise<void> {
    const s = this.sheet;
    if (!isLoaded(s)) return;
    const auto = await autoLayout(drawingOf(s));
    await this.move(auto);
  }

  /** The drawing is of the text as it is now: the service has checked it and been asked since. */
  get fresh(): boolean {
    const d = this.app.doc(this.uri);
    return !!d && this.sheetChecked && this.sheetVersion === d.version;
  }

  /**
   * Until the drawing is of the text as it is: an edit is built on the
   * drawing, so one built just after an undo or a keystroke would be built
   * on the text before it (a flip with no places to go with). Moments,
   * the service's check, unless it's loading behind a long solve; a note
   * after 10 s.
   */
  private async settled(): Promise<boolean> {
    for (let t = 0; t < 10_000; t += 25) {
      if (this.fresh) return true;
      await new Promise((r) => setTimeout(r, 25));
    }
    if (this.fresh) return true;
    this.app.note('info', "The diagram hasn't caught up with the text yet: try again in a moment.");
    return false;
  }

  /** An edit to the file (D5), its refusal said with why. */
  private async edit(ops: Operation[], what: string): Promise<boolean> {
    if (!ops.length) return false;
    const r = await this.app.editText(this.uri, ops);
    if (!r.ok) this.app.note('error', `${what}: ${r.why}`);
    return r.ok;
  }

  /** The selection removed: units with their tables, feeds; a unit between two bridged. */
  async remove(): Promise<void> {
    if (!(await this.settled())) return;
    const s = this.sheet;
    if (!isLoaded(s) || !this.selection.size) return;
    const ops = removeOps(s, this.selection);
    if (!ops.length) {
      this.app.note(
        'info',
        "A product's tag goes with the unit that makes it: remove that unit, or connect its outlet elsewhere.",
      );
      return;
    }
    if (await this.edit(ops, "It wasn't removed")) this.select([]);
  }

  /** A unit or a feed or product renamed everywhere it's used. */
  async rename(id: string, to: string): Promise<boolean> {
    const [kind, ...rest] = id.split(':');
    const from = rest.join(':');
    if (!to || to === from || !(await this.settled())) return false;
    const ok = await this.edit(
      [{ op: 'rename', kind: kind === 'unit' ? 'unit' : 'stream', from, to }],
      "It wasn't renamed",
    );
    if (ok) this.select([`${kind}:${to}`]);
    return ok;
  }

  /** Two ports joined: the inlet takes the outlet's stream. */
  async connect(a: { node: string; port: string }, b: { node: string; port: string }): Promise<void> {
    if (!(await this.settled())) return;
    const s = this.sheet;
    if (!isLoaded(s)) return;
    const ops = connectOps(s, a, b);
    if (!ops) {
      this.app.note('info', 'An outlet joins an inlet: these two ports are both inlets or both outlets.');
      return;
    }
    await this.edit(ops, "They weren't connected");
  }

  /** A unit from the palette put on a stream at a cell. */
  async insert(type: string, stream: string | null, at: Cell): Promise<void> {
    if (!(await this.settled())) return;
    const s = this.sheet;
    if (!isLoaded(s)) return;
    if (!stream) {
      this.app.note(
        'info',
        'Drop a unit on a stream: it takes that stream as its inlet, so the flowsheet still loads.',
      );
      return;
    }
    const made = insertOps(s, this.drawing, type, stream, at, !placedWhole(s));
    if (!made) {
      this.app.note(
        'info',
        `A ${type.replace(/_/g, ' ')} needs a specification of its own to load: add it in the text.`,
      );
      return;
    }
    if (await this.edit(made.ops, "It wasn't added")) this.select([`unit:${made.name}`]);
  }

  select(ids: Iterable<string>): void {
    this.selection = selectionOf(ids);
  }

  /** Zoomed by `f` about a point of the element (its centre by default). */
  zoom(f: number, px = this.size.w / 2, py = this.size.h / 2): void {
    this.touched = true;
    const v = this.view;
    const k = Math.min(Math.max(v.k * f, 0.2), 4);
    this.view = { x: px - ((px - v.x) * k) / v.k, y: py - ((py - v.y) * k) / v.k, k };
  }

  /** Panned by the user, by (dx, dy) px. */
  pan(dx: number, dy: number): void {
    this.touched = true;
    this.view = { ...this.view, x: this.view.x + dx, y: this.view.y + dy };
  }

  /** The element measured: its size, and the drawing fitted to it unless the user has moved the view. */
  measure(w: number, h: number): void {
    if (!w || !h) return;
    this.size = { w, h };
    this.measured = true;
    this.fitOnce();
  }

  /**
   * The drawing fitted to the element while the user hasn't panned or
   * zoomed: as the window and panes settle, the first drawing is whole.
   */
  private fitOnce(): void {
    if (this.touched || !this.measured || !this.sheet?.units?.length) return;
    this.fit();
  }

  /** The whole drawing in view, at most twice its size; kept so as the element resizes. */
  fit(): void {
    this.touched = false;
    const b = boundsOf(this.drawing, this.lines);
    if (!b.w && !b.h) return;
    const pad = 48;
    const k = Math.min((this.size.w - 2 * pad) / (b.w * cell), (this.size.h - 2 * pad) / (b.h * cell), 2);
    const kk = Math.max(Math.min(k, 4), 0.2);
    this.view = {
      x: (this.size.w - b.w * cell * kk) / 2 - b.x * cell * kk,
      y: (this.size.h - b.h * cell * kk) / 2 - b.y * cell * kk,
      k: kk,
    };
  }
}
