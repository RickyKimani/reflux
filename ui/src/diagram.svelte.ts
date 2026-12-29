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
  productOps,
  removeOps,
  distributed,
  drawingOf,
  isLoaded,
  linesOf,
  sentence,
  moveOps,
  nudged,
  placedAt,
  placedIds,
  placedWhole,
  type Align,
  type Drawing,
  type Node,
  type Places,
  type Sheet,
} from './lib/diagram';
import { autoLayout, fillPlaces } from './lib/layout';
import { feedChanges, feedOps, nextFeedName, type FeedEntry, type Inlet } from './lib/feed';
import { disconnectOps, insertOps } from './lib/unitform';
import type { Operation, Table } from './lib/basis';
import type { PlanKind, RunPlan } from './lib/planform';
import type { Cell, Routed } from './lib/route';
import { loopsOf, type Loop } from './lib/loops';
import { middle } from './lib/marks';
import { cell, symbolOf, typicalPorts } from './lib/symbols';
import { broughtIn } from './lib/place';

const empty: Drawing = { nodes: [], wires: [] };

/**
 * A refusal in a form's terms: the service's says where in the file the
 * trouble would be, which someone filling in a form has no use for.
 */
export const reason = (why: string): string => sentence(unwrapped(why));
/** What's wrong itself, without what it would do to the file and where. */
export const unwrapped = (why: string): string =>
  why.replace(/^it would leave the file not loading: (?:line \d+(?:, column \d+)?: )?/, '');

/** The flowsheet's shape apart from the places: what the automatic layout depends on. */
const shapeOf = (s: Sheet): string =>
  JSON.stringify([s.units?.map((u) => [u.name, u.type, u.ports.map((p) => p.stream)]), s.feeds, s.products]);

/**
 * The form open beside a block (the owner's review of 2026-12-23): a unit's,
 * at every click on it, or a feed's, a new one's (`has` false) or one the
 * file has; or a specification's or a controller's, of no block of its own
 * (M15's D7), beside the unit whose input it moves. `focus`: opened from the
 * keyboard or by a drop, so its first
 * field takes the keys (`key` its setting, where Messages asks for one).
 */
export type OpenForm =
  | { kind: 'unit'; name: string; focus: boolean; key: string }
  | { kind: 'feed'; name: string; has: boolean; at: Cell; inlet: Inlet | null; focus: boolean }
  /** `opened` counts them: one renamed is the same one still. */
  | { kind: Beside; name: string; focus: boolean; opened: number };

/** What has a form on the diagram and no block of its own. */
export type Beside = Exclude<PlanKind, RunPlan>;
export const isPlan = (f: OpenForm | null | undefined): f is Extract<OpenForm, { opened: number }> =>
  f?.kind === 'spec' || f?.kind === 'controller';

export class DiagramState {
  /** Its document's: another once it's saved under another name. */
  uri = $state('');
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
  form = $state.raw<OpenForm | null>(null);
  /** Places shown before the file has them: a move sent, its text not yet read back. */
  pending = $state.raw<{ places: Places; version: number } | null>(null);
  /** The view: the drawing's origin on the element, px, and the zoom. */
  view = $state({ x: 24, y: 24, k: 1 });
  /** The element's size, px, once it's measured: state, since what's in view (the grid) follows it. */
  size = $state.raw({ w: 800, h: 600 });
  private measured = false;
  /** Panned or zoomed by the user: until then the drawing stays fitted as its element resizes. */
  private touched = false;
  grid = $derived.by(() => this.app.settings.grid);
  snap = $derived.by(() => this.app.settings.snap);

  constructor(app: App, uri: string) {
    this.app = app;
    this.uri = uri;
  }

  /**
   * The last drawing, and its JSON: an answer drawn the same keeps the
   * drawing it had, so an edit that moves nothing (a keystroke in a value,
   * a comment) routes no line and places no name again (step 17: 1,050
   * units routed again at each keystroke, 100–200 ms of it).
   */
  private last: { json: string; dr: Drawing } = { json: '', dr: empty };

  /** The drawing: each block where the file, a move under way or the automatic layout puts it. */
  readonly drawing = $derived.by((): Drawing => {
    const s = this.sheet;
    if (!isLoaded(s)) return empty;
    let dr = drawingOf(s, placedWhole(s) ? noPlaces : fillPlaces(drawingOf(s), placedIds(s), this.auto));
    if (this.pending) dr = placedAt(dr, this.pending.places);
    const json = JSON.stringify(dr);
    if (json === this.last.json) return this.last.dr;
    this.last = { json, dr };
    return dr;
  });

  /** Every stream's line: routed again only when the drawing changes. */
  readonly lines = $derived.by((): Routed[] => linesOf(this.drawing));
  /** The file's controllers, each a circle and its signals. */
  readonly loops = $derived.by((): Loop[] =>
    loopsOf(this.drawing, this.lines, (isLoaded(this.sheet) && this.sheet.controllers) || []),
  );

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

  /**
   * The automatic layout over the whole, written to the file as the drawing's
   * places; said so where it's laid out so already, which moves nothing (a
   * key, Ctrl+Shift+L, that did nothing to see would seem not to work).
   */
  async layOut(): Promise<void> {
    if (!(await this.settled())) return;
    const s = this.sheet;
    if (!isLoaded(s)) return;
    const auto = await autoLayout(drawingOf(s));
    if (changedPlaces(this.drawing, auto).size) await this.move(auto);
    else this.app.note('info', 'The flowsheet is laid out so already: nothing moved.');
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
  rename(id: string, to: string): Promise<boolean> {
    const done = this.renamed(id, to);
    // A solve that leaves the name's field waits for it.
    this.app.onItsWay(this.uri, done);
    return done;
  }
  private async renamed(id: string, to: string): Promise<boolean> {
    const [kind, ...rest] = id.split(':');
    const from = rest.join(':');
    if (!to || to === from || !(await this.settled())) return false;
    const ok = await this.edit(
      [{ op: 'rename', kind: kind === 'unit' ? 'unit' : 'stream', from, to }],
      "It wasn't renamed",
    );
    if (ok) {
      const f = this.form;
      if (f && f.name === from) this.form = { ...f, name: to };
      if (kind !== 'stream') this.select([`${kind}:${to}`]);
      else this.app.selected = { uri: this.uri, id: `stream.${to}` };
    }
    return ok;
  }

  /** The form of a unit or a feed of the file, beside its block; false for a block with none (a product's tag). */
  openForm(id: string, focus: boolean, key = ''): boolean {
    const [kind, ...rest] = id.split(':');
    const name = rest.join(':');
    if (kind === 'unit') this.form = { kind, name, focus, key };
    else if (kind === 'feed') {
      const n = this.drawing.nodes.find((x) => x.id === id);
      const e = n?.d.ports[0];
      this.form = {
        kind,
        name,
        has: true,
        at: { x: (n?.x ?? 0) + (e?.x ?? 0), y: (n?.y ?? 0) + (e?.y ?? 0) },
        inlet: null,
        focus,
      };
    } else return false;
    return true;
  }

  closeForm(): void {
    this.form = null;
  }

  private opened = 0;
  /** A specification's or a controller's form: no block is chosen with it, and it marks its own (M15's D19). */
  openPlan(kind: Beside, name: string, focus: boolean): void {
    this.select([]);
    // Made here, where state may be written: the marks look for it in a derived.
    this.app.plansOf(this.uri).of(kind, name);
    this.form = { kind, name, focus, opened: ++this.opened };
  }
  closePlan(kind: Beside, name: string): void {
    if (this.form?.kind === kind && this.form.name === name) this.form = null;
  }
  planRenamed(kind: Beside, from: string, to: string): void {
    if (isPlan(this.form) && this.form.kind === kind && this.form.name === from) this.form = { ...this.form, name: to };
  }

  /** A feed of the file changed by its form: null once it is, else why not. */
  async changeFeed(name: string, table: Table, e: FeedEntry, names: readonly string[]): Promise<string | null> {
    const ops = feedChanges(name, table, e, names);
    if (!ops.length) return null;
    const r = await this.app.editText(this.uri, ops);
    if (!r.ok) return reason(r.why);
    this.select([`feed:${e.name.trim()}`]);
    return null;
  }

  /** A stream let go of at both its ends (the right-click menu's Disconnect). */
  async disconnect(stream: string): Promise<void> {
    if (!(await this.settled())) return;
    const s = this.sheet;
    if (isLoaded(s)) await this.edit(disconnectOps(s, stream), "It wasn't disconnected");
  }

  /** Two ports joined: the inlet takes the outlet's stream. */
  async connect(a: { node: string; port: string }, b: { node: string; port: string }): Promise<void> {
    if (!(await this.settled())) return;
    const s = this.sheet;
    if (!isLoaded(s)) return;
    const ops = connectOps(s, a, b);
    if (!ops) {
      this.app.note(
        'info',
        "An outlet joins an inlet, or an inlet a product's end: these two ports are both inlets or both outlets.",
      );
      return;
    }
    await this.edit(ops, "They weren't connected");
  }

  /**
   * A drag from a port let go on nothing: an open outlet becomes a product,
   * a stream of its own. An inlet has to take a stream something makes.
   */
  async product(end: { node: string; port: string }): Promise<void> {
    if (!(await this.settled())) return;
    const s = this.sheet;
    if (!isLoaded(s)) return;
    const ops = productOps(s, end);
    if (!ops) {
      this.app.note('info', "Drag an inlet to an outlet, or to a product's end: it takes a stream something makes.");
      return;
    }
    await this.edit(ops, "It wasn't made a product");
  }

  /**
   * A unit from the palette put at a cell: on a stream, it takes it; off
   * every stream, its ports open. Its form then opens for what it needs,
   * so any type may be put down (the owner's review of 2026-12-23).
   */
  async insert(type: string, stream: string | null, at: Cell): Promise<void> {
    if (!(await this.settled())) return;
    const s = this.sheet;
    if (!isLoaded(s)) {
      // Said, not dropped silently: a new flowsheet with no component yet.
      this.app.note('info', `${sentence(s?.why ?? 'the file has not loaded yet')} A unit can be added once it loads.`);
      return;
    }
    const made = insertOps(s, this.drawing, type, stream, at, !placedWhole(s));
    if (await this.edit(made.ops, "It wasn't added")) {
      this.select([`unit:${made.name}`]);
      this.wanted = `unit:${made.name}`;
      this.openForm(`unit:${made.name}`, true);
    }
  }

  /** A unit put on a stream where its line is easiest to see, its form open for the rest (M13: a valve, from a run's setup). */
  async insertOn(type: string, stream: string): Promise<void> {
    if (!(await this.settled())) return;
    const line = this.lines.find((l) => l.id === stream);
    const at = line && middle(line.points);
    const d = symbolOf(type, ...(typicalPorts[type] ?? [['in'], ['out']]));
    await this.insert(type, stream, {
      x: Math.round(at?.x ?? 4) - Math.floor(d.w / 2),
      y: Math.round(at?.y ?? 4) - Math.floor(d.h / 2),
    });
  }

  /** The name the palette's next feed takes, or null while the file hasn't loaded (and why, said). */
  feedName(): string | null {
    const s = this.sheet;
    if (isLoaded(s)) return nextFeedName(s);
    this.app.note('info', `${sentence(s?.why ?? 'the file has not loaded yet')} A feed can be added once it loads.`);
    return null;
  }

  /**
   * A feed from the palette's form: its table, its tag's end at `at`, the
   * inlet it was dropped on joined to it. Null once added and selected, else
   * why not, for the form to say.
   */
  async addFeed(e: FeedEntry, names: readonly string[], at: Cell, inlet: Inlet | null): Promise<string | null> {
    if (!(await this.settled())) return "The diagram hasn't caught up with the text yet: try again in a moment.";
    const s = this.sheet;
    if (!isLoaded(s)) return `${sentence(s?.why ?? 'the file has not loaded yet')} A feed can be added once it loads.`;
    const r = await this.app.editText(this.uri, feedOps(e, names, this.drawing, at, inlet, !placedWhole(s)));
    if (!r.ok) return reason(r.why);
    this.form = null;
    this.select([`feed:${e.name.trim()}`]);
    this.wanted = `feed:${e.name.trim()}`;
    return null;
  }

  /** Blocks selected, no other; the form of one no longer selected closes (a new feed's isn't in the file yet, and stays). */
  select(ids: Iterable<string>): void {
    this.selection = selectionOf(ids);
    const f = this.form;
    if (f && !isPlan(f) && (f.kind === 'unit' || f.has) && !this.selection.has(`${f.kind}:${f.name}`)) this.form = null;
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
    this.fit(1);
  }

  /** A block to show once it's drawn: chosen in the tree or Messages, or put in by keyboard, where it may be out of view. */
  wanted = $state.raw<string | null>(null);
  /** The view moved the least that shows the block wanted. */
  bringIn(n: Node): void {
    this.wanted = null;
    const v = this.view;
    const k = cell * v.k;
    const of = { l: v.x + n.x * k, t: v.y + n.y * k, r: v.x + (n.x + n.d.w) * k, b: v.y + (n.y + n.d.h) * k };
    const to = broughtIn(v, of, this.size);
    if (to === v) return;
    this.touched = true;
    this.view = to;
  }

  /** The view left where it is from here on: something was put in it by hand. */
  hold(): void {
    this.touched = true;
  }

  /** The whole drawing in view, at most twice its size (its own, of itself); kept so as the element resizes. */
  fit(most = 2): void {
    this.touched = false;
    const b = boundsOf(this.drawing, this.lines, this.loops);
    if (!b.w && !b.h) return;
    const pad = 48;
    const k = Math.min((this.size.w - 2 * pad) / (b.w * cell), (this.size.h - 2 * pad) / (b.h * cell), most);
    const kk = Math.max(Math.min(k, 4), 0.2);
    this.view = {
      x: (this.size.w - b.w * cell * kk) / 2 - b.x * cell * kk,
      y: (this.size.h - b.h * cell * kk) / 2 - b.y * cell * kk,
      k: kk,
    };
  }
}
