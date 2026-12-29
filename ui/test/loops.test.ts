import { describe, expect, it } from 'vitest';
import { boundsOf, boxOf, drawingOf, isLoaded, linesOf, namesOf, overlapping, textBox, type Drawing, type Label, type LoadedSheet } from '../src/lib/diagram'; // prettier-ignore
import { autoLayout } from '../src/lib/layout';
import { lettersOf, loopRadius, loopSize, loopSymbol, loopsOf, type Controller, type Loop } from '../src/lib/loops';
import type { Box, Cell, Routed } from '../src/lib/route';
import { cellsOf, untoldOf } from './drawn';
import moments from './fixtures/moments.json';
import sheets from './fixtures/sheets.json';
import { must } from './must';

// The controllers on the drawing: the separator's two as the service tells
// them, and controllers on every flowsheet there is, checked from the drawing
// alone.
const separator = moments.sheet as unknown as LoadedSheet;
const drawn = async (sheet: LoadedSheet) => {
  const dr = drawingOf(sheet, await autoLayout(drawingOf(sheet)));
  return { dr, lines: linesOf(dr) };
};
const square = (l: Loop): Box => ({ x: l.x - loopSize / 2, y: l.y - loopSize / 2, w: loopSize, h: loopSize });
const crosses = (b: Box, c: Cell) => c.x >= b.x && c.x <= b.x + b.w && c.y >= b.y && c.y <= b.y + b.h;

/** What's wrong with controllers' circles and lines, from the drawing itself. */
function faults(dr: Drawing, lines: Routed[], loops: Loop[]): string[] {
  const out: string[] = [];
  const boxes: [string, Box][] = dr.nodes.map((n) => [n.id, boxOf(n)]);
  loops.forEach((l, i) => {
    for (const [id, b] of boxes) if (overlapping(square(l), b)) out.push(`${l.name} on ${id}`);
    for (const m of loops.slice(i + 1)) if (overlapping(square(l), square(m))) out.push(`${l.name} on ${m.name}`);
    for (const s of lines) if (cellsOf(s.points).some((c) => crosses(square(l), c))) out.push(`${l.name} on ${s.id}`);
    for (const s of l.signals) {
      if (s.blocked) out.push(`${s.id} blocked`);
      const inner = cellsOf(s.points).slice(1, -1);
      for (const [id, b] of [...boxes, ...loops.map((m): [string, Box] => [m.name, square(m)])])
        if (inner.some((c) => crosses(b, c))) out.push(`${s.id} through ${id}`);
    }
  });
  return out;
}

describe('controllers on the drawing', async () => {
  const { dr, lines } = await drawn(separator);
  const loops = loopsOf(dr, lines, must(separator.controllers));
  it('are circles joined to what they read and what they move', () => {
    expect(loops.map((l) => [l.name, l.letters])).toEqual([
      ['pressure', 'PC'],
      ['level', 'LC'],
    ]);
    expect(faults(dr, lines, loops)).toEqual([]);
    const box = (id: string) => boxOf(must(dr.nodes.find((n) => n.id === id)));
    for (const [l, valve] of [
      [loops[0], 'unit:gas_valve'],
      [loops[1], 'unit:oil_valve'],
    ] as const) {
      const [reads, moves] = must(l).signals;
      expect(must(l).signals.map((s) => s.id)).toEqual([`${must(l).name} reads`, `${must(l).name} moves`]);
      expect(crosses(box('unit:drum'), must(reads?.points[0]))).toBe(true);
      expect(crosses(square(must(l)), must(reads?.points.at(-1)))).toBe(true);
      expect(crosses(square(must(l)), must(moves?.points[0]))).toBe(true);
      expect(crosses(box(valve), must(moves?.points.at(-1)))).toBe(true);
      // The two leave its circle at different places.
      expect(reads?.points.at(-1)).not.toEqual(moves?.points[0]);
    }
    // No two leave the drum at one place, as if they read one tapping.
    const leaves = loops.map((l) => JSON.stringify(l.signals[0]?.points[0]));
    expect(new Set(leaves).size).toBe(2);
  });
  it('are put the same way each time, and move no block or stream', () => {
    const before = JSON.stringify({ dr, lines });
    expect(loopsOf(dr, lines, must(separator.controllers))).toEqual(loops);
    expect(JSON.stringify({ dr, lines })).toBe(before);
    expect(loopsOf(dr, lines, [])).toEqual([]);
  });
  it('have their names clear of everything, and are inside the drawing’s bounds', () => {
    const names = namesOf(dr, lines, untoldOf(dr), loops);
    const boxes: Box[] = [
      ...[...names.units].map(([id, l]) => textBox(l, id.length - 5)),
      ...[...names.streams].map(([id, l]) => textBox(l, id.length)),
      ...[...names.loops].map(([id, l]) => textBox(l, id.length)),
      ...loops.map((l) => ({
        x: l.x * 8 - loopRadius,
        y: l.y * 8 - loopRadius,
        w: 2 * loopRadius,
        h: 2 * loopRadius,
      })),
      ...dr.nodes.map((n) => ({ x: n.x * 8, y: n.y * 8, w: n.d.w * 8, h: n.d.h * 8 })),
    ];
    boxes.forEach((a, i) => {
      for (const b of boxes.slice(i + 1)) expect(overlapping(a, b)).toBe(false);
    });
    const all = boundsOf(dr, lines, loops);
    for (const l of loops)
      for (const c of [...cellsOf(must(l.signals[0]).points), { x: l.x - 2, y: l.y - 2 }, { x: l.x + 2, y: l.y + 2 }])
        expect(crosses(all, c)).toBe(true);
    expect(boundsOf(dr, lines)).toEqual(boundsOf(dr, lines, []));
    const lone = (name: string, x: number, y: number): Loop => ({ name, letters: 'XC', x, y, signals: [] });
    expect(boundsOf(dr, lines, [lone('a', -20, -30), lone('b', 100, 90)])).toEqual({ x: -22, y: -32, w: 124, h: 124 });
    // A stream's name keeps off a controller's: one put where the stream's would be moves it.
    const was = must(namesOf(dr, lines).streams.get('oil'));
    let moved = 0;
    for (let x = -16; x <= 16; x++)
      for (let y = -8; y <= 8; y++) {
        const by = lone('level', was.x / 8 + x, was.y / 8 + y);
        const now = namesOf(dr, lines, new Set(), [by]);
        const [own, its] = [now.loops.get('level'), now.streams.get('oil')];
        if (!own || !its || !overlapping(textBox(own, 5), textBox(was, 3))) continue;
        expect(overlapping(textBox(own, 5), textBox(its, 3))).toBe(false);
        moved++;
      }
    expect(moved).toBeGreaterThan(10);
  });
  // Where each goes is held too, with its lines and its name and the drawing's bounds: a
  // change to what a place costs shows here as the places it makes. `vitest -u` writes
  // them again, to be looked at before they're kept.
  it('are clear of everything on every flowsheet, and where test/fixtures/loops.txt has them', async () => {
    const wrong: string[] = [];
    const out: string[] = [];
    let n = 0;
    const cells = (p: readonly Cell[]) => p.map((q) => `${q.x},${q.y}`).join(' ');
    const label = (l: Label | undefined) => (l ? `${l.x},${l.y} ${l.anchor}` : 'none');
    for (const [file, s] of [
      ['separator', separator] as const,
      ...Object.entries(sheets as unknown as Record<string, LoadedSheet>),
    ]) {
      if (!isLoaded(s)) continue;
      const at = await drawn(s);
      const streams = at.lines.map((l) => l.id);
      const some = s.units.slice(0, 6).map((u, i): Controller => {
        const stream = i % 2 ? streams[i % streams.length] : undefined;
        const moved = must(s.units[(i + 1) % s.units.length]);
        return {
          name: `c${i}`,
          reads: '',
          measures: i % 3 ? 'temperature' : 'level',
          streams: stream ? [stream] : [],
          units: stream ? [] : [u.name],
          moves: { key: '', table: 'unit', name: moved.name },
        };
      });
      // One to a stream, moving a feed; and the last units', reading what they move.
      const others = streams.slice(-3).map((stream, i): Controller => ({
        name: `s${i}`,
        reads: '',
        measures: 'molar_flow',
        streams: [stream],
        units: [],
        moves: { key: '', table: 'feed', name: must(s.feeds[i % s.feeds.length]) },
      }));
      const own = s.units.slice(-2).map((u, i): Controller => ({
        name: `u${i}`,
        reads: '',
        measures: i ? 'level' : 'pressure',
        streams: [],
        units: [u.name],
        moves: { key: '', table: 'unit', name: u.name },
      }));
      for (const controllers of [s.controllers ?? [], some, others, own]) {
        if (!controllers.length) continue;
        const made = loopsOf(at.dr, at.lines, controllers);
        n += made.length;
        for (const l of made)
          if (l.signals.length !== 2) wrong.push(`${file}: ${l.name} has ${l.signals.length} lines`);
        wrong.push(...faults(at.dr, at.lines, made).map((w) => `${file}: ${w}`));
        const names = namesOf(at.dr, at.lines, untoldOf(at.dr), made);
        const b = boundsOf(at.dr, at.lines, made);
        out.push(`# ${file}: ${b.x},${b.y} ${b.w}x${b.h}`);
        for (const [id, l] of [...names.units, ...names.streams]) out.push(`${id} name ${label(l)}`);
        for (const l of made)
          out.push(`${l.name} ${l.letters} ${l.x},${l.y} name ${label(names.loops.get(l.name))}`, ...l.signals.map((x) => `  ${x.id} ${cells(x.points)}`)); // prettier-ignore
      }
    }
    expect(wrong).toEqual([]);
    expect(n).toBeGreaterThan(150);
    await expect(out.join('\n') + '\n').toMatchFileSnapshot('fixtures/loops.txt');
  }, 120_000);
  it('have a circle still where what they read or move isn’t drawn', () => {
    const odd = (over: Partial<Controller>): Controller => ({
      name: 'x',
      reads: '',
      measures: '',
      streams: [],
      units: [],
      moves: { key: '', table: 'unit', name: 'gone' },
      ...over,
    });
    const [none] = loopsOf(dr, lines, [odd({})]);
    expect(none?.signals).toEqual([]);
    // Just above the drawing's corner, with nothing to be near.
    expect([none?.x, none?.y]).toEqual([0, -4]);
    expect(none?.letters).toBe('XC');
    const [feed] = loopsOf(dr, lines, [odd({ moves: { key: 'feed.feed.flow', table: 'feed', name: 'feed' } })]);
    expect(feed?.signals.map((s) => s.id)).toEqual(['x moves']);
    expect(crosses(boxOf(must(dr.nodes.find((n) => n.id === 'feed:feed'))), must(feed?.signals[0]?.points.at(-1)))).toBe(true); // prettier-ignore
    const [reads] = loopsOf(dr, lines, [odd({ units: ['drum'] })]);
    expect(reads?.signals.map((s) => s.id)).toEqual(['x reads']);
  });
  it('share a place on a block only when it has no more', () => {
    const many = Array.from({ length: 9 }, (_, i): Controller => ({
      name: `n${i}`,
      reads: '',
      measures: '',
      streams: [],
      units: [],
      moves: { key: '', table: 'unit', name: 'gas_valve' },
    }));
    const ends = loopsOf(dr, lines, many).map((l) => must(must(l.signals[0]).points.at(-1)));
    // As near the valve as they can be, wherever the drawing's corner is.
    const first = must(loopsOf(dr, lines, many)[0]);
    const by = must(dr.nodes.find((n) => n.id === 'unit:gas_valve'));
    expect(Math.abs(first.x - by.x - 2) + Math.abs(first.y - by.y - 1)).toBeLessThanOrEqual(6);
    // Its top and its foot have three places each: its ports are the middles of its sides.
    expect(new Set(ends.slice(0, 6).map((c) => JSON.stringify(c))).size).toBe(6);
    expect(ends).toHaveLength(9);
    const valve = boxOf(must(dr.nodes.find((n) => n.id === 'unit:gas_valve')));
    for (const c of ends) expect(crosses(valve, c)).toBe(true);
  });
  it('read a feed that nothing takes yet at its tag', async () => {
    const alone = { ...separator, feeds: [...separator.feeds, 'spare'] };
    const at = await drawn(alone);
    const [l] = loopsOf(at.dr, at.lines, [
      { name: 'x', reads: 'spare.T', measures: 'temperature', streams: ['spare'], units: [], moves: { key: '', table: 'unit', name: 'drum' } },
    ]); // prettier-ignore
    const tag = boxOf(must(at.dr.nodes.find((n) => n.id === 'feed:spare')));
    const from = must(must(l).signals[0]).points[0];
    expect(must(l).signals.map((s) => s.id)).toEqual(['x reads', 'x moves']);
    expect(crosses(tag, must(from)) && [tag.y, tag.y + tag.h].includes(must(from).y)).toBe(true);
  });
  it('are lettered by what they measure', () => {
    const of: [string, string, string][] = [
      ['temperature', '', 'TC'],
      ['pressure_difference', '', 'PC'],
      ['level', '', 'LC'],
      ['temperature_difference', '', 'TC'],
      ['pressure', '', 'PC'],
      ['molar_flow', '', 'FC'],
      ['mass_flow', '', 'FC'],
      ['volume_flow', '', 'FC'],
      ['mole_fraction', '', 'AC'],
      ['mass_fraction', '', 'AC'],
      ['fraction', '', 'AC'],
      ['', 'gas.y[CH4]*2', 'XC'],
      ['', "gas.y[CH4]", 'AC'],
      ['', 'gas.vapour_fraction', 'XC'],
      ['power', 'heater.duty', 'XC'],
    ]; // prettier-ignore
    for (const [measures, reads, letters] of of) expect(lettersOf(measures, reads)).toBe(letters);
    expect(loopSymbol()).toEqual({
      type: 'controller',
      w: 4,
      h: 4,
      shapes: [{ kind: 'circle', cx: 16, cy: 16, r: 13 }],
      ports: [],
      label: { x: 16, y: 44, anchor: 'middle' },
      flip: 'none',
    });
  });
});
