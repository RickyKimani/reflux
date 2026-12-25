<script lang="ts">
  // Units of measure: reflux's unit sets and the user's own, quantity by
  // quantity (docs/service.md). A set changes what's shown, never the file.
  // A set of one's own begins as a copy of the one shown; each of its units
  // is one of the service's choices for that quantity (step 8).
  import type { App } from '../app.svelte';
  import { displayUnit } from '../lib/format';
  import { allSets, quantities, type Quantity } from '../lib/units';
  let { app }: { app: App } = $props();
  const sets = $derived(allSets(app.settings.unitSets));
  const busy = $derived(app.serviceState !== 'ready');
  let why = $state<string | null>(null);

  /** A quantity's choices, each once as shown (degC and °C are one). */
  function choices(q: Quantity, current: string): string[] {
    const out: string[] = [];
    for (const u of [current, ...(app.unitChoices[q] ?? [])])
      if (!out.some((o) => displayUnit(o) === displayUnit(u))) out.push(u);
    return out;
  }

  /** Anything done after a refused name puts its reason away. */
  function then(f: () => unknown) {
    why = null;
    void f();
  }

  function rename(from: string, el: HTMLInputElement) {
    why = app.renameUnitSet(from, el.value);
    if (why) el.value = from;
  }
</script>

<div class="page">
  <table>
    <thead>
      <tr>
        <th>Quantity</th>
        {#each sets as s (s.name)}
          <th class:on={app.settings.units === s.name}>
            {#if s.own}
              <input
                autocomplete="off"
                class="name"
                value={s.name}
                aria-label="The name of {s.name}"
                spellcheck="false"
                onchange={(e) => rename(s.name, e.currentTarget)}
              />
            {/if}
            <button
              onclick={() => then(() => app.setUnits(s.name))}
              disabled={busy}
              aria-label={s.own ? `Show ${s.name}` : undefined}
              aria-pressed={app.settings.units === s.name}
            >
              {s.own ? 'Show' : s.label}
            </button>
            {#if s.own}
              <button
                class="remove"
                disabled={busy}
                aria-label="Remove {s.name}"
                onclick={() => then(() => app.removeUnitSet(s.name))}
              >
                Remove
              </button>
            {/if}
          </th>
        {/each}
      </tr>
    </thead>
    <tbody>
      {#each quantities as q (q.key)}
        <tr>
          <td>{q.label}</td>
          {#each sets as s (s.name)}
            <td class:on={app.settings.units === s.name}>
              {#if s.own}
                <select
                  value={s.units[q.key]}
                  disabled={busy}
                  aria-label="{s.name}: {q.label}"
                  onchange={(e) => {
                    const u = e.currentTarget.value;
                    then(() => app.setUnitOf(s.name, q.key, u));
                  }}
                >
                  {#each choices(q.key, s.units[q.key]) as u (u)}<option value={u}>
                      {u === '' ? '1' : displayUnit(u)}
                    </option>{/each}
                </select>
              {:else}
                {s.units[q.key] === '' ? '1' : displayUnit(s.units[q.key])}
              {/if}
            </td>
          {/each}
        </tr>
      {/each}
    </tbody>
  </table>
  {#if why}<p class="why" role="alert">{why}</p>{/if}
  <p>
    <button class="push" disabled={busy} onclick={() => then(() => app.addUnitSet(app.settings.units))}>
      New unit set from the one shown
    </button>
  </p>
  <p class="secondary">
    The unit set shown everywhere: the toolbar's, and the status bar's. The file keeps what was typed.
  </p>
</div>

<style>
  .page {
    overflow: auto;
    padding: var(--s4) var(--s6);
  }
  table {
    border-collapse: collapse;
  }
  th,
  td {
    height: var(--row);
    padding: 0 var(--s3);
    text-align: left;
    border-bottom: var(--line) solid var(--rule);
    white-space: nowrap;
  }
  th {
    font-weight: 500;
    background: var(--bg-chrome);
  }
  th button {
    padding: 0 var(--s1);
    height: var(--row);
    font-weight: 500;
  }
  th .remove {
    font-weight: 400;
    color: var(--text-2);
  }
  .name {
    width: var(--field);
    font-weight: 500;
  }
  td select {
    min-width: calc(0.75 * var(--field));
  }
  .on {
    background: var(--accent-bg);
  }
  p {
    margin-top: var(--s3);
  }
  .why {
    color: var(--error);
  }
</style>
