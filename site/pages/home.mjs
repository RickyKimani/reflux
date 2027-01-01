// The home page: a column that works, then what reflux is for.
import fs from 'node:fs';
import path from 'node:path';
import { code } from '../lib/text.mjs';
import { examples } from '../lib/drawing.mjs';
import { blob, file, here, repository, solve, timing, version } from '../lib/source.mjs';
import { sheets } from './learn.mjs';
import { loop, loopFigure } from './fast.mjs';

const ratios = Array.from({ length: 46 }, (_, i) => (i + 5) / 10);
const swept = [1.5, 2.0, 2.5, 3.0];
const shown = ['first-flash.toml', 'first-column.toml', 'ammonia-loop.toml', 'fuel-cell.toml'];

/** What the column's drawing needs of its solution at one reflux ratio. */
async function at(text, R) {
  const report = await solve(text.replace('reflux_ratio = 2.5', `reflux_ratio = ${R}`));
  if (report.status !== 'solved')
    throw new Error(`the home page's column at a reflux ratio of ${R}: ${report.error?.message}`);
  const unit = report.units.find((u) => u.name === 'column');
  const duty = Object.fromEntries(unit.energy.map((e) => [e.name, e.rate / 1e3]));
  const stream = (n) => report.streams.find((s) => s.name === n).mole_fractions;
  const to = (v, d) => Number(v.toFixed(d));
  const stages = unit.column.stages;
  return {
    R,
    reboiler: to(duty.reboiler, 1),
    condenser: to(-duty.condenser, 1),
    top: stream('top').map((v) => to(v, 6)),
    bottom: stream('bottom').map((v) => to(v, 6)),
    T: stages.map((s) => to(s.T, 1)),
    L: stages.map((s) => to(s.L, 1)),
    V: stages.map((s) => to(s.V, 1)),
    x: stages.map((s) => s.x.map((v) => to(v, 4))),
    y: stages.map((s) => s.y.map((v) => to(v, 4))),
  };
}

export default async function ({ add, site, write }) {
  const text = fs.readFileSync(path.join(here, 'depropanizer.toml'), 'utf8').replaceAll('\r\n', '\n');
  const cases = await Promise.all(ratios.map((r) => at(text, r)));
  write(
    'column-data.js',
    `window.COLUMN = ${JSON.stringify({ compounds: ['ethane', 'propane', 'butane', 'pentane'], cases })};\n`,
  );

  // The script's own answers, as NumPy prints them.
  const picked = swept.map((r) => cases[ratios.indexOf(r)]);
  const printed = (list, d) => `[${list.map((v) => v.toFixed(d)).join(' ')}]`;
  const script = `import reflux

column = reflux.read("depropanizer.toml")

# Solve the column at four reflux ratios.
swept = column.sweep({"unit.column.specs[0]": [1.5, 2.0, 2.5, 3.0]},
                     {"propane": "top.y[propane]", "reboiler": "column.reboiler"})

print(swept["propane"].round(4))
# ${printed(
    picked.map((c) => c.top[1]),
    4,
  )}

print((swept["reboiler"] / 1e3).round(1))
# ${printed(
    picked.map((c) => c.reboiler),
    1,
  )}`;
  const toml = code(text.trimEnd(), 'toml').replace(/reflux_ratio = [\d.]+/, (v) =>
    v.replace(/[\d.]+$/, '<mark>$&</mark>'),
  );

  const methods = await loop();
  const [newton] = methods;
  const loopTime = timing('Every recycle', 'ammonia-loop.toml', 'By Newton, passes').split(',')[0];
  const row = shown.map((f) => {
    const e = examples.find((x) => x.file === f);
    if (!e) throw new Error(`the home page shows ${f}, which isn't an example now`);
    return e;
  });
  const lessons = examples.filter((e) => e.lesson).length;
  const compounds = fs
    .readdirSync(file('data/components'))
    .filter((f) => f.endsWith('.toml') && f !== 'index.toml').length;

  add({
    path: '',
    title: 'reflux, an open-source chemical process simulator',
    description:
      'reflux is an open-source simulator for chemical processes: columns, reactors, flash drums and the recycles between them. For Windows, Linux and Python.',
    scripts: ['column-data.js', 'column.js', 'fast.js'],
    kind: 'home',
    body: `<section class="window" aria-label="A distillation column, simulated">
<div class="tabs"><div role="tablist" aria-label="The same column, three ways">
<button role="tab" id="tab-diagram" aria-controls="view-diagram" aria-selected="true">Diagram</button>
<button role="tab" id="tab-text" aria-controls="view-text" aria-selected="false" tabindex="-1">depropanizer.toml</button>
<button role="tab" id="tab-python" aria-controls="view-python" aria-selected="false" tabindex="-1">sweep.py</button>
</div><button id="pause" type="button" aria-pressed="false">Pause</button></div>
<div class="body">
<div class="view" role="tabpanel" id="view-diagram" aria-labelledby="tab-diagram"><canvas id="column" role="img" aria-label="A distillation column separating ethane and propane from butane and pentane. Orange molecules rise as vapour, teal ones run down the trays as liquid, and part of the condensed vapour goes back in at the top as reflux."></canvas></div>
<div class="view text" role="tabpanel" id="view-text" aria-labelledby="tab-text" tabindex="0" hidden><pre id="toml">${toml}</pre></div>
<div class="view text" role="tabpanel" id="view-python" aria-labelledby="tab-python" tabindex="0" hidden><pre>${code(script, 'python')}</pre></div>
<aside class="inspector">
<div class="ratio"><label for="ratio">Reflux ratio</label><output id="ratio-value" for="ratio">2.5</output><input id="ratio" type="range" min="0.5" max="5" step="0.1" value="2.5">
<p>Turn it up: more liquid goes back down the column, and the top gets purer. The reboiler pays for it.</p></div>
<table><caption>Results</caption><tbody>
<tr><th scope="row">Butane in the top product</th><td id="r-butane"></td><td>%</td></tr>
<tr><th scope="row">Propane recovered</th><td id="r-recovery"></td><td>%</td></tr>
<tr><th scope="row">Reboiler</th><td id="r-reboiler"></td><td>kW</td></tr>
<tr><th scope="row">Condenser</th><td id="r-condenser"></td><td>kW</td></tr>
<tr><th scope="row">Top temperature</th><td id="r-top"></td><td>K</td></tr>
<tr><th scope="row">Bottom temperature</th><td id="r-bottom"></td><td>K</td></tr>
</tbody></table>
<div class="phases" aria-hidden="true"><span><i class="vapour"></i>vapour</span><span><i class="liquid"></i>liquid</span></div>
</aside></div>
<div class="status"><span class="solved">Solved</span><span id="hover">Peng–Robinson, 4 components, 20 stages</span></div>
</section>

<section class="lead">
<h1>reflux is an <span class="whole">open-source</span> simulator for chemical processes</h1>
<p>Columns, reactors, flash drums, compressors, and the recycles that tie them together. Free, for Windows, Linux and Python. The column above was solved by reflux at each of the slider’s ${ratios.length} settings.</p>
<p class="actions"><a class="button primary" href="~/download/">Download</a><a class="button" href="~/learn/">Learn with an example</a></p>
</section>

<section>
<h2>Start with one that works</h2>
<p>Open a flowsheet, change a number and see what happens. There are ${examples.length} inside reflux, from a drum where a liquid boils to a whole fuel cell plant, and ${lessons} have a lesson beside them.</p>
${sheets(row)}
<p><a href="~/learn/">All ${examples.length} examples</a></p>
</section>

<section class="shot">
<h2>Draw it, write it, or script it</h2>
<p>A flowsheet is a text file you can read. The application draws it, any editor can change it, and Python can load it. All three use the same file and the same solver, so you can start in one and carry on in another.</p>
${site.picture('ui/e2e/screens/diagram.png', 'The reflux application: a flowsheet’s diagram with its flash drum’s form open, the units on the left, the drum’s results on the right and the stream table below')}
<p><a href="~/docs/application/">The guide to the application</a>, or <a href="~/python/">to Python</a></p>
</section>

<section>
<h2>Fast enough to play with</h2>
<p>This is an ammonia plant’s recycle, solved four ways. Most of the gas goes round again, so every guess at what comes back changes the next one. With Newton’s method, reflux follows the exact slope of every unit in the loop and closes it in ${newton.moves.length} passes and ${loopTime.replace(' ', '\u00a0')}.</p>
${loopFigure(methods, 'How far the returning stream still moves at each pass. The loop is closed below the line.')}
<p><a href="~/fast/">How reflux is fast</a>, from one volume up to a whole plant</p>
</section>

<section class="contents-list">
<h2>What’s in it</h2>
<dl>
<div><dt>Units</dt><dd>Rigorous and shortcut columns, absorbers and strippers, five kinds of reactor, exchangers, drums, decanters, pumps, compressors, expanders and valves. <a href="~/python/#units-written-in-python">Write your own in Python</a>.</dd></div>
<div><dt>Thermodynamics</dt><dd>Peng–Robinson, SRK, Lee–Kesler–Plöcker, CPA, PC-SAFT and PSRK. Wilson, NRTL, UNIQUAC and UNIFAC. IAPWS-95 and IF97 for water and steam.</dd></div>
<div><dt>Compounds</dt><dd>${compounds}, from ChemSep’s database. Each binary parameter says where it came from. <a href="~/docs/compounds/">Add yours</a>.</dd></div>
<div><dt>Kinetics</dt><dd>Power-law and LHHW rates, or an expression of your own, with its units checked and its equation balanced.</dd></div>
<div><dt>Analysis</dt><dd>Specifications, sensitivity studies, optimisation, fitting parameters to data, and reconciling a plant’s readings.</dd></div>
<div><dt>Through time</dt><dd>Vessels that fill and empty, valves, and controllers that hold a level or a pressure.</dd></div>
</dl>
<p>What it doesn’t have yet: electrolytes, petroleum cuts, CAPE-OPEN, and a macOS version. <a href="${blob('docs/roadmap.md')}">The roadmap</a> says what’s coming.</p>
</section>

<section>
<h2>It tells you when it doesn’t know</h2>
<p>reflux checks an answer before giving it to you. If a flowsheet doesn’t close its balances, you get the reason and no stream table. The models are held to published tables, measured data and other established programs, and what reflux can’t solve is written down too. <a href="~/checked/">How answers are checked</a></p>
</section>

<section class="last">
<h2>Get reflux ${version}</h2>
<p>It installs in a minute and works offline. If you’d rather look first, <a href="${repository}">all of it is on GitHub</a>.</p>
<p class="actions"><a class="button primary" href="~/download/">Download</a></p>
</section>`,
  });
}
