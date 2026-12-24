<script lang="ts">
  // A splitter's split: each outlet's fraction of the feed, or, of two
  // outlets, one's flow with the other taking the rest.
  import type { UnitEdit } from '../../unitedit.svelte';
  import type { Table, Value } from '../../lib/basis';
  import { tableAt, text } from '../../lib/basis';
  import { isNumeric, lacksKey, portLabel, splitRest } from '../../lib/unitform';
  import FormRow from './FormRow.svelte';
  import QuantityInput from './QuantityInput.svelte';
  let { edit, need }: { edit: UnitEdit; need: boolean } = $props();
  const uid = $props.id();

  const outs = $derived(edit.unit?.ports.filter((p) => p.dir === 'out') ?? []);
  const byFlow = $derived(edit.table?.flows !== undefined);
  const list = $derived(Array.isArray(edit.table?.fractions) ? edit.table.fractions : []);
  const flows = $derived<Table>(tableAt(edit.table ?? undefined, 'flows') ?? {});
  const of = $derived(Object.keys(flows)[0] ?? '');
  const named = $derived(outs.map((p) => p.stream).filter((s) => s !== ''));
  const sum = $derived(list.map((x) => (text(x) === '' ? 0 : Number(text(x)))).reduce((a, b) => a + b, 0));

  const set = (key: string, value: Value) => ({ op: 'set', key: ['unit', edit.name, key], value });
  function way(flow: boolean) {
    if (flow === byFlow) return;
    void edit.run('split', () =>
      flow
        ? [...(list.length ? [set('fractions', null)] : []), set('flows', { [named[0] ?? '']: '' })]
        : [set('flows', null)],
    );
  }
  function fraction(i: number, v: Value) {
    void edit.run(`split.${i}`, () => {
      const next = splitRest(outs.length, list, i, v);
      return [set('fractions', next.every((x) => x === '') ? null : next)];
    });
  }
</script>

{#if outs.length === 2}
  <FormRow {edit} at="split" label="Given by" id={uid}>
    <select
      id={uid}
      class="wide"
      value={byFlow ? 'flow' : 'fractions'}
      onchange={(e) => way(e.currentTarget.value === 'flow')}
    >
      <option value="fractions">Each outlet's fraction</option>
      <option value="flow" disabled={!named.length}>
        {named.length ? "One outlet's flow" : "One outlet's flow: name an outlet's stream first"}
      </option>
    </select>
  </FormRow>
{/if}
{#if byFlow}
  <FormRow {edit} at="flow" {need}>
    {#snippet head()}
      <select
        value={of}
        aria-label="The outlet whose flow is given"
        onchange={(e) => {
          const to = e.currentTarget.value;
          void edit.run('flow', () => [set('flows', { [to]: flows[of] ?? '' })]);
        }}
      >
        {#each [...new Set([...(of ? [of] : []), ...named])] as s (s)}<option value={s}>{s}</option>{/each}
      </select>
    {/snippet}
    <QuantityInput
      {edit}
      value={flows[of]}
      measure="molar_flow"
      label="{of}'s flow"
      invalid={edit.refused?.at === 'flow'}
      write={(v) => void edit.run('flow', () => [set('flows', { [of]: v ?? '' })])}
    />
  </FormRow>
  <p class="secondary">The other outlet takes the rest.</p>
{:else}
  {#each outs as p, i (p.name)}
    <FormRow
      {edit}
      at="split.{i}"
      label={p.stream || portLabel(p.name)}
      id="{uid}-{i}"
      need={edit.lacks.some((l) => lacksKey(l, 'fractions')) && text(list[i]) === ''}
    >
      <QuantityInput
        {edit}
        id="{uid}-{i}"
        value={list[i]}
        measure="fraction"
        label="{p.stream || portLabel(p.name)}'s fraction"
        hint="0 to 1"
        invalid={edit.refused?.at === `split.${i}`}
        write={(v) => fraction(i, v)}
      />
    </FormRow>
  {/each}
  {#if outs.length > 2 && list.some((x) => isNumeric(text(x)))}
    <p class="secondary" class:off={!(Math.abs(sum - 1) <= 1e-9)}>
      Sum {Number(sum.toPrecision(12))}{Math.abs(sum - 1) <= 1e-9 ? '' : ': they add up to 1'}
    </p>
  {/if}
{/if}

<style>
  select {
    width: 100%;
    min-width: 0;
  }
  .wide {
    flex: 1;
  }
  .secondary {
    text-align: right;
    padding-right: var(--s4);
  }
  .off {
    color: var(--warn);
  }
</style>
