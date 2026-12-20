<script lang="ts" module>
  import type { State } from '../lib/tree';
  /** Each state's word, beside its mark or on hover. */
  export const words: Record<State, string> = {
    complete: 'Complete',
    solved: 'Solved',
    unsolved: 'Not solved',
    incomplete: 'Incomplete',
    warning: 'Warning',
    error: 'Error',
    failed: 'Failed',
  };
</script>

<script lang="ts">
  // A state mark (docs/ui-design.md's Components): a filled dot, a hollow ring,
  // a triangle, a square; each in its colour and named for a screen reader and
  // on hover, so a state is never colour alone. Complete has none.
  let { state, why = '' }: { state: State; why?: string } = $props();
</script>

{#if state !== 'complete'}
  <svg class="mk {state}" viewBox="0 0 8 8" role="img" aria-label={words[state]}>
    <title>{why ? `${words[state]}: ${why}` : words[state]}</title>
    {#if state === 'solved'}<circle cx="4" cy="4" r="3.5" />
    {:else if state === 'unsolved' || state === 'incomplete'}<circle cx="4" cy="4" r="3" class="ring" />
    {:else if state === 'warning'}<path d="M4 0.5l3.5 7h-7z" />
    {:else}<rect x="0.5" y="0.5" width="7" height="7" />{/if}
  </svg>
{:else}
  <span class="none" aria-hidden="true"></span>
{/if}

<style>
  .mk,
  .none {
    width: var(--mark);
    height: var(--mark);
    flex: none;
    display: inline-block;
  }
  .solved {
    fill: var(--ok);
  }
  .unsolved,
  .incomplete {
    fill: none;
    stroke: var(--unsolved);
  }
  .ring {
    stroke-width: 1;
  }
  .warning {
    fill: var(--warn);
  }
  .error,
  .failed {
    fill: var(--error);
  }
</style>
