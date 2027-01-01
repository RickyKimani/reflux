// Python: the repository's guide, and a reference made from the package's docstrings.
import { execFileSync } from 'node:child_process';
import path from 'node:path';
import { block, docstring, document, esc, checkPlain } from '../lib/text.mjs';
import { blob, from, here, version } from '../lib/source.mjs';
import { doc, found } from './docs.mjs';

/** The reference's order. Every public name has to be in one of these. */
const groups = [
  [
    'Flowsheets',
    'Read one, change its numbers and solve it again, or build one here.',
    ['read', 'read_text', 'Flowsheet', 'Solution', 'Streams', 'Stream', 'PhaseArrays', 'Input'],
  ],
  [
    'Studies and other runs',
    'What a flowsheet’s studies, optimisations, fits, reconciliations and runs through time give back.',
    ['StudyResult', 'Derivatives', 'OptimizeResult', 'fit', 'FitResult', 'ReconcileResult', 'DynamicResult'],
  ],
  [
    'Units of your own',
    'A unit operation written in Python, solved inside a flowsheet like any other.',
    ['Unit', 'Inlet', 'InletPhase', 'Outlet', 'Outcome'],
  ],
  [
    'Compounds and fluids',
    'The component database, and the thermodynamic models over it.',
    ['Database', 'Fluid', 'data_root'],
  ],
  [
    'What a fluid gives',
    'Arrays of answers, a status for every point.',
    ['FlashResult', 'PhaseView', 'Properties', 'Saturation', 'Stability', 'Transport', 'Phase', 'Status'],
  ],
  [
    'Envelopes and diagrams',
    'Phase envelopes, critical points, and the diagrams of two compounds.',
    ['Envelope', 'CriticalPoint', 'BinaryDiagram', 'Branch', 'Azeotrope'],
  ],
  [
    'Errors',
    'Everything reflux raises. Each says why.',
    [
      'RefluxError',
      'BadArgument',
      'NotFound',
      'DataError',
      'FlowsheetError',
      'LoadError',
      'SolveError',
      'Busy',
      'BadHandle',
    ],
  ],
  ['The library', 'The compiled library under the package.', ['version', 'abi_version', 'ABI_VERSION', 'collect']],
];
/** The classes you make yourself; the rest are given to you. */
const made = new Set(['Flowsheet', 'Database', 'Unit', 'Outlet', 'Outcome']);
/** Names that are ordinary words too, so a docstring's use of one isn't a link. */
const words = new Set([
  'Phase',
  'Branch',
  'Input',
  'Unit',
  'Stream',
  'Streams',
  'Status',
  'Stability',
  'Transport',
  'Properties',
  'Solution',
  'Inlet',
  'Outlet',
  'Outcome',
  'Derivatives',
  'Envelope',
  'Busy',
]);

/** The package's names, by a Python that needn't have reflux: $PYTHON, or the first that runs. */
function names() {
  const script = path.join(here, 'lib', 'reference.py');
  const tries = [
    process.env.PYTHON && [process.env.PYTHON],
    ['python3'],
    ['python'],
    ['uv', 'run', '--no-project', 'python'],
  ].filter(Boolean);
  for (const [exe, ...args] of tries) {
    try {
      return JSON.parse(
        execFileSync(exe, [...args, script, from], {
          encoding: 'utf8',
          maxBuffer: 1 << 26,
          stdio: ['ignore', 'pipe', 'pipe'],
        }),
      );
    } catch (e) {
      if (/Error/.test(e.stderr ?? '') && !/was not found/.test(e.stderr)) throw e;
    }
  }
  throw new Error('the Python reference needs Python 3.11 or later: name one with PYTHON');
}

export default async function ({ add, site, search }) {
  const d = document('docs/python.md', {
    site,
    drop: ['From the source tree'],
    swaps: [
      [
        /A unit can be a Python class \(M10b's D8\), DWSIM's Python Script block made a\s+unit like any other: subclass/,
        'A unit can be a Python class, and is solved like any other: subclass',
      ],
      ['## The exit scripts', '## Three scripts to start from'],
      [/ From M6 until ABI 2 \(M10b\) they were `MORE_PHASES`\. The figure was\s+drawn before M6\./, ''],
      [/\nM10b's, is notebook-style/, '\nis notebook-style'],
      [/It builds M4's reference/, 'It builds the reference'],
      [/\), M12's,/, ')'],
    ],
  });
  search.push(['Python', 'python/', 'Guide'], ...found(d.headings, 'python/', 'Python'));
  add({
    path: 'python/',
    nav: 'python/',
    kind: 'doc',
    title: 'reflux from Python',
    description:
      'reflux as a Python package: flashes on NumPy arrays, flowsheets solved and swept from a script, and unit operations you write yourself.',
    body: doc({
      title: 'reflux from Python',
      lead: '<p class="actions"><a class="button primary" href="~/python/reference/">API reference</a><a class="button" href="~/download/">Install it</a></p>',
      html: d.html,
      headings: d.headings,
    }),
  });

  // ---- The reference.
  const all = new Map(names().map((n) => [n.name, n]));
  const placed = groups.flatMap((g) => g[2]);
  const missing = [...all.keys()].filter((n) => !placed.includes(n));
  if (missing.length) throw new Error(`pages/python.mjs has no group for ${missing.join(', ')}`);

  const methods = new Map(); // a method's name to the classes that have it
  for (const n of all.values())
    for (const m of n.methods ?? []) methods.set(m.name, [...(methods.get(m.name) ?? []), n.name]);
  /** A word of a docstring as a link, if it's a name in the reference. */
  const linker = (own) => (word) => {
    const bare = word.replace(/\(\)$/, '').replace(/^reflux\./, '');
    const to = (id, text = word) => (id === own.id ? word : `<a href="#${id}">${text}</a>`);
    const [first, second] = bare.split('.');
    if (second && all.has(first)) {
      if (all.get(first).methods?.some((m) => m.name === second)) return to(`${first}.${second}`);
      if (word.startsWith('reflux.') || !words.has(first)) return to(first);
      return word;
    }
    if (all.has(bare) && (word !== bare || (/^[A-Z][a-z]/.test(bare) && !words.has(bare)))) return to(bare);
    if (word.endsWith('()') || bare.includes('_')) {
      const holders = methods.get(bare) ?? [];
      if (holders.includes(own.class)) return to(`${own.class}.${bare}`);
      if (holders.length === 1) return to(`${holders[0]}.${bare}`);
    }
    return word;
  };

  const headings = [];
  const called = (name, args) => `<code><b>${name}</b>(${esc(args)})</code>`;
  const said = (n, own) => {
    if (!n.doc) return '';
    checkPlain(`${n.file ?? own.file}, ${own.id}`, n.doc);
    return docstring(n.doc, linker(own));
  };
  const one = (name) => {
    const n = all.get(name);
    if (!n) return '';
    const own = { id: name, class: name, file: n.file };
    headings.push({ id: name, depth: 3, html: `<code>${name}</code>`, words: name });
    search.push([`reflux.${name}`, `python/reference/#${name}`, 'Python']);
    const at = n.file ? `<a class="source" href="${blob(n.file)}#L${n.line}">source</a>` : '';
    if (n.kind === 'constant')
      return `<section class="api"><h3 id="${name}"><code><b>${name}</b></code></h3><p>The version of the C interface this package speaks, which it checks against the library’s when it’s imported.</p></section>`;
    if (n.kind === 'function')
      return `<section class="api"><h3 id="${name}">${called(`reflux.${name}`, n.signature)}${at}</h3>${said(n, own)}</section>`;
    const shown =
      made.has(name) && n.signature !== null
        ? called(`class reflux.${name}`, n.signature)
        : `<code><b>class reflux.${name}</b></code>`;
    const values = n.values.length
      ? `<div class="scroll"><table><tbody>${n.values.map((v) => `<tr><th scope="row"><code>${v.name}</code></th><td>${esc(v.value)}</td><td>${esc(v.note)}</td></tr>`).join('')}</tbody></table></div>`
      : '';
    // A property says what it is; a method, how it's called.
    const ms = n.methods.filter((m) => m.doc);
    for (const m of ms) search.push([`${name}.${m.name}`, `python/reference/#${name}.${m.name}`, 'Python']);
    const members = ms
      .map((m) => {
        const id = `${name}.${m.name}`;
        const call =
          m.kind === 'property'
            ? `<code><b>${m.name}</b></code> <span class="kind">property</span>`
            : called(m.name, m.signature);
        return `<dt id="${id}"><a class="here" href="#${id}">${call}</a></dt><dd>${said(m, { id, class: name, file: n.file })}</dd>`;
      })
      .join('');
    return `<section class="api"><h3 id="${name}">${shown}${at}</h3>${said(n, own)}${n.init && made.has(name) ? docstring(n.init, linker(own)) : ''}${values}${members ? `<dl>${members}</dl>` : ''}</section>`;
  };
  const html = groups
    .map(([title, about, list]) => {
      const id = title.toLowerCase().replaceAll(' ', '-');
      headings.push({ id, depth: 2, html: title, words: title });
      return `<h2 id="${id}"><a class="here" href="#${id}">${title}</a></h2><p>${about}</p>${list.map(one).join('')}`;
    })
    .join('\n');
  search.push(['Python API reference', 'python/reference/', 'Python']);
  add({
    path: 'python/reference/',
    nav: 'python/',
    kind: 'doc',
    title: 'Python API reference',
    description: `Every class and function of reflux's Python package, version ${version}, with its arguments.`,
    body: doc({
      title: 'Python API reference',
      lead: `<p>Everything <code>import reflux</code> gives you. Values are in SI throughout: K, Pa, mol, J and m³. Arguments after a <code>*</code> are given by name. <a href="~/python/">The guide</a> shows them at work.</p>${block('import reflux\n\nplant = reflux.read("first-flash.toml")\nsolution = plant.solve()\nprint(solution.streams["gas"].F)', 'python')}`,
      html,
      headings,
    }),
  });
}
