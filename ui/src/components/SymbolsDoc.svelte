<script lang="ts">
  // Help › Unit symbols (step 11): every unit type's symbol as the diagram
  // draws it, its ports named where streams meet them, the palette's groups
  // in order; then a feed's and a product's tags. The one sheet the set is
  // reviewed on, and a legend.
  import { cell, palette, symbolOf, tagOf, typeNames, typicalPorts, type Drawn, type PortPlace } from '../lib/symbols';
  import Symbol from './Symbol.svelte';

  const side = 72; // room for a port's name beside the symbol
  const above = 24;

  const drawn = (type: string): Drawn => {
    const [ins, outs] = typicalPorts[type] ?? [[], []];
    return symbolOf(type, ins, outs);
  };
  const place = (p: PortPlace) => {
    const x = side + p.x * cell;
    const y = above + p.y * cell;
    if (p.side === 'left') return { x: x - 5, y: y + 4, anchor: 'end' };
    if (p.side === 'right') return { x: x + 5, y: y + 4, anchor: 'start' };
    if (p.side === 'top') return { x: x + 5, y: y - 5, anchor: 'start' };
    return { x: x + 5, y: y + 13, anchor: 'start' };
  };
  const tags = [tagOf('feed', 'feed'), tagOf('product', 'product')];
</script>

<div class="sheet">
  <h1>Unit symbols</h1>
  <p class="lead">
    Each unit type as the diagram draws it, after ISO 10628: its ports where streams meet it, inlets ● and outlets ○. A
    port written as a list in the file (a mixer's <code>in</code>) is one port for each of its streams.
  </p>
  {#each palette as g (g.group)}
    <section>
      <h2>{g.group}</h2>
      <div class="row">
        {#each g.types as type (type)}
          {@const d = drawn(type)}
          <figure>
            <svg
              class="pfd"
              width={d.w * cell + 2 * side}
              height={d.h * cell + 2 * above}
              role="img"
              aria-label={typeNames[type]}
            >
              <Symbol {d} x={side} y={above} />
              {#each d.ports as p (p.name)}
                {@const at = place(p)}
                <circle
                  cx={side + p.x * cell}
                  cy={above + p.y * cell}
                  r="2.5"
                  class={p.dir === 'in' ? 'inlet' : 'outlet'}
                />
                <text x={at.x} y={at.y} text-anchor={at.anchor} class="port">{p.name}</text>
              {/each}
            </svg>
            <figcaption>{typeNames[type]} <code>{type}</code></figcaption>
          </figure>
        {/each}
      </div>
    </section>
  {/each}
  <section>
    <h2>Feeds and products</h2>
    <div class="row">
      {#each tags as d (d.type)}
        <figure>
          <svg class="pfd" width={d.w * cell + 2 * side} height={d.h * cell + 2 * above} role="img" aria-label={d.type}>
            <Symbol {d} x={side} y={above} />
            <text x={side + d.label.x} y={above + d.label.y} class="tag">{d.ports[0]?.name}</text>
          </svg>
          <figcaption>{d.type === 'feed' ? 'A feed' : 'A product'}</figcaption>
        </figure>
      {/each}
    </div>
  </section>
</div>

<style>
  .sheet {
    height: 100%;
    overflow: auto;
    padding: var(--s4) var(--s6);
    background: var(--bg);
  }
  h1 {
    font: 600 var(--text-md) var(--font-ui);
    margin: 0 0 var(--s1);
  }
  .lead {
    margin: 0 0 var(--s4);
    color: var(--text-2);
    max-width: var(--page);
  }
  h2 {
    font: 600 var(--text-sm) var(--font-ui);
    color: var(--text-2);
    margin: var(--s4) 0 var(--s1);
  }
  .row {
    display: flex;
    flex-wrap: wrap;
    align-items: flex-end;
    gap: var(--s2) var(--s4);
  }
  figure {
    margin: 0;
    display: flex;
    flex-direction: column;
    align-items: center;
  }
  figcaption {
    font-size: var(--text-sm);
  }
  figcaption code {
    color: var(--text-2);
    font: var(--text-xs) var(--font-mono);
    margin-left: var(--s1);
  }
  .port {
    font: var(--text-xs) var(--font-ui);
    fill: var(--text-2);
  }
  .inlet {
    fill: var(--ink);
  }
  .outlet {
    fill: var(--bg);
    stroke: var(--ink);
    stroke-width: 1;
  }
</style>
