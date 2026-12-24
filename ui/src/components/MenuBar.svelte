<script lang="ts">
  // The menu bar: File … Help, every command in one with its shortcut, Go to
  // anything on its right and the document's name at the end. A menu opens by
  // click, by Alt, or F10; arrows move, Enter runs, Esc closes.
  import { menus, type App, type Command } from '../app.svelte';
  import { pointer } from '../lib/pointer';
  import Icon from './Icon.svelte';
  let { app }: { app: App } = $props();
  let at = $state(0);

  const items = (m: string): Command[] => app.commands.filter((c) => c.menu === m);
  const toggle = (m: string) => {
    app.menu = app.menu === m ? null : m;
    at = 0;
  };
  const point = (e: PointerEvent, k: number) => {
    if (pointer.moved(e)) at = k;
  };
  function keys(e: KeyboardEvent) {
    if (!app.menu) return;
    const list = items(app.menu);
    const i = menus.indexOf(app.menu as Command['menu']);
    if (e.key === 'ArrowDown') at = (at + 1) % list.length;
    else if (e.key === 'ArrowUp') at = (at - 1 + list.length) % list.length;
    else if (e.key === 'ArrowRight') {
      app.menu = menus[(i + 1) % menus.length] ?? null;
      at = 0;
    } else if (e.key === 'ArrowLeft') {
      app.menu = menus[(i - 1 + menus.length) % menus.length] ?? null;
      at = 0;
    } else if (e.key === 'Enter') {
      const c = list[at];
      if (c) void app.runCommand(c);
    } else return;
    e.preventDefault();
    e.stopPropagation();
  }
</script>

<svelte:window onkeydowncapture={keys} />

<nav class="menu" aria-label="Menus">
  {#each menus as m (m)}
    <div class="slot">
      <button
        class="top"
        class:open={app.menu === m}
        aria-haspopup="menu"
        aria-expanded={app.menu === m}
        onclick={() => toggle(m)}
        onmouseenter={() => {
          if (app.menu && app.menu !== m) {
            app.menu = m;
            at = 0;
          }
        }}
      >
        {m}
      </button>
      {#if app.menu === m}
        <div class="drop" role="menu" aria-label={m}>
          {#each items(m) as c, k (c.id)}
            {#if k > 0 && c.group !== items(m)[k - 1]?.group}<div class="rule" role="separator"></div>{/if}
            <button
              role="menuitem"
              class="item"
              class:at={k === at}
              disabled={c.enabled ? !c.enabled() : false}
              onpointerenter={(e) => point(e, k)}
              onpointermove={(e) => point(e, k)}
              onclick={() => app.runCommand(c)}
            >
              <span class="check">{c.checked?.() ? '✓' : ''}</span>
              <span class="title">{c.title}</span>
              <span class="key secondary">{c.key ?? ''}</span>
            </button>
          {/each}
        </div>
      {/if}
    </div>
  {/each}
  <div class="grow"></div>
  <button class="anything" onclick={() => app.openOverlay('anything')} title="Go to anything (Ctrl+P)">
    <Icon name="search" /><span>Go to anything</span><span class="grow"></span><span class="secondary">Ctrl+P</span>
  </button>
  <div class="grow"></div>
  <span class="name secondary">{app.current?.name ?? ''}</span>
</nav>
{#if app.menu}
  <button class="away" aria-label="Close the menu" tabindex="-1" onclick={() => (app.menu = null)}></button>
{/if}

<style>
  .menu {
    height: var(--menu);
    display: flex;
    align-items: center;
    padding: 0 var(--s1);
    border-bottom: var(--line) solid var(--rule);
    background: var(--bg-chrome);
    position: relative;
    z-index: 3;
  }
  .slot {
    position: relative;
  }
  .top {
    height: var(--menu);
    padding: 0 var(--s2);
    border-radius: 0;
  }
  .top.open {
    background: var(--bg-hover);
  }
  .drop {
    position: absolute;
    top: var(--menu);
    left: 0;
    min-width: var(--inspector);
    padding: var(--s1) 0;
    background: var(--bg);
    border: var(--line) solid var(--rule-strong);
    display: flex;
    flex-direction: column;
  }
  .item {
    width: 100%;
    height: var(--row);
    border-radius: 0;
    justify-content: flex-start;
    padding: 0 var(--s2) 0 0;
  }
  .item.at:not(:disabled) {
    background: var(--accent-bg);
  }
  .item:hover {
    background: transparent;
  }
  .check {
    width: var(--s6);
    text-align: center;
  }
  .title {
    flex: 1;
    text-align: left;
  }
  .key {
    padding-left: var(--s6);
  }
  .rule {
    height: var(--line);
    background: var(--rule);
    margin: var(--s1) 0;
  }
  .grow {
    flex: 1;
  }
  .anything {
    width: calc(var(--inspector) + var(--tree));
    height: calc(var(--menu) - var(--s1));
    justify-content: flex-start;
    padding: 0 var(--s2);
    color: var(--text-2);
    border-color: var(--rule);
    background: var(--bg);
  }
  .name {
    padding: 0 var(--s2);
  }
  .away {
    position: fixed;
    inset: 0;
    z-index: 2;
    background: transparent;
    border: 0;
    border-radius: 0;
    height: auto;
  }
  .away:hover {
    background: transparent;
  }
</style>
