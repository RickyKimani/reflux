<script lang="ts">
  // The ring beside what's still to give (docs/ui-design.md's State marks);
  // its place is kept where there's none, so nothing moves as it goes.
  import Mark from '../Mark.svelte';
  let { need }: { need: boolean } = $props();
</script>

<span class="need">
  {#if need}<Mark state="incomplete" word="Needed" />{/if}
</span>

<style>
  .need {
    display: inline-flex;
    align-items: center;
    justify-content: center;
    width: var(--icon);
    flex: none;
  }
</style>
