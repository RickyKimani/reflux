<script lang="ts">
  // Settings: the application's own, the theme, an exported plot's, the size and the figures shown, each
  // kept between sessions and shared by every window. Each control has one
  // home (the owner's notes of 2026-12-23): the unit set is the simulation's,
  // in its Units of measure, and Auto-solve the toolbar's, beside Solve.
  import type { App } from '../app.svelte';
  import { figuresRange, plotThemes, themes, zoomLevels, type PlotTheme, type Theme } from '../lib/settings';
  import { formatNumber } from '../lib/format';
  let { app }: { app: App } = $props();
  const sample = [101325, 0.0123456, -87666.0985, 3.41e-12];
</script>

<div class="page">
  <div class="label">Appearance</div>
  <div class="field">
    <label for="s-theme">Theme</label>
    <select
      id="s-theme"
      value={app.settings.theme}
      onchange={(e) => app.setTheme((e.currentTarget as HTMLSelectElement).value as Theme)}
    >
      {#each themes as t (t.id)}<option value={t.id}>{t.label}</option>{/each}
    </select>
  </div>
  <div class="field">
    <label for="s-zoom">Zoom</label>
    <select
      id="s-zoom"
      value={app.settings.zoom}
      title="Ctrl+Plus and Ctrl+Minus change it, Ctrl+0 resets it"
      onchange={(e) => app.setZoom(Number((e.currentTarget as HTMLSelectElement).value))}
    >
      {#each zoomLevels as z (z)}<option value={z}>{Math.round(z * 100)}%</option>{/each}
    </select>
  </div>
  <div class="field">
    <label for="s-plots">Export plots in</label>
    <select
      id="s-plots"
      value={app.settings.plotTheme}
      title="An exported plot usually goes on white paper"
      onchange={(e) => app.setPlotTheme((e.currentTarget as HTMLSelectElement).value as PlotTheme)}
    >
      {#each plotThemes as t (t.id)}<option value={t.id}>{t.label}</option>{/each}
    </select>
  </div>
  <div class="label">Numbers</div>
  <div class="field">
    <label for="s-figures">Significant figures</label>
    <input
      autocomplete="off"
      id="s-figures"
      type="number"
      min={figuresRange[0]}
      max={figuresRange[1]}
      value={app.settings.figures}
      onchange={(e) => app.setFigures(Number((e.currentTarget as HTMLInputElement).value))}
    />
  </div>
  <div class="field">
    <span>Shown as</span>
    <span class="samples">
      {#each sample as x (x)}<span>{formatNumber(x, app.settings.figures)}</span>{/each}
    </span>
  </div>
</div>

<style>
  .page {
    overflow: auto;
    padding: var(--s4) var(--s6);
    max-width: var(--page);
  }
  .label {
    margin: var(--s4) 0 var(--s1);
  }
  .field {
    display: flex;
    align-items: center;
    height: var(--row);
    gap: var(--s2);
  }
  .field > :first-child {
    width: var(--inspector);
    color: var(--text-2);
  }
  select {
    width: var(--sections);
  }
  input[type='number'] {
    width: var(--field);
  }
  input[type='number'] {
    text-align: right;
  }
  .samples {
    display: flex;
    gap: var(--s4);
  }
</style>
