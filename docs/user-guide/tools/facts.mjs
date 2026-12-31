// What the guide says of the application, read from the application's own
// source, so that a setting's name in the guide is the name on the form:
//
//   facts/app.json       every unit's form, ports, group and examples; the
//                        models; the reactions' laws; the plots; the keys
//   facts/symbols/*.svg  each unit's symbol with its ports
//   facts/brand/*.svg    the logo
//
// make.mjs calls it. A form that has changed since the guide was written is
// found when the guide is compiled: settings() in style.typ stops at the
// first key a unit's page doesn't describe, or describes and isn't there.

import { copyFileSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

/** A field of a form, flat: each thing it can be given as, with its key. */
function rows(field) {
  const one = (f) => ({
    key: f.kind === 'word' && f.value !== true ? `${f.key}=${f.value}` : f.key,
    label: f.label,
    measure: f.measure ?? '',
    none: f.none ?? '',
    hint: f.hint ?? '',
    options: (f.options ?? []).map((o) => ({ value: o.value, label: o.label })),
    standard: f.standard ?? '',
  });
  if (field.kind === 'oneof') return { label: field.label, none: field.none ?? '', any: field.options.map(one) };
  // A part of a form with fields of its own: its keys, whose names the page gives.
  if (field.kind === 'part')
    return { part: field.part, any: field.keys.map((key) => ({ key, label: '', none: '', options: [] })) };
  return { any: [one(field)] };
}

/** A unit's symbol with a dot at each port and the port's name beside it. */
function symbolSheet(s, words, type) {
  const [ins, outs] = s.typicalPorts[type];
  const d = s.symbolOf(type, ins, outs);
  // Room beside it for the longest name on each side, about 5.6 px a letter.
  const room = (at) =>
    12 + Math.max(0, ...d.ports.filter((p) => at.includes(p.side)).map((p) => words(p.name, type).length * 5.6));
  const [left, above] = [room(['left']), d.ports.some((p) => p.side === 'top') ? 24 : 6];
  const right = Math.max(room(['right']), room(['top', 'bottom']) - (d.w * s.cell) / 2);
  const w = d.w * s.cell + left + right;
  const h = d.h * s.cell + above + (d.ports.some((p) => p.side === 'bottom') ? 24 : 6);
  const ports = d.ports.map((p) => {
    const [x, y] = [left + p.x * s.cell, above + p.y * s.cell];
    const at = {
      left: [x - 8, y + 3.5, 'end'],
      right: [x + 8, y + 3.5, 'start'],
      top: [x + 8, y - 7, 'start'],
      bottom: [x + 8, y + 13, 'start'],
    }[p.side];
    const name = words(p.name, type);
    return `<circle cx="${x}" cy="${y}" r="3" fill="${p.dir === 'in' ? '#16181b' : '#ffffff'}" stroke="#16181b" stroke-width="1.2"/><text x="${at[0]}" y="${at[1]}" text-anchor="${at[2]}" font-family="IBM Plex Sans" font-size="10.5" fill="#4b5159">${name}</text>`;
  });
  return {
    size: { w: d.w * s.cell + 4, h: d.h * s.cell + 4 },
    ports: { w, h },
    bare: drawn(s, d),
    sheet: svg(w, h, s.symbolSvg(d, left, above) + ports.join('')),
  };
}
const style =
  '<style>.outline{fill:#ffffff;stroke:#16181b;stroke-width:1.5}.line{fill:none;stroke:#16181b;stroke-width:1.5}.dashed{stroke-dasharray:4 3}.letter{font-family:"IBM Plex Sans";font-size:14px;font-weight:600;text-anchor:middle;fill:#16181b}</style>';
const svg = (w, h, body) =>
  `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}">${style}${body}</svg>\n`;
const drawn = (s, d) => svg(d.w * s.cell + 4, d.h * s.cell + 4, s.symbolSvg(d, 2, 2));

export async function facts({ repo, to }) {
  const ui = join(repo, 'ui');
  const need = createRequire(join(ui, 'package.json'));
  const vite = await import(pathToFileURL(need.resolve('vite')).href);
  const cwd = process.cwd();
  process.chdir(ui);
  const server = await vite.createServer({
    configFile: false,
    root: ui,
    logLevel: 'error',
    server: { middlewareMode: true, hmr: false, ws: false, watch: null },
    optimizeDeps: { noDiscovery: true },
  });
  const read = (name) => server.ssrLoadModule(`/src/lib/${name}.ts`);
  const [form, s, basis, feed, plots, column] = await Promise.all(
    ['unitform', 'symbols', 'basis', 'feed', 'plots', 'columnform'].map(read),
  );
  mkdirSync(join(to, 'symbols'), { recursive: true });
  mkdirSync(join(to, 'brand'), { recursive: true });
  const units = {};
  for (const { group, types } of s.palette)
    for (const type of types) {
      const [ins, outs] = s.typicalPorts[type];
      units[type] = {
        name: s.typeNames[type],
        palette: s.paletteName(type),
        group,
        ports: [...ins.map((name) => ['in', name]), ...outs.map((name) => ['out', name])].map(([dir, name]) => ({
          name,
          dir,
          label: form.portLabel(name, type),
        })),
        sections: form.forms[type].map((f) => ({ label: f.label, folded: !!f.folded, fields: f.fields.map(rows) })),
      };
      const { bare, sheet, size, ports } = symbolSheet(s, form.portLabel, type);
      Object.assign(units[type], { symbol: size, symbolWithPorts: ports });
      writeFileSync(join(to, 'symbols', `${type}.svg`), bare);
      writeFileSync(join(to, 'symbols', `${type}-ports.svg`), sheet);
    }
  // The shipped examples each type is in, the one with the fewest units first.
  const examples = JSON.parse(readFileSync(join(repo, 'examples', 'index.json'), 'utf8')).map(({ file, title }) => {
    const text = readFileSync(join(repo, 'examples', file), 'utf8');
    return { title, types: [...text.matchAll(/^type = "(\w+)"/gm)].map((m) => m[1]) };
  });
  for (const type of Object.keys(units))
    units[type].examples = examples
      .filter((e) => e.types.includes(type))
      .sort((a, b) => a.types.length - b.types.length)
      .map((e) => e.title);
  const choices = (all) => all.map(({ value, label, note }) => ({ value, label, note }));
  const kinds = plots.plotChoices([], [], [], []);
  const out = {
    reflux: JSON.parse(readFileSync(join(ui, 'package.json'), 'utf8')).version,
    groups: s.palette,
    units,
    models: {
      families: basis.families,
      equations: choices(basis.equations),
      liquids: choices(basis.liquids),
      mixings: choices(basis.mixings),
      waters: choices(basis.waters),
    },
    laws: choices(basis.laws),
    bases: choices(basis.bases),
    pers: choices(basis.pers),
    states: feed.states.map(({ value, label }) => ({ value, label })),
    specs: column
      .specChoices({ condenser: 'partial-mixed', reboiler: 'partial' }, ['distillate'])
      .map(({ id, label }) => ({ id, label })),
    plots: kinds.map(({ kind, label, of }) => ({ kind, label, of })),
  };
  await server.close();
  process.chdir(cwd);
  for (const name of ['reflux-horizontal-on-light', 'reflux-symbol-on-light'])
    copyFileSync(join(repo, 'brand', 'logo', 'svg', `${name}.svg`), join(to, 'brand', `${name}.svg`));
  const file = join(to, 'app.json');
  const before = existsSync(file) ? JSON.parse(readFileSync(file, 'utf8')) : null;
  writeFileSync(file, JSON.stringify(out, null, 1) + '\n');
  /** The units whose forms, ports or names aren't what they were. */
  return Object.keys(units).filter((t) => before && JSON.stringify(before.units[t]) !== JSON.stringify(units[t]));
}
