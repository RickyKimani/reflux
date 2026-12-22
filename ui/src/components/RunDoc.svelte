<script lang="ts">
  // A study's, optimisation's or fit's document (step 9): Run and Stop, what
  // its last run did and how long it took, its tables in the session's units,
  // Copy and Export CSV (the command's own --csv), and its table in the text.
  // A result older than the text is greyed and marked stale, never hidden.
  import type { App } from '../app.svelte';
  import { formatDuration } from '../lib/format';
  import { flatten } from '../lib/tree';
  import { csvName, csvRows, outcomeText, pointNotes, runTitle, tsv } from '../lib/runs';
  import ResultGrid from './ResultGrid.svelte';
  import Mark from './Mark.svelte';
  let { app, kind, uri, name }: { app: App; kind: 'study' | 'optimize' | 'fit'; uri: string; name: string } = $props();

  const doc = $derived(app.doc(uri));
  const outcome = $derived(app.outcome(kind, uri, name));
  const running = $derived(!!app.run && app.run.kind === kind && app.run.uri === uri && app.run.name === name);
  const stale = $derived(!!outcome && !!doc && outcome.version !== doc.version);
  const row = $derived(
    flatten(app.tree(doc)).find(
      (n) => n.target && 'run' in n.target && n.target.run === kind && n.target.name === name,
    ),
  );
  const notes = $derived(kind === 'study' ? pointNotes(outcome?.report ?? null) : []);
  const section = $derived(
    kind === 'fit' && typeof outcome?.report?.section === 'string' ? outcome.report.section : '',
  );
  const file = $derived(doc?.path ?? doc?.name ?? name);
  const show = () => {
    if (row?.target && 'line' in row.target) {
      app.show({ kind: 'text', uri });
      app.revealAt(uri, row.target.line, 0);
    }
  };
</script>

<div class="run">
  <div class="head" role="toolbar" aria-label={runTitle(kind, name)}>
    {#if running}
      <button class="primary" onclick={() => app.stop()}>Stop</button>
    {:else}
      <button
        class="primary"
        title="Run (Ctrl+F5)"
        disabled={!!app.run || app.serviceState !== 'ready' || !row || row.state === 'error'}
        onclick={() => void app.runNamed(kind, uri, name)}
      >
        Run
      </button>
    {/if}
    <span class="status" role="status">
      {#if running && app.run}
        {app.run.total ? `${app.run.done} of ${app.run.total} points…` : 'Running…'}
      {:else if outcome}
        <Mark state={stale ? 'unsolved' : outcome.status === 'done' ? 'solved' : 'failed'} />
        {outcomeText(kind, outcome.status, outcome.report, outcome.message)}
        <span class="secondary">
          · {formatDuration(outcome.ms)}{stale ? ' · stale' : ''}
        </span>
      {:else if !row}
        <span class="secondary">The file has no {runTitle(kind, name).toLowerCase()}.</span>
      {:else}
        <span class="secondary">Not run yet.</span>
      {/if}
    </span>
    <span class="grow"></span>
    <button disabled={!row} onclick={show}>Show in text</button>
    <button
      disabled={!outcome?.csv}
      title="Every row, every value as the report has it"
      onclick={() => outcome?.csv && void app.copy(tsv(csvRows(outcome.csv, null)))}
    >
      Copy
    </button>
    <button
      disabled={!outcome?.csv}
      title="The run's CSV, as the command's --csv writes it"
      onclick={() => outcome?.csv && void app.exportCsv(outcome.csv, csvName(file, name))}
    >
      Export CSV…
    </button>
  </div>
  <div class="body" class:stale>
    {#if outcome}
      {#each outcome.tables as t (t.name)}
        <h3 class="label">{t.name}</h3>
        <ResultGrid table={t} figures={app.settings.figures} notes={t.name === 'points' ? notes : []} />
      {/each}
      {#if section}
        <h3 class="label">As the file writes them</h3>
        <div class="section">
          <pre class="mono">{section}</pre>
          <button onclick={() => void app.copy(section)}>Copy</button>
        </div>
      {/if}
    {/if}
  </div>
</div>

<style>
  .run {
    display: flex;
    flex-direction: column;
    height: 100%;
    min-height: 0;
  }
  .head {
    display: flex;
    align-items: center;
    gap: var(--s2);
    flex: none;
    height: var(--bar);
    padding: 0 var(--s2);
    border-bottom: var(--line) solid var(--rule);
    background: var(--bg-chrome);
  }
  .primary {
    padding: 0 var(--s3);
    border-color: var(--rule-strong);
    background: var(--bg);
  }
  .status {
    display: flex;
    align-items: center;
    gap: var(--s1);
    min-width: 0;
    overflow: hidden;
    white-space: nowrap;
    text-overflow: ellipsis;
  }
  .grow {
    flex: 1;
  }
  .body {
    flex: 1;
    overflow: auto;
    padding-bottom: var(--s4);
  }
  .body.stale :global(td) {
    color: var(--text-3);
  }
  h3 {
    margin: 0;
    padding: var(--s4) var(--s2) var(--s1);
  }
  .section {
    display: flex;
    align-items: flex-start;
    gap: var(--s2);
    padding: 0 var(--s2);
  }
  pre {
    margin: 0;
    padding: var(--s2);
    background: var(--bg-sunken);
    border: var(--line) solid var(--rule);
    border-radius: var(--radius);
    font-size: var(--text-md);
  }
</style>
