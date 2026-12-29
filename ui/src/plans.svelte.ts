// A document's specifications, studies and optimisations at work (M15 steps 5
// to 7): what the file has of each, what's still being typed, and what the
// service says of them. The text is the model (M14's D5), but one of these is
// only ever whole in the file (D10): a change waits here, as a draft, until
// nothing it needs is missing and the file takes it, and is then one edit.
// Held by the App, one per document, so a form closed half-filled is as it
// was when it's opened again.
import type { App } from './app.svelte';
import { unwrapped } from './diagram.svelte';
import { componentNames, tableAt, type Operation, type Table } from './lib/basis';
import {
  clash,
  draftOps,
  freshPlan,
  inputAt,
  inputGroups,
  needs,
  newDraft,
  planWords,
  readDraft,
  refusedAt,
  type Refusal,
  type DraftOf,
  type Input,
  type Inputs,
  type PlanKind,
} from './lib/planform';
import { notReady, startLacks, type Flows } from './lib/flows';
import type { Scope, Variable } from './lib/naming';
import { sentence } from './lib/diagram';
import { pointer } from './lib/pointer';
import { tables, type Waiting } from './lib/tree';
import { setNamed, type Units } from './lib/units';

/** How a document's last solve stands: what every present value is worth. */
export type SolveState = 'none' | 'solved' | 'stale' | 'failed';

/** A value as the session shows it, or none. */
export interface Shown {
  value: number | null;
  unit: string;
}

/** What an expression is (`reflux/expression`), or why it doesn't read. */
export type Reading =
  | {
      reads: true;
      text: string;
      /** One name alone, which its words say; anything more is typeset. */
      variable: boolean;
      words: string;
      latex: string;
      quantity: string;
      units: string[];
      names: { streams: string[]; units: string[] };
      shown: Shown;
      why: string;
      solve: SolveState;
    }
  | { reads: false; why: string; column: number; suggestions: string[] };

/** What a whole equation is: whether the last solve meets it. */
export type EquationReading =
  | { reads: true; met: boolean | null; latex: string; solve: SolveState }
  | { reads: false; why: string; column: number; suggestions: string[] };

/** One specification, study, optimisation, …: the file's, or one on its way there. */
export class PlanEdit<K extends PlanKind = PlanKind> {
  readonly plans: Plans;
  readonly kind: K;
  /** Its name in the file; a new one's, as it was begun. */
  name = $state('');
  /** Not in the file yet. */
  isNew = $state(false);
  /** What's typed and not in the file: null shows the file's own. */
  draft = $state.raw<DraftOf<K> | null>(null);
  /** The last change refused: its field ('' for none of them), and why. */
  refused = $state.raw<{ at: string; why: string } | null>(null);
  /** The field to go to, asked for by Run: counted, so asked twice it goes twice. */
  wanted = $state.raw<{ at: string; seq: number } | null>(null);
  /** The file's table as the draft was begun: changed otherwise since, the draft goes. */
  private base = '';
  private sending = 0;

  constructor(plans: Plans, kind: K, name: string, isNew: boolean) {
    this.plans = plans;
    this.kind = kind;
    this.name = name;
    this.isNew = isNew;
  }

  /** Its table in the file. */
  get table(): Table | null {
    return this.isNew ? null : tableAt(this.plans.values ?? undefined, this.kind, this.name);
  }

  /** As the form shows it; null where the file has none and it isn't new. */
  get shown(): DraftOf<K> | null {
    if (this.draft) return this.draft;
    const t = this.table;
    return t ? (readDraft(this.kind, this.name, t) as DraftOf<K>) : null;
  }

  /** The fields still needed before what's shown can be the file's. */
  get needs(): string[] {
    const d = this.shown;
    return d ? needs(d) : [];
  }

  /** Whether there's something here the file hasn't. */
  get waiting(): boolean {
    return this.isNew || this.draft !== null;
  }

  /** The field a run can't start for: the first still needed, or the one refused. */
  get wanting(): string | null {
    return this.needs[0] ?? (this.draft ? (this.refused?.at ?? null) : null);
  }

  goTo(at: string): void {
    this.wanted = { at, seq: (this.wanted?.seq ?? 0) + 1 };
  }

  /** What's said of the draft, once no button is down: said sooner, it could move one being pressed. */
  private async say(of: DraftOf<K>, refused: { at: string; why: string } | null): Promise<void> {
    await pointer.released();
    // Typed on since: what was refused may be put right already.
    if (this.draft === of) this.refused = refused;
  }

  /** A field changed: in the file at once if nothing it needs is missing, else kept here till then. */
  change(to: (d: DraftOf<K>) => DraftOf<K>): Promise<boolean> {
    const now = this.shown;
    if (!now) return Promise.resolve(false);
    if (!this.draft) this.base = JSON.stringify(this.table);
    const d = to(now);
    this.draft = d;
    this.plans.stir();
    const bad = clash(d);
    if (bad || needs(d).length) return this.say(d, bad).then(() => false);
    return this.plans.queue(() => this.send());
  }

  /** What's typed and not in the file let go of: the file's own is shown again. */
  putBack(): void {
    if (this.isNew) return;
    this.draft = null;
    this.refused = null;
  }

  /** The draft made the file's, as it stands when its turn comes. */
  private async send(): Promise<boolean> {
    const d = this.draft;
    if (!d || clash(d) || needs(d).length) return false;
    const ops = draftOps(this.name, this.table, d);
    if (!ops.length) {
      await this.say(d, null);
      if (this.draft === d) this.draft = null;
      return true;
    }
    this.sending++;
    try {
      const no = await this.plans.edit(ops);
      if (no) {
        const { at, why } = refusedAt(d, this.name, no);
        await this.say(d, { at, why: sentence(why) });
        return false;
      }
      await this.say(d, null);
      this.isNew = false;
      this.plans.renamed(this as unknown as PlanEdit, d.name.trim());
      await this.plans.settled();
      if (this.draft === d) this.draft = null;
      else this.base = JSON.stringify(this.table);
      return true;
    } finally {
      this.sending--;
    }
  }

  /** The file read again: a draft begun on a table that has changed otherwise since (undone, typed over) goes. */
  reread(): void {
    if (this.isNew || !this.draft || this.sending) return;
    if (JSON.stringify(this.table) !== this.base) {
      this.draft = null;
      this.refused = null;
    }
  }

  /** Taken out of the file, or, never in it, let go of. */
  async remove(): Promise<boolean> {
    if (this.isNew) {
      this.plans.drop(this.kind, this.name);
      return true;
    }
    return this.plans.queue(async () => {
      const no = await this.plans.edit([{ op: 'remove', key: [this.kind, this.name] }]);
      if (no) {
        this.refused = { at: '', why: sentence(no.key ? `${no.key}: ${no.why}` : no.why) };
        return false;
      }
      this.plans.drop(this.kind, this.name);
      return true;
    });
  }
}

export class Plans {
  readonly app: App;
  /** Its document's: another once it's saved under another name. */
  uri = $state('');
  /** The file's values, and the document's version they were read from. */
  values = $state.raw<Table | null>(null);
  private valuesAt = $state(-1);
  /** What may vary, and why there's nothing to say of it. */
  inputs = $state.raw<Inputs[]>([]);
  inputsWhy = $state('');
  /**
   * The ones opened, and the new ones, by kind and name. A plain map: one is
   * made on first asking, inside a template, where no state may be written;
   * `stirred` counts what `waiting` must hear of.
   */
  // eslint-disable-next-line svelte/prefer-svelte-reactivity -- a cache, not state
  private edits = new Map<string, PlanEdit>();
  private stirred = $state(0);
  /** The state the values and inputs were last asked in, and the answer on its way. */
  private asked = '';
  private asking: Promise<void> = Promise.resolve();
  /** What the service last said of each expression. */
  private readings = $state.raw<Record<string, Reading | EquationReading>>({});
  private chain: Promise<unknown> = Promise.resolve();

  constructor(app: App, uri: string) {
    this.app = app;
    this.uri = uri;
  }

  get units(): Units {
    return setNamed(this.app.settings.units, this.app.settings.unitSets).units;
  }
  get components(): string[] {
    return componentNames(this.values);
  }

  /** What an answer of the service's is of: the text, the last solve and the units it's shown in. */
  readonly state = $derived.by(() => {
    const s = this.app.solved;
    const solve = s?.uri === this.uri ? `${s.version}/${s.ms}` : '';
    return `${this.app.doc(this.uri)?.version ?? -1} ${solve} ${this.app.settings.units} ${this.app.serviceState}`;
  });

  /** The names the file and the ones on their way there have. */
  private names(kind: PlanKind): string[] {
    const d = this.app.doc(this.uri);
    return [
      ...Object.keys(tableAt(this.values ?? undefined, kind) ?? {}),
      ...tables(d?.outlineText ?? '', d?.outline ?? []).flatMap((t) => (t.top === kind ? [t.name] : [])),
      ...[...this.edits.values()].flatMap((e) => (e.kind === kind ? [e.name, e.draft?.name.trim() ?? ''] : [])),
    ];
  }

  /** One of the file's or a new one, at work: the same however it's renamed. */
  of<K extends PlanKind>(kind: K, name: string): PlanEdit<K> {
    const key = `${kind} ${name}`;
    let e = this.edits.get(key);
    if (!e) {
      e = new PlanEdit(this, kind, name, false) as unknown as PlanEdit;
      this.edits.set(key, e);
    }
    return e as unknown as PlanEdit<K>;
  }

  /** One already asked for, or null: for a reader that must make none. */
  find<K extends PlanKind>(kind: K, name: string): PlanEdit<K> | null {
    return (this.edits.get(`${kind} ${name}`) as unknown as PlanEdit<K> | undefined) ?? null;
  }

  /** One begun, varying an input if it was begun from it: a draft until it's whole. */
  begin<K extends PlanKind>(kind: K, of?: Input): PlanEdit<K> {
    const name = freshPlan(kind, this.names(kind));
    const e = new PlanEdit(this, kind, name, true);
    e.draft = newDraft(kind, name, of);
    this.edits.set(`${kind} ${name}`, e as unknown as PlanEdit);
    this.stir();
    return e;
  }

  stir(): void {
    this.stirred++;
  }

  drop(kind: PlanKind, name: string): void {
    this.edits.delete(`${kind} ${name}`);
    this.stir();
    this.app.planGone(this.uri, kind, name);
  }
  renamed(e: PlanEdit, to: string): void {
    const from = e.name;
    if (from === to) return;
    this.edits.delete(`${e.kind} ${from}`);
    this.edits.set(`${e.kind} ${to}`, e);
    e.name = to;
    this.app.planRenamed(this.uri, e.kind, from, to);
  }

  private lastWaiting: Waiting[] = [];
  /** The ones with something the file hasn't, for the tree; the same array while nothing of them changes. */
  readonly waiting = $derived.by((): Waiting[] => {
    void this.stirred;
    const now = [...this.edits.values()].flatMap((e) =>
      e.waiting ? [{ kind: e.kind, name: e.name, isNew: e.isNew, title: e.draft?.name.trim() || e.name }] : [],
    );
    if (JSON.stringify(now) !== JSON.stringify(this.lastWaiting)) this.lastWaiting = now;
    return this.lastWaiting;
  });

  /** An input by its key, as the file has it. */
  input(key: string): Input | null {
    return inputAt(this.inputs, key)?.input ?? null;
  }

  /** The values and the inputs read again, unless they're of the state as it is. */
  read(): Promise<void> {
    const at = this.state;
    if (at !== this.asked) {
      this.asked = at;
      this.asking = this.readNow().then((ok) => {
        // Asked again when it's next wanted.
        if (!ok && this.asked === at) this.asked = '';
      });
    }
    return this.asking;
  }
  private async readNow(): Promise<boolean> {
    const version = this.app.doc(this.uri)?.version;
    if (this.app.serviceState !== 'ready' || version === undefined) return false;
    const textDocument = { uri: this.uri };
    try {
      const [v, i] = await Promise.all([
        this.app.service.request<{ values: Table | null }>('reflux/values', { textDocument }).result,
        this.app.service.request<Parameters<typeof inputGroups>[0] & { why?: string }>('reflux/inputs', {
          textDocument,
        }).result,
      ]);
      if (version < this.valuesAt) return true;
      if (v.values) this.values = v.values;
      this.inputs = inputGroups(i);
      this.inputsWhy = i.why ?? '';
      this.valuesAt = version;
      for (const e of this.edits.values()) e.reread();
      return true;
    } catch {
      // A stopped service is said elsewhere: read again once it's back.
      return false;
    }
  }

  /** Whether the values are of the text as it is. */
  get fresh(): boolean {
    return this.valuesAt === this.app.doc(this.uri)?.version;
  }

  /** Until they are, for ten seconds at most: read here, since a form that asks for them may have closed. */
  async settled(): Promise<boolean> {
    const end = performance.now() + 10_000;
    while (!this.fresh && performance.now() < end) {
      if (!this.app.doc(this.uri)) return false;
      await this.read();
      if (!this.fresh) await new Promise((r) => setTimeout(r, 15));
    }
    return this.fresh;
  }

  /** Changes made one after another, each on the text the one before left. */
  queue(one: () => Promise<boolean>): Promise<boolean> {
    const turn = async () => (await this.settled()) && (await one());
    const done = this.chain.then(turn, turn);
    this.chain = done;
    this.app.onItsWay(this.uri, done);
    return done;
  }

  /** An edit of the file: null once made, else why not. */
  async edit(ops: Operation[]): Promise<Refusal | null> {
    const r = await this.app.editText(this.uri, ops);
    return r.ok ? null : { why: unwrapped(r.why), key: r.key ?? '' };
  }

  // --- expressions ---

  private key = (text: string, equation: boolean) => `${equation ? '=' : ' '}${text}`;

  /** One of the document's present inputs of a unit or feed alone, sooner than all of them; none before it loads. */
  async inputsOf(name: string): Promise<Input[]> {
    if (this.app.serviceState !== 'ready') return [];
    try {
      const r = await this.app.service.request<{ feeds: Inputs[] | null; units: Inputs[] | null }>('reflux/inputs', {
        textDocument: { uri: this.uri },
        of: name,
      }).result;
      return inputGroups(r).flatMap((g) => g.inputs);
    } catch {
      return [];
    }
  }

  /** What was last said of an expression, though the text has moved on since; null before anything was. */
  reading(text: string): Reading | null {
    return (this.readings[this.key(text, false)] as Reading | undefined) ?? null;
  }
  equation(text: string): EquationReading | null {
    return (this.readings[this.key(text, true)] as EquationReading | undefined) ?? null;
  }

  /** What sets each flow in a run through time, as was last said; null before anything was. */
  flows = $state.raw<Flows | null>(null);
  async readFlows(): Promise<void> {
    try {
      this.flows = await this.once('its flows', async () => {
        if (this.app.serviceState !== 'ready') throw new Error('The service is stopped.');
        const answer = await this.app.service.request<Flows>('reflux/flows', { textDocument: { uri: this.uri } })
          .result;
        await pointer.released();
        return answer;
      });
    } catch {
      // Read again once the service is back.
    }
  }

  /** What a run from each vessel's own start still needs given. */
  readonly startLacks = $derived.by(() => startLacks(this.flows, this.values, this.inputs));
  /** Why each run through time the file has can't be made yet, by its name; '' for one that can. */
  readonly unready = $derived.by((): Readonly<Record<string, string>> => {
    const runs = tableAt(this.values ?? undefined, 'dynamic') ?? {};
    const why = (name: string) => notReady(this.flows, tableAt(runs, name)?.from === 'start' ? this.startLacks : []);
    return Object.fromEntries(Object.keys(runs).map((name) => [name, why(name)]));
  });

  /** The service asked of an expression, once for each state of the file. */
  async ask(text: string, equation = false): Promise<Reading | EquationReading | null> {
    const key = this.key(text, equation);
    try {
      return await this.once(key, async () => {
        if (this.app.serviceState !== 'ready') throw new Error('The service is stopped.');
        const answer = await this.app.service.request<Reading | EquationReading>('reflux/expression', {
          textDocument: { uri: this.uri },
          text,
          ...(equation ? { equation: true } : {}),
        }).result;
        await pointer.released();
        this.readings = { ...this.readings, [key]: answer };
        return answer;
      });
    } catch {
      return null;
    }
  }

  /** What an expression may name: the streams and the units, asked again once the state has moved on. */
  scopes(): Promise<Scope[]> {
    return this.named('', (r: { scopes: Scope[] }) => r.scopes);
  }
  /** A stream's or unit's own variables, its plain ones first, then each family's. */
  variables(of: string): Promise<{ plain: Variable[]; families: { name: string; members: Variable[] }[] }> {
    return this.named(of, (r: { variables: Variable[]; families: { name: string; members: Variable[] }[] }) => ({
      plain: r.variables,
      families: r.families,
    }));
  }
  private named<A, T>(of: string, take: (a: A) => T): Promise<T> {
    return this.once(`of ${of}`, () =>
      this.app.service
        .request<A>('reflux/variables', { textDocument: { uri: this.uri }, ...(of ? { of } : {}) })
        .result.then(take),
    );
  }

  /**
   * Each question asked, by its name, with the state it was asked in and its
   * answer, come or on its way. Every line of a form asks again as any answer
   * comes: were those on their way asked for anew, a slow service would be
   * asked thousands of times.
   */
  // eslint-disable-next-line svelte/prefer-svelte-reactivity -- nothing shown is read from it
  private readonly answers = new Map<string, { at: string; answer: Promise<unknown> }>();
  private once<T>(name: string, ask: () => Promise<T>): Promise<T> {
    const at = this.state;
    const had = this.answers.get(name);
    if (had?.at === at) return had.answer as Promise<T>;
    const answer = ask();
    this.answers.set(name, { at, answer });
    // A stopped service: asked again when it's next wanted.
    answer.catch(() => {
      if (this.answers.get(name)?.answer === answer) this.answers.delete(name);
    });
    return answer;
  }
}

/** A plan's tab and form name: `spec1, a specification`. */
export const planTitle = (kind: PlanKind, name: string): string => `${name}, ${planWords[kind].lower}`;
