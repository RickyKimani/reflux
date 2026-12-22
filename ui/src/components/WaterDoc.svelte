<script lang="ts">
  // Tools › Steam table (step 9): water at a state given by two of T, P, h,
  // s, x and ρ, by IAPWS-95 or IF97, as `reflux water A B [--if97]` gives
  // it. Each value is typed with its unit (`450 degC`, `2800 kJ/kg`); the
  // answer is in the session's units.
  import type { App } from '../app.svelte';
  import type { ResultTable } from '../lib/runs';
  import { displayUnit, formatNumber } from '../lib/format';
  import { tsv } from '../lib/runs';
  let { app }: { app: App } = $props();

  const given = [
    { id: 'T', label: 'Temperature, T' },
    { id: 'P', label: 'Pressure, P' },
    { id: 'h', label: 'Enthalpy, h' },
    { id: 's', label: 'Entropy, s' },
    { id: 'x', label: 'Vapour fraction, x' },
    { id: 'rho', label: 'Density, ρ' },
  ];
  const names: Record<string, string> = {
    T: 'Temperature',
    P: 'Pressure',
    rho: 'Density',
    v: 'Specific volume',
    h: 'Enthalpy',
    s: 'Entropy',
    u: 'Internal energy',
    cv: 'Cv',
    cp: 'Cp',
    w: 'Speed of sound',
    mu: 'Viscosity',
    lambda: 'Thermal conductivity',
  };
  let a = $state({ q: 'T', value: '450 degC' });
  let b = $state({ q: 'P', value: '40 bar' });
  let if97 = $state(false);
  let busy = $state(false);
  let why = $state('');
  let answer = $state<{ report: Record<string, unknown>; tables: ResultTable[] } | null>(null);

  const table = $derived(answer?.tables.find((t) => t.name === 'state') ?? null);
  const rows = $derived(
    table
      ? table.columns.map((c, i) => ({
          name: names[c.name] ?? c.name,
          unit: c.unit,
          value: table.rows[0]?.values[i] ?? null,
        }))
      : [],
  );
  const notes = $derived(
    Array.isArray(answer?.report.notes) ? (answer.report.notes as unknown[]).filter((n) => typeof n === 'string') : [],
  );
  const word = (k: string) => (typeof answer?.report[k] === 'string' ? (answer.report[k] as string) : '');

  async function calculate() {
    busy = true;
    why = '';
    try {
      answer = await app.service.request<{ report: Record<string, unknown>; tables: ResultTable[] }>('reflux/water', {
        a: `${a.q}=${a.value.trim()}`,
        b: `${b.q}=${b.value.trim()}`,
        if97,
      }).result;
    } catch (e) {
      answer = null;
      why = e instanceof Error ? e.message : String(e);
    }
    busy = false;
  }
  const copy = () =>
    void app.copy(tsv([['quantity', 'value', 'unit'], ...rows.map((r) => [r.name, String(r.value ?? ''), r.unit])]));
</script>

<div class="page">
  <div class="label">Water at a state</div>
  {#each [a, b] as g, i (i)}
    <div class="field">
      <select aria-label="Property {i + 1}" bind:value={g.q}>
        {#each given as o (o.id)}<option value={o.id}>{o.label}</option>{/each}
      </select>
      <input aria-label="Value {i + 1}" bind:value={g.value} onkeydown={(e) => e.key === 'Enter' && void calculate()} />
    </div>
  {/each}
  <div class="field">
    <label><input type="radio" name="formulation" checked={!if97} onchange={() => (if97 = false)} /> IAPWS-95</label>
    <label><input type="radio" name="formulation" checked={if97} onchange={() => (if97 = true)} /> IF97</label>
    <span class="grow"></span>
    <button class="primary" disabled={busy || app.serviceState !== 'ready'} onclick={() => void calculate()}>
      Calculate
    </button>
  </div>
  {#if why}<p class="bad" role="alert">{why}</p>{/if}
  {#if answer && table}
    <div class="label">
      {word('phase') || 'State'}<span class="secondary">{` · ${word('formulation')}`}</span>
    </div>
    <table aria-label="Water's state">
      <tbody>
        {#each rows as r (r.name)}<tr>
            <td>{r.name}</td>
            <td class="num">{typeof r.value === 'string' ? r.value : formatNumber(r.value, app.settings.figures)}</td>
            <td class="secondary">{r.unit === '' || r.unit === '1' ? '' : displayUnit(r.unit)}</td>
          </tr>{/each}
      </tbody>
    </table>
    {#each notes as n, i (i)}<p class="secondary">{n}</p>{/each}
    <div class="field"><span class="grow"></span><button onclick={copy}>Copy</button></div>
  {/if}
</div>

<style>
  .page {
    max-width: calc(var(--tree) * 2.5);
    padding: var(--s4);
    display: flex;
    flex-direction: column;
    gap: var(--s2);
  }
  .label {
    margin-top: var(--s2);
  }
  .field {
    display: flex;
    align-items: center;
    gap: var(--s2);
  }
  .field select {
    width: calc(var(--s6) * 8);
  }
  .field input:not([type]) {
    flex: 1;
  }
  .field label {
    display: flex;
    align-items: center;
    gap: var(--s1);
  }
  .grow {
    flex: 1;
  }
  .primary {
    padding: 0 var(--s3);
    border-color: var(--rule-strong);
    background: var(--bg);
  }
  .bad {
    color: var(--error);
    margin: 0;
  }
  p {
    margin: 0;
  }
  table {
    border-collapse: collapse;
  }
  td {
    height: var(--row);
    padding: 0 var(--s2);
    border-bottom: var(--line) solid var(--rule);
  }
  .num {
    text-align: right;
    min-width: calc(var(--s6) * 5);
  }
</style>
