import { describe, expect, it } from 'vitest';
import { drawingOf, linesOf, namesOf, noPlaces, textBox, type LoadedSheet } from '../src/lib/diagram';
import { autoLayout } from '../src/lib/layout';
import { acrossOf, headOf, mostUnits, namesFit, phaseOf, phases, sketchOf, type Sketch } from '../src/lib/sketch';
import { cell } from '../src/lib/symbols';
import { examples } from '../src/lib/examples';
import sheets from './fixtures/sheets.json';
import { must } from './must';

// The small drawings of the start page and the examples (M15's step 9).

const sheetOf = (file: string) => must(examples.find((e) => e.file === file)).sheet;
const numbers = (d: string) => (d.match(/-?\d+(\.\d+)?/g) ?? []).map(Number);
const pointsOf = (d: string) => {
  const v = numbers(d);
  return v.flatMap((x, i) => (i % 2 ? [] : [{ x, y: must(v[i + 1]) }]));
};
const inView = (s: Sketch, p: { x: number; y: number }) =>
  p.x >= s.x && p.x <= s.x + s.w && p.y >= s.y && p.y <= s.y + s.h;

describe("a stream's phase", () => {
  it('is told by its vapour fraction, where it has a flow', () => {
    expect(phases).toEqual(['vapour', 'liquid', 'both', 'none']);
    const of = (molar_flow: number, vapour_fraction: number) => phaseOf({ molar_flow, vapour_fraction });
    expect([of(1, 0), of(1, 1), of(1, 0.5), of(1e-9, 1e-12), of(3, 1 - 1e-12)]).toEqual([
      'liquid',
      'vapour',
      'both',
      'both',
      'both',
    ]);
    for (const n of [0, -1, Number.NaN]) for (const v of [0, 0.5, 1]) expect(of(n, v)).toBe('none');
  });
});

describe('an arrowhead', () => {
  const at = (...p: [number, number][]) => p.map(([x, y]) => ({ x, y }));
  it("points along its line's last leg, its tip at the end", () => {
    expect(headOf(at([0, 0], [4, 0]), 10)).toBe('M32,0L22,-4.5L22,4.5Z');
    expect(headOf(at([4, 0], [0, 0]), 10)).toBe('M0,0L10,4.5L10,-4.5Z');
    expect(headOf(at([0, 0], [4, 0], [4, 2]), 10)).toBe('M32,16L27.5,6L36.5,6Z');
    expect(headOf(at([4, 9], [4, 2]), 10)).toBe('M32,16L36.5,26L27.5,26Z');
  });
  it('is written to a hundredth of a px', () => {
    expect(headOf(at([0, 0], [1, 0]), 6.12345)).toBe('M8,0L1.88,-2.76L1.88,2.76Z');
  });
});

describe('a small drawing', () => {
  it.each(examples.map((e) => [e.file, e.sheet] as const))('%s: is whole, and in view', (_, sheet) => {
    const s = sketchOf(sheet);
    expect(s.nodes.length).toBe(sheet.units.length + sheet.feeds.length + sheet.products.length);
    expect(s.lines.length).toBe(drawingOf(sheet).wires.length);
    for (const n of s.nodes)
      for (const p of [
        { x: n.x * cell, y: n.y * cell },
        { x: (n.x + n.d.w) * cell, y: (n.y + n.d.h) * cell },
      ])
        expect(inView(s, p), n.id).toBe(true);
    for (const l of s.lines) {
      for (const p of pointsOf(l.d)) expect(inView(s, p), l.id).toBe(true);
      // Its head at its end, no longer than the last leg's room allows.
      expect(pointsOf(l.head)[0], l.id).toEqual(pointsOf(l.d).at(-1));
    }
    for (const n of s.names) {
      const b = textBox(n, n.text.length);
      expect(inView(s, { x: b.x, y: b.y }) && inView(s, { x: b.x + b.w, y: b.y + b.h }), n.text).toBe(true);
    }
  });

  it('names a flowsheet of a unit or two, and none that would be too small to read', () => {
    const flash = sketchOf(sheetOf('first-flash.toml'));
    expect(flash.names.map((n) => n.text).toSorted()).toEqual(['drum1', 'feed1', 'gas', 'liquid']);
    const cell2 = sketchOf(sheetOf('fuel-cell.toml'));
    expect(cell2.names).toEqual([]);
    for (const e of examples) {
      const s = sketchOf(e.sheet);
      // Shown whole in a cell of the start page, a name is at least 9 px of its 11.
      if (s.names.length) expect(Math.min(372 / s.w, 158 / s.h) * 11, e.file).toBeGreaterThan(9);
    }
  });

  it.each(examples.map((e) => [e.file, e.sheet] as const))(
    "%s: a unit's name where the diagram puts it, a feed's and a product's inside its tag",
    (_, sheet) => {
      const s = sketchOf(sheet);
      if (!s.names.length) return;
      const dr = drawingOf(sheet);
      const lines = linesOf(dr);
      expect(s.names.map((n) => n.text)).toEqual(dr.nodes.map((n) => n.name));
      for (const [i, n] of dr.nodes.entries()) {
        const name = must(s.names[i]);
        const at = namesOf(dr, lines).units.get(n.id);
        if (at) {
          expect({ x: name.x, y: name.y, anchor: name.anchor }, n.id).toEqual({ x: at.x, y: at.y, anchor: at.anchor });
          continue;
        }
        const b = textBox(name, name.text.length);
        expect(b.x > n.x * cell && b.x + b.w < (n.x + n.d.w) * cell, n.id).toBe(true);
        expect(b.y >= n.y * cell && b.y + b.h <= (n.y + n.d.h) * cell, n.id).toBe(true);
      }
    },
  );

  it('names one of 380 px by 200 at the most, their room and all', () => {
    // The first flash's products taken right, or its liquid down, a cell at a time.
    const at = (right: number, down: number) => {
      const sheet = structuredClone(sheetOf('first-flash.toml'));
      for (const s of sheet.layout?.streams ?? []) {
        if (s.at && s.name !== 'feed1') s.at = [s.at[0] + right, s.at[1] + (s.name === 'liquid' ? down : 0)];
      }
      const { w, h, names } = sketchOf(sheet);
      return { w, h, named: names.length > 0 };
    };
    const { w, h } = at(0, 0);
    const right = (380 - w) / cell;
    const down = (200 - h) / cell;
    expect(at(right, down)).toEqual({ w: 380, h: 200, named: true });
    expect(at(right + 1, down)).toEqual({ w: 388, h: 172, named: false });
    expect(at(right, down + 1).named).toBe(false);
  });

  it("leaves a name's room above and below only where there are names", () => {
    const drawn = (file: string) => {
      const s = sketchOf(sheetOf(file));
      const ys = [
        ...s.nodes.flatMap((n) => [n.y * cell, (n.y + n.d.h) * cell]),
        ...s.lines.flatMap((l) => pointsOf(l.d).map((p) => p.y)),
      ];
      const xs = [
        ...s.nodes.flatMap((n) => [n.x * cell, (n.x + n.d.w) * cell]),
        ...s.lines.flatMap((l) => pointsOf(l.d).map((p) => p.x)),
      ];
      return [Math.min(...xs) - s.x, s.x + s.w - Math.max(...xs), Math.min(...ys) - s.y, s.y + s.h - Math.max(...ys)];
    };
    expect(drawn('first-flash.toml')).toEqual([6, 6, 20, 20]);
    expect(drawn('fuel-cell.toml')).toEqual([6, 6, 6, 6]);
  });

  it("keeps an arrowhead's size as it's shown, however large the flowsheet", () => {
    const length = (s: Sketch) => {
      const [tip, a, b] = pointsOf(must(s.lines[0]).head).map((p) => [p.x, p.y] as const);
      return Math.hypot(must(tip)[0] - (must(a)[0] + must(b)[0]) / 2, must(tip)[1] - (must(a)[1] + must(b)[1]) / 2);
    };
    // Those as wide as the cell, and those as high.
    const all = examples.map((e) => sketchOf(e.sheet)).filter((s) => s.w > 300 || s.h > 150);
    expect(all.some((s) => 300 / s.w < 150 / s.h) && all.some((s) => 150 / s.h < 300 / s.w)).toBe(true);
    for (const s of all) expect(length(s) * Math.min(300 / s.w, 150 / s.h)).toBeCloseTo(6, 1);
    // One shown at its own size has them no larger.
    const near = structuredClone(sheetOf('pumping-water.toml'));
    for (const s of near.layout?.streams ?? []) if (s.at?.[0] === 33) s.at = [26, 4];
    const small = sketchOf(near);
    expect(small.w).toBeLessThan(300);
    expect(length(small)).toBeCloseTo(6, 6);
  });

  it('takes the automatic layout’s places for a flowsheet with none of its own', async () => {
    const sheet = must((sheets as unknown as Record<string, LoadedSheet>)['methanol.toml']);
    const places = await autoLayout(drawingOf(sheet));
    const s = sketchOf(sheet, places);
    const at = new Map(drawingOf(sheet, places).nodes.map((n) => [n.id, [n.x, n.y]]));
    for (const n of s.nodes) expect([n.x, n.y], n.id).toEqual(at.get(n.id));
    // And the file's own places over it, where the file has them all.
    const own = sheetOf('first-flash.toml');
    expect(sketchOf(own, places)).toEqual(sketchOf(own, noPlaces));
  });

  it('is of a flowsheet of 150 units at most', () => {
    expect(mostUnits).toBe(150);
  });
});

describe('a sheet of drawings', () => {
  it('has as many across as fit at 320 px each, one to four', () => {
    expect([0, 300, 639, 640, 959, 960, 1279, 1280, 1600, 4000].map(acrossOf)).toEqual([1, 1, 1, 2, 2, 3, 3, 4, 4, 4]);
  });
  it('names its drawings where a cell is wide enough', () => {
    expect([namesFit(1116, 3), namesFit(1117, 3), namesFit(372, 1), namesFit(373, 1)]).toEqual([
      false,
      true,
      false,
      true,
    ]);
  });
});
