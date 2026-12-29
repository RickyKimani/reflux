<script lang="ts">
  // The palette (docs/ui-design.md, as amended by the owner's review of
  // 2026-12-23): a feed and every unit type by its symbol and its name,
  // under its group, found by typing; or, folded, the symbols alone. One is
  // dragged onto the drawing, or clicked and then its place clicked; by
  // keyboard Enter puts it in. Pointer events, not HTML5 drag and drop,
  // which Tauri's window takes for its own file drops on Windows.
  import { tick } from 'svelte';
  import type { App } from '../app.svelte';
  import { cell, found, paletteName, symbolOf, tagOf, typicalPorts, type Drawn } from '../lib/symbols';
  import { loopSymbol } from '../lib/loops';
  import Icon from './Icon.svelte';
  import Symbol from './Symbol.svelte';

  let {
    app,
    armed,
    where,
    ondown,
    onput,
    ondone,
  }: {
    app: App;
    /** The type picked up, if one is. */
    armed: string;
    /** Where a unit picked next goes, asked for from a right-click menu: said over the list. */
    where: string;
    ondown: (e: PointerEvent, type: string, d: Drawn) => void;
    /** By keyboard, or with a place asked for: put in at once. */
    onput: (type: string, d: Drawn) => void;
    /** Esc in the search: back to the drawing. */
    ondone: () => void;
  } = $props();

  const names = $derived(app.settings.panes.paletteNames);
  let query = $state('');
  const groups = $derived(found(names ? query : ''));
  const types = $derived(groups.flatMap((g) => g.types));
  let chosen = $state('feed');
  const roving = $derived(types.includes(chosen) ? chosen : (types[0] ?? ''));
  let el: HTMLDivElement | undefined = $state();
  let search: HTMLInputElement | undefined = $state();

  const symbol = (type: string): Drawn => {
    if (type === 'feed') return tagOf('', 'feed');
    if (type === 'controller') return loopSymbol();
    const [ins, outs] = typicalPorts[type] ?? [['in'], ['out']];
    return symbolOf(type, ins, outs);
  };
  const says = (type: string): string =>
    type === 'feed'
      ? "Feed: drag it onto the drawing, or onto a unit's open inlet to join them"
      : type === 'controller'
        ? 'Controller: drag it onto the valve it moves, or anywhere to choose what it moves'
        : `${paletteName(type)}: drag it onto the drawing, or onto a stream to put it in that stream`;

  /** The search taken up, the names shown for it (Add a unit…, Insert a unit…). */
  export async function find(): Promise<void> {
    if (!names) app.togglePalette();
    await tick();
    query = '';
    search?.focus();
  }

  function go(type: string | undefined) {
    if (!type) return;
    chosen = type;
    void tick().then(() => el?.querySelector<HTMLElement>('[tabindex="0"].item')?.focus());
  }
  function key(e: KeyboardEvent, type: string) {
    const i = types.indexOf(type);
    const to = {
      ArrowDown: i + 1,
      ArrowRight: i + 1,
      ArrowUp: i - 1,
      ArrowLeft: i - 1,
      Home: 0,
      End: types.length - 1,
    }[e.key];
    if (to !== undefined) {
      e.preventDefault();
      if (to < 0 && names) search?.focus();
      else go(types[Math.min(Math.max(to, 0), types.length - 1)]);
    } else if (e.key === 'Enter' || e.key === ' ') {
      e.preventDefault();
      onput(type, symbol(type));
    } else if (e.key === 'Escape') {
      if (!armed) ondone();
      else return;
    } else return;
    e.stopPropagation();
  }
  function searchKey(e: KeyboardEvent) {
    if (e.key === 'ArrowDown') {
      e.preventDefault();
      go(types[0]);
    } else if (e.key === 'Enter' && types[0]) {
      e.preventDefault();
      onput(types[0], symbol(types[0]));
      query = '';
    } else if (e.key === 'Escape') {
      if (query) query = '';
      else ondone();
    } else if (e.ctrlKey || e.metaKey) {
      if (e.key.toLowerCase() !== 'a') return;
    } else if (/^F\d+$/.test(e.key)) return;
    e.stopPropagation();
  }
  function down(e: PointerEvent, type: string) {
    chosen = type;
    if (where && e.button === 0) {
      e.preventDefault();
      e.stopPropagation();
      onput(type, symbol(type));
    } else ondown(e, type, symbol(type));
  }
</script>

<div class="palette" class:names role="toolbar" aria-label="Units" aria-orientation="vertical" bind:this={el}>
  <div class="find">
    {#if names}
      <Icon name="search" />
      <input
        autocomplete="off"
        spellcheck="false"
        placeholder="Find a unit"
        aria-label="Find a unit"
        bind:value={query}
        bind:this={search}
        onkeydown={searchKey}
        onpointerdown={(e) => e.stopPropagation()}
      />
    {/if}
    <button
      type="button"
      title={names ? 'Symbols alone' : 'Units by name'}
      onpointerdown={(e) => e.stopPropagation()}
      onclick={() => app.togglePalette()}
    >
      <Icon name={names ? 'chevrons-left' : 'chevrons-right'} label={names ? 'Symbols alone' : 'Units by name'} />
    </button>
  </div>
  {#if where}<p class="where">{where}</p>{/if}
  <div class="list">
    {#each groups as g (g.group)}
      <div class="group" role="group" aria-label={g.group}>
        {#if names}<div class="title">{g.group}</div>{/if}
        {#each g.types as type (type)}
          {@const d = symbol(type)}
          <div
            class="item"
            role="button"
            tabindex={type === roving ? 0 : -1}
            class:armed={armed === type}
            aria-pressed={armed === type}
            title={says(type)}
            aria-label={paletteName(type)}
            onpointerdown={(e) => down(e, type)}
            onkeydown={(e) => key(e, type)}
            onfocus={() => (chosen = type)}
          >
            <svg class="pfd" viewBox="-2 -2 {d.w * cell + 4} {d.h * cell + 4}" role="presentation">
              <Symbol {d} x={0} y={0} />
            </svg>
            {#if names}<span>{paletteName(type)}</span>{/if}
          </div>
        {/each}
      </div>
    {:else}
      <p class="none">No unit is called that. Every one of them comes back with the search cleared.</p>
    {/each}
  </div>
</div>

<style>
  .palette {
    width: var(--palette);
    flex: none;
    display: flex;
    flex-direction: column;
    background: var(--bg-chrome);
    border-right: var(--line) solid var(--rule);
  }
  .names {
    width: var(--palette-wide);
  }
  .find {
    display: flex;
    align-items: center;
    justify-content: center;
    gap: var(--s1);
    flex: none;
    height: var(--button);
    margin: var(--s1);
  }
  .names .find {
    padding-left: var(--s1);
    background: var(--bg);
    border: var(--line) solid var(--rule-strong);
    border-radius: var(--radius);
  }
  .find input {
    flex: 1;
    min-width: 0;
    height: 100%;
    border: 0;
    background: none;
  }
  .find button {
    flex: none;
    height: 100%;
    border-radius: 0;
  }
  .list {
    flex: 1;
    min-height: 0;
    overflow-y: auto;
    padding-bottom: var(--s2);
  }
  .group {
    padding: var(--s1) 0;
  }
  .palette:not(.names) .group + .group {
    border-top: var(--line) solid var(--rule);
  }
  .title {
    padding: var(--s1) var(--s2);
    font-size: var(--text-xs);
    font-weight: 600;
    color: var(--text-2);
  }
  .item {
    width: var(--doc-bar);
    height: var(--button);
    margin: 0 auto;
    display: flex;
    align-items: center;
    justify-content: center;
    cursor: grab;
    border-radius: var(--radius);
  }
  .names .item {
    width: auto;
    height: var(--row);
    margin: 0;
    padding: 0 var(--s2);
    gap: var(--s2);
    justify-content: flex-start;
    border-radius: 0;
    white-space: nowrap;
  }
  .item:hover {
    background: var(--bg-hover);
  }
  .item.armed {
    background: var(--bg-hover);
    outline: var(--line) solid var(--accent);
  }
  .item svg {
    max-width: var(--button);
    max-height: var(--button);
  }
  .names .item svg {
    width: calc(var(--row) + var(--s1));
    height: calc(var(--row) - var(--s1));
    flex: none;
  }
  .names .item span {
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .where,
  .none {
    margin: 0;
    padding: var(--s1) var(--s2);
    color: var(--text-2);
    font-size: var(--text-xs);
  }
  .where {
    color: var(--text);
  }
</style>
