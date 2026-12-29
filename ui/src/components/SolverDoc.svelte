<script lang="ts">
  // The Simulation tab's Solver (M13 step 17): how the flowsheet's recycles
  // and specifications are solved, the file's [solver] table. A setting put
  // back to its default leaves the file.
  import type { App } from '../app.svelte';
  import type { Table } from '../lib/basis';
  import type { Doc } from '../lib/documents';
  import { shows } from '../lib/shows';
  import { defaults, methodOf, methods, settingOf, solverOps, tearsOf, type SolverKey } from '../lib/solver';
  let { app, doc }: { app: App; doc: Doc } = $props();

  const uid = $props.id();
  let values = $state.raw<Table | null>(null);
  let stale = $state(false);
  let running = $state(false);
  // As Models: an edit is made from values that are the text's as it is.
  let readAt = $state(-1);
  const busy = $derived(running || readAt < doc.version);
  let refused = $state<{ key: SolverKey; why: string } | null>(null);

  $effect(() => {
    const version = doc.version;
    const uri = doc.uri;
    if (app.serviceState !== 'ready') return;
    const t = setTimeout(() => {
      app.service
        .request<{ values: Table | null; stale: boolean }>('reflux/values', { textDocument: { uri } })
        .result.then((r) => {
          values = r.values;
          stale = r.stale;
        })
        .catch(() => {})
        .finally(() => (readAt = Math.max(readAt, version)));
    }, 80);
    return () => clearTimeout(t);
  });

  const method = $derived(methodOf(values));
  const tears = $derived(tearsOf(values));

  async function set(key: SolverKey, field: HTMLInputElement) {
    const made = solverOps(values, key, field.value);
    if ('why' in made) {
      refused = { key, why: made.why };
      return;
    }
    refused = null;
    if (!made.ops.length) {
      // Its default typed out: shown as the default is.
      if (key !== 'method') field.value = '';
      return;
    }
    running = true;
    const r = await app.editText(doc.uri, made.ops);
    running = false;
    if (!r.ok) {
      refused = { key, why: r.why };
      if (key === 'method') field.checked = false;
    }
  }
</script>

{#snippet number(key: 'tol' | 'max_iterations', label: string, note: string)}
  <label for="{uid}-{key}">{label}</label>
  <div>
    <input
      id="{uid}-{key}"
      type="text"
      autocomplete="off"
      spellcheck="false"
      class="num"
      class:invalid={refused?.key === key}
      aria-invalid={refused?.key === key}
      aria-describedby="{uid}-{key}-note"
      placeholder={defaults[key]}
      use:shows={settingOf(values, key)}
      onchange={(e) => void set(key, e.currentTarget)}
    />
    <p class="note" class:why={refused?.key === key} id="{uid}-{key}-note">
      {refused?.key === key ? refused.why : note}
    </p>
  </div>
{/snippet}

<div class="form" aria-busy={busy}>
  {#if stale}<p class="stale">The text doesn't read as TOML just now: these are its values when it last did.</p>{/if}
  {#if !values}
    <p class="secondary">Reading the file…</p>
  {:else}
    <fieldset>
      <legend>Recycles and specifications are solved by</legend>
      {#each methods as m (m.value)}
        <label class="way">
          <input
            type="radio"
            name="{uid}-method"
            value={m.value}
            checked={method === m.value}
            disabled={busy}
            onchange={(e) => void set('method', e.currentTarget)}
          />
          <span>
            {m.label}{#if m.value === defaults.method}<span class="secondary">&nbsp;· unless chosen</span>{/if}
            <span class="note">{m.note}</span>
          </span>
        </label>
      {/each}
      {#if refused?.key === 'method'}<p class="note why" role="alert">{refused.why}</p>{/if}
    </fieldset>
    <div class="fields">
      {@render number('tol', 'Tolerance', 'How far a recycle may still move in a pass, as a part of its size.')}
      {@render number('max_iterations', 'Most passes', 'After these it stops and says which stream was still moving.')}
      {#if tears.length}
        <span class="lab">Torn at</span>
        <div>
          <span class="mono">{tears.join(', ')}</span>
          <p class="note">The streams its loops begin from, as the text has them. Others are added if it needs them.</p>
        </div>
      {/if}
    </div>
  {/if}
</div>

<style>
  .form {
    flex: 1;
    min-width: 0;
    overflow: auto;
    padding: var(--s3) var(--s4);
  }
  fieldset {
    border: 0;
    margin: 0 0 var(--s4);
    padding: 0;
    max-width: calc(var(--field) + var(--overlay));
  }
  legend {
    padding: 0;
    margin-bottom: var(--s2);
    color: var(--text-2);
  }
  .way {
    display: flex;
    gap: var(--s2);
    align-items: baseline;
    padding: var(--s1) 0;
  }
  .way input {
    align-self: flex-start;
    margin: var(--s1) 0 0;
  }
  .way .note {
    display: block;
  }
  .fields {
    display: grid;
    grid-template-columns: var(--field) minmax(0, var(--overlay));
    gap: var(--s2) var(--s3);
    align-items: start;
  }
  .fields > label,
  .fields > .lab {
    line-height: var(--row);
    color: var(--text-2);
  }
  .note {
    color: var(--text-2);
    font-size: var(--text-xs);
    margin-top: var(--s1);
  }
  .note.why {
    color: var(--error);
  }
  .num {
    width: var(--field);
    text-align: right;
  }
  .num.invalid {
    border-color: var(--error);
  }
</style>
