<script lang="ts">
  // New plot… (the owner's review of 2026-12-23): the kinds of plot, what
  // each is of, and what one that can't be made yet needs. The flowsheet has
  // the plots chosen here and no others.
  import { tick } from 'svelte';
  import type { App } from '../app.svelte';
  import { componentNames, type Table } from '../lib/basis';
  import { displayUnit } from '../lib/format';
  import { binaryName, plotChoices, type PlotKind } from '../lib/plots';
  import { flatten } from '../lib/tree';
  import Icon from './Icon.svelte';
  let { app, uri }: { app: App; uri: string } = $props();

  const doc = $derived(app.doc(uri));
  const rows = $derived(flatten(app.tree(doc)));
  const under = (id: string) => rows.find((n) => n.id === id)?.children ?? [];
  /** The flowsheet's components, null until the service has said. */
  let components = $state<string[] | null>(null);
  $effect(() => {
    app.service
      .request<{ values: Table | null }>('reflux/values', { textDocument: { uri } })
      .result.then((r) => (components = componentNames(r.values)))
      .catch(() => {});
  });
  const kinds = $derived(
    plotChoices(
      under('flowsheet.units').map((n) => ({ name: n.label, type: n.detail })),
      under('flowsheet.streams').map((n) => n.label),
      components ?? [],
      under('analysis.studies').map((n) => n.label),
    ),
  );
  let kind = $state<PlotKind>('envelope');
  const now = $derived(kinds.find((k) => k.kind === kind));
  let picked = $state('');
  let other = $state('');
  let at = $state('1 atm');
  const name = $derived(now?.names.includes(picked) ? picked : (now?.names[0] ?? ''));
  const second = $derived(
    now?.names.includes(other) && other !== name ? other : (now?.names.find((n) => n !== name) ?? ''),
  );
  const ready = $derived(!!now && !now.needs && (kind !== 'binary' || at.trim() !== ''));
  const labels: Record<PlotKind, string> = {
    envelope: 'Stream',
    binary: 'Components',
    exchanger: 'Heat exchanger',
    profile: 'Reactor',
    column: 'Column',
    extractor: 'Extractor',
    pipe: 'Pipe',
    study: 'Study',
  };

  const close = () => (app.newPlot = null);
  function add(e: Event) {
    e.preventDefault();
    if (!ready) return;
    app.showPlot(uri, { kind, name: kind === 'binary' ? binaryName(name, second, at.trim()) : name });
    // Last: it takes this dialog, and what it was opened for, away.
    close();
  }
  let form: HTMLFormElement | undefined = $state();
  $effect(() => void tick().then(() => form?.querySelector<HTMLElement>('[role=radio][tabindex="0"]')?.focus()));
  function keys(e: KeyboardEvent) {
    if (e.key === 'Escape') {
      e.stopPropagation();
      close();
    }
  }
  function move(e: KeyboardEvent) {
    const d = { ArrowDown: 1, ArrowUp: -1 }[e.key];
    if (!d) return;
    e.preventDefault();
    const can = kinds.filter((k) => !k.needs);
    const i = can.findIndex((k) => k.kind === kind);
    kind = can[(i + d + can.length) % can.length]?.kind ?? kind;
    void tick().then(() => form?.querySelector<HTMLElement>('[role=radio][tabindex="0"]')?.focus());
  }
</script>

<button class="away" aria-label="Close" tabindex="-1" onclick={close}></button>
<div class="new" role="dialog" aria-label="New plot" tabindex="-1" onkeydown={keys}>
  <div class="head">
    <b>New plot</b>
    <button type="button" class="icon" title="Close (Esc)" onclick={close}><Icon name="close" label="Close" /></button>
  </div>
  <form bind:this={form} onsubmit={add}>
    <div class="kinds" role="radiogroup" aria-label="Kind of plot">
      {#each kinds as k (k.kind)}
        <button
          type="button"
          class="kind"
          class:on={k.kind === kind}
          role="radio"
          aria-checked={k.kind === kind}
          tabindex={k.kind === kind ? 0 : -1}
          disabled={!!k.needs}
          onclick={() => (kind = k.kind)}
          onkeydown={move}
        >
          <span>{k.label}</span><span class="secondary">
            {k.kind === 'binary' && !components ? k.of : k.needs || k.of}
          </span>
        </button>
      {/each}
    </div>
    {#if now && !now.needs}
      <div class="grid">
        <label for="plot-name">{labels[kind]}</label>
        <span class="two">
          <select id="plot-name" value={name} onchange={(e) => (picked = e.currentTarget.value)}>
            {#each now.names as n (n)}<option value={n}>{n}</option>{/each}
          </select>
          {#if kind === 'binary'}
            <select aria-label="The other component" value={second} onchange={(e) => (other = e.currentTarget.value)}>
              {#each now.names.filter((n) => n !== name) as n (n)}<option value={n}>{n}</option>{/each}
            </select>
          {/if}
        </span>
        {#if kind === 'binary'}
          <label for="plot-at">At</label>
          <span class="two">
            <input id="plot-at" autocomplete="off" bind:value={at} />
            <span class="secondary">a pressure for T–x–y, a temperature ({displayUnit('degC')}, K) for P–x–y</span>
          </span>
        {/if}
      </div>
    {/if}
    <div class="buttons">
      <button type="button" class="push" onclick={close}>Cancel</button>
      <button type="submit" class="push default" disabled={!ready}>Add plot</button>
    </div>
  </form>
</div>

<style>
  .away {
    position: fixed;
    inset: 0;
    z-index: 3;
    height: auto;
    background: transparent;
    border: 0;
    border-radius: 0;
  }
  .away:hover {
    background: transparent;
  }
  .new {
    position: fixed;
    z-index: 4;
    top: calc(var(--menu) + var(--bar) + var(--s6) * 2);
    left: 50%;
    transform: translateX(-50%);
    width: var(--form-wide);
    background: var(--bg);
    border: var(--line) solid var(--rule-strong);
    border-radius: var(--radius);
  }
  .head {
    display: flex;
    align-items: center;
    justify-content: space-between;
    height: var(--button);
    padding: 0 var(--s1) 0 var(--s3);
    background: var(--bg-chrome);
    border-bottom: var(--line) solid var(--rule);
  }
  .head b {
    font-weight: 600;
  }
  .kinds {
    padding: var(--s2) 0;
    border-bottom: var(--line) solid var(--rule);
  }
  .kind {
    display: flex;
    width: 100%;
    height: var(--row);
    justify-content: space-between;
    padding: 0 var(--s3);
    border: 0;
    border-left: var(--rule-2) solid transparent;
    border-radius: 0;
  }
  .kind.on {
    background: var(--accent-bg);
    border-left-color: var(--accent);
  }
  .grid {
    display: grid;
    grid-template-columns: var(--form-label) minmax(0, 1fr);
    gap: var(--s1) var(--s2);
    align-items: center;
    padding: var(--s3);
  }
  .two {
    display: flex;
    align-items: center;
    gap: var(--s2);
    min-width: 0;
  }
  .two select {
    flex: 1;
    min-width: 0;
  }
  .two input {
    width: calc(var(--field) / 1.5);
    flex: none;
  }
  .two .secondary {
    font-size: var(--text-xs);
  }
  .buttons {
    display: flex;
    justify-content: flex-end;
    gap: var(--s2);
    padding: 0 var(--s3) var(--s3);
  }
</style>
