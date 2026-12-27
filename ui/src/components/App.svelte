<script lang="ts">
  // The window (docs/ui-design.md's Layout): the menu bar, the toolbar, the
  // tree, the documents and the inspector, the results, the status bar. The
  // panes are resized by their grips and kept between sessions. With the
  // start page in front, the flowsheet's panes stand aside for it.
  import type { App } from '../app.svelte';
  import { pointer } from '../lib/pointer';
  import MenuBar from './MenuBar.svelte';
  import Toolbar from './Toolbar.svelte';
  import Tree from './Tree.svelte';
  import Documents from './Documents.svelte';
  import Inspector, { hasResults } from './Inspector.svelte';
  import NewPlot from './NewPlot.svelte';
  import Results from './Results.svelte';
  import StatusBar from './StatusBar.svelte';
  import Overlay from './Overlay.svelte';
  import Splitter from './Splitter.svelte';
  let { app }: { app: App } = $props();

  $effect(() => {
    document.documentElement.dataset.theme = app.theme;
  });
  // The title bar is the system's to draw: on the theme's ground, or its own with the system's theme.
  $effect(() => {
    void app.shell.setWindowTheme(app.settings.theme === 'system' ? null : app.ground);
  });
  $effect(() => {
    void app.shell.setZoom(app.settings.zoom);
  });
  // A file changed outside is looked for when the window comes back, and every
  // two seconds while it's in front.
  $effect(() => {
    const look = () => void app.checkOutside();
    window.addEventListener('focus', look);
    const t = setInterval(() => {
      if (document.hasFocus()) look();
    }, 2000);
    return () => {
      window.removeEventListener('focus', look);
      clearInterval(t);
    };
  });

  function keys(e: KeyboardEvent) {
    const el = e.target as HTMLElement | null;
    const inText =
      !!el &&
      (el.tagName === 'TEXTAREA' ||
        el.tagName === 'SELECT' ||
        (el.tagName === 'INPUT' && (el as HTMLInputElement).type !== 'checkbox'));
    if (e.key === 'F10' && !e.shiftKey && !e.ctrlKey) {
      e.preventDefault();
      app.menu = app.menu ? null : 'File';
      return;
    }
    app.key(e, inText);
  }
  /**
   * The web view's own menu (Back, Refresh, Print) never opens: a field keeps
   * it, there cut, copy and paste; the text editor opens its own.
   */
  function menu(e: MouseEvent) {
    const el = e.target as Element | null;
    const field = el?.closest('input:not([type="checkbox"], [type="radio"]), textarea');
    if (!field || field.closest('.monaco-editor')) e.preventDefault();
  }
  const p = $derived(app.settings.panes);
  const results = $derived(p.resultsVisible && !app.starting);
  const right = $derived(!app.starting && hasResults(app));
  const clamp = (x: number, lo: number, hi: number) => Math.min(Math.max(x, lo), hi);
</script>

<!-- As the move comes up to the window, after the row it was on has judged it. -->
<svelte:window
  onkeydown={keys}
  oncontextmenu={menu}
  onpointermove={(e) => pointer.saw(e)}
  onpointerdowncapture={() => pointer.pressed(true)}
  onpointerupcapture={() => pointer.pressed(false)}
  onpointercancelcapture={() => pointer.pressed(false)}
  onblur={() => pointer.pressed(false)}
/>

<div
  class="window"
  style:grid-template-rows={`var(--menu) var(--bar) minmax(0, 1fr) ${results ? `${p.results}px ` : ''}var(--status)`}
>
  <MenuBar {app} />
  <Toolbar {app} />
  <main
    style:grid-template-columns={app.starting
      ? 'minmax(0, 1fr)'
      : `minmax(0, ${p.tree}px) auto minmax(var(--document-min), 1fr)${right ? ` auto minmax(0, ${p.inspector}px)` : ''}`}
  >
    {#if !app.starting}<Tree {app} />
      <Splitter
        label="The tree's width"
        value={p.tree}
        onmove={(d) => (app.settings.panes.tree = clamp(p.tree + d, 120, 800))}
        ondone={() => app.save()}
      />{/if}
    <Documents {app} />
    {#if right}
      <Splitter
        label="The results' width"
        value={p.inspector}
        onmove={(d) => (app.settings.panes.inspector = clamp(p.inspector - d, 120, 800))}
        ondone={() => app.save()}
      />
      <Inspector {app} />{/if}
  </main>
  {#if results}
    <div class="bottom">
      <Splitter
        vertical
        label="The results' height"
        value={p.results}
        min={80}
        max={1200}
        onmove={(d) => {
          app.settings.panes.results = clamp(p.results - d, 80, 1200);
        }}
        ondone={() => app.save()}
      />
      <Results {app} />
    </div>
  {/if}
  <StatusBar {app} />
  <Overlay {app} />
  {#if app.newPlot && app.doc(app.newPlot.uri)}<NewPlot {app} uri={app.newPlot.uri} />{/if}
</div>

<style>
  .window {
    display: grid;
    /* One column no wider than the window: a wide table scrolls in its pane. */
    grid-template-columns: minmax(0, 1fr);
    height: 100vh;
    width: 100vw;
  }
  main {
    display: grid;
    min-height: 0;
  }
  .bottom {
    display: flex;
    flex-direction: column;
    min-height: 0;
  }
  .bottom > :global(.results) {
    flex: 1;
  }
</style>
