<script lang="ts">
  // Reactions (the design's "The basis", step 8, and the owner's notes,
  // approved on 2026-12-21): the file's sites, reactions and definitions; a
  // reaction's equation typeset, edited in a table of the simulation's
  // compounds and checked as it changes (its balance, ΔH°, ΔG° and K); its
  // type (the application's: conversion, equilibrium or kinetic) and the
  // reactors that run it; a rate law's fields in groups, an expression rate
  // in a small editor, the rate typeset as reflux read it, its factors at a
  // state; which reactor runs which reaction, and each conversion's base
  // component and conversion. Every change is a reflux/edit (D5).
  import { typeset } from '../typeset';
  import type { App } from '../app.svelte';
  import type { Doc } from '../lib/documents';
  import {
    basisEdits,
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
  import Mark from './Mark.svelte';
  import {
    compoundOf,
    equationLatex,
    equationUnicode,
    fromStoichiometry,
    kindOf,
    kinds,
    massAction,
    parseEquation,
    reactants,
    reversible,
    setSteps,
    signedCoefficient,
    stepsOf,
    stoichiometry,
    usesOf,
    type Kind,
    type Stoichiometry,
  } from '../lib/reaction';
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
  /** What the check adds at the state explained: where each reversible rate stops against equilibrium. */
  let atState = $state<typeof findings>([]);
  let ratesWhy = $state('');
  let chosen = $state<string | null>(null);
  let refusal = $state<string | null>(null);
  let running = $state(false);
  // The text's version the values were read from: an edit is made from
  // values that are the text's as it is, so the form waits for them after
  // each change (a reactor's steps are written whole, from them).
  let valuesAt = $state(-1);
  const busy = $derived(running || valuesAt < doc.version);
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
    const version = doc.version;
    const uri = doc.uri;
    if (app.serviceState !== 'ready') return;
    const t = setTimeout(() => {
      app.service
        .request<{ values: Table | null }>('reflux/values', { textDocument: { uri } })
        .result.then((r) => {
          if (r.values) values = r.values;
          // A text that doesn't load keeps the last values, and frees the form.
          valuesAt = Math.max(valuesAt, version);
        })
        .catch(() => (valuesAt = Math.max(valuesAt, version)));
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
    running = true;
    refusal = null;
    const res = await app.editText(doc.uri, ops);
    running = false;
    if (!res.ok) refusal = res.why;
    return res.ok;
  }
  const set = (key: string, value: Value) => {
    if (key === 'k') refit = null;
    if (r) void run(setReactionKey(r.name, key, value));
  };
  // A basis or per changed, k's unit with it; the select put back if refused.
  let refit = $state<string | null>(null);
  function rebase(key: 'basis' | 'per', sel: HTMLSelectElement, standard: string) {
    if (!r) return;
    const name = r.name;
    const was = text(r.table[key]) || standard;
    const { ops, rewritten } = basisEdits(name, r.table, key, sel.value === standard ? null : sel.value);
    void run(ops).then((ok) => {
      if (!ok) sel.value = was;
      else if (rewritten) refit = name;
    });
  }
  // One of k's parts (A, Ea) set: k as the user has it now.
  function setK(part: string, value: string) {
    refit = null;
    if (r) void run([{ op: 'set', key: ['reaction', r.name, 'k', part], value }]);
  }
  // An equation the check found unbalanced isn't sent: the file would
  // refuse it, and its reason is already under the field.
  const commitEquation = () => {
    const eq = equation.trim();
    if (check && !check.balanced && checked === eq) return;
    typing = false;
    if (r && eq !== text(r.table.equation)) set('equation', eq);
  };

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
    // kinetics check at the state: each reversible rate followed to where it stops.
    try {
      const k = await app.service.request<{ report: { findings: typeof findings } }>('reflux/kinetics', {
        textDocument: { uri: doc.uri },
        state,
      }).result;
      atState = k.report.findings.filter((f) => !findings.some((g) => g.message === f.message));
    } catch {
      atState = [];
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

  // What it is and who runs it: the application's, the file keeps no type.
  let chosenKinds = $state<Record<string, Kind>>({});
  const uses = $derived(r ? usesOf(r.name, values) : []);
  const kind = $derived(kindOf(law, uses, r ? chosenKinds[r.name] : undefined));
  const known = (sp: string) =>
    species.some((x) => x.toLowerCase() === sp.toLowerCase()) || compoundOf(sp, compounds) !== null;
  const terms = $derived(parseEquation(text(r?.table.equation), known));
  const shown = $derived(terms ? equationLatex(terms, compounds, reversible(kind, kOf)) : '');
  const shownText = $derived(terms ? equationUnicode(terms, compounds, reversible(kind, kOf)) : '');

  /** A type chosen: to or from kinetic, the rate law set or taken out; else the form alone. */
  function chooseKind(to: Kind) {
    if (!r || to === kind) return;
    const name = r.name;
    if (to === 'kinetic')
      void run(
        lawEdits(
          name,
          r.table,
          'power_law',
          '',
          all.sites.map((x) => x.name),
        ),
      );
    else if (kind === 'kinetic')
      void run(lawEdits(name, r.table, '', '', [])).then((ok) => ok && (chosenKinds[name] = to));
    else chosenKinds[name] = to;
  }

  // The equation's table: open while it's edited, its rows the simulation's compounds.
  let table = $state<Stoichiometry[] | null>(null);
  // The kind of a new reaction being made, its table open and nothing in the file yet.
  let adding = $state<Kind | null>(null);
  const draft = $derived(table ? fromStoichiometry(table, adding ? [] : (terms ?? []), compounds) : null);
  const left = $derived(table && terms && !adding ? stoichiometry(terms, species, compounds).unmatched : []);
  const badCoefficient = $derived(table?.some((x) => signedCoefficient(x.coefficient) === undefined) ?? false);
  function editEquation() {
    if (!terms) {
      table = species.map((name) => ({ name, formula: compoundOf(name, compounds)?.formula ?? '', coefficient: '' }));
      return;
    }
    table = stoichiometry(terms, species, compounds).rows;
  }
  // The table's equation is checked as it changes, as a typed one was.
  $effect(() => {
    if (table && draft !== null) {
      typing = true;
      equation = draft;
    }
  });
  function applyTable() {
    if (draft === null) return;
    equation = draft;
    commitEquation();
    if (!(check && !check.balanced && checked === draft)) table = null;
  }
  function cancelTable() {
    table = null;
    adding = null;
    typing = false;
    equation = text(r?.table.equation);
  }

  // Conversion reactors: their steps, by reaction, for the sets' table.
  const converters = $derived(
    Object.entries(tableAt(values ?? undefined, 'unit') ?? {})
      .filter(
        ([, u]) =>
          typeof u === 'object' && u !== null && !Array.isArray(u) && text((u as Table).type) === 'conversion_reactor',
      )
      .map(([unit, u]) => ({ unit, steps: stepsOf(u as Table) })),
  );
  function toggleStep(unit: string, reaction: string) {
    const c = converters.find((x) => x.unit === unit);
    if (!c) return;
    const there = c.steps.some((x) => x.reaction === reaction);
    const t = parseEquation(text(all.reactions.find((x) => x.name === reaction)?.table.equation), known);
    const key = t ? (reactants(t, species, compounds)[0] ?? '') : '';
    void run(
      setSteps(
        unit,
        there ? c.steps.filter((x) => x.reaction !== reaction) : [...c.steps, { reaction, key, conversion: 0 }],
      ),
    );
  }
  function setStep(unit: string, i: number, field: 'key' | 'conversion', value: Value) {
    const c = converters.find((x) => x.unit === unit);
    const st = c?.steps[i];
    if (!c || !st) return;
    void run(
      setSteps(
        unit,
        c.steps.map((x, k) => (k === i ? { ...x, [field]: value } : x)),
      ),
    );
  }
  const stepKeys = (reaction: string) => {
    const t = parseEquation(text(all.reactions.find((x) => x.name === reaction)?.table.equation), known);
    return t ? reactants(t, species, compounds) : [];
  };

  // A new reaction is its table first: the file has it once its equation
  // balances (a rated reaction's must, for the file to load).
  function addOf(k: Kind) {
    adding = k;
    typing = true;
    equation = '';
    table = species.map((name) => ({ name, formula: compoundOf(name, compounds)?.formula ?? '', coefficient: '' }));
  }
  async function addReaction() {
    const k = adding;
    const eq = draft;
    if (k === null || eq === null || (check && !check.balanced && checked === eq)) return;
    const t = parseEquation(eq, known);
    const ops = newReaction(order, eq, k === 'kinetic' && t ? massAction(t) : undefined);
    const name = String((ops[0]?.table as string[] | undefined)?.[1] ?? '');
    if (await run(ops)) {
      chosen = name;
      if (k !== 'kinetic') chosenKinds[name] = k;
      adding = null;
      table = null;
      typing = false;
    }
  }
</script>

{#snippet stoichTable(apply: string, onapply: () => void)}
  <table class="stoich" aria-label="The equation's coefficients">
    <thead>
      <tr><th>Compound</th><th>Formula</th><th>Coefficient</th></tr>
    </thead>
    <tbody>
      {#each table as row (row.name)}
        <tr>
          <td>{row.name}</td>
          <td class="mono">{row.formula}</td>
          <td>
            <input
              autocomplete="off"
              class="num"
              bind:value={row.coefficient}
              placeholder="—"
              aria-label="{row.name}'s coefficient"
              aria-invalid={signedCoefficient(row.coefficient) === undefined}
            />
          </td>
        </tr>
      {/each}
    </tbody>
  </table>
  <p class="note">Below zero a reactant, above a product; blank or 0 not in it.</p>
  {#if left.length}<p class="bad">
      Not one of the simulation's compounds, so left out: {left.map((t) => t.species).join(', ')}.
    </p>{/if}
  <div class="row">
    <button class="push default" disabled={busy || draft === null} onclick={onapply}>{apply}</button>
    <button class="push" onclick={cancelTable}>Cancel</button>
    {#if badCoefficient}<span class="bad">A coefficient is a number, a decimal or a fraction (1/2).</span>
    {:else if draft === null}<span class="bad">It needs a reactant and a product.</span>
    {:else}<span class="mono secondary">{draft}</span>{/if}
  </div>
{/snippet}

{#snippet checkLine()}
  {#if check}
    {#if check.balanced}
      <div class="verdict"><span aria-hidden="true"><Mark state="solved" word="Balanced" /></span>Balanced</div>
      {#if check.standard}<dl class="quantities" aria-label="At 298.15 K">
          <dt>ΔH°₂₉₈</dt>
          <dd>{formatNumber(check.standard.dH / 1000, 5)}</dd>
          <dd class="unit">kJ/mol</dd>
          <dt>ΔG°₂₉₈</dt>
          <dd>{formatNumber(check.standard.dG / 1000, 5)}</dd>
          <dd class="unit">kJ/mol</dd>
          <dt>K₂₉₈</dt>
          <dd>{formatNumber(Math.exp(check.standard.ln_K), 4)}</dd>
          <dd class="unit"></dd>
        </dl>{/if}
    {:else}
      <div class="verdict bad">
        <span aria-hidden="true"><Mark state="error" word="Not balanced" /></span>{check.why}
      </div>
      {#if check.suggestion}<button
          class="link"
          onmousedown={(e) => e.preventDefault()}
          onclick={() => {
            equation = check?.suggestion ?? equation;
            table = null;
            commitEquation();
          }}
        >
          Use {check.suggestion}
        </button>{/if}
    {/if}
  {/if}
{/snippet}

<div class="page">
  <nav aria-label="Reactions">
    <div class="label">Reactions</div>
    {#each all.reactions as x (x.name)}
      <button
        class:on={r?.name === x.name}
        onclick={() => {
          chosen = x.name;
          explained = null;
          atState = [];
        }}
      >
        <span>{x.name}</span><span class="secondary eq">{text(x.table.equation)}</span>
      </button>
    {/each}
    <div class="label">New reaction</div>
    <div class="new">
      {#each kinds as k (k.value)}<button class="push" disabled={busy || !values} onclick={() => void addOf(k.value)}>
          {k.label}
        </button>{/each}
    </div>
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
        <span>{refusal}</span><button class="push" onclick={() => (refusal = null)}>Dismiss</button>
      </div>{/if}
    {#if adding}
      <h2>New {adding} reaction</h2>
      <p class="note">Its compounds and their coefficients: the reaction is added once it balances.</p>
      {@render stoichTable('Add', () => void addReaction())}
      {@render checkLine()}
    {:else if !r}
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
        <span class="lab">Equation</span>
        <div>
          {#if !table}
            <div class="row">
              {#if terms}
                <div class="equation" role="img" aria-label={shownText} use:typeset={shown}></div>
              {:else}
                <span class="mono">{text(r.table.equation)}</span>
              {/if}
              <button class="push" disabled={busy || !species.length} onclick={editEquation}>Edit</button>
            </div>
          {:else}
            {@render stoichTable('Apply', applyTable)}
          {/if}
          {@render checkLine()}
        </div>

        <span class="lab">Type</span>
        <div>
          <div class="kinds" role="radiogroup" aria-label="{r.name}'s type">
            {#each kinds as k (k.value)}
              <button
                role="radio"
                aria-checked={kind === k.value}
                class:on={kind === k.value}
                disabled={busy ||
                  (k.value !== 'kinetic' && kind !== 'kinetic' && uses.some((u) => u.as === 'conversion'))}
                onclick={() => chooseKind(k.value)}
              >
                {k.label}
              </button>
            {/each}
          </div>
          <p class="note">{kinds.find((k) => k.value === kind)?.note}</p>
          {#if uses.length}
            <p class="note">
              Run by {#each uses as u, i (u.unit + i)}{i ? ', ' : ''}<span class="used">{u.unit}</span>
                <span class="secondary">
                  ({u.type.replace('_', ' ')}{u.as === 'conversion' ? `, ${u.key} by ${u.conversion}` : ''})
                </span>{/each}.
            </p>
          {:else}<p class="note">No reactor runs it yet: tick one under Reaction sets.</p>{/if}
        </div>

        {#if kind === 'kinetic'}
          <h4>Rate law</h4>
          <label for="law">Law</label>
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
              {#each laws.filter((l) => l.value !== '') as l (l.value)}<option value={l.value}>{l.label}</option>{/each}
            </select>
            <p class="note">{laws.find((l) => l.value === law)?.note}</p>
          </div>

          {#if law !== 'expression'}
            <h4>Rate constant</h4>
            <span class="lab">k</span>
            <div class="row">
              {#if kTable}
                {#each Object.keys(kTable) as part (part)}
                  <label class="part">
                    {part}
                    <input
                      autocomplete="off"
                      class="mono"
                      value={text(kTable[part])}
                      spellcheck="false"
                      disabled={busy}
                      onchange={(e) => setK(part, e.currentTarget.value)}
                    />
                  </label>
                {/each}
              {:else}
                <input
                  autocomplete="off"
                  class="mono wide"
                  value={text(r.table.k)}
                  spellcheck="false"
                  disabled={busy}
                  onchange={(e) => set('k', e.currentTarget.value)}
                />
              {/if}
              {#if refit === r.name}<p class="note refit" role="status">
                  k's unit followed the basis and its number was kept: no factor converts one basis's k to another's, so
                  fit it again.
                </p>{/if}
            </div>
            {#if law !== 'eley_rideal'}
              <h4>Orders</h4>
              <span class="lab">αᵢ</span>
              <div class="row">
                {#each species as s (s)}
                  <label class="part">
                    {s}
                    <input
                      autocomplete="off"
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
            <h4>Equilibrium</h4>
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
                  autocomplete="off"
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
              <h4>Adsorption</h4>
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
                    autocomplete="off"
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
          <h4>Basis</h4>
          <label for="basis">Activities</label>
          <div class="row">
            <select
              id="basis"
              value={text(r.table.basis) || 'partial_pressure'}
              disabled={busy}
              onchange={(e) => rebase('basis', e.currentTarget, 'partial_pressure')}
            >
              {#each bases as b (b.value)}<option value={b.value}>{b.label}</option>{/each}
            </select>
            <span class="lab">per</span><select
              value={text(r.table.per) || 'catalyst_mass'}
              disabled={busy}
              onchange={(e) => rebase('per', e.currentTarget, 'catalyst_mass')}
            >
              {#each pers as p (p.value)}<option value={p.value}>{p.label}, {p.note}</option>{/each}
            </select>
          </div>
          {#if law === 'expression'}
            <h4>Rate</h4>
            <span class="lab">r</span>
            <div>
              <div class="snippet" bind:this={snippetEl}></div>
              <p class="note">Ctrl+Enter or leaving it writes it to the file.</p>
            </div>
          {/if}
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
          <label class="part">T <input autocomplete="off" class="mono" bind:value={stateT} /></label>
          <label class="part">P <input autocomplete="off" class="mono" bind:value={stateP} /></label>
          {#each species as s (s)}<label class="part">
              y {s} <input autocomplete="off" class="num" bind:value={ys[s]} />
            </label>{/each}
          <button class="push default" disabled={!rate} onclick={() => void explain()}>Explain</button>
        </div>
        {#if explainWhy}<p class="bad">{explainWhy}</p>{/if}
        {#if explained}<dl class="quantities" aria-label="The rate at this state">
            <dt>r</dt>
            <dd>{explained.rate === null ? '—' : formatNumber(explained.rate, 5)}</dd>
            <dd class="unit">{displayUnit(explained.unit)}</dd>
          </dl>
          <p class="note">Its factors are in the inspector.</p>{/if}
        {#if atState.length}<ul class="findings" aria-label="The check at this state">
            {#each atState as f, i (i)}<li class={f.severity}>{f.message}</li>{/each}
          </ul>{/if}
      {/if}
    {/if}

    {#if (sets.length || converters.length) && all.reactions.length}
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
              <td class="secondary note-cell">{s.explicit ? '' : 'by default, every one it can'}</td>
            </tr>
          {/each}
          {#each converters as c (c.unit)}
            <tr>
              <th>{c.unit} <span class="secondary">conversion_reactor</span></th>
              {#each order as n (n)}
                <td>
                  <input
                    type="checkbox"
                    aria-label="{c.unit} runs {n}"
                    checked={c.steps.some((x) => x.reaction === n)}
                    disabled={busy}
                    onclick={(e) => {
                      e.preventDefault();
                      toggleStep(c.unit, n);
                    }}
                  />
                </td>
              {/each}
              <td></td>
            </tr>
          {/each}
        </tbody>
      </table>
      {#if converters.length}<p class="note">
          A conversion reactor runs its reactions in turn, each by its conversion.
        </p>{/if}
      {#if converters.some((c) => c.steps.length)}
        <h3>Conversions <span class="secondary">each step's base component and its conversion, 0 to 1</span></h3>
        <table class="sets steps">
          <thead>
            <tr><th>Reactor</th><th>Reaction</th><th>Base component</th><th>Conversion</th></tr>
          </thead>
          <tbody>
            {#each converters as c (c.unit)}
              {#each c.steps as st, i (c.unit + i)}
                <tr>
                  <th>{c.unit}</th>
                  <td>{st.reaction}</td>
                  <td>
                    <select
                      value={st.key}
                      aria-label="{c.unit}'s base component of {st.reaction}"
                      disabled={busy}
                      onchange={(e) => setStep(c.unit, i, 'key', e.currentTarget.value)}
                    >
                      {#each [...new Set([st.key, ...stepKeys(st.reaction)])].filter((x) => x !== '') as k (k)}<option
                          value={k}
                        >
                          {k}
                        </option>{/each}
                    </select>
                  </td>
                  <td>
                    <input
                      autocomplete="off"
                      class="mono wide"
                      value={text(st.conversion)}
                      spellcheck="false"
                      aria-label="{c.unit}'s conversion of {st.reaction}"
                      disabled={busy}
                      onchange={(e) => {
                        const v = e.currentTarget.value.trim();
                        setStep(c.unit, i, 'conversion', /^\d+(\.\d+)?$/.test(v) ? Number(v) : v);
                      }}
                    />
                  </td>
                </tr>
              {/each}
            {/each}
          </tbody>
        </table>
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
  nav button:not(.push) {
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
  /* A check's verdict, a mark and its words, then its numbers as a grid of
     name, value and unit in the text's colours (the owner's note, 2026-12-22). */
  .verdict {
    display: flex;
    align-items: baseline;
    gap: var(--s2);
    margin-top: var(--s1);
  }
  .verdict > span {
    flex: none;
  }
  .quantities {
    display: grid;
    grid-template-columns: max-content max-content max-content;
    column-gap: var(--s2);
    margin: var(--s1) 0 0 calc(var(--mark) + var(--s2));
    user-select: text;
  }
  .quantities dt {
    color: var(--text-2);
  }
  .quantities dd {
    margin: 0;
    text-align: right;
  }
  .quantities dd.unit {
    text-align: left;
    color: var(--text-2);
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
  .equation :global(math) {
    font-family: var(--font-math);
  }
  /* The equation typeset at the maths size, inline with its Edit button. */
  .equation {
    font-size: var(--text-math);
    color: var(--text);
    user-select: text;
  }
  /* A group of the rate law's fields: a heading across both columns, a rule above. */
  .fields > h4 {
    grid-column: 1 / -1;
    margin: var(--s2) 0 0;
    padding-top: var(--s2);
    border-top: var(--line) solid var(--rule);
    font-size: var(--text-xs);
    font-weight: 600;
    text-transform: uppercase;
    letter-spacing: 0.04em;
    color: var(--text-2);
  }
  .kinds {
    display: inline-flex;
    border: var(--line) solid var(--rule-strong);
    border-radius: var(--radius);
  }
  .kinds button {
    border-radius: 0;
    padding: 0 var(--s3);
    height: var(--row);
  }
  .kinds button + button {
    border-left: var(--line) solid var(--rule-strong);
  }
  .kinds button.on {
    background: var(--accent-bg);
    color: var(--accent);
  }
  .used {
    color: var(--text);
  }
  .stoich {
    border-collapse: collapse;
    margin-bottom: var(--s1);
  }
  .stoich th,
  .stoich td {
    height: var(--row);
    padding: 0 var(--s2);
    text-align: left;
    border-bottom: var(--line) solid var(--rule);
  }
  .stoich th {
    font-weight: 600;
    color: var(--text-2);
  }
  .stoich input[aria-invalid='true'] {
    border-color: var(--error);
  }
  .refit {
    flex-basis: 100%;
    color: var(--warn);
  }
  /* The three kinds in one row across the list's width. */
  .new {
    display: flex;
    gap: var(--s1);
    padding: 0 var(--s2);
  }
  .new button {
    flex: 1 1 auto;
    padding: 0 var(--s1);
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
  /* A row's note wraps rather than run past the pane. */
  .sets td.note-cell {
    white-space: normal;
    text-align: left;
  }
</style>
