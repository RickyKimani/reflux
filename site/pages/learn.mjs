// The examples: a list drawn as flowsheets, and a page for each with what it does, its
// drawing, what reflux finds, and its file.
import path from 'node:path';
import { block, code, esc } from '../lib/text.mjs';
import { examples, small, whole } from '../lib/drawing.mjs';
import { read, solve } from '../lib/source.mjs';

const levels = {
  Beginner: 'No simulator needed before these. Each one has a single idea in it.',
  Intermediate: 'Recycles, columns, and mixtures that don’t behave.',
  Advanced: 'Reactors with their kinetics, inside whole plants.',
  Expert: 'A flowsheet of the size you’d build for work.',
};

export const slugOf = (e) => path.posix.basename(e.file, '.toml');

/** A row of drawings, each a link to its page. */
export const sheets = (list) =>
  `<ul class="sheets">${list
    .map(
      (e) =>
        `<li><a href="~/learn/${slugOf(e)}/"><span class="paper">${small(e.sheet, e.phases)}</span><strong>${esc(e.title)}</strong><span>${esc(e.about)}</span></a></li>`,
    )
    .join('')}</ul>`;

/** What a file says at its top, as paragraphs. */
function toldBy(text) {
  const lines = [];
  for (const l of text.split('\n')) {
    if (!l.startsWith('#')) break;
    lines.push(l.replace(/^# ?/, ''));
  }
  const [, ...rest] = lines.join('\n').trim().split(/\n\n+/);
  return rest.map((p) => {
    if (/^ {2}|\n {2}/.test(p)) return `<pre class="told">${esc(p)}</pre>`;
    return `<p>${esc(p.replaceAll('\n', ' ')).replace(/^(Try|Look at)\b(:?)/, '<strong>$1$2</strong>')}</p>`;
  });
}

const figures = (v, n) =>
  v < 0
    ? `−${figures(-v, n)}`
    : v === 0
      ? '0'
      : Math.abs(v) >= 10 ** n
        ? Math.round(v).toLocaleString('en-US').replaceAll(',', '\u2009')
        : String(Number(v.toPrecision(n)));
const phase = (s) =>
  s.molar_flow === 0
    ? 'empty'
    : s.phases
        .filter((p) => p.fraction > 1e-9)
        .map((p, i) => (p.phase === 'liquid2' ? (i ? 'second liquid' : 'liquid') : p.phase))
        .join(' and ');

/** A solved flowsheet's streams and what its units take, as tables. */
function results(report) {
  if (report.status !== 'solved')
    return `<p>reflux refuses this one, and says why:</p>${block(report.error?.message ?? report.status)}`;
  const comps = report.components.map((c) => c.name);
  const share = (x) => (x === 0 ? '0' : x < 0.0001 ? '&lt;\u20090.0001' : x.toFixed(4));
  const rows = report.streams.map(
    (s) =>
      `<tr data-stream="${esc(s.name)}"><th scope="row">${esc(s.name)}</th><td>${esc(phase(s))}</td><td>${(s.T - 273.15).toFixed(1)}</td><td>${figures(s.P / 1e5, 4)}</td><td>${figures(s.molar_flow, 4)}</td>${s.mole_fractions.map((x) => `<td>${s.molar_flow === 0 ? '' : share(x)}</td>`).join('')}</tr>`,
  );
  const wide = comps.length > 5 ? ' class="small"' : '';
  let html = `<div class="scroll" tabindex="0"><table${wide}><thead><tr><th>Stream</th><th>Phase</th><th>T, °C</th><th>P, bar</th><th>Flow, mol/s</th>${comps.map((c) => `<th>${esc(c)}</th>`).join('')}</tr></thead><tbody>${rows.join('')}</tbody></table></div>`;
  const energy = report.units.flatMap((u) => u.energy.map((e) => [u.name, e.name, e.rate])).filter((e) => e[2] !== 0);
  if (energy.length)
    html += `<div class="scroll" tabindex="0"><table class="narrow"><thead><tr><th>Unit</th><th>What</th><th>kW</th></tr></thead><tbody>${energy
      .map(([u, n, r]) => `<tr><th scope="row">${esc(u)}</th><td>${esc(n)}</td><td>${figures(r / 1000, 4)}</td></tr>`)
      .join(
        '',
      )}</tbody></table></div><p class="aside">Heat and work are what the unit takes in, so a negative one leaves it. The compounds’ columns are mole fractions.</p>`;
  else html += '<p class="aside">The compounds’ columns are mole fractions.</p>';
  return html;
}

export default async function ({ add, copied, search }) {
  const solved = await Promise.all(examples.map(async (e) => solve(read(`examples/${e.file}`))));
  const order = Object.keys(levels);
  const listed = [...new Set([...order, ...examples.map((e) => e.level)])].filter((l) =>
    examples.some((e) => e.level === l),
  );

  add({
    path: 'learn/',
    nav: 'learn/',
    title: 'Learn',
    description: `Learn process simulation with reflux: ${examples.length} worked flowsheets, from a first flash drum to a fuel cell plant.`,
    body: `<section class="lead">
<h1>Learn by opening one and changing it</h1>
<p>${examples.length} flowsheets, easiest first. Each is a small text file with its explanation at the top, and ${examples.filter((e) => e.lesson).length} of them have a lesson to read beside it: the equations, the steps in the window, and something to try.</p>
<p>They’re all inside reflux already. In the application they’re under <b>Help</b>, <b>Examples</b>. New to all of this? <a href="~/download/">Install reflux</a>, then take the first one.</p>
</section>
${listed.map((l) => `<section class="level"><h2 id="${l.toLowerCase()}">${l}</h2><p>${levels[l] ?? ''}</p>${sheets(examples.filter((e) => e.level === l))}</section>`).join('\n')}`,
  });

  examples.forEach((e, i) => {
    const slug = slugOf(e);
    const text = read(`examples/${e.file}`);
    const [before, after] = [examples[i - 1], examples[i + 1]];
    const lesson = e.lesson ? copied(`examples/lessons/${slug}.pdf`, `lessons/${slug}.pdf`) : null;
    copied(`examples/${e.file}`, `examples/${e.file}`);
    search.push([e.title, `learn/${slug}/`, 'Example']);
    // Its first words are above it on the page, and the drawing's places at its end say
    // nothing about the process.
    const shown = text.replace(/^(?:#.*\n)+\n*/, '').replace(/\n\[diagram\.[\s\S]*$/, '\n');
    add({
      path: `learn/${slug}/`,
      nav: 'learn/',
      title: e.title,
      description: e.about,
      body: `<article class="example">
<p class="back"><a href="~/learn/#${e.level.toLowerCase()}">${esc(e.level)} examples</a></p>
<h1>${esc(e.title)}</h1>
<div class="told">${toldBy(text).join('\n') || `<p>${esc(e.about)}</p>`}</div>
<p class="actions">${lesson ? `<a class="button primary" href="${lesson}">Read the lesson (PDF)</a>` : ''}<a class="button${lesson ? '' : ' primary'}" href="~/examples/${e.file}" download>Download ${e.file}</a></p>
<div class="paper big" tabindex="0">${whole(e.sheet, e.phases, `${e.title}, drawn as a flowsheet`)}</div>
<p class="key"><span class="vapour">vapour</span><span class="liquid">liquid</span><span class="both">both</span></p>
<h2 id="results">What reflux finds</h2>
${results(solved[i])}
<h2 id="file">The file</h2>
<pre class="code" tabindex="0"><code>${code(shown.trimEnd(), 'toml')}</code></pre>
<p class="aside">The file itself begins with the words at the top of this page, and ends with the places of its drawing, which reflux writes when you move something.</p>
<nav class="turn" aria-label="Examples">${before ? `<a href="~/learn/${slugOf(before)}/" rel="prev"><span>Before</span>${esc(before.title)}</a>` : '<span></span>'}${after ? `<a href="~/learn/${slugOf(after)}/" rel="next"><span>Next</span>${esc(after.title)}</a>` : ''}</nav>
</article>`,
    });
  });
}
