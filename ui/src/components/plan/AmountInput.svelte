<script lang="ts">
  // A number of a draft's and the unit it's in. One typed with a unit of its
  // own has that; another unit chosen is what the number is now in, never a
  // number converted behind its user's back.
  import type { Amount } from '../../lib/planform';
  import { displayUnit } from '../../lib/format';
  import { isNumeric, shownQuantity } from '../../lib/unitform';
  let {
    amount,
    units,
    label,
    at,
    id = undefined,
    hint = '',
    invalid = false,
    size = '',
    bare = false,
    onnumber,
    onunit,
  }: {
    amount: Amount;
    /** What it may be in, the session's first; none for a plain number. */
    units: readonly string[];
    label: string;
    at: string;
    id?: string;
    hint?: string;
    invalid?: boolean;
    /** Its width in a line: a few digits, a start, a list's. */
    size?: '' | 'line' | 'few' | 'start' | 'list';
    /** Its unit is shown elsewhere: the other end's of its range. */
    bare?: boolean;
    onnumber: (a: Amount) => void;
    onunit: (unit: string) => void;
  } = $props();
  /** An expression has its units in it: no unit beside it. */
  const whole = $derived(size !== 'list' && amount.text !== '' && amount.unit === '' && !isNumeric(amount.text));
  const unit = $derived(units.find((u) => displayUnit(u) === displayUnit(amount.unit)) ?? units[0] ?? '');
  function commit(typed: string) {
    if (typed === amount.text) return;
    const own = shownQuantity(typed);
    if (size === 'list' || typed === '') onnumber({ text: typed, unit: amount.unit });
    else if (own.unit) onnumber(own);
    else onnumber({ text: typed, unit: isNumeric(typed) ? amount.unit || unit : '' });
  }
</script>

<input
  {id}
  class="num {size}"
  data-at={at}
  autocomplete="off"
  spellcheck="false"
  value={amount.text}
  placeholder={hint}
  aria-label={label}
  aria-invalid={invalid}
  onchange={(e) => commit(e.currentTarget.value.trim())}
/>
{#if units.length && !whole && !bare}
  <select value={unit} aria-label="{label}’s unit" onchange={(e) => onunit(e.currentTarget.value)}>
    {#each units as u (u)}<option value={u}>{displayUnit(u) || 'none'}</option>{/each}
  </select>
{/if}

<style>
  .num {
    flex: 1 1 0;
    min-width: 0;
    text-align: right;
    font-family: var(--font-mono);
  }
  .num::placeholder {
    font-family: var(--font-ui);
  }
  .num.line {
    flex: 0 1 calc(var(--field) / 2);
  }
  .num.few {
    flex: 0 1 calc(var(--field) / 3);
  }
  .num.start {
    flex: 0 1 calc(var(--field) * 0.64);
  }
  select {
    /* As wide as the unit it shows, at least: "kmol/h" cut short read as another. */
    field-sizing: content;
    min-width: calc(var(--field) / 2 + var(--s1));
    flex: none;
  }
  [aria-invalid='true'] {
    border-color: var(--error);
  }
</style>
