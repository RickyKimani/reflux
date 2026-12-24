<script lang="ts">
  // A Python unit's parameters: a name, its number and its unit, as the
  // class reads them. The table is written whole, so a parameter renamed
  // keeps its place.
  import type { UnitEdit } from '../../unitedit.svelte';
  import type { Table, Value } from '../../lib/basis';
  import { tableAt } from '../../lib/basis';
  import { shownQuantity, typedQuantity } from '../../lib/unitform';
  import Icon from '../Icon.svelte';
  let { edit }: { edit: UnitEdit } = $props();
  const rows = $derived(Object.entries(tableAt(edit.table ?? undefined, 'parameters') ?? {}));
  /** A parameter not in the file yet: it needs its name and its value first. */
  let fresh = $state<{ name: string; value: string; unit: string } | null>(null);

  const write = (next: [string, Value][]) =>
    edit.run('parameters', () => [
      {
        op: 'set',
        key: ['unit', edit.name, 'parameters'],
        value: next.length ? (Object.fromEntries(next) as Table) : null,
      },
    ]);
  const change = (i: number, name: string, v: Value) =>
    write(rows.map((r, k): [string, Value] => (k === i ? [name, v] : r)));
  async function add() {
    if (!fresh?.name.trim() || !fresh.value.trim()) return;
    const v = typedQuantity(fresh.value, fresh.unit.trim());
    if (await write([...rows, [fresh.name.trim(), v]])) fresh = null;
  }
</script>

{#each rows as [name, v], i (name)}
  {@const s = shownQuantity(v)}
  <div class="row">
    <input
      class="mono"
      autocomplete="off"
      spellcheck="false"
      aria-label="Parameter's name"
      value={name}
      onchange={(e) => {
        const to = e.currentTarget.value.trim();
        if (to) void change(i, to, v);
        else e.currentTarget.value = name;
      }}
    />
    <input
      class="mono num"
      autocomplete="off"
      spellcheck="false"
      aria-label="{name}'s value"
      value={s.text}
      onchange={(e) => void change(i, name, typedQuantity(e.currentTarget.value, s.unit) ?? '')}
    />
    <input
      class="mono unit"
      autocomplete="off"
      spellcheck="false"
      aria-label="{name}'s unit"
      value={s.unit}
      placeholder="no unit"
      onchange={(e) => void change(i, name, typedQuantity(s.text, e.currentTarget.value.trim()))}
    />
    <button type="button" class="icon" title="Remove {name}" onclick={() => void write(rows.filter((_, k) => k !== i))}>
      <Icon name="close" label="Remove {name}" />
    </button>
  </div>
{/each}
{#if fresh}
  <div class="row">
    <!-- svelte-ignore a11y_autofocus -->
    <input
      class="mono"
      autocomplete="off"
      spellcheck="false"
      autofocus
      aria-label="New parameter's name"
      placeholder="name"
      bind:value={fresh.name}
      onchange={() => void add()}
    />
    <input
      class="mono num"
      autocomplete="off"
      spellcheck="false"
      aria-label="New parameter's value"
      placeholder="value"
      bind:value={fresh.value}
      onchange={() => void add()}
    />
    <input
      class="mono unit"
      autocomplete="off"
      spellcheck="false"
      aria-label="New parameter's unit"
      placeholder="no unit"
      bind:value={fresh.unit}
    />
    <button type="button" class="icon" title="Leave it out" onclick={() => (fresh = null)}>
      <Icon name="close" label="Leave it out" />
    </button>
  </div>
{/if}
{#if edit.refused?.at === 'parameters'}<p class="why" role="alert">{edit.refused.why}</p>{/if}
<button type="button" class="more" disabled={!!fresh} onclick={() => (fresh = { name: '', value: '', unit: '' })}>
  Add a parameter
</button>
<p class="secondary">Solve this flowsheet from Python: the application can't run a Python class.</p>

<style>
  .row {
    display: grid;
    grid-template-columns: minmax(0, 1fr) minmax(0, 1fr) calc(var(--field) / 2) max-content;
    gap: var(--s1);
    margin-bottom: var(--s1);
  }
  .row input {
    min-width: 0;
  }
  .num {
    text-align: right;
  }
  .secondary {
    margin-top: var(--s2);
  }
  .why {
    color: var(--error);
    user-select: text;
  }
</style>
