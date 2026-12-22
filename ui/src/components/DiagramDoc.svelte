<script lang="ts">
  // A flowsheet's diagram (M14 step 12, D9): the document's other view
  // (note 5). Drawn from the service's flowsheet and the file's [diagram],
  // or the automatic layout where it has none; streams routed on the grid.
  // Pan (the middle button, or Space and drag; the arrows with nothing
  // selected), zoom (the wheel, about the pointer), select (a click, Shift
  // to add, a band on the ground, Ctrl+A, [ and ] to step), move (a drag,
  // the arrows a cell, Shift five), each move one edit to the file (D5).
  // A unit from the palette by pointer events, not HTML5 drag and drop,
  // which Tauri's window takes for its own file drops on Windows.
  import { tick, untrack } from 'svelte';
  import type { App } from '../app.svelte';
  import type { Doc } from '../lib/documents';
  import {
    endOf,
    guided,
    namesOf,
    nudged,
    pathOfLine,
    placedAt,
    previewLine,
    type Drawing,
    type Guide,
  } from '../lib/diagram';
  import type { Cell } from '../lib/route';
  import { cell } from '../lib/symbols';
  import { flatten } from '../lib/tree';
  import Symbol from './Symbol.svelte';
  import Icon from './Icon.svelte';
  import { insertable, lineNear, toggled, unitStates } from '../lib/diagram';
  import { palette, symbolOf, typeNames, typicalPorts, type Drawn } from '../lib/symbols';

  let { app, doc }: { app: App; doc: Doc } = $props();

  // The toolbar's buttons are the Flowsheet and View menus' commands (their
  // keys in each title), so the toolbar is a shortcut, never the only way.
  const run = (id: string) => {
    const c = app.command(id);
    if (c) void app.runCommand(c);
  };
  const keyOf = (id: string) => {
    const k = app.command(id)?.key;
    return k ? ` (${k})` : '';
  };
  const aligns = [
    ['left', 'Align left edges'],
    ['centre', 'Align centres across'],
    ['right', 'Align right edges'],
    ['top', 'Align top edges'],
    ['middle', 'Align middles down'],
    ['bottom', 'Align bottom edges'],
  ] as const;
  const st = $derived(app.diagramOf(doc.uri));
  let el: SVGSVGElement | undefined = $state();
  let box: HTMLDivElement | undefined = $state();
  const uid = `d${Math.random().toString(36).slice(2, 8)}`;

  // The flowsheet asked again as the text changes, and once the service
  // has checked it (its diagnostics come after each load: a request made
  // before then answers the last load, stale).
  $effect(() => {
    void doc.diagnostics;
    const v = doc.version;
    const s = st;
    if (app.serviceState !== 'ready') return;
    const t = setTimeout(() => void s.refresh(v), 60);
    return () => clearTimeout(t);
  });

  // The element's size, for zooming about its centre and fitting.
  $effect(() => {
    const e = el;
    const s = st;
    if (!e) return;
    const ro = new ResizeObserver(() => {
      const r = e.getBoundingClientRect();
      s.measure(r.width, r.height);
    });
    ro.observe(e);
    return () => ro.disconnect();
  });

  // The selection is one (docs/ui-design.md): the tree's unit or feed
  // chosen, the diagram's follows; the diagram's one, the tree's follows.
  $effect(() => {
    const sel = app.selected;
    const s = st;
    if (!sel || sel.uri !== doc.uri) return;
    const [kind, ...rest] = sel.id.split('.');
    const id = kind === 'unit' ? `unit:${rest.join('.')}` : kind === 'feed' ? `feed:${rest.join('.')}` : null;
    // A row the diagram doesn't draw (Units, a stream, a study): nothing selected on it.
    if (!id) untrack(() => s.selection.size && s.select([]));
    else if (untrack(() => !s.selection.has(id))) s.select([id]);
  });
  // The diagram's choice to the app, on its own change alone: reading the
  // app's selection here would put the diagram's back over the tree's.
  $effect(() => {
    const sel = st.selection;
    untrack(() => app.diagramSelected(doc.uri, sel));
  });

  type Drag =
    | { kind: 'move'; anchor: string; ids: ReadonlySet<string>; from: Cell; dx: number; dy: number; guides: Guide[] }
    | { kind: 'band'; a: Cell; b: Cell; add: boolean }
    | { kind: 'pan'; sx: number; sy: number; vx: number; vy: number }
    | { kind: 'wire'; from: { node: string; port: string }; a: Cell; b: Cell };

  /** A name being edited in place (F2), at its place on the element. */
  let renaming = $state<{ id: string; text: string; x: number; y: number } | null>(null);

  function startRename() {
    const [id] = st.selection;
    const n = st.drawing.nodes.find((m) => m.id === id);
    if (!n || st.selection.size !== 1) return;
    const v = st.view;
    renaming = {
      id: n.id,
      text: n.name,
      x: v.x + (n.x * cell + n.d.label.x) * v.k,
      y: v.y + (n.y * cell + n.d.label.y) * v.k,
    };
  }

  /** The name's field takes the focus, its text selected, once it's there. */
  function grab(node: HTMLInputElement) {
    void tick().then(() => {
      node.focus();
      node.select();
    });
  }

  async function endRename(keep: boolean) {
    const r = renaming;
    renaming = null;
    box?.focus();
    if (r && keep) await st.rename(r.id, r.text.trim());
  }

  /** A port's pointer down: a line drawn from it to the port it's dropped on. */
  function portDown(e: PointerEvent, node: string, port: string) {
    if (e.button !== 0) return;
    box?.focus();
    const p = at(e);
    drag = { kind: 'wire', from: { node, port }, a: p, b: p };
    box?.setPointerCapture?.(e.pointerId);
    e.preventDefault();
    e.stopPropagation();
  }

  /** The port under the pointer, by the element there. */
  function portAt(e: PointerEvent): { node: string; port: string } | null {
    const t = document.elementFromPoint(e.clientX, e.clientY);
    const g = t?.closest?.('[data-port]');
    const node = g?.getAttribute('data-node');
    const port = g?.getAttribute('data-port');
    return node && port ? { node, port } : null;
  }

  /**
   * A unit from the palette, following the pointer: dragged from its symbol
   * and let go on a stream, or its symbol clicked (armed) and then a stream
   * clicked. `at` is its corner on the drawing, in cells, while the pointer
   * is over the drawing; `stream` the one it would go on.
   */
  type Placing = {
    type: string;
    d: Drawn;
    at: Cell | null;
    stream: string | null;
    held: boolean;
    sx: number;
    sy: number;
  };
  let placing = $state<Placing | null>(null);

  function paletteDown(e: PointerEvent, type: string, d: Drawn) {
    if (e.button !== 0) return;
    if (!(type in insertable)) {
      e.preventDefault();
      app.note('info', unavailable(type));
      return;
    }
    box?.focus();
    placing = { type, d, at: null, stream: null, held: true, sx: e.clientX, sy: e.clientY };
    box?.setPointerCapture?.(e.pointerId);
    e.preventDefault();
    e.stopPropagation();
  }

  /** Why a type isn't added from the palette: it wouldn't load as the palette writes it. */
  const unavailable = (type: string) =>
    `${typeNames[type] ?? type}: it needs a specification of its own to load, so add it in the text.`;

  /** Where the unit being placed would go, for the pointer at e: off the drawing over the palette. */
  function aim(e: PointerEvent, q: Placing): Placing {
    const r = el?.getBoundingClientRect();
    const pal = box?.querySelector('.palette')?.getBoundingClientRect();
    const over =
      !!r &&
      e.clientX >= r.left &&
      e.clientX < r.right &&
      e.clientY >= r.top &&
      e.clientY < r.bottom &&
      !(pal && e.clientX < pal.right);
    if (!over) return { ...q, at: null, stream: null };
    const p = at(e);
    const c = { x: Math.round(p.x / cell), y: Math.round(p.y / cell) };
    const corner = { x: c.x - Math.floor(q.d.w / 2), y: c.y - Math.floor(q.d.h / 2) };
    return { ...q, at: corner, stream: lineNear(st.lines, c) };
  }

  /** The unit put where it's aimed: on its stream, or a note why not. */
  function place(q: Placing) {
    placing = null;
    if (q.at) void st.insert(q.type, q.stream, q.at);
  }
  let drag = $state<Drag | null>(null);
  let space = false;

  /** A pointer's place on the drawing, px. */
  function at(e: { clientX: number; clientY: number }): Cell {
    const r = el?.getBoundingClientRect() ?? { left: 0, top: 0 };
    const v = st.view;
    return { x: (e.clientX - r.left - v.x) / v.k, y: (e.clientY - r.top - v.y) / v.k };
  }

  /** What's shown: the drawing, the blocks being dragged where they'd go. */
  const shown = $derived.by((): Drawing => {
    const d = drag;
    if (d?.kind !== 'move' || (!d.dx && !d.dy)) return st.drawing;
    return placedAt(st.drawing, nudged(st.drawing, d.ids, d.dx, d.dy));
  });

  /** The lines shown: those of the blocks being dragged drawn plainly until they're dropped. */
  const lines = $derived.by(() => {
    const d = drag;
    if (d?.kind !== 'move' || (!d.dx && !d.dy)) return st.lines;
    const byId = new Map(shown.nodes.map((n) => [n.id, n]));
    return st.lines.map((l, i) => {
      const w = shown.wires[i];
      if (!w || (!d.ids.has(w.from.node) && !d.ids.has(w.to.node))) return l;
      const a = byId.get(w.from.node);
      const b = byId.get(w.to.node);
      const from = a && endOf(a, w.from.port);
      const to = b && endOf(b, w.to.port);
      return from && to ? { ...l, points: previewLine(from, to) } : l;
    });
  });

  /** Each unit's state, as the tree has it. */
  const states = $derived(unitStates(flatten(app.tree(doc))));

  /** Streams named on their tags aren't named again beside their lines. */
  const tagged = $derived(
    new Set(
      shown.wires
        .filter((w) => !w.from.node.startsWith('unit:') || !w.to.node.startsWith('unit:'))
        .map((w) => w.stream),
    ),
  );

  /** Every name's place, off the lines, blocks and other names. */
  const names = $derived(namesOf(shown, lines, tagged));

  function down(e: PointerEvent, id: string | null) {
    box?.focus();
    // An armed unit goes where it's clicked; any other button puts it back.
    if (placing) {
      const q = aim(e, placing);
      if (e.button === 0) place(q);
      else placing = null;
      e.preventDefault();
      e.stopPropagation();
      return;
    }
    if (e.button === 1 || (e.button === 0 && space)) {
      drag = { kind: 'pan', sx: e.clientX, sy: e.clientY, vx: st.view.x, vy: st.view.y };
    } else if (e.button !== 0) return;
    else if (id) {
      if (e.shiftKey) {
        st.select(toggled(st.selection, id));
        return;
      }
      if (!st.selection.has(id)) st.select([id]);
      drag = { kind: 'move', anchor: id, ids: st.selection, from: at(e), dx: 0, dy: 0, guides: [] };
    } else {
      const p = at(e);
      if (!e.shiftKey) st.select([]);
      drag = { kind: 'band', a: p, b: p, add: e.shiftKey };
    }
    (e.currentTarget as Element).setPointerCapture?.(e.pointerId);
    e.preventDefault();
    e.stopPropagation();
  }

  function moved(e: PointerEvent) {
    if (placing) {
      const q = aim(e, placing);
      if (q.at?.x !== placing.at?.x || q.at?.y !== placing.at?.y || q.stream !== placing.stream) placing = q;
      return;
    }
    const d = drag;
    if (!d) return;
    if (d.kind === 'wire') {
      drag = { ...d, b: at(e) };
    } else if (d.kind === 'pan') {
      st.pan(d.vx + e.clientX - d.sx - st.view.x, d.vy + e.clientY - d.sy - st.view.y);
    } else if (d.kind === 'band') {
      drag = { ...d, b: at(e) };
    } else {
      const p = at(e);
      let dx = Math.round((p.x - d.from.x) / cell);
      let dy = Math.round((p.y - d.from.y) / cell);
      let guides: Guide[] = [];
      // Guides pull a single block into line, unless Alt holds them off.
      if (st.snap && !e.altKey && d.ids.size === 1) ({ dx, dy, guides } = guided(st.drawing, d.anchor, dx, dy));
      if (dx !== d.dx || dy !== d.dy || guides.length !== d.guides.length) drag = { ...d, dx, dy, guides };
    }
  }

  function up(e: PointerEvent) {
    if (placing?.held) {
      // A drag puts it where it's let go; a click arms it for the next click.
      const far = Math.abs(e.clientX - placing.sx) + Math.abs(e.clientY - placing.sy) > 4;
      if (far) place(aim(e, placing));
      else placing = { ...placing, held: false };
      return;
    }
    const d = drag;
    drag = null;
    if (d?.kind === 'wire') {
      const to = portAt(e);
      if (to && (to.node !== d.from.node || to.port !== d.from.port)) void st.connect(d.from, to);
      return;
    }
    if (d?.kind === 'move' && (d.dx || d.dy)) void st.move(nudged(st.drawing, d.ids, d.dx, d.dy));
    else if (d?.kind === 'band') {
      const x0 = Math.min(d.a.x, d.b.x) / cell;
      const x1 = Math.max(d.a.x, d.b.x) / cell;
      const y0 = Math.min(d.a.y, d.b.y) / cell;
      const y1 = Math.max(d.a.y, d.b.y) / cell;
      const inside = st.drawing.nodes.filter((n) => n.x >= x0 && n.x + n.d.w <= x1 && n.y >= y0 && n.y + n.d.h <= y1);
      const ids = inside.map((n) => n.id);
      if (inside.length || !d.add) st.select(d.add ? [...st.selection, ...ids] : ids);
    }
  }

  function wheel(e: WheelEvent) {
    e.preventDefault();
    const r = el?.getBoundingClientRect() ?? { left: 0, top: 0 };
    if (e.shiftKey) st.pan(-e.deltaY, -e.deltaX);
    else st.zoom(Math.pow(1.0015, -e.deltaY), e.clientX - r.left, e.clientY - r.top);
  }

  function key(e: KeyboardEvent) {
    const arrows: Record<string, [number, number]> = {
      ArrowLeft: [-1, 0],
      ArrowRight: [1, 0],
      ArrowUp: [0, -1],
      ArrowDown: [0, 1],
    };
    const a = arrows[e.key];
    if (e.key === ' ') space = true;
    if (e.key === 'Escape' && placing) {
      e.stopPropagation();
      placing = null;
      return;
    }
    if (a && !e.altKey && !e.ctrlKey && !e.metaKey) {
      e.preventDefault();
      e.stopPropagation();
      const n = e.shiftKey ? 5 : 1;
      if (st.selection.size) void st.nudge(a[0] * n, a[1] * n);
      else st.pan(-a[0] * 40 * n, -a[1] * 40 * n);
    } else if ((e.key === 'Delete' || e.key === 'Backspace') && st.selection.size) {
      e.preventDefault();
      e.stopPropagation();
      void st.remove();
    } else if (e.key === 'F2' && st.selection.size === 1) {
      e.preventDefault();
      e.stopPropagation();
      startRename();
    } else if (e.key === 'Escape' && st.selection.size) {
      e.stopPropagation();
      st.select([]);
    } else if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'a') {
      e.preventDefault();
      e.stopPropagation();
      st.select(st.drawing.nodes.map((n) => n.id));
    } else if ((e.key === ']' || e.key === '[') && st.drawing.nodes.length) {
      const ids = st.drawing.nodes.map((n) => n.id);
      const [cur] = st.selection;
      const i = cur ? ids.indexOf(cur) : -1;
      const next = ids[(i + (e.key === ']' ? 1 : ids.length - 1) + (i < 0 && e.key === '[' ? 1 : 0)) % ids.length];
      if (next) st.select([next]);
    }
  }

  const v = $derived(st.view);
  /** The visible part of the drawing, px: where the grid is drawn. */
  const seen = $derived({ x: -v.x / v.k, y: -v.y / v.k, w: st.size.w / v.k, h: st.size.h / v.k });
  const px = (n: number) => n * cell;
</script>

<svelte:window onkeyup={(e) => e.key === ' ' && (space = false)} />

<div class="bar" role="toolbar" aria-label="Diagram">
  <button
    class:on={app.settings.grid}
    aria-pressed={app.settings.grid}
    title="Grid{keyOf('view.grid')}"
    onclick={() => run('view.grid')}
  >
    <Icon name="grid" label="Grid" />
  </button>
  <button
    class:on={app.settings.snap}
    aria-pressed={app.settings.snap}
    title="Snap to guides{keyOf('view.snap')}; Alt while dragging leaves them"
    onclick={() => run('view.snap')}
  >
    <Icon name="snap" label="Snap to guides" />
  </button>
  <span class="sep"></span>
  {#each aligns as [how, title] (how)}
    <button
      title="{title}{keyOf(`flowsheet.align.${how}`)}"
      disabled={st.selection.size < 2}
      onclick={() => void st.align(how)}
    >
      <Icon name="align-{how}" label={title} />
    </button>
  {/each}
  <button
    title="Distribute across{keyOf('flowsheet.distribute.across')}"
    disabled={st.selection.size < 3}
    onclick={() => void st.distribute('across')}
  >
    <Icon name="distribute-across" label="Distribute across" />
  </button>
  <button
    title="Distribute down{keyOf('flowsheet.distribute.down')}"
    disabled={st.selection.size < 3}
    onclick={() => void st.distribute('down')}
  >
    <Icon name="distribute-down" label="Distribute down" />
  </button>
  <span class="sep"></span>
  <button
    title="Flip horizontally{keyOf('flowsheet.flip.horizontal')}"
    disabled={![...st.selection].some((id) => id.startsWith('unit:'))}
    onclick={() => void st.flip('horizontal')}
  >
    <Icon name="flip-horizontal" label="Flip horizontally" />
  </button>
  <button
    title="Flip vertically{keyOf('flowsheet.flip.vertical')}"
    disabled={![...st.selection].some((id) => id.startsWith('unit:'))}
    onclick={() => void st.flip('vertical')}
  >
    <Icon name="flip-vertical" label="Flip vertically" />
  </button>
  <span class="sep"></span>
  <button class="text" title="Lay the flowsheet out again: one edit, undone by Ctrl+Z" onclick={() => void st.layOut()}>
    <Icon name="layout" />Lay out
  </button>
  <span class="grow"></span>
  <button title="Zoom out{keyOf('view.zoomOut')}" onclick={() => st.zoom(1 / 1.25)}>
    <Icon name="zoom-out" label="Zoom out" />
  </button>
  <span class="zoom mono" aria-live="polite">{Math.round(st.view.k * 100)}%</span>
  <button title="Zoom in{keyOf('view.zoomIn')}" onclick={() => st.zoom(1.25)}>
    <Icon name="zoom-in" label="Zoom in" />
  </button>
  <button title="Fit the flowsheet{keyOf('view.fit')}" onclick={() => st.fit()}>
    <Icon name="fit" label="Fit" />
  </button>
</div>

<div
  class="canvas"
  class:panning={drag?.kind === 'pan'}
  class:wiring={drag?.kind === 'wire'}
  tabindex="0"
  role="listbox"
  aria-multiselectable="true"
  aria-label={`${doc.name}: the diagram`}
  aria-busy={!st.fresh}
  data-uri={doc.uri}
  onpointerdown={(e) => down(e, null)}
  onpointermove={moved}
  onpointerup={up}
  onpointercancel={() => (drag = null)}
  onwheel={wheel}
  onkeydown={key}
  class:placing={!!placing}
  bind:this={box}
>
  <!-- The palette (docs/ui-design.md): every unit type in its group, named on hover; drag one onto a stream. -->
  <div class="palette" role="toolbar" aria-label="Units" aria-orientation="vertical">
    {#each palette as g (g.group)}
      <div class="group" title={g.group}>
        {#each g.types as type (type)}
          {@const [ins, outs] = typicalPorts[type] ?? [['in'], ['out']]}
          {@const d = symbolOf(type, ins, outs)}
          {@const can = type in insertable}
          <div
            class="item"
            role="button"
            tabindex="-1"
            class:armed={placing?.type === type}
            class:unavailable={!can}
            aria-pressed={placing?.type === type}
            aria-disabled={!can}
            title={can
              ? `${typeNames[type] ?? type}: drag it onto a stream, or click it and then the stream (Esc to put it back)`
              : unavailable(type)}
            aria-label={typeNames[type] ?? type}
            onpointerdown={(e) => paletteDown(e, type, d)}
          >
            <svg class="pfd" viewBox="-2 -2 {d.w * cell + 4} {d.h * cell + 4}" role="presentation">
              <Symbol {d} x={0} y={0} />
            </svg>
          </div>
        {/each}
      </div>
    {/each}
  </div>
  {#if renaming}
    <input
      class="rename"
      style:left="{renaming.x}px"
      style:top="{renaming.y - 14}px"
      bind:value={renaming.text}
      use:grab
      aria-label="New name"
      onkeydown={(e) => {
        e.stopPropagation();
        if (e.key === 'Enter') void endRename(true);
        else if (e.key === 'Escape') void endRename(false);
      }}
      onblur={() => void endRename(true)}
    />
  {/if}
  <svg bind:this={el} class="diagram pfd" role="presentation">
    <defs>
      <pattern id="{uid}-minor" width={cell} height={cell} patternUnits="userSpaceOnUse">
        <path d="M{cell},0 V{cell} H0" class="minor" />
      </pattern>
      <pattern id="{uid}-major" width={cell * 5} height={cell * 5} patternUnits="userSpaceOnUse">
        {#if v.k * cell >= 5}<rect width={cell * 5} height={cell * 5} fill="url(#{uid}-minor)" />{/if}
        <path d="M{cell * 5},0 V{cell * 5} H0" class="major" />
      </pattern>
      <marker id="{uid}-arrow" viewBox="0 0 8 8" refX="8" refY="4" markerWidth="8" markerHeight="8" orient="auto">
        <path d="M0,1 L8,4 L0,7 Z" class="head" />
      </marker>
    </defs>
    <g transform="translate({v.x},{v.y}) scale({v.k})">
      {#if st.grid}<rect x={seen.x} y={seen.y} width={seen.w} height={seen.h} fill="url(#{uid}-major)" />{/if}
      {#each lines as l (l.id)}
        <path class="stream" class:blocked={l.blocked} d={pathOfLine(l.points)} marker-end="url(#{uid}-arrow)" />
        <path class="reach" d={pathOfLine(l.points)}><title>{l.id}</title></path>
        {@const p = names.streams.get(l.id)}
        {#if p}<text class="sname" x={p.x} y={p.y} text-anchor={p.anchor}>{l.id}</text>{/if}
      {/each}
      {#each shown.nodes as n (n.id)}
        <g
          class="node"
          role="option"
          tabindex="-1"
          aria-label={`${n.kind} ${n.name}`}
          aria-selected={st.selection.has(n.id)}
          onpointerdown={(e) => down(e, n.id)}
        >
          <rect class="hit" x={px(n.x)} y={px(n.y)} width={px(n.d.w)} height={px(n.d.h)} />
          <Symbol d={n.d} x={px(n.x)} y={px(n.y)} />
          {#each n.d.ports as q (q.name)}
            <circle
              class="port"
              role="button"
              tabindex="-1"
              aria-label={`${n.name}'s ${q.name}`}
              class:in={q.dir === 'in'}
              data-node={n.id}
              data-port={q.name}
              cx={px(n.x + q.x)}
              cy={px(n.y + q.y)}
              r="3"
              onpointerdown={(e) => portDown(e, n.id, q.name)}
            >
              <title>{q.name}</title>
            </circle>
          {/each}
          {#if n.kind === 'unit'}
            {@const p = names.units.get(n.id)}
            {#if p}<text class="uname" x={p.x} y={p.y} text-anchor={p.anchor}>{n.name}</text>{/if}
            {@const s = states.get(n.id)}
            {#if s && s.state !== 'complete'}
              {@const mx = px(n.x + n.d.w) + 2}
              {@const my = px(n.y) - 8}
              <g class="mark {s.state}" transform="translate({mx},{my})">
                <title>{s.why ? `${s.state}: ${s.why}` : s.state}</title>
                {#if s.state === 'solved'}<circle cx="3" cy="3" r="3" />
                {:else if s.state === 'unsolved' || s.state === 'incomplete'}<circle
                    cx="3"
                    cy="3"
                    r="2.5"
                    class="ring"
                  />
                {:else if s.state === 'warning'}<path d="M3,0 L6,6 H0 Z" />
                {:else}<rect width="6" height="6" />{/if}
              </g>
            {/if}
          {:else}
            <text class="tag" x={px(n.x) + n.d.label.x} y={px(n.y) + n.d.label.y}>{n.name}</text>
          {/if}
          {#if st.selection.has(n.id)}
            <rect class="selected" x={px(n.x) - 6} y={px(n.y) - 6} width={px(n.d.w) + 12} height={px(n.d.h) + 12} />
          {/if}
        </g>
      {/each}
      {#if placing?.at}
        <!-- The unit being placed: its symbol where it would go, and the stream it would take. -->
        {@const target = placing.stream ? lines.find((l) => l.id === placing?.stream) : undefined}
        {#if target}<path class="target" d={pathOfLine(target.points)} />{/if}
        <g class="ghost" class:astray={!placing.stream}>
          <Symbol d={placing.d} x={px(placing.at.x)} y={px(placing.at.y)} />
        </g>
      {/if}
      {#if drag?.kind === 'move'}
        {#each drag.guides as g, i (i)}
          {#if g.axis === 'x'}<line class="guide" x1={px(g.at)} x2={px(g.at)} y1={seen.y} y2={seen.y + seen.h} />
          {:else}<line class="guide" y1={px(g.at)} y2={px(g.at)} x1={seen.x} x2={seen.x + seen.w} />{/if}
        {/each}
      {:else if drag?.kind === 'wire'}
        <line class="guide" x1={drag.a.x} y1={drag.a.y} x2={drag.b.x} y2={drag.b.y} />
      {:else if drag?.kind === 'band'}
        <rect
          class="band"
          x={Math.min(drag.a.x, drag.b.x)}
          y={Math.min(drag.a.y, drag.b.y)}
          width={Math.abs(drag.b.x - drag.a.x)}
          height={Math.abs(drag.b.y - drag.a.y)}
        />
      {/if}
    </g>
    {#if st.sheet && !st.sheet.units}
      <text class="empty" x="24" y="32">{st.sheet.why ?? 'Nothing to draw yet.'}</text>
    {/if}
  </svg>
</div>

<style>
  /* Its buttons keep their size; a narrow document's bar wraps to a second row. */
  .bar {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--s1);
    min-height: var(--doc-bar);
    padding: calc(var(--s1) / 2) var(--s2);
    flex: none;
    background: var(--bg-chrome);
    border-bottom: var(--line) solid var(--rule);
  }
  .bar button {
    height: var(--button);
    min-width: var(--button);
    padding: 0 var(--s1);
    display: inline-flex;
    align-items: center;
    justify-content: center;
    gap: var(--s1);
    white-space: nowrap;
    flex: none;
  }
  .bar button.on {
    color: var(--accent);
    background: var(--bg);
  }
  .bar .sep {
    width: var(--line);
    height: var(--icon);
    margin: 0 var(--s1);
    background: var(--rule);
  }
  .bar .grow {
    flex: 1;
  }
  .zoom {
    min-width: calc(3 * var(--s3));
    text-align: center;
    color: var(--text-2);
    font-size: var(--text-xs);
  }
  .canvas {
    flex: 1;
    min-height: 0;
    display: flex;
    position: relative;
    outline: none;
    touch-action: none;
    user-select: none;
  }
  .canvas:focus-visible {
    outline: var(--line) solid var(--accent);
    outline-offset: calc(-1 * var(--line));
  }
  .diagram {
    flex: 1;
    min-height: 0;
    width: 100%;
    height: 100%;
    display: block;
    background: var(--bg);
    font-family: var(--font-ui);
  }
  .palette {
    width: var(--palette);
    flex: none;
    display: flex;
    flex-direction: column;
    gap: var(--s1);
    padding: var(--s1) 0;
    overflow-y: auto;
    background: var(--bg-chrome);
    border-right: var(--line) solid var(--rule);
  }
  .palette .group + .group {
    border-top: var(--line) solid var(--rule);
    padding-top: var(--s1);
  }
  .palette .item {
    width: var(--doc-bar);
    height: var(--button);
    margin: 0 auto;
    display: flex;
    align-items: center;
    justify-content: center;
    cursor: grab;
    border-radius: var(--radius);
  }
  .palette .item:hover {
    background: var(--bg-hover);
  }
  /* A type the palette can't add: drawn as a disabled button's text. */
  .palette .item.unavailable {
    --ink: var(--text-3);
    cursor: default;
  }
  .palette .item.unavailable:hover {
    background: none;
  }
  .palette svg {
    max-width: var(--button);
    max-height: var(--button);
  }
  .port {
    fill: var(--bg);
    stroke: var(--accent);
    stroke-width: 1;
    vector-effect: non-scaling-stroke;
    opacity: 0;
    cursor: crosshair;
  }
  .node:hover .port,
  .node[aria-selected='true'] .port,
  .canvas.wiring .port {
    opacity: 1;
  }
  .rename {
    position: absolute;
    width: var(--field);
    font: var(--text-xs) var(--font-ui);
    z-index: 1;
  }
  .panning {
    cursor: grabbing;
  }
  .minor {
    fill: none;
    stroke: var(--grid-minor);
    stroke-width: 1;
    vector-effect: non-scaling-stroke;
  }
  .major {
    fill: none;
    stroke: var(--grid-major);
    stroke-width: 1;
    vector-effect: non-scaling-stroke;
  }
  .stream {
    fill: none;
    stroke: var(--ink);
    stroke-width: var(--stroke-stream);
  }
  .stream.blocked {
    stroke: var(--error);
    stroke-dasharray: 4 3;
  }
  .head {
    fill: var(--ink);
  }
  .reach {
    fill: none;
    stroke: transparent;
    stroke-width: var(--s2);
    vector-effect: non-scaling-stroke;
  }
  .sname {
    font-size: var(--text-xs);
    fill: var(--text-2);
  }
  .uname {
    font-size: var(--text-xs);
    fill: var(--text);
  }
  .hit {
    fill: transparent;
  }
  .node {
    cursor: default;
    outline: none;
  }
  .selected {
    fill: none;
    stroke: var(--accent);
    stroke-width: 1;
    stroke-dasharray: 3 2;
    vector-effect: non-scaling-stroke;
  }
  .guide {
    stroke: var(--accent);
    stroke-width: 1;
    stroke-dasharray: 2 2;
    vector-effect: non-scaling-stroke;
  }
  .target {
    fill: none;
    stroke: var(--accent);
    stroke-width: 3;
    stroke-opacity: 0.5;
    vector-effect: non-scaling-stroke;
    pointer-events: none;
  }
  .ghost {
    opacity: 0.75;
    pointer-events: none;
  }
  /* Not over a stream: let go, nothing is added. */
  .ghost.astray {
    opacity: 0.35;
  }
  .canvas.placing {
    cursor: copy;
  }
  .palette .item.armed {
    background: var(--bg-hover);
    outline: var(--line) solid var(--accent);
  }
  .band {
    fill: color-mix(in srgb, var(--accent) 8%, transparent);
    stroke: var(--accent);
    stroke-width: 1;
    vector-effect: non-scaling-stroke;
  }
  .mark.solved {
    fill: var(--ok);
  }
  .mark.unsolved,
  .mark.incomplete {
    fill: none;
    stroke: var(--unsolved);
  }
  .mark.warning {
    fill: var(--warn);
  }
  .mark.error,
  .mark.failed {
    fill: var(--error);
  }
  .empty {
    font-size: var(--text-sm);
    fill: var(--text-2);
  }
</style>
