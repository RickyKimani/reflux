<script lang="ts">
  // The status bar: a run under way (what, how far, a bar for points, Stop),
  // or the state and its time, the solver and its passes, the
  // balance, the basis, the service's state when it isn't ready, Auto-solve,
  // the unit set and the theme.
  import type { App } from '../app.svelte';
  import { counted, formatDuration, scientific } from '../lib/format';
  import { fractionDone, progressText } from '../lib/runs';
  import { componentCount } from '../lib/tree';
  import Mark from './Mark.svelte';
  import Icon from './Icon.svelte';
  import { setNamed } from '../lib/units';
  let { app }: { app: App } = $props();

  const solved = $derived(app.solved && app.solved.uri === app.current?.uri ? app.solved : null);
  const stale = $derived(!!solved && !!app.current && solved.version !== app.current.version);
  const done = $derived(app.run ? fractionDone(app.run) : null);
  const unitSet = $derived(setNamed(app.settings.units, app.settings.unitSets).label);
  const tree = $derived(app.tree());
  const units = $derived(
    tree.find((s) => s.id === 'flowsheet')?.children.find((c) => c.id === 'flowsheet.units')?.count ?? 0,
  );
  const service: Record<string, string> = {
    starting: 'Starting the service',
    restarting: 'Restarting the service',
    stopped: 'The service is stopped',
  };
</script>

<footer class="status">
  {#if app.run}
    <span class="item" role="status">{progressText(app.run)}</span>
    {#if done !== null}<span
        class="bar"
        role="progressbar"
        aria-valuemin={0}
        aria-valuemax={100}
        aria-valuenow={Math.round(done * 100)}
      >
        <span class="fill" style:width="{done * 100}%"></span>
      </span>{/if}
    <button class="stop" onclick={() => app.stop()}>Stop</button>
  {:else if solved}
    <span class="item">
      <Mark state={stale ? 'unsolved' : solved.status === 'solved' ? 'solved' : 'failed'} />
      {solved.status === 'solved'
        ? `Solved in ${formatDuration(solved.ms)}`
        : solved.status === 'cancelled'
          ? 'Stopped'
          : 'Failed'}{stale ? ' · stale' : ''}
    </span>
    {#if solved.method}<span class="item secondary">
        {solved.method}, {counted(solved.passes, 'pass', 'passes')}
      </span>{/if}
    {#if solved.balance !== null}<span class="item secondary">balance {scientific(solved.balance, 2)} W</span>{/if}
  {:else if app.current}
    <span class="item"><Mark state="unsolved" />Not solved</span>
  {/if}
  {#if app.current}
    <span class="item secondary">
      {[
        app.current.model,
        counted(componentCount(app.current.outlineText, app.current.outline), 'component'),
        counted(units, 'unit'),
      ]
        .filter(Boolean)
        .join(' · ')}
    </span>
  {/if}
  {#if app.serviceState !== 'ready'}<span class="item warn">{service[app.serviceState] ?? ''}</span>{/if}
  <span class="grow"></span>
  {#if !app.settings.panes.resultsVisible}
    <button class="item" title="Show bottom pane (Ctrl+J)" onclick={() => app.toggleResults()}>
      <Icon name="chevrons-up" />
      Results
    </button>
  {/if}
  <button
    class="item"
    onclick={() => {
      app.settings.autoSolve = !app.settings.autoSolve;
      app.save();
    }}
  >
    Auto-solve {app.settings.autoSolve ? 'on' : 'off'}
  </button>
  <button class="item" onclick={() => app.showUnits()}>{unitSet}</button>
  <button class="item" onclick={() => app.setTheme(app.settings.theme === 'dark' ? 'light' : 'dark')}>
    {app.settings.theme === 'dark' ? 'Dark' : 'Light'}
  </button>
</footer>

<style>
  .status {
    height: var(--status);
    display: flex;
    align-items: center;
    gap: var(--s4);
    padding: 0 var(--s2);
    font-size: var(--text-xs);
    background: var(--bg-chrome);
    border-top: var(--line) solid var(--rule);
    white-space: nowrap;
  }
  .item {
    display: inline-flex;
    align-items: center;
    gap: var(--s1);
  }
  button.item {
    height: var(--status);
    border-radius: 0;
    padding: 0 var(--s1);
    font-size: var(--text-xs);
  }
  .stop {
    height: calc(var(--status) - var(--s1));
    border-color: var(--rule-strong);
    font-size: var(--text-xs);
  }
  .bar {
    width: calc(var(--s6) * 5);
    height: var(--s1);
    background: var(--rule);
    overflow: hidden;
  }
  .fill {
    display: block;
    height: 100%;
    background: var(--accent);
  }
  .warn {
    color: var(--warn);
  }
  .grow {
    flex: 1;
  }
</style>
