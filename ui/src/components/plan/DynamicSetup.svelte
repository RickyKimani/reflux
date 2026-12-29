<script lang="ts">
  // How long a run through time lasts and from what, what changes on the way,
  // what sets each flow, and what it records (M13 step 17). A flow nothing
  // sets is put right from here: a valve on it, or a flow of its own.
  import type { PlanEdit } from '../../plans.svelte';
  import {
    inputUnits,
    needs,
    newChange,
    timeUnits,
    withInput,
    type Change,
    type DynamicDraft,
    type Output,
  } from '../../lib/planform';
  import { flowRows, type Lack, type Remedy } from '../../lib/flows';
  import { isLoaded } from '../../lib/diagram';
  import { formatNumber } from '../../lib/format';
  import AmountInput from './AmountInput.svelte';
  import ExpressionLine from './ExpressionLine.svelte';
  import Fold from './Fold.svelte';
  import InputPick from './InputPick.svelte';
  import Need from './Need.svelte';
  import SetupLine from './SetupLine.svelte';
  let {
    edit: e,
    d,
    open = $bindable(),
  }: { edit: PlanEdit<'dynamic'>; d: DynamicDraft; open: Record<string, boolean> } = $props();
  const plans = $derived(e.plans);
  const app = $derived(plans.app);
  const need = $derived(new Set(needs(d)));
  const refused = $derived(e.refused);
  const whyOf = (line: string) =>
    refused && (refused.at === line || refused.at.startsWith(`${line}.`)) ? refused.why : '';
  const needOf = (line: string) => [...need].some((n) => n === line || n.startsWith(`${line}.`));
  let on = $state('');

  const change = (i: number, to: (c: Change) => Change) =>
    void e.change((s) => ({ ...s, changes: s.changes.map((c, k) => (k === i ? to(c) : c)) }));
  const record = (to: (r: Output[]) => Output[]) => e.change((s) => ({ ...s, record: to(s.record) }));

  $effect(() => {
    void plans.state;
    void plans.readFlows();
  });
  const sheet = $derived(app.diagramOf(plans.uri).sheet);
  const rows = $derived(flowRows(plans.flows, isLoaded(sheet) ? sheet.units : [], plans.inputs));
  const lacks = $derived(d.from === 'start' ? plans.startLacks : []);
  function mend(r: Remedy | Lack) {
    app.showView('diagram');
    if ('stream' in r) void app.diagramOf(plans.uri).insertOn('valve', r.stream);
    else app.asked = { uri: plans.uri, unit: r.unit, key: r.key };
  }

  const recording = $derived(open.record ?? false);
  const solving = $derived(open.solving ?? false);
  const turn = (k: string, was: boolean) => (open = { ...open, [k]: !was });
  const tol = $derived(Number(d.tol));
</script>

<div class="lasts">
  <span>Lasts</span>
  <span class="q">
    <AmountInput
      amount={d.lasts}
      units={timeUnits}
      label="How long it lasts"
      at="lasts"
      invalid={refused?.at === 'lasts'}
      onnumber={(lasts) => void e.change((s) => ({ ...s, lasts }))}
      onunit={(unit) => void e.change((s) => ({ ...s, lasts: { ...s.lasts, unit } }))}
    />
  </span>
  <Need need={need.has('lasts')} />
  <span>from</span>
  <select
    data-at="from"
    aria-label="Where it starts"
    value={d.from}
    onchange={(ev) => {
      const from = ev.currentTarget.value as DynamicDraft['from'];
      void e.change((s) => ({ ...s, from }));
    }}
  >
    <option value="steady">the steady solution</option>
    <option value="start">each vessel’s own start</option>
  </select>
  <span>recorded every</span>
  <span class="q">
    <AmountInput
      amount={d.every}
      units={timeUnits}
      label="How often it’s recorded"
      hint="as needed"
      at="every"
      invalid={refused?.at === 'every'}
      onnumber={(every) => void e.change((s) => ({ ...s, every }))}
      onunit={(unit) => void e.change((s) => ({ ...s, every: { ...s.every, unit } }))}
    />
  </span>
</div>
{#each ['lasts', 'from', 'every'] as at (at)}
  {#if whyOf(at)}<p class="why" role="alert">{whyOf(at)}</p>{/if}
{/each}
{#each lacks as x (x.label)}
  <div class="lasts">
    <span class="missing">{x.why}.</span>
    <button type="button" class="push" onclick={() => mend(x)}>{x.label}</button>
  </div>
{/each}

<section>
  <h3 class="label">What changes</h3>
  {#each d.changes as c, i (i)}
    <SetupLine
      need={needOf(`changes.${i}`)}
      why={whyOf(`changes.${i}`)}
      drop="change"
      ondrop={() => void e.change((s) => ({ ...s, changes: s.changes.filter((_, k) => k !== i) }))}
    >
      <span>at</span>
      <span class="q">
        <AmountInput
          amount={c.at}
          units={timeUnits}
          label="When"
          at="changes.{i}.at"
          invalid={refused?.at === `changes.${i}.at`}
          onnumber={(at) => change(i, (was) => ({ ...was, at }))}
          onunit={(unit) => change(i, (was) => ({ ...was, at: { ...was.at, unit } }))}
        />
      </span>
      <span class="what">
        <InputPick
          {plans}
          key={c.key}
          at="changes.{i}"
          label="What changes"
          use="change"
          invalid={refused?.at === `changes.${i}`}
          onpick={(x) => change(i, (was) => withInput(was, x, plans.input(was.key)))}
        />
      </span>
      <select
        aria-label="How it changes"
        value={c.ramps ? 'ramps' : 'steps'}
        onchange={(ev) => {
          const ramps = ev.currentTarget.value === 'ramps';
          change(i, (was) => ({ ...was, ramps }));
        }}
      >
        <option value="steps">steps to</option>
        <option value="ramps">ramps to</option>
      </select>
      <span class="q">
        <AmountInput
          amount={c.to}
          units={inputUnits(plans.input(c.key), plans.units, app.unitChoices)}
          label="Its new value"
          at="changes.{i}.to"
          invalid={refused?.at === `changes.${i}.to`}
          onnumber={(to) => change(i, (was) => ({ ...was, to }))}
          onunit={(unit) => change(i, (was) => ({ ...was, to: { ...was.to, unit } }))}
        />
      </span>
      {#if c.ramps}
        <span>over</span>
        <span class="q">
          <AmountInput
            amount={c.over}
            units={timeUnits}
            label="How long it takes"
            at="changes.{i}.over"
            invalid={refused?.at === `changes.${i}.over`}
            onnumber={(over) => change(i, (was) => ({ ...was, over }))}
            onunit={(unit) => change(i, (was) => ({ ...was, over: { ...was.over, unit } }))}
          />
        </span>
      {/if}
    </SetupLine>
  {/each}
  <button
    type="button"
    class="more"
    onclick={() => void e.change((s) => ({ ...s, changes: [...s.changes, newChange()] }))}
  >
    Add a change
  </button>
</section>

<section>
  <h3 class="label">What sets each flow</h3>
  {#if rows.length}
    <div class="flows" role="table" aria-label="What sets each flow">
      {#each rows as r, i (i)}
        <div role="row">
          <span role="cell" class="mono">{r.path}</span>
          {#if r.by}
            <span role="cell">{r.by}</span><span role="cell" class="secondary">{r.how}</span>
          {:else if r.remedies.length}
            <span role="cell" class="missing">nothing yet</span>
            <span role="cell" class="mend">
              {#each r.remedies as m (m.label)}
                <button type="button" class="push" onclick={() => mend(m)}>{m.label}</button>
              {/each}
            </span>
          {:else}<span role="cell" class="missing whole">{r.why}</span>{/if}
        </div>
      {/each}
    </div>
  {/if}
  {#if plans.flows?.why}
    <p class={rows.length ? 'why' : 'secondary'}>
      {[plans.flows.unit, plans.flows.why].filter(Boolean).join(': ')}
    </p>
  {/if}
</section>

<div class="folds">
  <Fold
    label="Record"
    sum={d.record.length ? d.record.map((r) => r.name || r.text).join(', ') : 'every vessel and flow'}
    open={recording}
    onturn={() => turn('record', recording)}
  />
  <Fold
    label="Solving"
    sum="to {formatNumber(tol > 0 ? tol : 1e-5, 1)} of each amount"
    open={solving}
    onturn={() => turn('solving', solving)}
  />
</div>
{#if recording}
  <section>
    {#each d.record as r, i (i)}
      <ExpressionLine
        {plans}
        text={r.text}
        at="record.{i}.text"
        label="What to record"
        need={needOf(`record.${i}`)}
        why={whyOf(`record.${i}`)}
        drop="output"
        inset="name"
        bind:on
        ondrop={() => void record((all) => all.filter((_, k) => k !== i))}
        onwrite={(text) => record((all) => all.map((x, k) => (k === i ? { ...x, text } : x)))}
      >
        {#snippet before()}
          <input
            class="name mono"
            data-at="record.{i}.name"
            autocomplete="off"
            spellcheck="false"
            placeholder="name"
            aria-label="Its name"
            aria-invalid={refused?.at === `record.${i}.name`}
            value={r.name}
            onchange={(ev) => {
              const name = ev.currentTarget.value.trim();
              void record((all) => all.map((x, k) => (k === i ? { ...x, name } : x)));
            }}
          />
        {/snippet}
      </ExpressionLine>
    {/each}
    <div class="lasts">
      <button type="button" class="more" onclick={() => void record((all) => [...all, { name: '', text: '' }])}>
        Add an output
      </button>
      <span class="secondary">
        {d.record.length
          ? 'These are plotted.'
          : 'Plotted in place of every vessel’s pressure and level and every flow.'}
        Each vessel, valve, stream and controller is in the table whatever is recorded.
      </span>
    </div>
  </section>
{/if}
{#if solving}
  <SetupLine why={whyOf('tol')}>
    <span>Each step’s error at most</span>
    <AmountInput
      amount={{ text: d.tol, unit: '' }}
      units={[]}
      label="Each step’s error at most"
      at="tol"
      size="few"
      hint="1e-5"
      invalid={refused?.at === 'tol'}
      onnumber={(n) => void e.change((s) => ({ ...s, tol: n.text }))}
      onunit={() => {}}
    />
    <span class="secondary">of each amount held.</span>
  </SetupLine>
{/if}

<style>
  section {
    display: flex;
    flex-direction: column;
    align-items: stretch;
    gap: var(--s1);
  }
  h3,
  p {
    margin: 0;
  }
  .lasts {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: var(--s1) var(--s2);
    min-height: var(--row);
  }
  .more {
    align-self: flex-start;
  }
  .q {
    display: flex;
    align-items: center;
    gap: var(--s1);
    flex: 0 0 calc(var(--field) + var(--s6) + var(--s4));
    min-width: 0;
  }
  .what {
    display: flex;
    flex: 0 1 calc(var(--field) * 1.7);
    min-width: var(--field);
  }
  .name {
    flex: 0 1 var(--sections);
    min-width: 0;
  }
  .name[aria-invalid='true'] {
    border-color: var(--error);
  }
  .flows {
    display: grid;
    grid-template-columns: max-content max-content minmax(0, 1fr);
    gap: 0 var(--s4);
  }
  .flows > div {
    display: contents;
  }
  .flows span {
    display: flex;
    align-items: center;
    min-height: var(--row);
  }
  .flows .mend {
    gap: var(--s2);
  }
  .missing,
  .why {
    color: var(--error);
    overflow-wrap: anywhere;
  }
  .flows .whole {
    grid-column: span 2;
  }
  .folds {
    display: flex;
    gap: var(--s6);
  }
</style>
