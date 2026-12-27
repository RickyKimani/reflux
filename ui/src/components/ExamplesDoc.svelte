<script lang="ts">
  // Help › Examples, and the start page's All examples… (M15's step 9): every
  // example that ships, by level, the easiest first.
  import type { App } from '../app.svelte';
  import { aboutExamples, byLevel } from '../lib/examples';
  import { acrossOf, namesFit } from '../lib/sketch';
  import ExampleCells from './ExampleCells.svelte';
  import PhaseKey from './PhaseKey.svelte';
  let { app }: { app: App } = $props();
  let width = $state(0);
  const across = $derived(acrossOf(width));
</script>

<div class="page">
  <div class="inner" bind:clientWidth={width}>
    <div class="head">
      <h1>Examples</h1>
      <PhaseKey />
    </div>
    <p>{aboutExamples}</p>
    {#if width}{#each byLevel() as l (l.level)}
        <h2>{l.level}</h2>
        <ExampleCells {app} list={l.examples} {across} names={namesFit(width, across)} level={false} />
      {/each}{/if}
  </div>
</div>

<style>
  .page {
    height: 100%;
    overflow: auto;
    padding: var(--s4) var(--s6) var(--s6);
    background: var(--bg);
  }
  .head {
    display: flex;
    align-items: center;
    justify-content: space-between;
    min-height: var(--row);
  }
  h1,
  h2 {
    font-size: var(--text-md);
    font-weight: 600;
    margin: 0;
  }
  h2 {
    margin: var(--s6) 0 var(--s2);
  }
  p {
    margin: var(--s1) 0 0;
    color: var(--text-2);
  }
</style>
