<script lang="ts" generics="T extends object, K extends keyof T">
  // A range's two ends, in one unit between them; a file that gives them in
  // two shows both, and keeps them.
  import type { Input } from '../../lib/planform';
  import { inputUnits, withAmount, withUnit, type Amount } from '../../lib/planform';
  import { displayUnit } from '../../lib/format';
  import { isNumeric } from '../../lib/unitform';
  import type { Plans } from '../../plans.svelte';
  import AmountInput from './AmountInput.svelte';
  let {
    plans,
    of,
    input,
    ends,
    words,
    labels,
    hint = '',
    at,
    invalid = '',
    onchange,
  }: {
    plans: Plans;
    of: T;
    input: Input | null;
    ends: readonly [K, K, ...K[]];
    /** What's written before each. */
    words: readonly [string, string];
    labels: readonly [string, string];
    /** What's said in one left empty, where it may be. */
    hint?: string;
    /** Its line's own field name: `vary.0`. */
    at: string;
    /** The field refused, by its name. */
    invalid?: string;
    onchange: (to: (d: T) => T) => void;
  } = $props();
  const units = $derived(inputUnits(input, plans.units, plans.app.unitChoices));
  const amount = (k: K) => of[k] as Amount;
  const one = $derived(
    displayUnit(amount(ends[0]).unit) === displayUnit(amount(ends[1]).unit) &&
      [ends[0], ends[1]].every((k) => amount(k).text === '' || isNumeric(amount(k).text)),
  );
</script>

{#each [0, 1] as const as i (i)}
  {@const k = ends[i]}
  <span>{words[i]}</span>
  <AmountInput
    amount={amount(k)}
    {units}
    label={labels[i]}
    {hint}
    at="{at}.{String(k)}"
    size="line"
    bare={i === 0 && one}
    invalid={invalid === `${at}.${String(k)}`}
    onnumber={(a) => onchange((d) => withAmount(d, ends, k, a))}
    onunit={(u) => onchange((d) => withUnit(d, ends, k, u))}
  />
{/each}
