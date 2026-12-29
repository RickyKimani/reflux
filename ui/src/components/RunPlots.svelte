<script lang="ts">
  // A run through time, plotted (M13 step 17): a panel to each unit of
  // measure, one above another on one time, each line named at its end, the
  // changes marked across them all, and one cursor read by all: clicked or
  // dragged here, moved by the slider under them, or sent to the next change.
  import { axisLabel, pathOf, scales, ticks, type Plot } from '../lib/chart';
  import type { Panel } from '../lib/moments';
  import { spread } from '../lib/moments';
  import { momentWords, nearest, timeUnit } from '../lib/time';
  let {
    panels,
    times,
    lasts,
    events,
    at,
    stale,
    svg = $bindable(null),
    onat,
  }: {
    panels: readonly Panel[];
    /** Every moment kept, s. */
    times: readonly number[];
    /** How long it was to last, s. */
    lasts: number;
    /** Each change by when, s, and what. */
    events: readonly { at: number; words: string }[];
    /** The moment looked at, by its place. */
    at: number;
    stale: boolean;
    svg?: SVGSVGElement | null;
    onat: (i: number) => void;
  } = $props();

  const uid = $props.id();
  let width = $state(0);
  const L = 64;
  /** Room for the longest name at a line's end. */
  const R = $derived(
    Math.min(240, Math.max(112, 14 + 6.2 * Math.max(0, ...panels.flatMap((p) => p.curves.map((c) => c.label.length))))),
  );
  const top = 18;
  const H = 116;
  const gap = 14;
  const foot = $derived(top + panels.length * (H + gap) - gap);
  const height = $derived(foot + 34);
  const unit = $derived(timeUnit(lasts));
  const inner = $derived(Math.max(0, width - L - R));
  const x = (s: number) => L + (lasts > 0 ? s / lasts : 0) * inner;

  /** Each panel's own scales, on the time in the axis's unit. */
  const drawn = $derived(
    panels.map((p, k) => {
      const plot: Plot = {
        title: p.name,
        x: { name: 'time', unit: unit.unit },
        y: { name: p.name, unit: p.unit },
        series: p.curves.map((c) => ({
          id: c.id,
          label: c.label,
          tone: 'neutral' as const,
          points: c.points.map(([t, v]): [number, number] => [t / unit.seconds, v]),
        })),
        marks: [],
      };
      const y0 = top + k * (H + gap);
      const frame = { width, height: y0 + H, left: L, right: R, top: y0, bottom: 0 };
      const sc = scales(plot, frame);
      sc.x.domain([0, lasts / unit.seconds]);
      const ends = plot.series.map((s) => {
        const last = [...s.points].reverse().find((q) => Number.isFinite(q[1]));
        return last ? sc.y(last[1]) + 4 : y0 + H;
      });
      return {
        p,
        plot,
        y0,
        sc,
        yt: ticks(sc.y, false, 4),
        xt: ticks(sc.x, false, 7),
        ends: spread(ends, 13, y0 + 8, y0 + H),
        now: p.curves.map((c) => (c.tone === 'set' ? NaN : (c.points[at]?.[1] ?? NaN))),
      };
    }),
  );
  /** A change's words, where they clear the next one's. */
  const said = $derived(
    events.map((e, i) => {
      const next = events[i + 1];
      const room = (next ? x(next.at) : width - 4) - x(e.at) - 8;
      return e.words.length * 5.8 <= room ? e.words : '';
    }),
  );

  let dragging = false;
  function go(e: PointerEvent) {
    const r = (e.currentTarget as SVGSVGElement).getBoundingClientRect();
    const s = ((e.clientX - r.left - L) / Math.max(inner, 1)) * lasts;
    const i = nearest(times, s);
    if (i >= 0 && i !== at) onat(i);
  }
  const now = $derived(times[at] ?? 0);
  const upcoming = $derived(events.find((e) => e.at > now + 1e-9 && e.at <= (times.at(-1) ?? 0)));
</script>

<figure class:stale aria-label="The run, plotted">
  <div class="area" bind:clientWidth={width} style:height="{height}px">
    {#if width > 0}
      <svg
        bind:this={svg}
        {width}
        {height}
        viewBox="0 0 {width} {height}"
        xmlns="http://www.w3.org/2000/svg"
        role="img"
        aria-label={panels.map((p) => `${p.name || p.curves[0]?.label} against time`).join('; ')}
        onpointerdown={(e) => {
          if (e.button !== 0) return;
          dragging = true;
          (e.currentTarget as SVGSVGElement).setPointerCapture(e.pointerId);
          go(e);
        }}
        onpointermove={(e) => dragging && go(e)}
        onpointerup={() => (dragging = false)}
        onpointercancel={() => (dragging = false)}
      >
        {#each drawn as g, k (k)}
          <defs>
            <clipPath id="{uid}-{k}"><rect x={L} y={g.y0 - 1} width={inner} height={H + 2} /></clipPath>
          </defs>
          {#each g.yt as t (t.value)}
            <line class="gl" x1={L} x2={width - R} y1={g.sc.y(t.value)} y2={g.sc.y(t.value)} />
            <text class="tl" x={L - 6} y={g.sc.y(t.value) + 4} text-anchor="end">{t.label}</text>
          {/each}
          {#each g.xt as t (t.value)}
            <line class="gl" x1={g.sc.x(t.value)} x2={g.sc.x(t.value)} y1={g.y0} y2={g.y0 + H} />
            {#if k === drawn.length - 1}
              <text class="tl" x={g.sc.x(t.value)} y={foot + 15} text-anchor="middle">{t.label}</text>
            {/if}
          {/each}
          <path class="ax" d="M{L} {g.y0}V{g.y0 + H}H{width - R}" />
          <g clip-path="url(#{uid}-{k})">
            {#each g.plot.series as s, i (s.id)}
              <path
                class="cv {g.p.curves[i]?.tone}"
                class:dashed={g.p.curves[i]?.dashed}
                d={pathOf(s.points, g.sc)}
                data-series={s.id}
              />
            {/each}
          </g>
          {#each g.p.curves as c, i (c.id)}
            <text class="dl {c.tone}" x={width - R + 6} y={g.ends[i]}>{c.label}</text>
          {/each}
          {#each g.now as v, i (i)}
            {#if Number.isFinite(v)}<circle class="dot" cx={x(now)} cy={g.sc.y(v)} r="2.5" />{/if}
          {/each}
          <text class="al" x={L + 6} y={g.y0 + 12}>{axisLabel(g.plot.y)}</text>
        {/each}
        {#each events as e, i (i)}
          <line class="event" x1={x(e.at)} x2={x(e.at)} y1={top} y2={foot}><title>{e.words}</title></line>
          <text class="tl" x={x(e.at) + 3} y="11">{said[i]}</text>
        {/each}
        <line class="cursor" x1={x(now)} x2={x(now)} y1={top} y2={foot} />
        <text class="al" x={width - R + 18} y={foot + 15}>time / {unit.unit}</text>
      </svg>
    {/if}
  </div>
</figure>
<div class="at">
  <label for="{uid}-at">At</label>
  <input
    id="{uid}-at"
    type="range"
    autocomplete="off"
    min="0"
    max={times.length - 1}
    step="1"
    value={at}
    aria-valuetext={momentWords(times, at)}
    oninput={(e) => onat(Number(e.currentTarget.value))}
  />
  <b role="status">{momentWords(times, at)}</b>
  <button type="button" class="push" disabled={!upcoming} onclick={() => upcoming && onat(nearest(times, upcoming.at))}>
    Go to the next change
  </button>
</div>

<style>
  figure {
    margin: 0;
    padding: 0 var(--s2);
  }
  svg {
    display: block;
    user-select: none;
    cursor: ew-resize;
  }
  .stale {
    opacity: 0.5;
  }
  .gl {
    stroke: var(--grid-major);
    stroke-width: var(--line);
  }
  .ax {
    fill: none;
    stroke: var(--text-2);
    stroke-width: var(--line);
  }
  text {
    font-family: var(--font-ui);
    font-size: var(--text-xs);
    fill: var(--text-2);
    font-variant-numeric: tabular-nums;
  }
  .al {
    fill: var(--text);
  }
  .cv {
    fill: none;
    stroke: var(--ink);
    stroke-width: var(--curve);
    stroke-linejoin: round;
  }
  .cv.vapour {
    stroke: var(--vapour);
  }
  .cv.liquid {
    stroke: var(--liquid);
  }
  .cv.liquid2 {
    stroke: var(--liquid2);
  }
  .cv.dashed {
    stroke-dasharray: 7 4;
  }
  .cv.set {
    stroke: var(--text-2);
    stroke-width: var(--line);
    stroke-dasharray: 4 3;
  }
  .dl.vapour {
    fill: var(--vapour);
  }
  .dl.liquid {
    fill: var(--liquid);
  }
  .dl.liquid2 {
    fill: var(--liquid2);
  }
  .event {
    stroke: var(--text-3);
    stroke-dasharray: 2 3;
  }
  .cursor {
    stroke: var(--accent);
  }
  .dot {
    fill: var(--bg);
    stroke: var(--accent);
    stroke-width: var(--curve);
  }
  .at {
    display: flex;
    align-items: center;
    gap: var(--s2);
    padding: 0 var(--s2);
    height: var(--bar);
    border-top: var(--line) solid var(--rule);
  }
  .at input {
    flex: 1;
    min-width: 0;
    accent-color: var(--accent);
  }
  .at b {
    min-width: var(--field);
    text-align: right;
    font-weight: 600;
    font-variant-numeric: tabular-nums;
  }
</style>
