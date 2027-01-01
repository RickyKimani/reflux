// A flowsheet drawn as the application draws it, by the application's own code
// (ui/src/lib), which Node runs as it is: TypeScript with its types left out.
import fs from 'node:fs';
import { registerHooks } from 'node:module';
import { pathToFileURL } from 'node:url';
import { file } from './source.mjs';
import { esc } from './text.mjs';

// That code names its files without `.ts`, as Vite wants them.
registerHooks({
  resolve(name, context, next) {
    const ours = /^\.\.?\//.test(name) && !/\.\w+$/.test(name) && context.parentURL?.includes('/ui/src/lib/');
    return next(ours ? `${name}.ts` : name, context);
  },
});
const lib = (name) => import(pathToFileURL(file(`ui/src/lib/${name}.ts`)));
const { sketchOf, headOf } = await lib('sketch');
const { drawingOf, linesOf, namesOf, boundsOf, pathOfLine } = await lib('diagram');
const { cell, letterAt, mirrorOf } = await lib('symbols');

/** Every example, with its flowsheet and each stream's phase, as reflux wrote them. */
export const examples = JSON.parse(fs.readFileSync(file('ui/src/lib/examples.json'), 'utf8'));

function symbol({ d, x, y, kind }) {
  const [w, h] = [d.w * cell, d.h * cell];
  let shapes = '';
  let letters = '';
  for (const s of d.shapes) {
    const dashed = s.dashed ? ' dashed' : '';
    if (s.kind === 'path') shapes += `<path d="${s.d}" class="${s.closed ? 'outline' : 'line'}${dashed}"/>`;
    else if (s.kind === 'circle') shapes += `<circle cx="${s.cx}" cy="${s.cy}" r="${s.r}" class="outline"/>`;
    else if (s.kind === 'rect')
      shapes += `<rect x="${s.x}" y="${s.y}" width="${s.w}" height="${s.h}" rx="${s.r}" class="outline"/>`;
    else {
      const p = letterAt(d.flip, w, h, s.x, s.y);
      letters += `<text x="${p.x}" y="${p.y}" class="letter">${esc(s.text)}</text>`;
    }
  }
  const mirror = mirrorOf(d.flip, w, h);
  return `<g class="${kind}" transform="translate(${x * cell},${y * cell})"><g${mirror ? ` transform="${mirror}"` : ''}>${shapes}</g>${letters}</g>`;
}

const line = (id, d, head, phase, more = '') =>
  `<g class="stream ${phase}"${more}><path d="${d}"/>${phase === 'both' ? `<path class="over" d="${d}"/>` : ''}<path class="head" d="${head}"/></g>`;

/** Small, for a list of flowsheets: no names but where there's room for them. */
export function small(sheet, phases) {
  const s = sketchOf(sheet);
  const lines = s.lines.map((l) => line(l.id, l.d, l.head, phases[l.id] ?? 'unknown')).join('');
  const names = s.names.map(
    (n) => `<text class="tag" x="${n.x}" y="${n.y}" text-anchor="${n.anchor}">${esc(n.text)}</text>`,
  );
  return `<svg class="pfd" viewBox="${s.x} ${s.y} ${s.w} ${s.h}" style="max-width:${Math.round(s.w)}px" aria-hidden="true">${lines}${s.nodes.map(symbol).join('')}${names.join('')}</svg>`;
}

/** Whole, with every name. Each stream can be pointed at, and names its row in the table. */
export function whole(sheet, phases, title) {
  const dr = drawingOf(sheet);
  const lines = linesOf(dr);
  const names = namesOf(dr, lines);
  const box = boundsOf(dr, lines);
  const room = 26;
  const [x, y, w, h] = [box.x * cell - room, box.y * cell - room, box.w * cell + 2 * room, box.h * cell + 2 * room];
  const tag = (at, text, more = '') =>
    `<text class="tag${more}" x="${at.x}" y="${at.y}" text-anchor="${at.anchor}">${esc(text)}</text>`;
  const drawn = lines.map((l) => {
    const d = pathOfLine(l.points);
    const at = names.streams.get(l.id);
    return `<g class="flow" data-stream="${esc(l.id)}"><path class="near" d="${d}"/>${line(l.id, d, headOf(l.points, 7), phases[l.id] ?? 'unknown')}${at ? tag(at, l.id) : ''}</g>`;
  });
  const own = dr.nodes
    .filter((n) => n.kind === 'unit')
    .map((n) => tag(names.units.get(n.id), n.name, ' unit'))
    .join('');
  // A feed's or product's own name goes by its end, where its line has none.
  const ends = dr.nodes
    .filter((n) => n.kind !== 'unit' && !names.streams.has(n.name))
    .map((n) => tag({ x: n.x * cell + n.d.label.x, y: n.y * cell + n.d.label.y, anchor: n.d.label.anchor }, n.name))
    .join('');
  return `<svg class="pfd whole" viewBox="${x} ${y} ${w} ${h}" style="width:${w}px" role="img" aria-label="${esc(title)}">${drawn.join('')}${dr.nodes.map(symbol).join('')}${own}${ends}</svg>`;
}
