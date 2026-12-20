<script lang="ts">
  // Reactions (the design's "The basis", step 8): the file's sites,
  // reactions and definitions; a reaction's equation checked as it's typed
  // (its balance, ΔH°, ΔG° and K), its rate law's fields, an expression rate
  // in a small editor, the rate typeset as reflux read it, its factors at a
  // state; and which reactor runs which reaction. Every change is a
  // reflux/edit (D5).
  import temml from 'temml';
  import 'temml/dist/Temml-Local.css';
  import type { App } from '../app.svelte';
  import type { Doc } from '../lib/documents';
  import {
    bases,
    drivings,
    lawEdits,
    laws,
    writtenOut,
    newReaction,
    pers,
    reactionsOf,
    reactorSets,
    setReactionKey,
    tableAt,
    text,
    toggleReaction,
    orderKey,
    type Compound,
    type Operation,
    type Table,
    type Unknown,
    type Value,
  } from '../lib/basis';
  import { displayUnit, formatNumber } from '../lib/format';
  let { app, doc }: { app: App; doc: Doc } = $props();

  interface Row {
    label: string;
    text: string;
    plain: string;
    value: number | null;
    unit: string;
  }
  interface Rate {
    reaction: number;
    name: string;
    equation: string;
    law: string;
    plain: string;
    latex: string;
    unicode: string;
    unit: string;
    rate: number | null;
    parts: Row[];
    uses: Row[];
  }
  interface Check {
    balanced: boolean;
    why?: string;
    suggestion?: string;
    imbalances?: { element: string; left: string; right: string }[];
    standard?: { T: number; dH: number; dS: number; dG: number; ln_K: number; source: string } | null;
  }

  let values = $state<Table | null>(null);
  let rates = $state<Rate[]>([]);
  /** `kinetics check`'s findings: each a note or warning, its reaction's index or −1 for the set. */
  let findings = $state<{ severity: string; reaction: number; site: string; message: string }[]>([]);
  let ratesWhy = $state('');
  let chosen = $state<string | null>(null);
  let refusal = $state<string | null>(null);
  let busy = $state(false);
  let equation = $state('');
  let check = $state<Check | null>(null);
  let checked = '';
  let stateT = $state('900 K');
  let stateP = $state('15 bar');
  let ys = $state<Record<string, string>>({});
  let explained = $state<Rate | null>(null);
  let explainWhy = $state('');
  let snippetEl: HTMLElement | undefined = $state();

  $effect(() => {
    void doc.version;
    const uri = doc.uri;
    if (app.serviceState !== 'ready') return;
    const t = setTimeout(() => {
      app.service
        .request<{ values: Table | null }>('reflux/values', { textDocument: { uri } })
        .result.then((r) => {
          if (r.values) values = r.values;
        })
        .catch(() => {});
      app.service
        .request<{ report: { rates: Rate[] } }>('reflux/rates', { textDocument: { uri } })
        .result.then((r) => {
          rates = r.report.rates;
          ratesWhy = '';
        })
        .catch((e: unknown) => {
          ratesWhy = e instanceof Error ? e.message : String(e);
        });
      app.service
        .request<{ report: { findings: typeof findings } }>('reflux/kinetics', { textDocument: { uri } })
        .result.then((k) => {
          findings = k.report.findings;
        })
        .catch(() => {
          findings = [];
        });
    }, 120);
    return () => clearTimeout(t);
  });

  const all = $derived(reactionsOf(values));
  const sets = $derived(reactorSets(values));
  const order = $derived(all.reactions.map((r) => r.name));
  const r = $derived(all.reactions.find((x) => x.name === chosen) ?? all.reactions[0] ?? null);
  const law = $derived(text(r?.table.law));
  const index = $derived(r ? all.reactions.indexOf(r) : -1);
  const own = $derived(findings.filter((f) => f.reaction === index && index >= 0));
  const forSet = $derived(findings.filter((f) => f.reaction < 0));
  const rate = $derived(rates.find((x) => x.name === r?.name) ?? null);
  const species = $derived((tableAt(values ?? undefined, 'components')?.names as Value[] | undefined)?.map(text) ?? []);
  // The file's compounds, for their formulas and CAS numbers: a reaction's
  // orders may name a species by any of the three.
  let compounds = $state<(Compound | Unknown)[]>([]);
  $effect(() => {
    void species.length;
    const uri = doc.uri;
    if (app.serviceState !== 'ready') return;
    app.service
      .request<{ compounds: (Compound | Unknown)[] }>('reflux/compounds', { textDocument: { uri } })
      .result.then((c) => {
        compounds = c.compounds;
      })
      .catch(() => {});
  });
  const keyOf = (name: string) => orderKey(name, compounds, orders, text(r?.table.equation));
  // The rate typeset: Temml builds the MathML into the element itself, its
  // text escaped as DOM text, so no HTML is ever taken as a string.
  function typeset(el: HTMLElement, latex: string) {
    const draw = (l: string) => {
      try {
        temml.render(l, el, { displayMode: true, throwOnError: false });
      } catch {
        el.textContent = l;
      }
    };
    draw(latex);
    return { update: draw };
  }

  // The equation field follows the file's, unless it's being typed.
  let typing = false;
  $effect(() => {
    const e = text(r?.table.equation);
    if (!typing) equation = e;
  });
  // Its balance and standard values as it's typed.
  $effect(() => {
    const eq = equation.trim();
    const uri = doc.uri;
    if (!eq || app.serviceState !== 'ready') {
      check = null;
      return;
    }
    const t = setTimeout(() => {
      app.service
        .request<Check>('reflux/reaction', { textDocument: { uri }, equation: eq, T: '298.15 K' })
        .result.then((c) => {
          if (equation.trim() === eq) {
            check = c;
            checked = eq;
          }
        })
        .catch(() => {});
    }, 150);
    return () => clearTimeout(t);
  });

  async function run(ops: Operation[]) {
    busy = true;
    refusal = null;
    const res = await app.editText(doc.uri, ops);
    busy = false;
    if (!res.ok) refusal = res.why;
    return res.ok;
  }
  const set = (key: string, value: Value) => {
    if (r) void run(setReactionKey(r.name, key, value));
  };
  // An equation the check found unbalanced isn't sent: the file would
  // refuse it, and its reason is already under the field.
  const commitEquation = () => {
    const eq = equation.trim();
    if (check && !check.balanced && checked === eq) return;
    typing = false;
    if (r && eq !== text(r.table.equation)) set('equation', eq);
  };
  async function add() {
    const eq = species.length >= 2 ? `${species[0]} = ${species[1]}` : '';
    if (await run(newReaction(order, eq))) chosen = null;
  }

  // The expression rate's own small editor.
  $effect(() => {
    const host = app.host;
    const el = snippetEl;
    const name = r?.name;
    if (!host || !el || !name) return;
    const s = host.snippet(el, text(r?.table.rate), {
      label: `${name}'s rate`,
      commit: (t) => void run(setReactionKey(name, 'rate', t)),
    });
    return () => s.dispose();
  });

  async function explain() {
    if (!r) return;
    const state = [stateT, stateP, ...species.map((s) => `${s}=${ys[s] ?? ''}`).filter((x) => !x.endsWith('='))];
    explainWhy = '';
    try {
      const a = await app.service.request<{ report: { rates: Rate[] } }>('reflux/rates', {
        textDocument: { uri: doc.uri },
        state,
      }).result;
      explained = a.report.rates.find((x) => x.name === r.name) ?? null;
    } catch (e) {
      explained = null;
      explainWhy = e instanceof Error ? e.message : String(e);
    }
  }
  $effect(() => {
    // Equal fractions to start from.
    if (species.length && Object.keys(ys).length === 0)
      ys = Object.fromEntries(species.map((s) => [s, formatNumber(1 / species.length, 4)]));
  });

  // The inspector: the factors at the state, once explained.
  $effect(() => {
    const e = explained;
    if (!e) return;
    // A part named only "a term of it" is shown by its own text.
    const row = (x: Row) => {
      const plain = /^a term\b/.test(x.label);
      return {
        key: plain ? x.text : x.label,
        value: x.value === null ? '—' : formatNumber(x.value, 5),
        unit: displayUnit(x.unit),
        source: plain ? x.label : x.text,
        mono: plain,
      };
    };
    app.inspected = {
      uri: doc.uri,
      kind: 'reactions',
      title: e.name,
      detail: `at ${stateT}, ${stateP}`,
      sections: [
        {
          label: 'Rate',
          rows: [{ key: 'r', value: e.rate === null ? '—' : formatNumber(e.rate, 5), unit: displayUnit(e.unit) }],
        },
        { label: 'Its parts', rows: e.parts.map(row) },
        ...(e.uses.length ? [{ label: 'Definitions it uses', rows: e.uses.map(row) }] : []),
      ],
    };
  });

  const kTable = $derived(
    r && r.table.k && typeof r.table.k === 'object' && !Array.isArray(r.table.k) ? (r.table.k as Table) : null,
  );
  const orders = $derived(
    r && r.table.orders && typeof r.table.orders === 'object' && !Array.isArray(r.table.orders)
      ? (r.table.orders as Table)
      : {},
  );
  const kOf = $derived(text(r?.table.K));
</script>

<div class="page">
  <nav aria-label="Reactions">
    <div class="label">Reactions</div>
    {#each all.reactions as x (x.name)}
      <button
        class:on={r?.name === x.name}
        onclick={() => {
          chosen = x.name;
          explained = null;
        }}
      >
        <span>{x.name}</span><span class="secondary eq">{text(x.table.equation)}</span>
      </button>
    {/each}
    <button class="add" disabled={busy || !values} onclick={() => void add()}>New reaction</button>
    {#if all.sites.length}
      <div class="label">Sites</div>
      {#each all.sites as s (s.name)}<div class="item">
          {s.name} <span class="secondary">{text(s.table.symbol) || `theta_${s.name}`}</span>
        </div>{/each}
    {/if}
    {#if all.definitions.length}
      <div class="label">Definitions</div>
      {#each all.definitions as [k, v] (k)}<div class="item mono" title={v}>{k}</div>{/each}
    {/if}
  </nav>

  <div class="form" aria-busy={busy}>
    {#if refusal}<div class="refusal" role="alert">
        <span>{refusal}</span><button onclick={() => (refusal = null)}>Dismiss</button>
      </div>{/if}
    {#if !r}
      <p class="secondary">{values ? 'No reactions yet.' : 'Reading the file…'}</p>
    {:else}
      {#if forSet.length}<ul class="findings" aria-label="The set's findings">
          {#each forSet as f, i (i)}<li class={f.severity}>{f.site ? `${f.site}: ` : ''}{f.message}</li>{/each}
        </ul>{/if}
      <h2>{r.name}</h2>
      {#if own.length}<ul class="findings" aria-label="{r.name}'s findings">
          {#each own as f, i (i)}<li class={f.severity}>{f.message}</li>{/each}
        </ul>{/if}
      <div class="fields">
        <label for="equation">Equation</label>
        <div>
          <input
            id="equation"
            class="mono wide"
            bind:value={equation}
            spellcheck="false"
            disabled={busy}
            oninput={() => (typing = true)}
            onblur={commitEquation}
            onkeydown={(e) => {
              if (e.key === 'Enter') commitEquation();
            }}
          />
          {#if check}
            {#if check.balanced}
              <p class="ok">
                Balanced{#if check.standard}: ΔH°₂₉₈ {formatNumber(check.standard.dH / 1000, 5)} kJ/mol, ΔG°₂₉₈ {formatNumber(
                    check.standard.dG / 1000,
                    5,
                  )} kJ/mol, K₂₉₈ {formatNumber(Math.exp(check.standard.ln_K), 4)}{/if}
              </p>
            {:else}
              <p class="bad">{check.why}</p>
              {#if check.suggestion}<button
                  class="link"
                  onmousedown={(e) => e.preventDefault()}
                  onclick={() => {
                    equation = check?.suggestion ?? equation;
                    commitEquation();
                  }}
                >
                  Use {check.suggestion}
                </button>{/if}
            {/if}
          {/if}
        </div>

        <label for="law">Rate law</label>
        <div>
          <select
            id="law"
            value={law}
            disabled={busy}
            onchange={(e) => {
              const sel = e.currentTarget;
              if (!r) return;
              const whole = rate ? writtenOut(rate.plain, rate.uses, new Set(all.definitions.map(([k]) => k))) : '';
              void run(
                lawEdits(
                  r.name,
                  r.table,
                  sel.value,
                  whole,
                  all.sites.map((s) => s.name),
                ),
              ).then((ok) => {
                if (!ok) sel.value = law;
              });
            }}
          >
            {#each laws as l (l.value)}<option value={l.value}>{l.label}</option>{/each}
          </select>
          <p class="note">{laws.find((l) => l.value === law)?.note}</p>
        </div>

        {#if law !== '' && law !== 'expression'}
          <span class="lab">k</span>
          <div class="row">
            {#if kTable}
              {#each Object.keys(kTable) as part (part)}
                <label class="part">
                  {part}
                  <input
                    class="mono"
                    value={text(kTable[part])}
                    spellcheck="false"
                    disabled={busy}
                    onchange={(e) =>
                      r &&
                      void run([{ op: 'set', key: ['reaction', r.name, 'k', part], value: e.currentTarget.value }])}
                  />
                </label>
              {/each}
            {:else}
              <input
                class="mono wide"
                value={text(r.table.k)}
                spellcheck="false"
                disabled={busy}
                onchange={(e) => set('k', e.currentTarget.value)}
              />
            {/if}
          </div>
          {#if law !== 'eley_rideal'}
            <span class="lab">Orders</span>
            <div class="row">
              {#each species as s (s)}
                <label class="part">
                  {s}
                  <input
                    class="num"
                    value={orders[keyOf(s)] === undefined ? '' : String(orders[keyOf(s)])}
                    placeholder="0"
                    disabled={busy}
                    onchange={(e) => {
                      const v = e.currentTarget.value.trim();
                      if (r)
                        void run([
                          {
                            op: 'set',
                            key: ['reaction', r.name, 'orders', keyOf(s)],
                            value: v === '' ? null : Number(v),
                          },
                        ]);
                    }}
                  />
                </label>
              {/each}
            </div>
          {/if}
          <label for="K">K</label>
          <div class="row">
            <select
              id="K"
              value={kOf === 'gibbs' || kOf === 'none' ? kOf : 'own'}
              disabled={busy}
              onchange={(e) => set('K', e.currentTarget.value === 'own' ? '1' : e.currentTarget.value)}
            >
              <option value="gibbs">From the Gibbs energies</option><option value="none">
                None: irreversible
              </option><option value="own">A correlation…</option>
            </select>
            {#if kOf !== 'gibbs' && kOf !== 'none'}<input
                class="mono wide"
                value={kOf}
                spellcheck="false"
                disabled={busy}
                onchange={(e) => set('K', e.currentTarget.value)}
              />{/if}
          </div>
          <label for="driving">Driving force</label>
          <div>
            <select
              id="driving"
              value={text(r.table.driving) || 'approach'}
              disabled={busy}
              onchange={(e) => set('driving', e.currentTarget.value === 'approach' ? null : e.currentTarget.value)}
            >
              {#each drivings as d (d.value)}<option value={d.value}>{d.label}</option>{/each}
            </select>
            <p class="note mono">{drivings.find((d) => d.value === (text(r?.table.driving) || 'approach'))?.note}</p>
          </div>
          {#if law === 'lhhw' || law === 'eley_rideal'}
            <label for="site">Site</label>
            <div class="row">
              <select
                id="site"
                value={text(r.table.site)}
                disabled={busy}
                onchange={(e) => set('site', e.currentTarget.value)}
              >
                {#each all.sites as s (s.name)}<option value={s.name}>{s.name}</option>{/each}
              </select>
              <label class="part">
                power <input
                  class="num"
                  value={String(r.table.site_power ?? 1)}
                  disabled={busy}
                  onchange={(e) =>
                    set('site_power', e.currentTarget.value === '1' ? null : Number(e.currentTarget.value))}
                />
              </label>
            </div>
          {/if}
        {/if}
        {#if law !== ''}
          <label for="basis">Basis</label>
          <div class="row">
            <select
              id="basis"
              value={text(r.table.basis) || 'partial_pressure'}
              disabled={busy}
              onchange={(e) =>
                set('basis', e.currentTarget.value === 'partial_pressure' ? null : e.currentTarget.value)}
            >
              {#each bases as b (b.value)}<option value={b.value}>{b.label}</option>{/each}
            </select>
            <span class="lab">per</span><select
              value={text(r.table.per) || 'catalyst_mass'}
              disabled={busy}
              onchange={(e) => set('per', e.currentTarget.value === 'catalyst_mass' ? null : e.currentTarget.value)}
            >
              {#each pers as p (p.value)}<option value={p.value}>{p.label}, {p.note}</option>{/each}
            </select>
          </div>
        {/if}
        {#if law === 'expression'}
          <span class="lab">Rate</span>
          <div>
            <div class="snippet" bind:this={snippetEl}></div>
            <p class="note">Ctrl+Enter or leaving it writes it to the file.</p>
          </div>
        {/if}
      </div>

      {#if law !== ''}
        <h3>As reflux reads it</h3>
        {#if rate}
          <div class="typeset" aria-label={rate.unicode} use:typeset={rate.latex}></div>
          <p class="note">{rate.law}; in {displayUnit(rate.unit)}</p>
        {:else}
          <p class="note">{ratesWhy || 'The rates are read once the file loads.'}</p>
        {/if}

        <h3>At a state</h3>
        <div class="row state">
          <label class="part">T <input class="mono" bind:value={stateT} /></label>
          <label class="part">P <input class="mono" bind:value={stateP} /></label>
          {#each species as s (s)}<label class="part">y {s} <input class="num" bind:value={ys[s]} /></label>{/each}
          <button disabled={!rate} onclick={() => void explain()}>Explain</button>
        </div>
        {#if explainWhy}<p class="bad">{explainWhy}</p>{/if}
        {#if explained}<p class="note">
            r = {explained.rate === null ? '—' : formatNumber(explained.rate, 5)}
            {displayUnit(explained.unit)}: its factors are in the inspector.
          </p>{/if}
      {/if}
    {/if}

    {#if sets.length && all.reactions.length}
      <h3>Reaction sets <span class="secondary">which reactor runs which reaction</span></h3>
      <table class="sets">
        <thead>
          <tr>
            <th>Reactor</th>{#each order as n (n)}<th>{n}</th>{/each}<th></th>
          </tr>
        </thead>
        <tbody>
          {#each sets as s (s.unit)}
            <tr>
              <th>{s.unit} <span class="secondary">{s.type}</span></th>
              {#each order as n (n)}
                <td>
                  <input
                    type="checkbox"
                    aria-label="{s.unit} runs {n}"
                    checked={s.runs.has(n)}
                    disabled={busy || !s.may.has(n)}
                    onclick={(e) => {
                      e.preventDefault();
                      void run(toggleReaction(s, n, order));
                    }}
                  />
                </td>
              {/each}
              <td class="secondary">{s.explicit ? '' : 'by default, every one it can'}</td>
            </tr>
          {/each}
        </tbody>
      </table>
    {/if}
  </div>
</div>

<style>
  .page {
    flex: 1;
    min-height: 0;
    display: flex;
  }
  nav {
    width: var(--tree);
    flex: none;
    display: flex;
    flex-direction: column;
    overflow: auto;
    border-right: var(--line) solid var(--rule);
    background: var(--bg-chrome);
    padding-bottom: var(--s2);
  }
  nav .label {
    padding: var(--s2);
    color: var(--text-2);
    font-size: var(--text-xs);
    text-transform: uppercase;
    letter-spacing: 0.04em;
  }
  nav button {
    display: flex;
    flex-direction: column;
    align-items: flex-start;
    height: auto;
    padding: var(--s1) var(--s2);
    border-radius: 0;
    text-align: left;
  }
  nav button.on {
    background: var(--accent-bg);
  }
  nav .eq {
    font-size: var(--text-xs);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
    max-width: 100%;
  }
  nav .add {
    color: var(--accent);
  }
  nav .item {
    padding: 0 var(--s2);
    line-height: var(--row);
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .form {
    flex: 1;
    min-width: 0;
    overflow: auto;
    padding: var(--s3) var(--s4);
  }
  h2 {
    font-size: var(--text-md);
    font-weight: 600;
    margin-bottom: var(--s3);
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
  .fields {
    display: grid;
    grid-template-columns: var(--field) minmax(0, 1fr);
    gap: var(--s2) var(--s3);
    align-items: start;
  }
  .fields > label,
  .fields > .lab,
  .row .lab {
    line-height: var(--row);
    color: var(--text-2);
  }
  input {
    height: var(--row);
  }
  input.wide {
    width: min(100%, var(--overlay));
  }
  input.num {
    width: calc(var(--field) / 2);
    text-align: right;
  }
  select {
    height: var(--row);
    min-width: calc(1.5 * var(--field));
  }
  .row {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--s2) var(--s3);
  }
  .part {
    display: flex;
    align-items: center;
    gap: var(--s1);
    color: var(--text-2);
  }
  .part input.mono {
    width: calc(1.5 * var(--field));
  }
  .note {
    color: var(--text-2);
    font-size: var(--text-xs);
    margin-top: var(--s1);
  }
  .ok {
    color: var(--ok);
    margin-top: var(--s1);
  }
  .bad {
    color: var(--error);
    margin-top: var(--s1);
    white-space: pre-wrap;
    user-select: text;
  }
  .link {
    color: var(--accent);
    padding: 0;
    height: auto;
  }
  .snippet {
    height: calc(4 * var(--row));
    border: var(--line) solid var(--rule-strong);
    border-radius: var(--radius);
    overflow: hidden;
  }
  /* Over Temml's own stylesheet, which takes the system's maths font. */
  .typeset :global(math) {
    font-family: var(--font-math);
  }
  .typeset {
    padding: var(--s2) var(--s3);
    background: var(--bg-sunken);
    border: var(--line) solid var(--rule);
    overflow-x: auto;
    font-size: var(--text-math);
    color: var(--text);
    user-select: text;
  }
  .state button {
    border-color: var(--rule-strong);
    padding: 0 var(--s3);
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
  .refusal button {
    border-color: var(--rule-strong);
    background: var(--bg);
    padding: 0 var(--s2);
  }
  .findings {
    list-style: none;
    margin: 0 0 var(--s3);
    padding: 0;
    user-select: text;
  }
  .findings li {
    padding: var(--s1) var(--s2);
    border-left: var(--rule-2) solid var(--rule-strong);
    margin-bottom: var(--s1);
    white-space: pre-wrap;
  }
  .findings li.warning {
    border-left-color: var(--warn);
    background: var(--warn-bg);
  }
  .findings li.note {
    color: var(--text-2);
  }
  .sets {
    border-collapse: collapse;
  }
  .sets th,
  .sets td {
    height: var(--row);
    padding: 0 var(--s2);
    border: var(--line) solid var(--rule);
    white-space: nowrap;
  }
  .sets thead th {
    background: var(--bg-chrome);
    font-weight: 500;
  }
  .sets tbody th {
    text-align: left;
    font-weight: 500;
  }
  .sets td {
    text-align: center;
  }
</style>
