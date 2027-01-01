// reflux's website, built into dist/ as plain files: no server, no framework, and
// nothing fetched from anywhere else when a page is read.
//
//   node build.mjs [--from CHECKOUT] [--reflux FILE] [--serve]
//
// Its words are pages/*.mjs. Everything else comes from the checkout it's built from:
// the guides (docs/), the examples and their lessons (examples/), the Python
// package's docstrings, the recorded timings (docs/benchmarks.md), the logo (brand/)
// and the screenshots. reflux itself solves every flowsheet shown.
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { checkReflux, file, has, here, version } from './lib/source.mjs';
import { esc, notes } from './lib/text.mjs';

const started = performance.now();
export const address = 'https://rickykimani.github.io/reflux/';
const dist = path.join(here, 'dist');

checkReflux();

// ---- The site's frame ------------------------------------------------------------

const places = [
  ['learn/', 'Learn'],
  ['fast/', 'How it’s fast'],
  ['python/', 'Python'],
  ['docs/', 'Documentation'],
  ['download/', 'Download'],
];
const repository = 'https://github.com/RickyKimani/reflux';

/**
 * A page: { path: 'fast/', title, description, body, nav: the place it's under,
 * scripts: ['fast.js'], kind: 'doc' for a page with its contents beside it }.
 * In a body, "~/" is the site's own start, wherever the page is.
 */
function frame(p) {
  const lost = p.path === '404.html';
  const root = lost ? new URL(address).pathname : '../'.repeat(p.path.split('/').length - 1) || './';
  const title = p.path === '' ? p.title : `${p.title} | reflux`;
  const links = places
    .map(([to, name]) => `<a href="~/${to}"${p.nav === to ? ' aria-current="true"' : ''}>${name}</a>`)
    .join('');
  const html = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${esc(title)}</title>
<meta name="description" content="${esc(p.description)}">
<meta property="og:title" content="${esc(title)}">
<meta property="og:description" content="${esc(p.description)}">
<meta property="og:image" content="${address}img/social.png">
<meta property="og:type" content="website">
<meta name="twitter:card" content="summary_large_image">
${lost ? '<meta name="robots" content="noindex">' : `<link rel="canonical" href="${address}${p.path}">`}
<meta name="theme-color" content="#0E6E78">
<link rel="icon" href="~/img/favicon.ico" sizes="32x32">
<link rel="icon" href="~/img/favicon.svg" type="image/svg+xml">
<link rel="apple-touch-icon" href="~/img/apple-touch-icon.png">
<link rel="preload" href="~/fonts/ibm-plex-sans-latin-400-normal.woff2" as="font" type="font/woff2" crossorigin>
<link rel="stylesheet" href="~/style.css">
</head>
<body${p.kind ? ` class="${p.kind}"` : ''}>
<a class="skip" href="#main">Skip to the page</a>
<header class="site">
<a href="~/" class="logo"><picture><source media="(prefers-color-scheme: dark)" srcset="~/img/reflux-horizontal-on-dark.svg"><img src="~/img/reflux-horizontal-on-light.svg" alt="reflux, home" width="108" height="40"></picture></a>
<nav aria-label="Site">${links}<a href="${repository}">GitHub</a></nav>
<button type="button" id="find" hidden>Search <kbd>/</kbd></button>
</header>
<main id="main">
${p.body}
</main>
<footer>
<p>These pages describe reflux ${version}. It’s free software under the <a href="${repository}/blob/main/LICENSE">MIT licence</a>.</p>
<p><a href="~/checked/">How answers are checked</a> <a href="${repository}/releases">Releases</a> <a href="${repository}/issues">Report a problem</a></p>
</footer>
<dialog id="search" aria-label="Search the site"><input type="search" placeholder="Search the guides, examples and Python" aria-label="Search" autocomplete="off" spellcheck="false"><ul></ul></dialog>
<script src="~/site.js" data-root="~/"></script>
${(p.scripts ?? []).map((s) => `<script src="~/${s}"></script>`).join('\n')}
</body>
</html>
`;
  return html.replace(/(["\s,])~\//g, `$1${root}`);
}

// ---- What the pages ask for ---------------------------------------------------------

const pages = [];
const wanted = new Map(); // the site's files that are copies of the checkout's

/** Copies a file of the checkout to the site, and gives its address. */
export function copied(source, to) {
  if (!has(source)) throw new Error(`the site shows ${source}, which this checkout hasn't`);
  wanted.set(to, source);
  return `~/${to}`;
}

/** The site's pages for the repository's documents, each with what to call it. */
const pageOf = new Map([
  ['docs/install.md', ['~/download/', 'the download page']],
  ['docs/python.md', ['~/python/', 'the Python guide']],
  ['docs/ui.md', ['~/docs/application/', 'the application’s guide']],
  ['docs/flowsheet-format.md', ['~/docs/flowsheet-file/', 'the flowsheet file’s guide']],
  ['docs/report-format.md', ['~/docs/reports/', 'the reports’ guide']],
  ['docs/data-format.md', ['~/docs/compounds/', 'the compounds’ guide']],
  ['examples/README.md', ['~/learn/', 'the examples']],
  // These stay on GitHub.
  ['docs/design.md', [undefined, 'the design notes']],
  ['docs/benchmarks.md', [undefined, 'the benchmarks']],
  ['docs/service.md', [undefined, 'the service’s guide']],
]);
export const site = {
  page: (p) => pageOf.get(p)?.[0],
  called: (p) => pageOf.get(p)?.[1],
  picture(p, alt) {
    const name = path.posix.basename(p, '.png');
    const src = copied(p, `img/${name}.png`);
    const night = p.replace(/\.png$/, '_dark.png');
    const dark = has(night)
      ? `<source media="(prefers-color-scheme: dark)" srcset="${copied(night, `img/${name}_dark.png`)}">`
      : '';
    const [w, h] = sizeOf(p);
    return `<picture class="picture">${dark}<img src="${src}" width="${w}" height="${h}" loading="lazy" alt="${esc(alt)}"></picture>\n`;
  },
};

/** A PNG's size, from its header. */
function sizeOf(p) {
  const b = Buffer.alloc(24);
  const f = fs.openSync(file(p));
  fs.readSync(f, b, 0, 24, 0);
  fs.closeSync(f);
  return [b.readUInt32BE(16), b.readUInt32BE(20)];
}

/** Search finds what's named here: [title, page's path with its #place, what it's in], and below its words. */
const search = [];

// ---- The pages ------------------------------------------------------------------------

fs.rmSync(dist, { recursive: true, force: true });
fs.mkdirSync(dist, { recursive: true });
fs.cpSync(path.join(here, 'static'), dist, { recursive: true });

const write = (to, text) => {
  fs.mkdirSync(path.dirname(path.join(dist, to)), { recursive: true });
  fs.writeFileSync(path.join(dist, to), text);
};
const tools = { site, copied, write, search, add: (page) => pages.push(page) };
for (const name of ['learn', 'fast', 'checked', 'python', 'docs', 'download', 'home'])
  await (await import(`./pages/${name}.mjs`)).default(tools);

pages.push({
  path: '404.html',
  title: 'No page here',
  description: 'This page isn’t on the site.',
  body: `<section class="lead"><h1>There’s no page here</h1><p>It may have moved with a new version. Try the search above, or start from one of these.</p><p class="actions"><a class="button" href="~/">Home</a><a class="button" href="~/docs/">Documentation</a><a class="button" href="~/learn/">Examples</a></p></section>`,
});

for (const [to, source] of [
  ['img/favicon.ico', 'brand/icon/web/favicon.ico'],
  ['img/favicon.svg', 'brand/icon/web/favicon.svg'],
  ['img/apple-touch-icon.png', 'brand/icon/web/apple-touch-icon.png'],
  ['img/social.png', 'brand/social.png'],
  ['img/reflux-horizontal-on-light.svg', 'brand/logo/svg/reflux-horizontal-on-light.svg'],
  ['img/reflux-horizontal-on-dark.svg', 'brand/logo/svg/reflux-horizontal-on-dark.svg'],
])
  copied(source, to);

for (const p of pages) write(p.path.endsWith('.html') ? p.path : `${p.path}index.html`, frame(p));
for (const [to, source] of wanted) {
  fs.mkdirSync(path.dirname(path.join(dist, to)), { recursive: true });
  fs.copyFileSync(file(source), path.join(dist, to));
}
// Search also finds a place by the words under its heading, up to the next place it knows.
for (const p of pages) {
  const here = search
    .filter(([, to]) => to.split('#')[0] === p.path)
    .map((entry) => ({ entry, at: entry[1].includes('#') ? p.body.indexOf(`id="${entry[1].split('#')[1]}"`) : 0 }))
    .sort((a, b) => a.at - b.at);
  here.forEach(({ entry, at }, i) => {
    const text = p.body.slice(at, here[i + 1]?.at).replace(/<(script|svg)[\s\S]*?<\/\1>|<[^>]*>|&\w+;/g, ' ');
    entry.push([...new Set(text.toLowerCase().match(/\p{L}[\p{L}\d-]{2,}/gu))].join(' '));
  });
}
write('search.json', JSON.stringify(search));
write(
  'sitemap.xml',
  `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n${pages
    .filter((p) => p.path !== '404.html')
    .map((p) => `<url><loc>${address}${p.path}</loc></url>`)
    .join('\n')}\n</urlset>\n`,
);

// ---- Every link leads somewhere ----------------------------------------------------------

const broken = [];
const ids = new Map();
const textOf = (to) => fs.readFileSync(path.join(dist, to), 'utf8');
const idsOf = (to) => {
  if (!ids.has(to)) ids.set(to, new Set([...textOf(to).matchAll(/ id="([^"]+)"/g)].map((m) => m[1])));
  return ids.get(to);
};
const pathname = new URL(address).pathname;
for (const p of pages) {
  const own = p.path.endsWith('.html') ? p.path : `${p.path}index.html`;
  const html = textOf(own);
  for (const [, name, value] of html.matchAll(/ (href|src|srcset)="([^"]*)"/g)) {
    if (/^(?:[a-z]+:|\/\/)/.test(value)) continue;
    const [to, hash] = value.replaceAll('&amp;', '&').split('#');
    let at = to.startsWith(pathname)
      ? to.slice(pathname.length)
      : to === ''
        ? own
        : path.posix.join(path.posix.dirname(own), to);
    if (at === '.' || at === './' || at === '' || at.endsWith('/')) at = path.posix.join(at || '.', 'index.html');
    if (!fs.existsSync(path.join(dist, at))) broken.push(`${own}: ${name} "${value}" leads nowhere`);
    else if (hash && at.endsWith('.html') && !idsOf(at).has(decodeURIComponent(hash)))
      broken.push(`${own}: no #${hash} in ${at}`);
  }
  const twice = [...html.matchAll(/ id="([^"]+)"/g)].map((m) => m[1]).filter((id, i, all) => all.indexOf(id) !== i);
  if (twice.length) broken.push(`${own}: id ${twice[0]} twice`);
}

const size = fs
  .readdirSync(dist, { recursive: true, withFileTypes: true })
  .filter((e) => e.isFile())
  .reduce((n, e) => n + fs.statSync(path.join(e.parentPath, e.name)).size, 0);
for (const n of new Set(notes)) console.log(`note: ${n}`);
for (const b of new Set(broken)) console.error(`broken: ${b}`);
console.log(
  `${pages.length} pages of reflux ${version}, ${(size / 1e6).toFixed(1)} MB, in ${((performance.now() - started) / 1000).toFixed(1)} s`,
);
if (broken.length) process.exit(1);

// ---- To look at it here -------------------------------------------------------------------

if (process.argv.includes('--serve')) {
  const types = {
    html: 'text/html; charset=utf-8',
    css: 'text/css',
    js: 'text/javascript',
    json: 'application/json',
    svg: 'image/svg+xml',
    png: 'image/png',
    ico: 'image/x-icon',
    woff2: 'font/woff2',
    pdf: 'application/pdf',
    toml: 'text/plain; charset=utf-8',
    xml: 'application/xml',
  };
  http
    .createServer((q, r) => {
      // Under the address's own folder, as GitHub Pages serves it.
      let to = decodeURIComponent(new URL(q.url, address).pathname);
      if (!to.startsWith(pathname)) return r.writeHead(302, { location: pathname }).end();
      to = path.join(dist, to.slice(pathname.length));
      if (!to.startsWith(dist)) return r.writeHead(404).end();
      if (fs.existsSync(to) && fs.statSync(to).isDirectory()) to = path.join(to, 'index.html');
      const found = fs.existsSync(to);
      if (!found) to = path.join(dist, '404.html');
      r.writeHead(found ? 200 : 404, {
        'content-type': types[path.extname(to).slice(1)] ?? 'application/octet-stream',
        'cache-control': 'no-store',
      });
      fs.createReadStream(to).pipe(r);
    })
    .listen(4173, '127.0.0.1', () => console.log(`http://localhost:4173${pathname}`));
}
