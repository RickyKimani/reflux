<script lang="ts">
  // A right-click menu (lib/menu.ts), or the one Shift+F10 opens: named for
  // what it's about, moved through by the arrows, closed by Esc or a press
  // anywhere else.
  import { tick } from 'svelte';
  import { nextItem, type ContextMenu, type MenuItem } from '../lib/menu';
  import { atPointer } from '../lib/place';
  import { pointer } from '../lib/pointer';
  import Icon from './Icon.svelte';
  let { menu, onclose }: { menu: ContextMenu; onclose: () => void } = $props();
  const items = $derived(menu.groups.flat());
  let at = $state(0);
  let w = $state(0);
  let h = $state(0);
  let inner = $state({ w: 0, h: 0 });
  let el: HTMLDivElement | undefined = $state();
  const p = $derived(atPointer(menu, { w, h }, inner.w ? inner : { w: Infinity, h: Infinity }));

  // Shown again elsewhere (another right click while it's open): begun again.
  $effect(() => {
    void menu;
    at = nextItem(items, -1, 1);
    void tick().then(() => el?.focus());
  });
  const point = (e: PointerEvent, i: MenuItem, n: number) => {
    if (pointer.moved(e) && !i.disabled) at = n;
  };
  function pick(i: MenuItem | undefined) {
    if (!i || i.disabled) return;
    onclose();
    i.run();
  }
  function key(e: KeyboardEvent) {
    const move = { ArrowDown: 1, ArrowUp: -1 }[e.key] as 1 | -1 | undefined;
    if (move) at = nextItem(items, at, move);
    else if (e.key === 'Home') at = nextItem(items, -1, 1);
    else if (e.key === 'End') at = nextItem(items, -1, -1);
    else if (e.key === 'Enter' || e.key === ' ') pick(items[at]);
    else if (e.key === 'Escape' || e.key === 'Tab') onclose();
    e.preventDefault();
    e.stopPropagation();
  }
  // Portalled to the body: the diagram's box would clip it at its edges.
  function portal(node: HTMLElement) {
    document.body.appendChild(node);
    return { destroy: () => node.remove() };
  }
</script>

<svelte:window
  bind:innerWidth={() => inner.w, (v) => (inner.w = v ?? 0)}
  bind:innerHeight={() => inner.h, (v) => (inner.h = v ?? 0)}
  onblur={onclose}
/>

<div class="layer" use:portal>
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div
    class="away"
    onpointerdown={(e) => {
      e.stopPropagation();
      onclose();
    }}
    oncontextmenu={(e) => {
      e.preventDefault();
      onclose();
    }}
    onwheel={onclose}
  ></div>
  <div
    class="menu"
    role="menu"
    tabindex="-1"
    aria-label={menu.title}
    aria-activedescendant="ctx-{at}"
    style:left="{p.x}px"
    style:top="{p.y}px"
    bind:this={el}
    bind:offsetWidth={w}
    bind:offsetHeight={h}
    onkeydown={key}
    oncontextmenu={(e) => e.preventDefault()}
  >
    <div class="head">
      <b>{menu.title}</b>{#if menu.what}<span class="secondary">{menu.what}</span>{/if}
    </div>
    {#each menu.groups as g, gi (gi)}
      {#if gi}<div class="rule" role="separator"></div>{/if}
      {#each g as i (i.label)}
        {@const n = items.indexOf(i)}
        <button
          type="button"
          id="ctx-{n}"
          class="item"
          class:at={at === n}
          role={i.checked === undefined ? 'menuitem' : 'menuitemcheckbox'}
          aria-checked={i.checked}
          tabindex="-1"
          disabled={i.disabled}
          onpointerenter={(e) => point(e, i, n)}
          onpointermove={(e) => point(e, i, n)}
          onclick={() => pick(i)}
        >
          <span class="check">
            {#if i.checked}<Icon name="check" />{/if}
          </span>
          <span class="title">
            {i.label}{#if i.about}<span class="secondary about">{i.about}</span>{/if}
          </span>
          {#if i.key}<span class="secondary">{i.key}</span>{/if}
        </button>
      {/each}
    {/each}
  </div>
</div>

<style>
  .away {
    position: fixed;
    inset: 0;
    z-index: 4;
  }
  .menu {
    position: fixed;
    z-index: 5;
    min-width: calc(var(--palette-wide) * 1.5);
    padding-bottom: var(--s1);
    background: var(--bg);
    border: var(--line) solid var(--rule-strong);
    border-radius: var(--radius);
    outline: none;
    user-select: none;
  }
  .head {
    display: flex;
    align-items: baseline;
    gap: var(--s2);
    padding: var(--s1) var(--s3);
    margin-bottom: var(--s1);
    background: var(--bg-chrome);
    border-bottom: var(--line) solid var(--rule);
  }
  .head b {
    font-weight: 600;
  }
  .item {
    display: flex; /* inline, each group's would make the menu as wide as all of them side by side */
    width: 100%;
    height: auto;
    min-height: var(--row);
    border-radius: 0;
    justify-content: flex-start;
    padding: 0 var(--s3) 0 0;
  }
  .item:hover {
    background: transparent;
  }
  .item.at:not(:disabled) {
    background: var(--accent-bg);
  }
  .check {
    width: var(--s6);
    display: inline-flex;
    justify-content: center;
  }
  .title {
    flex: 1;
    text-align: left;
    padding-right: var(--s6);
    white-space: nowrap;
  }
  .about {
    display: block;
    padding-bottom: var(--s1);
  }
  .rule {
    height: var(--line);
    background: var(--rule);
    margin: var(--s1) 0;
  }
</style>
