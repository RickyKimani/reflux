<script lang="ts">
  // The model tree: Flowsheet and Analysis, each row with its state
  // (docs/ui-design.md's Navigation). The basis is the Simulation tab's
  // (the owner's notes, approved on 2026-12-21), its rows drawn there. A row opens its place; arrows move,
  // Right and Left open and close, Enter shows.
  import type { App } from '../app.svelte';
  import { tick, untrack } from 'svelte';
  import { flatten, groupsOf, type TreeNode } from '../lib/tree';
  import { planWords } from '../lib/planform';
  import Icon from './Icon.svelte';
  import Mark from './Mark.svelte';
  let { app }: { app: App } = $props();

  const tree = $derived(app.tree());
  let open = $state<Record<string, boolean>>({ 'flowsheet.units': true });
  let list: HTMLElement | undefined = $state();

  interface Row {
    node: TreeNode;
    depth: number;
  }
  const sections = $derived(
    tree
      .filter((s) => s.id !== 'basis')
      .map((s) => {
        const out: Row[] = [];
        const walk = (ns: TreeNode[], depth: number) => {
          for (const n of ns) {
            out.push({ node: n, depth });
            if (n.children.length && open[n.id]) walk(n.children, depth + 1);
          }
        };
        walk(s.children, 0);
        return { s, rows: out };
      }),
  );
  const rows = $derived(sections.flatMap((x) => x.rows));

  // A run through time has a ring while it can't be made, whether its page is open or not.
  const timed = $derived(flatten(tree).some((n) => n.id.startsWith('dynamic.')));
  $effect(() => {
    if (!timed || !app.current) return;
    const plans = app.plansOf(app.current.uri);
    void plans.state;
    void plans.readFlows();
    void plans.read();
  });
  const selected = $derived(app.selected && app.selected.uri === app.current?.uri ? app.selected.id : null);

  function keys(e: KeyboardEvent) {
    const i = rows.findIndex((r) => r.node.id === selected);
    const r = rows[i];
    let to = -1;
    if (e.key === 'ArrowDown') to = Math.min(i + 1, rows.length - 1);
    else if (e.key === 'ArrowUp') to = Math.max(i - 1, 0);
    else if (e.key === 'ArrowRight' && r?.node.children.length) open[r.node.id] = true;
    else if (e.key === 'ArrowLeft' && r) {
      if (r.node.children.length && open[r.node.id]) open[r.node.id] = false;
      else
        for (let k = i - 1; k >= 0; k--)
          if ((rows[k]?.depth ?? 0) < r.depth) {
            to = k;
            break;
          }
    } else if (e.key === 'Enter' && r) app.choose(r.node);
    else return;
    e.preventDefault();
    const t = rows[to];
    if (t && app.current) app.selected = { uri: app.current.uri, id: t.node.id };
  }

  // A row chosen elsewhere is shown: a product on the diagram, in Streams,
  // closed till then. A group closed by hand after stays closed.
  $effect(() => {
    const id = selected;
    if (!id) return;
    untrack(() => {
      for (const g of groupsOf(tree, id)) open[g] = true;
    });
    void tick().then(() => list?.querySelector(`[data-id="${CSS.escape(id)}"]`)?.scrollIntoView({ block: 'nearest' }));
  });
</script>

<aside class="tree" aria-label="The model">
  <div class="head">{app.current?.name ?? 'No flowsheet open'}</div>
  {#if app.current}
    <div class="rows" role="tree" tabindex="0" bind:this={list} onkeydown={keys} aria-label="Model tree">
      {#each sections as { s, rows: here } (s.id)}
        <div class="section" role="presentation">
          <span class="label">{s.label}</span><Mark state={s.state} why={s.why} />
        </div>
        {#each here as r (r.node.id)}
          <div
            class="row"
            role="treeitem"
            tabindex="-1"
            aria-selected={r.node.id === selected}
            aria-expanded={r.node.children.length ? !!open[r.node.id] : undefined}
            data-id={r.node.id}
            class:sel={r.node.id === selected}
            style:padding-left="calc({r.depth} * var(--indent) + var(--s2))"
            title={r.node.why || undefined}
            onclick={() => app.choose(r.node)}
            onkeydown={() => {}}
          >
            {#if r.node.children.length}
              <button
                class="chev"
                tabindex="-1"
                aria-label={open[r.node.id] ? 'Close' : 'Open'}
                onclick={(e) => {
                  e.stopPropagation();
                  open[r.node.id] = !open[r.node.id];
                }}
              >
                <Icon name={open[r.node.id] ? 'down' : 'right'} />
              </button>
            {:else}<span class="chev"></span>{/if}
            <Mark state={r.node.state} why={r.node.why} />
            <span class="text">{r.node.label}</span>
            {#if r.node.detail}<span class="secondary detail">{r.node.detail.replace(/_/g, ' ')}</span>{/if}
            <span class="grow"></span>
            {#if r.node.add}
              {@const kind = r.node.add}
              {@const words = `New ${planWords[kind].one.toLowerCase()}…`}
              <!-- By the keyboard it's the Run menu's: the tree has one Tab stop. -->
              <button
                class="add"
                tabindex="-1"
                title={words}
                aria-label={words}
                onclick={(e) => {
                  e.stopPropagation();
                  app.newPlan(kind);
                }}
              >
                <Icon name="add" />
              </button>
            {/if}
            {#if r.node.count !== null}<span class="secondary count">{r.node.count}</span>{/if}
          </div>
        {/each}
      {/each}
    </div>
  {/if}
</aside>

<style>
  .tree {
    display: flex;
    flex-direction: column;
    min-height: 0;
    background: var(--bg);
    border-right: var(--line) solid var(--rule);
  }
  .head {
    height: var(--tab);
    line-height: var(--tab);
    padding: 0 var(--s2);
    font-size: var(--text-md);
    font-weight: 600;
    border-bottom: var(--line) solid var(--rule);
    background: var(--bg-chrome);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .rows {
    flex: 1;
    overflow: auto;
    padding-bottom: var(--s2);
  }
  .section {
    display: flex;
    align-items: center;
    gap: var(--s2);
    height: var(--row);
    padding: var(--s2) var(--s2) 0;
    margin-top: var(--s1);
  }
  .row {
    display: flex;
    align-items: center;
    gap: var(--s1);
    height: var(--row);
    padding-right: var(--s2);
    border-left: var(--rule-2) solid transparent;
    white-space: nowrap;
    cursor: default;
  }
  .row:hover {
    background: var(--bg-hover);
  }
  .row.sel {
    background: var(--accent-bg);
    border-left-color: var(--accent);
  }
  .chev {
    width: var(--icon);
    min-width: var(--icon);
    height: var(--icon);
    padding: 0;
    flex: none;
    color: var(--text-2);
  }
  .chev:hover {
    background: transparent;
  }
  .add {
    width: var(--icon);
    height: var(--icon);
    padding: 0;
    flex: none;
    margin-right: var(--s1);
    color: var(--text-2);
  }
  .add:hover {
    color: var(--text);
  }
  .text {
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .detail {
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .grow {
    flex: 1;
  }
</style>
