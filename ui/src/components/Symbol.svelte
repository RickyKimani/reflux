<script lang="ts">
  // A unit's symbol (step 11) at (x, y) px: its shapes in one stroke, closed
  // ones filled with the ground, mirrored when flipped, its letter never. The
  // classes are styled where it's drawn, in a `.pfd` (app.css).
  import { cell, letterAt, mirrorOf, type Drawn } from '../lib/symbols';
  let { d, x = 0, y = 0 }: { d: Drawn; x?: number; y?: number } = $props();
  const W = $derived(d.w * cell);
  const H = $derived(d.h * cell);
</script>

<g transform="translate({x},{y})">
  <g transform={mirrorOf(d.flip, W, H)}>
    {#each d.shapes as s, i (i)}
      {#if s.kind === 'path'}<path d={s.d} class={s.closed ? 'outline' : 'line'} class:dashed={s.dashed} />
      {:else if s.kind === 'circle'}<circle cx={s.cx} cy={s.cy} r={s.r} class="outline" />
      {:else if s.kind === 'rect'}<rect x={s.x} y={s.y} width={s.w} height={s.h} rx={s.r} class="outline" />{/if}
    {/each}
  </g>
  {#each d.shapes as s, i (i)}
    {#if s.kind === 'letter'}
      {@const p = letterAt(d.flip, W, H, s.x, s.y)}
      <text x={p.x} y={p.y} class="letter">{s.text}</text>
    {/if}
  {/each}
</g>
