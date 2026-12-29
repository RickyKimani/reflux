<script lang="ts">
  // What a reconciliation found (M13 step 17): in words whether the readings
  // agree, each reading and how far it was moved, and the inputs the
  // flowsheet comes nearest them at, to be put in it.
  import type { App, Outcome } from '../app.svelte';
  import { displayUnit, formatNumber } from '../lib/format';
  import { inputName, useOps } from '../lib/planform';
  import { inputRows, mostByChance, readingRows, signedChange, verdict } from '../lib/reconciled';
  import type { PlanEdit } from '../plans.svelte';
  import Mark from './Mark.svelte';
  import UseValues from './UseValues.svelte';
  let { app, outcome, edit, stale }: { app: App; outcome: Outcome; edit: PlanEdit<'reconcile'>; stale: boolean } =
    $props();

  const plans = $derived(edit.plans);
  const report = $derived(outcome.report);
  const figures = $derived(app.settings.figures);
  const told = $derived(verdict(report, figures));
  const rows = $derived(readingRows(report, outcome.tables));
  const inputs = $derived(inputRows(report, outcome.tables));
  const most = $derived(mostByChance(report));
  const unit = (u: string) => (u === '' || u === '1' ? '' : displayUnit(u));

  /** Left out by its place: the same reading may be typed twice. */
  const leaveOut = (i: number) =>
    void edit.change((s) => ({ ...s, readings: s.readings.map((r, k) => (k === i ? { ...r, used: false } : r)) }));

  // The bars: nine standard errors either way, and further drawn as nine.
  const w = 132;
  const mid = w / 2;
  const k = mid / 9;
  const long = (off: number) => Math.min(Math.abs(off), 9) * k;
  const optimum = $derived(
    outcome.status === 'done' && Array.isArray(report?.inputs)
      ? (report.inputs as { key: string; value: number }[]).map((i) => ({ key: i.key, value: i.value }))
      : [],
  );
  const words = $derived(
    inputs.map((i) => [formatNumber(i.reconciled, figures), unit(i.unit)].filter(Boolean).join(' ')).join(' and '),
  );
</script>

{#if told}
  <div class="verdict" role="status">
    <Mark state={stale ? 'unsolved' : told.state} />
    <p>
      {#if told.name}<b class="mono">{told.name}</b>{/if}{told.text}
      <span class="secondary">{told.aside}</span>
    </p>
  </div>
{/if}
{#if rows.length}
  <h3 class="label">Readings</h3>
  <div class:stale>
    <table aria-label="Readings">
      <thead>
        <tr>
          <th>reading</th><th></th><th class="num">read</th><th class="num">reconciled</th><th class="num">change</th>
          <th colspan="2">standard errors</th><th></th>
        </tr>
      </thead>
      <tbody>
        {#each rows as r, i (i)}
          <tr class:bad={r.suspect} class:out={!r.used}>
            <td class="mono">{r.of}</td>
            <td class="secondary">{unit(r.unit)}</td>
            <td class="num">{formatNumber(r.read, figures)}</td>
            <td class="num">{formatNumber(r.reconciled, figures)}</td>
            <td class="num">
              {signedChange(r.change)}{#if r.changeUnit !== r.unit}<span class="secondary">
                  &nbsp;{unit(r.changeUnit)}
                </span>{/if}
            </td>
            <td class="bar">
              {#if r.off !== null}
                <svg width={w} height="16" viewBox="0 0 {w} 16" aria-hidden="true">
                  <rect
                    class:far={most !== null && Math.abs(r.off) > most}
                    x={r.off < 0 ? mid - long(r.off) : mid}
                    y="4"
                    width={long(r.off)}
                    height="8"
                  />
                  <path class="zero" d="M{mid} 0V16" />
                  {#if most !== null}<path class="most" d="M{mid - most * k} 0V16M{mid + most * k} 0V16" />{/if}
                </svg>
              {/if}
            </td>
            <td class="num">{r.off === null ? '' : signedChange(r.off).replace('+', '')}</td>
            <td class="act">
              {#if r.suspect && !stale}
                <button
                  type="button"
                  class="push"
                  aria-label="Leave {r.of} out"
                  disabled={app.running}
                  onclick={() => leaveOut(i)}
                >
                  Leave it out
                </button>
              {:else if !r.used}<span title={r.note}>left out</span>
              {:else if r.note}<span class="secondary">{r.note}</span>{/if}
            </td>
          </tr>
        {/each}
      </tbody>
    </table>
  </div>
{/if}
{#if inputs.length}
  <h3 class="label">Inputs</h3>
  <div class:stale>
    <table aria-label="Inputs">
      <thead>
        <tr>
          <th>input</th><th></th><th class="num">in the file</th><th class="num">reconciled</th>
          <th class="num">± at 95 %</th>
        </tr>
      </thead>
      <tbody>
        {#each inputs as i (i.key)}
          <tr>
            <td title={i.key}>{inputName(plans.inputs, i.key, plans.values)}</td>
            <td class="secondary">{unit(i.unit)}</td>
            <td class="num">{formatNumber(i.file, figures)}</td>
            <td class="num">{formatNumber(i.reconciled, figures)}</td>
            <td class="num">
              {#if i.at}<span class="secondary">at its {i.at}</span>
              {:else}
                {formatNumber(i.half, 2)}{#if i.halfUnit !== i.unit}<span class="secondary">
                    &nbsp;{unit(i.halfUnit)}
                  </span>{/if}
              {/if}
            </td>
          </tr>
        {/each}
      </tbody>
    </table>
  </div>
  {#if optimum.length}
    <UseValues
      {app}
      uri={outcome.uri}
      ops={useOps(optimum)}
      {words}
      {stale}
      what={inputs.length === 1
        ? 'Puts the input in the flowsheet.'
        : 'Puts the inputs in the flowsheet, as one change.'}
    />
  {/if}
{/if}

<style>
  h3 {
    margin: 0;
    padding: var(--s4) var(--s2) var(--s1);
  }
  .verdict {
    display: flex;
    align-items: baseline;
    gap: var(--s2);
    padding: var(--s3) var(--s2) 0;
    border-top: var(--line) solid var(--rule);
  }
  p {
    margin: 0;
    user-select: text;
  }
  table {
    border-collapse: collapse;
  }
  th,
  td {
    height: var(--row);
    padding: 0 var(--s2);
    border-bottom: var(--line) solid var(--rule);
    white-space: nowrap;
    text-align: left;
    user-select: text;
  }
  thead th {
    background: var(--bg-chrome);
    font-weight: 500;
  }
  .num {
    min-width: calc(var(--field) * 0.8);
    text-align: right;
    font-variant-numeric: tabular-nums;
  }
  .bar + .num {
    min-width: 0;
  }
  svg {
    display: block;
  }
  rect {
    fill: var(--ink);
  }
  rect.far {
    fill: var(--error);
  }
  .zero,
  .most {
    stroke: var(--rule-strong);
  }
  .most {
    stroke-dasharray: 2 2;
  }
  .bad td {
    background: var(--error-bg);
  }
  .out td,
  .stale td {
    color: var(--text-3);
  }
  .act button {
    height: calc(var(--row) - 2 * var(--line));
  }
</style>
