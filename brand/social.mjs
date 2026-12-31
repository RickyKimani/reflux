// Draws social.png, the picture shown with a link to reflux's repository, 1280 by 640:
//
//     node brand/social.mjs
//
// The flowsheet is examples/natural-gas.toml, drawn by the application's own code
// (ui/src/lib/sketch.ts) with its streams in the colours of their phases, as they were
// solved. It borrows vite, playwright-core and the fonts from ui/node_modules (run
// `pnpm install` in ui/ first) and draws with Edge on Windows, Chrome elsewhere.
import { createRequire } from 'node:module';
import { mkdtempSync, readFileSync, rmSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const ui = join(here, '../ui');
const require = createRequire(join(ui, 'package.json'));
const { chromium } = require('playwright-core');
const { createServer } = await import(pathToFileURL(join(ui, 'node_modules/vite/dist/node/index.js')).href);

const example = 'natural-gas.toml';
const words = 'An open-source simulator for chemical processes';
const [wide, high] = [1280, 640]; // GitHub's own size for it

// ---- the application's dark theme: ui/src/tokens.css

const ground = '#1b1d21'; // --bg
const grid = '#23262b'; // --grid-minor
const ink = '#d9dce0'; // --ink
const quiet = '#aeb4bc'; // --text-2
const vapour = '#f08c4a';
const liquid = '#4cc4c8';
const paper = '#e6e8eb'; // --text

// ---- the flowsheet, as Sketch.svelte and Symbol.svelte draw one

const cache = mkdtempSync(join(tmpdir(), 'reflux-social-')); // vite's, kept out of ui/'s own
const vite = await createServer({
  root: ui,
  cacheDir: cache,
  configFile: false,
  logLevel: 'error',
  server: { middlewareMode: true, hmr: false, ws: false },
  optimizeDeps: { noDiscovery: true },
});
const lib = (name) => vite.ssrLoadModule(`/src/lib/${name}.ts`);
const { sketchOf } = await lib('sketch');
const { drawingOf, noPlaces, placedWhole } = await lib('diagram');
const { autoLayout } = await lib('layout');
const { cell, letterAt, mirrorOf } = await lib('symbols');

const { sheet, phases } = JSON.parse(readFileSync(join(ui, 'src/lib/examples.json'), 'utf8')).find(
  (e) => e.file === example,
);
const drawn = sketchOf(sheet, placedWhole(sheet) ? noPlaces : await autoLayout(drawingOf(sheet)));
await vite.close();
rmSync(cache, { recursive: true, force: true });

const shapes = {
  path: (s) =>
    `<path class="${s.closed ? 'outline' : 'line'}"${s.dashed ? ' stroke-dasharray="5 4"' : ''} d="${s.d}"/>`,
  circle: (s) => `<circle class="outline" cx="${s.cx}" cy="${s.cy}" r="${s.r}"/>`,
  rect: (s) => `<rect class="outline" x="${s.x}" y="${s.y}" width="${s.w}" height="${s.h}" rx="${s.r}"/>`,
  letter: () => '', // drawn after, since it's never mirrored
};
const block = ({ x, y, kind, name, d }) => {
  const [w, h] = [d.w * cell, d.h * cell];
  const letters = d.shapes
    .filter((s) => s.kind === 'letter')
    .map((s) => ({ ...letterAt(d.flip, w, h, s.x, s.y), text: s.text }))
    .map((s) => `<text class="letter" x="${s.x}" y="${s.y}">${s.text}</text>`);
  // A feed's name and a product's are inside their marks; a unit's would be too small to read.
  const tag = `<text class="tag" x="${d.label.x}" y="${d.label.y}" text-anchor="${d.label.anchor}">${name}</text>`;
  return (
    `<g class="${kind}" transform="translate(${x * cell},${y * cell})">` +
    `<g transform="${mirrorOf(d.flip, w, h)}">${d.shapes.map((s) => shapes[s.kind](s)).join('')}</g>` +
    `${letters.join('')}${kind === 'unit' ? '' : tag}</g>`
  );
};
const line = ({ id, d, head }) =>
  `<path class="stream ${phases[id]}" d="${d}"/>` +
  (phases[id] === 'both' ? `<path class="stream over" d="${d}"/>` : '') +
  `<path class="head ${phases[id]}" d="${head}"/>`;
const flowsheet =
  `<svg viewBox="${drawn.x} ${drawn.y} ${drawn.w} ${drawn.h}">` +
  `${drawn.lines.map(line).join('')}${drawn.nodes.map(block).join('')}</svg>`;

// ---- the picture

const plex = readFileSync(
  join(ui, 'node_modules/@fontsource/ibm-plex-sans/files/ibm-plex-sans-latin-400-normal.woff2'),
);
const logo = readFileSync(join(here, 'logo/svg/reflux-horizontal-on-dark.svg'), 'utf8');
const html = `<!doctype html><meta charset="utf-8"><style>
  @font-face { font-family: Plex; src: url(data:font/woff2;base64,${plex.toString('base64')}); }
  * { box-sizing: border-box; margin: 0; }
  body { position: relative; width: ${wide}px; height: ${high}px; overflow: hidden; background: ${ground}; color: ${paper}; }
  .logo { position: absolute; left: 54px; top: 42px; }
  .logo svg { display: block; height: 180px; width: auto; }
  p { position: absolute; left: 716px; top: 122px; width: 520px; font: 40px/50px Plex; }
  .paper { position: absolute; inset: 268px 0 0; border-top: 2px solid ${grid};
    background: repeating-linear-gradient(90deg, ${grid} 0 1px, transparent 1px 32px),
      repeating-linear-gradient(${grid} 0 1px, transparent 1px 32px); }
  .paper svg { position: absolute; left: 64px; top: 30px; width: ${wide - 128}px; height: 304px; }
  .paper * { vector-effect: non-scaling-stroke; }
  .outline { fill: ${ground}; stroke: ${ink}; stroke-width: 3.5; stroke-linejoin: round; }
  .line { fill: none; stroke: ${ink}; stroke-width: 3; }
  .feed .outline, .product .outline { stroke: ${quiet}; }
  .stream { fill: none; stroke: ${quiet}; stroke-width: 4.5; stroke-linejoin: round; }
  .stream.vapour, .stream.both { stroke: ${vapour}; }
  .stream.liquid, .stream.over { stroke: ${liquid}; }
  .stream.over { stroke-dasharray: 11 11; }
  .head { fill: ${quiet}; }
  .head.vapour { fill: ${vapour}; }
  .head.liquid, .head.both { fill: ${liquid}; }
  .tag { font: 11px Plex; fill: ${ink}; }
  .letter { font: 14px Plex; fill: ${ink}; text-anchor: middle; }
</style><div class="logo">${logo}</div><p>${words}</p><div class="paper">${flowsheet}</div>`;

const browser = await chromium.launch({ channel: process.platform === 'win32' ? 'msedge' : 'chrome', headless: true });
const page = await browser.newPage({ viewport: { width: wide, height: high } });
await page.setContent(html);
await page.evaluate(() => document.fonts.ready);
const out = join(here, 'social.png');
await page.screenshot({ path: out });
await browser.close();
console.log(`social.png: ${wide} × ${high}, ${Math.round(statSync(out).size / 1024)} KB`);
process.exit(0); // vite's own watchers may still be open
