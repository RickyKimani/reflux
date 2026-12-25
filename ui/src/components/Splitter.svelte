<script lang="ts">
  // The grip between two panes: dragged, it says how far; arrows move it a
  // grid step, for the keyboard.
  let {
    vertical = false,
    label,
    value,
    min = 120,
    max = 1200,
    onmove,
    ondone,
  }: {
    vertical?: boolean;
    label: string;
    value: number;
    min?: number;
    max?: number;
    onmove: (delta: number) => void;
    ondone: () => void;
  } = $props();
  let from: number | null = null;
  const down = (e: PointerEvent) => {
    from = vertical ? e.clientY : e.clientX;
    (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
  };
  const drag = (e: PointerEvent) => {
    if (from === null) return;
    const at = vertical ? e.clientY : e.clientX;
    onmove(at - from);
    from = at;
  };
  const up = () => {
    if (from !== null) ondone();
    from = null;
  };
  const keys = (e: KeyboardEvent) => {
    const step = { ArrowLeft: -8, ArrowUp: -8, ArrowRight: 8, ArrowDown: 8 }[e.key];
    if (step === undefined) return;
    e.preventDefault();
    onmove(step);
    ondone();
  };
</script>

<!-- WAI-ARIA's window splitter is a focusable separator with a value, which
     Svelte's checks take for a plain one. -->
<!-- svelte-ignore a11y_no_noninteractive_tabindex, a11y_no_noninteractive_element_interactions -->
<div
  class="splitter"
  class:vertical
  role="separator"
  tabindex="0"
  aria-label={label}
  aria-orientation={vertical ? 'horizontal' : 'vertical'}
  aria-valuenow={value}
  aria-valuemin={min}
  aria-valuemax={max}
  onpointerdown={down}
  onpointermove={drag}
  onpointerup={up}
  onpointercancel={up}
  onkeydown={keys}
></div>

<style>
  .splitter {
    width: var(--splitter);
    cursor: col-resize;
    flex: none;
    margin: 0 calc(var(--splitter) / -2);
    z-index: 1;
    position: relative;
  }
  .splitter.vertical {
    width: auto;
    height: var(--splitter);
    cursor: row-resize;
    margin: calc(var(--splitter) / -2) 0;
  }
  .splitter:hover,
  .splitter:focus-visible {
    background: var(--accent);
  }
</style>
