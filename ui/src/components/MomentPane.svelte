<script lang="ts">
  // The results pane at one moment of a run through time (M13 step 17): the
  // vessel chosen, or every vessel, a stream chosen, and what each controller
  // reads, is held at and moves. Moved along by the cursor on the run's plots.
  import type { App, Watched } from '../app.svelte';
  import { displayUnit, formatFraction, formatNumber } from '../lib/format';
  import { controllersAt, layoutOf, tablesAt, vesselAt } from '../lib/moments';
  import { typeNames } from '../lib/symbols';
  import { flatten } from '../lib/tree';
  import { streamRows } from '../lib/unitresults';
  let { app, moment }: { app: App; moment: Watched } = $props();

  const doc = $derived(app.current);
  const figures = $derived(app.settings.figures);
  const layout = $derived(layoutOf(moment.outcome.report));
  const node = $derived(
    doc && app.selected?.uri === doc.uri ? flatten(app.tree(doc)).find((n) => n.id === app.selected?.id) : undefined,
  );
  const [kind, name] = $derived([node?.id.split('.')[0] ?? '', node?.label ?? '']);
  /** The one chosen, where it's a vessel; every one where none is. */
  const vessels = $derived(
    kind === 'unit' && layout.vessels.some((v) => v.name === name)
      ? layout.vessels.filter((v) => v.name === name)
      : layout.vessels,
  );
  const tables = $derived(tablesAt(moment.outcome.report, moment.table, moment.at));
  const flows = $derived(kind === 'stream' || kind === 'feed' ? streamRows(tables, [name]) : null);
  const controllers = $derived(controllersAt(layout, moment.table, moment.at));
  const unit = (u: string) => (u === '' || u === '1' ? '' : displayUnit(u));
</script>

<div class="head">
  <span class="name">At {moment.said}</span>
  {#if moment.stale}<span class="secondary">stale: the text has changed since</span>{/if}
</div>
<div class:stale={moment.stale}>
  {#if flows?.streams.length}
    <div class="of"><b>{name}</b><span class="secondary">Stream</span></div>
    <table aria-label="{name} at {moment.said}">
      <tbody>
        {#each flows.rows as r (r.label)}
          <tr>
            <th scope="row">
              {r.label}{#if unit(r.unit)}<span class="secondary">, {unit(r.unit)}</span>{/if}
            </th>
            {#each r.values as v, j (j)}
              <td class="num">
                {typeof v === 'string' ? v : r.fraction ? formatFraction(v) : formatNumber(v, figures)}
              </td>
            {/each}
          </tr>
        {/each}
      </tbody>
    </table>
  {/if}
  {#each vessels as v (v.name)}
    <div class="of"><b>{v.name}</b><span class="secondary">{typeNames[v.type] ?? v.type}</span></div>
    <table aria-label="{v.name} at {moment.said}">
      <tbody>
        {#each vesselAt(layout, moment.table, moment.at, v.name) as r (r.label)}
          <tr>
            <th scope="row">
              {r.label}{#if unit(r.unit)}<span class="secondary">, {unit(r.unit)}</span>{/if}
            </th>
            <td class="num">{formatNumber(r.value, figures)}</td>
          </tr>
        {/each}
      </tbody>
    </table>
  {/each}
  {#if controllers.length}
    <div class="label">Controllers</div>
    <table aria-label="Controllers at {moment.said}">
      <thead>
        <tr>
          <th></th><th class="num">reads</th><th class="num">set point</th>
          <th class="num">{controllers.every((c) => c.opens) ? 'opening' : 'moves'}</th>
        </tr>
      </thead>
      <tbody>
        {#each controllers as c (c.name)}
          <tr>
            <th scope="row">
              {c.name}{#if unit(c.unit)}<span class="secondary">, {unit(c.unit)}</span>{/if}
            </th>
            <td class="num">{formatNumber(c.reads, 4)}</td>
            <td class="num">{formatNumber(c.set, 4)}</td>
            <td class="num">
              {formatNumber(c.output, 3)}{#if unit(c.outputUnit)}<span class="secondary">
                  &nbsp;{unit(c.outputUnit)}
                </span>{/if}
            </td>
          </tr>
        {/each}
      </tbody>
    </table>
  {/if}
</div>

<style>
  .head {
    display: flex;
    align-items: center;
    gap: var(--s2);
    height: var(--tab);
    padding: 0 var(--s2);
    flex: none;
    background: var(--bg-chrome);
    border-bottom: var(--line) solid var(--rule);
  }
  .name {
    font-size: var(--text-md);
    font-weight: 600;
  }
  .label {
    padding: var(--s3) var(--s2) var(--s1);
  }
  .of {
    display: flex;
    align-items: baseline;
    gap: var(--s2);
    padding: var(--s2) var(--s2) var(--s1);
  }
  .of b {
    font-weight: 600;
  }
  .stale {
    opacity: 0.55;
  }
  table {
    width: 100%;
    border-collapse: collapse;
  }
  th,
  td {
    height: var(--row);
    padding: 0 var(--s2);
    text-align: left;
    font-weight: 400;
    white-space: nowrap;
    border-bottom: var(--line) solid var(--rule);
  }
  thead th {
    font-weight: 600;
  }
  .num {
    text-align: right;
    font-variant-numeric: tabular-nums;
  }
  td.num {
    user-select: text;
  }
</style>
