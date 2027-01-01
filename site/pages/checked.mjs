// What reflux tests before it gives an answer, and what it can't solve.
import { block, esc } from '../lib/text.mjs';
import { blob, cell, read, solve } from '../lib/source.mjs';

const flashes = 'docs/flash-robustness.md';
const columns = 'docs/column-robustness.md';

export default async function ({ add, search }) {
  const n = (row) => Number(cell(flashes, null, row, 'All 10000'));
  const classes = [
    ['one', 'One phase, and stable', n('One phase, checked stable')],
    ['two', 'Two phases, every check passed', n('Two phases, every invariant checked')],
    ['three', 'Three phases, every check passed', n('Three phases, every invariant checked (M6)')],
    ['more', 'Refused: it needs a fourth phase or a third liquid', n('Explained: a fourth phase, or three liquids')],
    ['none', 'Not solved', n('Not solved: more than two phases, proved, but the flash did not converge')],
  ];
  const total = classes.reduce((s, c) => s + c[2], 0);
  if (total !== 10000) throw new Error(`${flashes}'s classes make ${total}, not 10,000`);
  const count = (v) => v.toLocaleString('en-US');
  const col = (row) => {
    const l = read(columns)
      .split('\n')
      .find((x) => x.startsWith(`| ${row} |`) || x.startsWith(`| **${row}** |`));
    if (!l) throw new Error(`${columns} has no "${row}"`);
    return l.split('|')[2].replaceAll('*', '').trim();
  };

  // A loop that a slow method can't close in the passes it's allowed, as reflux refuses it.
  const loop = read('examples/ammonia-loop.toml').replace(
    /^\[components\]/m,
    '[solver]\nmethod = "direct"\n\n[components]',
  );
  const failed = await solve(loop);
  if (failed.status !== 'failed')
    throw new Error(
      'the ammonia loop now solves by direct substitution: pages/checked.mjs needs another failure to show',
    );

  search.push(['How answers are checked', 'checked/', 'How it works']);
  add({
    path: 'checked/',
    title: 'How answers are checked',
    description:
      'What reflux tests before it shows you a number, where its reference values come from, and what it can’t solve yet.',
    scripts: ['fast.js'],
    body: `<article class="essay">
<h1>How answers are checked</h1>
<p class="opening">A simulator can converge on something that looks fine and is wrong. So reflux tests an answer before giving it to you, from the start, without trusting the method that found it. If the test fails, you get the reason and no stream table.</p>

<h2>Before you see a number</h2>
<p><strong>A flash.</strong> Every compound has the same fugacity in every phase, to a part in 10<sup>12</sup>. The phases add up to the feed. Then each phase is tested again for stability, since two phases can balance perfectly where the real answer has three.</p>
<p><strong>A unit.</strong> What goes in comes out, in moles and in energy, to a part in 10<sup>10</sup>. Where something reacts, it’s the elements that have to balance.</p>
<p><strong>A column.</strong> Every stage’s balances and equilibria are worked out afresh, by code of their own.</p>
<p><strong>The whole flowsheet.</strong> Its feeds and products balance to what the recycles left open, and each specification is read back from the finished answer.</p>

<h2>When it can’t, it says so</h2>
<p>Here’s an ammonia loop that recycles nearly all its gas, solved by the simplest method there is: go round and round until nothing changes. It isn’t done after the 100 passes it’s allowed, so this is what you get.</p>
${block(failed.error.message ?? failed.error.reason, '')}
<p>By its own choice of method reflux solves the same loop. <a href="~/fast/#recycle">How it does</a> is on the next page over.</p>

<h2>Ten thousand flashes, drawn at random</h2>
<p>Each dot is one flash: two to ten compounds picked from the 640 in the database, in random amounts, between 100 and 1,000 K and between 0.1 and 1,000 bar. Many are mixtures no plant would hold. That’s the point.</p>
<figure class="wide"><canvas id="dots" data-counts="${classes.map((c) => c[2]).join(' ')}" role="img" aria-label="10,000 dots in five groups, whose sizes are in the table below"></canvas>
<table class="legend"><tbody>${classes.map(([k, words, v]) => `<tr><th scope="row"><i class="${k}"></i>${esc(words)}</th><td>${count(v)}</td></tr>`).join('')}</tbody></table>
<figcaption>Every answer was checked from scratch, by other code than the flash’s, and every one passed. <a href="${blob(flashes)}">All 10,000, with those it refuses listed one by one</a>.</figcaption></figure>

<h2>Where the reference numbers come from</h2>
<p>From outside. Water is held to the tables that IAPWS prints with its equations. Mixtures are held to measurements in NIST’s ThermoML archive and in the papers the models came from. Formulas are worked out again in arithmetic with far more digits. And whole answers are compared with other established programs and libraries: DWSIM, ChemSep, CoolProp, thermo, teqp and FeOS.</p>
<p>Where two of them differ, the reason gets tracked down and written up, and the size of the difference becomes a test. It can shrink, but it can’t grow without someone noticing.</p>

<h2>What it can’t do yet</h2>
<p>Columns are harder than flashes. Of 1,200 drawn at random, ${col('Solved, and checked again')} are solved and ${col('(R, purity) or (recovery, recovery) refused, with its reason')} ask for a purity or a recovery that reflux refuses, with its reason. ${col('Unexplained')} should have an answer that reflux doesn’t find. Most of those are mixtures of hydrocarbons. <a href="${blob(columns)}">Each one is listed</a>.</p>
<p>If reflux gives you an answer you don’t believe, <a href="https://github.com/RickyKimani/reflux/issues">send the file</a>. That’s the most useful report there is.</p>
</article>`,
  });
}
