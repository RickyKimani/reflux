<script lang="ts">
  // A study's, optimisation's or fit's document (step 9): Run and Stop, what
  // its last run did and how long it took, its tables in the session's units,
  // Copy and Export CSV (the command's own --csv), and its table in the text.
  // A result older than the text is greyed and marked stale, never hidden.
  // A study's and an optimisation's setup is at its top (M15's D7), and an
  // optimum can be put in the flowsheet (D19).
  import type { App } from '../app.svelte';
  import { displayUnit, formatDuration, formatNumber } from '../lib/format';
  import { flatten } from '../lib/tree';
  import { csvName, csvRows, outcomeText, pointNotes, runTitle, tsv } from '../lib/runs';
  import { useOps } from '../lib/planform';
  import ResultGrid from './ResultGrid.svelte';
  import Mark from './Mark.svelte';
  import PlanSetup from './plan/PlanSetup.svelte';
  let { app, kind, uri, name }: { app: App; kind: 'study' | 'optimize' | 'fit'; uri: string; name: string } = $props();

  /** What's typed of it, a study or an optimisation; a fit has no form yet. */
  const edit = $derived(kind === 'fit' ? null : app.plansOf(uri).of(kind, name));
  const needed = $derived(edit?.needs.length ? edit.needs : null);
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
  /** An optimum, input by input, in SI as the report has it; none from a run that failed. */
  const optimum = $derived(
    kind === 'optimize' && outcome?.status === 'done' && Array.isArray(outcome.report?.inputs)
      ? (outcome.report.inputs as { key: string; value: number }[]).map((i) => ({ key: i.key, value: i.value }))
      : [],
  );
  /** The version of the text the optimum was put in, and what it was, in words. */
  let used = $state.raw<{ version: number; words: string } | null>(null);
  let refused = $state('');
  async function use() {
    // As its table shows them: the last row of each input's column.
    const t = outcome?.tables.find((x) => x.name === 'inputs');
    const at = t?.rows.find((r) => r.label === 'optimum')?.values ?? [];
    const words = at.map((v, i) =>
      [
        typeof v === 'number' ? formatNumber(v, app.settings.figures) : String(v),
        displayUnit(t?.columns[i]?.unit ?? ''),
      ]
        .filter((x) => x && x !== '1')
        .join(' '),
    );
    const r = await app.editText(uri, useOps(optimum));
    refused = r.ok ? '' : r.why;
    if (r.ok && doc) used = { version: doc.version, words: words.join(' and ') };
  }
  const file = $derived(doc?.path ?? doc?.name ?? name);
  /** Its table's line in the text; none before it's in the file. */
  const line = $derived(row?.target && 'line' in row.target ? row.target.line : null);
  const show = () => {
    if (line === null) return;
    app.show({ kind: 'text', uri });
    app.revealAt(uri, line, 0);
  };
</script>

<div class="run">
  <div class="head" role="toolbar" aria-label={runTitle(kind, name)}>
    {#if running}
      <button class="push default" onclick={() => app.stop()}>Stop</button>
    {:else}
      <button
        class="push default"
        title={needed ? 'Go to what’s still needed' : 'Run (Ctrl+F5)'}
        disabled={app.running || app.serviceState !== 'ready' || !row || (row.state === 'error' && !edit?.waiting)}
        onclick={() => void (kind === 'fit' ? app.runNamed(kind, uri, name) : app.runPlan(kind, uri, name))}
      >
        Run
      </button>
    {/if}
    <span class="status" role="status">
      {#if running && app.run}
        {app.run.total ? `${app.run.done} of ${app.run.total} points…` : 'Running…'}
      {:else if edit?.waiting && (needed || edit.refused)}
        <Mark state="incomplete" word="Needed" />
        <span class="secondary">
          {needed ? 'Needed before it can run.' : 'To put right before it can run.'}
          {edit.isNew ? 'It isn’t in the file yet.' : 'The file has it as it was.'}
        </span>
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
    {#if kind === 'study'}
      <button disabled={line === null} onclick={() => app.showPlot(uri, { kind: 'study', name })}>Plot</button>
    {/if}
    <button disabled={line === null} onclick={show}>Show in text</button>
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
  <div class="body">
    {#if edit && (row || edit.shown)}<PlanSetup {app} {edit} />{/if}
    {#if outcome}
      {#each outcome.tables as t (t.name)}
        <h3 class="label" class:first={edit && t === outcome.tables[0]}>{t.name}</h3>
        <div class:stale>
          <ResultGrid table={t} figures={app.settings.figures} notes={t.name === 'points' ? notes : []} />
        </div>
        {#if t.name === 'inputs' && optimum.length}
          <div class="use">
            <button class="push" disabled={stale || app.running} onclick={() => void use()}>Use these values</button>
            {#if refused}<span class="why" role="alert">{refused}</span>
            {:else}
              <span class="secondary" role="status">
                {used && used.version === doc?.version
                  ? `The flowsheet has them: ${used.words}.`
                  : stale
                    ? 'The text has changed since: run it again first.'
                    : 'Puts the optimum in the flowsheet, as one change.'}
              </span>
            {/if}
          </div>
        {/if}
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
  .stale :global(td) {
    color: var(--text-3);
  }
  h3 {
    margin: 0;
    padding: var(--s4) var(--s2) var(--s1);
  }
  /* A rule between what's asked and what came of it. */
  h3.first {
    border-top: var(--line) solid var(--rule);
  }
  .use {
    display: flex;
    align-items: center;
    gap: var(--s3);
    padding: var(--s3) var(--s2) 0;
  }
  .why {
    color: var(--error);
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
