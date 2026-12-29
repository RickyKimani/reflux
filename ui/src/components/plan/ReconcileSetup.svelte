<script lang="ts">
  // What a reconciliation reads and what it may move (M13 step 17): a row to
  // each instrument, its reading and its error of one standard deviation,
  // then the inputs that may not be what the file says.
  import type { PlanEdit } from '../../plans.svelte';
  import {
    amountText,
    errorUnits,
    needs,
    newFree,
    newRead,
    offered,
    pasted,
    withInput,
    withMeasured,
    type Free,
    type Input,
    type Read,
    type ReconcileDraft,
  } from '../../lib/planform';
  import { shownQuantity } from '../../lib/unitform';
  import AmountInput from './AmountInput.svelte';
  import ExpressionLine from './ExpressionLine.svelte';
  import InputPick from './InputPick.svelte';
  import RangeInput from './RangeInput.svelte';
  import SetupLine from './SetupLine.svelte';
  let { edit: e, d }: { edit: PlanEdit<'reconcile'>; d: ReconcileDraft } = $props();
  const plans = $derived(e.plans);
  const need = $derived(new Set(needs(d)));
  const refused = $derived(e.refused);
  const whyOf = (line: string) =>
    refused && (refused.at === line || refused.at.startsWith(`${line}.`)) ? refused.why : '';
  const needOf = (line: string) => [...need].some((n) => n === line || n.startsWith(`${line}.`));
  let on = $state('');

  const reading = (i: number, to: (r: Read) => Read) =>
    e.change((s) => ({ ...s, readings: s.readings.map((r, k) => (k === i ? to(r) : r)) }));
  const free = (i: number, to: (v: Free) => Free) =>
    void e.change((s) => ({ ...s, vary: s.vary.map((v, k) => (k === i ? to(v) : v)) }));
  const taken = (i: number) => (x: Input) =>
    d.vary.some((v, k) => k !== i && v.key === x.key) ? 'free to move already' : '';
  const listed = (u: string[]) => (u.length > 1 || u[0] ? u : []);
  const ends = ['least', 'most'] as const;

  // A table from a spreadsheet: what's read, its value, its error, a row to each.
  let pasting = $state(false);
  let rows = $state('');
  const found = $derived(pasted(rows));
  function put() {
    const given = found;
    pasting = false;
    rows = '';
    if (given.length)
      void e.change((s) => ({ ...s, readings: [...s.readings.filter((r) => r.text.trim()), ...given] }));
  }
  const focus = (node: HTMLTextAreaElement) => node.focus();
</script>

<section>
  <h3 class="label">Readings</h3>
  <div class="heads secondary">
    <span class="use"></span><span class="grow">what the instrument reads</span>
    <span class="q">reading</span><span class="q">error, 1 standard deviation</span>
    <span class="now">at the last solve</span>
  </div>
  {#each d.readings as r, i (i)}
    <div class:out={!r.used}>
      <ExpressionLine
        {plans}
        text={r.text}
        at="readings.{i}.text"
        label="What the instrument reads"
        need={needOf(`readings.${i}`)}
        why={whyOf(`readings.${i}`)}
        drop={d.readings.length > 1 ? 'reading' : ''}
        inset="tick"
        bind:on
        ondrop={() => void e.change((s) => ({ ...s, readings: s.readings.filter((_, k) => k !== i) }))}
        onwrite={(text, units) => reading(i, (was) => withMeasured(was, text, units))}
      >
        {#snippet before()}
          <input
            type="checkbox"
            class="use"
            title="Use this reading"
            aria-label="Use this reading{r.text.trim() ? `, ${r.text.trim()}` : ''}"
            checked={r.used}
            onchange={(ev) => {
              const used = ev.currentTarget.checked;
              void reading(i, (was) => ({ ...was, used }));
            }}
          />
        {/snippet}
        {#snippet after(units)}
          <span class="q">
            <AmountInput
              amount={r.value}
              units={listed(offered(units, r.value.unit))}
              label="Its reading"
              at="readings.{i}.value"
              invalid={refused?.at === `readings.${i}.value`}
              onnumber={(value) => void reading(i, (was) => ({ ...was, value }))}
              onunit={(unit) => void reading(i, (was) => ({ ...was, value: { ...was.value, unit } }))}
            />
          </span>
          <span>±</span>
          <span class="q">
            <AmountInput
              amount={r.error}
              units={listed(offered(errorUnits(units), r.error.unit))}
              label="Its error"
              at="readings.{i}.error"
              invalid={refused?.at === `readings.${i}.error`}
              onnumber={(error) => void reading(i, (was) => ({ ...was, error }))}
              onunit={(unit) => void reading(i, (was) => ({ ...was, error: { ...was.error, unit } }))}
            />
          </span>
        {/snippet}
      </ExpressionLine>
    </div>
  {/each}
  {#if pasting}
    <div class="paste">
      <label for="{e.kind}-rows">A row to each reading: what it reads, its value, its error</label>
      <textarea
        id="{e.kind}-rows"
        class="mono"
        rows="6"
        spellcheck="false"
        placeholder="feed.F&#9;102.0 mol/s&#9;1.5 mol/s"
        bind:value={rows}
        use:focus></textarea>
      <div class="more-line">
        <button type="button" class="push" disabled={!found.length} onclick={put}>
          Add {found.length === 1 ? 'the reading' : `the ${found.length || ''} readings`}
        </button>
        <button
          type="button"
          class="more"
          onclick={() => {
            pasting = false;
            rows = '';
          }}
        >
          Cancel
        </button>
      </div>
    </div>
  {:else}
    <div class="more-line">
      <button
        type="button"
        class="more"
        onclick={() => void e.change((s) => ({ ...s, readings: [...s.readings, newRead()] }))}
      >
        Add a reading
      </button>
      <button type="button" class="more" onclick={() => (pasting = true)}>Paste a table…</button>
    </div>
  {/if}
</section>

<section>
  <h3 class="label">Free to move</h3>
  {#each d.vary as v, i (i)}
    {@const input = plans.input(v.key)}
    <SetupLine
      need={needOf(`vary.${i}`)}
      why={whyOf(`vary.${i}`)}
      end={input ? `${amountText(shownQuantity(input.text))} in the file` : ''}
      drop={d.vary.length > 1 ? 'input' : ''}
      ondrop={() => void e.change((s) => ({ ...s, vary: s.vary.filter((_, k) => k !== i) }))}
    >
      <span class="what">
        <InputPick
          {plans}
          key={v.key}
          at="vary.{i}"
          label="What may move"
          invalid={refused?.at === `vary.${i}`}
          taken={taken(i)}
          onpick={(x) => free(i, (was) => withInput(was, x, plans.input(was.key)))}
        />
      </span>
      <RangeInput
        {plans}
        of={v}
        {input}
        {ends}
        words={['between', 'and']}
        labels={['The least', 'The most']}
        hint="no limit"
        at="vary.{i}"
        invalid={refused?.at}
        onchange={(to) => free(i, to)}
      />
    </SetupLine>
  {/each}
  <div class="more-line">
    <button type="button" class="more" onclick={() => void e.change((s) => ({ ...s, vary: [...s.vary, newFree()] }))}>
      Add an input
    </button>
    {#if e.isNew}<span class="secondary">What the plant may be doing differently from the file.</span>{/if}
  </div>
</section>

<style>
  section {
    display: flex;
    flex-direction: column;
    align-items: stretch;
    gap: var(--s1);
  }
  h3 {
    margin: 0;
  }
  .heads {
    display: flex;
    gap: var(--s2);
    font-size: var(--text-xs);
    padding-right: calc(var(--button) + var(--icon) + 2 * var(--s2));
  }
  .use {
    flex: none;
    width: var(--s4);
    margin: 0;
  }
  .grow {
    flex: 1;
  }
  .q {
    display: flex;
    align-items: center;
    gap: var(--s1);
    flex: 0 0 calc(var(--field) + var(--s6) + var(--s4));
    min-width: 0;
  }
  .heads .q:nth-of-type(4) {
    margin-left: calc(var(--s2) * 2);
  }
  .now {
    flex: 0 0 auto;
    min-width: var(--field);
    text-align: right;
  }
  .out :global(input:not([type='checkbox'])) {
    color: var(--text-3);
  }
  .what {
    display: flex;
    flex: 0 1 calc(var(--field) * 1.7);
    min-width: var(--field);
  }
  .paste {
    display: flex;
    flex-direction: column;
    gap: var(--s1);
  }
  textarea {
    width: 100%;
    resize: vertical;
  }
  .more-line {
    display: flex;
    align-items: center;
    gap: var(--s3);
  }
</style>
