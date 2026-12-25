<script lang="ts">
  // The start page (File › Start page, and a window with nothing open): a new
  // flowsheet, open, and the recent flowsheets, each with its folder, when it
  // was last opened, its model and its counts (the owner's notes, approved on
  // 2026-12-21). Information first: no picture. With it in front the
  // flowsheet's panes stand aside (App.svelte).
  import type { App } from '../app.svelte';
  import { baseName } from '../lib/uri';
  import { folderOf, whenOpened } from '../lib/recent';
  import Icon from './Icon.svelte';
  let { app }: { app: App } = $props();

  // Each recent file summarised once the service can, one at a time.
  $effect(() => {
    if (app.serviceState !== 'ready') return;
    const paths = [...app.settings.recent];
    void (async () => {
      for (const p of paths) await app.summarise(p);
    })();
  });
  const now = Date.now();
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
  {#if app.settings.recent.length}
    <table class="recent" aria-label="Recent flowsheets">
      <thead>
        <tr>
          <th>Name</th><th>Folder</th><th>Opened</th><th>Model</th><th class="n">Components</th><th class="n">
            Feeds
          </th><th class="n">Units</th>
        </tr>
      </thead>
      <tbody>
        {#each app.settings.recent as p (p)}
          {@const s = app.summaries[p]}
          <tr>
            <td>
              <button class="name" onclick={() => app.openPath(p)} title={p}>
                <Icon name="file" /><span>{baseName(p)}</span>
              </button>
            </td>
            <td class="secondary folder" title={folderOf(p)}>{folderOf(p)}</td>
            <td class="secondary">{whenOpened(app.settings.opened[p], now)}</td>
            {#if !s}
              <td class="secondary" colspan="4">{app.serviceState === 'ready' ? 'Reading…' : ''}</td>
            {:else if 'why' in s}
              <td class="secondary" colspan="4">{s.why}</td>
            {:else}
              <td>{s.model || 'No model'}</td>
              <td class="n">{s.components}</td>
              <td class="n">{s.feeds}</td>
              <td class="n">{s.units}</td>
            {/if}
          </tr>
        {/each}
      </tbody>
    </table>
  {:else}
    <p class="secondary none">No files opened yet.</p>
  {/if}
</div>

<style>
  /* Wider than the settings' measure: the recent table has seven columns. */
  .page {
    overflow: auto;
    padding: var(--s6);
    max-width: calc(1.5 * var(--page));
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
  .grow {
    flex: 1;
  }
  .recent {
    width: 100%;
    border-collapse: collapse;
    border-top: var(--line) solid var(--rule);
  }
  .recent th,
  .recent td {
    height: var(--row);
    padding: 0 var(--s2);
    text-align: left;
    white-space: nowrap;
    border-bottom: var(--line) solid var(--rule);
  }
  .recent th {
    font-weight: 600;
    color: var(--text-2);
  }
  .recent .n {
    text-align: right;
    font-variant-numeric: tabular-nums;
  }
  .recent tbody tr:hover {
    background: var(--bg-hover);
  }
  .folder {
    max-width: calc(2 * var(--overlay) / 3);
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .name {
    gap: var(--s2);
    padding: 0;
    height: var(--row);
    border-radius: 0;
  }
  .none {
    padding: var(--s1) var(--s2);
    margin: 0;
  }
</style>
