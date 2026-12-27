<script lang="ts">
  // A list opened from a field (M15's D9): under it, or over it where there's
  // more room, in front of everything, closed by Esc, Tab or a press anywhere
  // else. The keys are its own while it's open; its opener takes them back.
  import { onMount, type Snippet } from 'svelte';
  import { dropped } from '../../lib/place';
  let {
    anchor,
    label,
    wide = false,
    onclose,
    children,
  }: {
    /** The field it's opened from. */
    anchor: HTMLElement;
    label: string;
    wide?: boolean;
    onclose: () => void;
    children: Snippet;
  } = $props();
  let el: HTMLDivElement | undefined = $state();
  let p = $state.raw<{ x: number; y: number; h: number } | null>(null);
  onMount(() => {
    if (!el) return;
    const r = anchor.getBoundingClientRect();
    const box = el.getBoundingClientRect();
    const of = { l: r.left, r: r.right, t: r.top, b: r.bottom };
    p = dropped(of, { w: box.width, h: box.height }, { w: innerWidth, h: innerHeight });
  });
  function keys(e: KeyboardEvent) {
    e.stopPropagation();
    if (e.key !== 'Escape' && e.key !== 'Tab') return;
    e.preventDefault();
    onclose();
  }
  // Portalled to the body: a form's or a document's box would clip it.
  function portal(node: HTMLElement) {
    document.body.appendChild(node);
    return { destroy: () => node.remove() };
  }
</script>

<svelte:window onblur={onclose} onresize={onclose} />

<div class="layer" use:portal>
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div
    class="away"
    onpointerdown={(e) => {
      e.preventDefault();
      e.stopPropagation();
      onclose();
    }}
    oncontextmenu={(e) => {
      e.preventDefault();
      onclose();
    }}
    onwheel={onclose}
  ></div>
  <div
    class="pop"
    class:wide
    role="dialog"
    aria-label={label}
    tabindex="-1"
    style:left={p ? `${p.x}px` : undefined}
    style:top={p ? `${p.y}px` : undefined}
    style:max-height={p ? `${p.h}px` : undefined}
    bind:this={el}
    onkeydown={keys}
    oncontextmenu={(e) => e.preventDefault()}
  >
    {@render children()}
  </div>
</div>

<style>
  .away {
    position: fixed;
    inset: 0;
    z-index: 4;
  }
  .pop {
    position: fixed;
    z-index: 5;
    width: calc(var(--form) - var(--s6));
    height: calc(var(--row) * 19);
    display: flex;
    flex-direction: column;
    overflow: hidden;
    background: var(--bg);
    border: var(--line) solid var(--rule-strong);
    border-radius: var(--radius);
    user-select: none;
  }
  .pop.wide {
    width: var(--overlay);
    height: calc(var(--row) * 13 + var(--s2));
  }
</style>
