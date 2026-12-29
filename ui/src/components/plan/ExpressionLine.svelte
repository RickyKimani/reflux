<script lang="ts">
  // An expression in a setup's line: its value at the last solve at the
  // right, and under it why it doesn't read, or, while it's the one being
  // worked on, what it is.
  import type { Snippet } from 'svelte';
  import type { Plans } from '../../plans.svelte';
  import { displayUnit, formatNumber } from '../../lib/format';
  import { pointer } from '../../lib/pointer';
  import ExpressionField from './ExpressionField.svelte';
  import ExpressionSaid from './ExpressionSaid.svelte';
  import SetupLine from './SetupLine.svelte';
  let {
    plans,
    text,
    at,
    label,
    need,
    drop = '',
    why = '',
    met = null,
    inset = '',
    on = $bindable(''),
    ondrop,
    onwrite,
    before,
    after,
  }: {
    plans: Plans;
    text: string;
    at: string;
    label: string;
    need: boolean;
    drop?: string;
    /** Why the file refused it; what the service says of it alone goes first. */
    why?: string;
    /** Whether the last solve meets it, for a constraint. */
    met?: boolean | null;
    /** What's before the field, for what's said of it to be under it. */
    inset?: '' | 'name' | 'goal' | 'tick';
    /** The one being worked on, of all in the setup. */
    on?: string;
    ondrop?: () => void;
    onwrite: (text: string, units: string[] | null) => unknown;
    before?: Snippet;
    after?: Snippet<[units: string[]]>;
  } = $props();
  const reading = $derived(text.trim() ? plans.reading(text) : null);
  const now = $derived.by(() => {
    if (!reading?.reads || reading.shown.value === null) return '';
    const v = formatNumber(reading.shown.value, plans.app.settings.figures);
    const said = [v, displayUnit(reading.shown.unit)].filter(Boolean).join(' ');
    return met === null ? said : `${said}, ${met ? 'met' : 'not met'}`;
  });
  const unread = $derived(reading && !reading.reads ? reading.why : '');
  /** Said of one line at a time; its line moves nothing while a button is down. */
  async function working() {
    await pointer.released();
    on = at;
  }
</script>

<SetupLine {need} end={now} value {drop} {ondrop} why={unread || why}>
  {@render before?.()}
  <ExpressionField
    {plans}
    value={text}
    {at}
    {label}
    invalid={!!unread || !!why}
    onfocus={() => void working()}
    {onwrite}
  />
  {@render after?.(reading?.reads ? reading.units : [])}
</SetupLine>
{#if on === at && !unread && !why && text.trim()}
  <div class={inset}><ExpressionSaid {reading} /></div>
{/if}

<style>
  .name {
    padding-left: calc(var(--sections) + var(--s2));
  }
  .goal {
    padding-left: var(--field);
  }
  .tick {
    padding-left: calc(var(--s4) + var(--s2));
  }
</style>
