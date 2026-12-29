// Writes THIRD-PARTY-LICENSES.txt, the licences of everything the application's
// installers hold: the npm packages in the window, as the build that has just
// run noted them (tools/bundled.ts), the Rust crates in its program, and what
// reflux itself is built with (tools/downloads/NOTICES.txt). Tauri runs it
// before it bundles, and the file goes into every installer. It lists Windows'
// crates and Linux's together, so it's one file whichever machine writes it.
//
// A package under a licence that isn't in `agreed`, or one that ships no text of
// a licence that nobody else ships either, stops the build. Usage, from ui/:
//   node tools/licences.ts         after `pnpm build`
//   node tools/licences.ts --dev   a stand-in, if there's no file yet, for `tauri dev`

import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

/** A package: its name and version, the licence it states, where it comes from, its licence files. */
export type Package = { name: string; licence: string; url: string; texts: string[] };

/** The licences reflux's application may ship under, and words that each one's text has. */
const agreed: Record<string, RegExp> = {
  '0BSD': /Permission to use, copy, modify, and\/or distribute/,
  'Apache-2.0': /Apache License/,
  'Apache-2.0 WITH LLVM-exception': /LLVM Exceptions/,
  'BSD-2-Clause': /Redistribution and use in source and binary forms/,
  'BSD-3-Clause': /Neither the name|names? of .* may (not )?be used/,
  'BSL-1.0': /Boost Software License/,
  'CC0-1.0': /CC0 1\.0 Universal/,
  'EPL-2.0': /Eclipse Public License - v 2\.0/,
  ISC: /Permission to use, copy, modify, and(\/or)? distribute/,
  MIT: /Permission is hereby granted, free of charge/,
  'MPL-2.0': /Mozilla Public License/,
  'OFL-1.1': /SIL OPEN FONT LICENSE/i,
  'Unicode-3.0': /UNICODE LICENSE V3/,
  Unlicense: /This is free and unencumbered software/,
  Zlib: /This software is provided 'as-is'/,
};

/** The agreed licences that satisfy a package's SPDX expression, or none if they can't. */
export function satisfied(expression: string): string[] | null {
  const words = expression.replaceAll('/', ' OR ').match(/[()]|[^\s()]+/g) ?? [];
  let at = 0;
  const one = (): string[] | null => {
    if (words[at] === '(') {
      at++;
      const inside = any();
      at++; // its closing bracket
      return inside;
    }
    let id = words[at++] ?? '';
    if (words[at] === 'WITH') {
      id += ` WITH ${words[at + 1] ?? ''}`;
      at += 2;
    }
    return id in agreed ? [id] : null;
  };
  const all = (): string[] | null => {
    let got = one();
    while (words[at] === 'AND') {
      at++;
      const next = one();
      got = got && next ? [...got, ...next] : null;
    }
    return got;
  };
  const any = (): string[] | null => {
    let got = all();
    while (words[at] === 'OR') {
      at++;
      const next = all();
      got ??= next;
    }
    return got;
  };
  return any();
}

const line = '='.repeat(78);
const byName = (a: Package, b: Package) => (a.name < b.name ? -1 : 1);

/** The whole file. Throws with every package that can't ship as it stands. */
export function notices(version: string, own: string, built: string, js: Package[], rust: Package[]): string {
  const texts = new Map<string, string[]>();
  const add = (who: string, text: string) => {
    const t = text
      .replace(/^\uFEFF/, '')
      .replaceAll('\r\n', '\n')
      .trimEnd();
    texts.set(t, [...(texts.get(t) ?? []), who]);
  };
  add(`reflux ${version}`, own);
  const packages = [...js].sort(byName).concat([...rust].sort(byName));
  for (const p of packages) for (const t of p.texts) add(p.name, t);
  const bare = packages.filter((p) => p.texts.length === 0);
  const wrong: string[] = [];
  for (const p of packages) {
    const ids = satisfied(p.licence);
    if (!ids) wrong.push(`${p.name} is under ${p.licence || 'no licence it names'}, which isn't one of those agreed`);
    else if (p.texts.length === 0)
      for (const id of ids)
        if (![...texts.keys()].some((t) => agreed[id]?.test(t)))
          wrong.push(`${p.name} ships no text of ${id}, and neither does anything else`);
  }
  if (wrong.length > 0) throw new Error(`these can't go into the installers as they are:\n  ${wrong.join('\n  ')}`);
  const row = (p: Package) => `  ${p.name}  [${p.licence}]\n      ${p.url}`;
  const list = `Licences for reflux ${version}'s installers

reflux itself is under the MIT licence, below. Its application is built with
the libraries and fonts listed here, each under its own licence. After the
list is every licence's text, once, under the names of those that ship it,
and then what reflux itself is built with.

The compound data's and parameters' licences are installed with reflux, in its
data folder. The AppImage also holds Ubuntu's own copies of WebKitGTK, GTK and
the libraries they need; their notices are inside it, in usr/share/doc, and
their sources are at https://packages.ubuntu.com. The .deb and the Windows
installer hold none of those.

elkjs is used under the EPL-2.0, not the GPL, and DOMPurify, inside Monaco
Editor (https://github.com/cure53/DOMPurify), under the Apache-2.0. The source
code of these and of the libraries under the MPL-2.0 is at the addresses given
beside them, unmodified by reflux.

JavaScript libraries and fonts, in the window
${[...js].sort(byName).map(row).join('\n')}

Rust libraries, in the window's program (for Windows, Linux or both)
${[...rust].sort(byName).map(row).join('\n')}
${
  bare.length === 0
    ? ''
    : `
Packages that ship no licence file of their own; each names the licence shown
in the lists above, whose text is below under other packages
${bare.map((p) => `  ${p.name} (${p.licence})`).join('\n')}
`
}`;
  const body = [...texts].map(([t, who]) => `${line}\n${who.join('\n')}\n${line}\n\n${t}\n`).join('\n');
  return `${list}\n${body}\n${line}\n${built.replaceAll('\r\n', '\n').trimEnd()}\n`;
}

/** The licence files in a package's own folder. */
function licenceFiles(folder: string): string[] {
  return readdirSync(folder)
    .filter((f) => /^(licen[cs]e|copying|copyright|notice|unlicense|thirdpartynotices|ofl)/i.test(f))
    .sort()
    .filter((f) => statSync(join(folder, f)).isFile())
    .map((f) => readFileSync(join(folder, f), 'utf8'));
}

type Manifest = {
  name: string;
  version: string;
  license?: string;
  homepage?: string;
  repository?: string | { url: string };
};

function npmPackage(folder: string): Package {
  const p = JSON.parse(readFileSync(join(folder, 'package.json'), 'utf8')) as Manifest;
  const from = (typeof p.repository === 'string' ? p.repository : p.repository?.url) ?? p.homepage ?? '';
  const url = from
    .replace(/^git\+/, '')
    .replace(/^github:/, 'https://github.com/')
    .replace(/^(?=[\w-]+\/[\w.-]+$)/, 'https://github.com/')
    .replace(/\.git$/, '');
  return { name: `${p.name} ${p.version}`, licence: p.license ?? '', url, texts: licenceFiles(folder) };
}

type Crate = {
  name: string;
  version: string;
  license?: string | null;
  repository?: string | null;
  source?: string | null;
  manifest_path: string;
};

/** The crates that Windows' program or Linux's is linked with, never a build's own tools. */
function crates(tauri: string): Package[] {
  const cargo = (...args: string[]) =>
    execFileSync('cargo', args, {
      cwd: tauri,
      encoding: 'utf8',
      maxBuffer: 1 << 28,
      stdio: ['ignore', 'pipe', 'inherit'],
    });
  const wanted = new Set<string>();
  for (const target of ['x86_64-pc-windows-msvc', 'x86_64-unknown-linux-gnu'])
    for (const l of cargo(
      'tree',
      '--locked',
      '-e',
      'normal',
      '--target',
      target,
      '--prefix',
      'none',
      '--format',
      '{p}',
    ).split('\n')) {
      const [name, version] = l.trim().split(' ');
      if (name && version) wanted.add(`${name} ${version.replace(/^v/, '')}`);
    }
  const known = (JSON.parse(cargo('metadata', '--format-version', '1', '--locked')) as { packages: Crate[] }).packages;
  // reflux's own crates have no source, and are under reflux's licence.
  return known
    .filter((p) => p.source && wanted.has(`${p.name} ${p.version}`))
    .map((p) => ({
      name: `${p.name} ${p.version}`,
      licence: p.license ?? '',
      url: p.repository ?? `https://crates.io/crates/${p.name}`,
      texts: licenceFiles(dirname(p.manifest_path)),
    }));
}

function main(args: string[]) {
  const ui = resolve(dirname(fileURLToPath(import.meta.url)), '..');
  const root = resolve(ui, '..');
  const tauri = join(ui, 'src-tauri');
  const out = join(tauri, 'licences', 'THIRD-PARTY-LICENSES.txt');
  mkdirSync(dirname(out), { recursive: true });
  if (args.includes('--dev')) {
    if (!existsSync(out))
      writeFileSync(out, 'A development build of reflux. A release writes its licences here: tools/licences.ts.\n');
    return;
  }
  const list = join(tauri, 'licences', 'bundled.json');
  if (!existsSync(list)) throw new Error('no list of what is in the window: run `pnpm build` first');
  const js = (JSON.parse(readFileSync(list, 'utf8')) as string[]).map(npmPackage);
  const rust = crates(tauri);
  const { version } = JSON.parse(readFileSync(join(ui, 'package.json'), 'utf8')) as Manifest;
  const read = (f: string) => readFileSync(join(root, f), 'utf8');
  writeFileSync(out, notices(version, read('LICENSE'), read('tools/downloads/NOTICES.txt'), js, rust));
  console.log(`${out}: ${js.length} packages in the window, ${rust.length} crates in its program`);
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) main(process.argv.slice(2));
