<script lang="ts">
  // A specification's form on the diagram (M15's D7): what it varies and
  // between what, what that's to meet, and once it's solved what it found.
  // Each field is an edit of the file once the whole can be one (D10): till
  // then a ring marks what's still needed, and the file is as it was.
  import { tick, untrack } from 'svelte';
  import type { App } from '../../app.svelte';
  import type { Doc } from '../../lib/documents';
  import { displayUnit, formatNumber } from '../../lib/format';
  import { sentence } from '../../lib/diagram';
  import { goToField } from '../../lib/goto';
  import { isFieldsKey } from '../../lib/keys';
  import {
    inputName,
    inputUnits,
    joinEquation,
    offered,
    withAmount,
    withInput,
    withText,
    withUnit,
    amountText,
  } from '../../lib/planform';
  import { Typing } from '../../lib/typing';
  import { shownQuantity } from '../../lib/unitform';
  import Icon from '../Icon.svelte';
  import Mark from '../Mark.svelte';
  import AmountInput from './AmountInput.svelte';
  import ExpressionField from './ExpressionField.svelte';
  import ExpressionSaid from './ExpressionSaid.svelte';
  import InputPick from './InputPick.svelte';
  import Need from './Need.svelte';

  let {
    app,
    doc,
    name,
    focus,
    x,
    y,
    room,
    w = $bindable(0),
    h = $bindable(0),
    onmove,
    onclose,
  }: {
    app: App;
    doc: Doc;
    name: string;
    /** Opened by a key or as a new one: its first field still needed takes the keys. */
    focus: boolean;
    x: number;
    y: number;
    /** The view's height, px: a form taller than it scrolls inside. */
    room: number;
    w?: number;
    h?: number;
    /** Dragged by its head, by this much. */
    onmove: (dx: number, dy: number) => void;
    onclose: () => void;
  } = $props();

  const uid = $props.id();
  const plans = $derived(app.plansOf(doc.uri));
  const e = $derived(plans.of('spec', name));
  const d = $derived(e.shown);
  const input = $derived(d ? plans.input(d.vary) : null);
  const units = $derived(inputUnits(input, plans.units, app.unitChoices));
  const reading = $derived(d ? plans.reading(d.until.text) : null);
  const limits = $derived(offered(reading?.reads ? reading.units : [], d?.until.limit.unit ?? ''));
  const need = $derived(new Set(e.needs));
  const refused = $derived(e.refused);
  /** An expression that doesn't read says so itself, in the service's words. */
  const unread = $derived(d?.until.text.trim() && reading && !reading.reads ? reading.why : '');

  $effect(() => {
    void plans.state;
    void plans.read();
  });
  // Taken out of the file elsewhere, undone or typed out of it: nothing to show.
  $effect(() => {
    if (plans.fresh && !e.shown) onclose();
  });

  // --- what the last solve found ---

  const equation = $derived(d && !need.size && !e.draft ? joinEquation(d.until) : '');
  $effect(() => {
    void plans.state;
    if (equation) void plans.ask(equation, true);
  });
  const solve = $derived(doc.solve);
  const failure = $derived(solve?.error?.key === `spec.${e.name}` ? solve.error : null);
  const met = $derived.by(() => {
    const q = equation ? plans.equation(equation) : null;
    return q?.reads ? q.met : null;
  });
  const now = (v: { value: number | null; unit: string } | null | undefined) =>
    v && v.value !== null
      ? { text: formatNumber(v.value, app.settings.figures), unit: displayUnit(v.unit) }
      : { text: '', unit: '' };
  const varied = $derived(now(input?.found));
  const held = $derived(now(reading?.reads ? reading.shown : null));

  // --- the form ---

  let form: HTMLDivElement | undefined = $state();
  let went = -1;
  $effect(() => {
    const to = e.wanted;
    if (!form || !d) return;
    if (went < 0) {
      went = to?.seq ?? 0;
      if (focus)
        void tick().then(
          () =>
            form &&
            goToField(
              form,
              untrack(() => e.needs[0] ?? ''),
            ),
        );
    } else if (to && to.seq !== went) {
      went = to.seq;
      void tick().then(() => form && goToField(form, to.at));
    }
  });
  const typing = new Typing();
  let said = $state('');
  function keys(ev: KeyboardEvent) {
    if (isFieldsKey(ev)) ev.stopPropagation();
    if (ev.key !== 'Escape') return;
    ev.preventDefault();
    const back = typing.back();
    if (back) said = back;
    else onclose();
  }
  let from: { x: number; y: number } | null = null;
  function hold(ev: PointerEvent) {
    if (ev.button !== 0 || (ev.target as Element).closest('button')) return;
    from = { x: ev.clientX, y: ev.clientY };
    (ev.currentTarget as Element).setPointerCapture(ev.pointerId);
  }
  function drag(ev: PointerEvent) {
    if (!from) return;
    onmove(ev.clientX - from.x, ev.clientY - from.y);
    from = { x: ev.clientX, y: ev.clientY };
  }
</script>

{#if d}
  <div
    class="form"
    role="dialog"
    aria-label="{d.name.trim() || e.name}, a specification"
    tabindex="-1"
    style:left="{x}px"
    style:top="{y}px"
    style:max-height="{room}px"
    bind:this={form}
    bind:offsetWidth={w}
    bind:offsetHeight={h}
    onkeydown={keys}
    onbeforeinput={(ev) => {
      said = '';
      typing.begins(ev);
    }}
    onchange={() => typing.over()}
    onfocusin={() => typing.over()}
    onpointerdown={(ev) => ev.stopPropagation()}
    onpointerup={(ev) => ev.stopPropagation()}
    onwheel={(ev) => ev.stopPropagation()}
  >
    <!-- svelte-ignore a11y_no_static_element_interactions -->
    <div
      class="head"
      onpointerdown={hold}
      onpointermove={drag}
      onpointerup={() => (from = null)}
      onpointercancel={() => (from = null)}
    >
      <b>{d.name.trim() || e.name}</b>
      <span class="secondary">Specification</span>
      <button type="button" class="icon" title="Close (Esc)" onclick={onclose}>
        <Icon name="close" label="Close" />
      </button>
    </div>
    <div class="body">
      <section>
        <div class="row">
          <label for="{uid}-name">Name</label>
          <input
            id="{uid}-name"
            class="mono"
            data-at="name"
            autocomplete="off"
            spellcheck="false"
            value={d.name}
            aria-invalid={refused?.at === 'name'}
            onchange={(ev) => {
              const v = ev.currentTarget.value.trim();
              void e.change((s) => ({ ...s, name: v }));
            }}
          />
          <Need need={need.has('name')} />
        </div>
        {#if refused?.at === 'name'}<p class="why" role="alert">{refused.why}</p>{/if}
      </section>
      <section>
        <h3 class="label">Vary</h3>
        <div class="row whole">
          <InputPick
            {plans}
            key={d.vary}
            at="vary"
            label="What to vary"
            invalid={refused?.at === 'vary'}
            onpick={(i) => void e.change((s) => withInput(s, i, plans.input(s.vary)))}
          />
          <Need need={need.has('vary')} />
        </div>
        {#if refused?.at === 'vary'}<p class="why" role="alert">{refused.why}</p>{/if}
        {#each [['lo', 'between', 'The least'], ['hi', 'and', 'The most']] as const as [end, word, label] (end)}
          <div class="row">
            <label for="{uid}-{end}">{word}</label>
            <span class="control">
              <AmountInput
                id="{uid}-{end}"
                at={end}
                amount={d[end]}
                {units}
                {label}
                invalid={refused?.at === 'lo'}
                onnumber={(a) => void e.change((s) => withAmount(s, ['lo', 'hi'], end, a))}
                onunit={(u) => void e.change((s) => withUnit(s, ['lo', 'hi'], end, u))}
              />
            </span>
            <Need need={need.has(end)} />
          </div>
        {/each}
        {#if refused?.at === 'lo'}<p class="why" role="alert">{refused.why}</p>
        {:else if input}
          <p class="secondary">It starts from the {amountText(shownQuantity(input.text))} in the file.</p>
        {/if}
      </section>
      <section>
        <h3 class="label">Until</h3>
        <div class="row whole">
          <ExpressionField
            {plans}
            value={d.until.text}
            at="until"
            label="What it has to meet"
            invalid={!!unread || refused?.at === 'until'}
            onwrite={(text, own) => e.change((s) => ({ ...s, until: withText(s.until, text, own) }))}
          />
          <Need need={need.has('until')} />
        </div>
        {#if unread}<p class="why" role="alert">{unread}</p>
        {:else if refused?.at === 'until'}<p class="why" role="alert">{refused.why}</p>
        {:else if d.until.text.trim()}<ExpressionSaid {reading} />{/if}
        <div class="row">
          {#if d.until.relation === '='}<label for="{uid}-equals">equals</label>
          {:else}<label for="{uid}-equals">is {d.until.relation === '<=' ? '≤' : '≥'}</label>{/if}
          <span class="control">
            <AmountInput
              id="{uid}-equals"
              at="equals"
              amount={d.until.limit}
              units={limits.length > 1 || limits[0] ? limits : []}
              label="Its value"
              onnumber={(a) => void e.change((s) => ({ ...s, until: { ...s.until, limit: a } }))}
              onunit={(u) =>
                void e.change((s) => ({ ...s, until: { ...s.until, limit: { ...s.until.limit, unit: u } } }))}
            />
          </span>
          <Need need={need.has('equals')} />
        </div>
      </section>
      {#if !e.waiting && (failure || (varied.text && solve))}
        <section class:stale={solve?.stale}>
          <div class="found-head">
            <h3 class="label">Found</h3>
            <span class="verdict">
              {#if failure}<Mark state="failed" word="Not met" /> Not met
              {:else if solve?.stale}<Mark state="unsolved" word="Stale" /> At the last solve
              {:else if met !== false}<Mark state="solved" word="Met" /> Met
              {:else}<Mark state="failed" word="Not met" /> Not met{/if}
            </span>
          </div>
          {#if failure}<p class="why">{sentence(failure.reason || failure.message)}</p>
          {:else}
            <div class="found">
              <span>{inputName(plans.inputs, d.vary, plans.values)}</span>
              <span class="v">{varied.text}</span><span class="secondary">{varied.unit}</span>
              <span class="mono">{d.until.text}</span>
              <span class="v">{held.text}</span><span class="secondary">{held.unit}</span>
            </div>
          {/if}
        </section>
      {/if}
      {#if refused?.at === ''}<p class="why" role="alert">{refused.why}</p>{/if}
    </div>
    <div class="foot" role="status">
      {#if said}{said}
      {:else if e.waiting && need.size}
        <Mark state="incomplete" word="Needed" /> Needed before {e.isNew ? 'it goes' : 'the change goes'} in the file
      {:else if e.waiting && (refused || unread)}The file is as it was.{/if}
      <span class="grow"></span>
      {#if e.waiting && !e.isNew}
        <button type="button" class="more" onclick={() => e.putBack()}>Put back the file’s</button>
      {/if}
      <button type="button" class="more" onclick={() => void e.remove()}>{e.isNew ? 'Discard' : 'Remove'}</button>
    </div>
  </div>
{/if}

<style>
  .form {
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
    padding: 0 var(--s1) 0 var(--s3);
    height: var(--button);
    background: var(--bg-chrome);
    border-bottom: var(--line) solid var(--rule);
    cursor: move;
    user-select: none;
    touch-action: none;
  }
  .head b {
    font-weight: 600;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .head .icon {
    margin-left: auto;
    flex: none;
  }
  .body {
    flex: 1;
    min-height: 0;
    overflow-y: auto;
    padding: var(--s3);
    display: flex;
    flex-direction: column;
    gap: var(--s3);
  }
  section {
    display: flex;
    flex-direction: column;
    gap: var(--s1);
  }
  h3,
  p {
    margin: 0;
  }
  .row {
    display: grid;
    grid-template-columns: calc(var(--s6) * 3) minmax(0, 1fr) var(--icon);
    align-items: center;
    gap: 0 var(--s2);
    min-height: var(--row);
  }
  .row.whole {
    grid-template-columns: minmax(0, 1fr) var(--icon);
  }
  .row input {
    min-width: 0;
  }
  .control {
    display: flex;
    align-items: center;
    gap: var(--s1);
    min-width: 0;
  }
  .why {
    color: var(--error);
    overflow-wrap: anywhere;
  }
  .found-head {
    display: flex;
    align-items: baseline;
    gap: var(--s3);
  }
  .verdict {
    display: flex;
    align-items: baseline;
    gap: var(--s2);
  }
  .found {
    display: grid;
    grid-template-columns: minmax(0, 1fr) auto auto;
    gap: 0 var(--s2);
  }
  .found > * {
    min-height: var(--row);
    display: flex;
    align-items: center;
  }
  .found .v {
    justify-content: flex-end;
    font-variant-numeric: tabular-nums;
  }
  .stale .found {
    color: var(--text-3);
  }
  [aria-invalid='true'] {
    border-color: var(--error);
  }
  .foot {
    flex: none;
    display: flex;
    align-items: center;
    gap: var(--s2);
    padding: 0 var(--s3) var(--s3);
    color: var(--text-2);
    font-size: var(--text-xs);
  }
  .grow {
    flex: 1;
  }
</style>
