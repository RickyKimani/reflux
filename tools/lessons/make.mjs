// Makes the lessons in examples/lessons/, all of them or those named:
//
//   node tools/lessons/make.mjs [--steps | --pictures] [--check] [LESSON …]
//
// It solves each lesson's flowsheet, examples/LESSON.toml, and its changes into
// LESSON/results/, and compiles LESSON/lesson.typ into LESSON.pdf.
//
//   --steps     does the lesson's steps in the application's window first. The
//               flowsheet they build must be the shipped one, and what the
//               window shows at each of the things to try must be what the
//               command line says
//   --pictures  the same, and takes the lesson's pictures again. Then run
//               shrink.py, which makes them small enough to keep
//   --check     leaves LESSON.pdf as it is, and holds its words to what the
//               lesson says now, and its pictures to those it shows, made small
//
// REFLUX_EXE names the reflux to solve and to serve with, and TYPST the Typst
// to use if it isn't on the PATH; --check needs pdftotext there too. The fonts,
// and the window, are ui/'s: run `pnpm install` there first. REFLUX_WINDOWS is
// how many windows work at once, 2 if it isn't said: each takes about 1 GB.

import { execFile } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { promisify } from 'node:util';
import { repo, start } from './app.mjs';
import { flowsheet } from './steps.mjs';
import { fonts } from './fonts.mjs';

const run = promisify(execFile);
const examples = join(repo, 'examples');
const lessons = join(examples, 'lessons');
const known = readdirSync(lessons).filter((name) => existsSync(join(lessons, name, 'lesson.mjs')));

const words = process.argv.slice(2);
const flags = words.filter((w) => w.startsWith('--'));
const named = words.filter((w) => !w.startsWith('--'));
const wrong = [
  ...flags.filter((f) => !['--steps', '--pictures', '--check'].includes(f)),
  ...named.filter((n) => !known.includes(n)),
];
if (!process.env.REFLUX_EXE || wrong.length) {
  if (wrong.length) console.error(`not a lesson or an option: ${wrong.join(', ')}`);
  console.error(
    'usage: REFLUX_EXE=path/to/reflux node tools/lessons/make.mjs [--steps | --pictures] [--check] [LESSON …]',
  );
  process.exit(2);
}
const reflux = resolve(process.env.REFLUX_EXE);
const typst = process.env.TYPST ?? 'typst';
const inWindow = flags.includes('--steps') || flags.includes('--pictures');

/** A lesson's job, whose failure is said at once and doesn't stop the others. */
const failed = new Set();
const job = (name, work) => async () => {
  try {
    return await work();
  } catch (e) {
    failed.add(name);
    console.error(`${name}: ${e.stderr?.trim() || e.message}`);
  }
};

/** All of the jobs done, a few at a time: each is a program of its own. */
async function few(jobs, at = 4) {
  const left = [...jobs];
  await Promise.all(
    Array.from({ length: at }, async () => {
      while (left.length) await left.shift()();
    }),
  );
}

/**
 * A flowsheet without what doesn't change it: comments of a line's own, empty
 * lines, and its format, which is the newest in a file the window makes, and in
 * a shipped one the oldest that has all it uses.
 */
const bare = (text) =>
  text
    .split('\n')
    .map((line) => line.trimEnd())
    .filter((line) => line && !line.trimStart().startsWith('#') && !/^format = \d+$/.test(line))
    .join('\n');

/** The pictures a lesson shows, by name. */
const picturesOf = (name) =>
  new Set(
    [...readFileSync(join(lessons, name, 'lesson.typ'), 'utf8').matchAll(/img\/([\w-]+)\.png/g)].map((m) => m[1]),
  );

/** The lesson's steps done in the window: the streams it showed after each run, as CSV. */
async function inTheWindow(name, lesson, text) {
  const folder = join(lessons, name);
  const shows = picturesOf(name);
  const taken = new Set();
  const root = mkdtempSync(join(tmpdir(), 'reflux-lesson-')); // all the window may read or write
  const app = await start({
    root,
    /** Where a picture goes, or nothing if the lesson doesn't show it. */
    place(picture) {
      if (!shows.has(picture)) return undefined;
      taken.add(picture);
      return join(flags.includes('--pictures') ? join(folder, 'img') : root, `${picture}.png`);
    },
  });
  try {
    const at = await lesson.walk(app, (built) => {
      if (bare(built) === bare(text)) return;
      writeFileSync(join(root, `${name}.toml`), built);
      throw new Error(`the steps don't build examples/${name}.toml; what they build is ${join(root, `${name}.toml`)}`);
    });
    const shown = { base: await app.csv(), ...(await lesson.tries(app, at)) };
    const unknown = Object.keys(shown).filter((key) => !(key in lesson.runs));
    if (unknown.length) throw new Error(`the things to try show ${unknown.join(', ')}, which isn't among its runs`);
    if (app.errors.length) throw new Error(`the window reported ${app.errors.join('; ')}`);
    const missing = [...shows].filter((picture) => !taken.has(picture));
    if (missing.length) throw new Error(`the steps don't take ${missing.join(', ')}`);
    await app.close();
    rmSync(root, { recursive: true, force: true });
    return shown;
  } catch (e) {
    const last = join(root, 'failed.png');
    await app.page.screenshot({ path: last }).catch(() => {});
    await app.close();
    throw new Error(`${e.message}\nthe window as it was: ${last}`, { cause: e });
  }
}

/** A report solved for each of the lesson's runs and commands, in results/. */
function solving(name, lesson, text, shown) {
  const folder = join(lessons, name);
  const results = join(folder, 'results');
  const keys = [lesson.runs, lesson.refused, lesson.commands].flatMap((all) => Object.keys(all ?? {}));
  const twice = keys.filter((key, i) => keys.indexOf(key) !== i);
  if (twice.length) return [() => Promise.reject(new Error(`two of its reports are called ${twice.join(', ')}`))];
  rmSync(results, { recursive: true, force: true });
  mkdirSync(results);
  const solve = (key, changed, args) => async () => {
    const file = `results/${key}.toml`;
    writeFileSync(join(folder, file), changed);
    await run(reflux, [...args(file), '--json', `results/${key}.json`], { cwd: folder });
  };
  return [
    ...Object.entries(lesson.runs).map(([key, change]) => async () => {
      const csv = shown[key] ? ['--csv', `results/${key}.csv`] : [];
      await solve(key, change(text), (file) => ['solve', file, ...csv])();
      if (!shown[key]) return;
      const said = readFileSync(join(results, `${key}.csv`), 'utf8').replaceAll('\r', '');
      if (said === shown[key].replaceAll('\r', '')) return;
      writeFileSync(join(results, `${key}.window.csv`), shown[key]);
      throw new Error(`the window and the command line differ: ${join(results, key)}.csv, .window.csv`);
    }),
    // What reflux must refuse, its reason kept in the report as an answer is.
    ...Object.entries(lesson.refused ?? {}).map(([key, { change, says }]) => async () => {
      const answered = await solve(key, change(text), (file) => ['solve', file])().then(
        () => true,
        () => false,
      );
      if (answered) throw new Error(`reflux solves ${key}, which the lesson says it refuses`);
      const said = JSON.parse(readFileSync(join(results, `${key}.json`), 'utf8')).error?.message ?? '';
      if (!said.includes(says)) throw new Error(`reflux refuses ${key} without saying "${says}": ${said}`);
    }),
    ...Object.entries(lesson.commands ?? {}).map(([key, { change, args }]) =>
      solve(key, change ? change(text) : text, args),
    ),
  ];
}

const wordsIn = (text) => text.split(/\s+/).filter(Boolean);

/** What a PDF says, a page at a time. */
const pagesOf = async (pdf) => {
  const { stdout } = await run('pdftotext', ['-enc', 'UTF-8', pdf, '-'], { maxBuffer: 1 << 24 });
  return stdout.split('\f').slice(0, -1);
};

async function compile(name) {
  const kept = join(lessons, `${name}.pdf`);
  const pdf = flags.includes('--check') ? join(lessons, name, 'results', `${name}.pdf`) : kept;
  const options = ['--root', repo, '--ignore-system-fonts', '--font-path', fonts(repo)];
  const { stderr } = await run(typst, ['compile', ...options, join(lessons, name, 'lesson.typ'), pdf]);
  if (stderr) throw new Error(stderr);
  if (pdf === kept) return;
  const [shows, has] = [picturesOf(name), readdirSync(join(lessons, name, 'img'))];
  const spare = has.filter((file) => !shows.has(file.replace(/\.png$/, '')));
  if (spare.length) throw new Error(`it shows no ${spare.join(', ')}: take it out of img/`);
  // A PNG's 26th byte says how it keeps a colour, 3 by its place in a list.
  const large = has.filter((file) => readFileSync(join(lessons, name, 'img', file))[25] !== 3);
  if (large.length) throw new Error(`${large.join(', ')}: run shrink.py on it`);
  const pages = await pagesOf(pdf);
  const last = wordsIn(pages.at(-1)).length;
  if (last < 100) throw new Error(`page ${pages.length} has only ${last} words: the lesson has spilled onto it`);
  // Without where its lines break, which another machine's fonts can move.
  const [now, then] = [wordsIn(pages.join(' ')), wordsIn((await pagesOf(kept)).join(' '))];
  const at = now.findIndex((word, i) => word !== then[i]);
  if (at < 0 && now.length === then.length) return;
  const near = (all) => all.slice(Math.max(0, at - 6), at + 6).join(' ');
  throw new Error(
    `${name}.pdf isn't what the lesson says now: make it again\n  now:  … ${near(now)} …\n  kept: … ${near(then)} …`,
  );
}

const made = await Promise.all(
  (named.length ? named : known).map(async (name) => ({
    name,
    lesson: await import(pathToFileURL(join(lessons, name, 'lesson.mjs')).href),
    text: flowsheet(name),
    shown: {},
  })),
);
const left = () => made.filter(({ name }) => !failed.has(name));
if (inWindow) {
  const walks = made.map((m) =>
    job(m.name, async () => {
      const began = performance.now();
      m.shown = await inTheWindow(m.name, m.lesson, m.text);
      console.log(`${m.name}: its steps, ${((performance.now() - began) / 1000).toFixed(0)} s`);
    }),
  );
  await few(walks, Number(process.env.REFLUX_WINDOWS ?? 2));
}
const solves = left().flatMap((m) => solving(m.name, m.lesson, m.text, m.shown).map((solve) => job(m.name, solve)));
await few(solves);
await few(left().map(({ name }) => job(name, () => compile(name))));
console.log(`${solves.length} reports, ${left().length} of ${made.length} lessons right`);
if (failed.size) console.error(`failed: ${[...failed].join(', ')}`);
process.exit(failed.size ? 1 : 0); // a preview server may still be open
