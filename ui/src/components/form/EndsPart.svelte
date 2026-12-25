<script lang="ts">
  // A column's condenser and reboiler: choosing one changes its top product
  // and its specifications with it (lib/columnform.ts's endOps).
  import type { UnitEdit } from '../../unitedit.svelte';
  import { text } from '../../lib/basis';
  import { endOps } from '../../lib/columnform';
  import { lacksKey } from '../../lib/unitform';
  import FormRow from './FormRow.svelte';
  let { edit }: { edit: UnitEdit } = $props();
  const uid = $props.id();
  const ends = [
    {
      key: 'condenser' as const,
      label: 'Condenser',
      options: [
        ['total', 'Total'],
        ['partial', 'Partial, vapour product'],
        ['partial-mixed', 'Partial, both products'],
        ['none', 'None'],
      ],
    },
    {
      key: 'reboiler' as const,
      label: 'Reboiler',
      options: [
        ['partial', 'Partial'],
        ['none', 'None'],
      ],
    },
  ];
</script>

{#each ends as e (e.key)}
  {@const now = text(edit.table?.[e.key])}
  <FormRow {edit} at={e.key} label={e.label} id="{uid}-{e.key}" need={edit.lacks.some((l) => lacksKey(l, e.key))}>
    <select
      id="{uid}-{e.key}"
      value={now}
      onchange={(ev) => {
        const list = ev.currentTarget;
        const to = list.value;
        void edit.run(
          e.key,
          () => (edit.sheet && edit.unit ? endOps(edit.sheet, edit.unit, edit.table, e.key, to) : []),
          () => (list.value = text(edit.table?.[e.key])),
        );
      }}
    >
      {#if !now}<option value="">Choose…</option>{/if}
      {#each e.options as [v, label] (v)}<option value={v}>{label}</option>{/each}
    </select>
  </FormRow>
{/each}

<style>
  select {
    flex: 1;
    min-width: 0;
  }
</style>
