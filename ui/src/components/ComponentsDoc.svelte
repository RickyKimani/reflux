<script lang="ts">
  // Components (the design's "The basis", step 8): one list, the flowsheet's
  // compounds ticked at the top in its order, the database's matches for
  // what's typed below them. Ticking adds, unticking removes (with its uses
  // when the file uses it, asked first), the arrows reorder; each change is
  // a reflux/edit, one step to undo. The selection's identity, constants
  // and sources go to the inspector.
  import type { App } from '../app.svelte';
  import type { Doc } from '../lib/documents';
  import {
    addCompound,
    constant,
    constantColumns,
    constantUnit,
    coverageColumns,
    isUnknown,
    moveCompound,
    notIn,
    removeCompound,
    fileName,
    shownConstant,
    type Compound,
    type Operation,
    type Unknown,
  } from '../lib/basis';
  import { counted } from '../lib/format';
  import { setNamed } from '../lib/units';
  import Icon from './Icon.svelte';
  let { app, doc }: { app: App; doc: Doc } = $props();

  let own = $state<(Compound | Unknown)[]>([]);
  let query = $state('');
  let matches = $state<Compound[]>([]);
  /** What they answer: what's typed since is still being searched for. */
  let answered = $state('');
  let selected = $state<string | null>(null);
  let running = $state(false);
  // The text's version the list was read from: a change is built from a list
  // that is the text's as it is (a second move made from the list before the
  // first moved the wrong compound), so the form waits for it after each.
  let readAt = $state(-1);
  const busy = $derived(running || readAt < doc.version);
  /** A change refused, and for a removal, the removal with its uses to offer. */
  let refusal = $state<{ why: string; retry: Operation[] | null } | null>(null);
  let search: HTMLInputElement | undefined = $state();

  // The file's compounds, again whenever its text moves on.
  $effect(() => {
    const version = doc.version;
    const uri = doc.uri;
    if (app.serviceState !== 'ready') return;
    const t = setTimeout(() => {
      app.service
        .request<{ compounds: (Compound | Unknown)[] }>('reflux/compounds', { textDocument: { uri } })
        .result.then((r) => {
          own = r.compounds;
        })
        .catch(() => {})
        // A text that doesn't load keeps the last list, and frees the form.
        .finally(() => (readAt = Math.max(readAt, version)));
    }, 80);
    return () => clearTimeout(t);
  });
  // The database's, for what's typed.
  $effect(() => {
    const q = query.trim();
    if (app.serviceState !== 'ready' || q === '') {
      matches = [];
      answered = '';
      return;
    }
    let t: ReturnType<typeof setTimeout>;
    // Something else typed since, or the page closed.
    let over = false;
    const ask = () => {
      app.service
        .request<{ compounds: Compound[] }>('reflux/compounds', { query: q })
        .result.then((r) => {
          if (over) return;
          matches = r.compounds;
          answered = q;
        })
        // Not answered: asked again, for as long as it's what's typed.
        .catch(() => {
          if (!over) t = setTimeout(ask, 1000);
        });
    };
    t = setTimeout(ask, 120);
    return () => {
      over = true;
      clearTimeout(t);
    };
  });

  const found = $derived(notIn(matches, own));
  const nameOf = (c: Compound | Unknown) => c.as ?? (isUnknown(c) ? c.as : c.name);
  const keyOf = (c: Compound | Unknown) => (isUnknown(c) ? `?${c.as}` : c.cas);

  async function run(ops: Operation[], retry: Operation[] | null = null, said = '') {
    running = true;
    refusal = null;
    const r = await app.editText(doc.uri, ops);
    running = false;
    if (!r.ok) refusal = { why: said ? `${said}: ${r.why}` : r.why, retry };
  }
  const add = (c: Compound) => {
    void run(addCompound(fileName(c.name))).then(() => {
      selected = c.cas;
    });
  };
  // Removed alone first: the file refuses it where it's used, and then the
  // removal with its uses (fractions scaled, pairs and reactions gone, each
  // said) is offered, never made unasked.
  const remove = (c: Compound | Unknown) => {
    const n = nameOf(c);
    void run(removeCompound(n, false), removeCompound(n, true), `${n} is used in the file`);
  };
  const move = (i: number, by: number) => {
    const c = own[i];
    if (c) void run(moveCompound(nameOf(c), i + by));
  };

  // The inspector: the selected compound's record.
  $effect(() => {
    const c = [...own, ...found].find((x) => keyOf(x) === selected);
    if (!c) {
      if (app.inspected?.kind === 'components' && app.inspected.uri === doc.uri) app.inspected = null;
      return;
    }
    if (isUnknown(c)) {
      app.inspected = {
        uri: doc.uri,
        kind: 'components',
        title: c.as,
        detail: 'not found',
        sections: [{ label: 'Why', rows: [], note: c.why }],
      };
      return;
    }
    app.inspected = {
      uri: doc.uri,
      kind: 'components',
      title: c.name,
      detail: c.formula,
      sections: [
        {
          label: 'Identity',
          rows: [
            { key: 'Formula', value: c.formula },
            { key: 'CAS', value: c.cas, mono: true },
            ...(c.structure ? [{ key: 'Structure', value: c.structure, mono: true }] : []),
            ...(c.smiles ? [{ key: 'SMILES', value: c.smiles, mono: true }] : []),
            ...(c.aliases.length ? [{ key: 'Also', value: c.aliases.join(', ') }] : []),
            ...(c.as && c.as !== c.name ? [{ key: 'The file says', value: c.as }] : []),
          ],
        },
        {
          label: 'Constants',
          rows: c.constants.map((k) => {
            const s = shownConstant(k);
            return { key: k.name === 'omega' ? 'ω' : k.name, value: s.text, unit: s.unit, source: k.source };
          }),
        },
        {
          label: 'Parameters for',
          rows: c.models.map((m) => ({
            key: m.model,
            value: m.has ? 'yes' : 'none',
            ...(m.source ? { source: m.source } : {}),
          })),
        },
        { label: 'Source', rows: [{ key: 'File', value: c.file, mono: true }] },
      ],
    };
  });

  const headers: Record<string, string> = { 'molar mass': 'M', Tc: 'Tc', Pc: 'Pc', omega: 'ω' };
  const set = $derived(setNamed(app.settings.units, app.settings.unitSets).units);
  const covered = (c: Compound, m: string) => c.models.find((x) => x.model === m || x.model.startsWith(`${m},`));

  function keys(e: KeyboardEvent) {
    if (e.key === 'Enter' && found[0]) {
      add(found[0]);
      query = '';
    }
    if (e.key === 'Escape') query = '';
  }
</script>

<div class="bar">
  <label class="find">
    <Icon name="search" />
    <input
      autocomplete="off"
      bind:this={search}
      bind:value={query}
      onkeydown={keys}
      placeholder="Add a compound: name, formula or CAS number"
      aria-label="Find a compound"
      spellcheck="false"
    />
  </label>
  <span class="secondary total">{counted(own.length, 'component')}</span>
</div>
{#if refusal}
  <div class="refusal" role="alert">
    <span>{refusal.why}</span>
    {#if refusal.retry}
      <button class="push" onclick={() => refusal?.retry && void run(refusal.retry)}>Remove it with its uses</button>
    {/if}
    <button class="push" onclick={() => (refusal = null)}>Dismiss</button>
  </div>
{/if}
<div class="table" aria-busy={busy}>
  <table>
    <thead>
      <tr>
        <th class="tick"></th><th class="n">#</th><th>Name</th><th>Formula</th><th>CAS</th>
        {#each constantColumns as k (k)}<th class="num">
            {headers[k]}<span class="u">{constantUnit(k, set)}</span>
          </th>{/each}
        {#each coverageColumns as m (m)}<th class="cov">{m}</th>{/each}
        <th class="act"></th>
      </tr>
    </thead>
    <tbody>
      {#each own as c, i (keyOf(c))}
        <tr class:sel={selected === keyOf(c)} onclick={() => (selected = keyOf(c))}>
          <td class="tick">
            <input
              type="checkbox"
              checked
              aria-label="Remove {nameOf(c)}"
              disabled={busy || own.length < 2}
              onclick={(e) => {
                e.preventDefault();
                remove(c);
              }}
            />
          </td>
          <td class="n">{i + 1}</td>
          {#if isUnknown(c)}
            <td class="name bad" title={c.why}>{c.as}</td><td
              colspan={3 + constantColumns.length + coverageColumns.length}
              class="why"
            >
              {c.why}
            </td>
          {:else}
            <td class="name" title={c.as && c.as !== c.name ? `The file says “${c.as}”` : ''}>{c.name}</td>
            <td>{c.formula}</td><td class="mono">{c.cas}</td>
            {#each constantColumns as k (k)}{@const v = shownConstant(constant(c, k))}<td
                class="num"
                title={constant(c, k)?.source ?? ''}
              >
                {v.text}
              </td>{/each}
            {#each coverageColumns as m (m)}{@const cv = covered(c, m)}<td class="cov" title={cv?.source ?? ''}>
                {#if cv?.has}<Icon name="check" label="has {m} parameters" />{:else}<span class="none">—</span>{/if}
              </td>{/each}
          {/if}
          <td class="act">
            <button
              title="Move up"
              disabled={busy || i === 0}
              onclick={(e) => {
                e.stopPropagation();
                move(i, -1);
              }}
            >
              <Icon name="up" label="Move up" />
            </button>
            <button
              title="Move down"
              disabled={busy || i === own.length - 1}
              onclick={(e) => {
                e.stopPropagation();
                move(i, 1);
              }}
            >
              <Icon name="down" label="Move down" />
            </button>
          </td>
        </tr>
      {/each}
      {#if query.trim() !== ''}
        <tr class="divider">
          <td colspan={7 + constantColumns.length + coverageColumns.length}>
            {answered !== query.trim()
              ? 'Searching the database…'
              : found.length
                ? `In the database: ${counted(found.length, 'match', 'matches')}${found.length >= 50 ? ', the first 50' : ''}`
                : 'No compound in the database matches.'}
          </td>
        </tr>
        {#each found as c (c.cas)}
          <tr class="match" class:sel={selected === c.cas} onclick={() => (selected = c.cas)} ondblclick={() => add(c)}>
            <td class="tick">
              <input
                type="checkbox"
                aria-label="Add {c.name}"
                disabled={busy}
                onclick={(e) => {
                  e.preventDefault();
                  add(c);
                }}
              />
            </td>
            <td class="n"></td>
            <td class="name">{c.name}</td><td>{c.formula}</td><td class="mono">{c.cas}</td>
            {#each constantColumns as k (k)}{@const v = shownConstant(constant(c, k))}<td
                class="num"
                title={constant(c, k)?.source ?? ''}
              >
                {v.text}
              </td>{/each}
            {#each coverageColumns as m (m)}{@const cv = covered(c, m)}<td class="cov" title={cv?.source ?? ''}>
                {#if cv?.has}<Icon name="check" label="has {m} parameters" />{:else}<span class="none">—</span>{/if}
              </td>{/each}
            <td class="act">
              <button
                title="Add to the flowsheet"
                disabled={busy}
                onclick={(e) => {
                  e.stopPropagation();
                  add(c);
                }}
              >
                <Icon name="add" label="Add" />
              </button>
            </td>
          </tr>
        {/each}
      {:else if own.length === 0}
        <tr class="divider">
          <td colspan={7 + constantColumns.length + coverageColumns.length}>
            {readAt < 0 ? 'Reading…' : 'No components yet: type a name, a formula or a CAS number above.'}
          </td>
        </tr>
      {/if}
    </tbody>
  </table>
</div>

<style>
  .bar {
    display: flex;
    align-items: center;
    gap: var(--s3);
    height: var(--doc-bar);
    padding: 0 var(--s2);
    flex: none;
    background: var(--bg-chrome);
    border-bottom: var(--line) solid var(--rule);
  }
  .find {
    display: flex;
    align-items: center;
    gap: var(--s1);
    flex: 0 1 var(--overlay);
    height: var(--row);
    padding: 0 var(--s1);
    background: var(--bg);
    border: var(--line) solid var(--rule-strong);
    border-radius: var(--radius);
  }
  .total {
    flex: none;
  }
  .find:focus-within {
    border-color: var(--accent);
  }
  .find input {
    flex: 1;
    border: 0;
    outline: none;
    background: none;
    height: 100%;
    padding: 0;
  }
  .refusal {
    display: flex;
    align-items: center;
    gap: var(--s2);
    min-height: var(--doc-bar);
    padding: var(--s1) var(--s2);
    background: var(--error-bg);
    border-bottom: var(--line) solid var(--rule);
    white-space: pre-wrap;
    user-select: text;
  }
  .refusal span {
    flex: 1;
  }
  .table {
    flex: 1;
    min-height: 0;
    overflow: auto;
  }
  table {
    border-collapse: collapse;
    min-width: 100%;
  }
  thead th {
    position: sticky;
    top: 0;
    z-index: 1;
    background: var(--bg-chrome);
    font-weight: 500;
    text-align: left;
    height: var(--row);
    padding: 0 var(--s2);
    border-bottom: var(--line) solid var(--rule);
    white-space: nowrap;
  }
  td {
    height: var(--row);
    padding: 0 var(--s2);
    border-bottom: var(--line) solid var(--rule);
    white-space: nowrap;
  }
  tbody tr:hover {
    background: var(--bg-hover);
  }
  tr.sel,
  tr.sel:hover {
    background: var(--accent-bg);
  }
  .num {
    text-align: right;
    font-variant-numeric: tabular-nums;
  }
  th.num {
    text-align: right;
  }
  .u {
    color: var(--text-2);
    font-size: var(--text-xs);
    margin-left: var(--s1);
    font-weight: 400;
  }
  .n {
    color: var(--text-3);
    text-align: right;
    width: 2em;
  }
  .tick {
    width: 1.5em;
  }
  .cov {
    text-align: center;
    color: var(--ok);
  }
  th.cov {
    color: var(--text);
  }
  .cov .none {
    color: var(--text-3);
  }
  .name {
    font-weight: 500;
  }
  .bad {
    color: var(--error);
  }
  .why {
    color: var(--error);
    white-space: normal;
  }
  .match .name {
    font-weight: 400;
  }
  .divider td {
    color: var(--text-2);
    background: var(--bg-sunken);
    font-size: var(--text-xs);
    text-transform: uppercase;
    letter-spacing: 0.04em;
  }
  .act {
    width: 1%;
    text-align: right;
  }
  .act button {
    width: var(--row);
    height: var(--row);
    padding: 0;
    visibility: hidden;
  }
  tr:hover .act button,
  tr.sel .act button,
  .act button:focus-visible {
    visibility: visible;
  }
</style>
