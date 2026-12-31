<script lang="ts">
  // A plot as a document (D13, step 10): the chart of the points reflux gave
  // (criterion 8), what it shows chosen in its toolbar, Export SVG, PNG and
  // CSV. A unit's profile is the last solve's; an envelope, a binary diagram
  // and a study are runs of their own, traced or run here. A plot older than
  // the text is greyed and marked stale, never hidden.
  import { untrack } from 'svelte';
  import type { App } from '../app.svelte';
  import type { Plot } from '../lib/chart';
  import { componentNames, type Table } from '../lib/basis';
  import { formatDuration } from '../lib/format';
  import {
    binaryName,
    binaryParts,
    binaryPlot,
    choices,
    columnPlot,
    envelopePlot,
    exchangerPlot,
    extractorChoices,
    extractorPlot,
    pipePlot,
    plotTitle,
    profilePlot,
    studyPlot,
    type PlotRef,
  } from '../lib/plots';
  import { outcomeText } from '../lib/runs';
  import { flatten } from '../lib/tree';
  import Chart from './Chart.svelte';
  import Mark from './Mark.svelte';
  let { app, uri, r }: { app: App; uri: string; r: PlotRef } = $props();

  const doc = $derived(app.doc(uri));
  const rows = $derived(flatten(app.tree(doc)));
  const childrenOf = (id: string) => rows.find((n) => n.id === id)?.children.map((n) => n.label) ?? [];
  const feeds = $derived(childrenOf('flowsheet.feeds'));
  const streams = $derived(childrenOf('flowsheet.streams').filter((s) => !feeds.includes(s)));

  // What it shows, chosen here: a profile's quantity, a study's axes, an
  // envelope's stream, a binary diagram's compounds and where it's drawn.
  // (The document is made again for another tab: its first ref is its own.)
  const start = untrack(() => r);
  let choice = $state((choices[start.kind][0]?.id ?? '') as string);
  let stream = $state(start.kind === 'envelope' ? start.name : '');
  const first = binaryParts(start.kind === 'binary' ? start.name : '');
  let a = $state(first?.a ?? '');
  let b = $state(first?.b ?? '');
  let at = $state(first?.at ?? '1 atm');
  let xk = $state(0);
  let yk = $state(-1);
  let compounds = $state<string[]>([]);
  let svg = $state<SVGSVGElement | null>(null);

  $effect(() => {
    if (r.kind === 'envelope' && !stream && feeds[0]) stream = feeds[0];
  });
  $effect(() => {
    if (r.kind !== 'binary' || app.serviceState !== 'ready') return;
    void doc?.version;
    app.service
      .request<{ values: Table | null }>('reflux/values', { textDocument: { uri } })
      .result.then((res) => {
        if (!res.values) return;
        compounds = componentNames(res.values);
        if (!a) a = compounds[0] ?? '';
        if (!b) b = compounds[1] ?? '';
      })
      .catch(() => {});
  });

  // The run behind it, for an envelope, a binary diagram or a study.
  const run = $derived(
    r.kind === 'envelope'
      ? { kind: 'envelope' as const, name: stream }
      : r.kind === 'binary'
        ? { kind: 'binary' as const, name: a && b && a !== b && at.trim() ? binaryName(a, b, at.trim()) : '' }
        : r.kind === 'study'
          ? { kind: 'study' as const, name: r.name }
          : null,
  );
  const outcome = $derived(run ? app.outcome(run.kind, uri, run.name) : undefined);
  const running = $derived(
    !!run && !!app.run && app.run.kind === run.kind && app.run.uri === uri && app.run.name === run.name,
  );
  const solved = $derived(app.solved?.uri === uri ? app.solved : null);
  const version = $derived(run ? outcome?.version : solved?.version);
  const stale = $derived(version !== undefined && !!doc && version !== doc.version);

  // A study's inputs come first in its table, then its outputs.
  const inputs = $derived(Array.isArray(outcome?.report?.inputs) ? outcome.report.inputs.length : 0);
  const studyTable = $derived(outcome?.tables.find((t) => t.name === 'points'));
  $effect(() => {
    if (studyTable && yk < inputs) yk = inputs;
  });

  // An extractor's are its components, known once it's solved.
  const shows = $derived(r.kind === 'extractor' ? extractorChoices(solved?.tables ?? [], r.name) : choices[r.kind]);
  $effect(() => {
    if (shows.length && !shows.some((c) => c.id === choice)) choice = shows[0]?.id ?? '';
  });
  const plot: Plot | null = $derived.by(() => {
    const tables = run ? (outcome?.tables ?? []) : (solved?.tables ?? []);
    switch (r.kind) {
      case 'envelope':
        return envelopePlot(tables, stream);
      case 'binary': {
        const kind = outcome?.report?.kind === 'pxy' ? 'pxy' : 'txy';
        return binaryPlot(tables, kind, a, b);
      }
      case 'profile':
        return profilePlot(tables, r.name, choice);
      case 'column':
        return columnPlot(tables, r.name, choice);
      case 'exchanger':
        return exchangerPlot(tables, r.name);
      case 'extractor':
        return extractorPlot(tables, r.name, choice);
      case 'pipe':
        return pipePlot(tables, r.name, choice);
      case 'study':
        return studyTable ? studyPlot(studyTable, inputs, xk, yk) : null;
    }
  });
  const ready = $derived(app.serviceState === 'ready' && !app.running);
  const go = () => {
    if (run?.kind === 'study') void app.runPlan('study', uri, run.name);
    else if (run && run.name) void app.runNamed(run.kind, uri, run.name);
  };
  // An envelope or a binary diagram is traced when first shown: milliseconds.
  $effect(() => {
    if ((r.kind === 'envelope' || r.kind === 'binary') && run?.name && !outcome && ready && !app.busy) go();
  });
  const file = $derived((doc?.name ?? 'plot').replace(/\.toml$/i, ''));
  const suggested = $derived(`${file} ${plot?.title || plotTitle(r)}`.replace(/[\\/:*?"<>|]/g, ' '));
</script>

<div class="plotdoc">
  <div class="head" role="toolbar" aria-label={plotTitle(r)}>
    {#if r.kind === 'envelope'}
      <label>
        Stream <select bind:value={stream}>
          {#each [...feeds, ...streams] as s (s)}<option value={s}>{s}</option>{/each}
        </select>
      </label>
    {:else if r.kind === 'binary'}
      <label>
        A <select bind:value={a}>
          {#each compounds as c (c)}<option value={c}>{c}</option>{/each}
        </select>
      </label>
      <label>
        B <select bind:value={b}>
          {#each compounds as c (c)}<option value={c}>{c}</option>{/each}
        </select>
      </label>
      <label title="T–x–y at a pressure, P–x–y at a temperature">
        at <input autocomplete="off" class="at" bind:value={at} spellcheck="false" />
      </label>
    {:else if r.kind === 'study' && studyTable}
      <label>
        Against <select bind:value={xk}>
          {#each studyTable.columns.slice(0, inputs) as c, k (k)}<option value={k}>{c.name}</option>{/each}
        </select>
      </label>
      <label>
        Plot <select bind:value={yk}>
          {#each studyTable.columns.slice(inputs) as c, k (k)}<option value={k + inputs}>{c.name}</option>{/each}
        </select>
      </label>
    {:else if shows.length}
      <label>
        Show <select bind:value={choice}>
          {#each shows as c (c.id)}<option value={c.id}>{c.label}</option>{/each}
        </select>
      </label>
    {/if}
    {#if run}
      {#if running}
        <button class="push default" onclick={() => app.stop()}>Stop</button>
      {:else}
        <button
          class="push default"
          disabled={!ready || !run.name || (r.kind === 'binary' && (a === b || !at.trim()))}
          onclick={go}
        >
          {r.kind === 'study' ? 'Run' : 'Trace'}
        </button>
      {/if}
    {/if}
    <span class="status" role="status">
      {#if running}
        Tracing…
      {:else if run && outcome}
        <Mark state={stale ? 'unsolved' : outcome.status === 'done' ? 'solved' : 'failed'} />
        {outcomeText(run.kind, outcome.status, outcome.report, outcome.message)}
        <span class="secondary">{`· ${formatDuration(outcome.ms)}${stale ? ' · stale' : ''}`}</span>
      {:else if !run && solved && stale}
        <span class="secondary">The text changed since this solve · stale</span>
      {/if}
    </span>
    <span class="grow"></span>
    <button disabled={!plot || !svg} onclick={() => plot && void app.exportPlot(svg, plot, 'svg', suggested)}>
      Export SVG…
    </button>
    <button disabled={!plot || !svg} onclick={() => plot && void app.exportPlot(svg, plot, 'png', suggested)}>
      Export PNG…
    </button>
    <button
      disabled={!plot}
      title="Every point plotted, every digit"
      onclick={() => plot && void app.exportPlot(svg, plot, 'csv', suggested)}
    >
      Export CSV…
    </button>
  </div>
  <div class="body">
    {#if plot}
      <Chart {plot} {stale} bind:svg />
    {:else if run && outcome?.status === 'failed'}
      <p class="secondary">Nothing to plot: {outcome.message || 'the run failed.'}</p>
    {:else if run}
      <p class="secondary">{r.kind === 'study' ? 'Run the study to plot its points.' : 'Not traced yet.'}</p>
    {:else if !solved || solved.status !== 'solved'}
      <p class="secondary">
        Solve the flowsheet to see {r.name}'s profile.
        <button class="push" disabled={!ready || !doc} onclick={() => void app.solve(doc)}>Solve</button>
      </p>
    {:else}
      <p class="secondary">The last solve has no profile for {r.name}.</p>
    {/if}
  </div>
</div>

<style>
  .plotdoc {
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
    white-space: nowrap;
    overflow-x: auto;
  }
  label {
    display: flex;
    align-items: center;
    gap: var(--s1);
    color: var(--text-2);
  }
  .at {
    width: calc(var(--s6) * 4);
  }
  .head > :global(button),
  .head > label {
    flex: none;
  }
  .status {
    flex: 0 1 auto;
    min-width: 0;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .status :global(svg) {
    vertical-align: middle;
  }
  .grow {
    flex: 1;
  }
  .body {
    flex: 1;
    min-height: var(--plot);
    display: flex;
    flex-direction: column;
    padding: var(--s2);
  }
  .body > p {
    margin: 0;
    padding: var(--s2);
  }
</style>
