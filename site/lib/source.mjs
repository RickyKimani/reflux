// What the site is made from: a checkout of reflux, at the version it describes.
//
//   --from DIR     the checkout (by default the one this folder is in)
//   --reflux FILE  the reflux that solves the flowsheets (or $REFLUX_EXE, or the
//                  one on PATH). It has to be that checkout's version.
import { execFile, execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { promisify } from 'node:util';

export const here = path.resolve(import.meta.dirname, '..');

function option(name) {
  const i = process.argv.indexOf(name);
  return i < 0 ? undefined : process.argv[i + 1];
}

export const from = path.resolve(option('--from') ?? path.join(here, '..'));
if (!fs.existsSync(path.join(from, 'v.mod')))
  throw new Error(`${from} isn't a checkout of reflux: give one with --from`);

export const file = (p) => path.join(from, p);
export const has = (p) => fs.existsSync(file(p));
export const read = (p) => fs.readFileSync(file(p), 'utf8').replaceAll('\r\n', '\n');
export const version = /version:\s*'([^']+)'/.exec(read('v.mod'))[1];
export const repository = 'https://github.com/RickyKimani/reflux';

/** A file of the repository at the version the site describes. */
export const blob = (p) => `${repository}/blob/v${version}/${p}`;

// ---- reflux itself -----------------------------------------------------------

const exe = option('--reflux') ?? process.env.REFLUX_EXE ?? 'reflux';

export function checkReflux() {
  let said;
  try {
    said = execFileSync(exe, ['--version'], { encoding: 'utf8' }).trim();
  } catch (e) {
    throw new Error(`can't run ${exe} (${e.code ?? e.message}): give reflux ${version} with --reflux or REFLUX_EXE`);
  }
  if (said !== `reflux ${version}`)
    throw new Error(`the site describes reflux ${version}, and ${exe} is ${said}: give that version`);
}

/** What a command prints: its help, for the command line's page. */
export const says = (...args) => execFileSync(exe, args, { encoding: 'utf8' }).replaceAll('\r\n', '\n');

const cache = path.join(here, '.cache', version);
let running = 0;
const waiting = [];

/**
 * A flowsheet's report, as `reflux solve --json` writes it, from its text. One that
 * fails has a report too, with its reason. Kept in .cache by its text, since most
 * builds change none of them.
 */
export async function solve(text) {
  const key = createHash('sha256').update(text).digest('hex').slice(0, 24);
  const kept = path.join(cache, `${key}.json`);
  if (!fs.existsSync(kept)) {
    if (running >= 4) await new Promise((go) => waiting.push(go));
    running++;
    try {
      fs.mkdirSync(cache, { recursive: true });
      const sheet = path.join(cache, `${key}.toml`);
      const out = path.join(cache, `${key}.new`);
      fs.writeFileSync(sheet, text);
      await promisify(execFile)(exe, ['solve', sheet, '--json', out]).catch((e) => {
        if (e.code !== 1 || !fs.existsSync(out)) throw e;
      });
      fs.rmSync(sheet);
      fs.renameSync(out, kept);
    } finally {
      running--;
      waiting.shift()?.();
    }
  }
  return JSON.parse(fs.readFileSync(kept, 'utf8'));
}

// ---- The recorded numbers -------------------------------------------------------

/**
 * A cell of a table in one of the repository's documents, by its section's heading (null
 * for the first table that has it), its row's first cell and its column's head. The build
 * stops if one has gone, so no number on the site can outlive the measurement it came from.
 */
export function cell(document, section, row, column) {
  const lines = read(document).split('\n');
  const bare = (c) => c.replaceAll('`', '').replaceAll('**', '').trim();
  const cells = (l) =>
    l
      .trim()
      .slice(1, -1)
      .split(/(?<!\\)\|/)
      .map(bare);
  const at = section === null ? 0 : lines.findIndex((l) => /^#+ /.test(l) && l.replace(/^#+ /, '') === section);
  if (at < 0) throw new Error(`${document} has no section "${section}"`);
  let head = null;
  for (const l of lines.slice(at + 1)) {
    if (section !== null && /^#+ /.test(l)) break;
    if (!l.startsWith('|')) head = null;
    else if (!head) head = cells(l);
    else if (cells(l)[0] === row) {
      const k = head.indexOf(column);
      if (k > 0) return cells(l)[k];
    }
  }
  throw new Error(`${document}, "${section}" has no "${row}" under "${column}"`);
}
export const timing = (section, row, column) => cell('docs/benchmarks.md', section, row, column);

/** Such a time in seconds. */
export function seconds(text) {
  const m = /^([\d.]+) (µs|ms|s|min)\b/.exec(text);
  if (!m) throw new Error(`"${text}" isn't a time`);
  return Number(m[1]) * { µs: 1e-6, ms: 1e-3, s: 1, min: 60 }[m[2]];
}
