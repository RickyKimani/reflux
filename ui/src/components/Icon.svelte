<script lang="ts" module>
  // reflux's own icons (docs/ui-design.md): a 16 px grid, 1.25 px strokes,
  // round joins, currentColor. `f` paths are filled.
  const icons: Record<string, string> = {
    open: 'M1.5 4.5v8h11l2-6h-11l-2 6M1.5 4.5v-2h4l1 1.5h6v2.5',
    save: 'M2.5 2.5h9l2 2v9h-11z M5 2.5v3.5h5v-3.5 M5 13.5v-4h6v4',
    undo: 'M5.5 3.5l-3 3 3 3 M2.5 6.5h7a4 4 0 0 1 0 8h-3',
    redo: 'M10.5 3.5l3 3-3 3 M13.5 6.5h-7a4 4 0 0 0 0 8h3',
    stop: 'M3.5 3.5h9v9h-9z',
    auto: 'M13 8a5 5 0 1 1-1.5-3.5 M13 2.5v3h-3',
    down: 'M4 6l4 4 4-4',
    right: 'M6 4l4 4-4 4',
    close: 'M4 4l8 8 M12 4l-8 8',
    search: 'M7 2.5a4.5 4.5 0 1 1 0 9a4.5 4.5 0 1 1 0-9z M10.5 10.5l4 4',
    split: 'M1.5 2.5h13v11h-13z M8 2.5v11',
    window: 'M1.5 4.5h9v9h-9z M4.5 4.5v-3h10v9h-4',
    file: 'M3.5 1.5h6l3 3v10h-9z M9.5 1.5v3h3',
    new: 'M3.5 1.5h6l3 3v10h-9z M9.5 1.5v3h3 M8 7v5 M5.5 9.5h5',
    up: 'M4 10l4-4 4 4',
    // The palette by its symbols alone, and by name again.
    'chevrons-left': 'M12.5 4l-4 4 4 4 M7.5 4l-4 4 4 4',
    'chevrons-right': 'M3.5 4l4 4-4 4 M8.5 4l4 4-4 4',
    // A pane hidden below, and brought back: two chevrons.
    'chevrons-down': 'M4 3.5l4 4 4-4 M4 8.5l4 4 4-4',
    'chevrons-up': 'M4 12.5l4-4 4 4 M4 7.5l4-4 4 4',
    check: 'M3 8.5l3 3 7-7',
    add: 'M8 3v10 M3 8h10',
    // Vary this: a number moved either way.
    vary: 'M1.5 8h4.5 M10 8h4.5 M4 5.5L1.5 8 4 10.5 M12 5.5L14.5 8 12 10.5 M8 6a2 2 0 1 1 0 4a2 2 0 1 1 0-4z',
    // A flowsheet's two views (note 5): its text, its diagram.
    code: 'M5.5 4l-4 4 4 4 M10.5 4l4 4-4 4',
    diagram: 'M1.5 5.5h4v5h-4z M10.5 5.5h4v5h-4z M5.5 8h5',
    remove: 'M3 8h10',
    // The diagram's toolbar (step 12): the grid, snapping, align, distribute,
    // the automatic layout, zoom. An align's line is the edge kept.
    grid: 'M2.5 2.5h11v11h-11z M6.5 2.5v11 M9.5 2.5v11 M2.5 6.5h11 M2.5 9.5h11',
    snap: 'M3.5 2.5h3v6a1.5 1.5 0 0 0 3 0v-6h3v6a4.5 4.5 0 0 1-9 0z M3.5 5.5h3 M9.5 5.5h3',
    'align-left': 'M2.5 1.5v13 M4.5 3.5h8v3h-8z M4.5 9.5h5v3h-5z',
    'align-centre': 'M8 1.5v2 M8 6.5v3 M8 12.5v2 M3.5 3.5h9v3h-9z M5 9.5h6v3h-6z',
    'align-right': 'M13.5 1.5v13 M3.5 3.5h8v3h-8z M6.5 9.5h5v3h-5z',
    'align-top': 'M1.5 2.5h13 M3.5 4.5h3v8h-3z M9.5 4.5h3v5h-3z',
    'align-middle': 'M1.5 8h2 M6.5 8h3 M12.5 8h2 M3.5 3.5h3v9h-3z M9.5 5h3v6h-3z',
    'align-bottom': 'M1.5 13.5h13 M3.5 3.5h3v8h-3z M9.5 6.5h3v5h-3z',
    'distribute-across': 'M1.5 4.5h2v7h-2z M7 4.5h2v7h-2z M12.5 4.5h2v7h-2z',
    'distribute-down': 'M4.5 1.5h7v2h-7z M4.5 7h7v2h-7z M4.5 12.5h7v2h-7z',
    // Flips: a triangle and its mirror image across a broken axis.
    'flip-horizontal': 'M8 1.5v2 M8 5.5v2 M8 9.5v2 M8 13.5v1 M5.5 4v8l-4-4z M10.5 4v8l4-4z',
    'flip-vertical': 'M1.5 8h2 M5.5 8h2 M9.5 8h2 M13.5 8h1 M4 5.5h8l-4-4z M4 10.5h8l-4 4z',
    layout: 'M1.5 2.5h3v3h-3z M1.5 10.5h3v3h-3z M11.5 6.5h3v3h-3z M4.5 4h3.5v4h3.5 M4.5 12h3.5v-4',
    'zoom-in': 'M7 2.5a4.5 4.5 0 1 1 0 9a4.5 4.5 0 1 1 0-9z M10.5 10.5l4 4 M5 7h4 M7 5v4',
    'zoom-out': 'M7 2.5a4.5 4.5 0 1 1 0 9a4.5 4.5 0 1 1 0-9z M10.5 10.5l4 4 M5 7h4',
    fit: 'M1.5 5.5v-4h4 M10.5 1.5h4v4 M14.5 10.5v4h-4 M5.5 14.5h-4v-4',
  };
  const filled: Record<string, string> = { play: 'M4.5 2.5v11l9-5.5z' };
</script>

<script lang="ts">
  let { name, label = '' }: { name: string; label?: string } = $props();
</script>

<svg
  class="i"
  viewBox="0 0 16 16"
  role={label ? 'img' : undefined}
  aria-hidden={label ? undefined : 'true'}
  aria-label={label || undefined}
>
  {#if filled[name]}<path class="f" d={filled[name]} />{:else}<path d={icons[name] ?? ''} />{/if}
</svg>

<style>
  .i {
    width: var(--icon);
    height: var(--icon);
    flex: none;
    fill: none;
    stroke: currentColor;
    stroke-width: var(--stroke-symbol);
    stroke-linejoin: round;
    stroke-linecap: round;
  }
  .f {
    fill: currentColor;
    stroke: none;
  }
</style>
