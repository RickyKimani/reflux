<script lang="ts">
  // A conversion reactor's reactions, run in turn: each one's equation, the
  // component its conversion is of, and the conversion, a number or an
  // expression in T.
  import type { UnitEdit } from '../../unitedit.svelte';
  import type { Value } from '../../lib/basis';
  import { reactionsOf, text } from '../../lib/basis';
  import { parseEquation, reactants, setSteps, stepsOf, withoutStep, type Step } from '../../lib/reaction';
  import { shows } from '../../lib/shows';
  import { equationOf, typedQuantity } from '../../lib/unitform';
  import { typeset } from '../../typeset';
  import Icon from '../Icon.svelte';
  import Mark from '../Mark.svelte';
  import FormRow from './FormRow.svelte';
  let { edit, need }: { edit: UnitEdit; need: boolean } = $props();
  const uid = $props.id();
  const all = $derived(reactionsOf(edit.values).reactions);
  const stepsNow = () => stepsOf(edit.table ?? {});
  const steps = $derived(stepsNow());
  const equation = (name: string) => text(all.find((r) => r.name === name)?.table.equation);
  const known = (s: string) => edit.components.includes(s);
  const bases = (name: string): string[] => {
    const t = parseEquation(equation(name), known);
    return t ? reactants(t, edit.components, edit.compounds) : [];
  };
  /** The steps rewritten from what the file has when it's their turn. */
  const write = (at: string, change: (now: Step[]) => Step[], back?: () => void) =>
    void edit.run(
      at,
      () => {
        const next = change(stepsNow());
        return next.length
          ? setSteps(edit.name, next)
          : [{ op: 'set', key: ['unit', edit.name, 'conversions'], value: null }];
      },
      back,
    );
  const change = (i: number, key: 'key' | 'conversion', v: Value, back?: () => void) =>
    write(`step.${i}.${key}`, (now) => now.map((s, k) => (k === i ? { ...s, [key]: v } : s)), back);
</script>

{#each steps as s, i (i)}
  {@const eq = equationOf(equation(s.reaction), edit.components, edit.compounds, false)}
  <div class="step">
    <div class="head">
      <span>{s.reaction}</span>
      <button
        type="button"
        class="icon"
        title="Stop running {s.reaction}"
        onclick={() => write('steps', (now) => withoutStep(now, i, s.reaction))}
      >
        <Icon name="close" label="Stop running {s.reaction}" />
      </button>
    </div>
    {#if eq}<div class="equation" role="img" aria-label={eq.unicode} use:typeset={eq.latex}></div>{/if}
    <FormRow {edit} at="step.{i}.key" label="Converts" id="{uid}-k{i}" need={s.key === ''}>
      <select
        id="{uid}-k{i}"
        value={s.key}
        onchange={(e) => {
          const list = e.currentTarget;
          change(i, 'key', list.value, () => (list.value = stepsNow()[i]?.key ?? ''));
        }}
      >
        {#if s.key === ''}<option value="">Choose…</option>{/if}
        {#each [...new Set([s.key, ...bases(s.reaction)])].filter((k) => k !== '') as k (k)}<option value={k}>
            {k}
          </option>{/each}
      </select>
    </FormRow>
    <FormRow
      {edit}
      at="step.{i}.conversion"
      path="conversions[{i}].conversion"
      label="Conversion"
      id="{uid}-c{i}"
      need={text(s.conversion) === ''}
    >
      <input
        id="{uid}-c{i}"
        class="mono"
        autocomplete="off"
        spellcheck="false"
        placeholder="0 to 1, or in T"
        use:shows={text(s.conversion)}
        onchange={(e) => change(i, 'conversion', typedQuantity(e.currentTarget.value, '', 'fraction') ?? '')}
      />
    </FormRow>
  </div>
{/each}
{#if edit.refused?.at === 'steps'}<p class="why" role="alert">{edit.refused.why}</p>{/if}
<div class="foot">
  <select
    value=""
    aria-label="Add a reaction"
    onchange={(e) => {
      const to = e.currentTarget.value;
      e.currentTarget.value = '';
      if (to === ' new') edit.app.showSection(edit.uri, 'reactions');
      else if (to) write('steps', (now) => [...now, { reaction: to, key: bases(to)[0] ?? '', conversion: '' }]);
    }}
  >
    <option value="">Add a reaction…</option>
    {#each all as r (r.name)}<option value={r.name}>{r.name}</option>{/each}
    <option value=" new">Write a new reaction…</option>
  </select>
  {#if need && !steps.length}<Mark state="incomplete" word="Needed before it solves" />{/if}
</div>

<style>
  .step {
    /* Shorter words inside, so more room for an expression. */
    --form-label: calc(var(--field) / 1.4);
    padding: var(--s1) var(--s2) var(--s2);
    margin-bottom: var(--s2);
    border: var(--line) solid var(--rule);
    border-radius: var(--radius);
  }
  .head,
  .foot {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: var(--s2);
  }
  .equation {
    font-size: var(--text-md);
    overflow-x: auto;
    margin-bottom: var(--s1);
  }
  .equation :global(math) {
    font-family: var(--font-math);
  }
  .step select,
  .step input {
    flex: 1;
    min-width: 0;
  }
  .why {
    color: var(--error);
    user-select: text;
  }
</style>
