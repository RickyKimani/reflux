<script lang="ts">
  // A column's side draws and side heaters: a row each, by its stage. A
  // draw left without a rate is one more specification's to set.
  import type { UnitEdit } from '../../unitedit.svelte';
  import type { Value } from '../../lib/basis';
  import { text } from '../../lib/basis';
  import { addDrawOps, rowOps, rowsOf, rowWith, takeDrawOps } from '../../lib/columnform';
  import Icon from '../Icon.svelte';
  import FormRow from './FormRow.svelte';
  import QuantityInput from './QuantityInput.svelte';
  let { edit, what }: { edit: UnitEdit; what: 'draws' | 'heaters' } = $props();
  const rowsNow = () => rowsOf(edit.table, what);
  const rows = $derived(rowsNow());
  const set = (i: number, key: string, v: Value, back?: () => void) =>
    void edit.run(
      `${what}.${i}.${key}`,
      () => {
        const row = rowsNow()[i];
        return row ? rowOps(edit.name, edit.table, what, i, rowWith(row, key, v)) : [];
      },
      back,
    );
  const add = () =>
    void edit.run(what, () => {
      if (!edit.unit) return [];
      if (what === 'draws') return addDrawOps(edit.unit, edit.table);
      return rowOps(edit.name, edit.table, what, rowsNow().length, { stage: '', duty: '' });
    });
  const take = (i: number) =>
    void edit.run(what, () => {
      if (!edit.sheet || !edit.unit) return [];
      if (what === 'draws') return takeDrawOps(edit.sheet, edit.unit, edit.table, i);
      return rowOps(edit.name, edit.table, what, i, null);
    });
</script>

{#each rows as r, i (i)}
  {@const name = what === 'draws' ? text(r.port) : `Heater ${i + 1}`}
  <div class="one">
    <div class="head">
      <span>{name}</span>
      <button type="button" class="icon" title="Remove {name}" onclick={() => take(i)}>
        <Icon name="close" label="Remove {name}" />
      </button>
    </div>
    <FormRow {edit} at="{what}.{i}.stage" label="Stage" need={text(r.stage) === ''}>
      <QuantityInput
        {edit}
        value={r.stage}
        measure="number"
        label="{name}'s stage"
        write={(v) => set(i, 'stage', v ?? '')}
      />
    </FormRow>
    {#if what === 'draws'}
      <FormRow {edit} at="{what}.{i}.phase" label="Phase">
        <select
          value={text(r.phase)}
          aria-label="{name}'s phase"
          onchange={(e) => {
            const list = e.currentTarget;
            set(i, 'phase', list.value, () => (list.value = text(rowsNow()[i]?.phase)));
          }}
        >
          <option value="liquid">Liquid</option>
          <option value="vapour">Vapour</option>
        </select>
      </FormRow>
      <FormRow {edit} at="{what}.{i}.rate" path="{what}[{i}].rate" label="Flow" need={r.rate === ''}>
        <QuantityInput
          {edit}
          value={r.rate}
          measure="molar_flow"
          label="{name}'s flow"
          hint="by a specification"
          extra={[{ value: '', label: 'of its stage' }]}
          write={(v) => set(i, 'rate', v)}
        />
      </FormRow>
    {:else}
      <FormRow {edit} at="{what}.{i}.duty" path="{what}[{i}].duty" label="Heat added" need={text(r.duty) === ''}>
        <QuantityInput
          {edit}
          value={r.duty}
          measure="power"
          label="{name}'s heat"
          write={(v) => set(i, 'duty', v ?? '')}
        />
      </FormRow>
    {/if}
  </div>
{/each}
{#if edit.refused?.at === what}<p class="why" role="alert">{edit.refused.why}</p>{/if}
<button type="button" class="more" onclick={add}>{what === 'draws' ? 'Add a side draw' : 'Add a side heater'}</button>

<style>
  .one {
    padding: var(--s1) var(--s2) var(--s2);
    margin-bottom: var(--s2);
    border: var(--line) solid var(--rule);
    border-radius: var(--radius);
  }
  .head {
    display: flex;
    align-items: center;
    justify-content: space-between;
  }
  select {
    flex: 1;
    min-width: 0;
  }
  .why {
    color: var(--error);
    user-select: text;
  }
</style>
