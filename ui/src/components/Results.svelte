<script lang="ts">
  // The results' tabs: Streams, Messages, Convergence, Plots. Step 9 makes the
  // stream table choosable, copyable and exportable; here it shows the
  // service's table, streams across and properties down, stale when the text
  // has changed since.
  import type { App, ResultsTab } from '../app.svelte';
  import { displayUnit, formatFraction, formatNumber, scientific } from '../lib/format';
  import Mark from './Mark.svelte';
  import Icon from './Icon.svelte';
  let { app }: { app: App } = $props();

  const problems = $derived(app.problems);
  const solved = $derived(app.solved && app.solved.uri === app.current?.uri ? app.solved : null);
  const stale = $derived(!!app.current?.solve?.stale);
  const table = $derived(solved?.tables.find((t) => t.name === 'streams') ?? solved?.tables[0] ?? null);
  const tabs: { id: ResultsTab; label: string }[] = [
    { id: 'streams', label: 'Streams' },
    { id: 'messages', label: 'Messages' },
    { id: 'convergence', label: 'Convergence' },
    { id: 'plots', label: 'Plots' },
  ];
  const cell = (v: number | string | null, column: string) =>
    typeof v === 'string' ? v : /fraction/i.test(column) ? formatFraction(v) : formatNumber(v, app.settings.figures);
  const markOf = (s: string) => (s === 'error' ? 'error' : s === 'warning' ? 'warning' : 'complete');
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
        {#if t.id === 'plots'}<span class="secondary">0</span>{/if}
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
  <div class="body" class:stale={stale && app.results === 'streams'}>
    {#if app.results === 'streams'}
      {#if table}
        <table>
          <thead>
            <tr>
              <th class="name">
                {table.label}{#if stale}<span class="secondary"> · stale</span>{/if}
              </th><th class="unit"></th>
              {#each table.rows as r (r.label)}<th class="num">{r.label}</th>{/each}
            </tr>
          </thead>
          <tbody>
            {#each table.columns as c, j (c.name)}
              <tr>
                <td class="name">{c.name}</td><td class="unit secondary">
                  {c.unit === '1' ? '' : displayUnit(c.unit)}
                </td>
                {#each table.rows as r (r.label)}<td class="num">{cell(r.values[j] ?? null, c.name)}</td>{/each}
              </tr>
            {/each}
          </tbody>
        </table>
      {:else}
        <p class="secondary">Not solved yet: Run › Solve (F5).</p>
      {/if}
    {:else if app.results === 'messages'}
      {#each problems as p, i (i)}
        <button class="msg" onclick={() => app.openProblem(p)} disabled={p.uri === ''}>
          <Mark state={markOf(p.severity)} /><span class="sev">
            {p.severity === 'error' ? 'Error' : p.severity === 'warning' ? 'Warning' : 'Note'}
          </span>
          <span class="text">{p.message}</span>
          {#if p.unit}<span class="secondary">{p.unit}</span>{/if}
          {#if p.line !== null}<span class="link">{app.doc(p.uri)?.name}:{p.line + 1}</span>{/if}
        </button>
      {:else}
        <p class="secondary">No problems.</p>
      {/each}
    {:else if app.results === 'convergence'}
      {#if solved?.history.length}
        <table>
          <thead>
            <tr><th class="num">Block</th><th class="num">Pass</th><th class="num">Largest residual</th></tr>
          </thead>
          <tbody>
            {#each solved.history as h, i (i)}<tr>
                <td class="num">{h.block + 1}</td><td class="num">{h.number}</td><td class="num">
                  {scientific(h.residual, 2)}
                </td>
              </tr>{/each}
          </tbody>
        </table>
      {:else}
        <p class="secondary">No loops solved yet.</p>
      {/if}
    {:else}
      <p class="secondary">No plots yet.</p>
    {/if}
  </div>
</section>

<style>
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
  th {
    position: sticky;
    top: 0;
    background: var(--bg-chrome);
    font-weight: 500;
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
    width: calc(var(--s6) * 2.5);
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
  .link {
    color: var(--accent);
  }
</style>
