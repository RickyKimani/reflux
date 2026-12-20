<script lang="ts">
  // The centre: documents in tabs, groups side by side (D8 as amended). A tab
  // is dragged to another group, a group's document split to the right or moved
  // to a window of its own; each group keeps its own active document.
  import type { App } from '../app.svelte';
  import { activate, move, split, type Group, type Tab } from '../lib/area';
  import { unsaved } from '../lib/documents';
  import Icon from './Icon.svelte';
  import TextDoc from './TextDoc.svelte';
  import ComponentsDoc from './ComponentsDoc.svelte';
  import ModelsDoc from './ModelsDoc.svelte';
  import ReactionsDoc from './ReactionsDoc.svelte';
  import StartPage from './StartPage.svelte';
  import SettingsDoc from './SettingsDoc.svelte';
  import UnitsDoc from './UnitsDoc.svelte';
  let { app }: { app: App } = $props();

  const titles: Record<string, string> = {
    start: 'Start',
    settings: 'Settings',
    units: 'Units of measure',
    diagram: 'Diagram',
  };
  const basisTitles: Record<string, string> = { components: 'Components', models: 'Models', reactions: 'Reactions' };
  const title = (t: Tab) => {
    const name = t.uri ? (app.doc(t.uri)?.name ?? t.uri) : '';
    if (basisTitles[t.kind]) return `${basisTitles[t.kind]} — ${name}`;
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
            <button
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
            </button>
          </div>
        {/each}
        <span class="grow"></span>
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
          {#if d}<TextDoc {app} doc={d} />{/if}
        {:else if (t?.kind === 'components' || t?.kind === 'models' || t?.kind === 'reactions') && t.uri}
          {@const d = app.doc(t.uri)}
          {#if d}
            {#if t.kind === 'components'}<ComponentsDoc {app} doc={d} />
            {:else if t.kind === 'models'}<ModelsDoc {app} doc={d} />
            {:else}<ReactionsDoc {app} doc={d} />{/if}
          {/if}
        {:else if t?.kind === 'start'}<StartPage {app} />
        {:else if t?.kind === 'settings'}<SettingsDoc {app} />
        {:else if t?.kind === 'units'}<UnitsDoc {app} />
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
  .body {
    flex: 1;
    min-height: 0;
    display: flex;
    flex-direction: column;
  }
</style>
