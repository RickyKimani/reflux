<script lang="ts">
  // The start page (File › Start page, and a window with nothing open), as
  // approved on 2026-12-23: a new flowsheet and Open at the left; the recent
  // flowsheets drawn, the older ones in a table; and the examples, which are
  // all there is the first time. With it in front the flowsheet's panes stand
  // aside (App.svelte).
  import type { App } from '../app.svelte';
  import { baseName } from '../lib/uri';
  import { counted } from '../lib/format';
  import { folderOf, shortFolder, whenOpened } from '../lib/recent';
  import { aboutExamples, besideRecent, starters, wholeRows } from '../lib/examples';
  import { acrossOf, namesFit } from '../lib/sketch';
  import onDark from '../../../brand/logo/svg/reflux-horizontal-on-dark.svg';
  import onLight from '../../../brand/logo/svg/reflux-horizontal-on-light.svg';
  import ExampleCells from './ExampleCells.svelte';
  import Icon from './Icon.svelte';
  import Mark from './Mark.svelte';
  import PhaseKey from './PhaseKey.svelte';
  import Sketch from './Sketch.svelte';
  let { app }: { app: App } = $props();

  const recent = $derived(app.settings.recent);
  // Each recent file looked at once the service can, the drawn ones first, and
  // again when the window comes back: it may have been moved meanwhile.
  let back = $state(0);
  $effect(() => {
    void back;
    if (app.serviceState !== 'ready') return;
    const paths = [...recent];
    void (async () => {
      for (const p of paths) await app.look(p);
    })();
  });
  const now = Date.now();
  let whole = $state(0); // the page's width: narrow in a split, where the rail goes above
  let width = $state(0);
  const across = $derived(acrossOf(width));
  const names = $derived(namesFit(width, across));
  const older = $derived(recent.slice(across));
  const gone = "This file isn't there any more.\nIt may have been moved, renamed or deleted.";
  const run = (id: string) => {
    const c = app.command(id);
    if (c) void app.runCommand(c);
  };
</script>

<svelte:window onfocus={() => back++} />

{#snippet find(path: string)}
  <button class="words-only" onclick={() => app.findRecent(path)}>Find it…</button>
  <button class="words-only" onclick={() => app.removeRecent(path)}>Remove from list</button>
{/snippet}

{#snippet all()}
  <button class="words-only" onclick={() => run('help.examples')}>All examples…</button>
{/snippet}

<div class="start" class:narrow={whole > 0 && whole < 640} bind:clientWidth={whole}>
  <nav class="rail" aria-label="Start">
    <img class="logo" src={app.ground === 'dark' ? onDark : onLight} alt="reflux" />
    <button class="push main" onclick={() => run('file.new')}>
      <Icon name="new" />New flowsheet<span class="key">Ctrl+N</span>
    </button>
    <button class="push" onclick={() => run('file.open')}>
      <Icon name="open" />Open…<span class="key">Ctrl+O</span>
    </button>
    <div class="label">Without a flowsheet</div>
    <button class="link" onclick={() => run('tools.water')}>Steam table</button>
    <button class="link" onclick={() => run('help.symbols')}>Unit symbols</button>
    <button class="link" onclick={() => run('help.commands')}>Keyboard shortcuts</button>
    <span class="grow"></span>
    <span class="secondary">reflux {app.version}</span>
  </nav>
  <div class="page">
    <div class="inner" bind:clientWidth={width}>
      {#if !width}
        <!-- Drawn once its width is known. -->
      {:else if recent.length}
        <div class="head">
          <h1>Recent</h1>
          <PhaseKey />
        </div>
        <div class="drawings" style:grid-template-columns="repeat({across}, minmax(0, 1fr))">
          {#each recent.slice(0, across) as p (p)}
            {@const l = app.looks[p]}
            {@const last = app.lastResult(p)}
            {@const folder = folderOf(p)}
            {#if l?.gone}
              <div class="cell">
                <Sketch sheet={null} why={gone} />
                <span class="words">
                  <span><b>{baseName(p)}</b><span class="end">{whenOpened(app.settings.opened[p], now)}</span></span>
                  <span class="dim" title={folder}>{shortFolder(folder)}</span>
                  <span class="acts">{@render find(p)}</span>
                </span>
              </div>
            {:else}
              <button class="cell" title={p} onclick={() => app.openPath(p)}>
                <Sketch sheet={l?.sheet ?? null} phases={last?.phases} {names} why={l?.why} />
                <span class="words">
                  <span>
                    {#if l}<Mark state={last?.state ?? 'unsolved'} />{/if}<b>{baseName(p)}</b>
                    <span class="end">{whenOpened(app.settings.opened[p], now)}</span>
                  </span>
                  <span class="dim">
                    {#if l?.summary}{l.summary.model || 'No model'}, {counted(l.summary.components, 'component')},
                      {counted(l.summary.units, 'unit')}{:else if !l}Reading…{:else}&nbsp;{/if}
                  </span>
                  <span class="dim" title={folder}>{shortFolder(folder)}</span>
                </span>
              </button>
            {/if}
          {/each}
        </div>
        {#if older.length}
          <table aria-label="Older files">
            <thead>
              <tr>
                <th>Name</th><th class="folder">Folder</th><th>Opened</th><th>Model</th><th class="n">Components</th><th
                  class="n"
                >
                  Units
                </th>
              </tr>
            </thead>
            <tbody>
              {#each older as p (p)}
                {@const l = app.looks[p]}
                <tr>
                  <td>
                    {#if l?.gone}<span class="name" title={p}><span class="blank"></span>{baseName(p)}</span>
                    {:else}
                      <button class="name" onclick={() => app.openPath(p)} title={p}>
                        {#if l}<Mark state={app.lastResult(p)?.state ?? 'unsolved'} />{:else}<span class="blank"
                          ></span>{/if}{baseName(p)}
                      </button>
                    {/if}
                  </td>
                  <td class="folder" title={folderOf(p)}>{folderOf(p)}</td>
                  <td class="dim">{whenOpened(app.settings.opened[p], now)}</td>
                  {#if l?.gone}
                    <td class="gone" colspan="3">It isn't there any more.{@render find(p)}</td>
                  {:else if l?.summary}
                    <td>{l.summary.model || 'No model'}</td>
                    <td class="n">{l.summary.components}</td>
                    <td class="n">{l.summary.units}</td>
                  {:else}
                    <td class="why" colspan="3" title={l?.why}>{l ? l.why : 'Reading…'}</td>
                  {/if}
                </tr>
              {/each}
            </tbody>
          </table>
        {/if}
        <div class="head">
          <h1>Examples</h1>
          {@render all()}
        </div>
        <ExampleCells {app} list={besideRecent.slice(0, across)} {across} {names} />
      {:else}
        <div class="head">
          <h1>Start from an example</h1>
          <PhaseKey />
        </div>
        <p>{aboutExamples}</p>
        <ExampleCells {app} list={starters.slice(0, wholeRows(starters.length, across))} {across} {names} />
        <div class="after">{@render all()}</div>
      {/if}
    </div>
  </div>
</div>

<style>
  .start {
    flex: 1;
    min-height: 0;
    display: flex;
    background: var(--bg);
  }
  .rail {
    flex: none;
    width: var(--tree);
    display: flex;
    flex-direction: column;
    align-items: stretch;
    gap: var(--s1);
    padding: var(--s6) var(--s4) var(--s3);
    background: var(--bg-chrome);
    border-right: var(--line) solid var(--rule);
    overflow: hidden auto;
  }
  .logo {
    width: var(--logo);
    margin: 0 0 var(--s6);
  }
  .rail .push {
    flex: none;
    height: var(--doc-bar);
    justify-content: flex-start;
    gap: var(--s2);
    padding: 0 var(--s2);
    margin-bottom: var(--s1);
  }
  .rail .main {
    border-color: var(--accent);
  }
  .key {
    margin-left: auto;
    font-weight: 400;
    color: var(--text-2);
  }
  .label {
    margin: var(--s6) 0 var(--s1);
  }
  .link {
    height: var(--row);
    justify-content: flex-start;
    padding: 0 var(--s2);
    margin: 0 calc(-1 * var(--s2));
  }
  .grow {
    flex: 1;
  }
  /* The scroll bar's room is kept without one: it would change how many go
     across, that the page's height, and that whether there's a scroll bar. */
  .page {
    flex: 1;
    min-width: 0;
    overflow: auto;
    scrollbar-gutter: stable;
    padding: var(--s4) calc(var(--s6) - var(--s3)) var(--s6) var(--s6);
  }
  /* In a narrow split the rail is a row above, and the page scrolls whole. */
  .narrow {
    flex-direction: column;
    overflow: auto;
  }
  .narrow .rail {
    width: auto;
    flex-flow: row wrap;
    align-items: center;
    gap: var(--s2);
    padding: var(--s3) var(--s4);
    border-right: 0;
    border-bottom: var(--line) solid var(--rule);
    overflow: visible;
  }
  .narrow .logo,
  .narrow .push {
    margin: 0;
  }
  .narrow .label,
  .narrow .grow {
    display: none;
  }
  .narrow .link {
    margin: 0;
  }
  .narrow .page {
    flex: none;
    overflow: visible;
    padding: var(--s3) var(--s4);
  }
  /* The older files' folders, on hover with the rest of the path. */
  .narrow .folder {
    display: none;
  }
  .head {
    display: flex;
    align-items: center;
    justify-content: space-between;
    margin: var(--s6) 0 var(--s2);
    min-height: var(--row);
  }
  .head:first-child {
    margin-top: 0;
  }
  h1 {
    margin: 0;
    font-size: var(--text-md);
    font-weight: 600;
  }
  p {
    margin: 0 0 var(--s3);
    color: var(--text-2);
  }
  .after {
    margin-top: var(--s2);
  }
  .acts {
    margin-left: calc(-1 * var(--s2));
  }
  table {
    width: 100%;
    border-collapse: collapse;
    margin-top: var(--s3);
  }
  th,
  td {
    height: var(--row);
    padding: 0 var(--s2);
    text-align: left;
    white-space: nowrap;
    border-bottom: var(--line) solid var(--rule);
  }
  th {
    font-weight: 600;
    color: var(--text-2);
  }
  /* The folder gives way first; its whole path is on hover. */
  .folder {
    width: 40%;
    max-width: 0;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .folder,
  .dim,
  .why,
  .gone {
    color: var(--text-2);
  }
  .why {
    max-width: 0;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  tbody tr:hover {
    background: var(--bg-hover);
  }
  .n {
    text-align: right;
    font-variant-numeric: tabular-nums;
  }
  .name {
    display: flex;
    align-items: center;
    justify-content: flex-start;
    gap: var(--s2);
    padding: 0;
    height: var(--row);
    border-radius: 0;
  }
  .blank {
    width: var(--mark);
  }
</style>
