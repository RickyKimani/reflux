import { describe, expect, it } from 'vitest';
import { drawingOf, type LoadedSheet } from '../src/lib/diagram';
import { linkLines, specMarks } from '../src/lib/marks';
import type { Input, Inputs } from '../src/lib/planform';
import type { Routed } from '../src/lib/route';
import sheets from './fixtures/sheets.json';
import { must } from './must';

// What an open specification marks on the diagram (M15's D19), on the
// reference flowsheet as the service answers it.
const drawing = drawingOf((sheets as unknown as Record<string, LoadedSheet>)['reference.toml'] as LoadedSheet);
const input = (key: string) =>
  ({
    key,
    path: '',
    text: '',
    value: 0,
    unit: '',
    quantity: '',
    shown: { value: 0, unit: '' },
    why: '',
  }) as unknown as Input;
const all: Inputs[] = [
  { name: 'feed', type: 'feed', inputs: [input('feed.feed.T')] },
  { name: 'cooler', type: 'heater', inputs: [input('unit.cooler.outlet_T')] },
  { name: 'valve', type: 'valve', inputs: [input('unit.valve.outlet_P')] },
];
const marks = (vary: string, streams: string[], units: string[] = []) =>
  specMarks(drawing, all, vary, { streams, units });

describe('what a specification varies and reads', () => {
  it('is boxed: a unit, a tag, or a line between two units', () => {
    expect(marks('unit.valve.outlet_P', ['product', 'let down'], ['cooler'])).toEqual({
      varied: 'unit:valve',
      read: ['unit:cooler', 'product:product'],
      lines: ['let down'],
    });
    expect(marks('feed.feed.T', ['feed'])).toEqual({ varied: 'feed:feed', read: ['feed:feed'], lines: [] });
  });
  it('is nothing for what the drawing has not', () => {
    expect(marks('', ['nowhere'], ['none'])).toEqual({ varied: '', read: [], lines: [] });
    expect(specMarks(drawing, all, 'unit.valve.outlet_P', null)).toEqual({ varied: 'unit:valve', read: [], lines: [] });
    const gone = { ...drawing, nodes: drawing.nodes.filter((n) => n.id !== 'unit:valve') };
    expect(specMarks(gone, all, 'unit.valve.outlet_P', null).varied).toBe('');
  });
});

describe('the lines between them', () => {
  const at = (id: string) => must(drawing.nodes.find((n) => n.id === id));
  const mid = (id: string) => at(id).x + at(id).d.w / 2;
  it('go down from the one varied, across under both, and up to each read', () => {
    const [line, ...more] = linkLines(drawing, [], marks('unit.valve.outlet_P', ['product']));
    expect(more).toEqual([]);
    const a = { x: mid('unit:valve'), y: at('unit:valve').y + at('unit:valve').d.h + 2 };
    const b = { x: mid('product:product'), y: at('product:product').y + at('product:product').d.h + 0.5 };
    const under = Math.max(a.y, b.y) + 1;
    expect(line).toEqual([a, { x: a.x, y: under }, { x: b.x, y: under }, b]);
  });
  it("reach a stream at the middle of its line's longest piece", () => {
    const routed = [
      {
        id: 'cold',
        points: [
          { x: 0, y: 0 },
          { x: 9, y: 0 },
        ],
      },
      {
        id: 'let down',
        points: [
          { x: 0, y: 50 },
          { x: 7, y: 50 },
          { x: 7, y: 60 },
          { x: 9, y: 60 },
        ],
      },
    ] as unknown as Routed[];
    const line = must(linkLines(drawing, routed, marks('unit.valve.outlet_P', ['let down']))[0]);
    expect(line.at(-1)).toEqual({ x: 7, y: 55 });
    expect(line).toHaveLength(4);
    const to = (...points: [number, number][]) => {
      const one = [{ id: 'let down', points: points.map(([x, y]) => ({ x, y })) }] as unknown as Routed[];
      return linkLines(drawing, one, marks('unit.valve.outlet_P', ['let down']))[0]?.at(-1);
    };
    // Far from the drawing's corner a piece is as long as it is, and the first of two as long is taken.
    expect(to([90, 0], [92, 0], [92, 9])).toEqual({ x: 92, y: 4.5 });
    expect(to([3, 3], [4, 3])).toEqual({ x: 3.5, y: 3 });
    expect(to([0, 0], [4, 0], [4, 4])).toEqual({ x: 2, y: 0 });
    // A line not routed yet, or of one point, has no middle to reach.
    expect(linkLines(drawing, [], marks('unit.valve.outlet_P', ['let down']))).toEqual([]);
    const point = [{ id: 'let down', points: [{ x: 1, y: 1 }] }] as unknown as Routed[];
    expect(linkLines(drawing, point, marks('unit.valve.outlet_P', ['let down']))).toEqual([]);
  });
  it('are straight to what is right under it, none to itself, and none from nothing', () => {
    const v = at('unit:valve');
    const below = { ...at('unit:cooler'), x: v.x + (v.d.w - at('unit:cooler').d.w) / 2, y: v.y + 20 };
    const dr = { ...drawing, nodes: drawing.nodes.map((n) => (n.id === 'unit:cooler' ? below : n)) };
    const m = marks('unit.valve.outlet_P', [], ['cooler', 'valve']);
    expect(m.read).toEqual(['unit:cooler', 'unit:valve']);
    const lines = linkLines(dr, [], m);
    expect(lines).toHaveLength(1);
    expect(lines[0]).toHaveLength(2);
    expect(linkLines(drawing, [], marks('', ['product']))).toEqual([]);
  });
});
