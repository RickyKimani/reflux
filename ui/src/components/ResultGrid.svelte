<script lang="ts">
  // One of the service's tables (docs/service.md): its rows by label, its
  // columns each with its unit, in the session's set. A row's note, where
  // given, is shown beside it and greys it: a study's point with no value.
  import type { ResultTable } from '../lib/runs';
  import { displayUnit, formatNumber } from '../lib/format';
  let {
    table,
    figures,
    notes = [],
  }: { table: ResultTable; figures: number; notes?: ({ status: string; why: string } | undefined)[] } = $props();
  const cell = (v: number | string | null) => (typeof v === 'string' ? v : formatNumber(v, figures));
  const unitOf = (u: string) => (u === '' || u === '1' ? '' : displayUnit(u));
  const hasNotes = $derived(notes.some((n) => n !== undefined));
</script>

<table aria-label={table.name}>
  <thead>
    <tr>
      <th class="name">{table.label}</th>
      {#each table.columns as c, i (i)}<th class="num">
          {c.name}{#if unitOf(c.unit)}<span class="unit">{unitOf(c.unit)}</span>{/if}
        </th>{/each}
      {#if hasNotes}<th class="name">status</th>{/if}
    </tr>
  </thead>
  <tbody>
    {#each table.rows as r, i (i)}
      {@const note = notes[i]}
      <tr class:off={!!note && note.status !== 'solved'} title={note?.why || undefined}>
        <td class="name">{r.label}</td>
        {#each r.values as v, j (j)}<td class="num">{cell(v)}</td>{/each}
        {#if hasNotes}<td class="name">{note ? note.status.replace('_', ' ') : ''}</td>{/if}
      </tr>
    {/each}
  </tbody>
</table>

<style>
  table {
    border-collapse: collapse;
  }
  th,
  td {
    height: var(--row);
    padding: 0 var(--s2);
    border-bottom: var(--line) solid var(--rule);
    white-space: nowrap;
  }
  thead th {
    position: sticky;
    top: 0;
    background: var(--bg-chrome);
    font-weight: 500;
    vertical-align: bottom;
  }
  .unit {
    display: block;
    color: var(--text-2);
    font-size: var(--text-xs);
    font-weight: 400;
  }
  .name {
    text-align: left;
  }
  .num {
    text-align: right;
    min-width: calc(var(--s6) * 4);
  }
  tr.off td {
    color: var(--text-3);
  }
</style>
