<script lang="ts">
  // The centre: documents in tabs, groups side by side (D8 as amended). A tab
  // is dragged to another group, a group's document split to the right or moved
  // to a window of its own; each group keeps its own active document.
  import type { App } from '../app.svelte';
  import { activate, keyOf, move, pinned, split, type Group, type Tab } from '../lib/area';
  import { unsaved } from '../lib/documents';
  import Icon from './Icon.svelte';
  import TextDoc from './TextDoc.svelte';
  import DiagramDoc from './DiagramDoc.svelte';
  import SimulationDoc from './SimulationDoc.svelte';
  import StartPage from './StartPage.svelte';
  import SettingsDoc from './SettingsDoc.svelte';
  import UnitsDoc from './UnitsDoc.svelte';
  import RunDoc from './RunDoc.svelte';
  import WaterDoc from './WaterDoc.svelte';
  import PlotDoc from './PlotDoc.svelte';
  import SymbolsDoc from './SymbolsDoc.svelte';
  import ExamplesDoc from './ExamplesDoc.svelte';
  import { plotRef, plotTitle } from '../lib/plots';
  import { runTitle } from '../lib/runs';
  let { app }: { app: App } = $props();
  /**
   * Each group's flowsheets whose diagram, or text, has been shown: kept
   * mounted from then on. Neither is made before it's shown: a flowsheet
   * opens in its diagram, and its editor took 120 to 150 ms of the open
   * (step 17; its model, which undo uses, is the App's from the start).
   */
  const drawn = $state<Record<string, boolean>>({});
  const typed = $state<Record<string, boolean>>({});
  $effect(() => {
    for (const g of app.area.groups) {
      const t = g.tabs[g.active];
      if (t?.kind === 'text' && t.uri) (t.view === 'diagram' ? drawn : typed)[`${g.id}:${t.uri}`] = true;
    }
  });

  const titles: Record<string, string> = {
    start: 'Start',
    settings: 'Settings',
    units: 'Units of measure',
    diagram: 'Diagram',
    water: 'Steam table',
    symbols: 'Unit symbols',
    examples: 'Examples',
  };
  const title = (t: Tab) => {
    const name = t.uri ? (app.doc(t.uri)?.name ?? t.uri) : '';
    // One flowsheet open: its Simulation tab needs no name.
    if (t.kind === 'simulation') return app.docs.length > 1 ? `Simulation — ${name}` : 'Simulation';
    if ((t.kind === 'study' || t.kind === 'optimize' || t.kind === 'fit') && t.name !== undefined)
      return app.docs.length > 1 ? `${runTitle(t.kind, t.name)} — ${name}` : runTitle(t.kind, t.name);
    if (t.kind === 'plot' && t.name !== undefined) {
      const r = plotRef(t.name);
      const p = r ? plotTitle(r) : 'Plot';
      return app.docs.length > 1 ? `${p} — ${name}` : p;
    }
    return t.uri ? name : (titles[t.kind] ?? t.kind);
  };
  const dirty = (t: Tab) => {
    const d = app.doc(t.uri);
    return t.kind === 'text' && !!d && unsaved(d);
  };
  let dragging: { group: number; index: number } | null = null;
  const drop = (g: Group, at?: number) => {
    if (dragging) app.area = move(app.area, dragging.group, dragging.index, g.id, at);
    dragging = null;
  };
</script>

<div class="groups">
  {#each app.area.groups as g (g.id)}
    {@const t = g.tabs[g.active]}
    <section
      class="group"
      class:focus={app.area.groups.length > 1 && app.area.focus === g.id}
      aria-label="Documents"
      onfocusin={() => (app.area = { ...app.area, focus: g.id })}
      onpointerdown={() => {
        if (app.area.focus !== g.id) app.area = { ...app.area, focus: g.id };
      }}
    >
      <div class="strip" role="tablist" tabindex="-1" ondragover={(e) => e.preventDefault()} ondrop={() => drop(g)}>
        {#each g.tabs as tab, i (i + ':' + tab.kind + (tab.uri ?? ''))}
          <div
            class="tab"
            class:active={i === g.active}
            class:pinned={pinned(tab)}
            role="tab"
            tabindex="0"
            aria-selected={i === g.active}
            draggable="true"
            ondragstart={() => (dragging = { group: g.id, index: i })}
            ondragover={(e) => e.preventDefault()}
            ondrop={(e) => {
              e.stopPropagation();
              drop(g, i);
            }}
            onclick={() => {
              app.area = activate(app.area, g.id, i);
              app.title();
            }}
            onkeydown={(e) => {
              if (e.key === 'Enter') app.area = activate(app.area, g.id, i);
            }}
            onauxclick={(e) => {
              if (e.button === 1) void app.closeTab(g.id, i);
            }}
          >
            <span>{title(tab)}</span>
            {#if !pinned(tab)}<button
                class="x"
                class:dirty={dirty(tab)}
                tabindex="-1"
                aria-label="Close {title(tab)}"
                title="Close (Ctrl+W)"
                onclick={(e) => {
                  e.stopPropagation();
                  void app.closeTab(g.id, i);
                }}
              >
                {#if dirty(tab)}<span class="dot">●</span>{/if}<Icon name="close" />
              </button>{/if}
          </div>
        {/each}
        <span class="grow"></span>
        {#if t?.kind === 'text' && t.uri}
          <!-- One document, two views (note 5): the diagram, its main one, and the text. -->
          <button
            class="view"
            class:on={t.view === 'diagram'}
            title="Diagram (Ctrl+E switches)"
            aria-pressed={t.view === 'diagram'}
            onclick={() => {
              app.area = activate(app.area, g.id, g.active);
              app.showView('diagram');
            }}
          >
            <Icon name="diagram" label="Diagram" />
          </button>
          <button
            class="view"
            class:on={t.view !== 'diagram'}
            title="Text (Ctrl+E switches)"
            aria-pressed={t.view !== 'diagram'}
            onclick={() => {
              app.area = activate(app.area, g.id, g.active);
              app.showView('text');
            }}
          >
            <Icon name="code" label="Text" />
          </button>
        {/if}
        {#if t}
          <button title="Split right (Ctrl+\)" onclick={() => (app.area = split(app.area, g.id))}>
            <Icon name="split" label="Split right" />
          </button>
          {#if t.uri}<button
              title="Move to new window"
              onclick={() => {
                app.area = activate(app.area, g.id, g.active);
                void app.moveToWindow();
              }}
            >
              <Icon name="window" label="Move to new window" />
            </button>{/if}
        {/if}
      </div>
      <div class="body">
        {#if t?.kind === 'text' && t.uri}
          {@const d = app.doc(t.uri)}
          {#if d}
            <!-- Both kept once shown: switching remakes nothing (note 5). -->
            {#if t.view !== 'diagram' || typed[`${g.id}:${d.uri}`]}
              <div class="pane" class:hidden={t.view === 'diagram'}><TextDoc {app} doc={d} /></div>
            {/if}
            {#if t.view === 'diagram' || drawn[`${g.id}:${d.uri}`]}
              <div class="pane" class:hidden={t.view !== 'diagram'}>
                <DiagramDoc {app} doc={d} inView={t.view === 'diagram'} />
              </div>
            {/if}
          {/if}
        {:else if t?.kind === 'simulation' && t.uri}
          {@const d = app.doc(t.uri)}
          {#if d}<SimulationDoc {app} doc={d} />{/if}
        {:else if t?.kind === 'start'}<StartPage {app} />
        {:else if t?.kind === 'settings'}<SettingsDoc {app} />
        {:else if t?.kind === 'units'}<UnitsDoc {app} />
        {:else if t?.kind === 'water'}<WaterDoc {app} />
        {:else if t?.kind === 'symbols'}<SymbolsDoc />
        {:else if t?.kind === 'examples'}<ExamplesDoc {app} />
        {:else if (t?.kind === 'study' || t?.kind === 'optimize' || t?.kind === 'fit') && t.uri && t.name !== undefined}
          <!-- A study's or an optimisation's stays as it's renamed there: what's typed in it is by the edit. -->
          {#key t.kind === 'fit' ? keyOf(t) : app.plansOf(t.uri).of(t.kind, t.name)}
            <RunDoc {app} kind={t.kind} uri={t.uri} name={t.name} />
          {/key}
        {:else if t?.kind === 'plot' && t.uri && t.name !== undefined}
          {@const r = plotRef(t.name)}
          {#if r}{#key keyOf(t)}<PlotDoc {app} uri={t.uri} {r} />{/key}{/if}
        {/if}
      </div>
    </section>
  {/each}
</div>

<style>
  .groups {
    display: flex;
    min-width: 0;
    min-height: 0;
    height: 100%;
    background: var(--bg);
  }
  .group {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
  }
  .group + .group {
    border-left: var(--line) solid var(--rule);
  }
  .strip {
    height: var(--tab);
    display: flex;
    align-items: stretch;
    flex: none;
    background: var(--bg-chrome);
    border-bottom: var(--line) solid var(--rule);
    overflow: hidden;
  }
  .strip > button {
    height: var(--tab);
    border-radius: 0;
  }
  .tab {
    display: flex;
    align-items: center;
    gap: var(--s1);
    padding: 0 var(--s1) 0 var(--s3);
    white-space: nowrap;
    border-right: var(--line) solid var(--rule);
    border-bottom: var(--rule-2) solid transparent;
    cursor: default;
    color: var(--text-2);
  }
  /* A pinned tab has no close button: its text keeps the left margin's. */
  .tab.pinned {
    padding-right: var(--s3);
  }
  .tab.active {
    background: var(--bg);
    color: var(--text);
    border-bottom-color: transparent;
  }
  .group.focus .tab.active,
  .groups > .group:only-child .tab.active {
    border-bottom-color: var(--accent);
  }
  .x {
    height: var(--icon);
    min-width: var(--icon);
    width: var(--icon);
    padding: 0;
    visibility: hidden;
    position: relative;
  }
  .tab:hover .x,
  .tab.active .x,
  .x.dirty {
    visibility: visible;
  }
  .x .dot {
    position: absolute;
    color: var(--text-2);
    font-size: var(--text-xs);
  }
  .x.dirty :global(svg) {
    visibility: hidden;
  }
  .x.dirty:hover .dot {
    visibility: hidden;
  }
  .x.dirty:hover :global(svg) {
    visibility: visible;
  }
  .grow {
    flex: 1;
  }
  .pane {
    flex: 1;
    min-height: 0;
    display: flex;
    flex-direction: column;
  }
  .pane.hidden {
    display: none;
  }
  .view.on {
    color: var(--accent);
    background: var(--bg);
  }
  .body {
    flex: 1;
    min-height: 0;
    display: flex;
    flex-direction: column;
  }
</style>
