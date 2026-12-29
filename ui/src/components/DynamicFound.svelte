<script lang="ts">
  // What a run through time found (M13 step 17): its plots on one time, with
  // the moment looked at, which the results pane and the stream table show
  // too, then what it warns of and how its balances close.
  import type { App, Outcome } from '../app.svelte';
  import { formatNumber, scientific } from '../lib/format';
  import { amountText, inputName } from '../lib/planform';
  import { panels, runTable, timesOf } from '../lib/moments';
  import { inSeconds } from '../lib/time';
  import type { PlanEdit } from '../plans.svelte';
  import Mark from './Mark.svelte';
  import RunPlots from './RunPlots.svelte';
  let {
    app,
    outcome,
    edit,
    stale,
    svg = $bindable(null),
  }: {
    app: App;
    outcome: Outcome;
    edit: PlanEdit<'dynamic'>;
    stale: boolean;
    svg?: SVGSVGElement | null;
  } = $props();

  const report = $derived(outcome.report);
  const table = $derived(runTable(outcome.tables));
  const times = $derived(timesOf(report));
  const drawn = $derived(table ? panels(report, table, times) : []);
  const lasts = $derived(typeof report?.lasts === 'number' ? report.lasts : (times.at(-1) ?? 0));
  const plans = $derived(edit.plans);
  /** What changed on the way, as the setup has it: said only of a run of the text as it is. */
  const events = $derived(
    stale || edit.waiting
      ? []
      : (edit.shown?.changes ?? [])
          .flatMap((c) => {
            const at = inSeconds(c.at);
            return at === null
              ? []
              : [{ at, words: `${inputName(plans.inputs, c.key, plans.values)} ${amountText(c.to)}` }];
          })
          .sort((a, b) => a.at - b.at),
  );
  const warnings = $derived(Array.isArray(report?.warnings) ? (report.warnings as string[]) : []);
  const valves = $derived(
    (Array.isArray(report?.valves) ? (report.valves as { name: string; kv: number; sized: boolean }[]) : []).filter(
      (v) => v.sized,
    ),
  );
  const closure = $derived((report?.closure ?? null) as { material: number; energy: number } | null);
</script>

{#if table && times.length}
  <div class="top"></div>
  <RunPlots
    panels={drawn}
    {times}
    {lasts}
    {events}
    at={app.momentOf(outcome)}
    {stale}
    bind:svg
    onat={(i) => app.lookAtMoment(outcome, i)}
  />
{/if}
{#if warnings.length || valves.length || closure}
  <div class="notes">
    {#each warnings as w (w)}<p><Mark state="warning" word="Warning" /> {w}</p>{/each}
    {#each valves as v (v.name)}
      <p class="secondary">
        {v.name} has a Kv of {formatNumber(v.kv * 3600, app.settings.figures)} m³/h, which passes its steady flow.
      </p>
    {/each}
    {#if closure}
      <p class="secondary">
        What went in, came out and stayed closes to {scientific(Math.abs(closure.material), 2)} of its material and
        {scientific(Math.abs(closure.energy), 2)} of its energy.
      </p>
    {/if}
  </div>
{/if}

<style>
  .top {
    border-top: var(--line) solid var(--rule);
    padding-top: var(--s2);
  }
  .notes {
    display: flex;
    flex-direction: column;
    gap: var(--s1);
    padding: var(--s3) var(--s2);
    border-top: var(--line) solid var(--rule);
  }
  p {
    margin: 0;
    user-select: text;
  }
</style>
