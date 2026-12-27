<script lang="ts">
  // What an optimisation varies and between what, what it makes the least or
  // the most of, and what it's held to (M15 step 7).
  import type { PlanEdit } from '../../plans.svelte';
  import {
    joinEquation,
    needs,
    newBounded,
    newEquation,
    offered,
    withInput,
    withText,
    withAmount,
    withUnit,
    type BestDraft,
    type Bounded,
    type Equation,
    type Input,
    type Relation,
  } from '../../lib/planform';
  import { displayUnit } from '../../lib/format';
  import { shownQuantity } from '../../lib/unitform';
  import { amountText, inputUnits } from '../../lib/planform';
  import AmountInput from './AmountInput.svelte';
  import ExpressionLine from './ExpressionLine.svelte';
  import InputPick from './InputPick.svelte';
  import RangeInput from './RangeInput.svelte';
  import SetupLine from './SetupLine.svelte';
  let { edit: e, d }: { edit: PlanEdit<'optimize'>; d: BestDraft } = $props();
  const plans = $derived(e.plans);
  const need = $derived(new Set(needs(d)));
  const refused = $derived(e.refused);
  const whyOf = (line: string) =>
    refused && (refused.at === line || refused.at.startsWith(`${line}.`)) ? refused.why : '';
  const needOf = (line: string) => [...need].some((n) => n === line || n.startsWith(`${line}.`));
  let on = $state('');

  const bounded = (i: number, to: (v: Bounded) => Bounded) =>
    void e.change((s) => ({ ...s, vary: s.vary.map((v, k) => (k === i ? to(v) : v)) }));
  const under = (i: number, to: (q: Equation) => Equation) =>
    e.change((s) => ({ ...s, under: s.under.map((q, k) => (k === i ? to(q) : q)) }));
  const taken = (i: number) => (x: Input) =>
    d.vary.some((v, k) => k !== i && v.key === x.key) ? 'varied already' : '';
  const ends = ['lo', 'hi', 'start'] as const;

  // Whether the last solve meets each constraint.
  const whole = (q: Equation) => (q.text.trim() && q.limit.text.trim() ? joinEquation(q) : '');
  $effect(() => {
    void plans.state;
    for (const q of d.under) if (whole(q)) void plans.ask(whole(q), true);
  });
  const metBy = (q: Equation): boolean | null => {
    const r = whole(q) ? plans.equation(whole(q)) : null;
    return r?.reads ? r.met : null;
  };
  const relations: [Relation, string][] = [
    ['<=', '≤'],
    ['=', '='],
    ['>=', '≥'],
  ];
  const listOf = (units: string[], q: Equation) => {
    const all = offered(units, q.limit.unit);
    return all.length > 1 || all[0] ? all : [];
  };
</script>

<section>
  <h3 class="label">Vary</h3>
  {#each d.vary as v, i (i)}
    {@const input = plans.input(v.key)}
    {@const units = inputUnits(input, plans.units, plans.app.unitChoices)}
    <SetupLine
      need={needOf(`vary.${i}`)}
      why={whyOf(`vary.${i}`)}
      drop={d.vary.length > 1 ? 'input' : ''}
      ondrop={() => void e.change((s) => ({ ...s, vary: s.vary.filter((_, k) => k !== i) }))}
    >
      <span class="what">
        <InputPick
          {plans}
          key={v.key}
          at="vary.{i}"
          label="What to vary"
          invalid={refused?.at === `vary.${i}`}
          taken={taken(i)}
          onpick={(x) => bounded(i, (was) => withInput(was, x, plans.input(was.key)))}
        />
      </span>
      <RangeInput
        {plans}
        of={v}
        {input}
        {ends}
        words={['between', 'and']}
        labels={['The least', 'The most']}
        at="vary.{i}"
        invalid={refused?.at}
        onchange={(to) => bounded(i, to)}
      />
      <span class="starts">start</span>
      <AmountInput
        amount={v.start}
        {units}
        label="Start"
        at="vary.{i}.start"
        size="start"
        bare={displayUnit(v.start.unit) === displayUnit(v.hi.unit) || !v.start.text}
        hint={input ? `${amountText(shownQuantity(input.text))}` : ''}
        invalid={refused?.at === `vary.${i}.start`}
        onnumber={(a) => bounded(i, (was) => withAmount(was, ends, 'start', a))}
        onunit={(u) => bounded(i, (was) => withUnit(was, ends, 'start', u))}
      />
    </SetupLine>
  {/each}
  <button type="button" class="more" onclick={() => void e.change((s) => ({ ...s, vary: [...s.vary, newBounded()] }))}>
    Add an input
  </button>
</section>

<section>
  <div class="titles">
    <h3 class="label">Goal</h3>
    <span class="secondary">at the last solve</span>
  </div>
  <ExpressionLine
    {plans}
    text={d.text}
    at="text"
    label="What to {d.goal === 'maximize' ? 'maximise' : 'minimise'}"
    need={need.has('text')}
    why={whyOf('text')}
    inset="goal"
    bind:on
    onwrite={(text) => e.change((s) => ({ ...s, text }))}
  >
    {#snippet before()}
      <select
        class="mode"
        value={d.goal}
        aria-label="Goal"
        onchange={(ev) => {
          const goal = ev.currentTarget.value as BestDraft['goal'];
          void e.change((s) => ({ ...s, goal }));
        }}
      >
        <option value="maximize">Maximise</option>
        <option value="minimize">Minimise</option>
      </select>
    {/snippet}
  </ExpressionLine>
</section>

<section>
  <div class="titles">
    <h3 class="label">Subject to</h3>
    <span class="secondary">{d.under.length ? 'at the last solve' : ''}</span>
  </div>
  {#each d.under as q, i (i)}
    <ExpressionLine
      {plans}
      text={q.text}
      at="under.{i}.text"
      label="What to hold"
      need={needOf(`under.${i}`)}
      why={whyOf(`under.${i}`)}
      met={metBy(q)}
      drop="constraint"
      bind:on
      ondrop={() => void e.change((s) => ({ ...s, under: s.under.filter((_, k) => k !== i) }))}
      onwrite={(text, units) => under(i, (was) => withText(was, text, units))}
    >
      {#snippet after(units)}
        <select
          class="relation"
          value={q.relation}
          aria-label="Held"
          onchange={(ev) => {
            const relation = ev.currentTarget.value as Relation;
            void under(i, (was) => ({ ...was, relation }));
          }}
        >
          {#each relations as [r, sign] (r)}<option value={r}>{sign}</option>{/each}
        </select>
        <AmountInput
          amount={q.limit}
          units={listOf(units, q)}
          label="Its limit"
          at="under.{i}.limit"
          size="start"
          onnumber={(limit) => void under(i, (was) => ({ ...was, limit }))}
          onunit={(unit) => void under(i, (was) => ({ ...was, limit: { ...was.limit, unit } }))}
        />
      {/snippet}
    </ExpressionLine>
  {/each}
  <button
    type="button"
    class="more"
    onclick={() => void e.change((s) => ({ ...s, under: [...s.under, newEquation()] }))}
  >
    Add a constraint
  </button>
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
  .more {
    align-self: flex-start;
  }
  .what {
    display: flex;
    flex: 0 1 calc(var(--field) * 1.7);
    min-width: var(--field);
  }
  .starts {
    margin-left: var(--s4);
  }
  .mode {
    flex: 0 0 calc(var(--field) - var(--s2));
  }
  .relation {
    flex: none;
  }
  .titles {
    display: flex;
    align-items: baseline;
    justify-content: space-between;
    padding-right: calc(var(--button) + var(--icon) + 2 * var(--s2));
  }
</style>
