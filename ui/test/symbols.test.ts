import { describe, expect, it } from 'vitest';
import {
  cell,
  flipped,
  found,
  letterAt,
  mirrorOf,
  palette,
  paletteName,
  symbolOf,
  symbolSvg,
  tagOf,
  typeNames,
  typicalPorts,
  type Drawn,
  type Shape,
} from '../src/lib/symbols';
import sheets from './fixtures/sheets.json';
import type { Sheet } from '../src/lib/diagram';

// The 19 unit types' symbols (M14 step 11, criterion 6), each held on its
// outline: every port at a whole cell on the side it says, apart from every
// other, in the order given; mirrored when flipped; the sheet held to
// test/fixtures/symbols.svg.

const types = palette.flatMap((g) => g.types);

/** A drawing's faults: a port off the grid, off its side, on another's cell; a name missing or out of order. */
function faults(d: Drawn, ins: string[], outs: string[]): string[] {
  const out: string[] = [];
  const seen = new Set<string>();
  for (const p of d.ports) {
    if (!Number.isInteger(p.x) || !Number.isInteger(p.y)) out.push(`${p.name} off the grid`);
    const on = { left: p.x === 0, right: p.x === d.w, top: p.y === 0, bottom: p.y === d.h }[p.side];
    if (!on) out.push(`${p.name} not on its ${p.side} side (${p.x},${p.y} in ${d.w}×${d.h})`);
    if (p.x < 0 || p.x > d.w || p.y < 0 || p.y > d.h) out.push(`${p.name} outside`);
    // A port on a corner would be on two sides: a stream there leaves ambiguously.
    if ((p.x === 0 || p.x === d.w) && (p.y === 0 || p.y === d.h)) out.push(`${p.name} on a corner`);
    const k = `${p.x},${p.y}`;
    if (seen.has(k)) out.push(`${p.name} on another port's cell`);
    seen.add(k);
  }
  expect(d.ports.map((p) => p.name)).toEqual([...ins, ...outs]);
  expect(d.ports.map((p) => p.dir)).toEqual([...ins.map(() => 'in'), ...outs.map(() => 'out')]);
  if (!Number.isInteger(d.w) || !Number.isInteger(d.h) || d.w < 1 || d.h < 1) out.push(`size ${d.w}×${d.h}`);
  return out;
}

const many = (base: string, n: number) => Array.from({ length: n }, (_, i) => `${base}${i + 1}`);

describe('the symbols', () => {
  it('are the unit types, each once in the palette, each named', () => {
    expect(types.length).toBe(20);
    expect(new Set(types).size).toBe(20);
    for (const t of types) {
      expect(typeNames[t], t).toBeTruthy();
      expect(typicalPorts[t], t).toBeTruthy();
    }
    expect(Object.keys(typeNames).sort()).toEqual([...types].sort());
    expect(palette.map((g) => g.group)).toEqual([
      'Mixing and splitting',
      'Heat transfer',
      'Pressure change',
      'Separation and storage',
      'Reactors',
      'Columns',
      'Your own',
    ]);
    // Unflipped unless asked.
    expect(symbolOf('heater', ['in'], ['out']).flip).toBe('none');
  });

  it('are found in the palette by name, by group and by what else they are called', async () => {
    const of = (q: string) => found(q).flatMap((g) => g.types);
    expect(found('')).toEqual([
      { group: 'Streams', types: ['feed'] },
      ...palette,
      { group: 'Control', types: ['controller'] },
    ]);
    expect(of('pid')).toEqual(['controller']);
    expect(paletteName('controller')).toBe('Controller');
    expect(found('  ')).toEqual(found(''));
    expect(found(' pump  liquid ')).toEqual(found('pump liquid'));
    expect(of('turbine')).toEqual(['expander']);
    expect(of('COOLER')).toEqual(['heater']);
    expect(of('heat shell')).toEqual(['heat_exchanger']);
    // A group's name gives the whole of it, and only it.
    expect(found('reactors')).toEqual([palette.find((g) => g.group === 'Reactors')]);
    expect(of('feed')).toContain('feed');
    expect(of('purge')).toEqual(['splitter']);
    expect(of('knock-out')).toEqual(['flash_drum']);
    // Every word a type is looked for by, and what each finds.
    const looked =
      'source inlet stream mix tee join combine split purge recycle divide heat cool boiler condenser furnace ' +
      'exchange shell tube recuperator throttle letdown let down pressure liquid compress blower fan gas expand ' +
      'turboexpander power turbine separator vessel knockout vapour three phase settler splitter membrane separation ' +
      'reaction reformer minimisation stirred tank reactor kinetic plug flow tubular packed bed catalyst distillation ' +
      'tower absorber stripper rectifier fenske underwood gilliland custom script own class';
    await expect(
      looked
        .split(' ')
        .map((w) => `${w}: ${of(w).join(', ')}\n`)
        .join(''),
    ).toMatchFileSnapshot('fixtures/palette_words.txt');
    // Every word is looked for: nothing is both.
    expect(found('pump reactors')).toEqual([]);
    expect(found('zzz')).toEqual([]);
    // A word is in one of them, not across two run together.
    expect(found('pumppump')).toEqual([]);
    expect([paletteName('feed'), paletteName('expander'), paletteName('valve'), paletteName('new')]).toEqual([
      'Feed',
      'Expander, turbine',
      'Valve',
      'new',
    ]);
  });

  it.each(types)('%s: every port at a whole cell on its side, apart, in order', (t) => {
    const [ins, outs] = typicalPorts[t] as [string[], string[]];
    expect(faults(symbolOf(t, ins, outs), ins, outs)).toEqual([]);
    // Flipped each way: mirrored, the same ports on the mirrored sides, the
    // name beside or below as it was (mirrored left to right only).
    const d = symbolOf(t, ins, outs);
    const across = { left: 'right', right: 'left', top: 'top', bottom: 'bottom' } as const;
    const down = { left: 'left', right: 'right', top: 'bottom', bottom: 'top' } as const;
    for (const flip of ['horizontal', 'vertical', 'both'] as const) {
      const f = symbolOf(t, ins, outs, flip);
      const h = flip !== 'vertical';
      const v = flip !== 'horizontal';
      expect(faults(f, ins, outs), flip).toEqual([]);
      expect([f.w, f.h, f.flip]).toEqual([d.w, d.h, flip]);
      d.ports.forEach((p, i) => {
        const q = f.ports[i];
        expect([q?.x, q?.y], `${flip} ${p.name}`).toEqual([h ? d.w - p.x : p.x, v ? d.h - p.y : p.y]);
        expect(q?.side).toBe(v ? down[h ? across[p.side] : p.side] : h ? across[p.side] : p.side);
      });
      expect(f.label.y).toBe(d.label.y);
      expect(f.label.x).toBe(h ? d.w * cell - d.label.x : d.label.x);
      if (h) expect(f.label.anchor).toBe(d.label.anchor === 'start' ? 'end' : d.label.anchor);
    }
  });

  it('turn a flip over one way at a time: twice is none', () => {
    const all = ['none', 'horizontal', 'vertical', 'both'] as const;
    expect(all.map((f) => flipped(f, 'horizontal'))).toEqual(['horizontal', 'none', 'both', 'vertical']);
    expect(all.map((f) => flipped(f, 'vertical'))).toEqual(['vertical', 'both', 'none', 'horizontal']);
    for (const f of all) for (const a of ['horizontal', 'vertical'] as const) expect(flipped(flipped(f, a), a)).toBe(f);
  });

  it('mirror the shapes, never a letter: its centre goes where the mirror takes it', () => {
    expect(mirrorOf('none', 40, 24)).toBe(undefined);
    expect(mirrorOf('horizontal', 40, 24)).toBe('translate(40,0) scale(-1,1)');
    expect(mirrorOf('vertical', 40, 24)).toBe('translate(0,24) scale(1,-1)');
    expect(mirrorOf('both', 40, 24)).toBe('translate(40,24) scale(-1,-1)');
    // A letter's baseline is 5 px below its centre: the centre mirrors.
    expect(letterAt('none', 40, 24, 10, 17)).toEqual({ x: 10, y: 17 });
    expect(letterAt('horizontal', 40, 24, 10, 17)).toEqual({ x: 30, y: 17 });
    expect(letterAt('vertical', 40, 24, 10, 20)).toEqual({ x: 10, y: 14 });
    expect(letterAt('both', 40, 24, 10, 20)).toEqual({ x: 30, y: 14 });
    // A reactor's letter (X), centred, stays where it was, turned any way.
    const cstr = symbolOf('conversion_reactor', ['in'], ['out']);
    const l = cstr.shapes.find((s) => s.kind === 'letter') as { x: number; y: number };
    for (const f of ['vertical', 'both'] as const)
      expect(letterAt(f, cstr.w * cell, cstr.h * cell, l.x, l.y).y).toBe(l.y);
  });

  it("grow with their ports: mixers' inlets, splitters' outlets, drums', boxes', reactors' and columns'", () => {
    // Up to 18 a side: past every symbol's least size, so each grows to keep its ports a cell apart.
    for (let n = 1; n <= 18; n++) {
      for (const [t, ins, outs] of [
        ['mixer', many('in', n), ['out']],
        ['splitter', ['in'], many('out', n)],
        ['flash_drum', many('in', n), ['vapour', 'liquid']],
        ['decanter', many('in', n), ['vapour', 'light', 'heavy']],
        // Boxes grow by their busier side alone: many in and one out, one in and many out.
        ...['python', 'component_separator', 'a_type_of_ones_own'].flatMap((b) => [
          [b, many('in', n), many('out', n)],
          [b, many('in', n), ['out']],
          [b, ['in'], many('out', n)],
        ]),
        ...['conversion_reactor', 'equilibrium_reactor', 'gibbs_reactor', 'cstr'].flatMap((r) => [
          [r, many('in', n), ['out']],
          [r, ['in'], many('out', n)],
        ]),
        ['column', many('feed', n), ['distillate', ...many('draw', n), 'bottoms']],
        ['column', many('feed', n), ['vapour', 'distillate', 'bottoms']],
        ['shortcut_column', many('feed', n), ['distillate', ...many('draw', n), 'bottoms']],
      ] as [string, string[], string[]][]) {
        expect(faults(symbolOf(t, ins, outs), ins, outs), `${t} with ${ins.length} in, ${outs.length} out`).toEqual([]);
      }
    }
    expect(symbolOf('mixer', many('in', 7), ['out']).h).toBeGreaterThanOrEqual(8);
    expect([1, 3, 4, 6].map((n) => symbolOf('tank', many('in', n), ['out']).h)).toEqual([6, 6, 8, 10]);
  });

  it('draw every unit of every testdata flowsheet with its own ports', () => {
    for (const [name, s] of Object.entries(sheets as unknown as Record<string, Sheet>))
      for (const u of s.units ?? []) {
        const ins = u.ports.filter((p) => p.dir === 'in').map((p) => p.name);
        const outs = u.ports.filter((p) => p.dir === 'out').map((p) => p.name);
        expect(faults(symbolOf(u.type, ins, outs), ins, outs), `${name}: ${u.name}`).toEqual([]);
      }
  });

  it("draw a type they don't know as a plain box, its ports still placed", () => {
    const d = symbolOf('mystery', ['a', 'b'], ['c']);
    expect(faults(d, ['a', 'b'], ['c'])).toEqual([]);
  });

  it('tag a feed with its port on the right and a product on the left, as wide as its name', () => {
    const f = tagOf('feed', 'feed');
    expect(f.ports).toEqual([{ name: 'feed', dir: 'out', x: f.w, y: 1, side: 'right' }]);
    const p = tagOf('product', 'product');
    expect(p.ports).toEqual([{ name: 'product', dir: 'in', x: 0, y: 1, side: 'left' }]);
    expect(tagOf('a', 'feed').w).toBe(6);
    expect(tagOf('a very long stream name indeed', 'feed').w).toBe(16);
    expect(tagOf('flash gas', 'product').w).toBe(Math.ceil((9 * 6 + 18) / 8));
  });

  // Every symbol as data, held: each type with its usual ports, with two
  // more on each side, and with ports it doesn't name, in each flip: its
  // size, label, every port's side and cell, every shape. The sheet below
  // shows them; this holds what the sheet doesn't draw (ports, the grown
  // and the unusual). Grown and unnamed give a type with fixed ports (an
  // exchanger's four, a decanter's three outlets) ports the service never
  // sends, to hold its fallback, where two may share a cell. `vitest -u`
  // writes it again, to be looked at first.
  it('as data, every type grown and flipped, held to test/fixtures/symbols.txt', async () => {
    const shape = (x: Shape): string =>
      x.kind === 'path'
        ? `path${x.closed ? ' closed' : ''}${x.dashed ? ' dashed' : ''} ${x.d}`
        : x.kind === 'circle'
          ? `circle ${x.cx},${x.cy} r${x.r}`
          : x.kind === 'rect'
            ? `rect ${x.x},${x.y} ${x.w}x${x.h} r${x.r}`
            : `letter ${x.text} ${x.x},${x.y}`;
    const out: string[] = [];
    for (const t of [...types, 'unknown_type']) {
      const [ins, outs] = typicalPorts[t] ?? [['in'], ['out']];
      const ways: [string, string[], string[]][] = [
        ['usual', ins, outs],
        ['grown', [...ins, 'in8', 'in9'], [...outs, 'out8', 'out9']],
        ['unnamed', ['x'], ['y', 'z']],
      ];
      for (const [way, i, o] of ways)
        for (const flip of ['none', 'horizontal', 'vertical', 'both'] as const) {
          const d = symbolOf(t, i, o, flip);
          out.push(`# ${t} ${way} [${i.join(' ')}] -> [${o.join(' ')}] ${flip}`);
          out.push(`size ${d.w}x${d.h} label ${d.label.x},${d.label.y} ${d.label.anchor}`);
          for (const q of d.ports) out.push(`port ${q.name} ${q.dir} ${q.side} ${q.x},${q.y}`);
          for (const x of d.shapes) out.push(shape(x));
        }
    }
    for (const [name, k] of [
      ['feed', 'feed'],
      ['flash gas', 'product'],
    ] as const) {
      const d = tagOf(name, k);
      out.push(`# ${k} ${name}`, `size ${d.w}x${d.h} label ${d.label.x},${d.label.y} ${d.label.anchor}`);
      for (const q of d.ports) out.push(`port ${q.name} ${q.dir} ${q.side} ${q.x},${q.y}`);
      for (const x of d.shapes) out.push(shape(x));
    }
    await expect(out.join('\n') + '\n').toMatchFileSnapshot('fixtures/symbols.txt');
  });

  it('as one sheet, held to test/fixtures/symbols.svg', async () => {
    let y = 2;
    const parts: string[] = [];
    for (const t of types) {
      const [ins, outs] = typicalPorts[t] as [string[], string[]];
      for (const [k, flip] of (['none', 'horizontal', 'vertical', 'both'] as const).entries()) {
        const d = symbolOf(t, ins, outs, flip);
        parts.push(
          `<!-- ${t}${flip === 'none' ? '' : `, flipped ${flip}`} -->`,
          symbolSvg(d, (2 + 22 * k) * cell, y * cell),
        );
      }
      y += symbolOf(t, ins, outs).h + 4;
    }
    for (const [i, k] of (['feed', 'product'] as const).entries())
      parts.push(symbolSvg(tagOf(k, k), (2 + 22 * i) * cell, y * cell));
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${92 * cell}" height="${(y + 4) * cell}">\n${parts.join('\n')}\n</svg>\n`;
    await expect(svg).toMatchFileSnapshot('fixtures/symbols.svg');
  });
});
