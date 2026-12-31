import { describe, expect, it } from 'vitest';
import {
  axisLabel,
  extent,
  inBox,
  inFrame,
  labelPlaces,
  labelWidth,
  markPlaces,
  nearest,
  outside,
  overlaps,
  padded,
  pathOf,
  plotCsv,
  scaleOf,
  scales,
  tickLabel,
  ticks,
  traced,
  zoomOf,
  type Frame,
  type Plot,
} from '../src/lib/chart';

const frame: Frame = { width: 600, height: 400, left: 60, right: 100, top: 10, bottom: 40 };

const plot = (over: Partial<Plot> = {}): Plot => ({
  title: 't',
  x: { name: 'T', unit: 'K' },
  y: { name: 'P', unit: 'Pa' },
  series: [
    {
      id: 'a',
      label: 'a',
      points: [
        [300, 1e5],
        [350, 2e5],
        [400, 4e5],
      ],
      tone: 'neutral',
    },
  ],
  marks: [],
  ...over,
});

describe('axes', () => {
  it('labels an axis by name and unit, a number alone by its name', () => {
    expect(axisLabel({ name: 'T', unit: 'K' })).toBe('T / K');
    expect(axisLabel({ name: 'stage', unit: '' })).toBe('stage');
    expect(axisLabel({ name: 'n', unit: 'mol/s' })).toBe('n / mol/s');
  });

  it('takes every finite value of the series and marks, gaps left out', () => {
    const p = plot({
      series: [
        {
          id: 'a',
          label: 'a',
          points: [
            [NaN, 5],
            [2, NaN],
            [3, 7],
          ],
          tone: 'neutral',
        },
      ],
      marks: [{ x: -1, y: 9, label: 'm', kind: 'open' }],
    });
    expect(extent(p, 0)).toEqual([-1, 3]);
    expect(extent(p, 1)).toEqual([5, 9]);
  });

  it('keeps a log axis to positive values, and has none where nothing is plotted', () => {
    const p = plot({
      y: { name: 'P', unit: 'Pa', log: true },
      series: [
        {
          id: 'a',
          label: 'a',
          points: [
            [1, 0],
            [2, -3],
            [3, 100],
          ],
          tone: 'neutral',
        },
      ],
    });
    expect(extent(p, 1)).toEqual([100, 100]);
    expect(extent(plot({ series: [] }), 0)).toBeNull();
  });

  it('widens a single value so the scale is not singular', () => {
    expect(padded([2, 5])).toEqual([2, 5]);
    expect(padded([100, 100])).toEqual([95, 105]);
    expect(padded([-100, -100])).toEqual([-105, -95]);
    expect(padded([0, 0])).toEqual([-1, 1]);
    expect(padded([100, 100], true)).toEqual([10, 1000]);
  });

  it('rounds the limits outwards unless zoomed, and turns a reversed axis over', () => {
    const nice = scaleOf({ name: 'T', unit: 'K' }, [301, 399], [0, 100], false);
    expect(nice.domain()).toEqual([300, 400]);
    const zoomed = scaleOf({ name: 'T', unit: 'K' }, [301, 399], [0, 100], true);
    expect(zoomed.domain()).toEqual([301, 399]);
    // Stages 1 to 20, rounded out to 0: the top of the frame.
    const down = scaleOf({ name: 'stage', unit: '', reversed: true }, [1, 20], [380, 10], false);
    expect(down.domain()).toEqual([0, 20]);
    expect(down(0)).toBe(10);
    expect(down(20)).toBe(380);
  });

  it('puts the data inside the frame, y upwards', () => {
    const s = scales(plot(), frame);
    expect(s.x(300)).toBe(frame.left);
    expect(s.x(400)).toBe(frame.width - frame.right);
    expect(s.y(4e5)).toBe(frame.top);
    expect(s.y(1e5)).toBe(frame.height - frame.bottom);
  });

  it("takes a zoom's domains as they are", () => {
    const s = scales(plot(), frame, { x: [310, 320], y: [1.5e5, 1.6e5] });
    expect(s.x.domain()).toEqual([310, 320]);
    expect(s.y.domain()).toEqual([1.5e5, 1.6e5]);
  });

  it('draws an empty plot over 0 to 1', () => {
    const s = scales(plot({ series: [] }), frame);
    expect(s.x.domain()).toEqual([0, 1]);
  });
});

describe('ticks', () => {
  it("writes the step's decimals and a true minus", () => {
    expect(tickLabel(0, 0.1)).toBe('0');
    expect(tickLabel(0.2, 0.1)).toBe('0.2');
    expect(tickLabel(-0.25, 0.05)).toBe('\u22120.25');
    expect(tickLabel(350, 50)).toBe('350');
    expect(tickLabel(1, 1)).toBe('1');
    expect(tickLabel(20, 10)).toBe('20');
  });

  it('writes a large or small number as a power of ten', () => {
    expect(tickLabel(2e5, 1e5)).toBe('2×10⁵');
    expect(tickLabel(1.5e6, 5e5)).toBe('1.5×10⁶');
    expect(tickLabel(-2e5, 1e5)).toBe('\u22122×10⁵');
    expect(tickLabel(5e-4, 1e-4)).toBe('5×10\u207b⁴');
    expect(tickLabel(99999, 1)).toBe('99999');
  });

  it('gives about the count asked on a linear axis', () => {
    const s = scaleOf({ name: 'T', unit: 'K' }, [300, 400], [0, 100], false);
    const t = ticks(s, false, 5);
    expect(t.map((k) => k.value)).toEqual([300, 320, 340, 360, 380, 400]);
    expect(t.map((k) => k.label)).toEqual(['300', '320', '340', '360', '380', '400']);
  });

  it('counts in whole numbers where the axis counts', () => {
    const s = scaleOf({ name: 'stage', unit: '', whole: true }, [1, 5], [0, 100], false);
    expect(ticks(s, false, 7).map((k) => k.value)).toContain(1.5);
    expect(ticks(s, false, 7, true).map((k) => k.label)).toEqual(['1', '2', '3', '4', '5']);
    const one = scaleOf({ name: 'stage', unit: '', whole: true }, [1, 1], [0, 100], false);
    expect(ticks(one, false, 7, true).map((k) => k.label)).toContain('1');
  });

  it('gives the powers of ten on a log axis, thinned to about the count', () => {
    const s = scaleOf({ name: 'P', unit: 'Pa', log: true }, [1e2, 1e5], [0, 100], true);
    expect(ticks(s, true).map((k) => k.value)).toEqual([1e2, 1e3, 1e4, 1e5]);
    expect(ticks(s, true)[0]?.label).toBe('10²');
    const wide = scaleOf({ name: 'P', unit: 'Pa', log: true }, [1e-6, 1e9], [0, 100], true);
    const thin = ticks(wide, true, 4);
    expect(thin.length).toBeLessThanOrEqual(4);
    expect(thin[0]?.value).toBe(1e-6);
    expect(thin[0]?.label).toBe('10\u207b⁶');
  });

  it('labels a single tick by its own size', () => {
    const s = scaleOf({ name: 'x', unit: '' }, [5, 5], [0, 100], true);
    expect(ticks(s, false, 1).every((k) => k.label.length > 0)).toBe(true);
  });
});

describe('paths and the pointer', () => {
  it('leaves a gap at a NaN and at what a log axis cannot show', () => {
    const s = scales(plot(), frame);
    const pts: [number, number][] = [
      [300, 1e5],
      [325, NaN],
      [350, 2e5],
      [400, 4e5],
    ];
    expect(pathOf(pts, s).match(/M/g)?.length).toBe(2);
    expect(pathOf([[300, 1e5]], s).match(/M/g)?.length).toBe(1);
    expect(pathOf([], s)).toBe('');
    const logged: [number, number][] = [
      [300, 1e5],
      [325, 0],
      [350, 2e5],
    ];
    expect(pathOf(logged, s, false, true).match(/M/g)?.length).toBe(2);
    expect(pathOf(logged, s, false, false).match(/M/g)?.length).toBe(1);
  });

  it('finds the nearest point on screen within reach, and none beyond', () => {
    const p = plot();
    const s = scales(p, frame);
    const at = nearest(p, s, s.x(350) + 3, s.y(2e5) - 4);
    expect(at).toEqual({ series: 0, index: 1, x: 350, y: 2e5 });
    expect(nearest(p, s, s.x(350) + 30, s.y(2e5))).toBeNull();
    expect(nearest(p, s, s.x(350) + 30, s.y(2e5), 31)?.index).toBe(1);
    // A point exactly at the reach is in it.
    expect(nearest(p, s, s.x(350) + 24, s.y(2e5))?.index).toBe(1);
  });

  it('skips a gap and takes the later of two points as near', () => {
    const p = plot({
      series: [
        {
          id: 'a',
          label: 'a',
          points: [
            [350, NaN],
            [350, 2e5],
          ],
          tone: 'neutral',
        },
        { id: 'b', label: 'b', points: [[350, 2e5]], tone: 'neutral' },
      ],
    });
    const s = scales(p, frame);
    expect(nearest(p, s, s.x(350), s.y(2e5))).toEqual({ series: 1, index: 0, x: 350, y: 2e5 });
  });

  it('turns a drag into domains, low to high, and ignores a small one', () => {
    const s = scales(plot(), frame);
    const z = zoomOf(s, [s.x(380), s.y(1e5)], [s.x(320), s.y(3e5)]);
    expect(z?.x[0]).toBeCloseTo(320, 9);
    expect(z?.x[1]).toBeCloseTo(380, 9);
    expect(z?.y[0]).toBeCloseTo(1e5, 4);
    expect(z?.y[1]).toBeCloseTo(3e5, 4);
    expect(zoomOf(s, [100, 100], [105, 300])).toBeNull();
    expect(zoomOf(s, [100, 100], [300, 105])).toBeNull();
    expect(zoomOf(s, [100, 100], [106, 106])).not.toBeNull();
  });
});

describe('direct labels', () => {
  const two = plot({
    series: [
      {
        id: 'a',
        label: 'a',
        points: [
          [300, 1e5],
          [400, 1e5],
        ],
        tone: 'neutral',
      },
      {
        id: 'b',
        label: 'b',
        points: [
          [300, 1.01e5],
          [400, 4e5],
        ],
        tone: 'neutral',
      },
    ],
  });

  it('labels each series once, where it is clear of the others', () => {
    const s = scales(two, frame);
    const l = labelPlaces(two, s, frame, []);
    expect(l.map((p) => p.series)).toEqual([0, 1]);
    // b leaves a: its label goes at its far end, away from a.
    expect(l[1]?.x).toBe(s.x(400));
    expect(l[1]?.y).toBe(s.y(4e5));
  });

  it('pushes labels apart that would overlap', () => {
    const close = plot({
      series: [
        { id: 'a', label: 'a', points: [[400, 2e5]], tone: 'neutral' },
        { id: 'b', label: 'b', points: [[400, 2.02e5]], tone: 'neutral' },
      ],
      marks: [
        { x: 300, y: 1e5, label: 'lo', kind: 'open' },
        { x: 300, y: 4e5, label: 'hi', kind: 'open' },
      ],
    });
    const s = scales(close, frame);
    const [a, b] = labelPlaces(close, s, frame, [], 12);
    expect(Math.abs((a?.y ?? 0) - (b?.y ?? 0))).toBeGreaterThanOrEqual(12);
  });

  it('gives no label to a series with nothing in the frame', () => {
    const s = scales(two, frame, { x: [300, 310], y: [0.9e5, 1.005e5] });
    const l = labelPlaces(two, s, frame, []);
    expect(l.map((p) => p.series)).toEqual([0]);
  });

  it('reads leftwards at the right edge only when the margin is narrow', () => {
    const s = scales(two, frame);
    expect(labelPlaces(two, s, frame, []).some((p) => p.left)).toBe(false);
    const narrow = { ...frame, right: 20 };
    const sn = scales(two, narrow);
    expect(labelPlaces(two, sn, narrow, []).some((p) => p.left)).toBe(true);
  });
});

describe("curves as drawn, and the marks' labels", () => {
  // A frame and data whose scale is the identity: x px = x, y px = 400 − y.
  const f: Frame = { width: 400, height: 400, left: 0, right: 0, top: 0, bottom: 0 };
  const flat = (points: [number, number][], dots = false, marks: Plot['marks'] = []): Plot =>
    plot({
      x: { name: 'x', unit: '' },
      y: { name: 'y', unit: '' },
      series: [{ id: 'a', label: 'a', points, tone: 'neutral', dots }],
      marks: [{ x: 0, y: 0, label: '', kind: 'open' }, { x: 400, y: 400, label: '', kind: 'open' }, ...marks],
    });
  const id = (p: Plot) => scales(p, f, { x: [0, 400], y: [0, 400] });

  it('puts a point every 4 px along a segment, breaks at a gap, and leaves dots alone', () => {
    const p = flat([
      [100, 200],
      [120, 200],
      [NaN, NaN],
      [140, 200],
    ]);
    const [line = []] = traced(p, id(p), f);
    // 20 px in six steps of 3.3: never more than 4 apart, both ends kept.
    expect(line.map(([x]) => x).filter((x) => x <= 120)).toEqual([
      100,
      100 + 20 / 6,
      100 + 40 / 6,
      110,
      100 + 80 / 6,
      100 + 100 / 6,
      120,
    ]);
    expect(line.at(-1)).toEqual([140, 200]);
    expect(line.every(([, y]) => y === 200)).toBe(true);
    const d = flat(
      [
        [100, 200],
        [120, 200],
      ],
      true,
    );
    expect(traced(d, id(d), f)[0]?.length).toBe(2);
  });

  it('leaves out what is outside the frame', () => {
    const p = flat([
      [390, 200],
      [410, 200],
    ]);
    const [line = []] = traced(p, id(p), f);
    expect(line.every(([x]) => x <= 400)).toBe(true);
    expect(line[0]).toEqual([390, 200]);
    expect(line.length).toBeGreaterThanOrEqual(3);
    line.slice(1).forEach(([x], i) => expect(x - (line[i]?.[0] ?? 0)).toBeLessThanOrEqual(4));
  });

  it("puts a mark's label where no curve crosses it, in the frame, clear of another", () => {
    // A curve through the mark from the right: the label goes left of it.
    const across = flat(
      [
        [200, 200],
        [300, 205],
      ],
      false,
      [{ x: 200, y: 200, label: 'azeotrope', kind: 'filled' }],
    );
    const [m] = markPlaces(across, id(across), f).slice(-1);
    const curve = traced(across, id(across), f)[0] ?? [];
    const box = m?.box ?? { x: 0, y: 0, w: 0, h: 0 };
    expect(
      curve.some(([x, y]) => x >= box.x - 2 && x <= box.x + box.w + 2 && y >= box.y - 2 && y <= box.y + box.h + 2),
    ).toBe(false);
    // The first place, right and above, is crossed: it is not that one.
    expect([m?.anchor, m?.y]).not.toEqual(['start', 200 - 6]);
    // At the right edge: never past it.
    const edge = flat([[0, 0]], false, [{ x: 398, y: 200, label: 'cricondentherm', kind: 'open' }]);
    const [e] = markPlaces(edge, id(edge), f).slice(-1);
    expect(e?.anchor).toBe('end');
    expect((e?.box.x ?? 0) + (e?.box.w ?? 0)).toBeLessThanOrEqual(400);
    expect(e?.box.w).toBe(labelWidth('cricondentherm'));
    // Two at one place: the second's label beside the first's, not on it.
    const two = flat([[0, 0]], false, [
      { x: 200, y: 200, label: 'one', kind: 'open' },
      { x: 200, y: 200, label: 'two', kind: 'open' },
    ]);
    const placed = markPlaces(two, id(two), f).filter((q) => q.mark >= 2);
    expect(placed.length).toBe(2);
    const [a, b] = placed;
    expect(
      a &&
        b &&
        a.box.y + a.box.h > b.box.y &&
        b.box.y + b.box.h > a.box.y &&
        a.box.x < b.box.x + b.box.w &&
        b.box.x < a.box.x + a.box.w,
    ).toBe(false);
  });

  it('gives a mark outside the frame no label', () => {
    const p = flat([[0, 0]], false, [{ x: 200, y: 200, label: 'm', kind: 'open' }]);
    const s = scales(p, f, { x: [300, 400], y: [0, 400] });
    expect(markPlaces(p, s, f).map((q) => q.mark)).toEqual([1]);
  });

  it("keeps a series' label off a box to avoid", () => {
    const p = flat([
      [100, 200],
      [300, 200],
    ]);
    const s = id(p);
    const free = labelPlaces(p, s, f, [])[0];
    const box = { x: (free?.x ?? 0) - 10, y: (free?.y ?? 0) - 20, w: 60, h: 40 };
    const moved = labelPlaces(p, s, f, [box])[0];
    expect(moved?.x).not.toBe(free?.x);
  });
});

describe('the CSV of a plot', () => {
  it('has a row a point, every digit, the units in the header, gaps left out, then the marks', () => {
    const p = plot({
      series: [
        {
          id: 'a',
          label: 'dew points',
          points: [
            [300.123456789012, 1e5],
            [NaN, NaN],
            [301, 0.1 + 0.2],
          ],
          tone: 'vapour',
        },
        { id: 'b', label: 'x, "y"', points: [[1, 2]], tone: 'neutral' },
      ],
      marks: [{ x: 350, y: 5e6, label: 'critical point', kind: 'filled' }],
    });
    expect(plotCsv(p)).toBe(
      [
        'series,T [K],P [Pa]',
        'dew points,300.123456789012,100000',
        'dew points,301,0.30000000000000004',
        '"x, ""y""",1,2',
        'critical point,350,5000000',
        '',
      ].join('\n'),
    );
  });

  it('writes a number alone by its name', () => {
    const p = plot({ x: { name: 'x', unit: '' }, y: { name: 'stage', unit: '' }, series: [] });
    expect(plotCsv(p)).toBe('series,x,stage\n');
  });
});

describe('axes and ticks at their edges', () => {
  it('keeps a log x axis to positive values', () => {
    const p = plot({
      x: { name: 'P', unit: 'Pa', log: true },
      series: [
        {
          id: 'a',
          label: 'a',
          points: [
            [0, 1],
            [10, 2],
          ],
          tone: 'neutral',
        },
      ],
    });
    expect(extent(p, 0)).toEqual([10, 10]);
  });

  it("rounds the data's limits outwards, a zoom's not, and draws nothing over 0 to 1", () => {
    const odd = plot({
      series: [
        {
          id: 'a',
          label: 'a',
          points: [
            [301, 1.01e5],
            [399, 3.99e5],
          ],
          tone: 'neutral',
        },
      ],
    });
    expect(scales(odd, frame).x.domain()).toEqual([300, 400]);
    expect(scales(odd, frame, { x: [301, 399], y: [1.01e5, 3.99e5] }).x.domain()).toEqual([301, 399]);
    expect(scales(plot({ series: [] }), frame).y.domain()).toEqual([0, 1]);
  });

  it('writes an axis alike: every tick ×10ⁿ when its largest is large', () => {
    const s = scaleOf({ name: 'P', unit: 'Pa' }, [0, 1e5], [0, 100], false);
    expect(ticks(s, false, 5).map((k) => k.label)).toEqual(['0', '2×10⁴', '4×10⁴', '6×10⁴', '8×10⁴', '1.0×10⁵']);
    expect(tickLabel(5e4, 1e4)).toBe('50000');
    expect(tickLabel(5e4, 1e4, 1e5)).toBe('5×10⁴');
    expect(tickLabel(1e5, 1e4)).toBe('1.0×10⁵');
    expect(tickLabel(1e-3, 1e-4)).toBe('0.0010');
  });

  it("takes a tick's decimals from the step between ticks, or a lone tick's own size", () => {
    const one = scaleOf({ name: 'x', unit: '' }, [1, 2], [0, 100], false);
    expect(ticks(one, false, 5).map((k) => k.label)).toEqual(['1.0', '1.2', '1.4', '1.6', '1.8', '2.0']);
    const unit = scaleOf({ name: 'x', unit: '' }, [0, 1], [0, 100], false);
    expect(ticks(unit, false, 5).map((k) => k.label)).toEqual(['0', '0.2', '0.4', '0.6', '0.8', '1.0']);
    const lone = scaleOf({ name: 'x', unit: '' }, [0.5, 0.5], [0, 100], true);
    expect(ticks(lone, false, 1).map((k) => k.label)).toEqual(['0.5']);
  });

  it('thins the powers of ten on a log axis to about the count', () => {
    const s = scaleOf({ name: 'P', unit: 'Pa', log: true }, [1e2, 1e5], [0, 100], true);
    expect(ticks(s, true, 3).map((k) => k.value)).toEqual([1e2, 1e4]);
  });

  it("joins a series' points on screen, a negative value drawn on a linear axis", () => {
    const s = scales(plot(), frame);
    expect(
      pathOf(
        [
          [300, 1e5],
          [400, 4e5],
        ],
        s,
      ),
    ).toBe('M60,360L500,10');
    const both: [number, number][] = [
      [-1, -1],
      [1, 1],
    ];
    const neg = scales(plot({ series: [{ id: 'a', label: 'a', points: both, tone: 'neutral' }] }), frame);
    expect(pathOf(both, neg)).toMatch(/^M[^L]+L[^L]+$/);
  });

  it('never finds a point a log axis cannot show', () => {
    const p = plot({
      y: { name: 'P', unit: 'Pa', log: true },
      series: [
        {
          id: 'a',
          label: 'a',
          points: [
            [350, 0],
            [350, 2e5],
            [400, 4e5],
          ],
          tone: 'neutral',
        },
      ],
    });
    const s = scales(p, frame);
    expect(nearest(p, s, s.x(350), s.y(2e5))?.index).toBe(1);
    expect(nearest(p, s, s.x(350), frame.height - frame.bottom)).toBeNull();
  });

  it('leaves out of the CSV a point with either value missing', () => {
    const p = plot({
      series: [
        {
          id: 'a',
          label: 'a',
          points: [
            [1, NaN],
            [NaN, 2],
            [3, 4],
          ],
          tone: 'neutral',
        },
      ],
    });
    expect(plotCsv(p)).toBe('series,T [K],P [Pa]\na,3,4\n');
  });
});

describe("a label's box", () => {
  const b = { x: 10, y: 20, w: 30, h: 11 };

  it('takes a point within 2 px of a box as on it', () => {
    expect([inBox(b, 8, 25), inBox(b, 7.99, 25)]).toEqual([true, false]);
    expect([inBox(b, 42, 25), inBox(b, 42.01, 25)]).toEqual([true, false]);
    expect([inBox(b, 20, 18), inBox(b, 20, 17.99)]).toEqual([true, false]);
    expect([inBox(b, 20, 33), inBox(b, 20, 33.01)]).toEqual([true, false]);
  });

  it('takes boxes that only touch as apart', () => {
    const at = (x: number, y: number) => overlaps({ x, y, w: 30, h: 11 }, b);
    expect([at(40, 20), at(39.99, 20)]).toEqual([false, true]);
    expect([at(-20, 20), at(-19.99, 20)]).toEqual([false, true]);
    expect([at(10, 31), at(10, 30.99)]).toEqual([false, true]);
    expect([at(10, 9), at(10, 9.01)]).toEqual([false, true]);
  });

  it("takes a box to the figure's edges, and the frame's bottom, as inside, and past them as out", () => {
    const g: Frame = { width: 100, height: 100, left: 10, right: 10, top: 10, bottom: 20 };
    const at = (x: number, y: number) => outside({ x, y, w: 10, h: 10 }, g);
    expect([at(0, 0), at(90, 70)]).toEqual([false, false]);
    expect([at(-0.01, 0), at(90.01, 0), at(0, -0.01), at(0, 70.01)]).toEqual([true, true, true, true]);
  });

  it('takes a point on the frame as in it, and NaN or ∞ as not', () => {
    const g: Frame = { width: 100, height: 100, left: 10, right: 20, top: 5, bottom: 30 };
    expect([inFrame(10, 5, g), inFrame(80, 70, g)]).toEqual([true, true]);
    expect([inFrame(9.99, 50, g), inFrame(80.01, 50, g), inFrame(50, 4.99, g), inFrame(50, 70.01, g)]).toEqual([
      false,
      false,
      false,
      false,
    ]);
    expect([inFrame(NaN, 50, g), inFrame(50, Infinity, g), inFrame(-Infinity, 50, g)]).toEqual([false, false, false]);
  });
});

describe("labels' places, exactly", () => {
  // A frame whose plot area is 512 px each way from its top left, so the
  // scale is exactly the identity in x and, for whole pixels, y px = 512 − y.
  const S = 512;
  const frameOf = (right = 0, bottom = 0): Frame => ({
    width: S + right,
    height: S + bottom,
    left: 0,
    right,
    top: 0,
    bottom,
  });
  const chart = (series: [number, number][][], marks: [number, number, string][] = []): Plot =>
    plot({
      x: { name: 'x', unit: '' },
      y: { name: 'y', unit: '' },
      series: series.map((pts, k) => ({
        id: `s${k}`,
        label: 'a',
        points: pts.map(([x, y]): [number, number] => [x, S - y]),
        tone: 'neutral',
      })),
      marks: marks.map(([x, y, label]) => ({ x, y: S - y, label, kind: 'open' })),
    });
  const screen = (p: Plot, g: Frame) => scales(p, g, { x: [0, S], y: [0, S] });

  it('tries six places about a mark in turn, each box where its text is, the first of equals', () => {
    const g = frameOf();
    const p = chart([], [[200, 200, 'm']]);
    const s = screen(p, g);
    const w = labelWidth('m');
    // A point inside each place's box alone: right above, right below, left above, left below, over, under.
    const block: [number, number][] = [
      [210, 190],
      [210, 210],
      [190, 190],
      [190, 210],
      [200, 186],
      [200, 216],
    ];
    const place = (n: number) => markPlaces(p, s, g, [block.slice(0, n)])[0];
    const box = (x: number, y: number) => ({ x, y, w, h: 11 });
    expect(place(0)).toEqual({ mark: 0, x: 207, y: 194, anchor: 'start', box: box(207, 185) });
    expect(place(1)).toEqual({ mark: 0, x: 207, y: 214, anchor: 'start', box: box(207, 205) });
    expect(place(2)).toEqual({ mark: 0, x: 193, y: 194, anchor: 'end', box: box(193 - w, 185) });
    expect(place(3)).toEqual({ mark: 0, x: 193, y: 214, anchor: 'end', box: box(193 - w, 205) });
    expect(place(4)).toEqual({ mark: 0, x: 200, y: 190, anchor: 'middle', box: box(200 - w / 2, 181) });
    expect(place(5)).toEqual({ mark: 0, x: 200, y: 220, anchor: 'middle', box: box(200 - w / 2, 211) });
    expect(place(6)).toEqual(place(0));
    // A mark off the scale has no place.
    const lost = plot({ marks: [{ x: NaN, y: 1e5, label: 'm', kind: 'open' }] });
    expect(markPlaces(lost, scales(lost, frame), frame)).toEqual([]);
  });

  it('labels a lone point above it, and a free line at its end', () => {
    const g = frameOf();
    const one = chart([[[200, 200]]]);
    expect(labelPlaces(one, screen(one, g), g, [])).toEqual([{ series: 0, x: 200, y: 200, left: false, below: false }]);
    const line = chart([
      [
        [100, 200],
        [200, 200],
        [300, 200],
      ],
    ]);
    expect(labelPlaces(line, screen(line, g), g, [])[0]?.x).toBe(300);
  });

  it('puts a label 6 px right of its point, from 14 px over it or from 3 px under it', () => {
    const g = frameOf();
    const p = chart([[[200, 200]]]);
    const s = screen(p, g);
    const under = (block: [number, number][]) => labelPlaces(p, s, g, [], 12, [[[200, 200]], block])[0]?.below;
    expect(under([[209, 190]])).toBe(true);
    expect(
      under([
        [209, 190],
        [209, 213],
      ]),
    ).toBe(false);
    expect(under([[209, 220]])).toBe(false);
    expect(under([[196, 190]])).toBe(false);
    // Read leftwards: 6 px left of the point.
    const r = frameOf(20);
    const q = chart([[[510, 200]]]);
    expect(labelPlaces(q, screen(q, r), r, [], 12, [[[510, 200]], [[512, 190]]])).toEqual([
      { series: 0, x: 510, y: 200, left: true, below: false },
    ]);
  });

  it('reads leftwards within 8 px of the right edge, only where the margin is under 64 px', () => {
    const leftOf = (right: number, x: number) => {
      const g = frameOf(right);
      const p = chart([[[x, 200]]]);
      return labelPlaces(p, screen(p, g), g, [])[0]?.left;
    };
    expect([leftOf(20, 504), leftOf(20, 505), leftOf(20, 100)]).toEqual([false, true, false]);
    expect([leftOf(64, 505), leftOf(63, 505)]).toEqual([false, true]);
  });

  it('labels a line where it is farthest from the others, to 40 px', () => {
    const g = frameOf();
    // b is one point 5 px under a's end.
    const p = chart([
      [
        [100, 200],
        [150, 200],
        [200, 200],
        [250, 200],
        [300, 200],
      ],
      [[300, 205]],
    ]);
    expect(labelPlaces(p, screen(p, g), g, [])[0]).toEqual({ series: 0, x: 250, y: 200, left: false, below: false });
  });

  it("keeps a label 24 px off the frame's top and bottom, and out of the axis below it", () => {
    const at = (bottom: number, y0: number, y1: number) => {
      const g = frameOf(0, bottom);
      const p = chart([
        [
          [200, y0],
          [200, y1],
        ],
      ]);
      return labelPlaces(p, screen(p, g), g, [])[0]?.y;
    };
    expect([at(0, 300, 10), at(0, 300, 24)]).toEqual([300, 24]);
    expect([at(40, 300, 500), at(40, 300, 488)]).toEqual([300, 488]);
    const g = frameOf();
    const top = chart([[[200, 5]]]);
    expect(labelPlaces(top, screen(top, g), g, [])[0]?.below).toBe(true);
  });

  it("puts a second series' label clear of the first's, then pushes near labels 12 px apart", () => {
    const g = frameOf();
    const same = chart([[[200, 200]], [[200, 200]]]);
    expect(labelPlaces(same, screen(same, g), g, [])).toEqual([
      { series: 0, x: 200, y: 200, left: false, below: false },
      { series: 1, x: 200, y: 212, left: false, below: true },
    ]);
    const second = (b: [number, number]) => {
      const p = chart([[[200, 200]], [b]]);
      return labelPlaces(p, screen(p, g), g, [])[1]?.y;
    };
    expect([second([319, 205]), second([320, 205]), second([210, 300])]).toEqual([212, 205, 300]);
  });

  it('tries every few points of a long series, and its last', () => {
    // 161 points 20 px apart: every 3rd is tried (161/80, rounded up), and the last.
    const g: Frame = { width: 4096, height: S, left: 0, right: 0, top: 0, bottom: 0 };
    const pts: [number, number][] = Array.from({ length: 161 }, (_, i) => [10 + 20 * i, 200]);
    const p = chart([pts]);
    const s = scales(p, g, { x: [0, 4096], y: [0, S] });
    // A box to avoid on every point's label but those kept: the label goes to the best kept point tried.
    const at = (...keep: number[]) => {
      const avoid = pts.flatMap(([x], i) => (keep.includes(i) ? [] : [{ x: x + 4, y: 180, w: 10, h: 40 }]));
      return ((labelPlaces(p, s, g, avoid)[0]?.x ?? 0) - 10) / 20;
    };
    expect(at(81, 82)).toBe(81);
    expect(at(158, 160)).toBe(160);
  });
});
