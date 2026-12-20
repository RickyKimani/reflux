<script lang="ts">
  // The toolbar, what applies everywhere (docs/ui-design.md): open, save; undo,
  // redo; Solve, Stop and Auto-solve; the basis chip; the unit set. Each is a
  // menu's command too, so the toolbar is a shortcut, never the only way.
  import type { App } from '../app.svelte';
  import type { UnitSet } from '../lib/service';
  import { allSets } from '../lib/units';
  import { counted } from '../lib/format';
  import { componentCount } from '../lib/tree';
  import Icon from './Icon.svelte';
  let { app }: { app: App } = $props();

  const run = (id: string) => {
    const c = app.command(id);
    if (c) void app.runCommand(c);
  };
  const enabled = (id: string) => app.command(id)?.enabled?.() ?? true;
  const chip = $derived.by(() => {
    const d = app.current;
    if (!d) return '';
    const n = componentCount(d.outlineText, d.outline);
    return [d.model || 'No model', counted(n, 'component')].join(' · ');
  });
  const sets = $derived(allSets(app.settings.unitSets));
</script>

<div class="toolbar" role="toolbar" aria-label="Toolbar">
  <button title="Open (Ctrl+O)" onclick={() => run('file.open')}><Icon name="open" label="Open" /></button>
  <button title="Save (Ctrl+S)" disabled={!enabled('file.save')} onclick={() => run('file.save')}>
    <Icon name="save" label="Save" />
  </button>
  <span class="sep"></span>
  <button title="Undo (Ctrl+Z)" onclick={() => run('edit.undo')}><Icon name="undo" label="Undo" /></button>
  <button title="Redo (Ctrl+Y)" onclick={() => run('edit.redo')}><Icon name="redo" label="Redo" /></button>
  <span class="sep"></span>
  <button class="primary" title="Solve (F5)" disabled={!enabled('run.solve')} onclick={() => run('run.solve')}>
    <Icon name="play" />Solve
  </button>
  <button title="Stop (Shift+F5)" disabled={!app.run} onclick={() => run('run.stop')}>
    <Icon name="stop" label="Stop" />
  </button>
  <button
    class="text"
    class:on={app.settings.autoSolve}
    aria-pressed={app.settings.autoSolve}
    title="Auto-solve: solve again after each edit"
    onclick={() => run('run.auto')}
  >
    <Icon name="auto" />Auto-solve
  </button>
  <span class="sep"></span>
  {#if chip}
    <button class="select" title="The basis: its components and model" onclick={() => app.chooseRow('basis.models')}>
      {chip}<Icon name="down" />
    </button>
  {/if}
  <span class="grow"></span>
  <label class="secondary" for="unit-set">Units</label>
  <select
    id="unit-set"
    value={app.settings.units}
    disabled={app.serviceState !== 'ready'}
    onchange={(e) => void app.setUnits((e.currentTarget as HTMLSelectElement).value as UnitSet)}
  >
    {#each sets as s (s.name)}<option value={s.name}>{s.label}</option>{/each}
  </select>
</div>

<style>
  .toolbar {
    height: var(--bar);
    display: flex;
    align-items: center;
    gap: var(--s1);
    padding: 0 var(--s2);
    border-bottom: var(--line) solid var(--rule);
    background: var(--bg-chrome);
  }
  .text {
    padding: 0 var(--s2);
  }
  .on {
    background: var(--bg-hover);
    border-color: var(--rule);
  }
  .primary {
    padding: 0 var(--s2);
    border-color: var(--rule-strong);
    background: var(--bg);
  }
  .primary :global(svg) {
    color: var(--ok);
  }
  .primary:disabled :global(svg) {
    color: var(--text-3);
  }
  .select {
    padding: 0 var(--s1) 0 var(--s2);
    border-color: var(--rule-strong);
    background: var(--bg);
    justify-content: space-between;
    gap: var(--s2);
  }
  .sep {
    width: var(--line);
    height: var(--icon);
    background: var(--rule);
    margin: 0 var(--s1);
  }
  .grow {
    flex: 1;
  }
  label {
    margin-right: var(--s1);
  }
</style>
