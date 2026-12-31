<script lang="ts">
  // The chart (D13): 1 px axes with their ticks outside, labels with units,
  // a light grid at the major ticks, curves at 1.5 px in the phases' colours
  // or neutral greys, direct labels in place of a legend, marks open or
  // filled. A crosshair reads the nearest point; a drag zooms, a double
  // click goes back. Compact, it's the Plots tab's preview: no reading.
  import {
    axisLabel,
    labelPlaces,
    markPlaces,
    nearest,
    pathOf,
    scales,
    ticks,
    traced,
    zoomOf,
    type Frame,
    type Nearest,
    type Plot,
  } from '../lib/chart';
  import { displayUnit, formatNumber } from '../lib/format';

  let {
    plot,
    compact = false,
    stale = false,
    svg = $bindable(null),
  }: { plot: Plot; compact?: boolean; stale?: boolean; svg?: SVGSVGElement | null } = $props();

  let width = $state(0);
  let height = $state(0);
  let zoom = $state<{ x: [number, number]; y: [number, number] } | null>(null);
  let hover = $state<Nearest | null>(null);
  let drag = $state<{ a: [number, number]; b: [number, number] } | null>(null);
  // A new plot (another choice, another run) is shown whole.
  $effect(() => {
    void plot;
    zoom = null;
    hover = null;
  });

  const frame: Frame = $derived(
    compact
      ? { width, height, left: 44, right: 72, top: 26, bottom: 28 }
      : { width, height, left: 64, right: 112, top: 12, bottom: 40 },
  );
  const sc = $derived(scales(plot, frame, zoom));
  const xt = $derived(ticks(sc.x, plot.x.log, compact ? 4 : 7, plot.x.whole));
  const yt = $derived(ticks(sc.y, plot.y.log, compact ? 3 : 6, plot.y.whole));
  // The curves as drawn, for the labels to keep clear of: the marks' first.
  const lines = $derived(traced(plot, sc, frame));
  const markAt = $derived(compact ? [] : markPlaces(plot, sc, frame, lines));
  const places = $derived(
    labelPlaces(
      plot,
      sc,
      frame,
      markAt.map((m) => m.box),
      12,
      lines,
    ),
  );
  const clip = `clip-${Math.random().toString(36).slice(2)}`;
  const inner = $derived({
    x: frame.left,
    y: frame.top,
    w: Math.max(0, width - frame.left - frame.right),
    h: Math.max(0, height - frame.top - frame.bottom),
  });

  const at = (e: PointerEvent | MouseEvent): [number, number] => {
    const r = (e.currentTarget as SVGSVGElement).getBoundingClientRect();
    return [e.clientX - r.left, e.clientY - r.top];
  };
  function move(e: PointerEvent) {
    if (compact) return;
    const p = at(e);
    if (drag) drag = { a: drag.a, b: p };
    hover = nearest(plot, sc, p[0], p[1]);
  }
  function down(e: PointerEvent) {
    if (compact || e.button !== 0) return;
    const p = at(e);
    drag = { a: p, b: p };
    (e.currentTarget as SVGSVGElement).setPointerCapture(e.pointerId);
  }
  function up() {
    if (!drag) return;
    const z = zoomOf(sc, drag.a, drag.b);
    drag = null;
    if (z) zoom = z;
  }

  const value = (v: number, unit: string) => `${formatNumber(v)}${unit ? ` ${displayUnit(unit)}` : ''}`;
  const readout = $derived(
    hover
      ? `${plot.series[hover.series]?.label ?? ''} · ${plot.x.short ?? plot.x.name} ${value(hover.x, plot.x.unit)} · ${plot.y.short ?? plot.y.name} ${value(hover.y, plot.y.unit)}`
      : zoom
        ? 'Zoomed: double-click to see it whole'
        : 'Drag to zoom',
  );
  const mx = (m: { x: number }) => sc.x(m.x);
  const my = (m: { y: number }) => sc.y(m.y);
  const shown = (m: { x: number; y: number }) =>
    Number.isFinite(mx(m)) &&
    Number.isFinite(my(m)) &&
    mx(m) >= frame.left - 0.5 &&
    mx(m) <= width - frame.right + 0.5 &&
    my(m) >= frame.top - 0.5 &&
    my(m) <= height - frame.bottom + 0.5;
</script>

<figure class="chart" class:compact class:stale aria-label={plot.title}>
  <div class="area" bind:clientWidth={width} bind:clientHeight={height}>
    {#if width > 0 && height > 0}
      <svg
        bind:this={svg}
        {width}
        {height}
        viewBox="0 0 {width} {height}"
        xmlns="http://www.w3.org/2000/svg"
        role="img"
        aria-label={`${plot.title}: ${axisLabel(plot.y)} against ${axisLabel(plot.x)}`}
        onpointermove={move}
        onpointerdown={down}
        onpointerup={up}
        onpointerleave={() => (hover = null)}
        ondblclick={() => (zoom = null)}
      >
        <defs>
          <clipPath id={clip}><rect x={inner.x} y={inner.y} width={inner.w} height={inner.h} /></clipPath>
        </defs>
        {#each yt as t (t.value)}
          <line class="gl" x1={frame.left} x2={width - frame.right} y1={sc.y(t.value)} y2={sc.y(t.value)} />
          <line class="ax" x1={frame.left - 4} x2={frame.left} y1={sc.y(t.value)} y2={sc.y(t.value)} />
          <text class="tl" x={frame.left - 6} y={sc.y(t.value) + 4} text-anchor="end">{t.label}</text>
        {/each}
        {#each xt as t (t.value)}
          <line class="gl" x1={sc.x(t.value)} x2={sc.x(t.value)} y1={frame.top} y2={height - frame.bottom} />
          <line
            class="ax"
            x1={sc.x(t.value)}
            x2={sc.x(t.value)}
            y1={height - frame.bottom}
            y2={height - frame.bottom + 4}
          />
          <text class="tl" x={sc.x(t.value)} y={height - frame.bottom + 15} text-anchor="middle">{t.label}</text>
        {/each}
        <line class="ax" x1={frame.left} x2={frame.left} y1={frame.top} y2={height - frame.bottom} />
        <line
          class="ax"
          x1={frame.left}
          x2={width - frame.right}
          y1={height - frame.bottom}
          y2={height - frame.bottom}
        />
        <g clip-path="url(#{clip})">
          {#each plot.series as s, k (s.id)}
            {#if !s.dots}
              <path
                class="cv {s.tone}"
                class:on={hover?.series === k}
                d={pathOf(s.points, sc, plot.x.log, plot.y.log)}
                data-series={s.id}
              />
            {/if}
          {/each}
        </g>
        <!-- Whole, even on the plot's own edge. -->
        {#each plot.series as s, k (s.id)}
          {#if s.dots || s.marked}
            {#each s.points as p, i (i)}
              {#if shown({ x: p[0], y: p[1] })}
                <circle class="dot {s.tone}" class:on={hover?.series === k} cx={sc.x(p[0])} cy={sc.y(p[1])} r="2.5" />
              {/if}
            {/each}
          {/if}
        {/each}
        {#each plot.marks as m, i (i)}
          {#if shown(m)}
            {#if m.kind === 'cross'}
              <path
                class="mk"
                d="M {mx(m) - 4} {my(m) - 4} L {mx(m) + 4} {my(m) + 4} M {mx(m) - 4} {my(m) + 4} L {mx(m) + 4} {my(m) -
                  4}"
              />
            {:else}
              <circle class="mk" class:filled={m.kind === 'filled'} cx={mx(m)} cy={my(m)} r="3.5" />
            {/if}
          {/if}
        {/each}
        {#each markAt as l (l.mark)}
          <text class="ml" x={l.x} y={l.y} text-anchor={l.anchor}>{plot.marks[l.mark]?.label}</text>
        {/each}
        {#each places as l (l.series)}
          <text
            class="dl"
            class:on={hover?.series === l.series}
            x={l.left ? l.x - 6 : l.x + 6}
            y={l.below ? l.y + 12 : l.y - 5}
            text-anchor={l.left ? 'end' : 'start'}
          >
            {plot.series[l.series]?.label}
          </text>
        {/each}
        {#if hover}
          <line class="hair" x1={sc.x(hover.x)} x2={sc.x(hover.x)} y1={frame.top} y2={height - frame.bottom} />
          <line class="hair" x1={frame.left} x2={width - frame.right} y1={sc.y(hover.y)} y2={sc.y(hover.y)} />
          <circle class="mk filled" cx={sc.x(hover.x)} cy={sc.y(hover.y)} r="3" />
        {/if}
        {#if drag}
          <rect
            class="drag"
            x={Math.min(drag.a[0], drag.b[0])}
            y={Math.min(drag.a[1], drag.b[1])}
            width={Math.abs(drag.a[0] - drag.b[0])}
            height={Math.abs(drag.a[1] - drag.b[1])}
          />
        {/if}
        {#if compact}
          <!-- Too small to turn the y axis's title: above it, and the x axis's at its end. -->
          <text class="al" x="4" y="11">{axisLabel(plot.y)}</text>
          <text class="al" x={width - frame.right + 8} y={height - frame.bottom + 4}>
            {axisLabel({ ...plot.x, name: plot.x.short ?? plot.x.name })}
          </text>
        {:else}
          <text class="al" x={frame.left + inner.w / 2} y={height - 6} text-anchor="middle">{axisLabel(plot.x)}</text>
          <text class="al" transform="translate(14 {frame.top + inner.h / 2}) rotate(-90)" text-anchor="middle">
            {axisLabel(plot.y)}
          </text>
        {/if}
      </svg>
    {/if}
  </div>
  {#if !compact}
    <figcaption class="read" aria-live="polite">{readout}</figcaption>
  {/if}
</figure>

<style>
  .chart {
    margin: 0;
    display: flex;
    flex-direction: column;
    min-height: 0;
    height: 100%;
  }
  .area {
    flex: 1;
    min-height: 0;
    position: relative;
  }
  svg {
    position: absolute;
    inset: 0;
    display: block;
    user-select: none;
    cursor: crosshair;
  }
  .compact svg {
    cursor: default;
  }
  .stale svg {
    opacity: 0.5;
  }
  .gl {
    stroke: var(--grid-major);
    stroke-width: var(--line);
  }
  .ax {
    stroke: var(--text-2);
    stroke-width: var(--line);
  }
  .tl,
  .dl,
  .ml {
    font-family: var(--font-ui);
    font-size: var(--text-xs);
    fill: var(--text-2);
    font-variant-numeric: tabular-nums;
  }
  .al {
    font-family: var(--font-ui);
    font-size: var(--text-xs);
    fill: var(--text);
  }
  .cv {
    fill: none;
    stroke-width: var(--curve);
    stroke-linejoin: round;
    stroke: var(--text-2);
  }
  .dot {
    fill: none;
    stroke-width: var(--line);
    stroke: var(--text-2);
  }
  .cv.vapour,
  .dot.vapour {
    stroke: var(--vapour);
  }
  .cv.liquid,
  .dot.liquid {
    stroke: var(--liquid);
  }
  .cv.liquid2,
  .dot.liquid2 {
    stroke: var(--liquid2);
  }
  .cv.on,
  .dot.on {
    stroke: var(--accent);
  }
  .dl.on {
    fill: var(--accent);
  }
  .mk {
    fill: var(--bg);
    stroke: var(--text);
    stroke-width: var(--line);
  }
  .mk.filled {
    fill: var(--text);
  }
  .hair {
    stroke: var(--text-3);
    stroke-width: var(--line);
    stroke-dasharray: 3 3;
  }
  .drag {
    fill: var(--accent-bg);
    stroke: var(--accent);
    stroke-width: var(--line);
  }
  .read {
    height: var(--row);
    line-height: var(--row);
    padding: 0 var(--s2);
    font-size: var(--text-xs);
    color: var(--text-2);
    font-variant-numeric: tabular-nums;
    border-top: var(--line) solid var(--rule);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
</style>
