<script lang="ts">
  // Go to anything (Ctrl+P) and the commands (Ctrl+Shift+P): a name typed,
  // the matches ranked, arrows to choose, Enter to go. A leading > in Go to
  // anything asks for the commands alone, as the IDEs have it.
  import type { App } from '../app.svelte';
  import { rank } from '../lib/fuzzy';
  import { pointer } from '../lib/pointer';
  let { app }: { app: App } = $props();
  let at = $state(0);
  let input: HTMLInputElement | undefined = $state();

  const commandsOnly = $derived(app.overlay?.mode === 'commands' || (app.overlay?.query.startsWith('>') ?? false));
  const query = $derived((app.overlay?.query ?? '').replace(/^>\s*/, ''));
  const items = $derived(app.anything().filter((x) => !commandsOnly || x.kind === 'command'));
  const found = $derived(rank(query, items, (x) => x.label).slice(0, 50));

  $effect(() => {
    if (app.overlay) input?.focus();
  });
  $effect(() => {
    void query;
    at = 0;
  });
  const point = (e: PointerEvent, i: number) => {
    if (pointer.moved(e)) at = i;
  };
  function keys(e: KeyboardEvent) {
    if (e.key === 'ArrowDown') at = Math.min(at + 1, found.length - 1);
    else if (e.key === 'ArrowUp') at = Math.max(at - 1, 0);
    else if (e.key === 'Enter') {
      const f = found[at];
      app.overlay = null;
      f?.item.run();
    } else if (e.key === 'Escape') app.overlay = null;
    else return;
    e.preventDefault();
  }
  const parts = (label: string, hit: number[]) => [...label].map((c, i) => ({ c, hit: hit.includes(i) }));
</script>

{#if app.overlay}
  <button class="away" aria-label="Close" tabindex="-1" onclick={() => (app.overlay = null)}></button>
  <div class="overlay" role="dialog" aria-label={commandsOnly ? 'Commands' : 'Go to anything'}>
    <input
      autocomplete="off"
      type="text"
      bind:this={input}
      placeholder={commandsOnly ? 'A command' : 'A unit, stream, component, table, file or command (> for commands)'}
      value={app.overlay.query}
      oninput={(e) => {
        if (app.overlay) app.overlay.query = (e.currentTarget as HTMLInputElement).value;
      }}
      onkeydown={keys}
      role="combobox"
      aria-expanded="true"
      aria-controls="overlay-list"
      aria-activedescendant="overlay-{at}"
    />
    <div class="list" id="overlay-list" role="listbox">
      {#each found as f, i (i)}
        <button
          id="overlay-{i}"
          role="option"
          aria-selected={i === at}
          class:at={i === at}
          onpointerenter={(e) => point(e, i)}
          onpointermove={(e) => point(e, i)}
          onclick={() => {
            app.overlay = null;
            f.item.run();
          }}
        >
          <span class="name">
            {#each parts(f.item.label, f.match.at) as p, k (k)}{#if p.hit}<b>{p.c}</b>{:else}{p.c}{/if}{/each}
          </span>
          <span class="secondary detail">{f.item.detail.replace(/_/g, ' ')}</span>
          <span class="secondary kind">{f.item.kind}</span>
        </button>
      {:else}
        <p class="secondary">Nothing by that name.</p>
      {/each}
    </div>
  </div>
{/if}

<style>
  .away {
    position: fixed;
    inset: 0;
    background: transparent;
    border: 0;
    border-radius: 0;
    height: auto;
    z-index: 4;
  }
  .away:hover {
    background: transparent;
  }
  .overlay {
    position: fixed;
    top: calc(var(--menu) + var(--s1));
    left: 50%;
    transform: translateX(-50%);
    width: var(--overlay);
    z-index: 5;
    background: var(--bg);
    border: var(--line) solid var(--rule-strong);
    display: flex;
    flex-direction: column;
  }
  input {
    margin: var(--s2);
  }
  .list {
    max-height: calc(var(--row) * 16);
    overflow: auto;
    border-top: var(--line) solid var(--rule);
  }
  .list button {
    display: flex;
    width: 100%;
    justify-content: flex-start;
    gap: var(--s2);
    height: var(--row);
    padding: 0 var(--s2);
    border-radius: 0;
  }
  .list button.at {
    background: var(--accent-bg);
  }
  .name {
    white-space: nowrap;
  }
  b {
    font-weight: 600;
    color: var(--accent);
  }
  .detail {
    flex: 1;
    text-align: left;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .kind {
    width: calc(var(--s6) * 3);
    text-align: right;
  }
  p {
    margin: 0;
    padding: var(--s2);
  }
</style>
