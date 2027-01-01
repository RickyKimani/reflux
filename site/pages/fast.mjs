// Why reflux is fast, from the smallest sum to the largest. Every number comes from the
// recorded timings, a document, or a solve made as the site is built.
import { esc } from '../lib/text.mjs';
import { blob, cell, read, seconds, solve, timing } from '../lib/source.mjs';

const m13 = 'Derivatives instead of more solves';
const loopFile = 'examples/ammonia-loop.toml';

/** The ammonia loop closed by each method: the largest change in its recycle at each pass. */
export async function loop() {
  const text = read(loopFile).replace(/^format = \d+/m, 'format = 10');
  const by = (method) => solve(text.replace(/^\[components\]/m, `[solver]\nmethod = "${method}"\n\n[components]`));
  const methods = [
    ['newton', 'Newton'],
    ['broyden', 'Broyden'],
    ['wegstein', 'Wegstein'],
    ['direct', 'Direct substitution'],
  ];
  const reports = await Promise.all(methods.map(([m]) => by(m)));
  return methods.map(([key, name], i) => {
    const block = reports[i].blocks.find((b) => b.residuals.length);
    const moves = block.residuals.map((r) => Number(Math.max(...r).toPrecision(3)));
    if (reports[i].status === 'solved' && block.solved_by !== key)
      throw new Error(`the ammonia loop by ${key} was finished by ${block.solved_by}`);
    return { key, name, moves, closed: reports[i].status === 'solved' };
  });
}

/** The loop's figure, for this page and the home page. */
export function loopFigure(methods, caption) {
  const longest = Math.max(...methods.map((m) => m.moves.length));
  const at = [1, 2, 3, 4, 6, 8, 12, 16, 24, 40, 60, 80, 100].filter((p) => p <= longest);
  const say = (v) =>
    v === undefined
      ? ''
      : v.toExponential(0).replace('e', ' × 10<sup>').replace('+0', '0').replace('-', '−') + '</sup>';
  return `<figure class="wide"><div class="plot" id="loop" data-methods="${esc(JSON.stringify(methods))}"></div>
<figcaption>${caption}</figcaption>
<details><summary>The same as a table</summary><div class="scroll" tabindex="0"><table><thead><tr><th>Pass</th>${methods.map((m) => `<th>${m.name}</th>`).join('')}</tr></thead><tbody>${at
    .map((p) => `<tr><th scope="row">${p}</th>${methods.map((m) => `<td>${say(m.moves[p - 1])}</td>`).join('')}</tr>`)
    .join(
      '',
    )}<tr><th scope="row">Closed</th>${methods.map((m) => `<td>${m.closed ? `in ${m.moves.length}` : 'no'}</td>`).join('')}</tr></tbody></table></div></details></figure>`;
}

/** Each job on one scale of time. */
function ruler(jobs) {
  const [low, high] = [-7, 1];
  const place = (s) => (((Math.log10(s) - low) / (high - low)) * 100).toFixed(2);
  const marks = [
    [1e-6, '1 µs'],
    [1e-3, '1 ms'],
    [1, '1 s'],
  ];
  const lines = marks.map(([s]) => `<i style="left:${place(s)}%"></i>`).join('');
  return `<figure class="wide"><table class="ruler"><thead><tr><th>One of these</th><th aria-hidden="true"><span class="marks">${marks.map(([s, t]) => `<b style="left:${place(s)}%">${t}</b>`).join('')}</span></th><th>takes</th></tr></thead><tbody>${jobs
    .map(
      ([what, time]) =>
        `<tr><th scope="row">${what}</th><td aria-hidden="true"><span class="track">${lines}<em style="left:${place(seconds(time))}%"></em></span></td><td>${time}</td></tr>`,
    )
    .join('')}</tbody></table>
<figcaption>Each mark is a thousand times longer than the one before it. Medians, measured on one ordinary laptop (an AMD Ryzen 5 PRO 3500U, Windows 11). <a href="${blob('docs/benchmarks.md')}">How each was measured</a>.</figcaption></figure>`;
}

/** A constant from a compound's file, as a bare number in SI. */
function constant(text, name) {
  const m = new RegExp(`^${name}\\s*=\\s*(?:\\{\\s*value\\s*=\\s*)?([\\d.eE+-]+)`, 'm').exec(text);
  if (!m) throw new Error(`propane's file has no ${name}`);
  return Number(m[1]);
}

export default async function ({ add, search }) {
  const methods = await loop();
  const [newton, broyden, wegstein, direct] = methods;
  const by = (row, column) => timing(m13, row, column);
  const solves = (row) => ['v0.12.0', 'Now'].map((c) => Number(/(\d+) solves/.exec(by(row, c))[1]));
  const time = (s) => s.split(',')[0];
  const study = 'A study of the ammonia loop, 21 points with four derivatives each';
  const saved = [
    [
      'Series reactions in a PFR, the most of the middle one (series.toml)',
      'The best temperature for a tubular reactor',
    ],
    ['Two-stage compression, the least work (compression_dwsim.toml)', 'The best pressure between two compressors'],
    ['Three inputs of the reference flowsheet, its recycle solved at each', 'Three settings of a plant with a recycle'],
  ].map(([row, words]) => [words, ...solves(row), time(by(row, 'v0.12.0')), time(by(row, 'Now'))]);
  const most = Math.max(...saved.map((s) => s[1]));

  const sweep = 'Its reflux ratio, 1.5 to 4 in 50 points';
  const shares = [
    ['Every column from scratch', timing(sweep, 'reflux, cold', 'All 50')],
    ['Each from its neighbour', timing(sweep, 'reflux, warm', 'All 50')],
    ['The same, on four threads', timing(sweep, 'reflux, warm, 4 workers', 'All 50')],
  ];
  const slowest = Math.max(...shares.map((s) => seconds(s[1])));

  const steps = Number(
    cell(
      'docs/column-robustness.md',
      'How the answers were reached',
      'inside-out, then Naphtali–Sandholm',
      "Naphtali–Sandholm's iterations, median",
    ),
  );
  const stepsMost = Number(
    cell('docs/column-robustness.md', 'How the answers were reached', 'inside-out, then Naphtali–Sandholm', 'most'),
  );

  const models = 'M12 models: PT flashes and envelopes';
  const pr = timing(models, 'PR, PT flash', 'reflux');
  const saft = timing(models, 'PC-SAFT, PT flash', 'reflux');
  // The page calls it slow only while it is: the version that made it faster has a table for that.
  const slowSaft =
    seconds(saft) / seconds(pr) >= 10 && !read('docs/benchmarks.md').includes('## PC-SAFT and CPA, made faster');
  const propane = read('data/components/74-98-6.toml');

  search.push(['How it’s fast', 'fast/', 'How it works']);
  add({
    path: 'fast/',
    nav: 'fast/',
    title: 'How reflux is fast',
    description:
      'Where the time goes in a process simulator, and what reflux does about it: from one volume to a whole plant, with every number measured.',
    scripts: ['fast.js'],
    body: `<article class="essay">
<h1>How reflux is fast</h1>
<p class="opening">Mostly by not doing the same sum twice. A simulator nests its work: a study solves a flowsheet at many points, a flowsheet goes round its recycle, each pass flashes every stream, and each flash tries out phases that might appear.</p>
<p>When we first took one small flowsheet apart, a single solve held 16 flashes at a known enthalpy. Each of those was about 8 flashes at a known temperature, each with about 2.2 tests for a new phase, each of those trying about 7.5. Multiply them and you have some 2,000 trial phases for one answer. Anything saved at the bottom is saved 2,000 times, and anything saved at the top takes a whole pile of them away.</p>
<p>So this goes from the bottom up.</p>

<h2 id="volume">Work out once what temperature fixes</h2>
<p>With an equation of state, everything about a fluid follows from its volume at a temperature and pressure. Finding that volume is a search: guess one, see what pressure it gives, move closer.</p>
<p>Take the Peng–Robinson equation.</p>
<p class="equation"><i>P</i> = <span class="over"><span><i>RT</i></span><span><i>V</i> − <i>b</i></span></span> − <span class="over"><span><i>a</i>(<i>T</i>)</span><span><i>V</i>² + 2<i>bV</i> − <i>b</i>²</span></span></p>
<p>For a mixture, <i>a</i> is a sum over every pair of compounds. It’s nearly all of the work, and it depends on temperature and composition, which don’t change during the search. So reflux works out <i>a</i> and <i>b</i> first and then searches with those two numbers in hand.</p>
<figure class="wide window" id="volume-figure" data-tc="${constant(propane, 'tc')}" data-pc="${constant(propane, 'pc')}" data-omega="${constant(propane, 'omega')}"><div class="plot"></div>
<div class="setting"><label for="volume-t">Temperature</label><input id="volume-t" type="range" min="240" max="380" step="1" value="300"><output for="volume-t"></output></div>
<p class="status" aria-live="polite"></p></figure>
<p class="caption">Propane at 10 bar. Each stem is one guess, as long as its pressure is wrong. The teal search starts packed tight and finds the liquid; the orange one starts from the ideal gas and finds the vapour. Your browser is working this out, with the same two searches reflux uses.</p>
<p>This was the first thing the profiler pointed at. The searches took 88% of a flash, and separating the two parts made every flash between 2.3 and 5.7 times faster.</p>

<h2 id="stop">Stop when the answer is known</h2>
<p>Will this mixture split into two phases? To be sure it won’t, you have to try every kind of phase that might appear: one like a vapour, one like a liquid, and a nearly pure one of each compound. To be sure it <em>will</em>, you need one that lowers the Gibbs energy. So when a flash finds that one, it stops looking and starts splitting.</p>
<p>Of 10,000 random flashes, 11 needed the full set after all. For those reflux goes back and does it.</p>
<p>A search for a temperature gets the same treatment. It tries several on the way to the one that has the right enthalpy, and only the last is an answer, so only the last gets the full check. Together these made that search two to four times faster, and the small flowsheet 2.5 times.</p>

<h2 id="slopes">Know the slope, don’t feel for it</h2>
<p>Newton’s method gets close to an answer and then doubles its correct digits at every step. It needs to know how each result changes with each input. The easy way is to nudge every input and work it all out again, which costs one more evaluation per input and loses half the digits.</p>
<p>In reflux every formula carries its exact derivatives. The equations of state, the activity models and the units each give theirs. A rate law you type yourself is compiled into a short list of operations, and one run backwards through that list gives its slope with respect to everything in it.</p>
<p>That pays for itself three more times on the way up.</p>

<h2 id="recycle">Close a recycle all at once</h2>
<p>A recycle is a circle: the reactor’s feed depends on what comes back, which depends on the reactor. The plain way to solve one is to guess the returning stream, go round, and use what comes out as the next guess.</p>
<p>In an ammonia loop most of the gas comes back every time, so the plain way crawls. The other methods watch how the guess changes and jump ahead. Newton’s follows the exact slopes through every unit in the loop, and so it knows where the circle closes.</p>
${loopFigure(methods, `How far the returning stream still moves at each pass, for <a href="~/learn/ammonia-loop/">the ammonia loop among the examples</a>. It’s closed below the line, at one part in 10<sup>9</sup>.`)}
<p>Newton closes it in ${newton.moves.length} passes and Broyden’s method in ${broyden.moves.length}. Wegstein’s, which reflux starts with because it’s cheap and most loops are easy, takes ${wegstein.moves.length}. Direct substitution is still moving after ${direct.moves.length}. A Newton pass does more work, but there are so few that this loop takes ${timing('Every recycle', 'ammonia-loop.toml', 'By Newton, passes').split(',')[0]} where Wegstein’s takes ${timing('Every recycle', 'ammonia-loop.toml', 'Now, passes').split(',')[0]}. You can ask for it with <code>method = "newton"</code>, and a loop that’s going too slowly is handed to it anyway.</p>
<p>Before any of that, reflux has to choose which stream to guess. It lists the loops and finds the smallest set of streams that breaks them all. That’s an exact search, so it never guesses a stream it needn’t.</p>

<h2 id="optimise">Read the answer’s own slopes</h2>
<p>An optimiser has to know which way is downhill. Up to version 0.12, reflux found out by solving the flowsheet again on either side of where it stood. But the slopes that closed the recycle are still there when it’s solved, and they say how every result moves with every setting. Now it reads them.</p>
<figure class="wide"><table class="bars"><thead><tr><th>To find</th><th>Flowsheets solved</th><th>Time</th></tr></thead><tbody>${saved
      .map(
        ([what, was, now, t0, t1]) =>
          `<tr><th scope="row">${what}</th><td><span class="bar was" style="--share:${((was / most) * 100).toFixed(1)}%">${was}</span><span class="bar" style="--share:${((now / most) * 100).toFixed(1)}%">${now}</span></td><td><span>${t0}</span><span>${t1}</span></td></tr>`,
      )
      .join('')}</tbody></table>
<p class="key"><span class="was">by solving again, 0.12</span><span class="liquid">from the answer’s own slopes, since 0.13</span></p></figure>
<p>It counts for most when you ask for the slopes themselves. A study of that ammonia loop, 21 points with four derivatives at each, went from ${by(study, 'v0.12.0')} to ${by(study, 'Now')}, and to ${by(study, 'By Newton')} with Newton closing the loop as well.</p>

<h2 id="column">Solve a column along its diagonal</h2>
<p>A distillation column is one big set of equations: for every stage, each compound’s balance and equilibrium, and the stage’s heat. With four compounds that’s nine a stage. Solving them together means solving a matrix, and in general the work grows with the cube of its size.</p>
<p>But a stage only meets its neighbours. Liquid comes from the one above and vapour from the one below, so everything far from the diagonal is zero.</p>
<figure class="wide window" id="matrix-figure"><canvas role="img" aria-label="A column's matrix: three narrow bands of numbers along the diagonal, and nothing elsewhere"></canvas>
<div class="setting"><label for="matrix-n">Stages</label><input id="matrix-n" type="range" min="4" max="80" step="1" value="20"><output for="matrix-n"></output></div>
<p class="status" aria-live="polite"></p></figure>
<p class="caption">Every number in the matrix that isn’t zero, for four compounds. Going down the diagonal a stage at a time, the work only doubles when the column does.</p>
<p>A good first guess matters just as much. reflux begins with simplified models of the vapour and liquid, solves those, and hands the result to Newton’s method on the real ones. Over ${cell('docs/column-robustness.md', 'How the answers were reached', 'inside-out, then Naphtali–Sandholm', 'Columns')} random columns solved that way, Newton then needed ${steps} steps in the median case and never more than ${stepsMost}. The 20 stages in <a href="~/">the column on the home page</a> take ${timing('One solve', 'reflux, inside-out then Naphtali–Sandholm, to 1e-12', 'Time')}.</p>

<h2 id="study">Begin from the neighbour’s answer</h2>
<p>A study solves nearly the same flowsheet over and over. If the reflux ratio goes from 2.5 to 2.55, the column at 2.5 is an excellent guess. So each point starts from the one beside it, and the points are shared out in short runs between the processor’s threads.</p>
<figure class="wide"><table class="bars one"><thead><tr><th>One column at 50 reflux ratios</th><th>Time</th></tr></thead><tbody>${shares
      .map(
        ([what, t]) =>
          `<tr><th scope="row">${what}</th><td><span class="bar" style="--share:${((seconds(t) / slowest) * 100).toFixed(1)}%">${t}</span></td></tr>`,
      )
      .join('')}</tbody></table></figure>
<p>The runs are cut in the same places however many threads there are, so one thread and eight give the same answer to the last digit.</p>

<h2 id="memory">Leave nothing to clean up</h2>
<p>reflux is written in <a href="https://vlang.io">V</a>, which compiles through C to machine code and has a garbage collector. The collector only costs time if you give it something to collect. The inner loops work in memory they already have. One tubular reactor’s solve used to ask for 9.72 MB, a little at every step along the tube, and now asks for 0.57 MB.</p>

<h2 id="total">What it adds up to</h2>
${ruler([
  ['Water at a temperature and pressure (IF97)', timing('Water and steam', 'IF97, (p, T)', 'reflux')],
  ['Methanol and water split into phases (NRTL)', timing('γ–φ flashes', 'NRTL, PT flash', 'reflux')],
  ['A natural gas split into phases (Peng–Robinson)', pr],
  ['The ammonia loop, recycle closed', timing('Every recycle', 'ammonia-loop.toml', 'By Newton, passes').split(',')[0]],
  ['A column of 20 stages', timing('One solve', 'reflux, inside-out then Naphtali–Sandholm, to 1e-12', 'Time')],
  [
    'Three minutes in the life of a vessel',
    timing('A vessel through time', 'reflux, at its default tolerance, 1e-6', 'Time'),
  ],
  ['A natural gas’s whole phase envelope', timing(models, 'PR, envelope', 'reflux')],
  ['That column at 50 reflux ratios', timing(sweep, 'reflux, warm, 4 workers', 'All 50')],
])}
<p>That’s the point of all this. A change to one number is solved before you’ve looked up from the keyboard, so you can drag a plant around to see how it behaves, the way you’d play with a graph.</p>

<h2 id="slow">What’s still slow</h2>
${
  slowSaft
    ? `<p>PC-SAFT. Its flash takes ${saft} on that natural gas, ${Math.round(seconds(saft) / seconds(pr))} times Peng–Robinson’s, because its formula is far longer. Work on that is under way.</p>`
    : ''
}
<p>Calling reflux from Python once for each point. A call costs a tenth of a millisecond or two before any thermodynamics happens, so give it an array and let it do them all in one.</p>
<p>Opening a flowsheet of a thousand units, which takes ${timing('M14 the application: opening and solving, beside DWSIM', 'The same, 1050 units (122 kB)', 'reflux')}, mostly to draw it.</p>

<h2 id="see">See it for yourself</h2>
<p>The equations behind each of these are in <a href="${blob('docs/design.md')}">the design notes</a>, and the timings, with the programs that took them, in <a href="${blob('docs/benchmarks.md')}">the benchmarks</a>. Or time your own.</p>
<p class="actions"><a class="button primary" href="~/download/">Download reflux</a><a class="button" href="~/learn/">Start with an example</a></p>
</article>`,
  });
}
