<script lang="ts">
  // What the small drawings' colours say: a stream's phase as it was last solved.
  const key = [
    ['vapour', 'vapour'],
    ['liquid', 'liquid'],
    ['both', 'both'],
    ['none', 'no flow'],
  ] as const;
</script>

<span class="key">
  {#each key as [phase, word] (phase)}
    <span>
      <svg width="18" height="2" aria-hidden="true">
        <path class={phase} d="M0 1H18" />
        {#if phase === 'both'}<path class="over" d="M0 1H18" />{/if}
      </svg>{word}
    </span>
  {/each}
</span>

<style>
  .key {
    display: flex;
    gap: var(--s3);
    font-size: var(--text-xs);
    color: var(--text-2);
    white-space: nowrap;
  }
  .key span {
    display: flex;
    align-items: center;
    gap: var(--s1);
  }
  path {
    stroke-width: var(--rule-2);
  }
  .vapour,
  .both {
    stroke: var(--vapour);
  }
  .liquid,
  .over {
    stroke: var(--liquid);
  }
  .over {
    stroke-dasharray: 5 5;
  }
  .none {
    stroke: var(--text-3);
  }
</style>
