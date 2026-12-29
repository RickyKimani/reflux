<script lang="ts">
  // Models (the design's "The basis", step 8): the file's models, the
  // default first; for the one chosen, its family, its equation and options
  // each with a line on when it suits, what the report says of it, and its
  // pairs as a matrix in the file's order, each cell's source on hover and
  // set by hand below it. Every change is a reflux/edit (D5).
  import type { App } from '../app.svelte';
  import type { Doc } from '../lib/documents';
  import {
    alphas,
    cubics,
    equations,
    families,
    familyEdits,
    familyOf,
    liquids,
    missingPairs,
    mixings,
    pairKeys,
    pairList,
    pairMatrix,
    setModelKey,
    setPair,
    tableAt,
    text,
    vapours,
    waters,
    withFormat,
    type Choice,
    type Family,
    type ModelReport,
    type Operation,
    type Table,
    type Value,
  } from '../lib/basis';
  let { app, doc }: { app: App; doc: Doc } = $props();

  let values = $state<Table | null>(null);
  let stale = $state(false);
  let report = $state<{
    model: ModelReport | null;
    models: { name: string; report: ModelReport }[];
    why?: string;
  } | null>(null);
  let chosen = $state<string | null>(null); // null: [model]
  /** A change refused, with the ways on to offer (never taken unasked). */
  let refusal = $state<string | null>(null);
  let offers = $state<{ label: string; ops: Operation[] }[]>([]);
  let running = $state(false);
  // The text's version the values were read from: an edit is built from
  // values that are the text's as it is, so the form waits for them after
  // each change, as Reactions does.
  let readAt = $state(-1);
  const busy = $derived(running || readAt < doc.version);
  let cell = $state<{ i: number; j: number } | null>(null);
  let draft = $state<Record<string, string>>({});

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
      app.service
        .request<typeof report>('reflux/model', { textDocument: { uri } })
        .result.then((r) => {
          report = r;
        })
        .catch(() => {});
    }, 80);
    return () => clearTimeout(t);
  });

  const modelTable = $derived(tableAt(values ?? undefined, 'model'));
  /** The named models: [model.NAME] tables. */
  const named = $derived(
    Object.entries(modelTable ?? {})
      .filter(([, v]) => v && typeof v === 'object' && !Array.isArray(v))
      .map(([k]) => k),
  );
  const m = $derived(chosen === null ? modelTable : tableAt(modelTable ?? undefined, chosen));
  const key = $derived(chosen === null ? ['model'] : ['model', chosen]);
  const family = $derived(familyOf(m));
  const shown = $derived(
    chosen === null ? (report?.model ?? null) : (report?.models.find((x) => x.name === chosen)?.report ?? null),
  );
  const names = $derived((tableAt(values ?? undefined, 'components')?.names as Value[] | undefined)?.map(text) ?? []);
  const list = $derived(pairList(family, m));
  const pairs = $derived(shown ? (shown.eos?.pairs.length ? shown.eos.pairs : shown.pairs) : []);
  const matrix = $derived(pairMatrix(names, pairs));

  async function run(ops: Operation[], ways: { label: string; ops: Operation[] }[] = []) {
    running = true;
    refusal = null;
    offers = [];
    const r = await app.editText(doc.uri, ops);
    running = false;
    if (!r.ok) {
      refusal = r.why;
      offers = missingPairs(r.why) ? ways : [];
    }
    return r.ok;
  }
  const format = $derived(typeof values?.format === 'number' ? values.format : 1);
  const set = (name: string, value: Value) => void run(withFormat(setModelKey(key, name, value), format));
  // A switch to an activity model the bank has no pairs for is refused;
  // then UNIFAC, or the missing pairs taken as ideal, is offered.
  const toFamily = (f: Family) => {
    if (f === family) return;
    const ops = withFormat(familyEdits(key, m, f), format);
    const ways =
      f === 'activity' || f === 'mixing'
        ? [
            {
              label: 'Use UNIFAC instead',
              ops: withFormat(familyEdits(key, { ...(m ?? {}), liquid: 'UNIFAC' }, f), format),
            },
            {
              label: 'Take the missing pairs as ideal',
              ops: [...ops, { op: 'set', key: [...key, 'missing'], value: 'ideal' }],
            },
          ]
        : [];
    void run(ops, ways);
  };
  const noteOf = (choices: Choice[], v: string) => choices.find((c) => c.value === v)?.note ?? '';

  function pick(i: number, j: number) {
    if (i === j || !list) return;
    cell = { i, j };
    const c = matrix[i]?.[j];
    const ks = pairKeys(list, m);
    draft = Object.fromEntries(
      ks.map((k) => [k, c?.parameters.find((p) => p.name === k || (k === 'k' && p.name === 'kij'))?.text ?? '']),
    );
  }
  async function savePair(clear: boolean) {
    if (!cell || !list) return;
    const a = names[cell.i];
    const b = names[cell.j];
    if (!a || !b) return;
    const vals = clear
      ? null
      : Object.fromEntries(
          Object.entries(draft)
            .filter(([, v]) => v.trim() !== '')
            .map(([k, v]) => [k, list === 'kij' && Number.isFinite(Number(v)) ? Number(v) : v]),
        );
    if (await run(setPair(list, chosen, a, b, vals))) cell = null;
  }
  async function addModel() {
    let n = 1;
    while (named.includes(`model${n}`)) n++;
    if (await run([{ op: 'add', table: ['model', `model${n}`], values: { equation: 'PR' } }])) chosen = `model${n}`;
  }

  // The inspector: the pair chosen, or what the report says of the model.
  $effect(() => {
    const c = cell ? matrix[cell.i]?.[cell.j] : null;
    if (cell && names[cell.i] && names[cell.j]) {
      app.inspected = {
        uri: doc.uri,
        kind: 'models',
        title: `${names[cell.i]} – ${names[cell.j]}`,
        detail: list ?? '',
        sections: [
          {
            label: 'Parameters',
            rows: (c?.parameters ?? []).map((p) => ({ key: p.name, value: p.text, mono: true })),
            note: c ? `From ${c.source}` : 'None listed',
          },
        ],
      };
    } else if (shown) {
      app.inspected = {
        uri: doc.uri,
        kind: 'models',
        title: chosen ?? 'Default model',
        detail: shown.equation || shown.liquid,
        sections: [
          { label: 'Notes', rows: [], note: [...(shown.notes ?? []), ...(shown.warnings ?? [])].join('\n') || 'None.' },
        ],
      };
    }
  });
</script>

<div class="page">
  <nav class="models" aria-label="Models">
    <div class="label">Models</div>
    <button
      class:on={chosen === null}
      onclick={() => {
        chosen = null;
        cell = null;
      }}
    >
      Default <span class="secondary">[model]</span>
    </button>
    {#each named as n (n)}
      <button
        class:on={chosen === n}
        onclick={() => {
          chosen = n;
          cell = null;
        }}
      >
        {n} <span class="secondary">[model.{n}]</span>
      </button>
    {/each}
    <button class="push add" disabled={busy || !values} onclick={() => void addModel()}>
      Add a model for some units…
    </button>
  </nav>
  <div class="form" aria-busy={busy}>
    {#if refusal}<div class="refusal" role="alert">
        <span>{refusal}</span>{#each offers as o (o.label)}<button
            class="push"
            disabled={busy}
            onclick={() => void run(o.ops)}
          >
            {o.label}
          </button>{/each}<button
          class="push"
          onclick={() => {
            refusal = null;
            offers = [];
          }}
        >
          Dismiss
        </button>
      </div>{/if}
    {#if stale}<p class="stale">The text doesn't read as TOML just now: these are its values when it last did.</p>{/if}
    {#if !values}
      <p class="secondary">{report?.why ?? 'Reading the file…'}</p>
    {:else}
      <div class="segmented" role="radiogroup" aria-label="Family">
        {#each families as f (f.id)}
          <button
            role="radio"
            aria-checked={family === f.id}
            class:on={family === f.id}
            disabled={busy}
            onclick={() => toFamily(f.id)}
          >
            {f.label}
          </button>
        {/each}
      </div>

      <div class="fields">
        {#if family === 'eos' || family === 'mixing'}
          {@const eq = text(m?.equation)}
          {@const choices = family === 'mixing' ? cubics : equations}
          <label for="eq">Equation</label>
          <div>
            <select id="eq" value={eq} disabled={busy} onchange={(e) => set('equation', e.currentTarget.value)}>
              {#each choices as c (c.value)}<option value={c.value}>{c.label}</option>{/each}
            </select>
            <p class="note">{noteOf(choices, eq)}</p>
          </div>
          {#if eq === 'PR' || family === 'mixing'}
            {@const al = text(m?.alpha) || 'equation'}
            <label for="alpha">α function</label>
            <div>
              <select
                id="alpha"
                value={al}
                disabled={busy}
                onchange={(e) => set('alpha', e.currentTarget.value === 'equation' ? null : e.currentTarget.value)}
              >
                {#each alphas as c (c.value)}<option value={c.value}>{c.label}</option>{/each}
              </select>
              <p class="note">{noteOf(alphas, al)}</p>
            </div>
          {/if}
          {#if family === 'eos' && cubics.some((c) => c.value === eq)}
            <span class="lab">kᵢⱼ</span>
            <div>
              <label class="check">
                <input
                  type="checkbox"
                  checked={m?.kij !== false}
                  disabled={busy}
                  onchange={(e) => set('kij', e.currentTarget.checked ? null : false)}
                />
                From ChemSep's bank for {eq}
              </label>
              <p class="note">Off, every pair is 0 but those set by hand.</p>
            </div>
          {/if}
          {#if eq === 'CPA'}
            <label for="rule">Combining rule</label>
            <div>
              <select
                id="rule"
                value={text(m?.rule)}
                disabled={busy}
                onchange={(e) => set('rule', e.currentTarget.value || null)}
              >
                <option value="">The pairs' own</option><option value="CR-1">CR-1</option><option value="ECR">
                  ECR
                </option>
              </select>
              <p class="note">
                For two self-associating compounds: by default the one the file's pairs were fitted with.
              </p>
            </div>
          {/if}
          {#if family === 'mixing'}
            {@const mx = text(m?.mixing)}
            <label for="mixing">Mixing rule</label>
            <div>
              <select id="mixing" value={mx} disabled={busy} onchange={(e) => set('mixing', e.currentTarget.value)}>
                {#each mixings as c (c.value)}<option value={c.value}>{c.label}</option>{/each}
              </select>
              <p class="note">{noteOf(mixings, mx)}</p>
            </div>
          {/if}
        {/if}
        {#if family === 'activity' || family === 'mixing'}
          {@const lq = text(m?.liquid)}
          <label for="liquid">Liquid</label>
          <div>
            <select id="liquid" value={lq} disabled={busy} onchange={(e) => set('liquid', e.currentTarget.value)}>
              {#each liquids as c (c.value)}<option value={c.value}>{c.label}</option>{/each}
            </select>
            <p class="note">{noteOf(liquids, lq)}</p>
          </div>
          {#if family === 'activity'}
            {@const vp = text(m?.vapour) || 'ideal gas'}
            <label for="vapour">Vapour</label>
            <div>
              <select
                id="vapour"
                value={vp}
                disabled={busy}
                onchange={(e) => set('vapour', e.currentTarget.value === 'ideal gas' ? null : e.currentTarget.value)}
              >
                {#each vapours as c (c.value)}<option value={c.value}>{c.label}</option>{/each}
              </select>
              <p class="note">{noteOf(vapours, vp)}</p>
            </div>
            <span class="lab">Poynting</span>
            <div>
              <label class="check">
                <input
                  type="checkbox"
                  checked={m?.poynting !== false}
                  disabled={busy}
                  onchange={(e) => set('poynting', e.currentTarget.checked ? null : false)}
                /> The liquid's volume at pressure
              </label>
            </div>
          {/if}
          {#if !lq.startsWith('UNIFAC')}
            <label for="missing">A pair not listed</label>
            <div>
              <select
                id="missing"
                value={text(m?.missing) || 'refuse'}
                disabled={busy}
                onchange={(e) => set('missing', e.currentTarget.value === 'refuse' ? null : e.currentTarget.value)}
              >
                <option value="refuse">Refused, by name</option><option value="ideal">Ideal, with a warning</option>
              </select>
            </div>
          {/if}
        {/if}
        {#if family === 'water'}
          {@const eq = text(m?.equation)}
          <label for="water">Formulation</label>
          <div>
            <select id="water" value={eq} disabled={busy} onchange={(e) => set('equation', e.currentTarget.value)}>
              {#each waters as c (c.value)}<option value={c.value}>{c.label}</option>{/each}
            </select>
            <p class="note">{noteOf(waters, eq)} Water alone.</p>
          </div>
        {/if}
      </div>

      {#if shown?.warnings?.length}<div class="warn">
          {#each shown.warnings as w (w)}<p>{w}</p>{/each}
        </div>{/if}

      {#if list && names.length > 1}
        <h3>
          Pairs <span class="secondary">
            {list === 'kij'
              ? 'kᵢⱼ'
              : list === 'eos_pairs'
                ? 'the equation’s own'
                : 'each row’s parameter with the column'}; hover for the source, click to set by hand
          </span>
        </h3>
        <div class="matrix">
          <table>
            <thead>
              <tr>
                <th></th>{#each names as n (n)}<th title={n}>{n}</th>{/each}
              </tr>
            </thead>
            <tbody>
              {#each names as rn, i (rn)}
                <tr>
                  <th title={rn}>{rn}</th>
                  {#each names as cn, j (cn)}
                    {@const c = matrix[i]?.[j]}
                    {#if i === j}<td class="diag"></td>
                    {:else}
                      <td
                        class:own={c?.own}
                        class:none={!c}
                        class:sel={cell?.i === i && cell?.j === j}
                        title={c
                          ? `${c.parameters.map((p) => `${p.name} = ${p.text}`).join('\n')}\n${c.source}`
                          : 'None listed'}
                      >
                        <button
                          class="mono"
                          disabled={!list}
                          aria-label="{rn} with {cn}: {c?.text || 'none listed'}"
                          onclick={() => pick(i, j)}
                        >
                          {c?.text || '—'}
                        </button>
                      </td>
                    {/if}
                  {/each}
                </tr>
              {/each}
            </tbody>
          </table>
        </div>
        {#if cell}
          <div class="pair">
            <span class="title">{names[cell.i]} – {names[cell.j]}</span>
            {#each Object.keys(draft) as k (k)}
              <label>
                {k}
                <input
                  autocomplete="off"
                  class="mono"
                  bind:value={draft[k]}
                  spellcheck="false"
                  aria-label="{names[cell.i]} with {names[cell.j]}: {k}"
                />
              </label>
            {/each}
            <button class="push default" disabled={busy} onclick={() => void savePair(false)}>Set by hand</button>
            <button class="push" disabled={busy || !matrix[cell.i]?.[cell.j]?.own} onclick={() => void savePair(true)}>
              Use the bank’s
            </button>
            <button class="push" onclick={() => (cell = null)}>Cancel</button>
          </div>
        {/if}
      {/if}
    {/if}
  </div>
</div>

<style>
  .page {
    flex: 1;
    min-height: 0;
    display: flex;
  }
  .models {
    /* Narrower first, in a narrow pane, than the form beside it. */
    flex: 0 100 var(--tree);
    min-width: calc(1.25 * var(--field));
    display: flex;
    flex-direction: column;
    border-right: var(--line) solid var(--rule);
    background: var(--bg-chrome);
    padding-bottom: var(--s2);
  }
  .models .label {
    padding: var(--s2);
    color: var(--text-2);
    font-size: var(--text-xs);
    text-transform: uppercase;
    letter-spacing: 0.04em;
  }
  .models button:not(.push) {
    justify-content: flex-start;
    height: var(--row);
    padding: 0 var(--s2);
    border-radius: 0;
    text-align: left;
  }
  .models button.on {
    background: var(--accent-bg);
  }
  .models .add {
    margin: var(--s2);
    height: auto;
    min-height: var(--button);
    padding-block: var(--line);
    white-space: normal;
  }
  .form {
    flex: 1 1 calc(4 * var(--field));
    min-width: 0;
    overflow: auto;
    padding: var(--s3) var(--s4);
  }
  .segmented {
    display: inline-flex;
    flex-wrap: wrap;
    border: var(--line) solid var(--rule-strong);
    border-radius: var(--radius);
    margin-bottom: var(--s3);
  }
  .segmented button {
    height: var(--button);
    padding: 0 var(--s3);
    border-radius: 0;
    border: 0;
  }
  .segmented button + button {
    border-left: var(--line) solid var(--rule-strong);
  }
  .segmented button.on {
    background: var(--accent-bg);
    color: var(--text);
    font-weight: 500;
  }
  .fields {
    display: grid;
    /* In a narrow pane the names give way first, then the choices. */
    grid-template-columns: minmax(calc(0.75 * var(--field)), var(--field)) minmax(0, var(--overlay));
    gap: var(--s2) var(--s3);
    align-items: start;
  }
  .fields > label,
  .fields > .lab {
    line-height: var(--row);
    color: var(--text-2);
  }
  select {
    height: var(--row);
    width: calc(2 * var(--field));
    max-width: 100%;
  }
  .note {
    color: var(--text-2);
    font-size: var(--text-xs);
    margin-top: var(--s1);
  }
  .check {
    display: flex;
    align-items: center;
    gap: var(--s1);
    line-height: var(--row);
  }
  h3 {
    font-size: var(--text-sm);
    font-weight: 600;
    margin: var(--s4) 0 var(--s2);
  }
  h3 .secondary {
    font-weight: 400;
    margin-left: var(--s2);
  }
  .matrix {
    overflow: auto;
    max-width: 100%;
  }
  .matrix table {
    border-collapse: collapse;
  }
  .matrix th,
  .matrix td {
    height: var(--row);
    padding: 0 var(--s2);
    border: var(--line) solid var(--rule);
    white-space: nowrap;
    max-width: calc(1.5 * var(--field));
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .matrix td button {
    width: 100%;
    height: var(--row);
    padding: 0;
    border: 0;
    border-radius: 0;
    background: none;
    color: inherit;
    font: inherit;
    text-align: right;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .matrix td button:disabled {
    cursor: default;
  }
  .matrix th {
    background: var(--bg-chrome);
    font-weight: 500;
    text-align: left;
  }
  .matrix td {
    text-align: right;
    cursor: default;
    font-variant-numeric: tabular-nums;
  }
  .matrix td:hover {
    background: var(--bg-hover);
  }
  .matrix td.diag {
    background: var(--bg-sunken);
  }
  .matrix td.none {
    color: var(--text-3);
  }
  .matrix td.own {
    font-weight: 600;
  }
  .matrix td.sel {
    outline: var(--rule-2) solid var(--accent);
    outline-offset: calc(-1 * var(--rule-2));
  }
  .pair {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--s2);
    margin-top: var(--s2);
    padding: var(--s2);
    background: var(--bg-chrome);
    border: var(--line) solid var(--rule);
  }
  .pair .title {
    font-weight: 600;
    margin-right: var(--s2);
  }
  .pair label {
    display: flex;
    align-items: center;
    gap: var(--s1);
    color: var(--text-2);
  }
  .pair input {
    width: calc(1.5 * var(--field));
    height: var(--row);
  }
  .refusal {
    display: flex;
    align-items: center;
    gap: var(--s2);
    padding: var(--s1) var(--s2);
    margin-bottom: var(--s3);
    background: var(--error-bg);
    white-space: pre-wrap;
    user-select: text;
  }
  .refusal span {
    flex: 1;
  }
  .stale {
    color: var(--warn);
    margin-bottom: var(--s2);
  }
  .warn {
    margin-top: var(--s3);
    padding: var(--s2);
    background: var(--warn-bg);
  }
</style>
