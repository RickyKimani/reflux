<script lang="ts" module>
  import { activeTab } from '../lib/area';
  import type { App } from '../app.svelte';

  /** A basis editor's selection, while its tab is the one in front. */
  export function basisOf(app: App) {
    const i = app.inspected;
    const t = activeTab(app.area);
    return i && t?.kind === 'simulation' && t.uri === i.uri && app.sectionOf(t.uri) === i.kind ? i : null;
  }
  /** The moment of a run through time that's looked at, while its document is the one in front. */
  export const momentShown = (app: App) =>
    app.watched && !app.watched.steady && app.watched.outcome.uri === app.current?.uri ? app.watched : null;
  /** Whether there's anything for the pane to say: it takes no room otherwise. */
  export const hasResults = (app: App): boolean =>
    !!basisOf(app) ||
    momentShown(app) !== null ||
    (!!app.solved && app.solved.uri === app.current?.uri && app.solved.status !== 'cancelled');
</script>

<script lang="ts">
  // The right pane (the owner's review of 2026-12-23): the results. Once the
  // flowsheet has solved: the heat or work of the unit chosen, its streams
  // in and out, and every unit's heat and work; of a stream, its state and
  // composition. A result older than the text is greyed, never hidden. In
  // the Simulation tab, what the basis editor's selection is. With nothing
  // to say it isn't there, and the diagram has its room.
  import { displayUnit, formatFraction, formatNumber } from '../lib/format';
  import { flatten } from '../lib/tree';
  import { typeNames } from '../lib/symbols';
  import { plotsFor, plotTitle } from '../lib/plots';
  import {
    composition,
    design,
    energies,
    energyKind,
    energyWords,
    streamRows,
    symbol,
    type Row,
  } from '../lib/unitresults';
  import Mark from './Mark.svelte';
  import MomentPane from './MomentPane.svelte';
  let { app }: { app: App } = $props();

  /** What a unit's own answer is called: a shortcut column's is a design. */
  const designed: Record<string, string> = { heat_exchanger: 'The exchanger', pipe: 'The pipe' };

  const basis = $derived(basisOf(app));
  const moment = $derived(momentShown(app));
  const doc = $derived(app.current);
  const solved = $derived(app.solved && app.solved.uri === doc?.uri ? app.solved : null);
  const stale = $derived(!!solved && !!doc && solved.version !== doc.version);
  const node = $derived(
    doc && app.selected?.uri === doc.uri ? flatten(app.tree(doc)).find((n) => n.id === app.selected?.id) : undefined,
  );
  const tables = $derived(solved?.tables ?? []);
  /** What's heated, cooled, driven or driving: an adiabatic drum's 0 says nothing. */
  const all = $derived(energies(tables).filter((e) => e.rate !== 0));
  const unit = $derived(node?.id.startsWith('unit.') ? solved?.units.find((u) => u.name === node?.label) : undefined);
  /** A stream chosen, or a feed, which is one. */
  const stream = $derived(node && /^(stream|feed)\./.test(node.id) ? node.id.replace(/^\w+\./, '') : '');
  const flows = $derived(
    unit
      ? streamRows(tables, [...unit.inlets, ...unit.outlets])
      : stream
        ? streamRows(tables, [stream], ['T', 'P', 'vapour fraction', 'molar flow', 'mass flow', 'H'])
        : null,
  );
  const parts = $derived(stream ? composition(tables, stream) : []);
  const own = $derived(unit ? design(tables, unit.name) : []);
  const counted =
    'The equilibrium stages leave out a total condenser. A column counts its condenser and reboiler ' +
    'among its stages, from the top. Each relative volatility is over the heavy key’s.';
  const plots = $derived(node && (unit || stream) ? plotsFor(node.id, node.detail) : []);
  const cell = (v: number | string | null, fraction: boolean) =>
    typeof v === 'string' ? v : fraction ? formatFraction(v) : formatNumber(v, app.settings.figures);
  const shown = (x: number) => formatNumber(x, app.settings.figures);
</script>

{#snippet row(r: Row, many = false)}
  <tr>
    <th scope="row" title={many ? r.label : undefined}>
      {many ? symbol(r.label) : r.label}{#if r.unit}<span class="secondary">, {displayUnit(r.unit)}</span>{/if}
    </th>
    {#each r.values as v, j (j)}<td class="num">{cell(v, r.fraction)}</td>{/each}
  </tr>
{/snippet}

<aside class="inspector" aria-label={basis ? 'Details' : 'Results of the selection'}>
  {#if basis}
    <div class="head"><span class="name">{basis.title}</span><span class="secondary">{basis.detail}</span></div>
    {#each basis.sections as s (s.label)}
      <div class="label">{s.label}</div>
      {#each s.rows as r, i (i)}
        <div class="entry" title={r.source ?? ''}>
          <span class="key">{r.key}</span><span class="value" class:mono={r.mono}>
            {r.value}{#if r.unit}<span class="unit"> {r.unit}</span>{/if}
          </span>
        </div>
      {/each}
      {#if s.note}<p class="note secondary">{s.note}</p>{/if}
    {/each}
  {:else if moment}
    <MomentPane {app} {moment} />
  {:else if solved}
    <div class="head">
      <span class="name">Results</span>
      {#if stale}<span class="secondary">stale: the text has changed since</span>{/if}
    </div>
    {#if solved.status !== 'solved'}
      <p class="note"><Mark state="failed" /> {solved.message || 'The solve failed.'}</p>
    {:else}
      <div class="body" class:stale>
        {#if node && (unit || stream)}
          <div class="of">
            <Mark state={node.state} why={node.why} /><b>{node.label}</b>
            <span class="secondary">{unit ? (typeNames[unit.type] ?? unit.type) : 'Stream'}</span>
          </div>
          {#if unit}
            {#each all.filter((e) => e.unit === unit?.name) as e (e.name)}
              <div class="big">
                <span>{energyWords(e)}</span><span class="figure">{shown(Math.abs(e.rate))}</span>
                <span class="secondary">{displayUnit(e.measure)}</span>
              </div>
            {/each}
            {#each unit.warnings as w, i (i)}
              <p class="note"><Mark state="warning" /> {w}</p>
            {/each}
          {/if}
          {#if flows?.streams.length}
            {@const many = flows.streams.length > 2}
            <div class="wide">
              <table aria-label="{node.label}'s streams" class:many>
                {#if unit}<thead>
                    <tr>
                      <th></th>{#each flows.streams as s (s)}<th
                          class="num"
                          title={unit.inlets.includes(s) ? 'In' : 'Out'}
                        >
                          {s}
                        </th>{/each}
                    </tr>
                  </thead>{/if}
                <tbody>
                  {#each flows.rows as r (r.label)}{@render row(r, many)}{/each}
                </tbody>
              </table>
            </div>
          {/if}
          {#if parts.length}
            <div class="label">Mole fractions</div>
            <table aria-label="{node.label}'s mole fractions">
              <tbody>
                {#each parts as r (r.label)}{@render row(r)}{/each}
              </tbody>
            </table>
          {/if}
          {#if own.length}
            <div class="label">{designed[unit?.type ?? ''] ?? 'The design'}</div>
            <table aria-label="{node.label}'s design">
              <tbody>
                {#each own as r (r.label)}{@render row(r)}{/each}
              </tbody>
            </table>
            {#if unit?.type === 'shortcut_column'}
              <p class="note secondary">{counted}</p>
            {/if}
          {/if}
          {#each plots as r (r.kind + r.name)}
            <button class="entry link" onclick={() => doc && app.showPlot(doc.uri, r)}>Plot: {plotTitle(r)}</button>
          {/each}
        {:else}
          <p class="note secondary">Click a unit or a stream to see its results here.</p>
        {/if}
        {#if all.length}
          <div class="label">Energy of the flowsheet</div>
          <table aria-label="Energy of the flowsheet">
            <tbody>
              {#each all as e (e.unit + '|' + e.name)}
                <tr class="pick" class:on={unit?.name === e.unit}>
                  <th scope="row">
                    <button
                      onclick={() => doc && (app.selected = { uri: doc.uri, id: `unit.${e.unit}` })}
                      title="Show {e.unit}'s results"
                    >
                      {e.unit}
                    </button>
                  </th>
                  <td class="unit">{energyKind(e)}, {displayUnit(e.measure)}</td>
                  <td class="num">{shown(e.rate)}</td>
                </tr>
              {/each}
            </tbody>
          </table>
          <p class="note secondary">Into a unit's material above zero, out of it below.</p>
        {/if}
      </div>
    {/if}
  {/if}
</aside>

<style>
  .inspector {
    display: flex;
    flex-direction: column;
    min-height: 0;
    overflow: auto;
    background: var(--bg);
    border-left: var(--line) solid var(--rule);
  }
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
  .entry {
    display: flex;
    width: 100%;
    height: var(--row);
    justify-content: flex-start;
    gap: var(--s2);
    padding: 0 var(--s2);
    border-radius: 0;
  }
  .link {
    color: var(--accent);
    align-items: center;
  }
  .key {
    width: calc(var(--inspector) / 3);
    text-align: left;
    color: var(--text-2);
    flex: none;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .value {
    flex: 1;
    text-align: left;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    background: var(--bg-sunken);
    padding: 0 var(--s1);
  }
  div.entry {
    align-items: center;
  }
  div.entry .value {
    background: none;
    padding: 0;
    user-select: text;
  }
  .unit {
    color: var(--text-2);
    margin-left: var(--s1);
  }
  .note {
    padding: var(--s1) var(--s2);
    white-space: pre-wrap;
    user-select: text;
  }
  .body {
    padding-bottom: var(--s3);
  }
  .stale {
    opacity: 0.55;
  }
  .of,
  .big {
    display: flex;
    align-items: baseline;
    gap: var(--s2);
    padding: var(--s1) var(--s2);
  }
  .of {
    padding-top: var(--s2);
  }
  .of b {
    font-weight: 600;
  }
  .big .figure {
    margin-left: auto;
    font-size: var(--text-md);
    font-weight: 600;
    font-variant-numeric: tabular-nums;
    user-select: text;
  }
  .wide {
    overflow-x: auto;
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
  td.unit {
    margin: 0;
    font-size: var(--text-xs);
  }
  th.num,
  td.num {
    text-align: right;
    font-variant-numeric: tabular-nums;
  }
  td.num {
    user-select: text;
  }
  /* Three streams, a drum's, side by side in the pane as it is at first; the
     names stay put when more of them scroll. */
  .many th,
  .many td {
    padding: 0 var(--s1);
  }
  .many tr > :first-child {
    padding-left: var(--s2);
    position: sticky;
    left: 0;
    background: var(--bg);
  }
  .many tr > :last-child {
    padding-right: var(--s2);
  }
  .pick th {
    padding: 0;
  }
  .pick button {
    width: 100%;
    height: var(--row);
    justify-content: flex-start;
    border-radius: 0;
    padding: 0 var(--s2);
  }
  .on {
    background: var(--accent-bg);
  }
</style>
