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
    // A pane hidden below, and brought back: two chevrons.
    'chevrons-down': 'M4 3.5l4 4 4-4 M4 8.5l4 4 4-4',
    'chevrons-up': 'M4 12.5l4-4 4 4 M4 7.5l4-4 4 4',
    check: 'M3 8.5l3 3 7-7',
    add: 'M8 3v10 M3 8h10',
    remove: 'M3 8h10',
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
