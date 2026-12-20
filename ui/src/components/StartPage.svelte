<script lang="ts">
  // The start page (File › Start page, and a window with nothing open): a new
  // flowsheet, open, and the recent files. Information first: no picture.
  import type { App } from '../app.svelte';
  import { baseName } from '../lib/uri';
  import Icon from './Icon.svelte';
  let { app }: { app: App } = $props();
</script>

<div class="page">
  <h1>reflux {app.version}</h1>
  <p class="secondary">
    A steady-state process simulator. The file is the model: its text, its diagram and its forms are one.
  </p>
  <div class="label">Start</div>
  <div class="list">
    <button class="item" onclick={() => app.newFlowsheet()}>
      <Icon name="new" /><span>New flowsheet</span><span class="grow"></span><span class="secondary">Ctrl+N</span>
    </button>
    <button class="item" onclick={() => app.openDialog()}>
      <Icon name="open" /><span>Open…</span><span class="grow"></span><span class="secondary">Ctrl+O</span>
    </button>
  </div>
  <div class="label">Recent</div>
  <div class="list">
    {#each app.settings.recent as p (p)}
      <button class="item" onclick={() => app.openPath(p)} title={p}>
        <Icon name="file" /><span>{baseName(p)}</span><span class="secondary path">{p}</span>
      </button>
    {:else}
      <p class="secondary none">No files opened yet.</p>
    {/each}
  </div>
</div>

<style>
  .page {
    overflow: auto;
    padding: var(--s6);
    max-width: var(--page);
  }
  h1 {
    font-size: var(--text-md);
    font-weight: 600;
    margin: 0 0 var(--s1);
  }
  p {
    margin: 0 0 var(--s6);
  }
  .label {
    margin: var(--s4) 0 var(--s1);
  }
  .list {
    display: flex;
    flex-direction: column;
    border-top: var(--line) solid var(--rule);
  }
  .item {
    height: var(--row);
    justify-content: flex-start;
    gap: var(--s2);
    border-radius: 0;
    border-bottom: var(--line) solid var(--rule);
    padding: 0 var(--s2);
  }
  .path {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    margin-left: var(--s2);
  }
  .grow {
    flex: 1;
  }
  .none {
    padding: var(--s1) var(--s2);
    margin: 0;
  }
</style>
