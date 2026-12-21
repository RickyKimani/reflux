// The application's state and what it does: one per window. The service and
// the shell are behind it; the components read it and call its commands.

import { addRecent, defaults, openedAt, parse, samePath, storageKey, type Settings } from './lib/settings';
import {
  activeTab,
  close,
  closeEvery,
  keyOf,
  newArea,
  open as openTab,
  pin,
  pinned,
  rename,
  split,
  uris,
  type Area,
  type DocKind,
  type Section,
  type Tab,
} from './lib/area';
import { judge, modelName, newDoc, newFlowsheet, unsaved, windowTitle, type Doc, keepOutline } from './lib/documents';
import type { Diagnostic, DocumentSymbol } from './lib/lsp';
import { fromDiagnostics, fromReport, sorted, step, type Problem, type Severity } from './lib/problems';
import { RpcError, requestCancelled } from './lib/rpc';
import type { EditorHost, HostApp } from './lib/host';
import { applyEdits, type TextEdit } from './lib/edits';
import type { Operation } from './lib/basis';
import type { Inspected } from './lib/inspected';
import { Service, type ServiceState, type UnitSet } from './lib/service';
import { badName, freshName, serviceOption, setNamed, type Quantity } from './lib/units';
import { buildTree, flatten, rowAt, type TreeNode } from './lib/tree';
import { summaryOf, type Summary } from './lib/recent';
import { baseName, uriOf, untitledUri } from './lib/uri';
import { shortcutOf, belongsToText, type KeyLike } from './lib/keys';
import type { Shell } from './shell';

export type ResultsTab = 'streams' | 'messages' | 'convergence' | 'plots';

export interface Command {
  id: string;
  title: string;
  menu: 'File' | 'Edit' | 'View' | 'Flowsheet' | 'Basis' | 'Run' | 'Tools' | 'Help';
  /** Items of a menu are grouped, a rule between groups. */
  group: number;
  key?: string;
  run(): void | Promise<void>;
  enabled?(): boolean;
  checked?(): boolean;
}

/** A table the service gives with a run: streams, points, states. */
export interface ResultTable {
  name: string;
  label: string;
  columns: { name: string; unit: string }[];
  rows: { label: string; values: (number | string | null)[] }[];
}

interface Report {
  status: string;
  error: { kind: string; unit: string; message: string; line: number } | null;
  units: { name: string; warnings: string[] }[];
  streams: { name: string }[];
  solver?: { method: string };
  balance?: { component: number; energy: number };
}

export interface Run {
  uri: string;
  started: number;
  passes: number;
  cancel(): void;
}

export interface Solved {
  uri: string;
  ms: number;
  status: 'solved' | 'failed' | 'cancelled';
  message: string;
  method: string;
  passes: number;
  balance: number | null;
  tables: ResultTable[];
  history: { block: number; number: number; residual: number }[];
}

/** A record without one of its keys. */
const without = <T>(o: Record<string, T>, key: string): Record<string, T> =>
  Object.fromEntries(Object.entries(o).filter(([k]) => k !== key));

export const menus: Command['menu'][] = ['File', 'Edit', 'View', 'Flowsheet', 'Basis', 'Run', 'Tools', 'Help'];

const windows = typeof navigator !== 'undefined' && /Win/i.test(navigator.platform || navigator.userAgent);

export class App {
  settings = $state<Settings>(structuredClone(defaults));
  docs = $state<Doc[]>([]);
  area = $state<Area>(newArea());
  /** The service's own messages and the application's: crashes, restarts. */
  notes = $state<Problem[]>([]);
  serviceState = $state<ServiceState>('stopped');
  /** Each quantity's units a set may take, from the service (Units of measure). */
  unitChoices = $state<Record<string, string[]>>({});
  overlay = $state<{ mode: 'anything' | 'commands'; query: string } | null>(null);
  menu = $state<string | null>(null);
  results = $state<ResultsTab>('streams');
  /** The tree's selected row, by its document and id. */
  selected = $state<{ uri: string; id: string } | null>(null);
  /** Where the text's cursor is, for F8 from it. */
  cursor = $state<{ uri: string; line: number } | null>(null);
  /** A place for the text to show: set by F8, the tree and the messages. */
  reveal = $state<{ uri: string; line: number; character: number; seq: number } | null>(null);
  run = $state<Run | null>(null);
  solved = $state<Solved | null>(null);
  version = $state('');
  private lastProblem: Problem | null = null;
  private untitled = 0;
  private refreshTimers: Record<string, ReturnType<typeof setTimeout>> = {};
  service!: Service;
  /** Each flowsheet's Simulation tab's section, by its URI: Components first. */
  sections = $state<Record<string, Section>>({});
  /** The recent files' summaries for the start page, by path: or why there's none. */
  summaries = $state<Record<string, Summary | { why: string }>>({});
  /** A recent file the service has open to summarise it, until it's closed again. */
  private peeking: Record<string, Promise<void> | undefined> = {};
  /** What a basis editor shows in the inspector: its selection's details. */
  inspected = $state<Inspected | null>(null);
  /** The editor, once Monaco has loaded (src/editor/): null until then, and in tests. */
  host = $state.raw<EditorHost | null>(null);

  constructor(
    readonly shell: Shell,
    private readonly storage: Storage,
  ) {
    this.settings = parse(storage.getItem(storageKey));
    // Every window shares the settings: one changed in another is taken here.
    if (typeof window !== 'undefined') {
      window.addEventListener('storage', (e) => {
        if (e.key === storageKey) this.settings = parse(e.newValue);
      });
    }
  }

  // --- start -------------------------------------------------------------

  async start(query: URLSearchParams): Promise<void> {
    this.service = new Service(
      this.shell,
      serviceOption(this.settings.units, this.settings.unitSets),
      () => this.docs.map((d) => ({ uri: d.uri, text: d.text, version: d.version })),
      {
        state: (s, why) => {
          this.serviceState = s;
          if (s === 'ready') {
            this.version = this.service.version;
            this.unitChoices = this.service.unitChoices;
            for (const d of this.docs) this.refresh(d.uri);
            this.host?.restarted();
          }
          void why;
        },
        message: (severity, text) => this.note(severity, text),
        diagnostics: (p) => this.diagnostics(p as { uri: string; version?: number; diagnostics: Diagnostic[] }),
      },
    );
    this.shell.guardClose(
      () => this.docs.some(unsaved),
      () => this.closeAll(),
    );
    const handoff = query.get('handoff');
    const path = query.get('open');
    if (handoff) this.takeHandoff(handoff);
    else if (path) await this.openPath(path);
    if (this.area.groups.every((g) => g.tabs.length === 0))
      this.area = openTab(this.area, { kind: 'start', uri: null });
    await this.service.start().catch((e: unknown) => this.note('error', `The service didn't start: ${String(e)}`));
    this.title();
  }

  /** The editor has loaded: a model for each open document. */
  attach(host: EditorHost): void {
    this.host = host;
    for (const d of this.docs) {
      host.opened(d.uri, d.text);
      host.markers(d.uri, d.diagnostics);
    }
  }

  /** What the editor asks of the App. */
  get hostApp(): HostApp {
    return {
      request: <T>(method: string, params: Record<string, unknown>) => this.service.request<T>(method, params).result,
      legend: () => this.service.legend,
      edited: (uri, text) => this.edited(uri, text),
      open: (uri, at) => {
        if (!this.doc(uri)) return;
        this.show({ kind: 'text', uri });
        this.revealAt(uri, at.line, at.character);
      },
    };
  }

  /**
   * The text made `text` by the App (a basis editor's edit, the file taken
   * from disk): through the editor's model where there is one, so it's one
   * step to undo there; the service hears either way.
   */
  change(uri: string, text: string): void {
    if (!this.host?.replace(uri, text)) this.edited(uri, text);
  }

  /**
   * A basis editor's change (D5): the operations made by the service as
   * text edits on this version of the text, applied as one change. The
   * answer's notes, or why it was refused, nothing changed.
   */
  async editText(
    uri: string,
    operations: Operation[],
  ): Promise<{ ok: true; notes: string[] } | { ok: false; why: string }> {
    const d = this.doc(uri);
    if (!d) return { ok: false, why: 'The document is closed.' };
    const version = d.version;
    const text = d.text;
    try {
      const r = await this.service.request<{ edits: TextEdit[]; notes?: string[] }>('reflux/edit', {
        textDocument: { uri, version },
        operations,
      }).result;
      // The text moved on while it was asked: the edits are for the old one.
      if (d.version !== version) return { ok: false, why: 'The text changed meanwhile: try again.' };
      this.change(uri, applyEdits(text, r.edits));
      const notes = r.notes ?? [];
      for (const n of notes) this.note('info', n);
      return { ok: true, notes };
    } catch (e) {
      return { ok: false, why: e instanceof Error ? e.message : String(e) };
    }
  }

  // --- settings ----------------------------------------------------------

  save(): void {
    this.storage.setItem(storageKey, JSON.stringify(this.settings));
  }

  setTheme(theme: 'light' | 'dark'): void {
    this.settings.theme = theme;
    this.save();
  }

  toggleResults(): void {
    this.settings.panes.resultsVisible = !this.settings.panes.resultsVisible;
    this.save();
  }

  setFigures(n: number): void {
    this.settings = parse(JSON.stringify({ ...this.settings, figures: n }));
    this.save();
  }

  async setUnits(units: UnitSet): Promise<void> {
    // One restart at a time: another set is asked once this one has started.
    if (this.serviceState !== 'ready') return;
    this.settings.units = setNamed(units, this.settings.unitSets).name;
    this.save();
    this.solved = null;
    await this.service.setUnits(serviceOption(this.settings.units, this.settings.unitSets));
  }

  /** A set of the user's, begun as a copy of `from`, and chosen. */
  async addUnitSet(from: UnitSet): Promise<void> {
    if (this.serviceState !== 'ready') return;
    const name = freshName(this.settings.unitSets);
    this.settings.unitSets = [
      ...this.settings.unitSets,
      { name, units: { ...setNamed(from, this.settings.unitSets).units } },
    ];
    await this.setUnits(name);
  }

  /** A set of the user's renamed; why not, if it can't be. */
  renameUnitSet(from: string, to: string): string | null {
    const why = badName(to, this.settings.unitSets, from);
    if (why) return why;
    const name = to.trim();
    this.settings.unitSets = this.settings.unitSets.map((s) => (s.name === from ? { ...s, name } : s));
    if (this.settings.units === from) this.settings.units = name;
    this.save();
    // The service shows the set's units, not its name: nothing to start again.
    return null;
  }

  /** A quantity's unit in a set of the user's: the service starts again if it's the one shown. */
  async setUnitOf(set: string, q: Quantity, unit: string): Promise<void> {
    if (this.serviceState !== 'ready') return;
    this.settings.unitSets = this.settings.unitSets.map((s) =>
      s.name === set ? { ...s, units: { ...s.units, [q]: unit } } : s,
    );
    this.save();
    if (this.settings.units === set) {
      this.solved = null;
      await this.service.setUnits(serviceOption(set, this.settings.unitSets));
    }
  }

  /** A set of the user's removed; the one shown, SI shown in its place. */
  async removeUnitSet(name: string): Promise<void> {
    if (this.serviceState !== 'ready') return;
    const shown = this.settings.units === name;
    this.settings.unitSets = this.settings.unitSets.filter((s) => s.name !== name);
    if (shown) await this.setUnits('SI');
    else this.save();
  }

  // --- documents ---------------------------------------------------------

  doc(uri: string | null): Doc | undefined {
    return uri === null ? undefined : this.docs.find((d) => d.uri === uri);
  }

  /** The focused group's document, if its active tab shows one. */
  get active(): Doc | undefined {
    return this.doc(activeTab(this.area)?.uri ?? null);
  }

  /** The document the toolbar and the tree are about: the active one, else the last one shown. */
  get current(): Doc | undefined {
    return this.active ?? this.doc(uris(this.area).at(-1) ?? null) ?? this.docs[0];
  }

  private add(d: Doc): void {
    this.docs.push(d);
    this.area = pin(this.area, { kind: 'simulation', uri: d.uri });
    this.host?.opened(d.uri, d.text);
    this.service.notify('textDocument/didOpen', {
      textDocument: { uri: d.uri, languageId: 'toml', version: d.version, text: d.text },
    });
  }

  async newFlowsheet(): Promise<void> {
    const uri = untitledUri(++this.untitled);
    this.add(newDoc(uri, null, `flowsheet-${this.untitled}.toml`, newFlowsheet, null));
    this.show({ kind: 'text', uri });
    this.revealAt(uri, 4, 0);
    // Its compounds first, as DWSIM's wizard begins, without its modal
    // (D17 as amended): the Components editor in front of the text.
    this.showSection(uri, 'components');
  }

  /** The Simulation tab of a flowsheet, at one of its sections. */
  showSection(uri: string, section: Section): void {
    this.sections[uri] = section;
    this.show({ kind: 'simulation', uri });
  }

  /** A flowsheet's Simulation tab's section. */
  sectionOf(uri: string): Section {
    return this.sections[uri] ?? 'components';
  }

  /** The units of measure: the current flowsheet's Simulation tab, else a tab of their own. */
  showUnits(): void {
    const d = this.current;
    if (d) this.showSection(d.uri, 'units');
    else this.show({ kind: 'units', uri: null });
  }

  async openDialog(): Promise<void> {
    const p = await this.shell.openDialog();
    if (p) await this.openPath(p);
  }

  /** Whether the start page is in front: the flowsheet's panes and controls then hide. */
  get starting(): boolean {
    return activeTab(this.area)?.kind === 'start';
  }

  /**
   * A recent file's summary, read once a session: an open document's from
   * its own outline, another's by opening it in the service, asking, and
   * closing it again.
   */
  async summarise(path: string): Promise<void> {
    if (path in this.summaries || this.peeking[uriOf(path)] !== undefined || this.serviceState !== 'ready') return;
    const open = this.docs.find((d) => d.path !== null && samePath(d.path, path, windows));
    if (open) {
      if (open.outlineText !== '') this.summaries[path] = summaryOf(open.outlineText, open.outline, open.model);
      return;
    }
    const uri = uriOf(path);
    const done = (async () => {
      let text: string;
      try {
        text = await this.shell.readText(path);
      } catch (e) {
        this.summaries[path] = { why: `it can't be read: ${e instanceof Error ? e.message : String(e)}` };
        return;
      }
      this.service.notify('textDocument/didOpen', { textDocument: { uri, languageId: 'toml', version: 0, text } });
      try {
        const [outline, model] = await Promise.all([
          this.service.request<DocumentSymbol[] | null>('textDocument/documentSymbol', { textDocument: { uri } })
            .result,
          this.service.request<{ model: { equation?: string; liquid?: string; vapour?: string } | null }>(
            'reflux/model',
            { textDocument: { uri } },
          ).result,
        ]);
        this.summaries[path] = outline?.length
          ? summaryOf(text, outline, modelName(model.model))
          : { why: "it doesn't read as a flowsheet" };
      } catch {
        // A stopped service: asked again when the page next shows.
      } finally {
        this.service.notify('textDocument/didClose', { textDocument: { uri } });
      }
    })();
    this.peeking[uri] = done;
    await done;
    this.peeking[uri] = undefined;
  }

  async openPath(path: string): Promise<void> {
    const there = this.docs.find((d) => d.path !== null && samePath(d.path, path, windows));
    if (there) {
      this.show({ kind: 'text', uri: there.uri });
      return;
    }
    // The service has it open for the start page's summary: closed first.
    await this.peeking[uriOf(path)];
    let text: string;
    try {
      text = await this.shell.readText(path);
    } catch (e) {
      this.note('error', `${path} can't be read: ${e instanceof Error ? e.message : String(e)}`);
      this.settings.recent = this.settings.recent.filter((p) => !samePath(p, path, windows));
      this.save();
      return;
    }
    const modified = await this.shell.modified(path);
    const d = newDoc(uriOf(path), path, baseName(path), text, modified);
    this.add(d);
    this.remember(path);
    this.show({ kind: 'text', uri: d.uri });
  }

  private remember(path: string): void {
    this.settings.recent = addRecent(this.settings.recent, path, windows);
    this.settings.opened = openedAt(this.settings.opened, this.settings.recent, path, Date.now());
    // Its summary is read again when the start page next shows.
    this.summaries = without(this.summaries, path);
    this.save();
  }

  show(tab: Tab, beside = false): void {
    this.area = openTab(this.area, tab, beside);
    this.title();
  }

  /** The text changed in the editor: the service hears of it, and results go stale. */
  edited(uri: string, text: string): void {
    const d = this.doc(uri);
    if (!d || d.text === text) return;
    d.text = text;
    d.version++;
    if (d.solve) d.solve.stale = true;
    this.service.notify('textDocument/didChange', {
      textDocument: { uri, version: d.version },
      contentChanges: [{ text }],
    });
    this.title();
  }

  async saveDoc(d: Doc | undefined = this.current, as = false): Promise<boolean> {
    if (!d) return false;
    let path = d.path;
    if (as || path === null) {
      path = await this.shell.saveDialog(d.path ?? d.name);
      if (!path) return false;
    }
    const text = d.text;
    try {
      await this.shell.writeText(path, text);
    } catch (e) {
      this.note('error', `${path} can't be written: ${e instanceof Error ? e.message : String(e)}`);
      return false;
    }
    d.saved = text;
    d.modified = await this.shell.modified(path);
    d.outside = null;
    if (d.path === null || !samePath(d.path, path, windows)) {
      // Under another name: the service closes the old URI and opens the new.
      const old = d.uri;
      const uri = uriOf(path);
      this.service.notify('textDocument/didClose', { textDocument: { uri: old } });
      d.uri = uri;
      d.path = path;
      d.name = baseName(path);
      d.version = 1;
      this.service.notify('textDocument/didOpen', {
        textDocument: { uri, languageId: 'toml', version: 1, text: d.text },
      });
      this.area = rename(this.area, old, uri);
      const section = this.sections[old];
      this.sections = without(this.sections, old);
      if (section) this.sections[uri] = section;
      this.host?.renamed(old, uri);
      if (this.selected?.uri === old) this.selected = { ...this.selected, uri };
    }
    this.remember(path);
    this.title();
    return true;
  }

  /** Whether a document may go: saved, or its changes saved or let go. */
  private async mayClose(d: Doc): Promise<boolean> {
    if (!unsaved(d)) return true;
    const a = await this.shell.ask(`${d.name} has unsaved changes.`, {
      yes: 'Save',
      no: "Don't save",
      cancel: 'Cancel',
    });
    if (a === 'cancel') return false;
    if (a === 'yes') return this.saveDoc(d);
    return true;
  }

  async closeTab(group: number, index: number): Promise<void> {
    const t = this.area.groups.find((g) => g.id === group)?.tabs[index];
    // A pinned tab goes with its flowsheet, never alone.
    if (!t || pinned(t)) return;
    const d = this.doc(t.uri);
    const elsewhere = d
      ? this.area.groups.some((g) =>
          g.tabs.some((x, i) => x.uri === d.uri && x.kind === 'text' && !(g.id === group && i === index)),
        )
      : false;
    if (d && t.kind === 'text' && !elsewhere) {
      if (!(await this.mayClose(d))) return;
      this.forget(d);
    }
    this.area = close(this.area, group, index);
    if (d && !elsewhere) this.area = closeEvery(this.area, (x) => x.uri === d.uri);
    this.title();
  }

  private forget(d: Doc): void {
    this.docs = this.docs.filter((x) => x !== d);
    this.service.notify('textDocument/didClose', { textDocument: { uri: d.uri } });
    this.host?.closed(d.uri);
    if (this.selected?.uri === d.uri) this.selected = null;
    this.sections = without(this.sections, d.uri);
  }

  /** Before the window closes: every unsaved document saved or let go. */
  async closeAll(): Promise<boolean> {
    for (const d of [...this.docs]) if (!(await this.mayClose(d))) return false;
    await this.service.stop();
    return true;
  }

  // --- outside changes ---------------------------------------------------

  /** Looks at each open file on disk: taken again, asked about, or said gone. */
  async checkOutside(): Promise<void> {
    for (const d of [...this.docs]) {
      if (d.path === null) continue;
      const m = await this.shell.modified(d.path);
      const j = judge(d, m);
      if (j === 'reload') await this.reload(d);
      else if (j === 'ask') d.outside = 'changed';
      else if (j === 'deleted') d.outside = 'deleted';
      else if (m !== null && d.outside === 'deleted') d.outside = null;
    }
  }

  /** Takes the file's text from disk, the document's own let go. */
  async reload(d: Doc): Promise<void> {
    if (d.path === null) return;
    const text = await this.shell.readText(d.path);
    d.modified = await this.shell.modified(d.path);
    d.saved = text;
    d.outside = null;
    this.change(d.uri, text);
  }

  /** Keeps the document's text over the file's: it's saved over it when saved. */
  async keepMine(d: Doc): Promise<void> {
    d.modified = d.path === null ? null : await this.shell.modified(d.path);
    d.outside = null;
  }

  // --- windows -----------------------------------------------------------

  async newWindow(): Promise<void> {
    await this.shell.openWindow('');
  }

  /** Moves the active document to a window of its own, its unsaved text with it. */
  async moveToWindow(): Promise<void> {
    const t = activeTab(this.area);
    const d = this.doc(t?.uri ?? null);
    if (!t || !d) return;
    const key = `reflux.handoff.${Date.now().toString(36)}${Math.floor(Math.random() * 1e9).toString(36)}`;
    this.storage.setItem(
      key,
      JSON.stringify({ path: d.path, name: d.name, text: d.text, saved: d.saved, modified: d.modified }),
    );
    await this.shell.openWindow(`handoff=${encodeURIComponent(key)}`);
    this.forget(d);
    this.area = closeEvery(this.area, (x) => x.uri === d.uri);
    if (this.area.groups.every((g) => g.tabs.length === 0))
      this.area = openTab(this.area, { kind: 'start', uri: null });
    this.title();
  }

  private takeHandoff(key: string): void {
    const raw = this.storage.getItem(key);
    this.storage.removeItem(key);
    if (!raw) return;
    const h = JSON.parse(raw) as {
      path: string | null;
      name: string;
      text: string;
      saved: string;
      modified: number | null;
    };
    const uri = h.path ? uriOf(h.path) : untitledUri(++this.untitled);
    const d = newDoc(uri, h.path, h.name, h.text, h.modified);
    d.saved = h.saved;
    this.docs.push(d);
    this.area = pin(this.area, { kind: 'simulation', uri });
    this.host?.opened(d.uri, d.text);
    this.show({ kind: 'text', uri });
  }

  title(): void {
    void this.shell.setTitle(windowTitle(this.active ?? this.current ?? null));
  }

  // --- the service's answers -----------------------------------------------

  private diagnostics(p: { uri: string; version?: number; diagnostics: Diagnostic[] }): void {
    const d = this.doc(p.uri);
    if (!d || (p.version !== undefined && p.version !== d.version)) return;
    d.diagnostics = p.diagnostics;
    this.host?.markers(d.uri, d.diagnostics);
    this.refresh(d.uri);
  }

  /** The outline and the model, asked for again once the text settles. */
  refresh(uri: string): void {
    clearTimeout(this.refreshTimers[uri]);
    this.refreshTimers[uri] = setTimeout(() => void this.refreshNow(uri), 60);
  }

  private async refreshNow(uri: string): Promise<void> {
    const d = this.doc(uri);
    if (!d || this.serviceState !== 'ready') return;
    const version = d.version;
    const text = d.text;
    try {
      const [outline, model] = await Promise.all([
        this.service.request<DocumentSymbol[]>('textDocument/documentSymbol', { textDocument: { uri } }).result,
        this.service.request<{ model: { equation?: string; liquid?: string; vapour?: string } | null }>(
          'reflux/model',
          { textDocument: { uri } },
        ).result,
      ]);
      const now = this.doc(uri);
      if (!now || now.version !== version) return;
      // A line half typed doesn't parse, and the service then has no
      // outline: the tree keeps the last one rather than emptying at
      // each keystroke, until the text reads again.
      if (!keepOutline(now, outline ?? [])) {
        now.outline = outline ?? [];
        now.outlineText = text;
        now.model = modelName(model?.model);
      }
    } catch {
      // A stopped service is said elsewhere; the next answer refreshes.
    }
  }

  // --- the tree, problems and F8 -------------------------------------------

  tree(d: Doc | undefined = this.current): TreeNode[] {
    if (!d) return [];
    return buildTree({
      text: d.outlineText,
      outline: d.outline,
      diagnostics: d.diagnostics,
      solve: d.solve,
      units: this.settings.units,
      model: d.model,
    });
  }

  /** Every problem, in the order F8 takes them. */
  get problems(): Problem[] {
    const out: Problem[] = [];
    for (const d of this.docs) {
      const tree = this.tree(d);
      const unitAt = (line: number) => {
        const id = rowAt(tree, line);
        return id?.startsWith('unit.') ? id.slice(5) : '';
      };
      out.push(...fromDiagnostics(d.uri, d.diagnostics, unitAt));
      if (this.solved?.uri === d.uri && d.solve && !d.solve.stale && this.lastReport) {
        out.push(...fromReport(d.uri, this.lastReport, (name) => lineOfUnit(tree, name)));
      }
    }
    return [
      ...sorted(
        out,
        this.docs.map((d) => d.uri),
      ),
      ...this.notes,
    ];
  }

  private lastReport: Report | null = null;

  note(severity: Severity, message: string): void {
    this.notes = [...this.notes, { uri: '', severity, message, line: null, character: 0, unit: '', source: 'service' }];
    if (severity === 'error') this.results = 'messages';
  }

  clearNotes(): void {
    this.notes = [];
  }

  /** F8 and Shift+F8: the next problem, shown in the text and selected in the tree. */
  goToProblem(dir: 1 | -1): void {
    const list = this.problems.filter((p) => p.uri !== '');
    const i = step(
      list,
      this.lastProblem,
      this.cursor,
      dir,
      this.docs.map((d) => d.uri),
    );
    const p = list[i];
    if (!p) return;
    this.lastProblem = p;
    this.openProblem(p);
  }

  openProblem(p: Problem): void {
    if (p.uri === '') return;
    this.lastProblem = p;
    this.show({ kind: 'text', uri: p.uri });
    if (p.line !== null) {
      this.revealAt(p.uri, p.line, p.character);
      const id = rowAt(this.tree(this.doc(p.uri)), p.line);
      if (id) this.selected = { uri: p.uri, id };
    }
  }

  private seq = 0;
  revealAt(uri: string, line: number, character: number): void {
    this.reveal = { uri, line, character, seq: ++this.seq };
    this.cursor = { uri, line };
  }

  /** A tree row chosen: selected, and its place shown. */
  choose(node: TreeNode): void {
    const d = this.current;
    if (!d) return;
    this.selected = { uri: d.uri, id: node.id };
    const t = node.target;
    if (!t) return;
    if ('line' in t) {
      this.show({ kind: 'text', uri: d.uri });
      this.revealAt(d.uri, t.line, 0);
    } else if (t.doc === 'components' || t.doc === 'models' || t.doc === 'reactions' || t.doc === 'units')
      this.showSection(d.uri, t.doc);
    else if (t.doc === 'diagram') this.show({ kind: 'text', uri: d.uri });
    else this.show({ kind: 'settings', uri: null });
  }

  /** The text moved its cursor: the tree follows. */
  moved(uri: string, line: number): void {
    this.cursor = { uri, line };
    const id = rowAt(this.tree(this.doc(uri)), line);
    if (id && (this.selected?.id !== id || this.selected.uri !== uri)) this.selected = { uri, id };
  }

  // --- runs ----------------------------------------------------------------

  async solve(): Promise<void> {
    const d = this.current;
    if (!d || this.run) return;
    const started = performance.now();
    const history: Solved['history'] = [];
    const req = this.service.request<{ report: Report; tables: ResultTable[] }>(
      'reflux/solve',
      { textDocument: { uri: d.uri } },
      (p) => {
        if (p.kind === 'pass' && this.run) {
          this.run.passes++;
          const tears = (p.tears as number[]) ?? [];
          const specs = (p.specs as number[]) ?? [];
          history.push({
            block: p.block as number,
            number: p.number as number,
            residual: Math.max(0, ...tears.map(Math.abs), ...specs.map(Math.abs)),
          });
        }
      },
    );
    this.run = { uri: d.uri, started, passes: 0, cancel: () => req.cancel() };
    const version = d.version;
    let report: Report | null;
    let tables: ResultTable[];
    let status: Solved['status'] = 'failed';
    let message: string;
    try {
      const r = await req.result;
      report = r.report;
      tables = r.tables;
      status = report.status === 'solved' ? 'solved' : 'failed';
      message = report.error?.message ?? '';
    } catch (e) {
      if (e instanceof RpcError && e.code === requestCancelled) status = 'cancelled';
      message = e instanceof Error ? e.message : String(e);
      const data =
        e instanceof RpcError ? (e.data as { report?: Report; tables?: ResultTable[] } | undefined) : undefined;
      report = data?.report ?? null;
      tables = data?.tables ?? [];
    }
    const ms = performance.now() - started;
    const passes = this.run?.passes ?? 0;
    this.run = null;
    const now = this.doc(d.uri);
    this.lastReport = report;
    this.solved = {
      uri: d.uri,
      ms,
      status,
      message,
      method: report?.solver?.method ?? '',
      passes,
      tables,
      history,
      balance: report?.balance ? Math.abs(report.balance.energy) : null,
    };
    if (now) {
      now.solve = report
        ? {
            status: report.status === 'solved' ? 'solved' : 'failed',
            stale: now.version !== version,
            units: report.units.map((u) => ({ name: u.name, warnings: u.warnings })),
            streams: report.streams.map((s) => s.name),
            error: report.error ? { unit: report.error.unit, message: report.error.message } : null,
          }
        : null;
    }
    if (status !== 'solved') this.results = 'messages';
  }

  stop(): void {
    this.run?.cancel();
  }

  // --- commands --------------------------------------------------------------

  readonly commands: Command[] = [
    { id: 'file.new', title: 'New flowsheet', menu: 'File', group: 0, key: 'Ctrl+N', run: () => this.newFlowsheet() },
    { id: 'file.open', title: 'Open…', menu: 'File', group: 0, key: 'Ctrl+O', run: () => this.openDialog() },
    {
      id: 'file.start',
      title: 'Start page',
      menu: 'File',
      group: 0,
      run: () => this.show({ kind: 'start', uri: null }),
    },
    {
      id: 'file.save',
      title: 'Save',
      menu: 'File',
      group: 1,
      key: 'Ctrl+S',
      run: () => void this.saveDoc(),
      enabled: () => !!this.current,
    },
    {
      id: 'file.saveAs',
      title: 'Save as…',
      menu: 'File',
      group: 1,
      key: 'Ctrl+Shift+S',
      run: () => void this.saveDoc(this.current, true),
      enabled: () => !!this.current,
    },
    {
      id: 'file.close',
      title: 'Close tab',
      menu: 'File',
      group: 2,
      key: 'Ctrl+W',
      run: () => this.closeActive(),
      enabled: () => !!activeTab(this.area),
    },
    {
      id: 'file.newWindow',
      title: 'New window',
      menu: 'File',
      group: 2,
      key: 'Ctrl+Shift+N',
      run: () => this.newWindow(),
    },
    {
      id: 'file.settings',
      title: 'Settings',
      menu: 'File',
      group: 3,
      key: 'Ctrl+,',
      run: () => this.show({ kind: 'settings', uri: null }),
    },
    { id: 'edit.undo', title: 'Undo', menu: 'Edit', group: 0, key: 'Ctrl+Z', run: () => this.undo(false) },
    { id: 'edit.redo', title: 'Redo', menu: 'Edit', group: 0, key: 'Ctrl+Y', run: () => this.undo(true) },
    {
      id: 'edit.anything',
      title: 'Go to anything',
      menu: 'Edit',
      group: 1,
      key: 'Ctrl+P',
      run: () => this.openOverlay('anything'),
    },
    {
      id: 'edit.commands',
      title: 'Commands',
      menu: 'Edit',
      group: 1,
      key: 'Ctrl+Shift+P',
      run: () => this.openOverlay('commands'),
    },
    {
      id: 'view.text',
      title: 'Text',
      menu: 'View',
      group: 0,
      run: () => this.showCurrent('text'),
      enabled: () => !!this.current,
    },
    {
      id: 'view.split',
      title: 'Split right',
      menu: 'View',
      group: 1,
      key: 'Ctrl+\\',
      run: () => void (this.area = split(this.area, this.area.focus)),
      enabled: () => !!activeTab(this.area),
    },
    {
      id: 'view.window',
      title: 'Move to new window',
      menu: 'View',
      group: 1,
      run: () => this.moveToWindow(),
      enabled: () => !!this.active,
    },
    {
      id: 'view.nextTab',
      title: 'Next tab',
      menu: 'View',
      group: 1,
      key: 'Ctrl+PageDown',
      run: () => this.cycleTab(1),
    },
    {
      id: 'view.prevTab',
      title: 'Previous tab',
      menu: 'View',
      group: 1,
      key: 'Ctrl+PageUp',
      run: () => this.cycleTab(-1),
    },
    {
      id: 'view.messages',
      title: 'Messages',
      menu: 'View',
      group: 2,
      key: 'Ctrl+Shift+M',
      run: () => void (this.results = 'messages'),
    },
    { id: 'view.streams', title: 'Streams', menu: 'View', group: 2, run: () => void (this.results = 'streams') },
    {
      id: 'view.convergence',
      title: 'Convergence',
      menu: 'View',
      group: 2,
      run: () => void (this.results = 'convergence'),
    },
    {
      id: 'view.dark',
      title: 'Dark theme',
      menu: 'View',
      group: 3,
      run: () => this.setTheme(this.settings.theme === 'dark' ? 'light' : 'dark'),
      checked: () => this.settings.theme === 'dark',
    },
    {
      id: 'view.toggleResults',
      title: 'Toggle bottom pane',
      menu: 'View',
      group: 2,
      key: 'Ctrl+J',
      run: () => this.toggleResults(),
    },
    {
      id: 'flowsheet.next',
      title: 'Next problem',
      menu: 'Flowsheet',
      group: 0,
      key: 'F8',
      run: () => this.goToProblem(1),
    },
    {
      id: 'flowsheet.prev',
      title: 'Previous problem',
      menu: 'Flowsheet',
      group: 0,
      key: 'Shift+F8',
      run: () => this.goToProblem(-1),
    },
    {
      id: 'basis.components',
      title: 'Components',
      menu: 'Basis',
      group: 0,
      run: () => this.chooseRow('basis.components'),
      enabled: () => !!this.current,
    },
    {
      id: 'basis.models',
      title: 'Models',
      menu: 'Basis',
      group: 0,
      run: () => this.chooseRow('basis.models'),
      enabled: () => !!this.current,
    },
    {
      id: 'basis.reactions',
      title: 'Reactions',
      menu: 'Basis',
      group: 0,
      run: () => this.chooseRow('basis.reactions'),
      enabled: () => !!this.current,
    },
    {
      id: 'basis.units',
      title: 'Units of measure',
      menu: 'Basis',
      group: 0,
      run: () => this.showUnits(),
    },
    {
      id: 'basis.simulation',
      title: 'Simulation settings',
      menu: 'Basis',
      group: 1,
      key: 'Ctrl+Shift+,',
      run: () => {
        const d = this.current;
        if (d) this.showSection(d.uri, this.sectionOf(d.uri));
      },
      enabled: () => !!this.current,
    },
    {
      id: 'run.solve',
      title: 'Solve',
      menu: 'Run',
      group: 0,
      key: 'F5',
      run: () => this.solve(),
      enabled: () => !!this.current && !this.run,
    },
    {
      id: 'run.stop',
      title: 'Stop',
      menu: 'Run',
      group: 0,
      key: 'Shift+F5',
      run: () => this.stop(),
      enabled: () => !!this.run,
    },
    {
      id: 'run.auto',
      title: 'Auto-solve',
      menu: 'Run',
      group: 0,
      run: () => this.toggleAuto(),
      checked: () => this.settings.autoSolve,
    },
    { id: 'run.restart', title: 'Restart the service', menu: 'Run', group: 1, run: () => this.service.restart() },
    {
      id: 'tools.settings',
      title: 'Settings',
      menu: 'Tools',
      group: 0,
      run: () => this.show({ kind: 'settings', uri: null }),
    },
    {
      id: 'help.commands',
      title: 'Keyboard shortcuts',
      menu: 'Help',
      group: 0,
      run: () => this.openOverlay('commands'),
    },
    {
      id: 'help.about',
      title: 'About reflux',
      menu: 'Help',
      group: 0,
      run: () =>
        this.note(
          'info',
          `reflux ${this.version || '(the service is starting)'}: an open-source steady-state process simulator.`,
        ),
    },
  ];

  command(id: string): Command | undefined {
    return this.commands.find((c) => c.id === id);
  }

  async runCommand(c: Command): Promise<void> {
    this.menu = null;
    this.overlay = null;
    if (c.enabled && !c.enabled()) return;
    await c.run();
  }

  /** A key press: the command it's the shortcut of, unless a text field takes it. */
  key(e: KeyLike & { preventDefault(): void }, inText: boolean): boolean {
    const s = shortcutOf(e);
    if (s === '') return false;
    if (s === 'Esc') {
      if (this.overlay || this.menu) {
        this.overlay = null;
        this.menu = null;
        e.preventDefault();
        return true;
      }
      return false;
    }
    if (inText && belongsToText(s)) return false;
    const c = this.commands.find((x) => x.key === s);
    if (!c) return false;
    e.preventDefault();
    void this.runCommand(c);
    return true;
  }

  openOverlay(mode: 'anything' | 'commands'): void {
    this.menu = null;
    this.overlay = { mode, query: '' };
  }

  /**
   * Undo (or redo) in a field undoes its own typing; anywhere else the
   * current document's text, in the editor's one history, whichever editor
   * made the change (the text, or a basis editor's edit).
   */
  undo(redo: boolean): void {
    const el = typeof document === 'undefined' ? null : document.activeElement;
    const field =
      !!el &&
      (el.tagName === 'INPUT' ||
        el.tagName === 'SELECT' ||
        (el.tagName === 'TEXTAREA' && !el.closest('.monaco-editor')));
    if (field) {
      document.execCommand(redo ? 'redo' : 'undo');
      return;
    }
    const d = this.current;
    if (!d || !this.host) return;
    if (redo) this.host.redo(d.uri);
    else this.host.undo(d.uri);
  }

  private closeActive(): void {
    const g = this.area.groups.find((x) => x.id === this.area.focus);
    if (g && g.active >= 0) void this.closeTab(g.id, g.active);
  }

  private cycleTab(dir: 1 | -1): void {
    const g = this.area.groups.find((x) => x.id === this.area.focus);
    if (!g || g.tabs.length === 0) return;
    this.area = {
      ...this.area,
      groups: this.area.groups.map((x) =>
        x === g ? { ...g, active: (g.active + dir + g.tabs.length) % g.tabs.length } : x,
      ),
    };
    this.title();
  }

  private showCurrent(kind: DocKind): void {
    const d = this.current;
    if (d) this.show({ kind, uri: d.uri });
  }

  chooseRow(id: string): void {
    const node = flatten(this.tree()).find((n) => n.id === id);
    if (node) this.choose(node);
  }

  private toggleAuto(): void {
    this.settings.autoSolve = !this.settings.autoSolve;
    this.save();
  }

  /** Go to anything's items: every row of the tree, recent files, commands. */
  anything(): { label: string; detail: string; kind: string; run(): void }[] {
    const out: { label: string; detail: string; kind: string; run(): void }[] = [];
    const walk = (nodes: TreeNode[], path: string[]) => {
      for (const n of nodes) {
        if (path.length > 0)
          out.push({
            label: n.label,
            detail: [...path, n.detail].filter(Boolean).join(' › '),
            kind: kindOf(n),
            run: () => this.choose(n),
          });
        walk(n.children, [...path, n.label]);
      }
    };
    walk(this.tree(), []);
    for (const p of this.settings.recent)
      out.push({ label: baseName(p), detail: p, kind: 'file', run: () => void this.openPath(p) });
    for (const c of this.commands)
      out.push({
        label: c.title,
        detail: [c.menu, c.key].filter(Boolean).join(' · '),
        kind: 'command',
        run: () => void this.runCommand(c),
      });
    return out;
  }
}

function kindOf(n: TreeNode): string {
  const top = n.id.split('.')[0] ?? '';
  return (
    (
      {
        unit: 'unit',
        stream: 'stream',
        feed: 'feed',
        reaction: 'reaction',
        site: 'reaction',
        study: 'study',
        optimize: 'study',
        fit: 'study',
        spec: 'spec',
        model: 'model',
        components: 'basis',
      } as Record<string, string>
    )[top] ?? 'section'
  );
}

function lineOfUnit(tree: TreeNode[], name: string): number | null {
  const n = flatten(tree).find((x) => x.id === `unit.${name}`);
  return n?.target && 'line' in n.target ? n.target.line : null;
}

export { keyOf };
