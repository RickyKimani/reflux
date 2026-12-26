<script lang="ts">
  // A line of a setup: its fields, what's said of them at the right, a ring
  // while one is still needed, and the button that takes it out.
  import type { Snippet } from 'svelte';
  import Icon from '../Icon.svelte';
  import Need from './Need.svelte';
  let {
    need = false,
    end = '',
    value = false,
    drop = '',
    why = '',
    ondrop,
    children,
  }: {
    need?: boolean;
    /** What's said at the right. */
    end?: string;
    /** It's a value, not a remark. */
    value?: boolean;
    /** What it is, to be taken out: an input. '' for one that can't be. */
    drop?: string;
    /** Why a change of it was refused, under it. */
    why?: string;
    ondrop?: () => void;
    children: Snippet;
  } = $props();
</script>

<div class="line">
  {@render children()}
  <span class="end" class:secondary={!value} class:value>{end}</span>
  <Need {need} />
  <span class="drop">
    {#if drop}
      <button type="button" class="icon" title="Take this {drop} out" onclick={ondrop}>
        <Icon name="close" label="Take this {drop} out" />
      </button>
    {/if}
  </span>
</div>
{#if why}<p role="alert">{why}</p>{/if}

<style>
  .line {
    display: flex;
    align-items: center;
    gap: var(--s2);
    min-height: var(--row);
  }
  .end {
    flex: 1 1 0;
    text-align: right;
    white-space: nowrap;
  }
  .value {
    font-variant-numeric: tabular-nums;
    flex: 0 0 auto;
    min-width: var(--field);
  }
  .drop {
    flex: none;
    width: var(--button);
  }
  p {
    margin: 0;
    color: var(--error);
    overflow-wrap: anywhere;
    user-select: text;
  }
</style>
