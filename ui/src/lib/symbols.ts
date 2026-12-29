// The unit types' symbols (M14 step 11, D9; docs/ui-design.md's The diagram):
// ISO 10628's style, line art in one stroke, drawn as one set on the
// diagram's 8 px grid. A symbol's size and its ports are whole cells, so a
// stream is routed cell by cell (step 13); its shapes are px from its top
// left. Plain data: Vitest holds every symbol, the diagram draws it.

/** The grid's cell, px: the minor grid (ui-design.md). */
export const cell = 8;

export type Side = 'left' | 'right' | 'top' | 'bottom';

/** A port on a symbol: a cell on its outline, from its top left, and the side a stream leaves or meets it by. */
export interface PortPlace {
  name: string;
  dir: 'in' | 'out';
  x: number;
  y: number;
  side: Side;
}

/**
 * A symbol's shapes, px from its top left. A closed path, circle or rect is
 * filled with the diagram's ground, so a line behind it is hidden; an open
 * path isn't. A letter is the reactors' mark (X, K, G), never mirrored.
 */
export type Shape =
  | { kind: 'path'; d: string; closed: boolean; dashed?: boolean }
  | { kind: 'circle'; cx: number; cy: number; r: number }
  | { kind: 'rect'; x: number; y: number; w: number; h: number; r: number }
  | { kind: 'letter'; x: number; y: number; text: string };

export interface Drawn {
  type: string;
  /** Size, cells. */
  w: number;
  h: number;
  shapes: Shape[];
  ports: PortPlace[];
  /** Where its name goes, px from its top left: the baseline's start, middle or end. */
  label: { x: number; y: number; anchor: 'start' | 'middle' | 'end' };
  /** How it's mirrored: its shapes are drawn so, its ports and label already are. */
  flip: Flip;
}

/**
 * How a symbol is mirrored (D6 as amended in step 12): left to right, its
 * inlets then on the right; top to bottom; or both, turned half round. Its
 * name and letter never are.
 */
export type Flip = 'none' | 'horizontal' | 'vertical' | 'both';
export const across = (f: Flip): boolean => f === 'horizontal' || f === 'both';
export const down = (f: Flip): boolean => f === 'vertical' || f === 'both';

/** A flip turned over on one axis more: Flip horizontally twice is none. */
export function flipped(f: Flip, axis: 'horizontal' | 'vertical'): Flip {
  const h = across(f) !== (axis === 'horizontal');
  const v = down(f) !== (axis === 'vertical');
  return h && v ? 'both' : h ? 'horizontal' : v ? 'vertical' : 'none';
}

/** A letter's baseline sits 5 px below its centre: mirrored top to bottom, its centre is. */
const letterBelow = 5;

/** The transform that mirrors a symbol's shapes in its w × h px box, or none. */
export function mirrorOf(f: Flip, W: number, H: number): string | undefined {
  if (f === 'none') return undefined;
  const sx = across(f) ? -1 : 1;
  const sy = down(f) ? -1 : 1;
  return `translate(${across(f) ? W : 0},${down(f) ? H : 0}) scale(${sx},${sy})`;
}

/** Where a letter of a mirrored symbol goes: its centre mirrored, never its glyph. */
export function letterAt(f: Flip, W: number, H: number, x: number, y: number): { x: number; y: number } {
  return { x: across(f) ? W - x : x, y: down(f) ? H - (y - letterBelow) + letterBelow : y };
}

/** A type's name in words, the palette's and the inspector's. */
export const typeNames: Record<string, string> = {
  mixer: 'Mixer',
  splitter: 'Splitter',
  heater: 'Heater or cooler',
  heat_exchanger: 'Heat exchanger',
  valve: 'Valve',
  pump: 'Pump',
  compressor: 'Compressor',
  expander: 'Expander',
  flash_drum: 'Flash drum',
  tank: 'Tank',
  decanter: 'Decanter',
  component_separator: 'Component separator',
  conversion_reactor: 'Conversion reactor',
  equilibrium_reactor: 'Equilibrium reactor',
  gibbs_reactor: 'Gibbs reactor',
  cstr: 'CSTR',
  pfr: 'PFR',
  column: 'Column',
  shortcut_column: 'Shortcut column',
  python: 'Python unit',
};

/** A type as the palette says it, where one name isn't what everyone looks for. */
export const paletteName = (type: string): string =>
  ({ feed: 'Feed', controller: 'Controller', expander: 'Expander, turbine' })[type] ?? typeNames[type] ?? type;

/** What else each type is looked for by, in Find a unit. */
const alsoCalled: Record<string, string> = {
  feed: 'source inlet stream',
  mixer: 'mix tee join combine',
  splitter: 'split tee purge recycle divide',
  heater: 'heat cool boiler condenser furnace',
  heat_exchanger: 'heat exchange shell tube recuperator',
  valve: 'throttle letdown let down pressure',
  pump: 'pressure liquid',
  compressor: 'compress blower fan pressure gas',
  expander: 'expand turboexpander power pressure gas',
  flash_drum: 'separator vessel knockout knock-out vapour liquid',
  tank: 'vessel storage surge open level liquid holdup mix',
  decanter: 'three phase liquid liquid settler separator',
  component_separator: 'splitter membrane separation',
  conversion_reactor: 'reaction',
  equilibrium_reactor: 'reaction',
  gibbs_reactor: 'reaction reformer minimisation',
  cstr: 'stirred tank reactor reaction kinetic',
  pfr: 'plug flow tubular packed bed reactor reaction kinetic catalyst',
  column: 'distillation tower absorber stripper rectifier',
  shortcut_column: 'distillation fenske underwood gilliland',
  python: 'custom script own class membrane',
  controller: 'pid pi loop instrument level pressure temperature flow dynamic',
};

/** The palette's rows for what's typed in Find a unit: each word in a name, its group's, or what it's also called. */
export function found(query: string): { group: string; types: string[] }[] {
  const words = query.toLowerCase().split(' ');
  return [{ group: 'Streams', types: ['feed'] }, ...palette, { group: 'Control', types: ['controller'] }]
    .map((g) => ({
      group: g.group,
      types: g.types.filter((t) => {
        const s = [paletteName(t), typeNames[t], g.group, alsoCalled[t]].join(' ').toLowerCase();
        return words.every((w) => s.includes(w));
      }),
    }))
    .filter((g) => g.types.length > 0);
}

/** The palette's groups (ui-design.md's Layout), every type once. */
export const palette: { group: string; types: string[] }[] = [
  { group: 'Mixing and splitting', types: ['mixer', 'splitter'] },
  { group: 'Heat transfer', types: ['heater', 'heat_exchanger'] },
  { group: 'Pressure change', types: ['valve', 'pump', 'compressor', 'expander'] },
  { group: 'Separation and storage', types: ['flash_drum', 'decanter', 'component_separator', 'tank'] },
  { group: 'Reactors', types: ['conversion_reactor', 'equilibrium_reactor', 'gibbs_reactor', 'cstr', 'pfr'] },
  { group: 'Columns', types: ['column', 'shortcut_column'] },
  { group: 'Your own', types: ['python'] },
];

/**
 * n whole cells spread evenly strictly between a and b. They're apart by at
 * least a cell when b − a ≥ n + 1, which each symbol's size keeps.
 */
export function spread(n: number, a: number, b: number): number[] {
  return Array.from({ length: n }, (_, i) => Math.round(a + ((i + 1) * (b - a)) / (n + 1)));
}

/** The least even whole number at least v. */
const even = (v: number) => 2 * Math.ceil(v / 2);

const path = (d: string, closed = true): Shape => ({ kind: 'path', d, closed });
const capsule = (w: number, h: number): Shape => ({ kind: 'rect', x: 0, y: 0, w, h, r: Math.min(w, h) / 2 });

/** Ports along one side, each at its cell. */
function along(names: string[], dir: 'in' | 'out', side: Side, at: number[], fixed: number): PortPlace[] {
  return names.map((name, i) => {
    const v = at[i] ?? 0;
    return side === 'left' || side === 'right'
      ? { name, dir, x: fixed, y: v, side }
      : { name, dir, x: v, y: fixed, side };
  });
}

const below = (w: number, h: number) => ({ x: (w * cell) / 2, y: h * cell + 14, anchor: 'middle' as const });
const beside = (w: number, h: number) => ({ x: w * cell + 6, y: (h * cell) / 2 + 4, anchor: 'start' as const });

/** Inlets on the left and outlets on the right, each side's ports spread: the plain case. */
function sides(ins: string[], outs: string[], w: number, h: number, a = 0, b = h): PortPlace[] {
  return [
    ...along(ins, 'in', 'left', spread(ins.length, a, b), 0),
    ...along(outs, 'out', 'right', spread(outs.length, a, b), w),
  ];
}

type Maker = (ins: string[], outs: string[]) => Omit<Drawn, 'type' | 'flip'>;

/** A vessel's reactor: a capsule with its mark, in on the left and out on the right. */
const reactor =
  (letter: string | null): Maker =>
  (ins, outs) => {
    const w = 5;
    const h = Math.max(8, ins.length + 5, outs.length + 5);
    const H = h * cell;
    const shapes: Shape[] = [capsule(40, H)];
    if (letter) shapes.push({ kind: 'letter', x: 20, y: H / 2 + 5, text: letter });
    else
      shapes.push(path(`M20,6 V${H - 18} M11,${H - 18} H29 M11,${H - 21} V${H - 15} M29,${H - 21} V${H - 15}`, false));
    // The capsule's sides run straight from 2.5 cells to h − 2.5.
    return { w, h, shapes, ports: sides(ins, outs, w, h, 2, h - 2), label: beside(w, h) };
  };

/** A column: a capsule with its trays, the top's products at its top, the bottoms at its foot. */
function column(ins: string[], outs: string[], trays: boolean): Omit<Drawn, 'type' | 'flip'> {
  const w = 4;
  const top = outs.filter((o) => o === 'vapour');
  const right = outs.filter((o) => o !== 'vapour' && o !== 'distillate' && o !== 'bottoms');
  const h = even(Math.max(trays ? 20 : 14, ins.length + 5, right.length + 9));
  const H = h * cell;
  const shapes: Shape[] = [capsule(32, H)];
  for (let y = 24, left = true; y <= H - 24; y += 16, left = !left) {
    const d = left ? `M0,${y} H24` : `M8,${y} H32`;
    shapes.push(trays ? path(d, false) : { kind: 'path', d, closed: false, dashed: true });
  }
  const ports: PortPlace[] = [
    ...along(ins, 'in', 'left', spread(ins.length, 2, h - 2), 0),
    ...along(top, 'out', 'top', [2], 0),
    ...along(
      outs.filter((o) => o === 'distillate'),
      'out',
      'right',
      [2],
      w,
    ),
    ...along(right, 'out', 'right', spread(right.length, 4, h - 4), w),
    ...(trays
      ? along(
          outs.filter((o) => o === 'bottoms'),
          'out',
          'bottom',
          [2],
          h,
        )
      : along(
          outs.filter((o) => o === 'bottoms'),
          'out',
          'right',
          [h - 2],
          w,
        )),
  ];
  return { w, h, shapes, ports, label: beside(w, h) };
}

const makers: Record<string, Maker> = {
  mixer: (ins, outs) => {
    const w = 4;
    const h = even(Math.max(4, ins.length + 1));
    const W = w * cell;
    const H = h * cell;
    return {
      w,
      h,
      shapes: [path(`M0,0 L${W},${H / 2} L0,${H} Z`)],
      ports: [...along(ins, 'in', 'left', spread(ins.length, 0, h), 0), ...along(outs, 'out', 'right', [h / 2], w)],
      label: below(w, h),
    };
  },
  splitter: (ins, outs) => {
    const w = 4;
    const h = even(Math.max(4, outs.length + 1));
    const W = w * cell;
    const H = h * cell;
    return {
      w,
      h,
      shapes: [path(`M${W},0 L0,${H / 2} L${W},${H} Z`)],
      ports: [...along(ins, 'in', 'left', [h / 2], 0), ...along(outs, 'out', 'right', spread(outs.length, 0, h), w)],
      label: below(w, h),
    };
  },
  heater: (ins, outs) => ({
    w: 4,
    h: 4,
    shapes: [{ kind: 'circle', cx: 16, cy: 16, r: 16 }, path('M4,28 L28,4 M28,4 l-7,1 M28,4 l-1,7', false)],
    ports: sides(ins, outs, 4, 4),
    label: below(4, 4),
  }),
  heat_exchanger: (ins, outs) => {
    const at: Record<string, [number, number, Side]> = {
      hot_in: [0, 2, 'left'],
      hot_out: [4, 2, 'right'],
      cold_in: [2, 4, 'bottom'],
      cold_out: [2, 0, 'top'],
    };
    const ports = [
      ...ins.map((n) => ({ n, dir: 'in' as const })),
      ...outs.map((n) => ({ n, dir: 'out' as const })),
    ].map(({ n, dir }) => {
      const [x, y, side] = at[n] ?? [dir === 'in' ? 0 : 4, 2, dir === 'in' ? 'left' : 'right'];
      return { name: n, dir, x, y, side };
    });
    return {
      w: 4,
      h: 4,
      shapes: [{ kind: 'circle', cx: 16, cy: 16, r: 16 }, path('M16,32 V27 L8,21 L24,11 L16,5 V0', false)],
      ports,
      label: beside(4, 4),
    };
  },
  valve: (ins, outs) => ({
    w: 4,
    h: 2,
    shapes: [path('M0,0 V16 L32,0 V16 Z')],
    ports: sides(ins, outs, 4, 2),
    label: below(4, 2),
  }),
  pump: (ins, outs) => ({
    w: 4,
    h: 4,
    shapes: [{ kind: 'circle', cx: 16, cy: 16, r: 16 }, path('M27,16 L8,6 V26 Z', false)],
    ports: sides(ins, outs, 4, 4),
    label: below(4, 4),
  }),
  compressor: (ins, outs) => ({
    w: 4,
    h: 4,
    shapes: [path('M0,0 L32,8 V24 L0,32 Z')],
    ports: sides(ins, outs, 4, 4),
    label: below(4, 4),
  }),
  expander: (ins, outs) => ({
    w: 4,
    h: 4,
    shapes: [path('M0,8 L32,0 V32 L0,24 Z')],
    ports: sides(ins, outs, 4, 4),
    label: below(4, 4),
  }),
  flash_drum: (ins, outs) => {
    const w = 4;
    const h = even(Math.max(10, ins.length + 3));
    const at: Record<string, [number, number, Side]> = { vapour: [2, 0, 'top'], liquid: [2, h, 'bottom'] };
    return {
      w,
      h,
      shapes: [capsule(32, h * cell)],
      ports: [
        ...along(ins, 'in', 'left', spread(ins.length, 1, h - 1), 0),
        ...outs.map((name, i) => {
          const [x, y, side] = at[name] ?? [w, spread(outs.length, 2, h - 2)[i] ?? 0, 'right'];
          return { name, dir: 'out' as const, x, y, side };
        }),
      ],
      label: beside(w, h),
    };
  },
  tank: (ins, outs) => {
    // Open above its liquid, whose surface is drawn; it leaves by the foot.
    const w = 6;
    const h = even(Math.max(6, ins.length + 3));
    const H = h * cell;
    return {
      w,
      h,
      shapes: [path(`M0,0 V${H} H48 V0 M0,16 H48`, false)],
      ports: [...along(ins, 'in', 'left', spread(ins.length, 0, h), 0), ...along(outs, 'out', 'right', [h - 1], w)],
      label: below(w, h),
    };
  },
  decanter: (ins, outs) => {
    // A horizontal vessel, its liquids' interface dashed, its heavy liquid
    // from a boot. One inlet at its left end, more along its top's left half.
    const w = Math.max(10, ins.length + 6);
    const W = w * cell;
    const at: Record<string, [number, number, Side]> = {
      vapour: [w - 2, 0, 'top'],
      light: [w, 2, 'right'],
      heavy: [w - 3, 6, 'bottom'],
    };
    const bx = (w - 3) * cell;
    return {
      w,
      h: 6,
      shapes: [
        path(`M${bx - 8},24 V40 A8,8 0 0 0 ${bx + 8},40 V24 Z`),
        { kind: 'rect', x: 0, y: 0, w: W, h: 32, r: 16 },
        { kind: 'path', d: `M12,20 H${W - 12}`, closed: false, dashed: true },
      ],
      ports: [
        ...(ins.length === 1
          ? along(ins, 'in', 'left', [2], 0)
          : along(ins, 'in', 'top', spread(ins.length, 1, ins.length + 2), 0)),
        ...outs.map((name, i) => {
          const [x, y, side] = at[name] ?? [w, spread(outs.length, 0, 4)[i] ?? 0, 'right'];
          return { name, dir: 'out' as const, x, y, side };
        }),
      ],
      label: below(w, 6),
    };
  },
  component_separator: (ins, outs) => {
    const w = 4;
    const h = even(Math.max(6, ins.length + 1, outs.length + 1));
    return {
      w,
      h,
      shapes: [{ kind: 'rect', x: 0, y: 0, w: 32, h: h * cell, r: 0 }, path(`M0,${h * cell} L32,0`, false)],
      ports: sides(ins, outs, w, h),
      label: below(w, h),
    };
  },
  conversion_reactor: reactor('X'),
  equilibrium_reactor: reactor('K'),
  gibbs_reactor: reactor('G'),
  cstr: reactor(null),
  pfr: (ins, outs) => ({
    w: 10,
    h: 4,
    shapes: [{ kind: 'rect', x: 0, y: 4, w: 80, h: 24, r: 4 }, path('M0,4 L80,28 M0,28 L80,4', false)],
    ports: sides(ins, outs, 10, 4, 1, 3),
    label: below(10, 4),
  }),
  column: (ins, outs) => column(ins, outs, true),
  shortcut_column: (ins, outs) => column(ins, outs, false),
  python: (ins, outs) => {
    const w = 6;
    const h = even(Math.max(4, ins.length + 1, outs.length + 1));
    const m = (h * cell) / 2;
    return {
      w,
      h,
      shapes: [
        { kind: 'rect', x: 0, y: 0, w: 48, h: h * cell, r: 2 },
        path(`M19,${m - 6} L13,${m} L19,${m + 6} M29,${m - 6} L35,${m} L29,${m + 6} M26,${m - 8} L22,${m + 8}`, false),
      ],
      ports: sides(ins, outs, w, h),
      label: below(w, h),
    };
  },
};

/** A type reflux doesn't know (a maker of one's own): a box, inlets left, outlets right. */
const plain: Maker = (ins, outs) => {
  const w = 6;
  const h = even(Math.max(4, ins.length + 1, outs.length + 1));
  return {
    w,
    h,
    shapes: [{ kind: 'rect', x: 0, y: 0, w: 48, h: h * cell, r: 0 }],
    ports: sides(ins, outs, w, h),
    label: below(w, h),
  };
};

/** A side mirrored left to right: a top or foot stays where it is. */
const mirror: Partial<Record<Side, Side>> = { left: 'right', right: 'left' };
const flop: Record<Side, Side> = { left: 'left', right: 'right', top: 'bottom', bottom: 'top' };

/**
 * A unit's symbol with these ports, in their order (the service's names:
 * in1, vapour, distillate…), mirrored when flipped: inlets then on the
 * right, the label beside it on the left.
 */
export function symbolOf(type: string, ins: string[], outs: string[], flip: Flip = 'none'): Drawn {
  const d = (makers[type] ?? plain)(ins, outs);
  const W = d.w * cell;
  const h = across(flip);
  const v = down(flip);
  return {
    ...d,
    type,
    flip,
    ports: d.ports.map((p) => ({
      ...p,
      x: h ? d.w - p.x : p.x,
      y: v ? d.h - p.y : p.y,
      side: (h ? mirror[p.side] : undefined) ?? (v ? flop[p.side] : p.side),
    })),
    // Its name keeps its place below or beside: mirrored left to right only.
    label: !h
      ? d.label
      : d.label.anchor === 'start'
        ? { x: W - d.label.x, y: d.label.y, anchor: 'end' }
        : { ...d.label, x: W - d.label.x },
  };
}

/** The ports a type has when it's made with the fewest: the palette's and the sheet's. */
export const typicalPorts: Record<string, [string[], string[]]> = {
  mixer: [['in1', 'in2'], ['out']],
  splitter: [['in'], ['out1', 'out2']],
  heater: [['in'], ['out']],
  heat_exchanger: [
    ['hot_in', 'cold_in'],
    ['hot_out', 'cold_out'],
  ],
  valve: [['in'], ['out']],
  pump: [['in'], ['out']],
  compressor: [['in'], ['out']],
  expander: [['in'], ['out']],
  flash_drum: [['in1'], ['vapour', 'liquid']],
  tank: [['in1'], ['out']],
  decanter: [['in1'], ['vapour', 'light', 'heavy']],
  component_separator: [['in'], ['out1', 'out2']],
  conversion_reactor: [['in'], ['out']],
  equilibrium_reactor: [['in'], ['out']],
  gibbs_reactor: [['in'], ['out']],
  cstr: [['in'], ['out']],
  pfr: [['in'], ['out']],
  column: [['feed'], ['distillate', 'bottoms']],
  shortcut_column: [['feed'], ['distillate', 'bottoms']],
  python: [['in'], ['out']],
};

/** A feed's or product's tag: a pentagon with the stream's name, its point the way the stream goes. */
export function tagOf(name: string, dir: 'feed' | 'product'): Drawn {
  // Plex Sans at 11 px averages under 6 px a character; the tag is clipped
  // past 16 cells, its name whole on hover.
  const w = Math.min(16, Math.max(6, Math.ceil((name.length * 6 + 18) / cell)));
  const W = w * cell;
  return {
    type: dir,
    w,
    h: 2,
    shapes: [path(`M0,0 H${W - 8} L${W},8 L${W - 8},16 H0 Z`)],
    ports:
      dir === 'feed'
        ? [{ name, dir: 'out', x: w, y: 1, side: 'right' }]
        : [{ name, dir: 'in', x: 0, y: 1, side: 'left' }],
    label: { x: 6, y: 12, anchor: 'start' },
    flip: 'none',
  };
}

/** A shape as SVG, for the sheet's golden and an exported diagram. */
export function shapeSvg(s: Shape): string {
  switch (s.kind) {
    case 'path':
      return `<path d="${s.d}" class="${s.closed ? 'outline' : 'line'}${s.dashed ? ' dashed' : ''}"/>`;
    case 'circle':
      return `<circle cx="${s.cx}" cy="${s.cy}" r="${s.r}" class="outline"/>`;
    case 'rect':
      return `<rect x="${s.x}" y="${s.y}" width="${s.w}" height="${s.h}" rx="${s.r}" class="outline"/>`;
    case 'letter':
      return `<text x="${s.x}" y="${s.y}" class="letter">${s.text}</text>`;
  }
}

/** A symbol as SVG at (x, y) px: its shapes, mirrored if it's flipped, a letter never. */
export function symbolSvg(d: Drawn, x: number, y: number): string {
  const W = d.w * cell;
  const H = d.h * cell;
  const drawn = d.shapes
    .filter((s) => s.kind !== 'letter')
    .map(shapeSvg)
    .join('');
  const letters = d.shapes
    .filter((s) => s.kind === 'letter')
    .map((s) => shapeSvg({ ...s, ...letterAt(d.flip, W, H, s.x, s.y) }))
    .join('');
  const t = mirrorOf(d.flip, W, H);
  const m = t ? ` transform="${t}"` : '';
  return `<g transform="translate(${x},${y})"><g${m}>${drawn}</g>${letters}</g>`;
}
