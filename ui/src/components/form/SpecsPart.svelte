<script lang="ts">
  // A column's specifications: as many rows as it takes, each chosen by
  // name with its component or stage and its number. One still missing its
  // number waits here (lib/columnform.ts's drafts): the file holds whole
  // equations alone.
  import type { UnitEdit } from '../../unitedit.svelte';
  import { text, type Value } from '../../lib/basis';
  import {
    blankSpec,
    choiceId,
    freedoms,
    productsOf,
    specChoices,
    specMeasure,
    specOps,
    specRows,
    specsOf,
    withSpec,
    writeSpec,
    type Draft,
    type Spec,
    type SpecRow,
  } from '../../lib/columnform';
  import { shownQuantity, typedQuantity, unitsFor } from '../../lib/unitform';
  import Icon from '../Icon.svelte';
  import FormRow from './FormRow.svelte';
  import QuantityInput from './QuantityInput.svelte';
  let { edit, need }: { edit: UnitEdit; need: boolean } = $props();

  let drafts = $state.raw<Draft[]>([]);
  const file = $derived(specsOf(edit.table));
  const takes = $derived(freedoms(edit.table));
  const rows = $derived(specRows(file, drafts, takes));
  const choices = $derived(specChoices(edit.table, edit.unit ? productsOf(edit.unit) : []));
  // A draft written, once the file is read with it, is the file's row.
  $effect(() => {
    if (drafts.some((d) => d.sent !== null && file.includes(d.sent)))
      drafts = drafts.filter((d) => d.sent === null || !file.includes(d.sent));
  });

  const unitOf = (s: Spec) => s.unit || (unitsFor(specMeasure(s.kind), edit.units, edit.app.unitChoices)[0] ?? '');

  /** A row changed: written to the file once it's whole, else kept as a draft, its old equation taken out. */
  async function change(i: number, spec: Spec) {
    const row = rows[i] as SpecRow;
    const equation = writeSpec({ ...spec, unit: unitOf(spec) });
    const at = `spec.${i}`;
    const others = drafts.filter((d) => d !== row.draft);
    if (equation === null) {
      drafts = [...others, { at: i, spec, sent: null }];
      if (row.file >= 0)
        await edit.run(at, () =>
          specOps(
            edit.name,
            file.filter((_, k) => k !== row.file),
          ),
        );
      return;
    }
    if (row.file >= 0) {
      await edit.run(at, () => specOps(edit.name, withSpec(file, rows, i, equation)));
      return;
    }
    const draft: Draft = { at: i, spec, sent: equation };
    const next = withSpec(file, rows, i, equation);
    drafts = [...others, draft];
    if (!(await edit.run(at, () => specOps(edit.name, next))))
      drafts = drafts.map((d) => (d === draft ? { ...d, sent: null } : d));
  }
  function choose(i: number, id: string) {
    const c = choices.find((x) => x.id === id);
    if (!c) return;
    const was = rows[i]?.spec;
    void change(i, {
      ...blankSpec,
      kind: c.kind,
      product: c.product,
      component: was?.component ?? '',
      stage: was?.stage ?? '',
    });
  }
  function drop(i: number) {
    const row = rows[i];
    if (row?.draft) drafts = drafts.filter((d) => d !== row.draft);
    else if (row && row.file >= 0)
      void edit.run(`spec.${i}`, () =>
        specOps(
          edit.name,
          file.filter((_, k) => k !== row.file),
        ),
      );
  }
  const typed = (v: Value, s: Spec): Spec => {
    if (v === null) return { ...s, value: '' };
    const q = s.kind === 'equation' ? { text: text(v), unit: '' } : shownQuantity(v);
    return { ...s, value: q.text, unit: q.unit || s.unit };
  };
</script>

{#if !takes}<p class="secondary count">None: choose a condenser or a reboiler first.</p>{/if}
{#each rows as r, i (i)}
  {@const s = r.spec}
  {@const id = s ? choiceId(s) : ''}
  <FormRow {edit} at="spec.{i}" need={(need && r.file < 0) || i >= takes}>
    {#snippet head()}
      <select value={id} aria-label="Specification {i + 1}" onchange={(e) => choose(i, e.currentTarget.value)}>
        {#if !s}<option value="">Choose…</option>{/if}
        {#if s && !choices.some((c) => c.id === id)}<option value={id}>{id.replace(/[:_.]/g, ' ')}</option>{/if}
        {#each choices as c (c.id)}<option value={c.id}>{c.label}</option>{/each}
      </select>
    {/snippet}
    {#if s}
      {#if s.kind === 'fraction' || s.kind === 'recovery'}
        <select
          class="of"
          value={s.component}
          aria-label="Of which component"
          onchange={(e) => void change(i, { ...s, component: e.currentTarget.value })}
        >
          {#if !s.component}<option value="">Which?</option>{/if}
          {#each [...new Set([...(s.component ? [s.component] : []), ...edit.components])] as c (c)}<option value={c}>
              {c}
            </option>{/each}
        </select>
      {:else if s.kind === 'stage_T'}
        <input
          class="stage mono"
          autocomplete="off"
          value={s.stage}
          aria-label="Stage"
          placeholder="stage"
          onchange={(e) => void change(i, { ...s, stage: e.currentTarget.value.trim() })}
        />
      {/if}
      {#if s.kind === 'equation'}
        <input
          class="equation mono"
          autocomplete="off"
          spellcheck="false"
          value={s.value}
          aria-label="The equation"
          placeholder="distillate.T = 330 K"
          onchange={(e) => void change(i, { ...s, value: e.currentTarget.value })}
        />
      {:else}
        <QuantityInput
          {edit}
          value={s.value === '' ? undefined : typedQuantity(s.value, s.unit)}
          measure={specMeasure(s.kind)}
          label="Its value"
          hint={s.kind === 'fraction' || s.kind === 'recovery' ? '0 to 1' : ''}
          invalid={edit.refused?.at === `spec.${i}`}
          write={(v) => void change(i, typed(v, s))}
        />
      {/if}
      <button type="button" class="icon" title="Take this specification out" onclick={() => drop(i)}>
        <Icon name="close" label="Take this specification out" />
      </button>
    {/if}
  </FormRow>
{/each}
{#if rows.length > takes}
  <p class="secondary">
    That's {rows.length - takes} more than it takes: take {rows.length - takes === 1 ? 'one' : 'them'} out.
  </p>
{/if}

<style>
  select {
    width: 100%;
    min-width: 0;
  }
  .count {
    margin-bottom: var(--s1);
  }
  .of {
    flex: 1;
  }
  .stage {
    width: calc(var(--field) / 2.5);
    flex: none;
    text-align: right;
  }
  .equation {
    flex: 1;
    min-width: 0;
  }
  .icon {
    flex: none;
  }
</style>
