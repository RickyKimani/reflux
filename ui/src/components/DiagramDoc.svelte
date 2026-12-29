<script lang="ts">
  // A flowsheet's diagram (M14 step 12, D9): the document's other view
  // (note 5). Drawn from the service's flowsheet and the file's [diagram],
  // or the automatic layout where it has none; streams routed on the grid.
  // Pan (the middle button, or Space and drag; the arrows with nothing
  // selected), zoom (the wheel, about the pointer), select (a click, Shift
  // to add, a band on the ground, Ctrl+A, [ and ] to step), move (a drag,
  // the arrows a cell, Shift five), each move one edit to the file (D5).
  // A click on a unit or a feed opens its form beside it, a right click its
  // menu (the owner's review of 2026-12-23): nothing needs the text.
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
  import { cell, tagOf, typeNames, type Drawn } from '../lib/symbols';
  import { flatten } from '../lib/tree';
  import Symbol from './Symbol.svelte';
  import Icon from './Icon.svelte';
  import { words } from './Mark.svelte';
  import FeedForm from './FeedForm.svelte';
  import UnitForm from './UnitForm.svelte';
  import ControllerForm from './plan/ControllerForm.svelte';
  import SpecForm from './plan/SpecForm.svelte';
  import { isPlan, type OpenForm } from '../diagram.svelte';
  import { loopRadius } from '../lib/loops';
  import Palette from './Palette.svelte';
  import ContextMenu from './ContextMenu.svelte';
  import {
    isLoaded,
    keyPlace,
    lineNear,
    blockOfRow,
    makerOf,
    sentence,
    takerOf,
    toggled,
    blockStates,
    type Node,
    type SheetPort,
  } from '../lib/diagram';
  import { linkLines, specMarks } from '../lib/marks';
  import { feedEnd, feedKeyPlace, openInlet, type FeedEntry, type Inlet } from '../lib/feed';
  import type { Table } from '../lib/basis';
  import type { ContextMenu as Menu } from '../lib/menu';
  import { beside, type Rect, sideOf, type Side } from '../lib/place';
  import { portLabel } from '../lib/unitform';

  // inView: the diagram shown, not the text beside it (both kept once shown).
  let { app, doc, inView = true }: { app: App; doc: Doc; inView?: boolean } = $props();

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

  // The flowsheet asked again once the service has checked the text as it
  // is (its diagnostics come after each load: a request made before then
  // answers the last load), and only while the diagram is shown: a hidden
  // one is asked when it's shown again. Step 17: two answers of 247 kB a
  // keystroke on 1,050 units, the diagram hidden, the next keystroke's
  // check waiting behind them.
  $effect(() => {
    void doc.diagnostics;
    const v = doc.checked;
    const s = st;
    if (!inView || v !== doc.version || app.serviceState !== 'ready') return;
    // At once for the first drawing (an open); 60 ms after a change, so
    // typing asks once it pauses.
    const t = setTimeout(() => void s.refresh(v), untrack(() => s.sheet) ? 60 : 0);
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
    // The drawing untracked: a block moved must not choose the tree's row again.
    const id = blockOfRow(
      untrack(() => s.drawing.nodes),
      sel.id,
    );
    // A row the diagram doesn't draw (Units, a study, a stream between two units): nothing selected on it.
    if (!id) untrack(() => s.selection.size && s.select([]));
    else if (untrack(() => !s.selection.has(id))) {
      s.select([id]);
      s.wanted = id;
    }
  });
  // It's shown once it's drawn, and once there's a view to show it in.
  $effect(() => {
    const n = st.wanted && st.size.w ? st.drawing.nodes.find((m) => m.id === st.wanted) : undefined;
    if (n) untrack(() => st.bringIn(n));
  });
  // The diagram's choice to the app, on its own change alone: reading the
  // app's selection here would put the diagram's back over the tree's.
  $effect(() => {
    const sel = st.selection;
    untrack(() => app.diagramSelected(doc.uri, sel));
  });

  type Drag =
    | {
        kind: 'move';
        anchor: string;
        ids: ReadonlySet<string>;
        from: Cell;
        dx: number;
        dy: number;
        guides: Guide[];
        /** Moved by a pixel or more: let go where it was put down, it's a click. */
        far: boolean;
        sx: number;
        sy: number;
      }
    | { kind: 'band'; a: Cell; b: Cell; add: boolean }
    | { kind: 'pan'; sx: number; sy: number; vx: number; vy: number }
    | { kind: 'wire'; from: { node: string; port: string }; a: Cell; b: Cell };

  /** A name being edited in place (F2), at its place on the element. */
  let renaming = $state<{ id: string; text: string; x: number; y: number } | null>(null);

  function startRename() {
    const [id] = st.selection;
    const n = st.drawing.nodes.find((m) => m.id === id);
    if (!n && stream) return renameStream(stream);
    if (!n || st.selection.size !== 1) return;
    const v = st.view;
    st.closeForm();
    renaming = {
      id: n.id,
      text: n.name,
      x: v.x + (n.x * cell + n.d.label.x) * v.k,
      y: v.y + (n.y * cell + n.d.label.y) * v.k,
    };
  }

  /** A stream between two units renamed at its name, or at its line's middle where it has none. */
  function renameStream(s: string) {
    const v = st.view;
    const pts = st.lines.find((l) => l.id === s)?.points ?? [];
    const mid = pts[Math.floor(pts.length / 2)] ?? { x: 0, y: 0 };
    const p = names.streams.get(s) ?? { x: px(mid.x), y: px(mid.y) };
    renaming = { id: `stream:${s}`, text: s, x: v.x + p.x * v.k, y: v.y + p.y * v.k };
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
   * is over the drawing; `stream` the one it would go on. A feed (type
   * `feed`, after step 18) goes anywhere, and `inlet` is the unit's open
   * inlet it would be joined to.
   */
  type Placing = {
    type: string;
    d: Drawn;
    at: Cell | null;
    stream: string | null;
    inlet: Inlet | null;
    held: boolean;
    sx: number;
    sy: number;
  };
  let placing = $state<Placing | null>(null);

  /** A new feed being given its state: its name, its end's cell, the inlet it joins. */
  const feeding = $derived(st.form?.kind === 'feed' && !st.form.has ? st.form : null);
  function newFeed(name: string, at: Cell, inlet: Inlet | null) {
    st.form = { kind: 'feed', name, has: false, at, inlet, focus: true };
  }

  function paletteDown(e: PointerEvent, type: string, d: Drawn) {
    if (e.button !== 0) return;
    if (type === 'feed') {
      e.preventDefault();
      const name = st.feedName();
      if (!name) return;
      box?.focus();
      st.closeForm();
      placing = {
        type,
        d: tagOf(name, 'feed'),
        at: null,
        stream: null,
        inlet: null,
        held: true,
        sx: e.clientX,
        sy: e.clientY,
      };
      box?.setPointerCapture?.(e.pointerId);
      e.stopPropagation();
      return;
    }
    box?.focus();
    st.closeForm();
    placing = { type, d, at: null, stream: null, inlet: null, held: true, sx: e.clientX, sy: e.clientY };
    box?.setPointerCapture?.(e.pointerId);
    e.preventDefault();
    e.stopPropagation();
  }

  /**
   * Where a unit chosen next in the palette goes, asked for from a right
   * click: a stream (Insert a unit…) or a place on the drawing (Add a unit…).
   */
  let wanted = $state<{ stream: string | null; at: Cell } | null>(null);
  let pal: Palette | undefined = $state();

  /**
   * A type put in from the palette by Enter, or with its place asked for: on
   * the stream leaving the selected block ([ and ] select one) as a drop
   * there would be, or below what's drawn with nothing selected.
   */
  function put(type: string, d: Drawn) {
    const w = wanted;
    wanted = null;
    if (w) st.hold();
    if (type === 'feed') {
      const name = st.feedName();
      const s = st.sheet;
      if (!name || !isLoaded(s)) return;
      const q = w ? { at: w.at, inlet: null } : feedKeyPlace(s, st.drawing, [...st.selection][0]);
      return newFeed(name, q.at, q.inlet);
    }
    const centred = (c: Cell) => ({ x: c.x - Math.floor(d.w / 2), y: c.y - Math.floor(d.h / 2) });
    const [id] = st.selection;
    if (type === 'controller') {
      const on = st.drawing.nodes.find((n) => n.id === id);
      return void control(w?.at ?? (on ? { x: on.x, y: on.y } : { x: -Infinity, y: 0 }));
    }
    if (w) return void st.insert(type, w.stream, centred(w.at));
    const q = id ? keyPlace(st.drawing, st.lines, id, d) : null;
    if (q) return void st.insert(type, q.stream, q.at);
    const ns = st.drawing.nodes;
    const under = ns.length
      ? { x: Math.min(...ns.map((n) => n.x)), y: Math.max(...ns.map((n) => n.y + n.d.h)) + 4 }
      : { x: 4, y: 4 };
    void st.insert(type, null, under);
  }

  /** Where the unit being placed would go, for the pointer at e: off the drawing over the palette. */
  function aim(e: PointerEvent, q: Placing): Placing {
    const r = el?.getBoundingClientRect();
    const list = box?.querySelector('.palette')?.getBoundingClientRect();
    const over =
      !!r &&
      e.clientX >= r.left &&
      e.clientX < r.right &&
      e.clientY >= r.top &&
      e.clientY < r.bottom &&
      !(list && e.clientX < list.right);
    if (!over) return { ...q, at: null, stream: null, inlet: null };
    const p = at(e);
    const c = { x: Math.round(p.x / cell), y: Math.round(p.y / cell) };
    if (q.type === 'feed') {
      // The tag's end where it's let go, or out from the open inlet it's on.
      const inlet = inletNear(c);
      const end = (inlet && feedEnd(st.drawing, inlet)) ?? c;
      const e0 = q.d.ports[0];
      return { ...q, at: { x: end.x - (e0?.x ?? 0), y: end.y - (e0?.y ?? 0) }, stream: null, inlet };
    }
    const corner = { x: c.x - Math.floor(q.d.w / 2), y: c.y - Math.floor(q.d.h / 2) };
    return { ...q, at: corner, stream: lineNear(st.lines, c), inlet: null };
  }

  /** A unit's open inlet within a cell of c: where a feed let go is joined. */
  function inletNear(c: Cell): Inlet | null {
    const s = st.sheet;
    if (!isLoaded(s)) return null;
    for (const o of st.drawing.open ?? []) {
      const n = st.drawing.nodes.find((x) => x.id === o.node);
      const e = n?.kind === 'unit' ? endOf(n, o.port) : null;
      if (n && e && Math.abs(e.x - c.x) <= 1 && Math.abs(e.y - c.y) <= 1) {
        const inlet = openInlet(s, n.name, o.port);
        if (inlet) return inlet;
      }
    }
    return null;
  }

  /** The unit put where it's aimed: on its stream, or a note why not. A feed asks for its state first. */
  function place(q: Placing) {
    placing = null;
    if (!q.at) return;
    if (q.type === 'feed') {
      const e0 = q.d.ports[0];
      if (e0) newFeed(e0.name, { x: q.at.x + e0.x, y: q.at.y + e0.y }, q.inlet);
      return;
    }
    if (q.type === 'controller') {
      void control({ x: q.at.x + Math.floor(q.d.w / 2), y: q.at.y + Math.floor(q.d.h / 2) });
      return;
    }
    st.hold();
    void st.insert(q.type, q.stream, q.at);
  }

  /** A controller begun: moving the opening of the valve it's let go on, or whatever's chosen in its form. */
  async function control(at: Cell) {
    const on = st.drawing.nodes.find(
      (n) => n.kind === 'unit' && at.x >= n.x && at.x <= n.x + n.d.w && at.y >= n.y && at.y <= n.y + n.d.h,
    );
    const plans = app.plansOf(doc.uri);
    await plans.read();
    app.newPlan('controller', (on && plans.input(`unit.${on.name}.opening`)) ?? undefined);
  }

  /** The open form's size as drawn, px, for its place. */
  let formW = $state(352);
  let formH = $state(260);

  /** What the open form is of, px on the view: its block, with the unit a new feed joins. */
  const formOf = $derived.by((): Rect => {
    const f = st.form;
    if (!f) return { l: 0, r: 0, t: 0, b: 0 };
    const v = st.view;
    const k = cell * v.k;
    const block = (id: string) => {
      const n = shown.nodes.find((x) => x.id === id);
      // Its name under it, its state's mark above its corner.
      return n ? { l: n.x - 1, r: n.x + n.d.w + 1, t: n.y - 1, b: n.y + n.d.h + 2 } : null;
    };
    let c: Rect;
    // A specification's or a controller's, by the block whose input it moved as
    // it opened (it stays put as another is chosen in it); for one that moved
    // none yet, at the corner.
    if (isPlan(f)) {
      const own = planAt?.opened === f.opened && block(planAt.varied);
      if (!own) return { l: 0, r: 8, t: 0, b: 0 };
      c = own;
    } else if (f.kind === 'unit' || f.has) c = block(`${f.kind}:${f.name}`) ?? { l: 0, r: 0, t: 0, b: 0 };
    else {
      c = { l: f.at.x - tagOf(f.name, 'feed').w, r: f.at.x, t: f.at.y - 1, b: f.at.y + 1 };
      const u = f.inlet && block(`unit:${f.inlet.unit}`);
      if (u) c = { l: Math.min(c.l, u.l), r: Math.max(c.r, u.r), t: Math.min(c.t, u.t), b: Math.max(c.b, u.b) };
    }
    return { l: v.x + c.l * k, r: v.x + c.r * k, t: v.y + c.t * k, b: v.y + c.b * k };
  });
  /** Dragged by its head: where it was put, until another opens. */
  let put0 = $state.raw<{ of: string; x: number; y: number } | null>(null);
  const formId = $derived(
    !st.form ? '' : isPlan(st.form) ? `${st.form.kind}:${st.form.opened}` : `${st.form.kind}:${st.form.name}`,
  );
  /** The side a form in use is on, till another opens. */
  let used = $state.raw<{ of: string; side: Side } | null>(null);
  $effect(() => {
    void formId;
    used = null;
  });
  const formAt = $derived.by(() => {
    if (put0?.of === formId) return put0;
    const feed = st.form?.kind === 'feed';
    const v = st.view;
    const k = cell * v.k;
    const others = shown.nodes.map((n) => ({
      l: v.x + n.x * k,
      r: v.x + (n.x + n.d.w) * k,
      t: v.y + n.y * k,
      b: v.y + (n.y + n.d.h) * k,
    }));
    const order = feed ? (['below', 'above', 'left', 'right'] as const) : undefined;
    return beside(formOf, { w: formW, h: formH }, st.size, others, order, used?.of === formId ? used.side : null);
  });
  /** Pressed or typed in, the open form keeps its side: a line come or gone in it never moves it across its block. */
  function keepsSide(view: HTMLElement) {
    const on = (e: Event) => {
      if (used?.of === formId || !(e.target as Element).closest('[role=dialog]')) return;
      const side = sideOf(formAt, { w: formW, h: formH }, formOf);
      if (side) used = { of: formId, side };
    };
    for (const kind of ['pointerdown', 'keydown', 'input']) view.addEventListener(kind, on, true);
  }
  function moveForm(dx: number, dy: number) {
    const at = formAt;
    // Its head stays in the view, to be dragged back by.
    const x = Math.min(Math.max(at.x + dx, 40 - formW), st.size.w - 40);
    const y = Math.min(Math.max(at.y + dy, 0), st.size.h - 28);
    put0 = { of: formId, x, y };
  }
  function closeForm() {
    st.closeForm();
    box?.focus();
  }

  /** The feed's form given its answer: closed once added or changed, else why it wasn't. */
  async function sendFeed(e: FeedEntry, names: string[], was: Table | null): Promise<string | null> {
    const q = st.form;
    if (q?.kind !== 'feed') return null;
    const why = q.has ? await st.changeFeed(q.name, was ?? {}, e, names) : await st.addFeed(e, names, q.at, q.inlet);
    if (!why) closeForm();
    return why;
  }

  /** An inlet's words, as its form says it: heater1's inlet. */
  const inletWords = (i: Inlet): string => {
    const s = portLabel(i.port.name);
    return `${i.unit}'s ${s.charAt(0).toLowerCase()}${s.slice(1)}`;
  };

  /** A new feed for a unit's inlet, from its form: its tag out from the port. */
  function feedFor(unit: string, port: SheetPort) {
    const name = st.feedName();
    const s = st.sheet;
    const inlet = isLoaded(s) ? openInlet(s, unit, port.name) : null;
    if (name && inlet) newFeed(name, feedEnd(st.drawing, inlet) ?? { x: 4, y: 4 }, inlet);
  }

  // A setting asked for from Messages: its unit's form, at that field.
  $effect(() => {
    const a = app.asked;
    if (!a || a.uri !== doc.uri || !st.drawing.nodes.some((n) => n.id === `unit:${a.unit}`)) return;
    untrack(() => {
      app.asked = null;
      st.select([`unit:${a.unit}`]);
      st.wanted = `unit:${a.unit}`;
      st.closeForm();
      void tick().then(() => st.openForm(`unit:${a.unit}`, true, a.key));
    });
  });

  // --- the streams, and the right-click menus -------------------------------

  /** The stream chosen, by the tree's row: its line drawn so, where it's between two units or a tag's. */
  const stream = $derived.by(() => {
    const s = app.selected;
    return s?.uri === doc.uri && s.id.startsWith('stream.') ? s.id.slice(7) : null;
  });
  function chooseStream(s: string) {
    st.select([]);
    app.selected = { uri: doc.uri, id: `stream.${s}` };
  }

  let menu = $state.raw<Menu | null>(null);
  /** A menu for a block, a stream or the drawing, at a point of the window; what it's of is chosen as it opens. */
  function openMenu(of: { node: string } | { stream: string } | null, x: number, y: number) {
    const s = st.sheet;
    const c = at({ clientX: x, clientY: y });
    const here = { x: Math.round(c.x / cell), y: Math.round(c.y / cell) };
    const title = { x, y };
    const text = {
      label: 'Show in the text',
      key: 'Ctrl+E',
      run: () => app.showView('text'),
    };
    if (of && 'node' in of) {
      if (!st.selection.has(of.node)) st.select([of.node]);
      const n = st.drawing.nodes.find((m) => m.id === of.node);
      if (!n) return;
      const type = isLoaded(s) ? (s.units.find((u) => u.name === n.name)?.type ?? '') : '';
      const many = st.selection.size > 1;
      const what = many ? `and ${st.selection.size - 1} more` : n.kind === 'unit' ? (typeNames[type] ?? type) : n.kind;
      const flips = {
        disabled: ![...st.selection].some((id) => id.startsWith('unit:')),
      };
      menu = {
        ...title,
        title: n.name,
        what,
        groups: [
          [
            ...(n.kind === 'product'
              ? []
              : [{ label: 'Settings…', key: 'Enter', disabled: many, run: () => void st.openForm(n.id, true) }]),
            { label: 'Rename', key: 'F2', disabled: many, run: startRename },
            ...(n.kind === 'unit' ? [] : [envelopeOf(n.name)]),
          ],
          ...(n.kind === 'unit' || many
            ? [
                [
                  { label: 'Flip left to right', key: 'Ctrl+Shift+H', ...flips, run: () => void st.flip('horizontal') },
                  { label: 'Flip top to bottom', key: 'Ctrl+Shift+V', ...flips, run: () => void st.flip('vertical') },
                ],
              ]
            : []),
          [text],
          [
            n.kind === 'product' && !many
              ? { label: 'Disconnect', run: () => void st.disconnect(n.name) }
              : { label: 'Remove', key: 'Delete', run: () => void st.remove() },
          ],
        ],
      };
    } else if (of) {
      chooseStream(of.stream);
      const from = isLoaded(s) ? (makerOf(s, of.stream)?.unit ?? 'a feed') : '';
      const to = isLoaded(s) ? (takerOf(s, of.stream)?.unit ?? 'a product') : '';
      menu = {
        ...title,
        title: of.stream,
        what: `stream, ${from} to ${to}`,
        groups: [
          [
            { label: 'Rename', key: 'F2', run: () => renameStream(of.stream) },
            {
              label: 'Insert a unit…',
              run: () => {
                wanted = { stream: of.stream, at: here };
                void pal?.find();
              },
            },
            envelopeOf(of.stream),
          ],
          [{ label: 'Disconnect', run: () => void st.disconnect(of.stream) }, text],
        ],
      };
    } else {
      const command = (label: string, id: string) => {
        const k = app.command(id);
        return {
          label,
          ...(k?.key ? { key: k.key } : {}),
          ...(k?.checked ? { checked: k.checked() } : {}),
          disabled: k?.enabled ? !k.enabled() : false,
          run: () => run(id),
        };
      };
      menu = {
        ...title,
        title: 'Diagram',
        what: '',
        groups: [
          [
            {
              label: 'Add a unit…',
              run: () => {
                wanted = { stream: null, at: here };
                void pal?.find();
              },
            },
            {
              label: 'Add a feed…',
              run: () => {
                const name = st.feedName();
                if (name) newFeed(name, here, null);
              },
            },
          ],
          [
            { label: 'Select all', key: 'Ctrl+A', run: () => st.select(st.drawing.nodes.map((n) => n.id)) },
            { ...command('Lay out', 'flowsheet.layout') },
            { ...command('Fit', 'view.fit') },
          ],
          [command('Grid', 'view.grid'), command('Snap', 'view.snap')],
        ],
      };
    }
  }
  const envelopeOf = (s: string) => ({
    label: 'Plot its phase envelope',
    run: () => app.showPlot(doc.uri, { kind: 'envelope', name: s }),
  });
  /** Closed: the keys back on the drawing, unless what was chosen took them. */
  function closeMenu() {
    menu = null;
    box?.focus();
  }

  /** What's under the pointer, from the element there. */
  function underPointer(e: MouseEvent): { node: string } | { stream: string } | null {
    const t = e.target as Element | null;
    const node = t?.closest('[data-id]')?.getAttribute('data-id');
    if (node) return { node };
    const line = t?.closest('[data-stream]')?.getAttribute('data-stream');
    return line ? { stream: line } : null;
  }
  function context(e: MouseEvent) {
    if ((e.target as Element).closest('.palette, [role="dialog"], input')) return;
    e.preventDefault();
    if (placing) {
      placing = null;
      return;
    }
    openMenu(underPointer(e), e.clientX, e.clientY);
  }
  /** The menu by the keyboard (Shift+F10, the Menu key): beside what's chosen. */
  function menuKey() {
    const r = el?.getBoundingClientRect() ?? { left: 0, top: 0 };
    const v = st.view;
    const [id] = st.selection;
    const n = st.drawing.nodes.find((m) => m.id === id);
    if (n) openMenu({ node: n.id }, r.left + v.x + px(n.x + n.d.w) * v.k, r.top + v.y + px(n.y) * v.k);
    else if (stream) {
      const p = st.lines.find((l) => l.id === stream)?.points[0] ?? { x: 0, y: 0 };
      openMenu({ stream }, r.left + v.x + px(p.x) * v.k, r.top + v.y + px(p.y) * v.k);
    } else openMenu(null, r.left + 24, r.top + 24);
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

  /** What an open specification or controller moves and reads, marked on the drawing (M15's D19). */
  const marked = $derived.by(() => {
    if (!isPlan(st.form)) return null;
    const plans = app.plansOf(doc.uri);
    const d = plans.find(st.form.kind, st.form.name)?.shown;
    if (!d) return null;
    const [moves, reads] = d.kind === 'spec' ? [d.vary, d.until.text] : [d.moves, d.reads];
    const r = plans.reading(reads);
    return specMarks(shown, plans.inputs, moves, r?.reads ? r.names : null);
  });
  // Asked here, not by its form, which has nothing to draw till the answer.
  $effect(() => {
    if (!isPlan(st.form)) return;
    const plans = app.plansOf(doc.uri);
    void plans.state;
    void plans.read();
  });
  // Taken out of the file elsewhere, undone or typed out of it: nothing to show.
  $effect(() => {
    const f = st.form;
    if (!isPlan(f)) return;
    const plans = app.plansOf(doc.uri);
    if (plans.fresh && !plans.find(f.kind, f.name)?.shown) st.closeForm();
  });
  /** What it moved as its form opened, once the file has been asked. */
  let planAt = $state.raw<{ opened: number; varied: string } | null>(null);
  $effect(() => {
    const f = st.form;
    if (!isPlan(f) || !marked || untrack(() => planAt?.opened) === f.opened) return;
    if (marked.varied || app.plansOf(doc.uri).fresh) planAt = { opened: f.opened, varied: marked.varied };
  });
  /** The controllers: put again once what's dragged is let go, as the lines are. */
  const loops = $derived(drag?.kind === 'move' && (drag.dx || drag.dy) ? [] : st.loops);
  /** The form that's open; one that's closing is still the one it was. */
  let last: OpenForm | null = null;
  const shownForm = $derived.by(() => (last = st.form ?? last));
  const loopOn = $derived(st.form?.kind === 'controller' ? st.form.name : '');
  /** A controller in the file has its own lines. */
  const joins = $derived(marked && !loops.some((l) => l.name === loopOn) ? linkLines(shown, lines, marked) : []);

  /** Each unit's state, as the tree has it. */
  const states = $derived(blockStates(flatten(app.tree(doc))));
  /** The open ports, each `node port`: drawn always, as hollow rings (the owner's notes of 2026-12-23). */
  const open = $derived(new Set((st.drawing.open ?? []).map((o) => `${o.node} ${o.port}`)));

  /** Streams named on their tags aren't named again beside their lines. */
  const tagged = $derived(
    new Set(
      shown.wires
        .filter((w) => !w.from.node.startsWith('unit:') || !w.to.node.startsWith('unit:'))
        .map((w) => w.stream),
    ),
  );

  /** Every name's place, off the lines, blocks and other names. */
  const names = $derived(namesOf(shown, lines, tagged, loops));

  /** Worked by the pointer: focused from a script, a browser would draw the keyboard's outline round it. */
  let pointed = $state(false);
  function down(e: PointerEvent, id: string | null) {
    box?.focus();
    wanted = null;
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
      drag = {
        kind: 'move',
        anchor: id,
        ids: st.selection,
        from: at(e),
        dx: 0,
        dy: 0,
        guides: [],
        far: false,
        sx: e.clientX,
        sy: e.clientY,
      };
    } else {
      const p = at(e);
      if (!e.shiftKey) st.select([]);
      // As a unit's form goes once its unit isn't chosen; what's typed in it is kept.
      if (isPlan(st.form)) st.closeForm();
      drag = { kind: 'band', a: p, b: p, add: e.shiftKey };
    }
    (e.currentTarget as Element).setPointerCapture?.(e.pointerId);
    e.preventDefault();
    e.stopPropagation();
  }

  function moved(e: PointerEvent) {
    if (placing) {
      const q = aim(e, placing);
      const key = (i: Inlet | null) => (i ? `${i.unit} ${i.port.name}` : '');
      if (
        q.at?.x !== placing.at?.x ||
        q.at?.y !== placing.at?.y ||
        q.stream !== placing.stream ||
        key(q.inlet) !== key(placing.inlet)
      )
        placing = q;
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
      const far = d.far || Math.abs(e.clientX - d.sx) + Math.abs(e.clientY - d.sy) > 3;
      if (!far) return;
      if (!d.far || dx !== d.dx || dy !== d.dy || guides.length !== d.guides.length)
        drag = { ...d, dx, dy, guides, far };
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
      // Let go on nothing from an open port: an outlet becomes a product,
      // an inlet takes a new feed, given its state there.
      else if (!to && (d.a.x !== d.b.x || d.a.y !== d.b.y) && open.has(`${d.from.node} ${d.from.port}`)) {
        const s = st.sheet;
        const inlet = isLoaded(s) ? openInlet(s, d.from.node.replace(/^unit:/, ''), d.from.port) : null;
        const name = inlet ? st.feedName() : null;
        const p = at(e);
        if (inlet && name) newFeed(name, { x: Math.round(p.x / cell), y: Math.round(p.y / cell) }, inlet);
        else void st.product(d.from);
      }
      return;
    }
    if (d?.kind === 'move' && (d.dx || d.dy)) void st.move(nudged(st.drawing, d.ids, d.dx, d.dy));
    else if (d?.kind === 'move' && !d.far) {
      // A click: that block alone, and its form (at every one, set up or not).
      if (st.selection.size > 1) st.select([d.anchor]);
      st.openForm(d.anchor, false);
    } else if (d?.kind === 'band') {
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
    if (e.key === 'Escape' && (placing || st.form || wanted)) {
      e.stopPropagation();
      if (placing || wanted) placing = wanted = null;
      else st.closeForm();
      return;
    }
    if (e.key === 'ContextMenu' || (e.key === 'F10' && e.shiftKey)) {
      e.preventDefault();
      e.stopPropagation();
      menuKey();
      return;
    }
    if (e.key === 'Enter' && st.selection.size === 1 && e.target === box) {
      const [id] = st.selection;
      if (id && st.openForm(id, true)) {
        e.preventDefault();
        e.stopPropagation();
      }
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
    } else if (e.key === 'F2' && (st.selection.size === 1 || stream)) {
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
  <button
    class="text"
    title="Lay the flowsheet out again{keyOf('flowsheet.layout')}: one edit, undone by Ctrl+Z"
    onclick={() => run('flowsheet.layout')}
  >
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

{#snippet mark(n: Node)}
  {@const s = states.get(n.id)}
  {#if s && s.state !== 'complete'}
    <g class="mark {s.state}" transform="translate({px(n.x + n.d.w) + 2},{px(n.y) - 8})">
      <title>{s.why ? `${words[s.state]}: ${s.why}` : words[s.state]}</title>
      {#if s.state === 'solved'}<circle cx="3" cy="3" r="3" />
      {:else if s.state === 'unsolved' || s.state === 'incomplete'}<circle cx="3" cy="3" r="2.5" class="ring" />
      {:else if s.state === 'warning'}<path d="M3,0 L6,6 H0 Z" />
      {:else}<rect width="6" height="6" />{/if}
    </g>
  {/if}
{/snippet}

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
  onpointerdowncapture={() => (pointed = true)}
  onkeydowncapture={() => (pointed = false)}
  onblur={() => (pointed = false)}
  class:pointed
  onpointerdown={(e) => down(e, null)}
  onpointermove={moved}
  onpointerup={up}
  onpointercancel={() => (drag = null)}
  onwheel={wheel}
  onkeydown={key}
  oncontextmenu={context}
  class:placing={!!placing}
  bind:this={box}
>
  <Palette
    bind:this={pal}
    {app}
    armed={placing?.type ?? ''}
    where={wanted ? (wanted.stream ? `Into ${wanted.stream}: choose a unit` : 'Choose what goes there') : ''}
    ondown={paletteDown}
    onput={put}
    ondone={() => {
      wanted = null;
      box?.focus();
    }}
  />
  <!-- The drawing's own box: the SVG placed in it absolutely, at its size.
       As a flex item sized by percentages it was sized again at every
       layout, and an SVG root sized again lays out all its text: a pan of
       105 units ran at 31 frames a second (step 17). -->
  <div class="view" use:keepsSide>
    {#if renaming}
      <input
        autocomplete="off"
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
    {#if st.form && isLoaded(st.sheet)}
      {@const f = shownForm ?? st.form}
      <!-- A specification's or a controller's keeps its form as it's renamed there. -->
      {#key isPlan(f) ? app.plansOf(doc.uri).of(f.kind, f.name) : `${f.kind}:${f.name}`}
        {#if f.kind === 'feed'}
          <FeedForm
            {app}
            uri={doc.uri}
            sheet={st.sheet}
            name={f.name}
            has={f.has}
            focus={f.focus}
            x={formAt.x}
            y={formAt.y}
            room={Math.max(st.size.h - 16, 120)}
            bind:w={formW}
            bind:h={formH}
            joins={f.inlet ? inletWords(f.inlet) : null}
            onmove={moveForm}
            onsubmit={sendFeed}
            oncancel={closeForm}
          />
        {:else if isPlan(f)}
          {@const PlanForm = f.kind === 'spec' ? SpecForm : ControllerForm}
          <PlanForm
            {app}
            {doc}
            name={f.name}
            focus={f.focus}
            x={formAt.x}
            y={formAt.y}
            room={Math.max(st.size.h - 16, 120)}
            bind:w={formW}
            bind:h={formH}
            onmove={moveForm}
            onclose={closeForm}
          />
        {:else}
          <UnitForm
            {app}
            {doc}
            name={f.name}
            focus={f.focus}
            key={f.key}
            x={formAt.x}
            y={formAt.y}
            room={Math.max(st.size.h - 16, 120)}
            bind:w={formW}
            bind:h={formH}
            onmove={moveForm}
            onfeed={(port) => feedFor(f.name, port)}
            onclose={closeForm}
          />
        {/if}
      {/key}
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
      <!-- The pan's translate apart from the zoom's scale: Blink lays every SVG
         text out again when a transform's scale changes, so one transform
         of both made each frame of a pan lay out every name (31 frames a
         second at 105 units, 55 apart: step 17). -->
      <g transform="translate({v.x},{v.y})">
        <g transform="scale({v.k})">
          {#if st.grid}<rect x={seen.x} y={seen.y} width={seen.w} height={seen.h} fill="url(#{uid}-major)" />{/if}
          {#each lines as l (l.id)}
            <path class="stream" class:blocked={l.blocked} d={pathOfLine(l.points)} marker-end="url(#{uid}-arrow)" />
            {#if stream === l.id}<path class="chosen" d={pathOfLine(l.points)} />{/if}
            <!-- svelte-ignore a11y_no_static_element_interactions -->
            <path
              class="reach"
              data-stream={l.id}
              d={pathOfLine(l.points)}
              onpointerdown={(e) => {
                // A press on a line chooses its stream; Space and the middle button pan, and a unit in hand is put on it.
                if (e.button !== 0 || space || placing || e.shiftKey) return;
                box?.focus();
                chooseStream(l.id);
                e.preventDefault();
                e.stopPropagation();
              }}
            >
              <title>{l.id}</title>
            </path>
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
              data-id={n.id}
              onpointerdown={(e) => down(e, n.id)}
            >
              <rect class="hit" x={px(n.x)} y={px(n.y)} width={px(n.d.w)} height={px(n.d.h)} />
              <Symbol d={n.d} x={px(n.x)} y={px(n.y)} />
              {#each n.d.ports as q (q.name)}
                {@const gap = open.has(`${n.id} ${q.name}`)}
                <circle
                  class="port"
                  role="button"
                  tabindex="-1"
                  aria-label={gap ? `${n.name}'s ${q.name}, open` : `${n.name}'s ${q.name}`}
                  class:in={q.dir === 'in'}
                  class:open={gap}
                  data-node={n.id}
                  data-port={q.name}
                  cx={px(n.x + q.x)}
                  cy={px(n.y + q.y)}
                  r="3"
                  onpointerdown={(e) => portDown(e, n.id, q.name)}
                >
                  <title>
                    {gap
                      ? `${q.name}: open. Drag it to ${n.kind === 'feed' ? "a unit's inlet" : q.dir === 'in' ? 'an outlet' : 'an inlet, or to nothing for a product'}`
                      : q.name}
                  </title>
                </circle>
              {/each}
              {#if n.kind === 'unit'}
                {@const p = names.units.get(n.id)}
                {#if p}<text class="uname" x={p.x} y={p.y} text-anchor={p.anchor}>{n.name}</text>{/if}
              {:else}
                <text class="tag" x={px(n.x) + n.d.label.x} y={px(n.y) + n.d.label.y}>{n.name}</text>
              {/if}
              {@render mark(n)}
              {#if st.selection.has(n.id) || (marked && (marked.varied === n.id || marked.read.includes(n.id)))}
                <rect class="selected" x={px(n.x) - 6} y={px(n.y) - 6} width={px(n.d.w) + 12} height={px(n.d.h) + 12} />
              {/if}
            </g>
          {/each}
          {#each loops as l (l.name)}
            <g class="loop" class:on={l.name === loopOn}>
              {#each l.signals as s (s.id)}<path class="signal" d={pathOfLine(s.points)} />{/each}
              <g
                role="button"
                tabindex="-1"
                aria-label="controller {l.name}"
                data-controller={l.name}
                onpointerdown={(e) => {
                  if (e.button !== 0 || space || placing) return;
                  box?.focus();
                  app.openPlan(doc.uri, 'controller', l.name, false);
                  e.preventDefault();
                  e.stopPropagation();
                }}
              >
                <circle class="outline" cx={px(l.x)} cy={px(l.y)} r={loopRadius} />
                <text class="instrument" x={px(l.x)} y={px(l.y) + 4}>{l.letters}</text>
              </g>
              {#if names.loops.get(l.name)}
                {@const p = names.loops.get(l.name)}
                <text class="uname" x={p?.x} y={p?.y} text-anchor={p?.anchor}>{l.name}</text>
              {/if}
            </g>
          {/each}
          {#if marked}
            {#each marked.lines as id (id)}
              {@const l = lines.find((m) => m.id === id)}
              {#if l}<path class="read" d={pathOfLine(l.points)} />{/if}
            {/each}
            {#each joins as pts, i (i)}<path class="link" d={pathOfLine(pts)} />{/each}
          {/if}
          {#if feeding}
            {@const d = tagOf(feeding.name, 'feed')}
            {@const e0 = d.ports[0]}
            <g class="ghost">
              <Symbol {d} x={px(feeding.at.x - (e0?.x ?? 0))} y={px(feeding.at.y - (e0?.y ?? 0))} />
            </g>
            {#if feeding.inlet}
              {@const u = st.drawing.nodes.find((n) => n.id === `unit:${feeding?.inlet?.unit}`)}
              {@const e = u && endOf(u, feeding.inlet.port.name)}
              {#if e}<circle class="aim" cx={px(e.x)} cy={px(e.y)} r="6" />{/if}
            {/if}
          {/if}
          {#if placing?.at}
            <!-- The unit being placed: its symbol where it would go, and the stream it would take. -->
            {@const target = placing.stream ? lines.find((l) => l.id === placing?.stream) : undefined}
            {#if target}<path class="target" d={pathOfLine(target.points)} />{/if}
            <g class="ghost">
              <Symbol d={placing.d} x={px(placing.at.x)} y={px(placing.at.y)} />
            </g>
            {#if placing.inlet}
              {@const u = st.drawing.nodes.find((n) => n.id === `unit:${placing?.inlet?.unit}`)}
              {@const e = u && endOf(u, placing.inlet.port.name)}
              {#if e}<circle class="aim" cx={px(e.x)} cy={px(e.y)} r="6" />{/if}
            {/if}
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
      </g>
      {#if st.sheet && !st.sheet.units}
        <text class="empty" x="24" y="32">{sentence(st.sheet.why ?? 'nothing to draw yet')}</text>
      {:else if isLoaded(st.sheet) && !st.sheet.units.length && !st.sheet.feeds.length}
        <text class="empty" x="24" y="32">Nothing here yet: drag a unit or a feed from the list onto the drawing.</text>
      {/if}
    </svg>
  </div>
  {#if menu}<ContextMenu {menu} onclose={closeMenu} />{/if}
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
  /* The keyboard's outline, as everywhere (ui-design.md's Focus); drawn
     again over the drawing, whose box is placed above the canvas's own
     (.view), so it shows all round. */
  .canvas:not(.pointed):focus-visible,
  .canvas:not(.pointed):focus-visible::after {
    outline: var(--rule-2) solid var(--accent);
    outline-offset: calc(-1 * var(--rule-2));
  }
  .canvas:not(.pointed):focus-visible::after {
    content: '';
    position: absolute;
    inset: 0;
    pointer-events: none;
  }
  .view {
    flex: 1;
    min-width: 0;
    min-height: 0;
    position: relative;
  }
  .diagram {
    position: absolute;
    inset: 0;
    width: 100%;
    height: 100%;
    display: block;
    background: var(--bg);
    font-family: var(--font-ui);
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
  .canvas.wiring .port,
  .port.open {
    opacity: 1;
  }
  /* An open port: still to do, not wrong, so a ring in the ink of the drawing, shown always. */
  .port.open {
    stroke: var(--ink);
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
    /* A line being drawn ends under the pointer, over the port it's for. */
    pointer-events: none;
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
  /* The open inlet a feed let go here is joined to. */
  .aim {
    fill: none;
    stroke: var(--accent);
    stroke-width: 2;
    vector-effect: non-scaling-stroke;
    pointer-events: none;
  }
  .canvas.placing {
    cursor: copy;
  }
  /* What an open specification reads, where that's a stream, and what joins it to what it varies (D19). */
  .read,
  .link {
    fill: none;
    stroke: var(--accent);
    stroke-width: 1;
    stroke-dasharray: 3 2;
    vector-effect: non-scaling-stroke;
    pointer-events: none;
  }
  .read {
    stroke-width: 2;
  }
  /* A controller: a circle with its letters, its signals dashed; the one whose form is open in the accent. */
  .signal {
    fill: none;
    stroke: var(--ink);
    stroke-width: var(--line);
    stroke-dasharray: 4 3;
  }
  .loop [role='button'] {
    cursor: pointer;
  }
  .loop.on .signal,
  .loop.on .outline {
    stroke: var(--accent);
  }
  .instrument {
    font: 600 var(--text-xs) var(--font-ui);
    fill: var(--ink);
    text-anchor: middle;
  }
  /* The stream chosen: its line in the accent, as a block's box is. */
  .chosen {
    fill: none;
    stroke: var(--accent);
    stroke-width: 2;
    vector-effect: non-scaling-stroke;
    pointer-events: none;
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
