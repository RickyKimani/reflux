<script lang="ts">
  // A component separator's split: how much of each component leaves by the
  // first outlet, the rest by the second.
  import type { UnitEdit } from '../../unitedit.svelte';
  import { tableAt, text } from '../../lib/basis';
  import { portLabel, setOps } from '../../lib/unitform';
  import FormRow from './FormRow.svelte';
  import QuantityInput from './QuantityInput.svelte';
  let { edit, need }: { edit: UnitEdit; need: boolean } = $props();
  const uid = $props.id();
  const first = $derived(edit.unit?.ports.find((p) => p.dir === 'out'));
  const to = $derived(first?.stream || portLabel(first?.name ?? 'out1').toLowerCase());
  const shares = $derived(tableAt(edit.table ?? undefined, 'fractions') ?? {});
  /** One share is all it takes to solve: a component left out goes all to the other outlet. */
  const none = $derived(!edit.components.some((c) => text(shares[c]) !== ''));
</script>

<p class="secondary">Each component's fraction to {to}; the rest leaves by the other outlet.</p>
{#each edit.components as c, i (c)}
  <FormRow {edit} at="fractions.{c}" label={c} id="{uid}-{c}" need={need && none && i === 0}>
    <QuantityInput
      {edit}
      id="{uid}-{c}"
      value={shares[c]}
      measure="fraction"
      label="{c} to {to}"
      hint={none ? '0 to 1' : '0'}
      invalid={edit.refused?.at === `fractions.${c}`}
      write={(v) => void edit.run(`fractions.${c}`, () => setOps(edit.name, edit.table, ['fractions', c], v))}
    />
  </FormRow>
{/each}
