<script lang="ts">
  // The results' tabs: Streams, Messages, Convergence, Plots (step 9). The
  // stream table shows the groups and streams chosen, in the session's units;
  // Copy and Export give the solve's own --csv (criterion 7): Copy the
  // streams shown, as tab-separated cells, Export the whole file. A result
  // older than the text is greyed, never hidden.
  import type { App, ResultsTab } from '../app.svelte';
  import { counted, displayUnit, formatFraction, formatNumber, noValue, scientific } from '../lib/format';
  import { csvName, csvRows, iterated, largest, momentCsv, streamGroups, streamTable, tsv } from '../lib/runs';
  import { tablesAt } from '../lib/moments';
  import { finishedBy } from '../lib/solver';
  import Mark from './Mark.svelte';
  import type { Severity } from '../lib/problems';
  import Icon from './Icon.svelte';
  import Chart from './Chart.svelte';
  import { columnPlot, exchangerPlot, extractorPlot, pipePlot, plotsFor, plotTitle, profilePlot } from '../lib/plots';
  import { flatten } from '../lib/tree';
  let { app }: { app: App } = $props();

  const problems = $derived(app.problems);
  const doc = $derived(app.current);
  const solved = $derived(app.solved && app.solved.uri === doc?.uri ? app.solved : null);
  /** A run through time in front: its streams are shown at the moment looked at, or the steady solution's. */
  const run = $derived(app.watched);
  const moment = $derived(run && !run.steady && run.outcome.uri === doc?.uri ? run : null);
  const solvedStale = $derived(!!solved && !!doc && solved.version !== doc.version);
  const stale = $derived(moment && app.results === 'streams' ? moment.stale : solvedStale);
  const tables = $derived(moment ? tablesAt(moment.outcome.report, moment.table, moment.at) : (solved?.tables ?? null));
  const groups = $derived(tables ? streamGroups(tables) : []);
  const chosen = $derived(doc ? (app.shownStreams[doc.uri] ?? []) : []);
  const view = $derived(tables ? streamTable(tables, app.settings.streamGroups, chosen.length ? chosen : null) : null);
  // A group's heading only where there's more than one.
  const headed = $derived(!!view && new Set(view.rows.map((r) => r.group)).size > 1);
  const allStreams = $derived(tables?.find((t) => t.name === 'streams')?.rows.map((r) => r.label) ?? []);
  const blocks = $derived(solved ? iterated(solved.blocks) : []);
  /** What finished a block: the method asked for, or the one it was handed to. */
  const finished = (block: number): string => {
    const w = solved?.ways[block];
    if (!w?.by) return '';
    const by = `by ${finishedBy[w.by] ?? w.by}`;
    if (!w.steps) return by;
    // Newton's own steps, or those it took before another finished the block.
    return w.by === 'newton'
      ? `${by}, ${counted(w.steps, 'step')}`
      : `${by}, after ${counted(w.steps, 'step')} by Newton`;
  };
  let choosing = $state(false);
  // The Plots tab: the flowsheet's plots, and a preview of the selected
  // unit's own along its length, from the last solve.
  const plotRows = $derived(doc ? (flatten(app.tree(doc)).find((n) => n.id === 'analysis.plots')?.children ?? []) : []);
  const selectedNode = $derived(
    doc && app.selected?.uri === doc.uri ? flatten(app.tree(doc)).find((n) => n.id === app.selected?.id) : undefined,
  );
  const own = $derived(
    selectedNode
      ? plotsFor(selectedNode.id, selectedNode.detail).find((r) => r.kind !== 'envelope' && r.kind !== 'study')
      : undefined,
  );
  const preview = $derived.by(() => {
    if (!own || !solved) return null;
    if (own.kind === 'profile') return profilePlot(solved.tables, own.name, 'T');
    if (own.kind === 'column') return columnPlot(solved.tables, own.name, 'T');
    if (own.kind === 'exchanger') return exchangerPlot(solved.tables, own.name);
    if (own.kind === 'extractor') return extractorPlot(solved.tables, own.name, '');
    if (own.kind === 'pipe') return pipePlot(solved.tables, own.name, 'P');
    return null;
  });

  const tabs: { id: ResultsTab; label: string }[] = [
    { id: 'streams', label: 'Streams' },
    { id: 'messages', label: 'Messages' },
    { id: 'convergence', label: 'Convergence' },
    { id: 'plots', label: 'Plots' },
  ];
  const cell = (v: number | string | null, fraction: boolean) =>
    typeof v === 'string' ? v : fraction ? formatFraction(v) : formatNumber(v, app.settings.figures);
  const markOf = (s: Severity) =>
    s === 'error' ? 'error' : s === 'warning' ? 'warning' : s === 'unfinished' ? 'incomplete' : 'complete';
  const said: Record<Severity, string> = {
    error: 'Error',
    warning: 'Warning',
    unfinished: 'To do',
    info: 'Note',
  };

  function toggleGroup(id: string) {
    const now = app.settings.streamGroups;
    app.settings.streamGroups = now.includes(id) ? now.filter((g) => g !== id) : [...now, id];
    app.save();
  }
  function toggleStream(name: string) {
    if (!doc) return;
    const was = chosen.length ? chosen : allStreams;
    const now = was.includes(name) ? was.filter((s) => s !== name) : [...was, name];
    // Every stream chosen is none chosen: the table follows the solve's streams.
    app.shownStreams = {
      ...app.shownStreams,
      [doc.uri]: now.length === allStreams.length ? [] : allStreams.filter((s) => now.includes(s)),
    };
  }
  const copy = () => {
    // A moment's as the run has them: every stream's value then, in the units shown.
    if (moment && view) void app.copy(tsv(momentCsv(view)));
    else if (solved?.csv) void app.copy(tsv(csvRows(solved.csv, chosen.length ? chosen : null)));
  };
  const exportCsv = () => {
    if (solved?.csv && doc) void app.exportCsv(solved.csv, csvName(doc.path ?? doc.name, 'streams'));
  };
  const residual = (x: number | undefined) => (x === undefined || !Number.isFinite(x) ? noValue : scientific(x, 2));
</script>

<section class="results" aria-label="Results">
  <div class="strip" role="tablist">
    {#each tabs as t (t.id)}
      <button
        role="tab"
        class="tab"
        class:active={app.results === t.id}
        aria-selected={app.results === t.id}
        onclick={() => (app.results = t.id)}
      >
        {t.label}
        {#if t.id === 'messages'}<span class="secondary">{problems.length}</span>{/if}
        {#if t.id === 'plots'}<span class="secondary">{plotRows.length}</span>{/if}
      </button>
    {/each}
    <span class="grow"></span>
    {#if app.results === 'messages' && app.notes.length}<button class="clear" onclick={() => app.clearNotes()}>
        Clear the service's messages
      </button>{/if}
    <span class="secondary version">{app.version ? `reflux ${app.version}` : ''}</span>
    <button
      class="pane-toggle"
      title="Hide bottom pane (Ctrl+J)"
      aria-label="Hide bottom pane"
      onclick={() => app.toggleResults()}
    >
      <Icon name="chevrons-down" />
    </button>
  </div>
  {#if app.results === 'streams' && run && run.outcome.uri === doc?.uri}
    <div class="which" role="status">
      {#if moment}
        <span>{run.outcome.name} at {run.said}</span>
        <button class="words-only" onclick={() => app.lookAtMoment(run.outcome, run.at, true)}>
          Show the steady solution
        </button>
      {:else}
        <span>The steady solution</span>
        <button class="words-only" onclick={() => app.lookAtMoment(run.outcome, run.at)}>
          Show {run.outcome.name} at {run.said}
        </button>
      {/if}
    </div>
  {/if}
  {#if app.results === 'streams' && view && view.streams.length}
    <div class="bar" role="toolbar" aria-label="The stream table">
      <span class="secondary">Show</span>
      {#each groups as g (g.id)}
        <button
          class="toggle"
          class:on={app.settings.streamGroups.includes(g.id)}
          aria-pressed={app.settings.streamGroups.includes(g.id)}
          onclick={() => toggleGroup(g.id)}
        >
          {g.label}
        </button>
      {/each}
      <span class="sep"></span>
      <button class="toggle" class:on={choosing} aria-expanded={choosing} onclick={() => (choosing = !choosing)}>
        Streams: {chosen.length ? `${view.streams.length} of ${allStreams.length}` : 'all'}
      </button>
      <span class="grow"></span>
      <button
        disabled={!moment && !solved?.csv}
        title="The streams shown, every value as the report has it"
        onclick={copy}
      >
        Copy
      </button>
      {#if !moment}
        <button disabled={!solved?.csv} title="The solve's CSV, as reflux solve --csv writes it" onclick={exportCsv}>
          Export CSV…
        </button>
      {/if}
    </div>
    {#if choosing}
      <div class="choose" role="group" aria-label="Streams shown">
        {#each allStreams as s (s)}
          <label>
            <input
              type="checkbox"
              checked={chosen.length === 0 || chosen.includes(s)}
              onchange={() => toggleStream(s)}
            />{s}
          </label>
        {/each}
      </div>
    {/if}
  {/if}
  <div class="body" class:stale={stale && app.results !== 'messages'}>
    {#if app.results === 'streams'}
      {#if view && view.streams.length}
        <table aria-label="Streams">
          <thead>
            <tr>
              <th class="name">
                stream{#if stale}<span class="secondary">&nbsp;· stale</span>{/if}
              </th><th class="unit"></th>
              {#each view.streams as s (s)}<th class="num">{s}</th>{/each}
            </tr>
          </thead>
          <tbody>
            {#each view.rows as r, i (r.group + r.name + i)}
              {#if headed && (i === 0 || view.rows[i - 1]?.group !== r.group)}
                <tr class="group"><th class="name" colspan={view.streams.length + 2}>{r.group}</th></tr>
              {/if}
              <tr>
                <td class="name">{r.name}</td><td class="unit secondary">
                  {r.unit === '1' || r.unit === '' ? '' : displayUnit(r.unit)}
                </td>
                {#each r.values as v, j (j)}<td class="num">{cell(v, r.fraction)}</td>{/each}
              </tr>
            {/each}
          </tbody>
        </table>
      {:else if solved && solved.status !== 'solved'}
        <p class="secondary">
          {solved.status === 'cancelled' ? 'Stopped' : 'The solve failed'}{solved.message ? `: ${solved.message}` : '.'}
        </p>
      {:else}
        <p class="secondary">
          {app.unfinished()
            ? "Not finished yet: Messages lists what's left to do."
            : 'Not solved yet: Run › Solve (F5).'}
        </p>
      {/if}
    {:else if app.results === 'messages'}
      {#each problems as p, i (i)}
        <button class="msg" onclick={() => app.openProblem(p)} disabled={p.uri === ''}>
          <Mark state={markOf(p.severity)} /><span class="sev">
            {said[p.severity]}
          </span>
          <span class="text">{p.message}</span>
          {#if p.unit}<span class="link">{p.unit}</span>{/if}
          {#if p.line !== null}<span class="link">{app.doc(p.uri)?.name}:{p.line + 1}</span>{/if}
        </button>
      {:else}
        <p class="secondary">No problems.</p>
      {/each}
    {:else if app.results === 'convergence'}
      {#each blocks as b (b.block)}
        <h4>
          Block {b.block + 1}{#if b.units.length}<span class="secondary">
              : {b.units.join(', ')}
            </span>{/if}{#if !b.ended}<span class="secondary">&nbsp;· not converged</span>
          {:else if finished(b.block)}<span class="secondary">&nbsp;· {finished(b.block)}</span>{/if}
        </h4>
        <table aria-label="Block {b.block + 1}'s passes">
          <thead>
            <tr>
              <th class="num">Pass</th>
              {#each b.tears as t (t)}<th class="num">{t}</th>{/each}
              {#each b.specs as t (t)}<th class="num">{t}</th>{/each}
              <th class="num">Largest</th>
            </tr>
          </thead>
          <tbody>
            {#each b.passes as p, i (i)}<tr>
                <td class="num">{p.number}</td>
                {#each b.tears as _, k (k)}<td class="num">{residual(p.tears[k])}</td>{/each}
                {#each b.specs as _, k (k)}<td class="num">{residual(p.specs[k])}</td>{/each}
                <td class="num">{residual(largest(p))}</td>
              </tr>{/each}
          </tbody>
        </table>
      {:else}
        <p class="secondary">
          {solved ? 'No recycle or spec to converge: every unit solved in order.' : 'No loops solved yet.'}
        </p>
      {/each}
      {#if doc}<button class="push how" onclick={() => app.showSection(doc.uri, 'solver')}>
          How it’s solved…
        </button>{/if}
    {:else if !doc}
      <p class="secondary">No flowsheet open.</p>
    {:else}
      <div class="plots">
        <div class="plotlist">
          <ul aria-label="Plots">
            {#each plotRows as n (n.id)}
              <li>
                <button class="plotrow" onclick={() => app.choose(n)}>{n.label}</button>
                <button
                  class="icon"
                  title="Take it off the list"
                  onclick={() =>
                    n.target &&
                    'plot' in n.target &&
                    app.removePlot(doc.uri, { kind: n.target.plot, name: n.target.name })}
                >
                  <Icon name="close" label="Remove {n.label}" />
                </button>
              </li>
            {:else}
              <li class="secondary none">No plots yet.</li>
            {/each}
          </ul>
          <button class="push" onclick={() => (app.newPlot = { uri: doc.uri })}>New plot…</button>
        </div>
        <div class="preview">
          {#if own && preview}
            <div class="previewhead">
              <span>{plotTitle(own)}</span><span class="secondary">{stale ? 'stale' : ''}</span>
              <span class="grow"></span>
              <button class="push" onclick={() => doc && app.showPlot(doc.uri, own)}>Open</button>
            </div>
            <div class="small"><Chart plot={preview} compact {stale} /></div>
          {:else if own}
            <p class="secondary">Solve the flowsheet to preview {own.name}'s profile.</p>
          {/if}
        </div>
      </div>
    {/if}
  </div>
</section>

<style>
  .which {
    display: flex;
    align-items: center;
    gap: var(--s2);
    flex: none;
    height: var(--row);
    padding: 0 var(--s2);
    color: var(--text-2);
    border-bottom: var(--line) solid var(--rule);
  }
  .plots {
    display: flex;
    gap: var(--s4);
    padding: var(--s2);
    min-height: 0;
  }
  .plotlist {
    min-width: calc(var(--s6) * 10);
  }
  .plotlist ul {
    list-style: none;
    margin: 0 0 var(--s2);
    padding: 0;
  }
  .plotlist li {
    display: flex;
    align-items: center;
  }
  .none {
    height: var(--row);
  }
  .plotrow {
    flex: 1;
    justify-content: flex-start;
    border: none;
    background: none;
    height: var(--row);
    padding: 0 var(--s2);
  }
  .plotrow:hover {
    background: var(--bg-hover);
  }
  .preview {
    flex: 1;
    min-width: 0;
  }
  .previewhead {
    display: flex;
    align-items: center;
    gap: var(--s2);
    height: var(--row);
  }
  .small {
    height: var(--preview);
  }
  .results {
    display: flex;
    flex-direction: column;
    min-height: 0;
    background: var(--bg);
    border-top: var(--line) solid var(--rule);
  }
  .strip {
    height: var(--tab);
    display: flex;
    align-items: stretch;
    flex: none;
    background: var(--bg-chrome);
    border-bottom: var(--line) solid var(--rule);
  }
  .tab {
    height: var(--tab);
    border-radius: 0;
    padding: 0 var(--s3);
    border-bottom: var(--rule-2) solid transparent;
    color: var(--text-2);
  }
  .tab.active {
    background: var(--bg);
    color: var(--text);
    border-bottom-color: var(--accent);
  }
  .clear {
    height: var(--tab);
    border-radius: 0;
    padding: 0 var(--s2);
    color: var(--text-2);
  }
  .grow {
    flex: 1;
  }
  .version {
    align-self: center;
    padding: 0 var(--s2);
  }
  .pane-toggle {
    width: var(--button);
    height: var(--tab);
    border-radius: 0;
    flex: none;
  }
  .bar {
    display: flex;
    align-items: center;
    gap: var(--s1);
    flex: none;
    height: var(--tab);
    padding: 0 var(--s2);
    border-bottom: var(--line) solid var(--rule);
  }
  .bar > .secondary {
    padding-right: var(--s1);
  }
  .toggle.on {
    background: var(--bg-sunken);
    border-color: var(--rule-strong);
  }
  .sep {
    width: var(--line);
    align-self: stretch;
    margin: var(--s1) var(--s1);
    background: var(--rule);
  }
  .choose {
    display: flex;
    flex-wrap: wrap;
    gap: var(--s1) var(--s3);
    flex: none;
    padding: var(--s1) var(--s2);
    border-bottom: var(--line) solid var(--rule);
  }
  .choose label {
    display: flex;
    align-items: center;
    gap: var(--s1);
  }
  .body {
    flex: 1;
    overflow: auto;
  }
  .body.stale table {
    color: var(--text-3);
  }
  table {
    border-collapse: collapse;
  }
  th,
  td {
    height: var(--row);
    padding: 0 var(--s2);
    border-bottom: var(--line) solid var(--rule);
    white-space: nowrap;
  }
  thead th {
    position: sticky;
    top: 0;
    background: var(--bg-chrome);
    font-weight: 500;
  }
  tr.group th {
    text-align: left;
    font-size: var(--text-xs);
    font-weight: 500;
    text-transform: uppercase;
    letter-spacing: 0.04em;
    color: var(--text-2);
    background: var(--bg-sunken);
  }
  .name {
    text-align: left;
    min-width: calc(var(--tree) / 1.5);
  }
  .unit {
    text-align: left;
    min-width: calc(var(--s6) * 3);
    border-right: var(--line) solid var(--rule);
  }
  .num {
    text-align: right;
    min-width: calc(var(--s6) * 4);
  }
  h4 {
    margin: 0;
    padding: var(--s2) var(--s2) var(--s1);
    font-size: var(--text-sm);
    font-weight: 600;
  }
  p {
    margin: 0;
    padding: var(--s2);
  }
  .msg {
    display: flex;
    width: 100%;
    justify-content: flex-start;
    gap: var(--s2);
    height: var(--row);
    border-radius: 0;
    border-bottom: var(--line) solid var(--rule);
    padding: 0 var(--s2);
  }
  .msg:disabled {
    color: var(--text);
  }
  .sev {
    width: calc(var(--s6) * 3);
    text-align: left;
    flex: none;
  }
  .text {
    flex: 1;
    text-align: left;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .msg .text {
    color: var(--text);
  }
  .how {
    margin: var(--s2);
  }
  .link {
    color: var(--accent);
  }
</style>
