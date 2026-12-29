// The application's state and what it does: one per window. The service and
// the shell are behind it; the components read it and call its commands.

import {
  addRecent,
  defaults,
  groundOf,
  keptFor,
  movedRecent,
  openedAt,
  parse,
  samePath,
  storageKey,
  themeDrawn,
  withoutRecent,
  zoomStep,
  type Ground,
  type OwnTheme,
  type PlotTheme,
  type Settings,
  type SystemLook,
  type Theme,
} from './lib/settings';
import {
  activeTab,
  close,
  closeEvery,
  isRun,
  keyOf,
  newArea,
  open as openTab,
  pin,
  pinned,
  rename,
  renameRun,
  split,
  uris,
  viewed,
  type Area,
  type DocKind,
  type Section,
  type Tab,
} from './lib/area';
import { DiagramState } from './diagram.svelte';
import { Plans } from './plans.svelte';
import { runTable, timesOf } from './lib/moments';
import { momentWords } from './lib/time';
import { planWords, runs, type Input, type PlanKind, type RunPlan } from './lib/planform';
import { blockOfRow, isLoaded, opensAsDiagram, rowsOf, type Align, type Sheet } from './lib/diagram';
import { judge, modelName, newDoc, newFlowsheet, unsaved, windowTitle, type Doc, keepOutline } from './lib/documents';
import { isUnfinished, type Diagnostic, type DocumentSymbol } from './lib/lsp';
import { fromDiagnostics, fromReport, sorted, step, type Problem, type Severity } from './lib/problems';
import { RpcError, requestCancelled } from './lib/rpc';
import type { EditorHost, HostApp } from './lib/host';
import { applyEdits, contentChanges, type TextChange, type TextEdit } from './lib/edits';
import type { Operation } from './lib/basis';
import type { Inspected } from './lib/inspected';
import { Service, type ServiceState, type UnitSet } from './lib/service';
import { badName, freshName, serviceOption, setNamed, type Quantity } from './lib/units';
import { buildTree, flatten, rowAt, type TreeInput, type TreeNode } from './lib/tree';
import {
  badLook,
  fingerprint,
  goneLook,
  summaryOf,
  whyNotDrawn,
  type LastResult,
  type Look,
  type Summary,
} from './lib/recent';
import { mostUnits, phaseOf } from './lib/sketch';
import { copyName, lessonOf, textOf, type Example } from './lib/examples';
import { baseName, uriOf, untitledUri } from './lib/uri';
import { shortcutOf, belongsToText, webViewTakes, type KeyLike } from './lib/keys';
import type { Shell } from './shell';
import { autoSolveDue, heard, type Block, type Progress, type ResultTable, type RunKind } from './lib/runs';
import { binaryParts, plotName, plotRef, type PlotRef } from './lib/plots';
import { toDo } from './lib/unitform';
import { plotCsv, type Plot } from './lib/chart';
import { warmLayout } from './lib/layout';
import { pngBytes, svgText } from './lib/exports';

export type { ResultTable } from './lib/runs';

/** What came of a change to the text: made, with its notes, or refused, with why. */
export type Edited = { ok: true; notes: string[] } | { ok: false; why: string; key?: string };

/**
 * The field the keys are in left and come back to, so what's typed in it is
 * written as Tab would write it. Never the text's editor, whose text is the
 * document's already.
 */
function leaveField(): void {
  const el = typeof document === 'undefined' ? null : document.activeElement;
  if (!(el instanceof HTMLElement) || !el.matches('input, select, textarea') || el.closest('.monaco-editor')) return;
  el.blur();
  if (el.isConnected) el.focus({ preventScroll: true });
}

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

interface Report {
  status: string;
  error: { kind: string; unit: string; key: string; message: string; reason: string; line: number } | null;
  units: { name: string; type: string; inlets: string[]; outlets: string[]; warnings: string[] }[];
  streams: { name: string; molar_flow: number; vapour_fraction: number }[];
  solver?: { method: string };
  blocks?: { solved_by: string; iterations: number }[];
  balance?: { component: number; energy: number };
}

/** A run under way: one at a time, as the service's worker takes them. */
export interface Run extends Progress {
  uri: string;
  /** The document's version it runs on. */
  version: number;
  /** Begun by Auto-solve, not asked for: one that is asked for never gives way to it. */
  auto: boolean;
  started: number;
  cancel(): void;
}

export interface Solved {
  uri: string;
  /** The document's version it solved: older than the text's, it's stale. */
  version: number;
  ms: number;
  status: 'solved' | 'failed' | 'cancelled';
  message: string;
  method: string;
  passes: number;
  balance: number | null;
  tables: ResultTable[];
  /** The command's --csv, the clipboard's and export's text: null where it has none. */
  csv: string | null;
  blocks: Block[];
  /** What finished each block, in the order of the blocks' own numbers, and Newton's steps in it. */
  ways: { by: string; steps: number }[];
  /** Each unit as it was solved: its streams, and what to read its results with. */
  units: Report['units'];
}

/** A study's, optimisation's or fit's last run: its report, tables and CSV, as the service answered. */
export interface Outcome {
  uri: string;
  kind: Exclude<RunKind, 'solve'>;
  name: string;
  version: number;
  ms: number;
  status: 'done' | 'failed' | 'cancelled';
  /** Why it failed or stopped, from the service. */
  message: string;
  report: Record<string, unknown> | null;
  tables: ResultTable[];
  csv: string | null;
}

/** An outcome's key: its kind, file and name. */
export const outcomeKey = (kind: string, uri: string, name: string): string => `${kind}:${uri}#${name}`;

/** A run through time in front, and the moment of it looked at. */
export interface Watched {
  outcome: Outcome;
  table: ResultTable;
  /** The moment's place, and when it is, s. */
  at: number;
  time: number;
  /** The moment in words. */
  said: string;
  /** The steady solution is shown in its place. */
  steady: boolean;
  stale: boolean;
}

interface Answer {
  report: Report;
  tables: ResultTable[];
  csv: string | null;
}

/** How long after an edit's diagnostics Auto-solve starts: a burst of keystrokes solves once. */
const autoSolveDelay = 120;

/** A study's or optimisation's workers: the processors, up to eight (any number gives the same bytes). */
const workers = (): number => Math.max(1, Math.min(8, globalThis.navigator?.hardwareConcurrency || 1));

/** Why a run's report says it failed: its reason, or its error's message. */
function reasonOf(report: Record<string, unknown> | null): string {
  if (!report) return '';
  if (typeof report.reason === 'string' && report.reason) return report.reason;
  const e = report.error as { message?: unknown } | null | undefined;
  return typeof e?.message === 'string' ? e.message : '';
}

/** A record without one of its keys. */
/** No plots, the one array each time, so a tree built on it is kept. */
const noPlots: string[] = [];

const without = <T>(o: Record<string, T>, key: string): Record<string, T> =>
  Object.fromEntries(Object.entries(o).filter(([k]) => k !== key));

export const menus: Command['menu'][] = ['File', 'Edit', 'View', 'Flowsheet', 'Basis', 'Run', 'Tools', 'Help'];

const windows = typeof navigator !== 'undefined' && /Win/i.test(navigator.platform || navigator.userAgent);

/**
 * A state kept for as long as its document, whichever component asks for it
 * first. What it works out ($derived) belongs to where it's made: made in a
 * component's, it stops following anything once that component goes, and a
 * diagram covered by a study's page came back with the drawing it had.
 */
function kept<T>(make: () => T): T {
  let made!: T;
  $effect.root(() => {
    made = make();
  });
  return made;
}

export class App {
  settings = $state<Settings>(structuredClone(defaults));
  private system = $state.raw<SystemLook>({ dark: false, contrast: false });
  /** The theme drawn, the system's worked out, and the ground it's on. */
  get theme(): OwnTheme {
    return themeDrawn(this.settings.theme, this.system);
  }
  get ground(): Ground {
    return groundOf(this.theme);
  }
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
  /** Each study's, optimisation's and fit's last run, by outcomeKey. */
  outcomes = $state<Record<string, Outcome>>({});
  /** The stream table's streams chosen, by document: none chosen shows them all. */
  shownStreams = $state<Record<string, string[]>>({});
  version = $state('');
  private lastProblem: Problem | null = null;
  private untitled = 0;
  private refreshTimers: Record<string, ReturnType<typeof setTimeout>> = {};
  service!: Service;
  /** Each flowsheet's Simulation tab's section, by its URI: Components first. */
  sections = $state<Record<string, Section>>({});
  /** The recent files as the start page last looked at them, by path. */
  looks = $state.raw<Record<string, Look>>({});
  /** A recent file being looked at, open in the service until it's closed again, by its URI. */
  private peeking: Record<string, Promise<void> | undefined> = {};
  /** The files being opened, by their URI: not looked at meanwhile, which would close them in the service. */
  private readonly opening: Record<string, boolean> = {};
  /** The examples opened and not solved yet: each is solved once, when the service has checked it. */
  private unsolvedExamples: string[] = [];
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
      // The system's look, followed as it changes.
      const dark = window.matchMedia('(prefers-color-scheme: dark)');
      const contrast = window.matchMedia('(forced-colors: active)');
      const look = () => (this.system = { dark: dark.matches, contrast: contrast.matches });
      dark.addEventListener('change', look);
      contrast.addEventListener('change', look);
      look();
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
            // When it first answered, on the page's clock: criterion 13's start
            // to ready (e2e/speed.test.ts).
            if (performance.getEntriesByName('reflux service ready').length === 0) {
              performance.mark('reflux service ready');
              warmWhenDrawn();
            }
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
      host.opened(d.uri, d.text, d.before);
      d.before = [];
      host.markers(d.uri, d.diagnostics);
    }
  }

  /** What the editor asks of the App. */
  get hostApp(): HostApp {
    return {
      request: <T>(method: string, params: Record<string, unknown>) => this.service.request<T>(method, params).result,
      legend: () => this.service.legend,
      edited: (uri, text, changes) => this.edited(uri, text, changes),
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
   * step to undo there; the service hears either way. A step made before the
   * editor has loaded is kept for its history.
   */
  change(uri: string, text: string): void {
    if (this.host?.replace(uri, text)) return;
    const d = this.doc(uri);
    if (d && d.text !== text) d.before.push(d.text);
    this.edited(uri, text);
  }

  /**
   * A basis editor's change (D5): the operations made by the service as
   * text edits on this version of the text, applied as one change. The
   * answer's notes, or why it was refused, nothing changed.
   */
  editText(uri: string, operations: Operation[]): Promise<Edited> {
    const done = this.makeEdit(uri, operations);
    this.onItsWay(uri, done);
    return done;
  }

  private async makeEdit(uri: string, operations: Operation[]): Promise<Edited> {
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
      // By the name it has now: it may have been saved under another since.
      this.change(d.uri, applyEdits(text, r.edits));
      const notes = r.notes ?? [];
      for (const n of notes) this.note('info', n);
      return { ok: true, notes };
    } catch (e) {
      const of = e instanceof RpcError ? (e.data as { key?: string } | undefined) : undefined;
      return { ok: false, why: e instanceof Error ? e.message : String(e), key: of?.key };
    }
  }

  /** Each document's changes on their way to its text: asked of the service, or waiting their turn in a form. */
  private readonly making: Record<string, Promise<unknown>[]> = {};
  onItsWay(uri: string, change: Promise<unknown>): void {
    (this.making[uri] ??= []).push(change);
    const over = () => (this.making[uri] = (this.making[uri] ?? []).filter((p) => p !== change));
    change.then(over, over);
  }

  /** The form of a feed of the file, open: what's typed in it waits for Apply. */
  feedForm: { uri: string; apply: () => Promise<boolean> } | null = null;

  /**
   * Everything typed for a document is in its text: the field the keys are in
   * is left, a feed's form applied, and the changes on their way are made. A
   * solve or a save comes after this, so neither has the number before the
   * one on the screen. False if a feed's form has something to put right.
   */
  private async written(uri: string): Promise<boolean> {
    leaveField();
    const ok = this.feedForm?.uri === uri ? await this.feedForm.apply() : true;
    while (this.making[uri]?.length) await Promise.allSettled(this.making[uri]);
    return ok;
  }

  // --- settings ----------------------------------------------------------

  save(): void {
    this.storage.setItem(storageKey, JSON.stringify(this.settings));
  }

  setTheme(theme: Theme): void {
    this.settings.theme = theme;
    this.save();
  }

  setPlotTheme(theme: PlotTheme): void {
    this.settings.plotTheme = theme;
    this.save();
  }

  /** The whole interface's size (Ctrl+Plus, Ctrl+Minus, Ctrl+0, Settings): one of the levels, else its own size. */
  setZoom(zoom: number): void {
    this.settings = parse(JSON.stringify({ ...this.settings, zoom }));
    this.save();
  }

  /** A tab of the bottom pane, the pane shown again if it was hidden. */
  showResults(tab: ResultsTab): void {
    this.results = tab;
    if (!this.settings.panes.resultsVisible) this.toggleResults();
  }

  toggleResults(): void {
    this.settings.panes.resultsVisible = !this.settings.panes.resultsVisible;
    this.save();
  }

  /** The diagram's palette by its units' names, or its symbols alone. */
  togglePalette(): void {
    this.settings.panes.paletteNames = !this.settings.panes.paletteNames;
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
    await this.restartIn(serviceOption(this.settings.units, this.settings.unitSets));
  }

  /**
   * The service started again in another unit set: the results shown were in
   * the old one, so they go, and with Auto-solve on the solve shown is made
   * again. A study's is run again by asking.
   */
  private async restartIn(option: ReturnType<typeof serviceOption>): Promise<void> {
    const shown = this.solved ? this.doc(this.solved.uri) : undefined;
    this.solved = null;
    this.outcomes = {};
    this.lastSolve = {};
    await this.service.setUnits(option);
    if (shown && this.settings.autoSolve && this.serviceState === 'ready') await this.solve(shown, true);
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
    if (this.settings.units === set) await this.restartIn(serviceOption(set, this.settings.unitSets));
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

  /** Whether the start page, or the examples, is in front: the flowsheet's panes and controls then hide. */
  get starting(): boolean {
    const kind = activeTab(this.area)?.kind;
    return kind === 'start' || kind === 'examples';
  }

  /**
   * A recent file looked at for the start page: its model, counts and
   * drawing. An open document's are its text's as it is, by its own URI;
   * another file's are read by opening it in the service, asking, and closing
   * it again, and only if it changed since the last look.
   */
  look(path: string): Promise<void> {
    const uri = uriOf(path);
    const under = this.peeking[uri];
    if (under || this.opening[uri] || this.serviceState !== 'ready') return under ?? Promise.resolve();
    const done = this.lookAt(path, uri)
      .then((l) => {
        if (l) this.looks = { ...this.looks, [path]: l };
      })
      .catch(() => {
        // A stopped service: looked at again when the page next shows.
      })
      .finally(() => {
        this.peeking[uri] = undefined;
      });
    this.peeking[uri] = done;
    return done;
  }

  /** What a look finds, or null where the last one stands. */
  private async lookAt(path: string, uri: string): Promise<Look | null> {
    const open = this.docs.find((d) => d.path !== null && samePath(d.path, path, windows));
    if (open) return this.lookIn(open.uri, open.text, null);
    const modified = await this.shell.modified(path).catch(() => null);
    if (modified === null) return goneLook;
    if (this.looks[path]?.modified === modified) return null;
    let text: string;
    try {
      text = await this.shell.readText(path);
    } catch (e) {
      return badLook(modified, '', `It can't be read: ${e instanceof Error ? e.message : String(e)}`);
    }
    this.service.notify('textDocument/didOpen', { textDocument: { uri, languageId: 'toml', version: 0, text } });
    try {
      return await this.lookIn(uri, text, modified);
    } finally {
      this.service.notify('textDocument/didClose', { textDocument: { uri } });
    }
  }

  /** The service asked about a text it has open: its model, counts and drawing. */
  private async lookIn(uri: string, text: string, modified: number | null): Promise<Look> {
    const of = { textDocument: { uri } };
    const [outline, model] = await Promise.all([
      this.service.request<DocumentSymbol[] | null>('textDocument/documentSymbol', of).result,
      this.service.request<{ model: { equation?: string; liquid?: string; vapour?: string } | null }>(
        'reflux/model',
        of,
      ).result,
    ]);
    const print = fingerprint(text);
    if (!outline?.length) return badLook(modified, print, "It doesn't read as a flowsheet.");
    const summary: Summary = summaryOf(text, outline, modelName(model.model));
    const sheet =
      summary.units > mostUnits ? null : await this.service.request<Sheet | null>('reflux/flowsheet', of).result;
    const why = whyNotDrawn(summary, sheet);
    return { modified, gone: false, text: print, summary, sheet: !why && isLoaded(sheet) ? sheet : null, why };
  }

  /** A recent file's last result, if its text is still the one that was solved. */
  lastResult(path: string): LastResult | null {
    const text = this.looks[path]?.text;
    const d = this.docs.find((x) => x.path !== null && samePath(x.path, path, windows));
    if (d?.result && d.solve && !d.solve.stale && text) return { ...d.result, text };
    const kept = this.settings.results[path];
    return kept && kept.text === text ? kept : null;
  }

  /** A file's result kept for the start page: once it's solved as it was saved, or saved as it was solved. */
  private keepResult(d: Doc): void {
    if (d.path === null || !d.result || !d.solve || d.solve.stale || d.text !== d.saved) return;
    const { state, phases } = d.result;
    this.settings.results = keptFor(this.settings.recent, {
      ...this.settings.results,
      // Too many to draw is too many to keep.
      [d.path]: { text: fingerprint(d.saved), state, phases: d.solve.units.length > mostUnits ? {} : phases },
    });
    this.save();
  }

  /** A recent file that has moved: found by its user, and opened from where it is now. */
  async findRecent(path: string): Promise<void> {
    const to = await this.shell.openDialog();
    if (!to) return;
    Object.assign(this.settings, movedRecent(this.settings, path, to, windows));
    this.save();
    await this.openPath(to);
  }

  /** A file taken off the recent list; the file itself isn't touched. */
  removeRecent(path: string): void {
    Object.assign(this.settings, withoutRecent(this.settings, path));
    this.save();
  }

  async openPath(path: string): Promise<void> {
    const there = this.docs.find((d) => d.path !== null && samePath(d.path, path, windows));
    if (there) {
      this.show({ kind: 'text', uri: there.uri });
      return;
    }
    const uri = uriOf(path);
    if (this.opening[uri]) return;
    this.opening[uri] = true;
    try {
      // The service has it open for the start page's look: closed first.
      await this.peeking[uri];
      let text: string;
      try {
        text = await this.shell.readText(path);
      } catch (e) {
        this.note('error', `${path} can't be read: ${e instanceof Error ? e.message : String(e)}`);
        return;
      }
      const modified = await this.shell.modified(path);
      this.add(newDoc(uri, path, baseName(path), text, modified));
      this.remember(path);
      this.show({ kind: 'text', uri });
    } finally {
      this.opening[uri] = false;
    }
  }

  /**
   * An example opened: a copy of it with no file yet, which Save asks a place
   * for, so the example itself is never written. Solved once by itself.
   */
  async openExample(e: Example): Promise<void> {
    const text = await textOf(e);
    const uri = untitledUri(++this.untitled);
    const name = copyName(
      e.file,
      this.docs.map((d) => d.name),
    );
    const d = newDoc(uri, null, name, text, null);
    // Nothing of its user's is in it yet: it closes with no question.
    d.saved = text;
    this.unsolvedExamples.push(uri);
    this.add(d);
    this.show({ kind: 'text', uri });
  }

  /** An example's lesson, in the user's browser: a PDF on the web, so it needs a network. */
  async openLesson(e: Example): Promise<void> {
    const url = lessonOf(e);
    await this.shell
      .openPage(url)
      .catch((why: unknown) => this.note('error', `Couldn't open the lesson: ${String(why)}. It's at ${url}`));
  }

  private remember(path: string): void {
    this.settings.recent = addRecent(this.settings.recent, path, windows);
    this.settings.opened = openedAt(this.settings.opened, this.settings.recent, path, Date.now());
    this.save();
  }

  show(tab: Tab, beside = false): void {
    // A flowsheet's tab opened afresh shows its diagram, if it has a unit to
    // draw; a tab already open keeps the view it has.
    const d = tab.kind === 'text' && tab.uri && !tab.view ? this.doc(tab.uri) : null;
    if (d && tab.kind === 'text') tab = { ...tab, view: opensAsDiagram(d.text) ? 'diagram' : 'text' };
    this.area = openTab(this.area, tab, beside);
    this.title();
  }

  /**
   * The text changed in the editor: the service hears of it, by the editor's
   * changes where they make it (else the whole text), and results go stale.
   */
  edited(uri: string, text: string, changes: readonly TextChange[] = []): void {
    const d = this.doc(uri);
    if (!d || d.text === text) return;
    const sent = contentChanges(d.text, text, changes);
    d.text = text;
    d.version++;
    if (d.solve) d.solve.stale = true;
    this.service.notify('textDocument/didChange', { textDocument: { uri, version: d.version }, contentChanges: sent });
    this.title();
  }

  /**
   * The saves asked for, one after another. Each waits for the disk, and two
   * at once could end the other way round, the older text on the disk.
   */
  private saves: Promise<unknown> = Promise.resolve();

  async saveDoc(d: Doc | undefined = this.current, as = false): Promise<boolean> {
    if (!d) return false;
    await this.written(d.uri);
    let path = d.path;
    if (as || path === null) {
      const chosen = await this.shell.saveDialog(d.path ?? d.name);
      if (!chosen) return false;
      // Two documents on one file would each take the other's changes for its own.
      const there = this.docs.find((x) => x !== d && x.path !== null && samePath(x.path, chosen, windows));
      if (there) {
        this.note(
          'error',
          `${d.name} wasn't saved: ${there.name} is open in another tab. Close it, or choose another name.`,
        );
        this.showResults('messages');
        return false;
      }
      path = chosen;
    }
    const text = d.text;
    const to = path;
    const written = this.saves.then(async () => {
      await this.shell.writeText(to, text);
      d.saved = text;
      d.modified = await this.shell.modified(to);
      d.outside = null;
    });
    this.saves = written.catch(() => {});
    try {
      await written;
    } catch (e) {
      this.note('error', `${path} can't be written: ${e instanceof Error ? e.message : String(e)}`);
      return false;
    }
    if (d.path === null || !samePath(d.path, path, windows)) {
      // Under another name: the service closes the old URI and opens the new. It's
      // the same text at the same version, so what's known of it stays known.
      const old = d.uri;
      const uri = uriOf(path);
      this.service.notify('textDocument/didClose', { textDocument: { uri: old } });
      d.uri = uri;
      d.path = path;
      d.name = baseName(path);
      this.service.notify('textDocument/didOpen', {
        textDocument: { uri, languageId: 'toml', version: d.version, text: d.text },
      });
      this.area = rename(this.area, old, uri);
      this.moveRuns(old, uri);
      const section = this.sections[old];
      this.sections = without(this.sections, old);
      if (section) this.sections[uri] = section;
      for (const states of [this.planStates, this.diagramStates] as Map<string, { uri: string }>[]) {
        const its = states.get(old);
        states.delete(old);
        if (its) {
          its.uri = uri;
          states.set(uri, its);
        }
      }
      const plots = this.chosenPlots[old];
      this.chosenPlots = without(this.chosenPlots, old);
      if (plots?.length) this.keepPlots(uri, plots);
      this.host?.renamed(old, uri);
      if (this.selected?.uri === old) this.selected = { ...this.selected, uri };
    }
    this.remember(path);
    this.keepResult(d);
    this.title();
    return true;
  }

  /** A document's results, and the runs of it under way or to come, taken with it to its new name. */
  private moveRuns(old: string, uri: string): void {
    if (this.solved?.uri === old) this.solved = { ...this.solved, uri };
    this.outcomes = Object.fromEntries(
      Object.entries(this.outcomes).map(([key, o]) =>
        o.uri === old ? [outcomeKey(o.kind, uri, o.name), { ...o, uri }] : [key, o],
      ),
    );
    const last = this.lastSolve[old];
    this.lastSolve = without(this.lastSolve, old);
    if (last) this.lastSolve[uri] = last;
    const shown = this.shownStreams[old];
    this.shownStreams = without(this.shownStreams, old);
    if (shown) this.shownStreams[uri] = shown;
    if (this.run?.uri === old) this.run.uri = uri;
    if (this.queued === old) this.queued = uri;
    this.unsolvedExamples = this.unsolvedExamples.map((x) => (x === old ? uri : x));
  }

  /** Whether a document may go: saved, or its changes saved or let go. */
  private async mayClose(d: Doc): Promise<boolean> {
    await this.written(d.uri);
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
    this.unsolvedExamples = this.unsolvedExamples.filter((x) => x !== d.uri);
    if (this.selected?.uri === d.uri) this.selected = null;
    this.sections = without(this.sections, d.uri);
    this.planStates.delete(d.uri);
    // Opened again its versions begin again, so nothing said of it then would be newer than this.
    this.diagramStates.delete(d.uri);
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
      // A save of our own isn't a change outside.
      await this.saves;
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
    d.checked = p.version ?? d.version;
    this.host?.markers(d.uri, d.diagnostics);
    this.refresh(d.uri);
    if (this.unsolvedExamples.includes(d.uri)) this.solveExample();
    else this.autoSolve(d);
  }

  /** An example just opened solved, once it's checked and nothing else runs, Auto-solve on or off. */
  private solveExample(): void {
    if (this.run) return;
    const d = this.docs.find((x) => this.unsolvedExamples.includes(x.uri) && x.checked === x.version);
    if (!d) return;
    this.unsolvedExamples = this.unsolvedExamples.filter((x) => x !== d.uri);
    void this.solve(d, true);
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
        this.service.request<{
          model: { equation?: string; liquid?: string; vapour?: string } | null;
          streams?: string[];
        }>('reflux/model', { textDocument: { uri } }).result,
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
        now.streams = model?.streams ?? [];
      }
    } catch {
      // A stopped service is said elsewhere; the next answer refreshes.
    }
  }

  // --- the tree, problems and F8 -------------------------------------------

  tree(d: Doc | undefined = this.current): TreeNode[] {
    if (!d) return [];
    const input: TreeInput = {
      text: d.outlineText,
      outline: d.outline,
      diagnostics: d.diagnostics,
      solve: d.solve,
      streams: d.streams,
      units: this.settings.units,
      model: d.model,
      plots: this.plotNames(d.uri),
      waiting: this.plansOf(d.uri).waiting,
      unready: this.plansOf(d.uri).unready,
    };
    // One tree for each change of what it's built from, however many views
    // ask (a dozen at a keystroke: 100 ms on 1,050 units, step 17). A solve
    // is marked stale in place, so its mark is part of what's compared.
    const stale = d.solve?.stale ?? null;
    const kept = this.trees.get(d);
    if (
      kept &&
      kept.stale === stale &&
      (Object.keys(input) as (keyof TreeInput)[]).every((k) => kept.input[k] === input[k])
    )
      return kept.tree;
    const tree = buildTree(input);
    this.trees.set(d, { input, stale, tree });
    return tree;
  }

  /** Each document's last tree, with what it was built from. */
  private trees = new WeakMap<Doc, { input: TreeInput; stale: boolean | null; tree: TreeNode[] }>();

  /** Every problem, in the order F8 takes them. */
  get problems(): Problem[] {
    const out: Problem[] = [];
    for (const d of this.docs) {
      const tree = this.tree(d);
      const unitAt = (line: number) => {
        const id = rowAt(tree, line);
        return id?.startsWith('unit.') ? id.slice(5) : '';
      };
      const typeOf = (name: string) => flatten(tree).find((n) => n.id === `unit.${name}`)?.detail ?? '';
      out.push(...fromDiagnostics(d.uri, d.diagnostics, unitAt, (l, message) => toDo(l, typeOf(l.unit), message)));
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

  /** What's still to do before a flowsheet solves. */
  toDo(d: Doc | undefined = this.current): number {
    return d?.diagnostics.filter(isUnfinished).length ?? 0;
  }

  /** A problem's place: a setting still to give, in its unit's form on the diagram; else its line of the text. */
  openProblem(p: Problem): void {
    if (p.uri === '') return;
    this.lastProblem = p;
    if (p.key && p.unit) {
      this.showView('diagram');
      this.selected = { uri: p.uri, id: `unit.${p.unit}` };
      this.asked = { uri: p.uri, unit: p.unit, key: p.key };
      return;
    }
    this.show({ kind: 'text', uri: p.uri });
    if (p.line !== null) {
      this.revealAt(p.uri, p.line, p.character);
      const id = rowAt(this.tree(this.doc(p.uri)), p.line);
      if (id) this.selected = { uri: p.uri, id };
    }
  }

  /** A unit's form asked for from outside the diagram (Messages), which opens it once it's drawn. */
  asked = $state.raw<{ uri: string; unit: string; key: string } | null>(null);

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
    if ('run' in t) this.show({ kind: t.run, uri: d.uri, name: t.name });
    else if ('form' in t) this.openPlan(d.uri, t.form, t.name, false);
    else if ('plot' in t) this.showPlot(d.uri, { kind: t.plot, name: t.name });
    else if ('line' in t) {
      this.show({ kind: 'text', uri: d.uri });
      this.revealAt(d.uri, t.line, 0);
    } else if (
      t.doc === 'components' ||
      t.doc === 'models' ||
      t.doc === 'reactions' ||
      t.doc === 'solver' ||
      t.doc === 'units'
    )
      this.showSection(d.uri, t.doc);
    else if (t.doc === 'diagram') this.showView('diagram');
    else this.show({ kind: 'settings', uri: null });
  }

  /** The text moved its cursor: the tree follows. */
  moved(uri: string, line: number): void {
    this.cursor = { uri, line };
    const id = rowAt(this.tree(this.doc(uri)), line);
    if (id && (this.selected?.id !== id || this.selected.uri !== uri)) this.selected = { uri, id };
  }

  // --- runs ----------------------------------------------------------------

  /** Each document's last solve: the version it solved and how long it took, for Auto-solve. */
  private lastSolve: Record<string, { version: number; ms: number }> = {};
  private autoTimers: Record<string, ReturnType<typeof setTimeout>> = {};
  /** A document to solve once the run under way ends: Auto-solve cancelled that run for it. */
  private queued: string | null = null;

  /** A run's answer, or what a cancelled or failed run had done (the error's data) and why. */
  private async answer<T>(p: Promise<T>): Promise<{ answer: T | null; cancelled: boolean; message: string }> {
    try {
      return { answer: await p, cancelled: false, message: '' };
    } catch (e) {
      const data = e instanceof RpcError ? (e.data as T | undefined) : undefined;
      return {
        answer: data ?? null,
        cancelled: e instanceof RpcError && e.code === requestCancelled,
        message: e instanceof Error ? e.message : String(e),
      };
    }
  }

  /** When Auto-solve's run under way is over. */
  private autoEnds: Promise<unknown> | null = null;

  /** Whether a run that was asked for is under way: another waits to be asked for till it's over. */
  get running(): boolean {
    return !!this.run && !this.run.auto;
  }

  /**
   * Whether a run asked for can start: what's typed is in the text, and one
   * of Auto-solve's is over, so a key pressed during it isn't lost. A solve
   * of this very text is the one asked for, and goes on as that.
   */
  private async clear(d: Doc, solve: boolean): Promise<boolean> {
    if (!(await this.written(d.uri))) return false;
    while (this.run?.auto) {
      if (solve && this.run.uri === d.uri && this.run.version === d.version) {
        this.run.auto = false;
        return false;
      }
      await this.autoEnds;
    }
    return !this.run;
  }

  /** Solves a document: one run at a time. `auto`: Auto-solve's, which doesn't turn to Messages when it fails. */
  async solve(d: Doc | undefined = this.current, auto = false): Promise<void> {
    if (!d) return;
    // Auto-solve's is of the text as it is, whatever is being typed.
    if (auto ? this.run : !(await this.clear(d, true))) return;
    // Nothing to solve yet: Messages lists what's left to do, and no solve
    // is run for the service to refuse.
    if (d.checked === d.version && this.unfinished(d)) {
      if (!auto) this.showResults('messages');
      return;
    }
    const started = performance.now();
    const version = d.version;
    const blocks: Block[] = [];
    const req = this.service.request<Answer>('reflux/solve', { textDocument: { uri: d.uri } }, (p) => {
      heard(blocks, p);
      if (p.kind === 'pass' && this.run) this.run.passes++;
    });
    this.run = {
      uri: d.uri,
      version,
      auto,
      kind: 'solve',
      name: '',
      started,
      passes: 0,
      done: 0,
      total: 0,
      cancel: () => req.cancel(),
    };
    const answer = this.answer(req.result);
    if (auto) this.autoEnds = answer;
    const a = await answer;
    const ms = performance.now() - started;
    const passes = this.run?.passes ?? 0;
    // Asked for by now, if it wasn't at first.
    auto = this.run?.auto ?? auto;
    this.run = null;
    // Cancelled for a newer text's solve: that one's result is the one to show.
    if (a.cancelled && this.queued === d.uri) return this.next();
    const report = a.answer?.report ?? null;
    const status: Solved['status'] = a.cancelled ? 'cancelled' : report?.status === 'solved' ? 'solved' : 'failed';
    const now = this.doc(d.uri);
    // Asked for before the text's check was heard, which then found it unfinished.
    if (status === 'failed' && now?.version === version && this.unfinished(now)) {
      if (!auto) this.showResults('messages');
      return this.next();
    }
    this.lastReport = report;
    this.lastSolve[d.uri] = { version, ms };
    this.solved = {
      uri: d.uri,
      version,
      ms,
      status,
      message: a.message || (report?.error?.message ?? ''),
      method: report?.solver?.method ?? '',
      passes,
      tables: a.answer?.tables ?? [],
      csv: a.answer?.csv ?? null,
      blocks,
      ways: (report?.blocks ?? []).map((b) => ({ by: b.solved_by, steps: b.iterations })),
      balance: report?.balance ? Math.abs(report.balance.energy) : null,
      units: report?.units ?? [],
    };
    if (now) {
      now.solve = report
        ? {
            status: report.status === 'solved' ? 'solved' : 'failed',
            stale: now.version !== version,
            units: report.units.map((u) => ({ name: u.name, warnings: u.warnings })),
            streams: report.streams.map((s) => s.name),
            error: report.error,
          }
        : null;
      now.result =
        report && status !== 'cancelled'
          ? {
              state: status === 'solved' && report.units.some((u) => u.warnings.length) ? 'warning' : status,
              phases: Object.fromEntries(report.streams.map((s) => [s.name, phaseOf(s)])),
            }
          : null;
      this.keepResult(now);
    }
    if (status !== 'solved' && !auto) this.results = 'messages';
    this.next();
  }

  /** Whether a flowsheet has something still to do before it can solve. */
  unfinished(d: Doc | undefined = this.current): boolean {
    return !!d && d.diagnostics.some(isUnfinished);
  }

  /** The solve Auto-solve queued, once the run before it has ended. */
  private next(): void {
    const uri = this.queued;
    this.queued = null;
    const d = uri === null ? undefined : this.doc(uri);
    if (d) void this.solve(d, true);
    else this.solveExample();
  }

  /**
   * An edit's diagnostics heard: with Auto-solve on and the text loading, it
   * solves again (lib/runs.ts's rule), a solve of older text cancelled first.
   * A little later, so a burst of keystrokes solves once.
   */
  private autoSolve(d: Doc): void {
    const last = this.lastSolve[d.uri];
    const due = autoSolveDue({
      on: this.settings.autoSolve,
      errors: d.diagnostics.filter((x) => x.severity === 1 || isUnfinished(x)).length,
      current: this.doc(d.uri) === d,
      changed: last ? last.version !== d.version : d.version > 1,
      lastMs: last?.ms ?? null,
      otherRun: !!this.run && this.run.kind !== 'solve',
    });
    if (!due) return;
    clearTimeout(this.autoTimers[d.uri]);
    const { uri, version } = d;
    this.autoTimers[uri] = setTimeout(() => {
      // By the name it had: it may have been saved under another since.
      this.autoTimers = without(this.autoTimers, uri);
      // Changed or closed since, or solved: F5 was pressed.
      if (d.version !== version || this.doc(d.uri) !== d || this.lastSolve[d.uri]?.version === version) return;
      if (!this.run) void this.solve(d, true);
      else if (this.run.kind === 'solve') {
        // Another flowsheet's is waited for; one of this one's older text is stopped.
        const mine = this.run.uri === d.uri;
        if (mine && this.run.version === version) return;
        this.queued = d.uri;
        if (mine) this.run.cancel();
      }
    }, autoSolveDelay);
  }

  /** A run under way, or one Auto-solve has yet to start. */
  get busy(): boolean {
    return !!this.run || this.queued !== null || Object.keys(this.autoTimers).length > 0;
  }

  /** Runs a file's study, optimisation or fit by name, its result kept as its outcome. */
  async runNamed(kind: Outcome['kind'], uri: string, name: string): Promise<void> {
    const d = this.doc(uri);
    if (!d || !(await this.clear(d, false))) return;
    const started = performance.now();
    const version = d.version;
    const parts = binaryParts(name);
    const params =
      kind === 'fit' || kind === 'reconcile' || kind === 'dynamic'
        ? { textDocument: { uri }, name }
        : kind === 'envelope'
          ? { textDocument: { uri }, stream: name }
          : kind === 'binary'
            ? { textDocument: { uri }, ...parts }
            : { textDocument: { uri }, name, workers: workers() };
    const req = this.service.request<Answer>(`reflux/${kind}`, params, (p) => {
      if (!this.run) return;
      if (p.kind === 'point') {
        this.run.done = typeof p.done === 'number' ? p.done : this.run.done;
        this.run.total = typeof p.total === 'number' ? p.total : this.run.total;
      } else if (p.kind === 'time') {
        this.run.done = typeof p.at === 'number' ? p.at : this.run.done;
        this.run.total = typeof p.lasts === 'number' ? p.lasts : this.run.total;
      } else if (p.kind === 'pass') this.run.passes++;
    });
    this.run = {
      uri,
      version,
      auto: false,
      kind,
      name,
      started,
      passes: 0,
      done: 0,
      total: 0,
      cancel: () => req.cancel(),
    };
    const a = await this.answer(req.result);
    const ms = performance.now() - started;
    this.run = null;
    const report = (a.answer?.report ?? null) as Record<string, unknown> | null;
    const failed = !report || report.status === 'failed';
    this.outcomes = {
      ...this.outcomes,
      [outcomeKey(kind, d.uri, name)]: {
        uri: d.uri,
        kind,
        name,
        version,
        ms,
        status: a.cancelled ? 'cancelled' : failed ? 'failed' : 'done',
        message: a.message || reasonOf(report),
        report,
        tables: a.answer?.tables ?? [],
        csv: a.answer?.csv ?? null,
      },
    };
    this.next();
  }

  /**
   * A plot of a flowsheet as a document: a tab of its own (D13). One shown
   * is one the user chose, so it joins the flowsheet's plots.
   */
  showPlot(uri: string, r: PlotRef, beside = false): void {
    const now = this.plotNames(uri);
    if (r.name && !now.includes(plotName(r))) this.keepPlots(uri, [...now, plotName(r)]);
    this.show({ kind: 'plot', uri, name: plotName(r) }, beside);
  }

  /** The flowsheet the New plot dialog is open for. */
  newPlot = $state.raw<{ uri: string } | null>(null);
  /** Each open flowsheet's plots by name, the ones its user chose; kept with the settings for a file, never written in it. */
  private chosenPlots = $state.raw<Record<string, string[]>>({});
  private plotNames(uri: string): string[] {
    const path = this.doc(uri)?.path;
    return this.chosenPlots[uri] ?? (path ? this.settings.plots[path] : undefined) ?? noPlots;
  }
  private keepPlots(uri: string, names: string[]): void {
    this.chosenPlots = { ...this.chosenPlots, [uri]: names };
    const path = this.doc(uri)?.path;
    if (!path) return;
    this.settings.plots = keptFor(this.settings.recent, { ...this.settings.plots, [path]: names });
    this.save();
  }
  /** The plots a flowsheet's user has chosen, in the order chosen. */
  plots(uri: string): PlotRef[] {
    return this.plotNames(uri).flatMap((n) => plotRef(n) ?? []);
  }
  /** A plot taken off the flowsheet's list, its tab closed. */
  removePlot(uri: string, r: PlotRef): void {
    const name = plotName(r);
    this.keepPlots(
      uri,
      this.plotNames(uri).filter((n) => n !== name),
    );
    this.area = closeEvery(this.area, (t) => t.kind === 'plot' && t.uri === uri && t.name === name);
  }

  /**
   * A plot exported where the user chooses: its SVG as drawn, with its
   * styles written in; a PNG of it at twice its size; or its points as CSV.
   */
  async exportPlot(
    svg: SVGSVGElement | null,
    plot: Plot | null,
    kind: 'svg' | 'png' | 'csv',
    suggested: string,
  ): Promise<void> {
    if (kind === 'csv' ? !plot : !svg) return;
    const path = await this.shell.saveDialog(`${suggested}.${kind}`, kind);
    if (!path) return;
    const theme = this.settings.plotTheme === 'shown' ? this.theme : this.settings.plotTheme;
    try {
      if (kind === 'csv' && plot) await this.shell.writeText(path, plotCsv(plot));
      else if (svg && kind === 'svg') await this.shell.writeText(path, svgText(svg, theme));
      else if (svg) await this.shell.writeBytes(path, await pngBytes(svg, theme));
    } catch (e) {
      this.note('error', `Couldn't write ${path}: ${String(e)}`);
    }
  }

  /** A run's outcome, if it has run. */
  outcome(kind: string, uri: string, name: string): Outcome | undefined {
    return this.outcomes[outcomeKey(kind, uri, name)];
  }

  /** The moment looked at of each run through time, by its place, and those whose steady solution is shown instead. */
  private moments = $state.raw<Record<string, { version: number; ms: number; at: number; steady: boolean }>>({});
  /** The moment of a run looked at: its end, till another is chosen. */
  momentOf(o: Outcome): number {
    const last = Math.max(0, (runTable(o.tables)?.rows.length ?? 1) - 1);
    const m = this.moments[outcomeKey(o.kind, o.uri, o.name)];
    // Another run of it begins again: its moments aren't the last one's.
    return m && m.version === o.version && m.ms === o.ms ? Math.min(m.at, last) : last;
  }
  lookAtMoment(o: Outcome, at: number, steady = false): void {
    const key = outcomeKey(o.kind, o.uri, o.name);
    this.moments = { ...this.moments, [key]: { version: o.version, ms: o.ms, at, steady } };
  }
  /** The run through time in front, with something to look at: the results pane and the stream table follow it. */
  readonly watched = $derived.by((): Watched | null => {
    const t = activeTab(this.area);
    if (t?.kind !== 'dynamic' || !t.uri || t.name === undefined) return null;
    const outcome = this.outcome('dynamic', t.uri, t.name);
    const table = outcome && runTable(outcome.tables);
    if (!outcome || !table) return null;
    const m = this.moments[outcomeKey('dynamic', t.uri, t.name)];
    const at = this.momentOf(outcome);
    const times = timesOf(outcome.report);
    return {
      outcome,
      table,
      at,
      time: times[at] ?? 0,
      said: momentWords(times, at),
      steady: !!m?.steady && m.version === outcome.version && m.ms === outcome.ms,
      stale: outcome.version !== this.doc(t.uri)?.version,
    };
  });

  /** The study, optimisation or fit a tab shows, run. */
  runShown(): void {
    const t = activeTab(this.area);
    if (!t?.uri || t.name === undefined) return;
    if (t.kind === 'fit') void this.runNamed(t.kind, t.uri, t.name);
    else if (isRun(t.kind)) void this.runPlan(t.kind, t.uri, t.name);
  }

  /**
   * A study or an optimisation run once what's typed of it is in the file. One
   * that still needs something isn't: its first field that does is gone to.
   */
  async runPlan(kind: RunPlan, uri: string, name: string): Promise<void> {
    const e = this.plansOf(uri).of(kind, name);
    if (!(await this.written(uri))) return;
    const at = e.wanting;
    if (at !== null) {
      // From its plot, or its row in the tree: its document, then the field.
      this.show({ kind, uri, name: e.name });
      e.goTo(at);
    }
    // Its name is as it was made just now.
    else await this.runNamed(kind, uri, e.name);
  }

  stop(): void {
    this.run?.cancel();
  }

  /** Text to the clipboard: a run's CSV as tab-separated cells, as a spreadsheet pastes them. */
  async copy(text: string): Promise<void> {
    try {
      await navigator.clipboard.writeText(text);
    } catch (e) {
      this.note('error', `Couldn't copy: ${String(e)}`);
    }
  }

  /** A run's CSV saved where the user chooses, beside its flowsheet by default. */
  async exportCsv(csv: string, suggested: string): Promise<void> {
    const path = await this.shell.saveDialog(suggested, 'csv');
    if (!path) return;
    try {
      await this.shell.writeText(path, csv);
    } catch (e) {
      this.note('error', `Couldn't write ${path}: ${String(e)}`);
    }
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
      run: () => this.showView('text'),
      enabled: () => !!this.current,
      checked: () => activeTab(this.area)?.kind === 'text' && !this.diagram,
    },
    {
      id: 'view.diagram',
      title: 'Diagram',
      menu: 'View',
      group: 0,
      run: () => this.showView('diagram'),
      enabled: () => !!this.current,
      checked: () => !!this.diagram,
    },
    {
      id: 'view.switch',
      title: 'Switch between the text and the diagram',
      menu: 'View',
      group: 0,
      key: 'Ctrl+E',
      run: () => this.showView(this.diagram ? 'text' : 'diagram'),
      enabled: () => !!this.current,
    },
    {
      id: 'view.grid',
      title: 'Grid',
      menu: 'View',
      group: 4,
      key: "Ctrl+'",
      run: () => {
        this.settings.grid = !this.settings.grid;
        this.save();
      },
      checked: () => this.settings.grid,
    },
    {
      id: 'view.snap',
      title: 'Snap to guides',
      menu: 'View',
      group: 4,
      key: "Ctrl+Shift+'",
      run: () => {
        this.settings.snap = !this.settings.snap;
        this.save();
      },
      checked: () => this.settings.snap,
    },
    {
      id: 'view.zoomIn',
      title: 'Zoom in on the diagram',
      menu: 'View',
      group: 4,
      run: () => this.diagram?.zoom(1.25),
      enabled: () => !!this.diagram,
    },
    {
      id: 'view.zoomOut',
      title: 'Zoom out on the diagram',
      menu: 'View',
      group: 4,
      run: () => this.diagram?.zoom(0.8),
      enabled: () => !!this.diagram,
    },
    {
      id: 'view.fit',
      title: 'Fit the diagram',
      menu: 'View',
      group: 4,
      key: 'Home',
      run: () => this.diagram?.fit(),
      enabled: () => !!this.diagram,
    },
    // The whole interface, as every program with a page in it does (the
    // owner's notes of 2026-12-23): the diagram has its wheel and buttons.
    {
      id: 'view.larger',
      title: 'Zoom in',
      menu: 'View',
      group: 5,
      key: 'Ctrl+Plus',
      run: () => this.setZoom(zoomStep(this.settings.zoom, 1)),
      enabled: () => zoomStep(this.settings.zoom, 1) !== this.settings.zoom,
    },
    {
      id: 'view.smaller',
      title: 'Zoom out',
      menu: 'View',
      group: 5,
      key: 'Ctrl+Minus',
      run: () => this.setZoom(zoomStep(this.settings.zoom, -1)),
      enabled: () => zoomStep(this.settings.zoom, -1) !== this.settings.zoom,
    },
    {
      id: 'view.actual',
      title: 'Reset zoom',
      menu: 'View',
      group: 5,
      key: 'Ctrl+0',
      run: () => this.setZoom(1),
      enabled: () => this.settings.zoom !== 1,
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
      run: () => this.showResults('messages'),
    },
    { id: 'view.streams', title: 'Streams', menu: 'View', group: 2, run: () => this.showResults('streams') },
    {
      id: 'view.convergence',
      title: 'Convergence',
      menu: 'View',
      group: 2,
      run: () => this.showResults('convergence'),
    },
    {
      id: 'view.toggleResults',
      title: 'Toggle bottom pane',
      menu: 'View',
      group: 2,
      key: 'Ctrl+J',
      run: () => this.toggleResults(),
    },
    this.diagramCommand('flowsheet.align.left', 'Align left', 1, 'Alt+Shift+Left', (d) => d.align('left' as Align), 2),
    this.diagramCommand(
      'flowsheet.align.centre',
      'Align centres',
      1,
      'Alt+Shift+C',
      (d) => d.align('centre' as Align),
      2,
    ),
    this.diagramCommand(
      'flowsheet.align.right',
      'Align right',
      1,
      'Alt+Shift+Right',
      (d) => d.align('right' as Align),
      2,
    ),
    this.diagramCommand('flowsheet.align.top', 'Align top', 1, 'Alt+Shift+Up', (d) => d.align('top' as Align), 2),
    this.diagramCommand(
      'flowsheet.align.middle',
      'Align middles',
      1,
      'Alt+Shift+M',
      (d) => d.align('middle' as Align),
      2,
    ),
    this.diagramCommand(
      'flowsheet.align.bottom',
      'Align bottom',
      1,
      'Alt+Shift+Down',
      (d) => d.align('bottom' as Align),
      2,
    ),
    this.diagramCommand(
      'flowsheet.distribute.across',
      'Distribute across',
      1,
      'Alt+Shift+H',
      (d) => d.distribute('across'),
      3,
    ),
    this.diagramCommand(
      'flowsheet.distribute.down',
      'Distribute down',
      1,
      'Alt+Shift+V',
      (d) => d.distribute('down'),
      3,
    ),
    this.diagramCommand(
      'flowsheet.flip.horizontal',
      'Flip horizontally',
      2,
      'Ctrl+Shift+H',
      (d) => d.flip('horizontal'),
      1,
    ),
    this.diagramCommand('flowsheet.flip.vertical', 'Flip vertically', 2, 'Ctrl+Shift+V', (d) => d.flip('vertical'), 1),
    this.diagramCommand('flowsheet.layout', 'Lay out automatically', 1, 'Ctrl+Shift+L', (d) => d.layOut()),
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
      id: 'basis.solver',
      title: 'Solver',
      menu: 'Basis',
      group: 0,
      run: () => this.chooseRow('basis.solver'),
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
      enabled: () => !!this.current && !this.running,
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
    {
      id: 'run.named',
      title: 'Run the analysis shown',
      menu: 'Run',
      group: 0,
      key: 'Ctrl+F5',
      run: () => this.runShown(),
      enabled: () => {
        const t = activeTab(this.area);
        return !this.running && isRun(t?.kind);
      },
    },
    ...(Object.keys(planWords) as PlanKind[]).map((kind): Command => ({
      id: `run.new.${kind}`,
      title: `New ${planWords[kind].one.toLowerCase()}…`,
      menu: 'Run',
      group: 1,
      run: () => this.newPlan(kind),
      enabled: () => !!this.current,
    })),
    { id: 'run.restart', title: 'Restart the service', menu: 'Run', group: 2, run: () => this.service.restart() },
    {
      id: 'tools.water',
      title: 'Steam table',
      menu: 'Tools',
      group: 0,
      run: () => this.show({ kind: 'water', uri: null }),
    },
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
      id: 'help.examples',
      title: 'Examples',
      menu: 'Help',
      group: 0,
      run: () => this.show({ kind: 'examples', uri: null }),
    },
    {
      id: 'help.symbols',
      title: 'Unit symbols',
      menu: 'Help',
      group: 0,
      run: () => this.show({ kind: 'symbols', uri: null }),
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
    const c = this.commands.find((x) => x.key === s && (!x.enabled || x.enabled()));
    if (!c) {
      // F5 while a solve asked for runs, Ctrl+R at any time: never the web view's reload.
      if (webViewTakes(s)) e.preventDefault();
      return false;
    }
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
    if (!d) return;
    if (!this.host) {
      // The editor and its history are still loading.
      const text = redo ? undefined : d.before.pop();
      if (text !== undefined) this.edited(d.uri, text);
      return;
    }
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

  // --- the diagram -----------------------------------------------------------

  // Made on first asking, inside a $derived: so a plain Map, never state
  // (a state's write there throws), and nothing reads it reactively.
  // eslint-disable-next-line svelte/prefer-svelte-reactivity -- a cache, not state
  private diagramStates = new Map<string, DiagramState>();

  /** A document's diagram: its flowsheet, layout, selection and view, one for all its tabs. */
  diagramOf(uri: string): DiagramState {
    let d = this.diagramStates.get(uri);
    if (!d) {
      d = kept(() => new DiagramState(this, uri));
      this.diagramStates.set(uri, d);
    }
    return d;
  }

  // --- specifications, studies and optimisations (M15) -----------------------

  // eslint-disable-next-line svelte/prefer-svelte-reactivity -- a cache, as the diagrams' is
  private planStates = new Map<string, Plans>();

  /** A document's specifications, studies and optimisations: the file's, and what's being typed of them. */
  plansOf(uri: string): Plans {
    let p = this.planStates.get(uri);
    if (!p) {
      p = kept(() => new Plans(this, uri));
      this.planStates.set(uri, p);
    }
    return p;
  }

  /** One begun in the current flowsheet, varying an input if it was begun from it, its form open at its first field. */
  newPlan(kind: PlanKind, of?: Input): void {
    const d = this.current;
    if (d) this.openPlan(d.uri, kind, this.plansOf(d.uri).begin(kind, of).name, true);
  }

  /** A specification's form on the diagram, a study's or an optimisation's document. */
  openPlan(uri: string, kind: PlanKind, name: string, focus: boolean): void {
    if (!runs(kind)) {
      this.showView('diagram');
      this.diagramOf(uri).openPlan(kind, name, focus);
    } else {
      this.show({ kind, uri, name });
      if (focus) this.plansOf(uri).of(kind, name).goTo('');
    }
    this.selected = { uri, id: `${kind}.${name}` };
  }

  /** One taken out: its form or its tab goes, and its last run. */
  planGone(uri: string, kind: PlanKind, name: string): void {
    if (!runs(kind)) this.diagramOf(uri).closePlan(kind, name);
    else {
      this.area = closeEvery(this.area, (t) => t.kind === kind && t.uri === uri && t.name === name);
      this.outcomes = without(this.outcomes, outcomeKey(kind, uri, name));
      if (kind === 'study') this.plotsOf(uri, name, null);
      this.title();
    }
    if (this.selected?.uri === uri && this.selected.id === `${kind}.${name}`) this.selected = null;
  }

  /** One renamed: its form or its tab follows it, and its last run. */
  planRenamed(uri: string, kind: PlanKind, from: string, to: string): void {
    if (!runs(kind)) this.diagramOf(uri).planRenamed(kind, from, to);
    else {
      this.area = renameRun(this.area, { kind, uri, name: from }, to);
      const last = this.outcomes[outcomeKey(kind, uri, from)];
      if (last)
        this.outcomes = {
          ...without(this.outcomes, outcomeKey(kind, uri, from)),
          [outcomeKey(kind, uri, to)]: { ...last, name: to },
        };
      if (kind === 'study') this.plotsOf(uri, from, to);
      this.title();
    }
    if (this.selected?.uri === uri && this.selected.id === `${kind}.${from}`)
      this.selected = { uri, id: `${kind}.${to}` };
  }

  /** A study's plot gone with it (`to` null), or following its new name. */
  private plotsOf(uri: string, name: string, to: string | null): void {
    const own = plotName({ kind: 'study', name });
    const next = to === null ? null : plotName({ kind: 'study', name: to });
    this.area =
      next === null
        ? closeEvery(this.area, (t) => t.kind === 'plot' && t.uri === uri && t.name === own)
        : renameRun(this.area, { kind: 'plot', uri, name: own }, next);
    const now = this.plotNames(uri);
    if (now.includes(own))
      this.keepPlots(
        uri,
        now.flatMap((n) => (n !== own ? [n] : next === null ? [] : [next])),
      );
  }

  /** The diagram in front: the focused group's flowsheet tab showing it. */
  get diagram(): DiagramState | null {
    const t = activeTab(this.area);
    return t?.kind === 'text' && t.uri && t.view === 'diagram' ? this.diagramOf(t.uri) : null;
  }

  /**
   * The current flowsheet shown as its text or its diagram (note 5): one
   * tab, two views; the selection kept, so the text shows its place.
   */
  showView(view: 'text' | 'diagram'): void {
    const d = this.current;
    if (!d) return;
    this.show({ kind: 'text', uri: d.uri });
    this.area = viewed(this.area, view);
    if (view === 'text' && this.selected?.uri === d.uri) {
      const node = flatten(this.tree(d)).find((n) => n.id === this.selected?.id);
      const t = node?.target;
      if (t && 'line' in t && t.line !== null) this.revealAt(d.uri, t.line, 0);
    }
  }

  /**
   * The diagram's selection, one with the tree's: a block chosen there is the
   * tree's row, a product its stream's; nothing chosen there clears a row the
   * diagram draws, and leaves any other (Units, a study) alone.
   */
  diagramSelected(uri: string, ids: ReadonlySet<string>): void {
    const now = this.selected?.uri === uri ? this.selected.id : null;
    const [only] = ids;
    if (!only) {
      if (now && blockOfRow(this.diagramOf(uri).drawing.nodes, now)) this.selected = null;
      return;
    }
    if (ids.size !== 1) return;
    const rows = rowsOf(only);
    const [id] = rows;
    if (id && !(now && rows.includes(now))) this.selected = { uri, id };
  }

  private diagramCommand(
    id: string,
    title: string,
    group: number,
    key: string | undefined,
    run: (d: DiagramState) => void | Promise<void>,
    least = 0,
  ): Command {
    return {
      id,
      title,
      menu: 'Flowsheet',
      group,
      ...(key ? { key } : {}),
      run: () => {
        const d = this.diagram;
        if (d) return run(d);
      },
      enabled: () => {
        const d = this.diagram;
        return !!d && d.selection.size >= least;
      },
    };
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
        controller: 'controller',
        reconcile: 'reconciliation',
        dynamic: 'run',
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

/**
 * `f` once the window has drawn its content (its first contentful paint),
 * or after a second where that isn't reported (a window hidden as it
 * opens). What the window doesn't need to show its start waits for it: run
 * as it arrived, the editor's 3.7 MB held the first contentful paint back
 * by 150 to 250 ms (step 17).
 */
export function whenDrawn(f: () => void): void {
  let started = false;
  const go = () => {
    if (started) return;
    started = true;
    f();
  };
  if (performance.getEntriesByName('first-contentful-paint').length) return go();
  new PerformanceObserver((list, o) => {
    if (!list.getEntriesByName('first-contentful-paint').length) return;
    o.disconnect();
    go();
  }).observe({ type: 'paint', buffered: true });
  setTimeout(go, 1000);
}

/** The layout warmed once the window has drawn, in idle time, so a flowsheet's first open doesn't load elkjs (step 17). */
function warmWhenDrawn(): void {
  whenDrawn(() => {
    const idle = window.requestIdleCallback ?? ((f: () => void) => setTimeout(f, 100));
    // Its end marked for e2e/speed.test.ts, which opens a file once it's done.
    idle(
      () =>
        void warmLayout()
          .then(() => performance.mark('reflux layout warm'))
          .catch(() => {}),
    );
  });
}
