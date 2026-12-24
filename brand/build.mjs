// Writes every file of reflux's logo kit from mark.mjs's drawing:
//
//     node brand/build.mjs
//
// It borrows playwright-core and pngjs from ui/node_modules (run `pnpm
// install` in ui/ first) and draws with Edge on Windows, Chrome elsewhere.
import { createRequire } from 'node:module';
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { fitted, full, mark, n, onTile, side, small, thinner } from './mark.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const require = createRequire(join(here, '../ui/package.json'));
const { chromium } = require('playwright-core');
const { PNG } = require('pngjs');

// ---- the palette: ui/src/tokens.css's --liquid, --text and --bg

const teal = '#0E6E78'; // the liquid on light, and the icon's tile
const tealLight = '#4CC3CF'; // the liquid on dark
const tealPale = '#9BE7EE'; // the liquid on the teal tile
const ink = '#16181B';
const paper = '#E6E8EB';
const black = '#000000';
const white = '#FFFFFF';

// ---- the word: IBM Plex Sans Medium's outlines (SIL OFL 1.1), 1000 to the em,
// ---- each letter 16 closer than the font sets it

const plex =
  'M187 0H78V-520H187V-417H192Q200 -443 218 -466Q235 -490 264 -505Q293 -520 335 -520H364V-415H321Q278 -415 248 -405Q218 -395 202 -377Q187 -359 187 -332ZM650 12Q576 12 522 -22Q468 -55 438 -116Q409 -177 409 -260Q409 -343 438 -404Q467 -464 520 -498Q573 -532 647 -532Q724 -532 776 -498Q827 -463 853 -404Q879 -345 879 -273V-232H523V-215Q523 -155 558 -116Q594 -78 660 -78Q708 -78 741 -99Q774 -120 796 -156L861 -93Q831 -46 776 -17Q722 12 650 12ZM649 -447Q611 -447 582 -430Q554 -412 538 -382Q523 -351 523 -311V-304H765V-314Q765 -354 751 -384Q737 -414 711 -430Q685 -447 649 -447ZM1011 0V-431H932V-520H1011V-606Q1011 -669 1044 -704Q1078 -740 1143 -740H1229V-651H1120V-520H1229V-431H1120V0ZM1489 0H1420Q1364 0 1336 -30Q1308 -59 1308 -109V-740H1417V-89H1489ZM1892 0V-86H1887Q1873 -47 1840 -18Q1806 12 1741 12Q1662 12 1617 -40Q1572 -93 1572 -189V-520H1681V-203Q1681 -143 1706 -112Q1730 -80 1780 -80Q1809 -80 1834 -90Q1860 -100 1876 -120Q1892 -140 1892 -170V-520H2001V0ZM2083 0 2266 -263 2088 -520H2214L2331 -339H2334L2453 -520H2570L2392 -264L2573 0H2447L2327 -189H2324L2199 0Z';
const word0 = { left: 78, width: 2573 - 78, x: 520, ascent: 740, below: 12 };

/** The word at scale k with its r's stem at x0 and its baseline at y0. */
function word(k, x0, y0) {
  const X = (v) => n((v - word0.left) * k + x0);
  const Y = (v) => n(v * k + y0);
  return plex.replace(/([A-Z])([^A-Z]*)/g, (_, c, args) => {
    const v = args.match(/-?\d+/g)?.map(Number) ?? [];
    if (c === 'H') return c + v.map(X).join(' ');
    if (c === 'V') return c + v.map(Y).join(' ');
    return c + v.map((a, i) => (i % 2 ? Y(a) : X(a))).join(' ');
  });
}

// ---- the drawings

const svg = (wide, high, body, title = 'reflux') => {
  const [w, h] = [Math.ceil(wide), Math.ceil(high)];
  return (
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${w} ${h}" width="${w}" height="${h}" role="img" aria-label="${title}">\n` +
    `  <title>${title}</title>\n${body.map((b) => `  ${b}\n`).join('')}</svg>\n`
  );
};
const fill = (color, d) => `<path fill="${color}" d="${d}"/>`;
/** The mark in its two colours; in one, it's a single path. */
const paint = (p, equipment, liquid) =>
  equipment === liquid
    ? [fill(equipment, p.liquid + p.equipment)]
    : [fill(liquid, p.liquid), fill(equipment, p.equipment)];

const pad = 16;
// Beside the mark the word stands on the column's foot, and its x-height is the
// reflux line's top: the line runs on into it.
const beside = (side - full.ry) / word0.x;
const apart = 40;
const layouts = {
  symbol: ([e, l, , thin]) => svg(side + 2 * pad, side + 2 * pad, paint(mark(thinner(full, thin), 1, pad, pad), e, l)),
  // for 20 to 40 pixels: thicker lines, a solid drum, one tray
  'symbol-small': ([e, l, , thin]) => svg(32, 32, paint(mark({ ...thinner(small, thin / 4), yb: 30 }), e, l)),
  wordmark: ([, , w]) => {
    const k = 0.24;
    return svg(word0.width * k + 2 * pad, (word0.ascent + word0.below) * k + 2 * pad, [
      fill(w, word(k, pad, word0.ascent * k + pad)),
    ]);
  },
  horizontal: ([e, l, w, thin]) =>
    svg(side + apart + word0.width * beside + 2 * pad, side + 2 * pad, [
      ...paint(mark(thinner(full, thin), 1, pad, pad), e, l),
      fill(w, word(beside, pad + side + apart, pad + side)),
    ]),
  stacked: ([e, l, w, thin]) => {
    const k = 0.12;
    const width = word0.width * k + 2 * pad;
    const foot = pad + side + 40 + word0.ascent * k;
    return svg(width, foot + word0.below * k + pad, [
      ...paint(mark(thinner(full, thin), 1, (width - side) / 2, pad), e, l),
      fill(w, word(k, pad, foot)),
    ]);
  },
};
// the equipment, the liquid, the word, and what comes off every edge
const versions = {
  'on-light': [ink, teal, ink, 0],
  'on-dark': [paper, tealLight, paper, 0.25],
  black: [black, black, black, 0],
  white: [white, white, white, 0.25],
};

// ---- the icon: the mark in white on a teal tile, the column running off its foot

const corner = (size) => (size <= 24 ? size / 8 : size / 5);
const tile = (size, radius, p) =>
  svg(size, size, [
    `<rect width="${size}" height="${size}" rx="${n(radius)}" fill="${teal}"/>`,
    ...paint(p, white, tealPale),
  ]);
const icon = (size = 256) => tile(size, corner(size), onTile(size, corner(size)));
/** A tile with no corners, for a system that cuts its own; the mark takes `share` of its width. */
const bleed = (size, share) => tile(size, 0, mark({ ...fitted(size, share), yb: size }));

// ---- files

function write(path, data) {
  const to = join(here, path);
  mkdirSync(dirname(to), { recursive: true });
  writeFileSync(to, data);
}

/** Windows' icon: each size as a bitmap, 256 as a PNG, which is how the format has it. */
function ico(images) {
  const blobs = images.map(([size, png]) => {
    if (size === 256) return png;
    const { data } = PNG.sync.read(png);
    const head = Buffer.alloc(40);
    head.writeUInt32LE(40, 0);
    head.writeInt32LE(size, 4);
    head.writeInt32LE(size * 2, 8); // the picture's height and its mask's
    head.writeUInt16LE(1, 12);
    head.writeUInt16LE(32, 14);
    const pixels = Buffer.alloc(size * size * 4);
    for (let y = 0; y < size; y++)
      for (let x = 0; x < size; x++) {
        const from = ((size - 1 - y) * size + x) * 4;
        const to = (y * size + x) * 4;
        pixels[to] = data[from + 2];
        pixels[to + 1] = data[from + 1];
        pixels[to + 2] = data[from];
        pixels[to + 3] = data[from + 3];
      }
    return Buffer.concat([head, pixels, Buffer.alloc(Math.ceil(size / 32) * 4 * size)]);
  });
  const dir = Buffer.alloc(6 + 16 * images.length);
  dir.writeUInt16LE(1, 2);
  dir.writeUInt16LE(images.length, 4);
  let at = dir.length;
  images.forEach(([size], i) => {
    const e = 6 + 16 * i;
    dir[e] = dir[e + 1] = size % 256;
    dir.writeUInt16LE(1, e + 4);
    dir.writeUInt16LE(32, e + 6);
    dir.writeUInt32LE(blobs[i].length, e + 8);
    dir.writeUInt32LE(at, e + 12);
    at += blobs[i].length;
  });
  return Buffer.concat([dir, ...blobs]);
}

/** macOS's icon: PNGs, each under its size's name. */
function icns(images) {
  const parts = images.map(([type, png]) => {
    const head = Buffer.alloc(8);
    head.write(type, 0, 'latin1');
    head.writeUInt32BE(png.length + 8, 4);
    return Buffer.concat([head, png]);
  });
  const body = Buffer.concat(parts);
  const head = Buffer.alloc(8);
  head.write('icns', 0, 'latin1');
  head.writeUInt32BE(body.length + 8, 4);
  return Buffer.concat([head, body]);
}

/** A page to draw on. Edge sometimes starts and never answers, so each try has 25 seconds. */
async function open(tries = 3) {
  const launched = chromium
    .launch({ channel: process.platform === 'win32' ? 'msedge' : 'chrome', headless: true })
    .then((browser) => browser.newPage());
  const late = new Promise((done) => setTimeout(done, 25_000));
  const page = await Promise.race([launched, late]);
  if (page) return page;
  if (tries === 1) throw new Error('the browser did not start');
  console.log('the browser did not answer, trying again');
  return open(tries - 1);
}
const page = await open();
/** An SVG drawn at a width in pixels, on nothing. */
async function png(source, width) {
  const [, w, h] = source.match(/viewBox="0 0 ([\d.]+) ([\d.]+)"/).map(Number);
  const height = Math.round((width * h) / w);
  const sized = source.replace(/ width="[\d.]+" height="[\d.]+" role/, ` width="${width}" height="${height}" role`);
  const url = await page.evaluate(
    async ([text, W, H]) => {
      const image = new Image();
      image.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(text);
      await image.decode();
      const canvas = Object.assign(document.createElement('canvas'), { width: W, height: H });
      canvas.getContext('2d').drawImage(image, 0, 0, W, H);
      return canvas.toDataURL('image/png');
    },
    [sized, width, height],
  );
  return Buffer.from(url.split(',')[1], 'base64');
}

const widths = { horizontal: 1200, stacked: 800, symbol: 512, 'symbol-small': 32, wordmark: 1000 };
for (const [layout, draw] of Object.entries(layouts))
  for (const [version, colours] of Object.entries(versions)) {
    const s = draw(colours);
    write(`logo/svg/reflux-${layout}-${version}.svg`, s);
    write(`logo/png/reflux-${layout}-${version}.png`, await png(s, widths[layout]));
  }

write('icon/reflux-icon.svg', icon(256));
write('icon/reflux-icon-small.svg', icon(16));

// The application's icons, by the names ui/src-tauri/icons and ui/public have.
const at = {};
const sized = async (s) => (at[s] ??= await png(icon(s), s));
const app = {
  '32x32.png': 32,
  '64x64.png': 64,
  '128x128.png': 128,
  '128x128@2x.png': 256,
  'icon.png': 512,
  'StoreLogo.png': 50,
};
for (const s of [30, 44, 71, 89, 107, 142, 150, 284, 310]) app[`Square${s}x${s}Logo.png`] = s;
for (const [name, s] of Object.entries(app)) write(`icon/app/${name}`, await sized(s));
const windows = [];
for (const s of [16, 20, 24, 32, 40, 48, 64, 256]) windows.push([s, await sized(s)]);
write('icon/app/icon.ico', ico(windows));
const mac = [];
for (const [type, s] of [
  ['ic11', 32],
  ['ic12', 64],
  ['ic07', 128],
  ['ic13', 256],
  ['ic08', 256],
  ['ic14', 512],
  ['ic09', 512],
  ['ic10', 1024],
])
  mac.push([type, await sized(s)]);
write('icon/app/icon.icns', icns(mac));

// A web site's.
write('icon/web/favicon.svg', icon(16));
write('icon/web/favicon.ico', ico(windows.filter(([s]) => [16, 32, 48].includes(s))));
write('icon/web/apple-touch-icon.png', await png(bleed(180, 0.7), 180));
write('icon/web/icon-192.png', await sized(192));
write('icon/web/icon-512.png', await sized(512));
write('icon/web/maskable-512.png', await png(bleed(512, 0.6), 512));
write(
  'icon/web/site.webmanifest',
  JSON.stringify(
    {
      name: 'reflux',
      short_name: 'reflux',
      icons: [
        { src: '/icon-192.png', type: 'image/png', sizes: '192x192' },
        { src: '/icon-512.png', type: 'image/png', sizes: '512x512' },
        { src: '/maskable-512.png', type: 'image/png', sizes: '512x512', purpose: 'maskable' },
      ],
      theme_color: teal,
      background_color: white,
    },
    null,
    2,
  ) + '\n',
);
write(
  'icon/web/head-snippet.html',
  `<link rel="icon" href="/favicon.ico" sizes="32x32" />
<link rel="icon" href="/favicon.svg" type="image/svg+xml" />
<link rel="apple-touch-icon" href="/apple-touch-icon.png" />
<link rel="manifest" href="/site.webmanifest" />
<meta name="theme-color" content="${teal}" />
`,
);

// ---- the usage guide's two drawings

const text = (x, y, words, anchor = 'middle', size = 11, color = '#4B5159') =>
  `<text x="${n(x)}" y="${n(y)}" text-anchor="${anchor}" font-family="IBM Plex Sans, Segoe UI, sans-serif" font-size="${size}" fill="${color}">${words}</text>`;
const span = (d) => `<path d="${d}" stroke="${teal}" fill="none"/>`;
{
  const [x0, y0] = [96, 32];
  const lines = [];
  for (let v = 0; v <= side; v += 8)
    lines.push(`M${v + x0} ${y0 - 8}V${y0 + side + 8}M${x0 - 8} ${v + y0}H${x0 + side + 8}`);
  const p = mark(full, 1, x0, y0);
  const middle = x0 + side / 2;
  write(
    'guide/construction.svg',
    svg(
      500,
      320,
      [
        `<rect width="500" height="320" fill="${white}"/>`,
        fill('#D5D8DC', p.equipment),
        fill('#A9D3D7', p.liquid),
        `<path d="${lines.join('')}" stroke="#A8ADB4" stroke-width="0.35" fill="none"/>`,
        `<path d="M${middle} ${y0 - 14}V${y0 + side + 8}M${x0 - 14} ${y0 + full.y}H${x0 + side + 14}M${x0 - 14} ${y0 + full.ry}H${x0 + side + 14}" stroke="${teal}" stroke-dasharray="4 3" fill="none"/>`,
        text(middle, 13, 'the condenser on the centre line'),
        text(x0 + side + 20, y0 + full.y - 2, 'column and drum', 'start'),
        text(x0 + side + 20, y0 + full.y + 12, 'start level', 'start'),
        text(x0 + side + 20, y0 + full.ry - 2, 'the word’s x-height', 'start'),
        text(x0 + side + 20, y0 + full.ry + 12, 'in the lockup', 'start'),
        text(x0 + side + 20, y0 + side - 14, 'one square is 8,', 'start'),
        text(x0 + side + 20, y0 + side, 'and so is every line', 'start'),
        span(`M${x0} ${y0 + side + 18}H${x0 + full.D}M${x0} ${y0 + side + 14}v8M${x0 + full.D} ${y0 + side + 14}v8`),
        text(x0 + full.D / 2, y0 + side + 34, 'column 104'),
        span(
          `M${x0 + full.dx} ${y0 + side + 18}H${x0 + side}M${x0 + full.dx} ${y0 + side + 14}v8M${x0 + side} ${y0 + side + 14}v8`,
        ),
        text(x0 + full.dx + full.dl / 2, y0 + side + 34, 'drum 104'),
        text(x0 - 20, y0 + full.y + 4, 'crown 104', 'end'),
        text(x0 - 20, y0 + full.y + 18, 'knuckle 16', 'end'),
      ],
      'How the mark is built',
    ),
  );
}
{
  const clear = full.dh; // the drum's height
  const w = side + apart + word0.width * beside;
  const at = 32 + clear;
  const right = at + w + clear;
  const bottom = at + side + clear;
  write(
    'guide/clear-space.svg',
    svg(
      right + 32,
      bottom + 32,
      [
        `<rect width="${n(right + 32)}" height="${bottom + 32}" fill="${white}"/>`,
        `<path fill="#E3EFF0" fill-rule="evenodd" d="M32 32H${n(right)}V${bottom}H32ZM${at} ${at}V${at + side}H${n(at + w)}V${at}Z"/>`,
        `<path d="M32 32H${n(right)}V${bottom}H32Z" stroke="${teal}" stroke-dasharray="6 6" fill="none"/>`,
        ...paint(mark(full, 1, at, at), ink, teal),
        fill(ink, word(beside, at + side + apart, at + side)),
        `<path d="M32 ${at + full.dy}H${at}V${at + full.dy + clear}H32ZM${at + full.px - 20} 32h${clear}V${at}h${-clear}Z" fill="${teal}" fill-opacity="0.3"/>`,
        text(32 + clear / 2, at + full.dy + 29, '1 drum', 'middle', 13, ink),
        text(at + full.px - 20 + clear / 2, 61, '1 drum', 'middle', 13, ink),
      ],
      'The clear space around the logo',
    ),
  );
}
console.log('written to', here);
// Edge can hang in browser.close(); playwright ends it when the process exits.
process.exit(0);
