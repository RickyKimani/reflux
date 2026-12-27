<script lang="ts">
  // A flowsheet drawn small on its paper (M15's step 9, lib/sketch.ts): its
  // streams in the colours of their phases, or in ink where they aren't known;
  // or, with no flowsheet to draw, the words why.
  import { whenDrawn } from '../app.svelte';
  import { drawingOf, noPlaces, placedWhole, type LoadedSheet, type Places } from '../lib/diagram';
  import { autoLayout } from '../lib/layout';
  import { sketchOf, type Phases } from '../lib/sketch';
  import { cell } from '../lib/symbols';
  import Symbol from './Symbol.svelte';
  let {
    sheet,
    phases = null,
    names = true,
    why = '',
  }: { sheet: LoadedSheet | null; phases?: Phases | null; names?: boolean; why?: string } = $props();

  const ground = 2 * cell; // the paper's grid, px, whatever the drawing's scale
  const uid = $props.id();
  // Drawn once the window has: with its drawings the start page's first paint
  // came 50 ms later warm, 200 ms on a cold start (M15's step 9). Its paper's grid
  // waits too: a pattern is work of its own for the graphics process (step 13).
  let begun = $state(false);
  $effect(() => whenDrawn(() => (begun = true)));
  // A file with no places of its own is laid out first, as the diagram does it.
  let laid = $state.raw<{ sheet: LoadedSheet; places: Places } | null>(null);
  $effect(() => {
    const s = sheet;
    if (!begun || !s || placedWhole(s)) return;
    void autoLayout(drawingOf(s)).then((places) => (laid = { sheet: s, places }));
  });
  const drawn = $derived(
    !begun || !sheet
      ? null
      : placedWhole(sheet)
        ? sketchOf(sheet, noPlaces)
        : laid?.sheet === sheet
          ? sketchOf(sheet, laid.places)
          : null,
  );
  const phase = (stream: string) => phases?.[stream] ?? 'unknown';
</script>

<span class="paper" class:why={!!why}>
  {#if why}<span>{why}</span>
  {:else}
    {#if begun}
      <svg class="ground" aria-hidden="true">
        <pattern id="{uid}-ground" width={ground} height={ground} patternUnits="userSpaceOnUse">
          <path d="M0 0.5H{ground} M0.5 0V{ground}" />
        </pattern>
        <rect width="100%" height="100%" fill="url(#{uid}-ground)" />
      </svg>
    {/if}
    {#if drawn}
      <svg
        class="pfd drawing"
        style:max-width="{drawn.w}px"
        style:max-height="{drawn.h}px"
        viewBox="{drawn.x} {drawn.y} {drawn.w} {drawn.h}"
        aria-hidden="true"
      >
        {#each drawn.lines as l (l.d)}
          {@const p = phase(l.id)}
          <path class="stream {p}" d={l.d} />
          {#if p === 'both'}<path class="stream over" d={l.d} />{/if}
          <path class="head {p}" d={l.head} />
        {/each}
        {#each drawn.nodes as n (n.id)}
          <g class={n.kind}><Symbol d={n.d} x={n.x * cell} y={n.y * cell} /></g>
        {/each}
        {#if names}{#each drawn.names as n, i (i)}<text class="tag" x={n.x} y={n.y} text-anchor={n.anchor}>
              {n.text}
            </text>{/each}{/if}
      </svg>
    {/if}
  {/if}
</span>

<style>
  .paper {
    position: relative;
    height: var(--paper);
    padding: var(--s4);
    display: flex;
    align-items: center;
    justify-content: center;
    background: var(--bg);
  }
  .why {
    background: var(--bg-sunken);
    color: var(--text-2);
    text-align: center;
    overflow: hidden;
  }
  .why span {
    white-space: pre-line;
    overflow-wrap: anywhere;
    max-height: 100%;
  }
  .ground {
    position: absolute;
    inset: 0;
    width: 100%;
    height: 100%;
  }
  .ground path {
    fill: none;
    stroke: var(--grid-minor);
  }
  .drawing {
    position: relative;
    width: 100%;
    height: 100%;
  }
  /* Every line keeps its width, whatever the scale. */
  .drawing :global(*) {
    vector-effect: non-scaling-stroke;
  }
  .stream {
    fill: none;
    stroke-width: var(--curve);
    stroke: var(--ink);
  }
  .head {
    fill: var(--ink);
  }
  .stream.vapour,
  .stream.both {
    stroke: var(--vapour);
  }
  .stream.liquid,
  .stream.over {
    stroke: var(--liquid);
  }
  .stream.none {
    stroke: var(--text-3);
  }
  .stream.over {
    stroke-dasharray: 5 5;
  }
  .head.vapour {
    fill: var(--vapour);
  }
  .head.liquid,
  .head.both {
    fill: var(--liquid);
  }
  .head.none {
    fill: var(--text-3);
  }
  .feed :global(.outline),
  .product :global(.outline) {
    stroke: var(--text-3);
  }
</style>
