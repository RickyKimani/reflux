<script lang="ts">
  // A feed's form (after M14 step 18 and the owner's review of 2026-12-23):
  // where a new one was dropped, or beside one of the file when it's
  // clicked. Its name, state, flow and composition by any of the ways the
  // file takes them, each number typed by the user in a unit of the
  // session's choices, the set's own first. Add feed writes [feed.NAME],
  // Apply what has changed of it, as one edit, undone as one; a refusal
  // stays here with why. Its cross keeps what's typed, as a unit's does (the
  // owner, 2026-12-25): what can't be kept stays here to be put right. Cancel
  // drops it, and so does Esc, which says so before a second one closes it.
  import { tick, untrack } from 'svelte';
  import type { App } from '../app.svelte';
  import { componentNames, tableAt, type Table } from '../lib/basis';
  import type { LoadedSheet } from '../lib/diagram';
  import {
    blankFeed,
    byFlows,
    feedEntry,
    feedProblems,
    feedTyped,
    fractionSum,
    hasProblems,
    keysOfState,
    states,
    type FeedBasis,
    type FeedEntry,
    type FeedProblems,
  } from '../lib/feed';
  import Icon from './Icon.svelte';
  import { displayUnit } from '../lib/format';
  import { isFieldsKey } from '../lib/keys';
  import { setNamed, type Quantity } from '../lib/units';

  let {
    app,
    uri,
    sheet,
    name,
    has = false,
    focus = true,
    x,
    y,
    room,
    joins,
    w = $bindable(0),
    h = $bindable(0),
    onmove,
    onsubmit,
    oncancel,
  }: {
    app: App;
    uri: string;
    sheet: LoadedSheet;
    name: string;
    /** A feed the file has, its values shown to be changed. */
    has?: boolean;
    /** Whether its first field takes the keys: not after a click on the diagram. */
    focus?: boolean;
    /** Where it opens in the view, px. */
    x: number;
    y: number;
    /** The view's height, px: a form taller than it scrolls inside. */
    room: number;
    /** The inlet it will be joined to, in words, if it was dropped on one. */
    joins: string | null;
    /** Its size as drawn, px, for the diagram to place it. */
    w?: number;
    h?: number;
    /** Dragged by its head, by this much. */
    onmove: (dx: number, dy: number) => void;
    onsubmit: (e: FeedEntry, names: string[], was: Table | null) => Promise<string | null>;
    oncancel: () => void;
  } = $props();

  const set = $derived(setNamed(app.settings.units, app.settings.unitSets).units);
  /** A quantity's units, the set's first, each once as shown. */
  function choices(q: Quantity, now = ''): string[] {
    const out: string[] = [];
    // The one the file has it in is offered as the file writes it.
    for (const u of [...(now ? [now] : []), set[q], ...(app.unitChoices[q] ?? [])])
      if (!out.some((o) => displayUnit(o) === displayUnit(u))) out.push(u);
    return out;
  }
  const isMass = (u: string) => /^(t|k?g|mg|lb|ton|tonne)\b/.test(u);

  // svelte-ignore state_referenced_locally
  let entry = $state<FeedEntry>(blankFeed(name, setNamed(app.settings.units, app.settings.unitSets).units));
  /** A feed of the file as it is, which what's changed is measured from; read before its form shows. */
  let was = $state.raw<Table | null>(null);
  /** The form as it opened: what Esc puts back, and what's typed is told from. */
  // svelte-ignore state_referenced_locally
  let opened = $state.snapshot(entry);
  // svelte-ignore state_referenced_locally
  let ready = $state(!has);
  $effect(() => {
    // Again when the text changes under it (an undo), unless something is typed here.
    void app.doc(uri)?.version;
    if (!untrack(() => has)) return;
    app.service
      .request<{ values: Table | null }>('reflux/values', { textDocument: { uri } })
      .result.then((r) => {
        const t = tableAt(r.values ?? undefined, 'feed', name);
        if (!t || JSON.stringify(t) === JSON.stringify(was)) return;
        was = t;
        opened = feedEntry(name, t, set);
        entry = opened;
        ready = true;
      })
      .catch(() => {});
  });
  /** Another way to give the composition: its amounts' unit goes with it. */
  function chooseBasis(b: FeedBasis) {
    const mass = b === 'mass_flows';
    if (byFlows(b) || byFlows(entry.basis)) {
      entry.flowUnit = mass ? set.mass_flow : set.molar_flow;
      entry.fractions = {};
    }
    entry.basis = b;
  }
  const amounts = $derived(byFlows(entry.basis));

  // The file's compounds as it names them; one alone is the whole feed.
  let names = $state<string[]>([]);
  /** Their coming, which Add feed pressed before it waits for, and whether they have. */
  let coming = Promise.resolve();
  let known = $state(false);
  $effect(() => {
    coming = app.service
      .request<{ values: Table | null }>('reflux/values', { textDocument: { uri } })
      .result.then((r) => {
        names = componentNames(r.values);
        known = true;
        if (!has && names.length === 1 && names[0] !== undefined && !entry.fractions[names[0]])
          opened.fractions[names[0]] = entry.fractions[names[0]] = '1';
      })
      .catch(() => {});
  });

  /** Problems shown once Add feed is pressed, then kept current. */
  let tried = $state(false);
  const problems = $derived<FeedProblems>(feedProblems(entry, names, sheet, has ? name : ''));
  const shown = $derived<FeedProblems>(tried ? problems : {});
  const sum = $derived(fractionSum(entry, names));
  let why = $state('');
  /** What came of Esc or the cross, until something else is typed. */
  let said = $state('');
  let busy = $state(false);
  let form: HTMLFormElement | undefined = $state();
  let dialog: HTMLDivElement | undefined = $state();
  const typed = () => feedTyped(entry, opened, names);

  async function send(): Promise<boolean> {
    why = '';
    busy = true;
    await coming;
    tried = true;
    if (hasProblems(problems)) {
      busy = false;
      await tick();
      form?.querySelector<HTMLElement>('[aria-invalid="true"]')?.focus();
      return false;
    }
    why = (await onsubmit(entry, names, was)) ?? '';
    busy = false;
    return why === '';
  }
  // A solve or a save with something typed here applies it first.
  $effect(() => {
    if (!has) return;
    const mine = { uri, apply: async () => !typed() || (await send()) };
    app.feedForm = mine;
    return () => {
      if (app.feedForm === mine) app.feedForm = null;
    };
  });

  async function close() {
    if (!typed()) oncancel();
    else if (!busy && !(await send()) && !why)
      said = `Put this right to keep it, or press Cancel to ${has ? 'leave the feed as it was' : 'leave the feed out'}.`;
  }
  function putBack() {
    entry = opened;
    tried = false;
    why = '';
    said = "What you typed wasn't kept: Esc puts back what was there.";
    // The field the keys were in may have gone with another way to give the state.
    void tick().then(() => {
      if (!dialog?.contains(document.activeElement)) dialog?.focus();
    });
  }

  function first(node: HTMLInputElement, i: number) {
    if (focus && i === 0) void tick().then(() => node.focus());
  }

  const quantities = {
    T: { label: 'Temperature', unit: 'Tunit', of: 'temperature' },
    P: { label: 'Pressure', unit: 'Punit', of: 'pressure' },
    H: { label: 'Enthalpy', unit: 'Hunit', of: 'molar_enthalpy' },
  } as const;

  let held: { x: number; y: number } | null = null;
  function hold(e: PointerEvent) {
    if (e.button !== 0 || (e.target as Element).closest('button')) return;
    held = { x: e.clientX, y: e.clientY };
    (e.currentTarget as Element).setPointerCapture(e.pointerId);
  }
  function drag(e: PointerEvent) {
    if (!held) return;
    onmove(e.clientX - held.x, e.clientY - held.y);
    held = { x: e.clientX, y: e.clientY };
  }

  // The diagram's keys and pointer stay out of the form; the application's
  // (F5, Ctrl+S, …) go on, as they do from a unit's.
  function keys(e: KeyboardEvent) {
    if (isFieldsKey(e)) e.stopPropagation();
    if (e.key === 'Escape') {
      e.preventDefault();
      if (typed()) putBack();
      else oncancel();
    }
  }
</script>

{#if ready}
  <div
    class="feed"
    role="dialog"
    aria-label={has ? `${name}'s settings` : 'New feed'}
    tabindex="-1"
    style:left="{x}px"
    style:top="{y}px"
    style:max-height="{room}px"
    bind:this={dialog}
    bind:offsetWidth={w}
    bind:offsetHeight={h}
    onkeydown={keys}
    oninput={() => (said = '')}
    onpointerdown={(e) => e.stopPropagation()}
    onpointerup={(e) => e.stopPropagation()}
    onwheel={(e) => e.stopPropagation()}
  >
    <!-- svelte-ignore a11y_no_static_element_interactions -->
    <div
      class="head"
      onpointerdown={hold}
      onpointermove={drag}
      onpointerup={() => (held = null)}
      onpointercancel={() => (held = null)}
    >
      <b>{has ? name : 'New feed'}</b>
      <span class="secondary">{has ? 'Feed' : joins ? `to ${joins}` : ''}</span>
      <button type="button" class="icon" title="Close, keeping what you've typed" onclick={() => void close()}>
        <Icon name="close" label="Close" />
      </button>
    </div>
    <form
      bind:this={form}
      onsubmit={(e) => {
        e.preventDefault();
        void send();
      }}
    >
      <div class="grid">
        <label for="feed-name">Name</label>
        <input
          autocomplete="off"
          id="feed-name"
          class="mono"
          bind:value={entry.name}
          aria-invalid={!!shown.name}
          spellcheck="false"
        />
        {#if shown.name}<span class="problem">{shown.name}</span>{/if}

        <label for="feed-state">Given by</label>
        <select id="feed-state" bind:value={entry.state}>
          {#each states as s (s.value)}<option value={s.value}>{s.label}</option>{/each}
        </select>
        {#each keysOfState(entry.state) as k, i (k)}
          {#if k === 'V'}
            <label for="feed-V">Vapour fraction</label>
            <input
              autocomplete="off"
              id="feed-V"
              class="num"
              placeholder="0 to 1"
              bind:value={entry.V}
              aria-invalid={!!shown.V}
            />
          {:else}
            {@const q = quantities[k]}
            <label for="feed-{k}">{q.label}</label>
            <span class="qty">
              <input
                autocomplete="off"
                id="feed-{k}"
                class="num"
                bind:value={entry[k]}
                aria-invalid={!!shown[k]}
                use:first={i}
              />
              <select bind:value={entry[q.unit]} aria-label="{q.label}'s unit">
                {#each choices(q.of, entry[q.unit]) as u (u)}<option value={u}>{displayUnit(u)}</option>{/each}
              </select>
            </span>
          {/if}
          {#if shown[k]}<span class="problem">{shown[k]}</span>{/if}
        {/each}

        {#if !amounts}
          <label for="feed-flow">Flow</label>
          <span class="qty">
            <input autocomplete="off" id="feed-flow" class="num" bind:value={entry.flow} aria-invalid={!!shown.flow} />
            <select bind:value={entry.flowUnit} aria-label="Flow's unit">
              <optgroup label="Molar">
                {#each choices('molar_flow', isMass(entry.flowUnit) ? '' : entry.flowUnit) as u (u)}<option value={u}>
                    {displayUnit(u)}
                  </option>{/each}
              </optgroup>
              <optgroup label="Mass">
                {#each choices('mass_flow', isMass(entry.flowUnit) ? entry.flowUnit : '') as u (u)}<option value={u}>
                    {displayUnit(u)}
                  </option>{/each}
              </optgroup>
            </select>
          </span>
          {#if shown.flow}<span class="problem">{shown.flow}</span>{/if}
        {/if}

        <label for="feed-basis">Composition</label>
        <span class="qty">
          <select
            id="feed-basis"
            class="basis"
            value={entry.basis}
            onchange={(e) => chooseBasis(e.currentTarget.value as FeedBasis)}
          >
            <option value="mole_fractions">Mole fractions</option>
            <option value="mass_fractions">Mass fractions</option>
            <option value="molar_flows">Molar flows</option>
            <option value="mass_flows">Mass flows</option>
          </select>
          {#if amounts}
            <select bind:value={entry.flowUnit} aria-label="The flows' unit">
              {#each choices(entry.basis === 'mass_flows' ? 'mass_flow' : 'molar_flow', entry.flowUnit) as u (u)}<option
                  value={u}
                >
                  {displayUnit(u)}
                </option>{/each}
            </select>
          {/if}
        </span>
        {#each names as n (n)}
          <label class="compound mono" for="feed-x-{n}">{n}</label>
          <input
            autocomplete="off"
            id="feed-x-{n}"
            class="num"
            placeholder="0"
            value={entry.fractions[n] ?? ''}
            oninput={(e) => (entry.fractions[n] = (e.currentTarget as HTMLInputElement).value)}
            aria-invalid={!!shown.each?.[n]}
          />
          {#if shown.each?.[n]}<span class="problem">{shown.each[n]}</span>{/if}
        {/each}
        {#if !amounts}
          <span class="secondary">Sum</span>
          <span class="sum mono" class:off={!(Math.abs(sum - 1) <= 1e-6)}>
            {Number.isNaN(sum) ? '–' : Number(sum.toPrecision(12))}
          </span>
        {/if}
        {#if shown.fractions}<span class="problem">{shown.fractions}</span>{/if}
      </div>
      {#if why}<p class="why" role="alert">{why}</p>{/if}
      {#if said}<p class="said" role="status">{said}</p>{/if}
      <div class="actions">
        <button type="button" class="push" onclick={oncancel}>Cancel</button>
        <button type="submit" class="push default" disabled={busy || (known && !names.length)}>
          {has ? 'Apply' : 'Add feed'}
        </button>
      </div>
    </form>
  </div>
{/if}

<style>
  .feed {
    position: absolute;
    z-index: 2;
    width: var(--form);
    display: flex;
    flex-direction: column;
    background: var(--bg);
    border: var(--line) solid var(--rule-strong);
    border-radius: var(--radius);
    user-select: text;
  }
  .head {
    display: flex;
    align-items: center;
    gap: var(--s2);
    flex: none;
    height: var(--button);
    padding: 0 var(--s1) 0 var(--s3);
    background: var(--bg-chrome);
    border-bottom: var(--line) solid var(--rule);
    cursor: move;
    user-select: none;
    touch-action: none;
  }
  .head b {
    font-weight: 600;
    white-space: nowrap;
  }
  .head .icon {
    margin-left: auto;
    flex: none;
  }
  form {
    flex: 1;
    min-height: 0;
    overflow-y: auto;
    padding: var(--s3);
  }
  .basis {
    flex: 1;
    min-width: 0;
  }
  .grid {
    display: grid;
    grid-template-columns: max-content 1fr;
    align-items: center;
    gap: var(--s1) var(--s2);
  }
  .grid > input,
  .grid > select,
  .qty {
    min-width: 0;
  }
  .qty {
    display: flex;
    gap: var(--s1);
  }
  .qty input {
    flex: 1;
    min-width: 0;
  }
  .num {
    text-align: right;
    font-family: var(--font-mono);
  }
  .compound {
    padding-left: var(--s2);
    color: var(--text-2);
  }
  .problem {
    grid-column: 2;
    color: var(--error);
  }
  [aria-invalid='true'] {
    border-color: var(--error);
  }
  .sum {
    text-align: right;
    padding-right: var(--s1);
  }
  .sum.off {
    color: var(--warn);
  }
  .why,
  .said {
    margin: var(--s2) 0 0;
    user-select: text;
  }
  .why {
    color: var(--error);
  }
  .said {
    color: var(--text-2);
  }
  .actions {
    display: flex;
    justify-content: flex-end;
    gap: var(--s2);
    margin-top: var(--s3);
  }
</style>
