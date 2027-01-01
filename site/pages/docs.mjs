// The guides, from the repository's docs/, and the command line's from the program.
import { block, document, esc } from '../lib/text.mjs';
import { blob, has, says } from '../lib/source.mjs';

const guides = [
  {
    source: 'docs/ui.md',
    path: 'docs/application/',
    title: 'The application',
    about: 'Drawing, the text beside it, solving, studies, plots and every key.',
    drop: ['How quick it is'],
    swaps: [[/,\s+as DWSIM's wizard begins,/, ',']],
  },
  {
    source: 'docs/flowsheet-format.md',
    path: 'docs/flowsheet-file/',
    title: 'The flowsheet file',
    about: 'Every table and key: feeds, units, columns, reactions, specifications, studies, runs through time.',
    swaps: [
      [/, as in DWSIM\./, '.'],
      [/holds \(M8's D5\): DWSIM's Adjust, met with/, 'holds, met with'],
      [/, or 8 for a file with one of M12's\s+models/, ', or 8 for a file with an equation of state beyond the cubics'],
      [/\(M13's D17 to D22,\s+/, '('],
      [/\nphase being M6's\./, ''],
    ],
  },
  {
    source: 'docs/report-format.md',
    path: 'docs/reports/',
    title: 'Results as JSON and CSV',
    about: 'What reflux writes, name by name, for your own programs to read.',
    swaps: [
      [/\(from D8's start, or forced\)/, '(from its own start, or forced)'],
      [/\(D8's second start, where/, '(its second start, where'],
      [/cancel, M14: only/, 'cancel: only'],
      [/ran from D8's start after it/, 'ran from its own start after it'],
    ],
  },
  {
    source: 'docs/data-format.md',
    path: 'docs/compounds/',
    title: 'Compounds of your own',
    about: 'The file a compound is, and how to add yours.',
    drop: ['Why TOML: the step 1 spike'],
    swaps: [[/ They're used from M6\./, '']],
  },
];

const commands = [
  'solve',
  'study',
  'optimize',
  'reconcile',
  'dynamic',
  'fit',
  'kinetics',
  'kinetics check',
  'kinetics explain',
  'water',
  'envelope',
];

/** A page with its contents beside it. */
export function doc({ title, lead = '', html, headings, links = '' }) {
  const top = Math.min(...headings.map((h) => h.depth));
  const list = headings
    .filter((h) => h.depth <= top + (headings.length > 70 ? 0 : 1))
    .map((h) => `<li${h.depth > top ? ' class="in"' : ''}><a href="#${esc(h.id)}">${h.html}</a></li>`)
    .join('');
  return `<div class="beside"><details class="contents" open><summary>On this page</summary><ul>${list}</ul></details></div>
<article class="prose"><h1>${title}</h1>${lead}${html}${links}</article>`;
}

/** What search needs of a page's headings. */
export const found = (headings, page, name) => headings.map((h) => [h.words, `${page}#${h.id}`, name]);

/** The user guide's PDF, in the releases that have it. */
const userGuide = 'docs/user-guide/reflux-user-guide.pdf';

export default async function ({ add, site, copied, search }) {
  for (const g of guides) {
    const d = document(g.source, { site, swaps: g.swaps, drop: g.drop });
    search.push([g.title, g.path, 'Guide'], ...found(d.headings, g.path, g.title));
    add({
      path: g.path,
      nav: 'docs/',
      kind: 'doc',
      scripts: [],
      title: g.title,
      description: g.about,
      body: doc({ title: g.title, html: d.html, headings: d.headings }),
    });
  }

  // The command line, as it says it itself.
  const helps = commands.map((c) => ({ c, id: c.replace(' ', '-'), text: says(...c.split(' '), '--help') }));
  const headings = helps.map(({ c, id }) => ({ id, depth: 2, html: `<code>reflux ${c}</code>`, words: `reflux ${c}` }));
  search.push(
    ['The command line', 'docs/command-line/', 'Guide'],
    ...found(headings, 'docs/command-line/', 'The command line'),
  );
  const about = (t) =>
    t
      .slice(0, t.indexOf('\nUSAGE'))
      .trim()
      .replaceAll('\n', ' ')
      .replace(/ \(docs\/([\w-]+)\.md\)/g, '');
  const rest = (t) => t.slice(t.indexOf('USAGE'));
  add({
    path: 'docs/command-line/',
    nav: 'docs/',
    kind: 'doc',
    title: 'The command line',
    description: 'Every reflux command, its arguments and its options.',
    body: doc({
      title: 'The command line',
      lead: '<p>What each command says when you ask it for help, with <code>reflux help solve</code> or <code>reflux solve --help</code>. A command that worked exits with 0, one whose flowsheet failed with 1, and one that was typed wrong with 2.</p>',
      html: helps
        .map(
          ({ c, id, text }) =>
            `<h2 id="${id}"><a class="here" href="#${id}"><code>reflux ${c}</code></a></h2><p>${esc(about(text))}</p>${block(rest(text))}`,
        )
        .join('\n'),
      headings,
    }),
  });

  const entry = (to, title, text) => `<li><a href="${to}"><strong>${title}</strong><span>${text}</span></a></li>`;
  add({
    path: 'docs/',
    nav: 'docs/',
    title: 'Documentation',
    description:
      'Guides to reflux: the application, the flowsheet file, the command line, Python, and the equations behind it.',
    body: `<section class="lead"><h1>Documentation</h1><p>If you’re new, <a href="~/learn/">the examples</a> are a better place to begin. These are for when you know what you want.</p></section>
<section class="shelf"><h2>Using reflux</h2><ul>
${entry('~/download/', 'Installing', 'The application, the command line and the Python package, on Windows and Linux.')}
${has(userGuide) ? entry(copied(userGuide, 'reflux-user-guide.pdf'), 'The user guide (PDF)', 'How to set up each unit in the application, with pictures.') : ''}
${guides
  .map((g) => entry(`~/${g.path}`, g.title, g.about))
  .slice(0, 2)
  .join('\n')}
${entry('~/docs/command-line/', 'The command line', 'Every command, with its options.')}
${guides
  .slice(2)
  .map((g) => entry(`~/${g.path}`, g.title, g.about))
  .join('\n')}
</ul></section>
<section class="shelf"><h2>Python</h2><ul>
${entry('~/python/', 'The guide', 'From a first flash to a unit operation you wrote yourself.')}
${entry('~/python/reference/', 'The API reference', 'Every class and function, with its arguments.')}
</ul></section>
<section class="shelf"><h2>How it works</h2><ul>
${entry('~/fast/', 'How it’s fast', 'Where the time goes in a simulator, and what reflux does about it.')}
${entry('~/checked/', 'How answers are checked', 'What reflux tests before it shows you a number, and what it can’t solve.')}
${entry(blob('docs/design.md'), 'The equations', 'Every formula the code uses, with its source, on GitHub.')}
${entry(blob('docs/data-quality.md'), 'The data', 'What’s in the component database, and what’s wrong in it, on GitHub.')}
${entry(blob('docs/service.md'), 'For editors', 'The service the application talks to, which an editor of your own can use too, on GitHub.')}
</ul></section>`,
  });
}
