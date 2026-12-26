<script lang="ts">
  // A part of a setup that folds away, and what it holds in a line while it's closed.
  import Icon from '../Icon.svelte';
  let { label, sum = '', open, onturn }: { label: string; sum?: string; open: boolean; onturn: () => void } = $props();
</script>

<button type="button" class="fold label" aria-expanded={open} onclick={onturn}>
  <span class="turn" class:open><Icon name="right" /></span>{label}{#if sum}<span class="sum">{sum}</span>{/if}
</button>

<style>
  .fold {
    justify-content: flex-start;
    height: var(--row);
    padding: 0;
    gap: var(--s1);
    min-width: 0;
  }
  .fold:hover {
    background: none;
    color: var(--text);
  }
  .turn {
    display: inline-flex;
  }
  .turn.open {
    transform: rotate(90deg);
  }
  .sum {
    margin-left: var(--s2);
    font-weight: 400;
    text-transform: none;
    letter-spacing: 0;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
</style>
