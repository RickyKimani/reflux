<script lang="ts">
  // What a study varies, what it reports, and how (M15 step 6): the rows of
  // its table, each a line. An input is a range in even steps or a list.
  import type { PlanEdit } from '../../plans.svelte';
  import {
    gridWords,
    inputUnits,
    newAxis,
    renameOutput,
    stepWords,
    withInput,
    withoutOutput,
    type Axis,
    type Input,
    type StudyDraft,
  } from '../../lib/planform';
  import Icon from '../Icon.svelte';
  import AmountInput from './AmountInput.svelte';
  import ExpressionLine from './ExpressionLine.svelte';
  import Fold from './Fold.svelte';
  import InputPick from './InputPick.svelte';
  import RangeInput from './RangeInput.svelte';
  import SetupLine from './SetupLine.svelte';
  let {
    edit: e,
    d,
    open = $bindable(),
  }: { edit: PlanEdit<'study'>; d: StudyDraft; open: Record<string, boolean> } = $props();
  const plans = $derived(e.plans);
  const need = $derived(new Set(e.needs));
  const refused = $derived(e.refused);
  /** Why, under the line of the field it's of: `vary.0` has `vary.0.from`'s too. */
  const whyOf = (line: string) =>
    refused && (refused.at === line || refused.at.startsWith(`${line}.`)) ? refused.why : '';
  const needOf = (line: string) => [...need].some((n) => n === line || n.startsWith(`${line}.`));
  let on = $state('');

  const axis = (i: number, to: (a: Axis) => Axis) =>
    void e.change((s) => ({ ...s, vary: s.vary.map((a, k) => (k === i ? to(a) : a)) }));
  const report = (to: (s: StudyDraft) => StudyDraft) => e.change(to);
  /** One that's varied by the other line. */
  const taken = (i: number) => (x: Input) =>
    d.vary.some((a, k) => k !== i && a.key === x.key) ? 'the other input' : '';

  const some = $derived(d.of.length > 0 || d.by.length > 0);
  const turn = (id: string, now: boolean) => (open = { ...open, [id]: !now });
  const sens = $derived(open.sens ?? some);
  const solving = $derived(open.solving ?? d.chunk.trim() !== '');
</script>

<section>
  <h3 class="label">Vary</h3>
  {#each d.vary as a, i (i)}
    {@const input = plans.input(a.key)}
    <SetupLine
      need={needOf(`vary.${i}`)}
      end={stepWords(a)}
      why={whyOf(`vary.${i}`)}
      drop={d.vary.length > 1 ? 'input' : ''}
      ondrop={() => void e.change((s) => ({ ...s, vary: s.vary.filter((_, k) => k !== i) }))}
    >
      <span class="what">
        <InputPick
          {plans}
          key={a.key}
          at="vary.{i}"
          label="What to vary"
          invalid={refused?.at === `vary.${i}`}
          taken={taken(i)}
          onpick={(x) => axis(i, (was) => withInput(was, x, plans.input(was.key)))}
        />
      </span>
      <select
        class="mode"
        value={a.mode}
        aria-label="Its values"
        onchange={(ev) => {
          const mode = ev.currentTarget.value as Axis['mode'];
          axis(i, (was) => ({ ...was, mode }));
        }}
      >
        <option value="range">Evenly spaced</option>
        <option value="list">A list</option>
      </select>
      {#if a.mode === 'range'}
        <RangeInput
          {plans}
          of={a}
          {input}
          ends={['from', 'to', 'list']}
          words={['from', 'to']}
          labels={['From', 'To']}
          at="vary.{i}"
          invalid={refused?.at}
          onchange={(to) => axis(i, to)}
        />
        <span>in</span>
        <AmountInput
          amount={{ text: a.points, unit: '' }}
          units={[]}
          label="Points"
          at="vary.{i}.points"
          size="few"
          invalid={refused?.at === `vary.${i}.points`}
          onnumber={(n) => axis(i, (was) => ({ ...was, points: n.text }))}
          onunit={() => {}}
        />
        <span>points</span>
      {:else}
        <AmountInput
          amount={a.list}
          units={inputUnits(input, plans.units, plans.app.unitChoices)}
          label="Values"
          at="vary.{i}.list"
          size="list"
          hint="25, 28, 31"
          invalid={refused?.at === `vary.${i}.list`}
          onnumber={(list) => axis(i, (was) => ({ ...was, list }))}
          onunit={(unit) => axis(i, (was) => ({ ...was, list: { ...was.list, unit } }))}
        />
      {/if}
    </SetupLine>
  {/each}
  {#if d.vary.length < 2}
    <button type="button" class="more" onclick={() => void e.change((s) => ({ ...s, vary: [...s.vary, newAxis()] }))}>
      Add a second input
    </button>
  {:else}<p class="secondary">{gridWords(d)}</p>{/if}
</section>

<section>
  <div class="titles">
    <h3 class="label">Report</h3>
    <span class="secondary">at the last solve</span>
  </div>
  {#each d.report as r, i (i)}
    <ExpressionLine
      {plans}
      text={r.text}
      at="report.{i}.text"
      label="What to report"
      need={needOf(`report.${i}`)}
      why={whyOf(`report.${i}`)}
      drop={d.report.length > 1 ? 'output' : ''}
      inset="name"
      bind:on
      ondrop={() => void report((s) => withoutOutput(s, i))}
      onwrite={(text) => report((s) => ({ ...s, report: s.report.map((x, k) => (k === i ? { ...x, text } : x)) }))}
    >
      {#snippet before()}
        <input
          class="name mono"
          data-at="report.{i}.name"
          autocomplete="off"
          spellcheck="false"
          placeholder="name"
          aria-label="Its name"
          aria-invalid={refused?.at === `report.${i}.name`}
          value={r.name}
          onchange={(ev) => {
            const to = ev.currentTarget.value;
            void report((s) => renameOutput(s, i, to));
          }}
        />
      {/snippet}
    </ExpressionLine>
  {/each}
  <button
    type="button"
    class="more"
    onclick={() => void report((s) => ({ ...s, report: [...s.report, { name: '', text: '' }] }))}
  >
    Add an output
  </button>
</section>

<div class="folds">
  <Fold
    label="Sensitivities"
    sum={some ? `${d.of.length} by ${d.by.length}` : 'none'}
    open={sens}
    onturn={() => turn('sens', sens)}
  />
  <Fold
    label="Solving"
    sum="a cold start every {d.chunk.trim() || 8} points"
    open={solving}
    onturn={() => turn('solving', solving)}
  />
</div>
{#if sens}
  <div class="sens">
    <div role="group" aria-label="Derivatives of">
      <span class="secondary">Derivatives of</span>
      {#each d.report as r, i (i)}
        {#if r.name.trim()}
          <label>
            <input
              type="checkbox"
              data-at={i === 0 ? 'of' : undefined}
              checked={d.of.includes(r.name)}
              onchange={(ev) => {
                const on = ev.currentTarget.checked;
                // In the report's order, however they're ticked.
                void e.change((s) => ({
                  ...s,
                  of: s.report.map((x) => x.name).filter((n) => (n === r.name ? on : s.of.includes(n))),
                }));
              }}
            /><span class="mono">{r.name}</span>
          </label>
        {/if}
      {/each}
    </div>
    <div role="group" aria-label="With respect to">
      <span class="secondary">with respect to</span>
      {#each d.by as k, i (i)}
        <div class="by">
          <span class="what">
            <InputPick
              {plans}
              key={k}
              at={i === 0 ? 'by' : `by.${i}`}
              label="With respect to"
              taken={(x) => (d.by.includes(x.key) ? 'chosen already' : '')}
              onpick={(x) => void e.change((s) => ({ ...s, by: s.by.map((b, n) => (n === i ? x.key : b)) }))}
            />
          </span>
          <button
            type="button"
            class="icon"
            title="Take this input out"
            onclick={() => void e.change((s) => ({ ...s, by: s.by.filter((_, n) => n !== i) }))}
          >
            <Icon name="close" label="Take this input out" />
          </button>
        </div>
      {/each}
      <div class="by">
        <InputPick
          {plans}
          key=""
          at={d.by.length ? 'by.add' : 'by'}
          label="With respect to"
          more="Add an input"
          taken={(x) => (d.by.includes(x.key) ? 'chosen already' : '')}
          onpick={(x) => void e.change((s) => ({ ...s, by: [...s.by, x.key] }))}
        />
        <span class="secondary">Worked out at every point, exactly wherever the units can say.</span>
      </div>
    </div>
  </div>
  {#if whyOf('of') || whyOf('by')}<p class="why" role="alert">{whyOf('of') || whyOf('by')}</p>{/if}
{/if}
{#if solving}
  <SetupLine why={whyOf('chunk')}>
    <span>Points from one cold start</span>
    <AmountInput
      amount={{ text: d.chunk, unit: '' }}
      units={[]}
      label="Points from one cold start"
      at="chunk"
      size="few"
      hint="8"
      invalid={refused?.at === 'chunk'}
      onnumber={(n) => void e.change((s) => ({ ...s, chunk: n.text }))}
      onunit={() => {}}
    />
    <span class="secondary">The rest start from their neighbour’s answer.</span>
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
  .more {
    align-self: flex-start;
  }
  .what {
    display: flex;
    flex: 0 1 calc(var(--field) * 1.7);
    min-width: var(--field);
  }
  .mode {
    flex: 0 1 var(--field);
    min-width: 0;
  }
  .name {
    flex: 0 1 var(--sections);
    min-width: 0;
  }
  .name[aria-invalid='true'] {
    border-color: var(--error);
  }
  .titles {
    display: flex;
    align-items: baseline;
    justify-content: space-between;
    padding-right: calc(var(--button) + var(--icon) + 2 * var(--s2));
  }
  .folds {
    display: flex;
    gap: var(--s6);
  }
  .sens {
    display: flex;
    flex-wrap: wrap;
    gap: var(--s2) calc(var(--s6) * 2);
    padding-left: var(--s4);
  }
  .sens > div {
    display: flex;
    flex-direction: column;
    gap: var(--s1);
  }
  label,
  .by {
    display: flex;
    align-items: center;
    gap: var(--s2);
    min-height: var(--row);
  }
  .why {
    color: var(--error);
    overflow-wrap: anywhere;
  }
</style>
