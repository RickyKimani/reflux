<script lang="ts">
  // A number and its unit, as the file has them: the number at the right of
  // its field, the units the session's own first. A number typed takes the
  // unit shown, one typed with a unit of its own keeps it, and an expression
  // is written as it is. Another unit chosen is what the number is now in:
  // the number is the user's, never converted behind their back.
  import type { UnitEdit } from '../../unitedit.svelte';
  import { displayUnit } from '../../lib/format';
  import { isNumeric, shownQuantity, typedQuantity, unitsFor, type Measure } from '../../lib/unitform';
  import type { Value } from '../../lib/basis';
  import { text } from '../../lib/basis';
  let {
    edit,
    value,
    measure,
    label,
    id = undefined,
    hint = '',
    invalid = false,
    extra = [],
    write,
  }: {
    edit: UnitEdit;
    /** The file's value. */
    value: Value | undefined;
    measure: Measure;
    label: string;
    id?: string;
    hint?: string;
    invalid?: boolean;
    /** Units of its own beside the measure's: a draw's rate as a fraction of the stage's flow. */
    extra?: { value: string; label: string }[];
    write: (v: Value) => void;
  } = $props();

  const own = $derived(unitsFor(measure, edit.units, edit.app.unitChoices));
  const v = $derived(own.length ? shownQuantity(value) : { text: text(value), unit: '' });
  /** The unit chosen while there's no number to write with it. */
  let picked = $state<string | null>(null);
  /** An expression has its units in it: no unit beside it. */
  const whole = $derived(v.text !== '' && v.unit === '' && !extra.length && !isNumeric(v.text));
  const unit = $derived(v.text === '' ? (picked ?? own[0] ?? '') : v.unit);
  const units = $derived(
    own.some((u) => displayUnit(u) === displayUnit(unit)) || extra.some((x) => x.value === unit)
      ? own
      : unit
        ? [unit, ...own]
        : own,
  );
  const shownUnit = $derived(units.find((u) => displayUnit(u) === displayUnit(unit)) ?? unit);

  /** The number typed that the file doesn't have yet: a unit chosen at once after it is its own. */
  let typed: string | null = null;
  $effect(() => {
    void value;
    typed = null;
  });
  function commit(input: HTMLInputElement) {
    if (input.value.trim() === (typed ?? v.text)) return;
    typed = input.value.trim();
    write(typedQuantity(input.value, unit, measure));
  }
  function choose(u: string) {
    const now = typed ?? v.text;
    if (now !== '' && isNumeric(now)) write(typedQuantity(now, u));
    else picked = u;
  }
</script>

<input
  {id}
  class="num"
  class:alone={!own.length}
  autocomplete="off"
  spellcheck="false"
  value={v.text}
  placeholder={hint}
  aria-label={label}
  aria-invalid={invalid}
  onchange={(e) => commit(e.currentTarget)}
  onkeydown={(e) => {
    // Esc puts back what the file has; on a field not changed it closes the form.
    if (e.key === 'Escape' && e.currentTarget.value !== v.text) {
      e.currentTarget.value = v.text;
      e.stopPropagation();
    }
  }}
/>
{#if own.length && !whole}
  <select value={shownUnit} aria-label="{label}'s unit" onchange={(e) => choose(e.currentTarget.value)}>
    {#each units as u (u)}<option value={u}>{displayUnit(u)}</option>{/each}
    {#each extra as x (x.value)}<option value={x.value}>{x.label}</option>{/each}
  </select>
{/if}

<style>
  .num {
    flex: 1;
    min-width: 0;
    text-align: right;
    font-family: var(--font-mono);
  }
  .num::placeholder {
    font-family: var(--font-ui);
  }
  select {
    width: calc(var(--field) / 2 + var(--s1));
    flex: none;
  }
  [aria-invalid='true'] {
    border-color: var(--error);
  }
</style>
