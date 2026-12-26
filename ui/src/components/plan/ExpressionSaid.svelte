<script lang="ts">
  // What an expression is, under it: one name alone in words, anything more
  // typeset, as reflux read it.
  import type { Reading } from '../../plans.svelte';
  import { typeset } from '../../typeset';
  let { reading }: { reading: Reading | null } = $props();
  const words = $derived(
    reading?.reads && reading.words ? `${reading.words.charAt(0).toUpperCase()}${reading.words.slice(1)}.` : '',
  );
</script>

{#if reading?.reads}
  {#if words}<p class="secondary">{words}</p>
  {:else}<div class="read" use:typeset={reading.latex}></div>{/if}
{/if}

<style>
  p {
    margin: 0;
  }
  .read {
    display: flex;
    align-items: center;
    min-height: var(--row);
    font-size: var(--text-math);
    overflow-x: auto;
    overflow-y: hidden;
  }
  .read :global(math) {
    flex: none;
    width: max-content;
  }
</style>
