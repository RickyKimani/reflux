<script lang="ts">
  // A variable by pointing (D9): a stream or a unit, then what of it, each
  // with its value at the last solve, then which component where it takes one.
  // The foot says how the one pointed at is written.
  import { untrack } from 'svelte';
  import type { Plans } from '../../plans.svelte';
  import { spelt, variableLabel, type Scope, type Variable } from '../../lib/naming';
  import { displayUnit, formatNumber } from '../../lib/format';
  import { pointer } from '../../lib/pointer';
  import Icon from '../Icon.svelte';
  import Popup from './Popup.svelte';
  import PopupSearch from './PopupSearch.svelte';
  let {
    plans,
    anchor,
    onpick,
    onclose,
  }: { plans: Plans; anchor: HTMLElement; onpick: (text: string) => void; onclose: () => void } = $props();

  type Named =
    { kind: 'one'; v: Variable; label: string } | { kind: 'family'; name: string; label: string; members: Variable[] };
  type Row = { kind: 'scope'; scope: Scope } | Named;

  const uid = $props.id();
  let q = $state('');
  let scopes = $state.raw<Scope[] | null>(null);
  let of = $state.raw<{ scope: Scope; plain: Variable[]; families: { name: string; members: Variable[] }[] } | null>(
    null,
  );
  let family = $state('');
  /** The column the keys are in, and each one's row. */
  let col = $state(0);
  let rows = $state([0, 0, 0]);
  let failed = $state('');
  /** Enter pressed before there was a list to choose from: done once there is. */
  let due = false;
  untrack(() => {
    plans.scopes().then(
      (s) => {
        scopes = s;
        if (due) void enter(0, 0, true);
      },
      () => (failed = plans.inputsWhy || 'The service has stopped.'),
    );
  });

  const first = $derived(
    (['stream', 'unit'] as const).flatMap((what) =>
      (scopes ?? []).filter((s) => s.what === what && s.name.toLowerCase().includes(q.trim().toLowerCase())),
    ),
  );
  const second = $derived.by((): Named[] =>
    of
      ? [
          ...of.plain.map((v): Named => ({ kind: 'one', v, label: variableLabel(v.name) })),
          ...of.families.map((f): Named => ({ kind: 'family', ...f, label: variableLabel(f.name) })),
        ]
      : [],
  );
  const third = $derived(of?.families.find((f) => f.name === family)?.members ?? []);
  const columns = $derived<Row[][]>([
    first.map((scope): Row => ({ kind: 'scope', scope })),
    second,
    third.map((v): Row => ({ kind: 'one', v, label: v.component })),
  ]);
  const now = $derived(columns[col]?.[rows[col] ?? 0]);
  const idOf = (c: number, r: number) => `${uid}-${c}-${r}`;
  const active = $derived(now ? idOf(col, rows[col] ?? 0) : undefined);
  $effect(() => {
    if (active) document.getElementById(active)?.scrollIntoView({ block: 'nearest' });
  });
  let asked = 0;
  $effect(() => {
    void q;
    untrack(() => {
      due = false;
      asked++;
      col = 0;
      rows = [0, 0, 0];
      of = null;
      family = '';
    });
  });

  async function enter(c: number, r: number, keys: boolean) {
    const row = columns[c]?.[r];
    if (!row) return;
    rows[c] = r;
    if (row.kind === 'one') return onpick(row.v.text);
    if (row.kind === 'family') {
      family = row.name;
      rows[2] = 0;
      col = keys ? 2 : c;
      return;
    }
    const mine = ++asked;
    try {
      const v = await plans.variables(row.scope.name);
      if (mine !== asked) return;
      of = { scope: row.scope, ...v };
      family = '';
      rows[1] = 0;
      col = keys ? 1 : c;
    } catch {
      failed = 'The service has stopped.';
    }
  }
  function keys(e: KeyboardEvent) {
    const last = Math.max((columns[col]?.length ?? 0) - 1, 0);
    const search = e.target instanceof HTMLInputElement ? e.target : null;
    if (e.key === 'ArrowDown') rows[col] = Math.min((rows[col] ?? 0) + 1, last);
    else if (e.key === 'ArrowUp') rows[col] = Math.max((rows[col] ?? 0) - 1, 0);
    else if (e.key === 'ArrowRight' && now?.kind !== 'one' && (!search || search.selectionEnd === search.value.length))
      void enter(col, rows[col] ?? 0, true);
    else if (e.key === 'ArrowLeft' && col > 0) col--;
    else if (e.key === 'Enter' && !scopes) due = true;
    else if (e.key === 'Enter') void enter(col, rows[col] ?? 0, true);
    else return;
    e.preventDefault();
  }
  const valueOf = (v: Variable) =>
    v.shown.value === null
      ? ''
      : [formatNumber(v.shown.value, plans.app.settings.figures), displayUnit(v.shown.unit)].filter(Boolean).join(' ');
  const said = $derived.by(() => {
    if (now?.kind === 'one') return { text: now.v.text, words: now.v.why && !valueOf(now.v) ? now.v.why : now.v.words };
    if (now?.kind === 'family') return { text: `${spelt(of?.scope.name ?? '')}.${now.name}[…]`, words: '' };
    return null;
  });
</script>

{#snippet row(c: number, r: number, x: Row)}
  <button
    type="button"
    class="item"
    class:on={col === c && rows[c] === r}
    class:held={(c === 0 && x.kind === 'scope' && of?.scope === x.scope) ||
      (c === 1 && x.kind === 'family' && x.name === family)}
    id={idOf(c, r)}
    role="option"
    aria-selected={col === c && rows[c] === r}
    tabindex="-1"
    onpointermove={(e) => {
      if (!pointer.moved(e)) return;
      col = c;
      rows[c] = r;
    }}
    onclick={() => void enter(c, r, false)}
  >
    {#if x.kind === 'scope'}
      <span class="w">{x.scope.name}</span><Icon name="right" />
    {:else}
      <span class="w">{x.label}</span>
      {#if x.kind === 'one'}<span class="v">{valueOf(x.v)}</span>{:else}<Icon name="right" />{/if}
    {/if}
  </button>
{/snippet}

<Popup {anchor} label="Choose a variable" wide {onclose}>
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div class="in" onkeydown={keys}>
    <PopupSearch bind:value={q} label="Find a stream or a unit" list="{uid}-{col}" {active} />
    <div class="cols">
      <div class="list" id="{uid}-0" role="listbox" aria-label="Streams and units">
        {#each first as s, r (`${s.what} ${s.name}`)}
          {#if first[r - 1]?.what !== s.what}
            <div class="group" role="presentation">{s.what === 'stream' ? 'Streams' : 'Units'}</div>
          {/if}
          {@render row(0, r, { kind: 'scope', scope: s })}
        {:else}
          <p class="secondary">{failed || (scopes ? 'Nothing by that name.' : 'Reading…')}</p>
        {/each}
      </div>
      <div class="list" id="{uid}-1" role="listbox" aria-label="What of it">
        {#each second as x, r (x.kind === 'one' ? x.v.text : x.label)}{@render row(1, r, x)}
        {:else}<p class="secondary">Choose a stream or a unit.</p>{/each}
      </div>
      <div class="list" id="{uid}-2" role="listbox" aria-label="Of which component">
        {#each third as v, r (v.text)}{@render row(2, r, { kind: 'one', v, label: v.component })}{/each}
      </div>
    </div>
    <div class="foot">
      {#if said}<span class="mono">{said.text}</span><span class="secondary">{said.words}</span>
      {:else}<span class="secondary">Point at a value to see how it’s written.</span>{/if}
    </div>
  </div>
</Popup>

<style>
  .in {
    display: flex;
    flex-direction: column;
    flex: 1;
    min-height: 0;
  }
  .cols {
    display: grid;
    grid-template-columns: 5fr 8fr 7fr;
    flex: 1;
    min-height: 0;
  }
  .list {
    min-width: 0;
    overflow: hidden auto;
    padding: var(--s1) 0;
  }
  .list + .list {
    border-left: var(--line) solid var(--rule);
  }
  .group {
    padding: var(--s1) var(--s2) 0;
    font-weight: 600;
  }
  .item {
    display: flex;
    width: 100%;
    height: var(--row);
    border-radius: 0;
    justify-content: flex-start;
    gap: var(--s2);
    padding: 0 var(--s1) 0 var(--s2);
    white-space: nowrap;
  }
  .item :global(svg) {
    margin-left: auto;
    color: var(--text-2);
  }
  .item:hover {
    background: transparent;
  }
  .item.held {
    background: var(--bg-hover);
  }
  .item.on {
    background: var(--accent-bg);
  }
  .w {
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .v {
    margin-left: auto;
    padding-right: var(--s1);
    font-variant-numeric: tabular-nums;
  }
  .foot {
    flex: none;
    display: flex;
    align-items: center;
    gap: var(--s3);
    min-height: var(--button);
    padding: 0 var(--s2);
    border-top: var(--line) solid var(--rule);
    background: var(--bg-chrome);
    white-space: nowrap;
    overflow: hidden;
  }
  p {
    margin: 0;
    padding: var(--s1) var(--s2);
  }
</style>
