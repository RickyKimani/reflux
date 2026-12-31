// Makes the user guide, or a part of it:
//
//   node tools/make.mjs [--pictures] [--only] [NAME …]
//
// NAME is a unit (heater, flash_drum) or a chapter (studies); with none, all of
// them. For each it solves the flowsheet NAME.toml beside its words, and the
// changes in NAME.mjs, into results/, then compiles the guide.
//
//   --pictures   takes the window's pictures again too, into img/
//   --only       compiles those parts alone, into preview/NAME.pdf, which is
//                quicker while one is being written
//
// REFLUX_REPO is a source tree of reflux with ui/'s packages installed (the one
// this is in if it isn't said), REFLUX_EXE the reflux built from it, REFLUX_WINDOW its
// window already built (it's built if this isn't said), and TYPST the Typst to
// use if it isn't on the PATH. REFLUX_WINDOWS is how many windows work at once,
// 2 if it isn't said: each takes about 1 GB.

import { execFile } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { promisify } from 'node:util';
import { facts } from './facts.mjs';

const run = promisify(execFile);
const guide = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const repo = resolve(process.env.REFLUX_REPO ?? join(guide, '..', '..'));
const reflux = resolve(process.env.REFLUX_EXE ?? join(repo, process.platform === 'win32' ? 'reflux.exe' : 'reflux'));
process.env.REFLUX_EXE = reflux; // the window's driver, tools/lessons/app.mjs, reads it too
const typst = process.env.TYPST ?? 'typst';

const places = ['units', 'chapters'].flatMap((under) =>
  readdirSync(join(guide, under)).map((name) => ({ name, under, folder: join(guide, under, name) })),
);
const args = process.argv.slice(2);
const flags = args.filter((a) => a.startsWith('--'));
const named = args.filter((a) => !a.startsWith('--'));
const wrong = [
  ...flags.filter((f) => !['--pictures', '--only'].includes(f)),
  ...named.filter((n) => !places.some((p) => p.name === n)),
];
if (wrong.length || !existsSync(reflux)) {
  console.error(wrong.length ? `not a part of the guide or an option: ${wrong.join(', ')}` : `no reflux at ${reflux}`);
  process.exit(2);
}
const parts = places.filter((p) => !named.length || named.includes(p.name));

let failed = 0;
const job = (name, work) => async () => {
  try {
    await work();
  } catch (e) {
    failed++;
    console.error(`${name}: ${e.stderr?.trim() || e.message}`);
  }
};
async function few(jobs, at) {
  const left = [...jobs];
  await Promise.all(
    Array.from({ length: at }, async () => {
      while (left.length) await left.shift()();
    }),
  );
}

/** A flowsheet's text with each [from, to] changed, each of which must be there once. */
function changed(text, changes) {
  for (const [from, to] of changes) {
    if (text.split(from).length !== 2) throw new Error(`${from} isn't in the file once`);
    text = text.replace(from, () => to);
  }
  return text;
}

/** What a part adds to its flowsheet: other runs, what's refused, commands and pictures. */
const more = async ({ folder, name }) => {
  const file = join(folder, `${name}.mjs`);
  return existsSync(file) ? import(pathToFileURL(file).href) : {};
};
const flowsheet = ({ folder, name }) => {
  const file = join(folder, `${name}.toml`);
  return existsSync(file) ? readFileSync(file, 'utf8').replaceAll('\r\n', '\n') : null;
};

async function solving(part) {
  const text = flowsheet(part);
  const { runs = {}, refused = {}, commands = {}, made } = await more(part);
  if (text === null || made) return made ? [job(part.name, () => made({ ...part, repo, reflux }))] : [];
  const results = join(part.folder, 'results');
  rmSync(results, { recursive: true, force: true });
  mkdirSync(results);
  const solve = async (key, body, words = ['solve']) => {
    writeFileSync(join(results, `${key}.toml`), body);
    const [command, ...rest] = words;
    await run(reflux, [command, `results/${key}.toml`, ...rest, '--json', `results/${key}.json`], { cwd: part.folder });
  };
  return [
    ...Object.entries({ base: [], ...runs }).map(([key, c]) => job(part.name, () => solve(key, changed(text, c)))),
    ...Object.entries(commands).map(([key, { change = [], words }]) =>
      job(part.name, () => solve(key, changed(text, change), words)),
    ),
    ...Object.entries(refused).map(([key, c]) =>
      job(part.name, async () => {
        const answered = await solve(key, changed(text, c)).then(
          () => true,
          () => false,
        );
        if (answered) throw new Error(`reflux solves ${key}, which the guide says it refuses`);
        if (!JSON.parse(readFileSync(join(results, `${key}.json`), 'utf8')).error?.message)
          throw new Error(`reflux gives no reason for refusing ${key}`);
      }),
    ),
  ];
}

/** A part's pictures, from the application's window with its flowsheet open and solved. */
async function pictures(part) {
  const { picture, size, made, uses, named = part.name } = await more(part);
  // Its own flowsheet, or the one it shows another part's of.
  const text = uses ? readFileSync(join(guide, uses), 'utf8').replaceAll('\r\n', '\n') : flowsheet(part);
  if (!picture && (part.under !== 'units' || text === null)) return;
  const { start } = await import(pathToFileURL(join(repo, 'tools', 'lessons', 'app.mjs')).href);
  const steps = await import(pathToFileURL(join(repo, 'tools', 'lessons', 'steps.mjs')).href);
  const { form } = await import('./window.mjs');
  const img = join(part.folder, 'img');
  mkdirSync(img, { recursive: true });
  const root = mkdtempSync(join(tmpdir(), 'reflux-guide-'));
  const app = await start({ root, place: (name) => join(img, `${name}.png`), width: 1240, height: 1600, ...size });
  app.page.setDefaultTimeout(20_000); // something that isn't there by then isn't coming
  try {
    if (text !== null) writeFileSync(join(root, `${named}.toml`), text);
    await (picture ?? form)(app, { ...part, root, steps, file: join(root, `${named}.toml`), solves: !made });
    if (app.errors.length) throw new Error(`the window reported ${app.errors.join('; ')}`);
    await app.close();
    rmSync(root, { recursive: true, force: true });
  } catch (e) {
    const last = join(root, 'failed.png');
    await app.page.screenshot({ path: last }).catch(() => {});
    await app.close();
    throw new Error(`${e.message}\nthe window as it was: ${last}`, { cause: e });
  }
}

const changedForms = await facts({ repo, to: join(guide, 'facts') });
if (changedForms.length) console.log(`forms that have changed: ${changedForms.join(', ')}`);
await few((await Promise.all(parts.map(solving))).flat(), 6);
if (flags.includes('--pictures'))
  await few(
    parts.map((p) => job(p.name, () => pictures(p))),
    Number(process.env.REFLUX_WINDOWS ?? 2),
  );

const { fonts } = await import(pathToFileURL(join(repo, 'tools', 'lessons', 'fonts.mjs')).href);
const compile = async (out, only) => {
  const input = only ? ['--input', `only=${only}`] : [];
  const words = ['compile', '--root', guide, '--ignore-system-fonts', '--font-path', fonts(repo), ...input];
  const { stderr } = await run(typst, [...words, join(guide, 'guide.typ'), out], { maxBuffer: 1 << 24 });
  if (stderr) console.error(stderr.trim());
};
if (!failed) {
  if (flags.includes('--only')) {
    mkdirSync(join(guide, 'preview'), { recursive: true });
    await few(
      parts.map((p) => job(p.name, () => compile(join(guide, 'preview', `${p.name}.pdf`), p.name))),
      4,
    );
  } else await job('guide', () => compile(join(guide, 'reflux-user-guide.pdf')))();
}
console.log(failed ? `${failed} failed` : 'done');
process.exit(failed ? 1 : 0); // a preview server may still be open
