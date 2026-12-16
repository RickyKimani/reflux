<script lang="ts">
  // Units of measure: the service's unit sets, quantity by quantity
  // (docs/service.md). A set changes what's shown, never the file.
  import type { App } from '../app.svelte';
  import type { UnitSet } from '../lib/service';
  let { app }: { app: App } = $props();
  const quantities = ['Temperature', 'Pressure', 'Molar flow', 'Mass flow', 'Volume flow', 'Power', 'Molar enthalpy', 'Specific enthalpy', 'Fractions'];
  const sets: { id: UnitSet; name: string; units: string[] }[] = [
    { id: 'SI', name: 'SI', units: ['K', 'Pa', 'mol/s', 'kg/s', 'm³/s', 'W', 'J/mol', 'J/kg', '1'] },
    { id: 'engineering', name: 'SI, °C, bar', units: ['°C', 'bar', 'kmol/h', 'kg/h', 'm³/h', 'kW', 'kJ/mol', 'kJ/kg', '%'] },
    { id: 'field', name: 'Field', units: ['°F', 'psi', 'lbmol/h', 'lb/h', 'gal/min', 'Btu/h', 'Btu/lbmol', 'Btu/lb', '%'] },
  ];
</script>

<div class="page">
  <table>
    <thead><tr><th>Quantity</th>{#each sets as s (s.id)}<th class:on={app.settings.units === s.id}>
      <button onclick={() => void app.setUnits(s.id)} disabled={app.serviceState !== 'ready'} aria-pressed={app.settings.units === s.id}>{s.name}</button></th>{/each}</tr></thead>
    <tbody>
      {#each quantities as q, i (q)}
        <tr><td>{q}</td>{#each sets as s (s.id)}<td class:on={app.settings.units === s.id}>{s.units[i]}</td>{/each}</tr>
      {/each}
    </tbody>
  </table>
  <p class="secondary">The unit set shown everywhere: the toolbar's, and the status bar's. The file keeps what was typed.</p>
</div>

<style>
  .page { overflow: auto; padding: var(--s4) var(--s6); }
  table { border-collapse: collapse; }
  th, td { height: var(--row); padding: 0 var(--s3); text-align: left; border-bottom: var(--line) solid var(--rule); white-space: nowrap; }
  th { font-weight: 500; background: var(--bg-chrome); }
  th button { padding: 0; height: var(--row); font-weight: 500; }
  .on { background: var(--accent-bg); }
  p { margin-top: var(--s3); }
</style>
