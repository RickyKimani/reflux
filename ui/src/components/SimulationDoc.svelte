<script lang="ts">
  // The Simulation tab (the owner's notes, approved on 2026-12-21): a
  // flowsheet's basis in one pinned tab, its sections on the left with their
  // states and counts, each section step 8's editor. Up and Down move
  // between sections.
  import type { App } from '../app.svelte';
  import type { Section } from '../lib/area';
  import type { Doc } from '../lib/documents';
  import ComponentsDoc from './ComponentsDoc.svelte';
  import ModelsDoc from './ModelsDoc.svelte';
  import ReactionsDoc from './ReactionsDoc.svelte';
  import SolverDoc from './SolverDoc.svelte';
  import UnitsDoc from './UnitsDoc.svelte';
  import Mark from './Mark.svelte';
  let { app, doc }: { app: App; doc: Doc } = $props();

  const order: Section[] = ['components', 'models', 'reactions', 'solver', 'units'];
  // The tree's Basis rows: the same states, counts and details it showed.
  const rows = $derived.by(() => {
    const basis = app.tree(doc).find((s) => s.id === 'basis');
    return order.map((section) => ({ section, node: basis?.children.find((n) => n.id === `basis.${section}`) }));
  });
  const section = $derived(app.sectionOf(doc.uri));

  function keys(e: KeyboardEvent) {
    const i = order.indexOf(section);
    const to = e.key === 'ArrowDown' ? order[i + 1] : e.key === 'ArrowUp' ? order[i - 1] : undefined;
    if (!to) return;
    e.preventDefault();
    app.showSection(doc.uri, to);
    (e.currentTarget as HTMLElement).parentElement?.querySelector<HTMLElement>(`[data-section="${to}"]`)?.focus();
  }
</script>

<div class="page">
  <nav aria-label="The simulation's sections">
    {#each rows as { section: s, node } (s)}
      <button
        class:on={s === section}
        aria-current={s === section ? 'page' : undefined}
        data-section={s}
        title={node?.why || undefined}
        onclick={() => app.showSection(doc.uri, s)}
        onkeydown={keys}
      >
        <Mark state={node?.state ?? 'complete'} why={node?.why ?? ''} />
        <span class="text">
          <span>{node?.label ?? s}</span>
          {#if node?.detail}<span class="secondary detail">{node.detail}</span>{/if}
        </span>
        {#if node && node.count !== null}<span class="secondary">{node.count}</span>{/if}
      </button>
    {/each}
  </nav>
  <div class="body">
    {#if section === 'components'}<ComponentsDoc {app} {doc} />
    {:else if section === 'models'}<ModelsDoc {app} {doc} />
    {:else if section === 'reactions'}<ReactionsDoc {app} {doc} />
    {:else if section === 'solver'}<SolverDoc {app} {doc} />
    {:else}<UnitsDoc {app} />{/if}
  </div>
</div>

<style>
  .page {
    flex: 1;
    min-height: 0;
    display: flex;
  }
  nav {
    width: var(--sections);
    flex: none;
    display: flex;
    flex-direction: column;
    padding: var(--s2) 0;
    border-right: var(--line) solid var(--rule);
    background: var(--bg-chrome);
  }
  nav button {
    justify-content: flex-start;
    gap: var(--s2);
    height: auto;
    min-height: var(--row);
    padding: var(--s1) var(--s2);
    border-radius: 0;
    border-left: var(--rule-2) solid transparent;
    text-align: left;
  }
  nav button.on {
    background: var(--accent-bg);
    border-left-color: var(--accent);
  }
  .text {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
  }
  .detail {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .body {
    flex: 1;
    min-width: 0;
    min-height: 0;
    display: flex;
    flex-direction: column;
  }
</style>
