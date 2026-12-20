<script lang="ts">
  // Settings: the theme, the unit set and the figures shown. Each is kept
  // between sessions and shared by every window.
  import type { App } from '../app.svelte';
  import { figuresRange } from '../lib/settings';
  import type { UnitSet } from '../lib/service';
  import { allSets } from '../lib/units';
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
      onchange={(e) => app.setTheme((e.currentTarget as HTMLSelectElement).value as 'light' | 'dark')}
    >
      <option value="light">Light</option><option value="dark">Dark</option>
    </select>
  </div>
  <div class="label">Numbers</div>
  <div class="field">
    <label for="s-units">Unit set</label>
    <select
      id="s-units"
      value={app.settings.units}
      disabled={app.serviceState !== 'ready'}
      onchange={(e) => void app.setUnits((e.currentTarget as HTMLSelectElement).value as UnitSet)}
    >
      {#each allSets(app.settings.unitSets) as s (s.name)}<option value={s.name}>{s.label}</option>{/each}
    </select>
  </div>
  <div class="field">
    <label for="s-figures">Significant figures</label>
    <input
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
  <div class="label">Solving</div>
  <div class="field">
    <label for="s-auto">Auto-solve after each edit</label>
    <input
      id="s-auto"
      type="checkbox"
      checked={app.settings.autoSolve}
      onchange={(e) => {
        app.settings.autoSolve = (e.currentTarget as HTMLInputElement).checked;
        app.save();
      }}
    />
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
  select,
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
