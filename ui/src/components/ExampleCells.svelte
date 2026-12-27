<script lang="ts">
  // Examples on a sheet, `across` to a row: each drawn, its title, its level
  // and what it shows; clicked, a copy of it opens (M15's step 9). Under one
  // that has a lesson, the lesson, which opens in the browser.
  import type { App } from '../app.svelte';
  import type { Example } from '../lib/examples';
  import Sketch from './Sketch.svelte';
  let {
    app,
    list,
    across,
    names,
    level = true,
  }: { app: App; list: Example[]; across: number; names: boolean; level?: boolean } = $props();
</script>

<div class="drawings" style:grid-template-columns="repeat({across}, minmax(0, 1fr))">
  {#each list as e (e.file)}
    <div class="cell">
      <button class="opens" onclick={() => app.openExample(e)}>
        <Sketch sheet={e.sheet} phases={e.phases} {names} />
        <span class="words">
          <span>
            <b>{e.title}</b>{#if level}<span class="end">{e.level}</span>{/if}
          </span>
          <span class="dim about">{e.about}</span>
        </span>
      </button>
      {#if e.lesson}
        <span class="lesson">
          <button
            class="words-only"
            aria-label="Lesson: {e.title}"
            title="Opens in your browser: how to build it, why it works, and the sums by hand"
            onclick={() => app.openLesson(e)}
          >
            Lesson
          </button>
        </span>
      {/if}
    </div>
  {/each}
</div>
